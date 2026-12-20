import Foundation
import Testing
@testable import WineKit

@Suite("Where a Wine program runs")
struct WineDirectoryTests {
    /// `WineServer` finds a session's programs by their working folder, so a
    /// command that names none must still run in the prefix's, or a kill
    /// misses it (a build's `wine reg`, run from wherever sc was, outlived
    /// its session's kill and restarted the server).
    @Test("A command that names no folder runs in the folder the prefix is in")
    func defaultsToThePrefixFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wine-directory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let wrapp = root.appendingPathComponent("Test.app")
        let wine = Wine(wrapp: wrapp)
        let folder = wine.prefix.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("pwd.sh")
        try "pwd -P\n".write(to: script, atomically: true, encoding: .utf8)

        let printed = try await wine.output(of: .script(script, [])).trimmingCharacters(in: .whitespacesAndNewlines)

        #expect(printed == WineServer.realPath(folder))
        #expect(wine.server.isInPrefix(printed))
    }

    @Test("With no folder for the prefix, a command runs in the parent's")
    func noPrefixFolder() {
        let wine = Wine(wrapp: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/Test.app"))
        #expect(wine.defaultDirectory == nil)
    }
}
