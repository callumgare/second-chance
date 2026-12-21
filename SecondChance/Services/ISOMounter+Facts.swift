//
//  ISOMounter+Facts.swift
//  SecondChance
//
//  What a failure report can say about an image hdiutil turned down, in
//  fixed words rather than hdiutil's text or a path: what hdiutil said,
//  what the file looks like inside, and what kind of place it's in.
//

import Foundation

extension ISOMounter {
    /// hdiutil's complaint, as one of a few fixed words: `not-recognised`,
    /// `no-mountable-fs`, `permission`, `busy`, `io-error`, `missing`,
    /// `corrupt`, `none` (it said nothing) or `other`.
    nonisolated static func hdiutilReason(_ output: String) -> String {
        let text = output.lowercased()
        let reasons: [(String, [String])] = [
            ("not-recognised", ["not recognised", "not recognized"]),
            ("no-mountable-fs", ["no mountable file system"]),
            ("permission", ["permission denied", "operation not permitted", "not permitted"]),
            ("busy", ["resource busy", "resource temporarily unavailable"]),
            ("io-error", ["input/output error", "i/o error", "device not configured"]),
            ("missing", ["no such file"]),
            ("corrupt", ["corrupt", "checksum"])
        ]
        if let reason = reasons.first(where: { $0.1.contains { text.contains($0) } }) { return reason.0 }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "none" : "other"
    }

    /// What a report can say of a file that didn't mount: what it looks
    /// like inside (`-converted` when it was a raw image or cue sheet
    /// converted first) and where the file the person chose is.
    nonisolated static func found(image: URL, original: URL, converted: URL?) -> DiscImageError.Found {
        DiscImageError.Found(image: imageKind(at: image) + (converted == nil ? "" : "-converted"),
                             location: imageLocation(original))
    }

    /// What the file's first sectors say it is: `raw-cd`, `iso9660`,
    /// `iso9660-udf`, `udf`, `apm` or `apm-iso9660` (a hybrid Mac and PC
    /// disc), `hfs`, `hfs-plus`, `udif` (a Mac disk image), `empty`,
    /// `unreadable` or `unknown`.
    nonisolated static func imageKind(at url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "unreadable" }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 24 * 2048), !head.isEmpty else { return "empty" }
        func has(_ text: String, at offset: Int) -> Bool {
            let bytes = Array(text.utf8)
            let start = head.startIndex + offset
            return head.count >= offset + bytes.count && head[start..<(start + bytes.count)].elementsEqual(bytes)
        }
        if head.prefix(RawCDImage.sync.count).elementsEqual(RawCDImage.sync) { return "raw-cd" }
        let iso = has("CD001", at: 16 * 2048 + 1)
        // UDF's volume recognition sequence follows the ISO descriptors.
        let udf = (16...23).contains { has("NSR02", at: $0 * 2048 + 1) || has("NSR03", at: $0 * 2048 + 1) }
        if has("ER", at: 0) && (has("PM", at: 512) || has("PM", at: 2048)) { return iso ? "apm-iso9660" : "apm" }
        if iso { return udf ? "iso9660-udf" : "iso9660" }
        if udf { return "udf" }
        if has("BD", at: 1024) { return "hfs" }
        if has("H+", at: 1024) || has("HX", at: 1024) { return "hfs-plus" }
        if let size = try? handle.seekToEnd(), size >= 512, (try? handle.seek(toOffset: size - 512)) != nil,
           let trailer = try? handle.read(upToCount: 4), trailer.elementsEqual("koly".utf8) {
            return "udif"
        }
        return "unknown"
    }

    /// What kind of place the file is in: `icloud` (or `icloud-not-local`
    /// while it's only in iCloud), `cloud-storage` (a File Provider such as
    /// Dropbox or Google Drive), `network`, `external`, `internal` or
    /// `unknown`.
    nonisolated static func imageLocation(_ url: URL) -> String {
        let keys: Set<URLResourceKey> = [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .volumeIsLocalKey, .volumeIsInternalKey
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return "unknown" }
        if values.isUbiquitousItem == true {
            return values.ubiquitousItemDownloadingStatus == .current ? "icloud" : "icloud-not-local"
        }
        if url.resolvingSymlinksInPath().path.contains("/Library/CloudStorage/") { return "cloud-storage" }
        if values.volumeIsLocal == false { return "network" }
        switch values.volumeIsInternal {
        case true?: return "internal"
        case false?: return "external"
        case nil: return "unknown"
        }
    }
}
