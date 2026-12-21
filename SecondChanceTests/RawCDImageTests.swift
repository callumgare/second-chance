import Testing
import Foundation
import SecondChanceKit
@testable import SecondChance

/// Raw CD images (a BIN, an IMG, an MDF, often renamed .iso) converted to
/// the ISO a Mac mounts (SECOND-CHANCE-M).
@Suite("Raw CD images")
struct RawCDImageTests {

    private static let sync: [UInt8] = [0x00] + Array(repeating: 0xFF, count: 10) + [0x00]

    /// The 2048-byte sectors of `iso` as raw sectors: mode 1 (16 bytes in)
    /// or mode 2 form 1 (24 bytes in), with `subchannel` bytes after each,
    /// and `musicSectors` of a music track after them, which has no sync.
    static func raw(_ iso: Data, mode: UInt8, subchannel: Int = 0, musicSectors: Int = 0) -> Data {
        var out = Data()
        var lba = 0
        var offset = iso.startIndex
        while offset < iso.endIndex {
            let data = iso[offset..<min(offset + 2048, iso.endIndex)]
            var sector = Data(sync)
            let address = lba + 150
            sector.append(contentsOf: [UInt8(address / 4500), UInt8(address / 75 % 60), UInt8(address % 75), mode])
            if mode == 2 { sector.append(contentsOf: [0, 0, 8, 0, 0, 0, 8, 0]) }
            sector.append(data)
            sector.append(Data(count: 2352 - sector.count))
            out.append(sector)
            out.append(Data(count: subchannel))
            offset += 2048
            lba += 1
        }
        for _ in 0..<musicSectors {
            out.append(Data(repeating: 0x11, count: 2352 + subchannel))
        }
        return out
    }

    /// `count` sectors, each filled with its own number.
    static func numbered(_ count: Int) -> Data {
        Data((0..<count).flatMap { Array(repeating: UInt8($0 & 0xFF), count: 2048) })
    }

    private func temporary(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("rawcd-\(UUID().uuidString.prefix(8))-\(name)")
    }

    private func convert(_ raw: Data, sectorSize: Int = 2352) throws -> (Data, RawCDImage.Conversion) {
        let input = temporary("in.bin"), output = temporary("out.iso")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: output)
        }
        try raw.write(to: input)
        let track = try #require(RawCDImage.track(ofRawImage: input))
        #expect(track.sectorSize == sectorSize)
        let conversion = try RawCDImage.convert(track, to: output)
        return (try Data(contentsOf: output), conversion)
    }

    @Test("A mode 1 raw image gives back the ISO it was made from")
    func mode1() throws {
        let iso = Self.numbered(1_300)
        let (cooked, conversion) = try convert(Self.raw(iso, mode: 1))
        #expect(cooked == iso)
        #expect(conversion.mode1Sectors == 1_300 && !conversion.stoppedAtNonData)
    }

    @Test("A mode 2 form 1 raw image gives back the ISO it was made from")
    func mode2() throws {
        let iso = Self.numbered(600)
        let (cooked, conversion) = try convert(Self.raw(iso, mode: 2))
        #expect(cooked == iso)
        #expect(conversion.mode2Sectors == 600)
    }

    @Test("Sectors with the subchannel after each (2448 bytes) are read as such")
    func subchannel() throws {
        let iso = Self.numbered(40)
        let (cooked, _) = try convert(Self.raw(iso, mode: 1, subchannel: 96), sectorSize: 2448)
        #expect(cooked == iso)
    }

    @Test("A music track after the game's files is left out")
    func musicAfterData() throws {
        let iso = Self.numbered(700)
        let (cooked, conversion) = try convert(Self.raw(iso, mode: 1, musicSectors: 1_000))
        #expect(cooked == iso)
        #expect(conversion.stoppedAtNonData)
    }

    @Test("A sector cut short at the end is left out")
    func partialSector() throws {
        let iso = Self.numbered(10)
        let (cooked, _) = try convert(Self.raw(iso, mode: 1).dropLast(100))
        #expect(cooked == iso.prefix(9 * 2048))
    }

    @Test("An ISO, or anything else, isn't a raw image")
    func notRaw() throws {
        let url = temporary("plain.iso")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.numbered(20).write(to: url)
        #expect(RawCDImage.track(ofRawImage: url) == nil)
        #expect(!ISOMounter.needsConverting(url))
    }

    @Test("A cue sheet's tracks: file names with spaces, types and their INDEX 01")
    func parseCue() {
        let cue = """
            REM made by a ripper
            FILE "Nancy Drew (Track 1).bin" BINARY
              TRACK 01 MODE1/2352
                INDEX 01 00:00:00
            FILE "Nancy Drew (Track 2).bin" BINARY
              TRACK 02 AUDIO
                INDEX 00 00:00:00
                INDEX 01 00:02:00
            FILE game.bin BINARY
              track 03 mode2/2352
                index 01 01:00:05
            """
        #expect(RawCDImage.parseCue(cue) == [
            .init(file: "Nancy Drew (Track 1).bin", number: 1, type: "MODE1/2352", start: 0),
            .init(file: "Nancy Drew (Track 2).bin", number: 2, type: "AUDIO", start: 150),
            .init(file: "game.bin", number: 3, type: "MODE2/2352", start: 4_505)
        ])
    }

    /// A cue sheet beside a file named `bin`, written with `contents` unless nil.
    private func cue(_ text: String, bin: String = "game.bin", contents: Data? = Data(count: 2352)) throws -> (cue: URL, folder: URL) {
        let folder = temporary("cue")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let contents { try contents.write(to: folder.appendingPathComponent(bin)) }
        let url = folder.appendingPathComponent("game.cue")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return (url, folder)
    }

    @Test("A cue sheet whose first track is data names the file to convert, from its INDEX 01")
    func cueDataFirst() throws {
        let (url, folder) = try cue("FILE \"game.bin\" BINARY\n TRACK 01 MODE2/2352\n  INDEX 01 00:00:02\n TRACK 02 AUDIO\n  INDEX 01 10:00:00\n")
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try RawCDImage.dataTrack(ofCue: url)
                == .raw(.init(file: folder.appendingPathComponent("game.bin"), offset: 2 * 2352, sectorSize: 2352)))
        #expect(ISOMounter.needsConverting(url))
    }

    @Test("A cue sheet naming 2048-byte sectors is an ISO by another name")
    func cueCooked() throws {
        let (url, folder) = try cue("FILE \"game.bin\" BINARY\n TRACK 01 MODE1/2048\n  INDEX 01 00:00:00\n")
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try RawCDImage.dataTrack(ofCue: url) == .cooked(folder.appendingPathComponent("game.bin")))
    }

    @Test("A cue sheet that starts with music, names a missing file or a layout not converted is refused, saying which")
    func cueRefused() throws {
        let music = try cue("FILE \"game.bin\" BINARY\n TRACK 01 AUDIO\n  INDEX 01 00:00:00\n TRACK 02 MODE1/2352\n  INDEX 01 05:00:00\n")
        defer { try? FileManager.default.removeItem(at: music.folder) }
        #expect(throws: DiscImageError.startsWithMusic) { try RawCDImage.dataTrack(ofCue: music.cue) }

        let missing = try cue("FILE \"other.bin\" BINARY\n TRACK 01 MODE1/2352\n  INDEX 01 00:00:00\n")
        defer { try? FileManager.default.removeItem(at: missing.folder) }
        #expect(throws: DiscImageError.missingTrackFile) { try RawCDImage.dataTrack(ofCue: missing.cue) }

        let unconverted = try cue("FILE \"game.bin\" BINARY\n TRACK 01 MODE2/2336\n  INDEX 01 00:00:00\n")
        defer { try? FileManager.default.removeItem(at: unconverted.folder) }
        #expect(throws: DiscImageError.rawCDImage) { try RawCDImage.dataTrack(ofCue: unconverted.cue) }

        let empty = try cue("REM nothing here\n")
        defer { try? FileManager.default.removeItem(at: empty.folder) }
        #expect(throws: DiscImageError.rawCDImage) { try RawCDImage.dataTrack(ofCue: empty.cue) }
    }

    @Test("A refusal tells a report what hdiutil said, what the image is and where, in fixed words")
    func refusalTags() throws {
        let refusal = DiscImageError.Refusal(hdiutil: "not-recognised", image: "iso9660", isoSide: "mount-failed", location: "internal")
        #expect(DiscImageError.wontOpen(refusal).reportTags == [
            "hdiutil": "not-recognised", "image_kind": "iso9660", "iso_side": "mount-failed", "image_location": "internal"
        ])
        #expect(DiscImageError.rawCDImage.reportTags.isEmpty)
        #expect(DiscImageError.notADiscImage(.init(image: "udif", location: "external")).reportTags == [
            "image_kind": "udif", "image_location": "external"
        ])
        #expect(ISOMounter.hdiutilReason("hdiutil: attach failed - image not recognised") == "not-recognised")
        #expect(ISOMounter.hdiutilReason("hdiutil: attach failed - no mountable file systems") == "no-mountable-fs")
        #expect(ISOMounter.hdiutilReason("hdiutil: attach failed - Operation not permitted") == "permission")
        #expect(ISOMounter.hdiutilReason("") == "none")
        #expect(ISOMounter.hdiutilReason("hdiutil: attach failed - something new") == "other")
    }

    @Test("An image's kind is told from its first sectors")
    func imageKinds() throws {
        func kind(_ data: Data) throws -> String {
            let url = temporary("kind.iso")
            defer { try? FileManager.default.removeItem(at: url) }
            try data.write(to: url)
            return ISOMounter.imageKind(at: url)
        }
        var iso = Data(count: 20 * 2048)
        iso.replaceSubrange((16 * 2048 + 1)..<(16 * 2048 + 6), with: Array("CD001".utf8))
        #expect(try kind(iso) == "iso9660")
        var udf = iso
        udf.replaceSubrange((18 * 2048 + 1)..<(18 * 2048 + 6), with: Array("NSR02".utf8))
        #expect(try kind(udf) == "iso9660-udf")
        var hybrid = iso
        hybrid.replaceSubrange(0..<2, with: Array("ER".utf8))
        hybrid.replaceSubrange(512..<514, with: Array("PM".utf8))
        #expect(try kind(hybrid) == "apm-iso9660")
        #expect(try kind(Self.raw(Self.numbered(20), mode: 1)) == "raw-cd")
        #expect(try kind(Data(repeating: 0x5A, count: 50_000)) == "unknown")
        #expect(try kind(Data()) == "empty")
    }

    @Test("A raw image of a real disc image mounts, its files read, and its converted copy goes with the mount",
          arguments: [(UInt8(1), "bin"), (UInt8(2), "iso")])
    @MainActor
    func mountsRaw(mode: UInt8, name: String) async throws {
        let folder = temporary("disc")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("on the disc".utf8).write(to: folder.appendingPathComponent("SETUP.TXT"))
        let iso = temporary("disc.iso"), raw = temporary("disc.\(name)")
        defer {
            try? FileManager.default.removeItem(at: iso)
            try? FileManager.default.removeItem(at: raw)
        }
        let made = try await Process.output(of: "/usr/bin/hdiutil", ["makehybrid", "-iso", "-joliet", "-default-volume-name", "RAWDISC",
                                                                     "-o", iso.path, folder.path])
        try #require(made.succeeded, "hdiutil makehybrid: \(made.errorOutput)")
        try Self.raw(Data(contentsOf: iso), mode: mode, musicSectors: 300).write(to: raw)
        #expect(ISOMounter.needsConverting(raw))

        let mounter = ISOMounter()
        let mounted = try await mounter.mount(raw)
        #expect(mounted.lastPathComponent == "RAWDISC")
        #expect(try String(contentsOf: mounted.appendingPathComponent("SETUP.TXT"), encoding: .utf8) == "on the disc")
        let converted = await mounter.imageFile(for: raw)
        #expect(converted != raw && converted.pathExtension == "iso")
        #expect(FileManager.default.fileExists(atPath: converted.path))

        await mounter.unmountAll()
        #expect(!FileManager.default.fileExists(atPath: mounted.path))
        #expect(!FileManager.default.fileExists(atPath: converted.path))
    }
}
