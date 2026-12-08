//
//  ProgramSample+Files.swift
//  ProgramSample
//
//  A sample written out as the files that are sent, readable by a person
//  looking over what goes: `summary.txt` (what it is, at a glance),
//  `files.json` (every folder, empty ones too, and every file and what
//  was learned of it) and
//  `heads/<path>.hex` (the first bytes kept, as a hex dump).

import Foundation

nonisolated extension ProgramSample {

    public static let summaryFileName = "summary.txt"
    public static let filesFileName = "files.json"
    public static let headsFolderName = "heads"

    /// Write the sample's files into `folder`, with `notes` (what the
    /// program using it knows: what recognising it found) at the top of
    /// the summary. Returns the files written.
    @discardableResult
    public func write(to folder: URL, notes: [(label: String, value: String)] = []) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [URL] = []

        let summaryURL = folder.appendingPathComponent(Self.summaryFileName)
        try Data(summary(notes: notes).utf8).write(to: summaryURL)
        written.append(summaryURL)

        let filesURL = folder.appendingPathComponent(Self.filesFileName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(Listing(self)).write(to: filesURL)
        written.append(filesURL)

        let headsFolder = folder.appendingPathComponent(Self.headsFolderName, isDirectory: true)
        for (path, head) in heads.sorted(by: { $0.key < $1.key }) {
            guard let file = Self.safeURL(for: path + ".hex", in: headsFolder) else { continue }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(Self.hexDump(head).utf8).write(to: file)
            written.append(file)
        }
        return written
    }

    /// `path` under `folder`, or nil if any part of it would leave it.
    static func safeURL(for path: String, in folder: URL) -> URL? {
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) else { return nil }
        return parts.reduce(folder) { $0.appendingPathComponent($1) }
    }

    /// `files.json`: the sample bar the heads, with its caps.
    struct Listing: Encodable {
        struct Caps: Encodable {
            let maxFiles: Int
            let hashBudgetBytes: Int
            let headBytes: Int
            let maxHeads: Int
            let headBudgetBytes: Int
        }
        let root: String
        let rootKind: String
        let volumeName: String?
        let caps: Caps
        let totalBytes: Int
        let filesNotListed: Int
        let filesNotHashed: Int
        let headsLeftOut: Int
        let skippedSystemItems: Int
        let foldersNotListed: Int
        let disc: DiscInfo?
        let protectionTraces: [ProtectionTrace]
        let folders: [Folder]
        let files: [Entry]

        init(_ sample: ProgramSample) {
            root = sample.rootName
            rootKind = sample.rootKind.rawValue
            volumeName = sample.volumeName
            caps = Caps(maxFiles: sample.limits.maxFiles, hashBudgetBytes: sample.limits.hashBudget,
                        headBytes: sample.limits.headBytes, maxHeads: sample.limits.maxHeads,
                        headBudgetBytes: sample.limits.headBudget)
            totalBytes = sample.totalBytes
            filesNotListed = sample.filesNotListed
            filesNotHashed = sample.filesNotHashed
            headsLeftOut = sample.headsLeftOut
            skippedSystemItems = sample.skippedSystemItems
            foldersNotListed = sample.foldersNotListed
            disc = sample.disc
            protectionTraces = sample.protectionTraces
            folders = sample.folders
            files = sample.entries
        }
    }

    /// What the sample is, at a glance: for whoever reads it to add the
    /// program, and for the person deciding whether to send it.
    public func summary(notes: [(label: String, value: String)] = []) -> String {
        var lines: [String] = []
        for note in notes {
            lines.append("\(note.label): \(note.value)")
        }
        if !notes.isEmpty { lines.append("") }
        lines.append("Chosen: \(rootName) (\(rootKind.rawValue))")
        if let volumeName { lines.append("Volume name: \(volumeName)") }
        let listed = entries.filter { $0.kind != "link" }.count
        lines.append("Files: \(listed + filesNotListed), \(Self.byteCount(totalBytes))")
        if rootKind != .file {
            let empty = folders.filter(\.empty).count
            lines.append("Folders: \(folders.count + foldersNotListed), \(empty) of them empty")
        }
        let dates = entries.compactMap { $0.modified.map { String($0.prefix(10)) } }.sorted()
        if let first = dates.first, let last = dates.last {
            lines.append(first == last ? "Files changed: \(first)" : "Files changed: \(first) to \(last)")
        }
        if filesNotListed > 0 { lines.append("Not listed (more than \(limits.maxFiles) files): \(filesNotListed)") }
        if foldersNotListed > 0 { lines.append("Folders not listed (more than \(limits.maxFiles)): \(foldersNotListed)") }
        if filesNotHashed > 0 { lines.append("Not hashed whole (past \(Self.byteCount(limits.hashBudget)) read): \(filesNotHashed)") }
        if headsLeftOut > 0 { lines.append("First bytes left out (past \(limits.maxHeads) files or \(Self.byteCount(limits.headBudget))): \(headsLeftOut)") }

        if let disc { lines += [""] + Self.discLines(disc) }

        if rootKind != .file {
            let top = Set(entries.map { entry in
                entry.path.split(separator: "/").count > 1
                    ? String(entry.path.split(separator: "/")[0]) + "/" : entry.path
            } + folders.filter { !$0.path.contains("/") }.map { $0.path + "/" })
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            lines += ["", "At the top:"] + top.prefix(60).map { "  \($0)" }
            if top.count > 60 { lines.append("  … and \(top.count - 60) more") }

            let empty = folders.filter(\.empty)
            if !empty.isEmpty {
                lines += ["", "Empty folders:"] + empty.prefix(60).map { "  \($0.path)/" }
                if empty.count > 60 { lines.append("  … and \(empty.count - 60) more") }
            }
        }

        let families = Set(entries.flatMap { $0.analysis?.installerFamilies ?? [] }).sorted()
        if !families.isEmpty { lines += ["", "Installer makers' marks: \(families.joined(separator: ", "))"] }

        let programs = entries.filter { $0.kind == FileKind.pe.rawValue || $0.kind == FileKind.ne.rawValue }
        if !programs.isEmpty {
            lines += ["", "Windows programs:"]
            for entry in programs.prefix(80) {
                var bits = [entry.path, Self.byteCount(entry.size)]
                let strings = entry.analysis?.versionStrings ?? [:]
                for key in ["ProductName", "FileDescription", "CompanyName", "ProductVersion"] {
                    if let value = strings[key], !value.isEmpty { bits.append("\(key)=\(value)") }
                }
                // Another language's table naming the product otherwise.
                for (key, table) in (entry.analysis?.versionTables ?? [:]).sorted(by: { $0.key < $1.key }) {
                    if let name = table["ProductName"], name != strings["ProductName"] { bits.append("ProductName[\(key)]=\(name)") }
                }
                if let languages = entry.analysis?.languageNames, !languages.isEmpty {
                    bits.append("languages=\(languages.joined(separator: ","))")
                }
                if let module = entry.analysis?.neModuleName { bits.append("module=\(module)") }
                if let protection = entry.analysis?.copyProtection { bits.append("protection=\(protection)") }
                lines.append("  " + bits.joined(separator: "  "))
            }
            if programs.count > 80 { lines.append("  … and \(programs.count - 80) more") }
        }

        let msis = entries.compactMap { entry in entry.analysis?.msiSubject.map { (entry.path, $0) } }
        if !msis.isEmpty { lines += ["", "MSI subjects:"] + msis.map { "  \($0.0): \($0.1)" } }

        lines += installerLines()
        lines += protectionLines()
        lines += engineLines()

        let autoruns = entries.compactMap { entry in entry.analysis?.autorun.map { (entry.path, $0) } }
        for (path, keys) in autoruns {
            lines += ["", "\(path):"] + keys.sorted { $0.key < $1.key }.map { "  \($0.key)=\($0.value)" }
        }

        let macFiles = entries.compactMap { entry in entry.analysis?.mac.map { (entry.path, $0) } }
        if !macFiles.isEmpty {
            lines += ["", "Mac files:"]
            for (path, info) in macFiles.prefix(80) {
                lines.append("  \(path)  type=\(info.type ?? "-") creator=\(info.creator ?? "-")"
                             + (info.resourceForkSize.map { "  resource fork \(Self.byteCount($0))" } ?? "")
                             + (info.versions.map { "  vers=\($0.joined(separator: " / "))" } ?? "")
                             + (info.resourceTypes.map { "  resources=\($0.prefix(20).joined(separator: ","))" } ?? ""))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// What installers' own files say: MSIs' properties, InstallShield
    /// headers' file groups and components, `setup.ini`'s settings, and
    /// which answer and registry files there are (their text is in
    /// `files.json`).
    func installerLines() -> [String] {
        var lines: [String] = []
        for entry in entries {
            guard let analysis = entry.analysis else { continue }
            if let properties = analysis.msiProperties {
                lines.append("  \(entry.path): " + properties.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                    .joined(separator: "  "))
            }
            if let header = analysis.installShield {
                lines.append("  \(entry.path): InstallShield \(header.version)")
                let groups = header.fileGroups ?? [], components = header.components ?? []
                if !groups.isEmpty {
                    lines.append("    file groups: " + groups.prefix(30).joined(separator: ", ")
                                 + (groups.count > 30 ? " … and \(groups.count - 30) more" : ""))
                }
                if !components.isEmpty {
                    lines.append("    components: " + components.prefix(30).joined(separator: ", ")
                                 + (components.count > 30 ? " … and \(components.count - 30) more" : ""))
                }
            }
            if let text = analysis.text {
                let name = entry.path.lowercased()
                if name.hasSuffix("setup.ini") {
                    let settings = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { $0.contains("=") && !$0.hasPrefix(";") }
                    lines.append("  \(entry.path):")
                    lines += settings.prefix(20).map { "    \($0)" }
                    if settings.count > 20 { lines.append("    … and \(settings.count - 20) more") }
                } else {
                    let what = name.hasSuffix(".iss") ? "an answer file" : "a registry file"
                    lines.append("  \(entry.path): \(what), \(text.count) characters in files.json")
                }
            }
        }
        return lines.isEmpty ? [] : ["", "Installers' own files:"] + lines.prefix(200)
    }

    /// Signs of a copy protection: programs wrapped in one, files one
    /// leaves by name, files hidden, and files that couldn't be read.
    func protectionLines() -> [String] {
        var lines: [String] = []
        for entry in entries {
            if let protection = entry.analysis?.copyProtection { lines.append("  \(entry.path): wrapped in \(protection)") }
        }
        lines += protectionTraces.map { "  \($0.path): left by \($0.protection)" }
        let hidden = entries.filter { $0.hidden == true }.count + folders.filter { $0.hidden == true }.count
        if hidden > 0 { lines.append("  Flagged hidden: \(hidden)") }
        let unreadable = entries.filter { $0.unreadable != nil }.count
        if unreadable > 0 { lines.append("  Couldn't be read: \(unreadable)") }
        return lines.isEmpty ? [] : ["", "Copy protection signs:"] + lines.prefix(100)
    }

    /// The engines the files show signs of, each with how many files and
    /// the first: programs' imports and marks, engines' data files.
    func engineLines() -> [String] {
        let mediaKinds: Set<FileKind> = [.bink, .smacker, .flash, .quickTime, .midi, .voc, .iff, .ogg]
        var found: [String: (count: Int, first: String)] = [:]
        for entry in entries {
            var signs = entry.analysis?.engineSigns ?? []
            if let kind = FileKind(rawValue: entry.kind), mediaKinds.contains(kind), !signs.contains(kind.rawValue) {
                signs.append(kind.rawValue)
            }
            for sign in signs {
                let seen = found[sign]
                found[sign] = ((seen?.count ?? 0) + 1, seen?.first ?? entry.path)
            }
        }
        guard !found.isEmpty else { return [] }
        return ["", "Engine signs:"] + found.sorted { $0.key < $1.key }.map { sign, seen in
            seen.count == 1 ? "  \(sign): \(seen.first)" : "  \(sign): \(seen.count) files, first \(seen.first)"
        }
    }

    /// The disc's own headers and tracks, a line each.
    static func discLines(_ disc: DiscInfo) -> [String] {
        var lines = ["Disc:"]
        var from = "  Read from: \(disc.from)"
        if let name = disc.imageName { from += " (\(name)\(disc.imageFormat.map { ", \($0)" } ?? ""))" }
        lines.append(from)
        if let fileSystem = disc.fileSystem { lines.append("  File system: \(fileSystem)") }
        if let unreadable = disc.unreadable { lines.append("  The disc's own sectors couldn't be read: \(unreadable)") }
        func describe(_ label: String, _ descriptor: DiscInfo.VolumeDescriptor?) {
            guard let descriptor else { return }
            let fields: [(String, String?)] = [
                ("volume", descriptor.volumeID), ("set", descriptor.volumeSetID),
                ("publisher", descriptor.publisherID), ("preparer", descriptor.dataPreparerID),
                ("application", descriptor.applicationID), ("system", descriptor.systemID),
                ("created", descriptor.created), ("modified", descriptor.modified),
            ]
            let bits = fields.compactMap { field in field.1.map { "\(field.0)=\($0)" } }
            lines.append("  \(label): " + (bits.isEmpty ? "(blank)" : bits.joined(separator: "  ")))
        }
        describe("ISO 9660", disc.primary)
        describe("Joliet", disc.joliet)
        if disc.bootable == true { lines.append("  Bootable (El Torito)") }
        if let mac = disc.mac {
            let bits = [mac.name.map { "name=\($0)" }, mac.created.map { "created=\($0)" },
                        mac.modified.map { "modified=\($0)" }, mac.partition.map { "partition=\($0)" }].compactMap { $0 }
            lines.append("  Mac side (\(mac.kind)): " + bits.joined(separator: "  "))
        }
        if let tracks = disc.tracks {
            lines.append("  Tracks (\(disc.trackSource ?? "?")): \(tracks.count)")
            for track in tracks.prefix(99) {
                let length = track.seconds.map { String(format: "%d:%02d", Int($0) / 60, Int($0) % 60) } ?? "?"
                lines.append("    \(track.number): \(track.kind), \(length)")
            }
        }
        if let hidden = disc.hiddenPaths { lines.append("  Hidden on the ISO 9660 side: \(hidden.count)") }
        if let associated = disc.associatedPaths {
            lines.append("  Associated files (a Mac file's resource fork): \(associated.count)")
        }
        if let media = disc.media {
            lines.append("  Media: " + media.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "  "))
        }
        return lines
    }

    static func byteCount(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// `xxd`'s layout: offset, 16 bytes in hex, then those printable as text.
    public static func hexDump(_ data: Data) -> String {
        var out = ""
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let row = bytes[offset..<min(offset + 16, bytes.count)]
            var hex = ""
            for (index, byte) in row.enumerated() {
                hex += String(format: "%02x", byte)
                if index % 2 == 1 { hex += " " }
            }
            let text = String(row.map { (0x20..<0x7F).contains($0) ? Character(UnicodeScalar($0)) : "." })
            out += String(format: "%08x: ", offset) + hex.padding(toLength: 40, withPad: " ", startingAt: 0) + " " + text + "\n"
            offset += 16
        }
        return out
    }
}
