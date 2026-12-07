import Foundation
import Testing
@testable import SecondChanceKit

@Suite("Steam's logs as files")
struct SteamLogFilesTests {
    private func logsFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SteamLogFilesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ text: String, to name: String, in dir: URL, at date: Date) throws {
        let file = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    @Test("Each log's last write, and the ones written within the window, most recent first")
    func recent() throws {
        let dir = try logsFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try write("a\n", to: "bootstrap_log.txt", in: dir, at: now.addingTimeInterval(-300))
        try write("b\n", to: "webhelper.txt", in: dir, at: now.addingTimeInterval(-1))
        try write("c\n", to: "cef_log.txt", in: dir, at: now.addingTimeInterval(-20))
        let writes = SteamLogFiles.writes(in: dir)
        #expect(writes.count == 3)
        #expect(SteamLogFiles.recentlyWritten(writes, now: now) == ["webhelper.txt", "cef_log.txt"])
        #expect(SteamLogFiles.writes(in: dir.appendingPathComponent("missing")).isEmpty)
    }

    @Test("The listing names every log and gives the end of the busiest")
    func listing() throws {
        let dir = try logsFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let lines = (1...100).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try write(lines, to: "webhelper.txt", in: dir, at: now.addingTimeInterval(-1))
        try write("old\n", to: "bootstrap_log.txt", in: dir, at: now.addingTimeInterval(-300))
        let text = SteamLogFiles.listing(in: dir, now: now, tailCount: 1, tailLines: 3)
        #expect(text.contains("bootstrap_log.txt"))
        #expect(text.contains("--- last 3 lines of webhelper.txt ---\nline 98\nline 99\nline 100\n"))
        #expect(!text.contains("--- last 3 lines of bootstrap_log.txt"))
        #expect(SteamLogFiles.listing(in: dir.appendingPathComponent("missing")).contains("empty or missing"))
    }
}
