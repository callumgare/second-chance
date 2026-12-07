//
//  RawCDImage.swift
//  SecondChance
//
//  Raw copies of a CD (a BIN, and the cue sheet beside it, an IMG or an
//  MDF, often renamed .iso), which a Mac can't mount, turned into the plain
//  ISO it can. A raw image keeps each sector whole, 2352 bytes (2448 with
//  the subchannel), with a sync pattern and header around the 2048 bytes
//  of the disc's files, 16 bytes in for mode 1 and 24 for mode 2 form 1:
//  copying those 2048 out of each sector gives the ISO.
//

import Foundation

nonisolated enum RawCDImage {
    /// The 12 bytes every data sector of a raw image starts with.
    static let sync: [UInt8] = [0x00] + Array(repeating: 0xFF, count: 10) + [0x00]
    /// A sector of the disc's files, as an ISO keeps it.
    static let cookedSectorSize = 2048

    /// A data track in an image file: where its first sector is, and how
    /// long each sector is.
    struct Track: Equatable, Sendable {
        var file: URL
        /// The byte offset of the track's first sector.
        var offset: Int64
        /// 2352, or 2448 with the subchannel after each sector.
        var sectorSize: Int
    }

    /// What a cue sheet's first track turned out to be.
    enum CueTrack: Equatable, Sendable {
        /// Already 2048-byte sectors from the start of its file: an ISO by
        /// another name, mounted as it is.
        case cooked(URL)
        /// Whole sectors, to be converted.
        case raw(Track)
    }

    /// What a conversion did, for the log.
    struct Conversion: Equatable, Sendable {
        var sectors: Int
        var mode1Sectors: Int
        var mode2Sectors: Int
        /// It stopped at a sector that isn't data (a music track after the
        /// game's files), rather than at the end of the file.
        var stoppedAtNonData: Bool
    }

    enum Failure: Error, Equatable {
        /// Not one data sector at the start.
        case noData
    }

    /// The data track of a file that starts with a sector's sync pattern,
    /// or nil when it doesn't (an ISO, or anything else). The sync at the
    /// start of the second sector says how long a sector is.
    static func track(ofRawImage url: URL) -> Track? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 2448 + sync.count), head.count >= 16,
              head.prefix(sync.count).elementsEqual(sync) else { return nil }
        let start = head.startIndex
        let size = [2352, 2448].first { size in
            head.count >= size + sync.count && head[(start + size)..<(start + size + sync.count)].elementsEqual(sync)
        } ?? 2352
        return Track(file: url, offset: 0, sectorSize: size)
    }

    /// The data track a cue sheet's first track names. Throws
    /// `DiscImageError` when it can't be mounted: a disc that starts with
    /// music, a track file that isn't beside the cue sheet, or a layout this
    /// doesn't convert (mode 2 without its sync and header, CD+G).
    static func dataTrack(ofCue url: URL) throws -> CueTrack {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            // Cue sheets made on Windows are often in its own code page.
            text = try String(contentsOf: url, encoding: .windowsCP1252)
        }
        guard let first = parseCue(text).first else { throw DiscImageError.rawCDImage }
        if first.type == "AUDIO" { throw DiscImageError.startsWithMusic }
        let file = url.deletingLastPathComponent().appendingPathComponent(first.file)
        guard FileManager.default.fileExists(atPath: file.path) else { throw DiscImageError.missingTrackFile }
        switch first.type {
        case "MODE1/2048", "MODE2/2048":
            guard first.start == 0 else { throw DiscImageError.rawCDImage }
            return .cooked(file)
        case "MODE1/2352", "MODE2/2352":
            return .raw(Track(file: file, offset: Int64(first.start) * 2352, sectorSize: 2352))
        default:
            throw DiscImageError.rawCDImage
        }
    }

    /// A track as a cue sheet lists it.
    struct CueEntry: Equatable, Sendable {
        /// Its file's name, as the cue sheet gives it.
        var file: String
        var number: Int
        /// `MODE1/2352`, `AUDIO` and so on, upper-cased.
        var type: String
        /// Its INDEX 01, in sectors from the start of its file.
        var start: Int
    }

    /// The tracks a cue sheet lists, in order. Only FILE, TRACK and INDEX 01
    /// are read; anything else is skipped.
    static func parseCue(_ text: String) -> [CueEntry] {
        var entries: [CueEntry] = []
        var file: String?
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let keyword = words.first?.uppercased() else { continue }
            switch keyword {
            case "FILE":
                // FILE "name with spaces.bin" BINARY, or FILE name.bin BINARY.
                if let open = line.firstIndex(of: "\""),
                   let close = line[line.index(after: open)...].firstIndex(of: "\"") {
                    file = String(line[line.index(after: open)..<close])
                } else if words.count >= 2 {
                    file = String(words[1])
                }
            case "TRACK":
                guard let file, words.count >= 3, let number = Int(words[1]) else { continue }
                entries.append(CueEntry(file: file, number: number, type: words[2].uppercased(), start: 0))
            case "INDEX":
                guard words.count >= 3, words[1] == "01", !entries.isEmpty,
                      let start = sectors(fromTime: String(words[2])) else { continue }
                entries[entries.count - 1].start = start
            default:
                continue
            }
        }
        return entries
    }

    /// mm:ss:ff, 75 frames (sectors) a second, as sectors.
    static func sectors(fromTime time: String) -> Int? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0] * 60 + parts[1]) * 75 + parts[2]
    }

    /// Write the 2048 bytes of each data sector of `track` to `destination`,
    /// from its first sector to the first that isn't data (a music track
    /// after the game's files) or the end of the file. A partial sector at
    /// the end is left out: an image cut short is then told by the ISO's
    /// own header, as any other is. `sectorLimit` stops it sooner.
    static func convert(_ track: Track, to destination: URL, sectorLimit: Int? = nil) throws -> Conversion {
        let input = try FileHandle(forReadingFrom: track.file)
        defer { try? input.close() }
        try input.seek(toOffset: UInt64(track.offset))
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        var result = Conversion(sectors: 0, mode1Sectors: 0, mode2Sectors: 0, stoppedAtNonData: false)
        let batch = 512
        let zeros = Data(count: cookedSectorSize)
        reading: while sectorLimit.map({ result.sectors < $0 }) ?? true {
            let want = min(batch, (sectorLimit ?? .max) - result.sectors)
            guard let chunk = try input.read(upToCount: want * track.sectorSize), !chunk.isEmpty else { break }
            var cooked = Data(capacity: want * cookedSectorSize)
            var base = chunk.startIndex
            while base + track.sectorSize <= chunk.endIndex {
                guard chunk[base..<(base + sync.count)].elementsEqual(sync) else {
                    result.stoppedAtNonData = true
                    break
                }
                switch chunk[base + 15] {
                case 1:
                    cooked.append(chunk[(base + 16)..<(base + 16 + cookedSectorSize)])
                    result.mode1Sectors += 1
                case 2:
                    cooked.append(chunk[(base + 24)..<(base + 24 + cookedSectorSize)])
                    result.mode2Sectors += 1
                case 0:
                    // An empty sector (mode 0), in a gap.
                    cooked.append(zeros)
                default:
                    result.stoppedAtNonData = true
                }
                if result.stoppedAtNonData { break }
                result.sectors += 1
                base += track.sectorSize
            }
            try output.write(contentsOf: cooked)
            if result.stoppedAtNonData || chunk.count < want * track.sectorSize { break reading }
        }
        guard result.sectors > 0 else { throw Failure.noData }
        return result
    }
}
