//
//  DiscInfoTests.swift
//  WrappKitTests
//
//  What a disc says of itself, read from its image: the volume descriptors
//  and their dates, a hybrid disc's Mac side, a raw image's sectors, a cue
//  sheet's tracks, the files ISO 9660 hides, and a CD's table of contents.
//  The images are made with `hdiutil makehybrid`, which writes a file and
//  mounts nothing, or built here byte by byte.

import Foundation
import Testing
@testable import ProgramSample

@Suite("Disc info")
struct DiscInfoTests {

    /// A hybrid ISO 9660 / Joliet / HFS+ image of a small folder, with
    /// the descriptor fields `makehybrid` sets.
    static func makeHybrid() throws -> (folder: URL, image: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("disc-info-\(UUID().uuidString)")
        let source = folder.appendingPathComponent("source/DATA", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: source.deletingLastPathComponent().appendingPathComponent("SETUP.TXT"))
        try Data(repeating: 1, count: 5000).write(to: source.appendingPathComponent("LEVEL1.DAT"))
        let image = folder.appendingPathComponent("disc.iso")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = [
            "makehybrid", "-quiet", "-o", image.path, source.deletingLastPathComponent().path,
            "-iso", "-joliet", "-hfs",
            "-iso-volume-name", "TESTDISC", "-joliet-volume-name", "Test Disc", "-hfs-volume-name", "Test Disc Mac",
            "-publisher", "Test Interactive", "-preparer", "Test Mastering", "-application", "Test Burner 1.0",
        ]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return (folder, image)
    }

    /// `iso`'s 2048-byte sectors as a raw image's: each behind the sync
    /// pattern and a mode 1 header, with room for its error correction.
    static func raw(_ iso: Data, sectorSize: Int = 2352) -> Data {
        var raw = Data(capacity: iso.count / 2048 * sectorSize)
        for sector in 0..<(iso.count / 2048) {
            raw.append(contentsOf: DiscInfo.sync + [0, 2, 0, 1])
            raw.append(iso.subdata(in: (sector * 2048)..<(sector * 2048 + 2048)))
            raw.append(Data(count: sectorSize - 2048 - 16))
        }
        return raw
    }

    @Test("A disc image's volume descriptors, their dates, and its Mac side are read")
    func readsHybrid() throws {
        let (folder, image) = try Self.makeHybrid()
        defer { try? FileManager.default.removeItem(at: folder) }
        let info = DiscInfo.ofImage(image)
        #expect(info.from == "image")
        #expect(info.imageName == "disc.iso")
        #expect(info.imageFormat == "iso")
        #expect(info.unreadable == nil)
        let primary = try #require(info.primary)
        #expect(primary.volumeID == "TESTDISC")
        // ISO 9660's own fields hold capitals alone; Joliet's keep the case.
        #expect(primary.publisherID == "TEST INTERACTIVE")
        #expect(primary.dataPreparerID == "TEST MASTERING")
        #expect(primary.applicationID == "TEST BURNER 1.0")
        #expect(primary.systemID?.hasPrefix("APPLE") == true)
        #expect(primary.blockSize == 2048)
        let created = try #require(primary.created)
        // hdiutil writes it in UTC, whose year isn't the Mac's own around New Year.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        #expect(created.hasPrefix(String(utc.component(.year, from: Date()))))
        #expect(info.joliet?.volumeID == "Test Disc")
        #expect(info.joliet?.publisherID == "Test Interactive")
        let mac = try #require(info.mac)
        #expect(mac.kind.hasPrefix("hfs"))
        #expect(mac.created != nil)
        #expect(info.tracks?.count == 1)
        #expect(info.tracks?.first?.kind == "data")
        #expect(info.trackSource == "image")
    }

    @Test("A raw image is read through its sectors' data, whichever length they are")
    func readsRawImage() throws {
        let (folder, image) = try Self.makeHybrid()
        defer { try? FileManager.default.removeItem(at: folder) }
        let iso = try Data(contentsOf: image)
        for size in [2352, 2448] {
            let bin = folder.appendingPathComponent("disc-\(size).bin")
            try Self.raw(iso, sectorSize: size).write(to: bin)
            let info = DiscInfo.ofImage(bin)
            #expect(info.imageFormat == "raw-\(size)")
            #expect(info.primary?.volumeID == "TESTDISC")
            #expect(info.joliet?.volumeID == "Test Disc")
            #expect(info.tracks?.first?.kind == "mode1")
            #expect(info.tracks?.first?.sectors == iso.count / 2048)
        }
    }

    @Test("A cue sheet gives every track, data and audio, with its length; and the data track's headers")
    func readsCueSheet() throws {
        let (folder, image) = try Self.makeHybrid()
        defer { try? FileManager.default.removeItem(at: folder) }
        let raw = Self.raw(try Data(contentsOf: image))
        let dataSectors = raw.count / 2352
        // The data track, then two minutes of music, in one file.
        try (raw + Data(count: 2352 * 75 * 120)).write(to: folder.appendingPathComponent("Disc (USA).BIN"))
        let cue = folder.appendingPathComponent("disc.cue")
        let musicStart = String(format: "%02d:%02d:%02d", dataSectors / 75 / 60, dataSectors / 75 % 60, dataSectors % 75)
        try Data("""
            FILE "disc (usa).bin" BINARY
              TRACK 01 MODE1/2352
                INDEX 01 00:00:00
              TRACK 02 AUDIO
                INDEX 01 \(musicStart)
            """.utf8).write(to: cue)
        let info = DiscInfo.ofImage(cue)
        #expect(info.imageFormat == "cue")
        #expect(info.trackSource == "cue")
        #expect(info.tracks == [
            .init(number: 1, kind: "mode1", startSector: 0, sectors: dataSectors, seconds: Double(dataSectors) / 75,
                  file: "disc (usa).bin"),
            .init(number: 2, kind: "audio", startSector: dataSectors, sectors: 75 * 120, seconds: 120,
                  file: "disc (usa).bin"),
        ])
        #expect(info.primary?.volumeID == "TESTDISC")
    }

    @Test("Files ISO 9660 marks hidden or associated are listed by path")
    func listsHiddenFiles() throws {
        var iso = [UInt8](Fixture.iso(files: [("HIDDEN.DAT", [1]), ("FORK.DAT", [2]), ("SHOWN.DAT", [3])]))
        for (name, flag) in [("HIDDEN.DAT;1", 1), ("FORK.DAT;1", 4)] {
            let nameBytes = Array(name.utf8)
            let at = try #require((18 * 2048..<19 * 2048).first { Array(iso[$0..<($0 + nameBytes.count)]) == nameBytes })
            iso[at - 33 + 25] = UInt8(flag)
        }
        var info = DiscInfo(from: "image")
        let found = info.read(Data(iso))
        #expect(found)
        #expect(info.primary?.volumeID == "TESTDISC")
        #expect(info.hiddenPaths == ["HIDDEN.DAT"])
        #expect(info.associatedPaths == ["FORK.DAT"])
    }

    @Test("ISO 9660 dates keep the disc's time zone; unset ones are nil")
    func readsDates() {
        var bytes = Data("1999081214030000".utf8)
        bytes.append(40)  // +10:00, in quarter hours
        #expect(DiscInfo.isoDate(bytes, at: 0) == "1999-08-12T14:03:00+10:00")
        var west = Data("2001010100000000".utf8)
        west.append(UInt8(bitPattern: -20))
        #expect(DiscInfo.isoDate(west, at: 0) == "2001-01-01T00:00:00-05:00")
        #expect(DiscInfo.isoDate(Data("0000000000000000".utf8) + [0], at: 0) == nil)
        #expect(DiscInfo.isoDate(Data(count: 17), at: 0) == nil)
        #expect(DiscInfo.macDate(0) == nil)
        #expect(DiscInfo.macDate(2_082_844_800) == "1970-01-01T00:00:00")
    }

    @Test("A CD's table of contents gives its tracks, data and audio, to each session's lead-out")
    func readsTOC() throws {
        func descriptor(point: Int, control: Int, minute: Int, second: Int, frame: Int) -> [UInt8] {
            [1, UInt8(0x10 | control), 0, UInt8(point), 0, 0, 0, 0, UInt8(minute), UInt8(second), UInt8(frame)]
        }
        let entries = descriptor(point: 0xA0, control: 4, minute: 1, second: 0, frame: 0)
            + descriptor(point: 1, control: 4, minute: 0, second: 2, frame: 0)
            + descriptor(point: 2, control: 0, minute: 10, second: 0, frame: 0)
            + descriptor(point: 0xA2, control: 0, minute: 20, second: 0, frame: 0)
        let toc = Data([UInt8(0), UInt8(entries.count + 2), 1, 1] + entries)
        #expect(DiscInfo.tracks(fromTOC: toc) == [
            .init(number: 1, kind: "data", startSector: 0, sectors: 44850, seconds: 598, session: 1),
            .init(number: 2, kind: "audio", startSector: 44850, sectors: 45000, seconds: 600, session: 1),
        ])
        #expect(DiscInfo.tracks(fromTOC: Data()) == [])
        #expect(DiscInfo.tracks(fromTOC: toc.prefix(20)).isEmpty)
    }

    @Test("A folder's volume gives its file system, never a read of a device it may not open")
    func readsVolume() {
        let info = DiscInfo.ofVolume(FileManager.default.temporaryDirectory)
        #expect(info.fileSystem?.isEmpty == false)
        #expect(info.tracks == nil)
    }

    @Test("A sample of a disc image's files carries what the disc says, in its files and its summary")
    func sampleCarriesDisc() throws {
        let (folder, image) = try Self.makeHybrid()
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = folder.appendingPathComponent("source")
        #expect(try ProgramSample.make(of: files).disc == nil)
        let sample = try ProgramSample.make(of: files, image: image)
        #expect(sample.disc?.primary?.volumeID == "TESTDISC")
        let summary = sample.summary()
        #expect(summary.contains("Disc:\n  Read from: image (disc.iso, iso)\n"))
        #expect(summary.contains("  ISO 9660: volume=TESTDISC  publisher=TEST INTERACTIVE"))
        #expect(summary.contains("  Joliet: volume=Test Disc  publisher=Test Interactive"))
        #expect(summary.contains("  Tracks (image): 1\n    1: data, 0:"))
        let out = folder.appendingPathComponent("out")
        try sample.write(to: out)
        let listing = try JSONSerialization.jsonObject(with: Data(contentsOf: out.appendingPathComponent("files.json")))
        let disc = try #require((listing as? [String: Any])?["disc"] as? [String: Any])
        #expect((disc["primary"] as? [String: Any])?["volumeID"] as? String == "TESTDISC")
    }

    @Test("A damaged or cut-off image gives less, never a crash")
    func survivesDamage() throws {
        let iso = Fixture.iso(files: [("A.DAT", [1, 2, 3])])
        for length in stride(from: 0, through: iso.count, by: 997) {
            var info = DiscInfo(from: "image")
            _ = info.read(iso.prefix(length))
        }
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var damaged = iso
            for _ in 0..<8 {
                let at = Int.random(in: (16 * 2048)..<damaged.count, using: &generator)
                damaged[at] = UInt8.random(in: 0...255, using: &generator)
            }
            var info = DiscInfo(from: "image")
            _ = info.read(damaged)
        }
    }
}
