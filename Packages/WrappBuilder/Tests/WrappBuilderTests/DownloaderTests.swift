import Foundation
import CryptoKit
import Synchronization
import Testing
@testable import WrappBuilder

/// A web of our own: each URL's answers in turn, and the requests made.
nonisolated final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Answer: Sendable {
        var status: Int
        var body: Data
        var headers: [String: String] = [:]
    }

    static let answers = Mutex<[String: [Answer]]>([:])
    static let requests = Mutex<[URLRequest]>([])

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.withLock { $0.append(request) }
        let url = request.url?.absoluteString ?? ""
        let answer = Self.answers.withLock { answers -> Answer in
            guard var list = answers[url], !list.isEmpty else { return Answer(status: 404, body: Data()) }
            let first = list.removeFirst()
            answers[url] = list.isEmpty ? [first] : list
            return first
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized)
struct DownloaderTests {
    let game = Data("the genuine game".utf8)
    var sha: String { SHA256.hash(data: game).map { String(format: "%02x", $0) }.joined() }

    private func downloader(_ answers: [String: [StubProtocol.Answer]]) throws -> (Downloader, URL) {
        StubProtocol.answers.withLock { $0 = answers }
        StubProtocol.requests.withLock { $0 = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-\(UUID().uuidString)")
        return (Downloader(cache: cache, session: URLSession(configuration: configuration), userAgent: "SecondChanceTests",
                           longestWait: 0.05), cache)
    }

    @Test("The hash alone decides: a page that came back 200 is not the file, and the next URL is tried")
    func hashDecides() async throws {
        let (downloader, cache) = try downloader([
            "https://maker.example/game.exe": [.init(status: 200, body: Data("<html>gone</html>".utf8))],
            "https://archive.example/game.exe": [.init(status: 200, body: game)],
        ])
        defer { try? FileManager.default.removeItem(at: cache) }
        let request = DownloadRequest(urls: [URL(string: "https://maker.example/game.exe")!, URL(string: "https://archive.example/game.exe")!],
                                      sha256: sha)
        let download = try await downloader.fetch(request)
        #expect(try Data(contentsOf: download.file) == game)
        #expect(download.from?.host == "archive.example")
        #expect(download.failures.map(\.url.host) == ["maker.example"])
        #expect(StubProtocol.requests.withLock { $0.first?.value(forHTTPHeaderField: "User-Agent") } == "SecondChanceTests")

        // Once per Mac: the second fetch asks nobody.
        StubProtocol.requests.withLock { $0 = [] }
        let again = try await downloader.fetch(request)
        #expect(again.from == nil)
        #expect(StubProtocol.requests.withLock { $0.isEmpty })
    }

    @Test("Two downloaders fetching one file at once share it, from one download")
    func sideBySide() async throws {
        let (first, cache) = try downloader(["https://maker.example/game.exe": [.init(status: 200, body: game)]])
        defer { try? FileManager.default.removeItem(at: cache) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let second = Downloader(cache: cache, session: URLSession(configuration: configuration), userAgent: "SecondChanceTests")
        let request = DownloadRequest(urls: [URL(string: "https://maker.example/game.exe")!], sha256: sha)
        async let one = first.fetch(request)
        async let two = second.fetch(request)
        let files = try await [one.file, two.file]
        #expect(try files.allSatisfy { try Data(contentsOf: $0) == game })
        #expect(StubProtocol.requests.withLock { $0.count } == 1)
    }

    @Test("GitHub's package registry gets its anonymous sign-in, unless the request brings its own, and no other site does")
    func registrySignIn() async throws {
        let registry = "https://ghcr.io/v2/someone/package/blobs/sha256:\(sha)"
        let (downloader, cache) = try downloader([registry: [.init(status: 200, body: game)]])
        defer { try? FileManager.default.removeItem(at: cache) }
        let urls = [URL(string: "https://maker.example/game.exe")!, URL(string: registry)!]
        let request = DownloadRequest(urls: urls, sha256: sha)
        #expect(try await downloader.fetch(request).from?.host == "ghcr.io")
        #expect(StubProtocol.requests.withLock { $0.map { $0.value(forHTTPHeaderField: "Authorization") } } == [nil, "Bearer QQ=="])

        let own = DownloadRequest(urls: urls, sha256: sha, headers: ["authorization": "Bearer mine"])
        #expect(own.headers(for: urls[1]) == ["authorization": "Bearer mine"])
    }

    @Test("When no URL has it, every one is reported")
    func unavailable() async throws {
        let (downloader, cache) = try downloader([:])
        defer { try? FileManager.default.removeItem(at: cache) }
        let urls = [URL(string: "https://a.example/x")!, URL(string: "https://b.example/x")!]
        do {
            _ = try await downloader.fetch(DownloadRequest(urls: urls, sha256: sha))
            Issue.record("expected it to fail")
        } catch let error as DownloadError {
            #expect(error.kind == .unavailable)
            #expect(error.failures.map(\.url) == urls)
        }
    }

    @Test("Each URL that failed says why in a fixed word, from its status when it gave no file")
    func failureKinds() async throws {
        let (downloader, cache) = try downloader([
            "https://gone.example/x": [.init(status: 404, body: Data("<html>not found</html>".utf8))],
            "https://broken.example/x": [.init(status: 500, body: Data())],
            "https://archive.example/x": [.init(status: 200, body: Data("<html>gone</html>".utf8))],
            "https://busy.example/x": [.init(status: 503, body: Data(), headers: ["Retry-After": "0"])],
        ])
        defer { try? FileManager.default.removeItem(at: cache) }
        let urls = ["gone", "broken", "archive", "busy"].compactMap { URL(string: "https://\($0).example/x") }
        let error = try #require(await #expect(throws: DownloadError.self) {
            _ = try await downloader.fetch(DownloadRequest(urls: urls, sha256: sha))
        })
        #expect(error.failures.map(\.kind) == [.http4xx, .http5xx, .hashMismatch, .http5xx])
    }

    @Test("A URL's error says whether the Mac was offline, the site unreachable or the connection untrusted", arguments: [
        (URLError.Code.notConnectedToInternet, Download.FailureKind.offline),
        (.dataNotAllowed, .offline),
        (.cannotFindHost, .dns),
        (.dnsLookupFailed, .dns),
        (.cannotConnectToHost, .connection),
        (.networkConnectionLost, .connection),
        (.timedOut, .timeout),
        (.secureConnectionFailed, .tls),
        (.serverCertificateUntrusted, .tls),
        (.cancelled, .cancelled),
        (.cannotWriteToFile, .disk),
        (.badServerResponse, .other),
    ])
    func errorKinds(code: URLError.Code, kind: Download.FailureKind) {
        #expect(Download.FailureKind.of(URLError(code)) == kind)
        // As an NSError, as URLSession's async API can throw it.
        #expect(Download.FailureKind.of(NSError(domain: NSURLErrorDomain, code: code.rawValue)) == kind)
    }

    @Test("A file the cache couldn't take is the disk's fault, and anything else is other")
    func otherKinds() {
        #expect(Download.FailureKind.of(CocoaError(.fileWriteNoPermission)) == .disk)
        #expect(Download.FailureKind.of(POSIXError(.ENOSPC)) == .disk)
        #expect(Download.FailureKind.of(DownloadError(kind: .unavailable, description: "x")) == .other)
        // Every word is fixed: lowercase letters, digits and hyphens.
        #expect(Download.FailureKind.allCases.allSatisfy { $0.rawValue.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" } })
    }

    @Test("An interrupted download is resumed from where it stopped")
    func resumes() async throws {
        let half = game.count / 2
        let (downloader, cache) = try downloader([
            "https://maker.example/game.exe": [.init(status: 206, body: game.suffix(from: half))],
        ])
        defer { try? FileManager.default.removeItem(at: cache) }
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try game.prefix(half).write(to: cache.appendingPathComponent(sha + ".partial"))
        let download = try await downloader.fetch(DownloadRequest(urls: [URL(string: "https://maker.example/game.exe")!], sha256: sha))
        #expect(try Data(contentsOf: download.file) == game)
        #expect(StubProtocol.requests.withLock { $0.first?.value(forHTTPHeaderField: "Range") } == "bytes=\(half)-")
    }

    @Test("A site that says it's busy is waited for, as Retry-After says")
    func busy() async throws {
        let (downloader, cache) = try downloader([
            "https://maker.example/game.exe": [
                .init(status: 429, body: Data(), headers: ["Retry-After": "0"]),
                .init(status: 200, body: game),
            ],
        ])
        defer { try? FileManager.default.removeItem(at: cache) }
        let download = try await downloader.fetch(DownloadRequest(urls: [URL(string: "https://maker.example/game.exe")!], sha256: sha))
        #expect(download.failures.isEmpty)
        #expect(StubProtocol.requests.withLock { $0.count } == 2)
    }
}
