//
//  HerEngineLog.swift
//  Shared
//
//  The log Her Interactive's later engine writes about its own run.

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.HerEngineLog")

/// `Debug.LOG`, which the games from Tomb of the Lost Queen on write to their
/// folder in Documents, afresh on every launch.
///
/// Those games' exit codes are meaningless: the engine's `ExitInstance` ends in
/// MFC's, which returns the `wParam` of the last message MFC itself handled.
/// The games run their own message loop, so that is whatever message happened
/// to pass through last — 1 on most quits, 0 on some, the same clean quit
/// either way. The log's last word is the game's own verdict: it writes
/// `ExitInstance(), good exit...` once its cleanup is done, and a run that
/// crashes on the way out never gets there.
///
/// The log's name and its last line are the nancy-drew module's data
/// (HerEngineLog+Data.swift).
nonisolated public enum HerEngineLog {
    /// Whether a log's contents say the game finished its cleanup.
    static func reportsCleanExit(_ contents: String) -> Bool {
        contents.split(whereSeparator: \.isNewline).contains { $0.hasSuffix(cleanExitLine) }
    }

    /// What the game's log says about a launch that ended badly: whether this
    /// launch wrote it and got through its cleanup, where it stops, and what
    /// else is in the game's folder in Documents. The folder outlives a
    /// rebuild of the wrapp, so a file in it the game can no longer read
    /// (its own autosave, `Attic.hia`, which it loads on every start) keeps
    /// it from starting however often the app is made again.
    public struct Account: Sendable, Equatable {
        public enum State: String, Sendable {
            /// Written this launch, ending in the game's good exit.
            case goodExit = "good-exit"
            /// Written this launch, stopping before the game's cleanup
            /// finished: the last lines say how far it got.
            case stopped
            /// Left by an earlier launch: this one ended before the engine
            /// began its log (Wine, a DLL, the exe itself).
            case earlier
        }
        public struct File: Sendable, Equatable {
            public let name: String
            public let size: Int
            public let modified: Date?
        }
        public let state: State
        public let log: URL
        /// The log's last lines.
        public let tail: [String]
        /// Every file in the game's folder, the log included, by name.
        public let files: [File]

        /// How many of the log's last lines an account keeps.
        static let tailLength = 20
    }

    /// The game's log in `documents` and what it says of a launch started at
    /// `since`; nil for a game that keeps no such log.
    public static func account(inDocuments documents: URL, since: Date) -> Account? {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: documents.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)) ?? []
        let logs = folders.compactMap { folder -> (URL, Date)? in
            let log = folder.appendingPathComponent(fileName)
            guard let modified = (try? log.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            else { return nil }
            return (log, modified)
        }
        // The newest, should a game have left more than one folder with one.
        guard let (log, modified) = logs.max(by: { $0.1 < $1.1 }) else { return nil }
        let contents = (try? Data(contentsOf: log)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let state: Account.State = modified < since ? .earlier : reportsCleanExit(contents) ? .goodExit : .stopped
        let lines = contents.split(whereSeparator: \.isNewline).map(String.init)
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let names = (try? FileManager.default.contentsOfDirectory(
            at: log.deletingLastPathComponent(), includingPropertiesForKeys: keys)) ?? []
        let files = names.compactMap { url -> Account.File? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return Account.File(name: url.lastPathComponent, size: values.fileSize ?? 0, modified: values.contentModificationDate)
        }.sorted { $0.name < $1.name }
        return Account(state: state, log: log, tail: Array(lines.suffix(Account.tailLength)), files: files)
    }

    /// The autosave this launch's log says the game couldn't read: the line
    /// after it began loading it says it failed. Nil when the log says
    /// nothing of the kind, or isn't this launch's.
    public static func unreadableAutosave(in account: Account) -> URL? {
        guard account.state == .stopped,
              let loading = account.tail.lastIndex(where: { $0.contains(autosaveLoadingLine) }),
              loading + 1 < account.tail.count,
              account.tail[loading + 1].contains(autosaveFailedLine) else { return nil }
        let autosave = account.log.deletingLastPathComponent().appendingPathComponent(autosaveName)
        return FileManager.default.fileExists(atPath: autosave.path) ? autosave : nil
    }

    /// Move an autosave the game can't read out of its way, beside where it
    /// was and never deleted: the game writes a fresh one at its next quit.
    /// Where it went.
    @discardableResult
    public static func setAside(_ autosave: URL, now: Date = Date()) throws -> URL {
        let aside = autosave.deletingLastPathComponent()
            .appendingPathComponent("\(autosave.lastPathComponent) (unreadable \(Int(now.timeIntervalSince1970)))")
        try FileManager.default.moveItem(at: autosave, to: aside)
        return aside
    }

    /// The game's log in one of `documents`' folders, written since `since`
    /// and reporting a clean exit — nil when there is none, including for
    /// every game that doesn't keep this log.
    public static func cleanExitLog(inDocuments documents: URL, since: Date) -> URL? {
        // A wrapp's Documents is a link to its saves, and listing a link
        // fails with "Not a directory" rather than following it.
        let folders: [URL]
        do {
            folders = try FileManager.default.contentsOfDirectory(at: documents.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)
        } catch {
            logger.debug("No game log to check: can't list \(documents.path): \(error.localizedDescription)")
            return nil
        }
        for folder in folders {
            let log = folder.appendingPathComponent(fileName)
            guard let modified = (try? log.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  modified >= since,
                  let data = try? Data(contentsOf: log) else { continue }
            if reportsCleanExit(String(decoding: data, as: UTF8.self)) {
                return log
            }
        }
        return nil
    }
}
