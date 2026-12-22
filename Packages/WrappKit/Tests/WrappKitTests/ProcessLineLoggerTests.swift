import Foundation
import Logging
import Synchronization
import Testing
@testable import ProcessKit
@testable import WindowsFormats
@testable import WrappFormat
@testable import WrappLogging

/// How a subprocess's output is split into lines: across reads, at either
/// kind of line ending, and with a limit on a line that never ends.
@Suite("Process line logger")
struct ProcessLineLoggerTests {
    /// The lines `chunks`, written to a pipe one write each, come out as.
    private func lines(of chunks: [Data]) async -> [String] {
        let pipe = Pipe()
        let seen = Mutex<[String]>([])
        let finished = DispatchSemaphore(value: 0)
        ProcessLineLogger.attach(
            to: pipe, logger: Logger(label: "au.gare.callum.second-chance.Test.Lines"), level: .debug,
            onLine: { line in seen.withLock { $0.append(line) } },
            onEOF: { finished.signal() }
        )
        for chunk in chunks {
            pipe.fileHandleForWriting.write(chunk)
        }
        try? pipe.fileHandleForWriting.close()
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                _ = finished.wait(timeout: .now() + 5)
                continuation.resume()
            }
        }
        return seen.withLock { $0 }
    }

    @Test("Lines split across reads come out whole, and the last one without a newline too")
    func splitAcrossReads() async {
        let lines = await lines(of: [Data("first li".utf8), Data("ne\nsecond\nthi".utf8), Data("rd".utf8)])
        #expect(lines == ["first line", "second", "third"])
    }

    @Test("Carriage returns end lines, and CRLF makes no empty ones")
    func carriageReturns() async {
        let lines = await lines(of: [Data("one\r\ntwo\rthree\n".utf8)])
        #expect(lines == ["one", "two", "three"])
    }

    @Test("A line that never ends is let out in pieces")
    func endlessLine() async {
        let long = Data(repeating: UInt8(ascii: "x"), count: ProcessLineLogger.maxLineBytes + 10)
        let lines = await lines(of: [long])
        #expect(lines.count >= 1)
        #expect(lines.allSatisfy { $0.utf8.count <= ProcessLineLogger.maxLineBytes + 10 })
        #expect(lines.joined().utf8.count == long.count)
    }

    @Test("What a program's children write after it has exited and been let go still comes through")
    func childrenOutliveTheProgram() async throws {
        let seen = Mutex<[String]>([])
        let finished = DispatchSemaphore(value: 0)
        // As a Wine program that starts another and exits: nothing keeps the
        // Process or its Pipe once this returns.
        func start() throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "echo early; (sleep 1; echo late) &"]
            process.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            // As WineKit's WineProcess has: it's what frees the Process
            // as soon as it has exited.
            process.terminationHandler = { _ in }
            try process.run()
            ProcessLineLogger.attach(
                to: pipe, logger: Logger(label: "au.gare.callum.second-chance.Test.Lines"), level: .debug,
                onLine: { line in seen.withLock { $0.append(line) } },
                onEOF: { finished.signal() }
            )
        }
        try start()
        let ended = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: finished.wait(timeout: .now() + 10))
            }
        }
        #expect(ended == .success)
        #expect(seen.withLock { $0 } == ["early", "late"])
    }

    @Test("A program's output read from a socket pair comes through to its end, children's too")
    func outputChannel() async throws {
        let seen = Mutex<[String]>([])
        let finished = DispatchSemaphore(value: 0)
        // As WineKit's WineProcess starts a Wine program: the channel's
        // writing end given as its output and closed here once it runs.
        func start() throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "echo early; (sleep 1; echo late) &"]
            process.standardInput = FileHandle.nullDevice
            let channel = try OutputChannel()
            process.standardOutput = channel.fileHandleForWriting
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in }
            try process.run()
            channel.closeWritingEnd()
            ProcessLineLogger.attach(
                to: channel, logger: Logger(label: "au.gare.callum.second-chance.Test.Lines"), level: .debug,
                onLine: { line in seen.withLock { $0.append(line) } },
                onEOF: { finished.signal() }
            )
        }
        try start()
        let ended = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: finished.wait(timeout: .now() + 10))
            }
        }
        #expect(ended == .success)
        #expect(seen.withLock { $0 } == ["early", "late"])
    }

    @Test("A socket pair's ends aren't passed to anything else this process starts")
    func outputChannelNotInherited() throws {
        let channel = try OutputChannel()
        for handle in [channel.fileHandleForReading, channel.fileHandleForWriting] {
            #expect(fcntl(handle.fileDescriptor, F_GETFD) & FD_CLOEXEC != 0)
        }
    }

    @Test("A line repeated back to back is logged a few times, then counted")
    func repeatedLines() {
        let messages = Messages()
        let logger = Logger(label: "au.gare.callum.second-chance.Test.Repeats") { _ in CapturingHandler(messages: messages) }
        let pending = ProcessLineLogger.PendingBytes()
        let flood = "02d0:err:msync:server_register_wait Failed to send server register wait: 0x10000003"
        for line in ["start"] + Array(repeating: flood, count: 10) + ["end", "end"] {
            pending.log(line, logger: logger, level: { _ in .notice }, metadata: nil)
        }
        pending.endRepeats(logger: logger, metadata: nil)
        #expect(messages.all.withLock { $0 } == ["start", flood, flood, flood, "(the line above repeated 7 more times)", "end", "end"])
    }
}

private nonisolated final class Messages: Sendable {
    let all = Mutex<[String]>([])
}

/// Keeps every message logged through it.
private nonisolated struct CapturingHandler: LogHandler {
    let messages: Messages
    var metadata: Logger.Metadata = [:]
    var logLevel: Logger.Level = .trace

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        messages.all.withLock { $0.append("\(event.message)") }
    }
}
