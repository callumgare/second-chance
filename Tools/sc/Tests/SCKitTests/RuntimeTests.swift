import Foundation
import Testing
@testable import SCKit

@Suite("sc runtime")
struct RuntimeTests {
    @Test("What a run elsewhere needs comes from SC_RUNTIME_BUILD and SC_RUNTIME_ENV, tests and nothing else by default")
    func needs() throws {
        #expect(try RuntimeNeeds.from([:]) == RuntimeNeeds())
        #expect(try RuntimeNeeds.from(["SC_RUNTIME_BUILD": "app"]).build == .app)
        let both = try RuntimeNeeds.from(["SC_RUNTIME_ENV": "big-fish,steam"])
        #expect(both.bigFishAccount && both.steamSignIn)
        #expect(throws: SCError.self) { try RuntimeNeeds.from(["SC_RUNTIME_BUILD": "everything"]) }
        #expect(throws: SCError.self) { try RuntimeNeeds.from(["SC_RUNTIME_ENV": "sentry"]) }
    }

    @Test(".slot.env hides the test host's windows, and carries the Big Fish account only when asked")
    func runtimeEnv() throws {
        let dotEnv = ["BIG_FISH_EMAIL": "a@example.com", "BIG_FISH_PASSWORD": "p", "SENTRY_DSN": "https://x"]
        let plain = try RuntimeNeeds.runtimeEnv(RuntimeNeeds(), dotEnv: dotEnv)
        #expect(DotEnv.parse(plain) == ["SECOND_CHANCE_HIDE_TEST_UI": "1"])
        var bigFish = RuntimeNeeds()
        bigFish.bigFishAccount = true
        let withAccount = DotEnv.parse(try RuntimeNeeds.runtimeEnv(bigFish, dotEnv: dotEnv))
        #expect(withAccount["BIG_FISH_EMAIL"] == "a@example.com" && withAccount["BIG_FISH_PASSWORD"] == "p")
        #expect(withAccount["SENTRY_DSN"] == nil)
        #expect(throws: SCError.self) { try RuntimeNeeds.runtimeEnv(bigFish, dotEnv: [:]) }
    }

    @Test("A copy that's arrived is checked for what its run needs")
    func check() {
        var needs = RuntimeNeeds()
        #expect(RuntimeCheckCommand.problems(needs: needs, appExists: true, testsExist: true, steamSignedIn: false, dotEnv: [:]).isEmpty)
        #expect(RuntimeCheckCommand.problems(needs: needs, appExists: true, testsExist: false, steamSignedIn: false, dotEnv: [:]).count == 1)
        needs.build = .app
        #expect(RuntimeCheckCommand.problems(needs: needs, appExists: true, testsExist: false, steamSignedIn: false, dotEnv: [:]).isEmpty)
        needs.steamSignIn = true
        needs.bigFishAccount = true
        #expect(RuntimeCheckCommand.problems(needs: needs, appExists: false, testsExist: false, steamSignedIn: false, dotEnv: [:]).count == 3)
    }

    @Test("Tests built by another Xcode than this Mac's are a problem: they wouldn't load")
    func xcodeMismatch() {
        let needs = RuntimeNeeds()
        func problems(_ built: String?, _ here: String?) -> [String] {
            RuntimeCheckCommand.problems(needs: needs, appExists: true, testsExist: true, steamSignedIn: false, dotEnv: [:],
                                         xcode: (built, here))
        }
        #expect(problems("27B52", "27B52").isEmpty)
        #expect(problems("27B52", "17C529").count == 1)
        #expect(problems(nil, "17C529").isEmpty)
    }

    @Test(".slot.env goes over .env, key by key")
    func dotEnvLayers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sc-runtime-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "A=1\nB=2\n".write(to: root.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        #expect(DotEnv.load(Repo(root: root)) == ["A": "1", "B": "2"])
        try "B=3\nC=4\n".write(to: root.appendingPathComponent(".slot.env"), atomically: true, encoding: .utf8)
        #expect(DotEnv.load(Repo(root: root)) == ["A": "1", "B": "3", "C": "4"])
    }

    @Test("A folder without Tools/sc is a runtime copy; a checkout stays one even with .sc/ staged")
    func runtimeCopyRule() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sc-runtime-copy-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent(".sc"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        #expect(Repo(root: root).isRuntimeCopy)
        try fm.createDirectory(at: root.appendingPathComponent("Tools/sc"), withIntermediateDirectories: true)
        try "// swift-tools-version:6.0\n".write(to: root.appendingPathComponent("Tools/sc/Package.swift"), atomically: true, encoding: .utf8)
        #expect(!Repo(root: root).isRuntimeCopy)
        try "".write(to: root.appendingPathComponent(Repo.runtimeMarker), atomically: true, encoding: .utf8)
        #expect(Repo(root: root).isRuntimeCopy)
    }
}

@Suite("sc steam copy-sign-in")
struct SteamCopySignInTests {
    @Test("The sign-in's session folder is copied whole, replacing one there, into a folder kept private")
    func copy() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("sc-steam-copy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let store = base.appendingPathComponent("store"), carried = base.appendingPathComponent("carried")
        try fm.createDirectory(at: store.appendingPathComponent("session/config"), withIntermediateDirectories: true)
        try Data("token".utf8).write(to: store.appendingPathComponent("session/config/loginusers.vdf"))
        try SteamSignInCopy.copy(from: store, to: carried)
        #expect(try String(contentsOf: carried.appendingPathComponent("session/config/loginusers.vdf"), encoding: .utf8) == "token")
        let mode = try fm.attributesOfItem(atPath: carried.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o700)

        let other = base.appendingPathComponent("other")
        try fm.createDirectory(at: other.appendingPathComponent("session"), withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: other.appendingPathComponent("session/old"))
        try SteamSignInCopy.copy(from: carried, to: other)
        #expect(!fm.fileExists(atPath: other.appendingPathComponent("session/old").path))
        #expect(fm.fileExists(atPath: other.appendingPathComponent("session/config/loginusers.vdf").path))

        #expect(throws: SCError.self) { try SteamSignInCopy.copy(from: base.appendingPathComponent("none"), to: other) }
    }
}

@Suite struct RepoLocateTests {
    @Test("A folder in no repo is said to be so, not walked above / for ever")
    func outsideTheRepo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sc-locate-\(UUID().uuidString)/a/b")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(throws: SCError.self) { try Repo.locate(from: folder) }
    }

    @Test("A runtime copy is found by its marker from a folder inside it")
    func copyByMarker() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sc-locate-\(UUID().uuidString)")
        let inside = root.appendingPathComponent("built-apps")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        FileManager.default.createFile(atPath: root.appendingPathComponent(Repo.runtimeMarker).path, contents: Data())
        #expect(try Repo.locate(from: inside).root.resolvingSymlinksInPath() == root.resolvingSymlinksInPath())
    }
}
