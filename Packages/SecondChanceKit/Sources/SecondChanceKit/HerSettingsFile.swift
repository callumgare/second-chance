//
//  HerSettingsFile.swift
//  Shared
//
//  The settings file Her Interactive's later engine loads at every start,
//  kept safe by the wrapp.

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.HerSettingsFile")

/// `Attic.hia`, beside the game's `Debug.LOG` in its folder in Documents:
/// its options and the values every saved game shares, not a saved game
/// (those are files of their own beside it). The game loads it at every
/// start and writes it afresh at every quit, and one it can't read (cut
/// short by a quit while it was being written) stops every start before
/// the game draws anything. That folder outlives a rebuild of the app, so
/// it would stop the game for good.
///
/// So the wrapp keeps a copy of it after every run the game's log says
/// ended cleanly, in the wrapp's own settings rather than the game's
/// folder, and when the log says the game couldn't read it, sets it aside
/// (never deleting it) and puts that copy back, or, with no copy, lets the
/// game start without one, which it does as on a first launch. A copy that
/// fails too is set aside as well, and the game starts without one.
///
/// The file's name and the log's lines about it are the nancy-drew
/// module's data (HerEngineLog+Data.swift).
nonisolated public enum HerSettingsFile {
    /// What the wrapp did about a settings file the game couldn't read: the
    /// report's `settings_file` tag, and what the wrapp, started afresh,
    /// tells the player.
    public enum Repair: String, Sendable, Equatable, CaseIterable {
        /// Set aside, and the copy from the last clean quit put back.
        case restored
        /// Set aside, with no copy to put back (or one that failed too):
        /// the game starts without one, its options as on a first launch.
        case reset
        /// It couldn't be moved: the game is left as it was.
        case couldntMove = "couldnt-move"
    }

    /// Where the wrapp keeps the copy from the last clean quit, in
    /// `wrappSettings` (the wrapp's own `wrapp-settings/`).
    public static func lastGoodCopy(inWrappSettings wrappSettings: URL) -> URL {
        wrappSettings.appendingPathComponent("last-good-game-settings", isDirectory: true)
            .appendingPathComponent(HerEngineLog.settingsFileName)
    }

    /// After a run: keep a copy of the game's settings file, if its log says
    /// this run ended cleanly. Whether it kept one.
    @discardableResult
    public static func keepLastGood(after account: HerEngineLog.Account, inWrappSettings wrappSettings: URL) throws -> Bool {
        guard account.state == .goodExit else { return false }
        let files = FileManager.default
        let settings = account.settingsFile
        guard files.fileExists(atPath: settings.path) else { return false }
        let copy = lastGoodCopy(inWrappSettings: wrappSettings)
        try files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Beside it first, then in its place, so a quit partway never
        // leaves a copy cut short.
        let incoming = copy.deletingLastPathComponent().appendingPathComponent(".\(copy.lastPathComponent).incoming")
        try? files.removeItem(at: incoming)
        try files.copyItem(at: settings, to: incoming)
        if files.fileExists(atPath: copy.path) {
            _ = try files.replaceItemAt(copy, withItemAt: incoming)
        } else {
            try files.moveItem(at: incoming, to: copy)
        }
        return true
    }

    /// The game couldn't read `unreadable`: set it aside, and put back the
    /// copy from the last clean quit, unless that copy is what this launch
    /// started from (`copyFailed`), when it is set aside too.
    public static func repair(_ unreadable: URL, inWrappSettings wrappSettings: URL, copyFailed: Bool,
                              now: Date = Date()) -> Repair {
        let files = FileManager.default
        do {
            let aside = try setAside(unreadable, now: now)
            logger.error("[Game Settings] The game couldn't read its \(unreadable.lastPathComponent): set it aside as \(aside.lastPathComponent)")
        } catch {
            logger.error("[Game Settings] The game couldn't read its \(unreadable.lastPathComponent), and it couldn't be set aside: \(error)")
            return .couldntMove
        }
        let copy = lastGoodCopy(inWrappSettings: wrappSettings)
        guard files.fileExists(atPath: copy.path) else {
            logger.notice("[Game Settings] No copy from a clean quit to put back: the game starts without one")
            return .reset
        }
        if copyFailed {
            do {
                let aside = try setAside(copy, now: now)
                logger.error("[Game Settings] The copy from the last clean quit, put back, failed too: set it aside as \(aside.lastPathComponent)")
            } catch {
                logger.error("[Game Settings] The copy from the last clean quit failed too, and couldn't be set aside: \(error)")
            }
            return .reset
        }
        do {
            try files.copyItem(at: copy, to: unreadable)
            logger.notice("[Game Settings] Put back the copy from the last clean quit")
            return .restored
        } catch {
            logger.error("[Game Settings] Couldn't put back the copy from the last clean quit: \(error)")
            return .reset
        }
    }

    /// Whether `data` is a whole settings file, as far as its layout shows:
    /// a count of values, then each value's name in 64 bytes and its length
    /// in 4, then that many bytes, to the file's end, with nothing over.
    /// Later games put 4 more bytes before the count (0 in every one seen):
    /// either layout will do. An empty file, or one cut short, is not.
    public static func isWellFormed(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        func word(at offset: Int) -> Int? {
            guard offset >= 0, offset + 4 <= bytes.count else { return nil }
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        return [4, 8].contains { start in
            guard let count = word(at: start - 4), count < 10_000 else { return false }
            var offset = start
            for _ in 0..<count {
                guard let length = word(at: offset + 64) else { return false }
                offset += 68 + length
                guard offset <= bytes.count else { return false }
            }
            return offset == bytes.count
        }
    }

    /// What follows the name of a settings file this set aside:
    /// `<name> (unreadable <time>)`.
    public static let setAsideMark = " (unreadable "

    /// Move `file` out of the way, beside where it was, as
    /// `<name> (unreadable <time>)`. Where it went.
    @discardableResult
    static func setAside(_ file: URL, now: Date) throws -> URL {
        let aside = file.deletingLastPathComponent()
            .appendingPathComponent("\(file.lastPathComponent)\(setAsideMark)\(Int(now.timeIntervalSince1970)))")
        try FileManager.default.moveItem(at: file, to: aside)
        return aside
    }
}
