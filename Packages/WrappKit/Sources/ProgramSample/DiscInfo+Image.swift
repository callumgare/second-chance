//
//  DiscInfo+Image.swift
//  ProgramSample
//
//  Reading a disc's own headers from its image, or from any source of its
//  sectors: the volume descriptors from sector 16 (ECMA-119 has their
//  layout), an HFS or HFS+ header at 1024 bytes, in the Apple partition
//  map's HFS partition when the disc has one, and the ISO 9660 tree's
//  hidden and associated flags. A raw image (2352 or 2448-byte sectors, a
//  BIN, IMG or MDF) is read through its sectors' 2048 bytes of data, and a
//  cue sheet gives the tracks and the file its data track is in. Every
//  read is bounds-checked and every walk capped.

import ClassicMacFormats
import Foundation
import WindowsFormats

nonisolated extension DiscInfo {

    /// What the image at `url` says of the disc: an ISO, a raw image, a
    /// cue sheet and the files it names, or a Mac disc image.
    public static func ofImage(_ url: URL) -> DiscInfo {
        var info = DiscInfo(from: "image")
        info.imageName = url.lastPathComponent
        if url.pathExtension.lowercased() == "cue" {
            info.readCue(url)
            return info
        }
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else {
            info.unreadable = "image-not-readable"
            return info
        }
        let (source, format) = Self.userData(of: data)
        info.imageFormat = format
        if format != "unknown" {
            // A lone image is its one data track.
            let sectorSize = format == "raw-2448" ? 2448 : format == "raw-2352" ? 2352 : 2048
            let sectors = data.count / sectorSize
            info.tracks = [Track(number: 1, kind: Self.dataMode(of: data, at: 0) ?? "data", startSector: 0,
                                 sectors: sectors, seconds: Double(sectors) / 75)]
            info.trackSource = "image"
        }
        if !info.read(source) { info.unreadable = "no-known-header" }
        return info
    }

    /// A data track's 2048-byte sectors in `data`, by its first bytes: a
    /// raw image's sync pattern and the sector length after it, or the
    /// bytes as they are.
    static func userData(of data: any ByteSource) -> (source: any ByteSource, format: String) {
        guard let head = data.read(0..<min(data.count, 2448 + 12)), head.count >= 16,
              head.prefix(12).elementsEqual(Self.sync) else {
            let isISO = data.read(0x8001..<0x8006) == Data("CD001".utf8)
            let isMac = [0x4244, 0x482B, 0x4858].contains(data.be16(at: 1024) ?? 0) || data.be16(at: 0) == 0x4552
            return (data, isISO || isMac ? "iso" : "unknown")
        }
        let sectorSize = head.count >= 2448 + 12 && head.subdata(checked: 2448..<2460)?.elementsEqual(Self.sync) == true
            && head.subdata(checked: 2352..<2364)?.elementsEqual(Self.sync) != true ? 2448 : 2352
        let dataOffset = head.be8(at: 15) == 2 ? 24 : 16
        return (CookedSectors(base: data, sectorSize: sectorSize, dataOffset: dataOffset), "raw-\(sectorSize)")
    }

    static let sync: [UInt8] = [0x00] + Array(repeating: 0xFF, count: 10) + [0x00]

    /// A raw sector's mode, from its header: `mode1`, `mode2`; nil if the
    /// sector at `offset` isn't a raw one.
    static func dataMode(of data: any ByteSource, at offset: Int) -> String? {
        guard let head = data.read(offset..<(offset + 16)), head.prefix(12).elementsEqual(sync) else { return nil }
        switch head.be8(at: 15) {
        case 1: return "mode1"
        case 2: return "mode2"
        default: return "data"
        }
    }

    // MARK: - Cue sheets

    private mutating func readCue(_ url: URL) {
        imageFormat = "cue"
        guard let text = TextFile.text(of: url) else {
            unreadable = "image-not-readable"
            return
        }
        let folder = url.deletingLastPathComponent()
        let cue = CueSheet(text)
        var sizes: [String: Int] = [:]
        var files: [String: URL] = [:]
        for name in Set(cue.entries.map(\.file)) {
            guard let file = Self.file(named: name, in: folder) else { continue }
            files[name] = file
            sizes[name] = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? nil
        }
        tracks = cue.tracks(fileSizes: sizes).nilIfEmpty
        trackSource = "cue"

        guard let first = cue.entries.first(where: { $0.type != "AUDIO" }) else {
            // An audio CD's image: no file system to read.
            return
        }
        guard let fileURL = files[first.file], let data = try? Data(contentsOf: fileURL, options: .alwaysMapped) else {
            unreadable = "image-not-readable"
            return
        }
        let size = CueSheet.sectorSize(of: first.type)
        let track = ByteSlice(data, offset: first.start * size)
        let source: any ByteSource = size == 2048 ? track : Self.userData(of: track).source
        if !read(source) { unreadable = "no-known-header" }
    }

    /// The file a cue sheet names, beside it; by its name's case alone if
    /// it has to be, as sheets made on Windows don't mind case.
    static func file(named name: String, in folder: URL) -> URL? {
        let leaf = (name.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        let exact = folder.appendingPathComponent(leaf)
        if FileManager.default.fileExists(atPath: exact.path) { return exact }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.first { $0.lowercased() == leaf.lowercased() }.map { folder.appendingPathComponent($0) }
    }

    // MARK: - Headers

    /// Read every header `source`, a disc's 2048-byte sectors, has.
    /// Returns false when it has none this knows.
    @discardableResult
    mutating func read(_ source: any ByteSource) -> Bool {
        readDescriptors(source)
        readMacVolume(source)
        return primary != nil || joliet != nil || mac != nil
    }

    private mutating func readDescriptors(_ source: any ByteSource) {
        var root: (extent: Int, length: Int, blockSize: Int)?
        for sector in 16..<64 {
            guard let descriptor = source.read((sector * 2048)..<(sector * 2048 + 2048)),
                  descriptor.subdata(checked: 1..<6) == Data("CD001".utf8), let type = descriptor.be8(at: 0) else { break }
            switch type {
            case 0:
                if descriptor.subdata(checked: 7..<30) == Data("EL TORITO SPECIFICATION".utf8) { bootable = true }
            case 1 where primary == nil:
                primary = Self.volumeDescriptor(descriptor, wide: false)
                if let extent = descriptor.u32(at: 156 + 2), let length = descriptor.u32(at: 156 + 10),
                   let blockSize = descriptor.u16(at: 128), [512, 1024, 2048].contains(blockSize) {
                    root = (extent, length, blockSize)
                }
            case 2:
                if let escape = descriptor.subdata(checked: 88..<91),
                   [Data("%/@".utf8), Data("%/C".utf8), Data("%/E".utf8)].contains(escape), joliet == nil {
                    joliet = Self.volumeDescriptor(descriptor, wide: true)
                }
            default:
                break
            }
            if type == 255 { break }
        }
        if let root { readFlags(source, root: root) }
    }

    static func volumeDescriptor(_ data: Data, wide: Bool) -> VolumeDescriptor {
        func text(_ range: Range<Int>) -> String? {
            guard let bytes = data.subdata(checked: range) else { return nil }
            let string: String
            if wide {
                let units = stride(from: 0, to: bytes.count - 1, by: 2).compactMap { bytes.be16(at: $0) }.map(UInt16.init)
                string = String(decoding: units, as: UTF16.self)
            } else {
                string = String(data: bytes, encoding: .isoLatin1) ?? ""
            }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            return trimmed.isEmpty ? nil : trimmed
        }
        return VolumeDescriptor(
            systemID: text(8..<40), volumeID: text(40..<72), volumeSetID: text(190..<318),
            publisherID: text(318..<446), dataPreparerID: text(446..<574), applicationID: text(574..<702),
            copyrightFile: text(702..<739), abstractFile: text(739..<776), bibliographicFile: text(776..<813),
            created: isoDate(data, at: 813), modified: isoDate(data, at: 830),
            expires: isoDate(data, at: 847), effective: isoDate(data, at: 864),
            volumeBlocks: data.u32(at: 80), blockSize: data.u16(at: 128))
    }

    /// ECMA-119's 17-byte date: 16 ASCII digits (year to hundredths), then
    /// the zone in quarter hours from GMT. Nil when unset (all zeros).
    static func isoDate(_ data: Data, at offset: Int) -> String? {
        guard let bytes = data.subdata(checked: offset..<(offset + 17)),
              let digits = String(data: bytes.prefix(16), encoding: .ascii),
              digits.allSatisfy(\.isNumber), !digits.allSatisfy({ $0 == "0" }),
              let zone = bytes.last else { return nil }
        let characters = Array(digits)
        func part(_ range: Range<Int>) -> String { String(characters[range]) }
        let quarters = Int(Int8(bitPattern: zone))
        let sign = quarters < 0 ? "-" : "+"
        let minutes = abs(quarters) * 15
        return "\(part(0..<4))-\(part(4..<6))-\(part(6..<8))T\(part(8..<10)):\(part(10..<12)):\(part(12..<14))"
            + String(format: "%@%02d:%02d", sign, minutes / 60, minutes % 60)
    }

    private mutating func readMacVolume(_ source: any ByteSource) {
        if let volume = Self.macVolume(source) {
            mac = volume
            return
        }
        guard let map = ApplePartitionMap(source: source) else { return }
        applePartitions = map.partitions.prefix(32).map { "\($0.name) (\($0.type))" }
        for partition in map.partitions where partition.type.hasPrefix("Apple_HFS") {
            if var volume = Self.macVolume(ByteSlice(source, offset: partition.offset, count: partition.length)) {
                volume.partition = partition.type
                mac = volume
                return
            }
        }
    }

    /// The HFS master directory block or HFS+ volume header at 1024 bytes.
    static func macVolume(_ source: any ByteSource) -> MacVolume? {
        guard let header = source.read(1024..<1536), let signature = header.be16(at: 0) else { return nil }
        switch signature {
        case 0x4244:  // "BD"
            let wrapped = header.be16(at: 124) == 0x482B
            return MacVolume(kind: wrapped ? "hfs+ in hfs" : "hfs", name: header.pascalString(at: 36, maxLength: 27),
                             created: macDate(header.be32(at: 2)), modified: macDate(header.be32(at: 6)),
                             backedUp: macDate(header.be32(at: 64)))
        case 0x482B, 0x4858:  // "H+", "HX"
            return MacVolume(kind: signature == 0x482B ? "hfs+" : "hfsx", name: nil,
                             created: macDate(header.be32(at: 16)), modified: macDate(header.be32(at: 20)),
                             backedUp: macDate(header.be32(at: 24)))
        default:
            return nil
        }
    }

    /// Seconds from the start of 1904, which the Mac counted in local
    /// time, so written without a zone. Nil for 0, never set.
    static func macDate(_ seconds: Int?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(seconds) - 2_082_844_800)
        return localDateFormatter.string(from: date)
    }

    private static let localDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    // MARK: - Hidden and associated files

    /// The ISO 9660 tree's files flagged hidden (bit 0) or associated (bit
    /// 2), by their paths without the `;1` version.
    private mutating func readFlags(_ source: any ByteSource, root: (extent: Int, length: Int, blockSize: Int)) {
        var hidden: [String] = [], associated: [String] = []
        var visited: Set<Int> = []
        var records = 0
        var stack: [(extent: Int, length: Int, path: String, depth: Int)] = [(root.extent, root.length, "", 0)]
        walk: while let folder = stack.popLast() {
            let start = folder.extent * root.blockSize
            guard folder.depth < 32, visited.insert(folder.extent).inserted, folder.length < 16 << 20,
                  let bytes = source.read(start..<(start + folder.length)) else { continue }
            var at = 0
            var children: [(extent: Int, length: Int, path: String, depth: Int)] = []
            while at < bytes.count {
                guard let length = bytes.be8(at: at) else { break }
                if length == 0 {
                    // Records don't cross sectors: on to the next.
                    at = (at / 2048 + 1) * 2048
                    continue
                }
                defer { at += length }
                guard length >= 34, let extent = bytes.u32(at: at + 2), let size = bytes.u32(at: at + 10),
                      let flags = bytes.be8(at: at + 25), let nameLength = bytes.be8(at: at + 32),
                      let nameBytes = bytes.subdata(checked: (at + 33)..<(at + 33 + nameLength)) else { continue }
                if nameLength == 1, nameBytes.first == 0 || nameBytes.first == 1 { continue }
                records += 1
                if records > Self.maxRecords {
                    recordsCapped = true
                    break walk
                }
                var name = String(data: nameBytes, encoding: .isoLatin1) ?? ""
                if let semicolon = name.lastIndex(of: ";") { name = String(name[..<semicolon]) }
                if name.hasSuffix("."), flags & 2 == 0 { name.removeLast() }
                let path = folder.path.isEmpty ? name : folder.path + "/" + name
                if flags & 1 != 0, hidden.count < Self.maxFlaggedPaths { hidden.append(path) }
                if flags & 4 != 0, associated.count < Self.maxFlaggedPaths { associated.append(path) }
                if flags & 2 != 0 { children.append((extent, size, path, folder.depth + 1)) }
            }
            stack += children.reversed()
        }
        hiddenPaths = hidden.nilIfEmpty
        associatedPaths = associated.nilIfEmpty
    }
}

/// A raw image's sectors as the 2048 bytes of data in each.
nonisolated struct CookedSectors: ByteSource {
    let base: any ByteSource
    let sectorSize: Int
    let dataOffset: Int
    var count: Int { base.count / sectorSize * 2048 }

    func read(_ range: Range<Int>) -> Data? {
        guard range.lowerBound >= 0, range.upperBound <= count, range.lowerBound <= range.upperBound else { return nil }
        var data = Data()
        data.reserveCapacity(range.count)
        var position = range.lowerBound
        while position < range.upperBound {
            let within = position % 2048
            let take = min(2048 - within, range.upperBound - position)
            let start = position / 2048 * sectorSize + dataOffset + within
            guard let bytes = base.read(start..<(start + take)) else { return nil }
            data.append(bytes)
            position += take
        }
        return data
    }
}

/// A cue sheet's files and tracks: each track's file, its type
/// (`MODE1/2352`, `AUDIO`…) and where its `INDEX 01` is in its file.
nonisolated struct CueSheet {
    struct Entry: Equatable {
        var file: String
        var number: Int
        var type: String
        /// In sectors from the start of its file.
        var start: Int
    }

    var entries: [Entry] = []

    init(_ text: String) {
        var file: String?
        var pending: (number: Int, type: String)?
        for raw in text.split(whereSeparator: \.isNewline).prefix(2000) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let command = words.first?.uppercased() else { continue }
            switch command {
            case "FILE":
                if let open = line.firstIndex(of: "\""), let close = line.lastIndex(of: "\""), open < close {
                    file = String(line[line.index(after: open)..<close])
                } else if words.count >= 2 {
                    file = String(words[1])
                }
            case "TRACK" where words.count >= 3:
                pending = Int(words[1]).map { ($0, words[2].uppercased()) }
            case "INDEX" where words.count >= 3 && words[1] == "01":
                guard let file, let track = pending, let start = Self.sectors(String(words[2])) else { continue }
                entries.append(Entry(file: file, number: track.number, type: track.type, start: start))
                pending = nil
            default:
                continue
            }
        }
    }

    /// `mm:ss:ff`, at 75 frames a second.
    static func sectors(_ time: String) -> Int? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0] * 60 + parts[1]) * 75 + parts[2]
    }

    static func sectorSize(of type: String) -> Int {
        switch type {
        case "MODE1/2048", "MODE2/2048": return 2048
        case "MODE2/2324": return 2324
        case "MODE2/2336", "CDI/2336": return 2336
        case "CDG": return 2448
        default: return 2352
        }
    }

    /// Each track, its length from the next one in its file or from its
    /// file's size (in bytes, by name) for the last.
    func tracks(fileSizes: [String: Int]) -> [DiscInfo.Track] {
        entries.prefix(99).enumerated().map { index, entry in
            let size = Self.sectorSize(of: entry.type)
            let next = entries.dropFirst(index + 1).first { $0.file == entry.file }
            let end = next?.start ?? fileSizes[entry.file].map { $0 / size }
            let sectors = end.map { max(0, $0 - entry.start) }
            let kind = entry.type == "AUDIO" ? "audio" : entry.type.hasPrefix("MODE1") ? "mode1"
                : entry.type.hasPrefix("MODE2") ? "mode2" : entry.type.lowercased()
            return DiscInfo.Track(number: entry.number, kind: kind, startSector: entry.start, sectors: sectors,
                                  seconds: sectors.map { Double($0) / 75 },
                                  file: (entry.file.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent)
        }
    }
}
