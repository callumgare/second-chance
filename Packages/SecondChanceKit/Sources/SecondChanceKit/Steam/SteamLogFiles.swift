//
//  SteamLogFiles.swift
//  SecondChanceKit
//
//  Steam's logs folder as files: when each was last written, and a listing
//  with the end of the busiest, for a stalled launch's diagnostics.

import Foundation

/// Steam's `logs/` folder, looked at as files rather than read for what
/// Steam says (`SteamLogs`): which of them are being written tells how far a
/// stalled start got, when its logs still change.
public nonisolated enum SteamLogFiles {
    /// When each log was last written, by file name.
    public static func writes(in logsDir: URL) -> [String: Date] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: logsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var writes: [String: Date] = [:]
        for file in files {
            let resolved = file.resolvingSymlinksInPath()
            if let date = try? resolved.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                writes[file.lastPathComponent] = date
            }
        }
        return writes
    }

    /// The logs written within `window` of `now`, most recent first: what
    /// Steam is busy with.
    public static func recentlyWritten(_ writes: [String: Date], now: Date = Date(), window: TimeInterval = 60) -> [String] {
        writes.filter { now.timeIntervalSince($0.value) <= window }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)
    }

    /// Every log with its size and when it was last written, then the last
    /// `tailLines` lines of each of the `tailCount` most recently written:
    /// a stalled Steam's diagnostics (`steam-logs.txt`). Redacted with the
    /// rest of a report before it's sent: Steam's logs name the account.
    public static func listing(in logsDir: URL, now: Date = Date(), tailCount: Int = 3, tailLines: Int = 40) -> String {
        let writes = writes(in: logsDir)
        guard !writes.isEmpty else { return "Steam's logs folder is empty or missing.\n" }
        let byRecent = writes.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        var text = "Steam's logs, most recently written first (seconds ago, bytes):\n"
        for (name, date) in byRecent {
            let size = (try? logsDir.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            text += String(format: "%8.0fs %10d  %@\n", now.timeIntervalSince(date), size, name)
        }
        for (name, _) in byRecent.prefix(tailCount) {
            text += "\n--- last \(tailLines) lines of \(name) ---\n"
            text += tail(of: logsDir.appendingPathComponent(name), lines: tailLines)
        }
        return text
    }

    /// The last `lines` lines of a file, reading at most its last 64 KB.
    static func tail(of file: URL, lines: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "(unreadable)\n" }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        let start = end > 65_536 ? end - 65_536 : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        var kept = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines + 1)
        if kept.last?.isEmpty == true { kept = kept.dropLast() }
        return kept.suffix(lines).joined(separator: "\n") + "\n"
    }
}
