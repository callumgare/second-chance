//
//  StartupFiles.swift
//  Shared
//
//  The files a program reads by itself as it starts, as its bundle names
//  them (a volume's `startup-files`): Her games' `Attic.hia` and `.INI`,
//  never the person's saves. One the game can't read can stop every start,
//  and outlives a rebuild of its app, so a detailed failure report lists
//  them (docs/failure-reports.md#the-games-start-up-files).

import CryptoKit
import Foundation
import Logging
import WrappFormat

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.StartupFiles")

nonisolated public struct StartupFiles: Sendable, Equatable {

    /// A volume and the globs of its start-up files.
    public struct Place: Sendable, Equatable {
        /// The volume's name, which a listed file's path starts with.
        public let name: String
        public let root: URL
        public let patterns: [String]

        public init(name: String, root: URL, patterns: [String]) {
            self.name = name
            self.root = root
            self.patterns = patterns
        }
    }

    public let places: [Place]

    public init(places: [Place]) {
        self.places = places
    }

    /// The start-up files a wrapp's lock records, in the stores `layout`
    /// keeps its volumes in.
    public init(volumes: [VolumeRule], layout: UserFilesLayout) {
        places = volumes.compactMap { volume in
            guard let patterns = volume.startupFiles, !patterns.isEmpty else { return nil }
            return Place(name: volume.name, root: layout.volume(volume.name), patterns: patterns)
        }
    }

    public var isEmpty: Bool { places.isEmpty }

    /// Whether a file is whole, where its kind is known.
    public enum Check: String, Sendable, Equatable {
        case wellFormed = "well-formed"
        /// Cut short, empty, or not laid out as its kind is.
        case malformed
        /// It couldn't be read at all.
        case unreadable
        /// Its kind has no check.
        case unchecked
    }

    /// One file, as a report lists it.
    public struct Entry: Sendable, Equatable {
        /// `<volume>/<path in it>`.
        public let path: String
        public let url: URL
        public let size: Int
        public let modified: Date?
        /// Hex; nil when it couldn't be read.
        public let sha256: String?
        public let check: Check
    }

    /// Every start-up file there is, by path, a settings file the wrapp
    /// set aside as unreadable (`HerSettingsFile.setAside`) included, as
    /// it is the one that stopped the game. `limit` bounds the walk of a
    /// volume holding many saves.
    public func list(limit: Int = 5000) -> [Entry] {
        var entries: [Entry] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        for place in places {
            let root = place.root.resolvingSymlinksInPath()
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
            var seen = 0
            for case let url as URL in walker {
                seen += 1
                if seen > limit {
                    logger.warning("Stopped looking for start-up files in \(place.name) after \(limit) files")
                    break
                }
                let values = try? url.resourceValues(forKeys: Set(keys))
                guard values?.isRegularFile == true else { continue }
                let relative = String(url.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
                guard Self.matches(relative, place.patterns) else { continue }
                entries.append(Self.entry(url, path: "\(place.name)/\(relative)", size: values?.fileSize ?? 0,
                                          modified: values?.contentModificationDate))
            }
        }
        return entries.sorted { $0.path < $1.path }
    }

    /// Whether `path` is one of `patterns`, case aside, or such a file set
    /// aside as unreadable.
    static func matches(_ path: String, _ patterns: [String]) -> Bool {
        let lowered = path.lowercased()
        let aside = HerSettingsFile.setAsideMark.lowercased()
        return patterns.contains { pattern in
            let pattern = pattern.lowercased()
            return fnmatch(pattern, lowered, FNM_PATHNAME) == 0
                || fnmatch(pattern + aside + "*)", lowered, FNM_PATHNAME) == 0
        }
    }

    static func entry(_ url: URL, path: String, size: Int, modified: Date?) -> Entry {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            logger.warning("Couldn't read the start-up file \(path): \(error.localizedDescription)")
            return Entry(path: path, url: url, size: size, modified: modified, sha256: nil, check: .unreadable)
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return Entry(path: path, url: url, size: data.count, modified: modified, sha256: hash,
                     check: check(data, name: url.lastPathComponent))
    }

    /// The check for a file named `name`: a Her settings file's layout, or
    /// an `.ini`'s lines.
    static func check(_ data: Data, name: String) -> Check {
        var name = name.lowercased()
        if let mark = name.range(of: HerSettingsFile.setAsideMark.lowercased()) {
            name = String(name[..<mark.lowerBound])
        }
        if name == HerEngineLog.settingsFileName.lowercased() {
            return HerSettingsFile.isWellFormed(data) ? .wellFormed : .malformed
        }
        if name.hasSuffix(".ini") {
            return isWellFormedINI(data) ? .wellFormed : .malformed
        }
        return .unchecked
    }

    /// Every line blank, a comment, a `[section]` or a `key=value`, in a
    /// file with some text and no NUL (what a cut-short write leaves).
    static func isWellFormedINI(_ data: Data) -> Bool {
        guard !data.isEmpty, !data.contains(0) else { return false }
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
        var sawAny = false
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            guard (line.hasPrefix("[") && line.hasSuffix("]")) || line.contains("=") else { return false }
            sawAny = true
        }
        return sawAny
    }

    /// What a basic report says of them, in fixed words: `missing` when
    /// none is there, `unreadable` when one can't be read or isn't whole,
    /// otherwise `ok`.
    public enum Status: String, Sendable, Equatable {
        case ok, missing, unreadable
    }

    public static func status(of entries: [Entry]) -> Status {
        if entries.isEmpty { return .missing }
        return entries.contains { $0.check == .unreadable || $0.check == .malformed } ? .unreadable : .ok
    }

    /// The listing a detailed report carries: each file's path, size, when
    /// it changed, SHA-256 and check, and whether the report holds it.
    public static func listing(_ entries: [Entry], included: Set<String> = []) -> String {
        var text = "The files the game reads by itself as it starts: its settings, never saved games.\n"
        if entries.isEmpty { return text + "\nNone of them is there.\n" }
        let iso = ISO8601DateFormatter()
        for entry in entries {
            text += "\n\(entry.path)\n"
            text += "  \(entry.size) bytes, changed \(entry.modified.map(iso.string(from:)) ?? "?"), \(entry.check.rawValue)\n"
            text += "  sha256 \(entry.sha256 ?? "-")\n"
            if included.contains(entry.path) { text += "  its contents are in this report\n" }
        }
        return text
    }
}
