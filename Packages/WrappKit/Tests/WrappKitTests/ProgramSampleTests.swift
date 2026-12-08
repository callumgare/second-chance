//
//  ProgramSampleTests.swift
//  WrappKitTests
//
//  A sample of a disc nothing recognises: what it lists, hashes and reads,
//  what it leaves out, and that nothing in it says where the disc was.

import CryptoKit
import Foundation
import Testing
@testable import ProgramSample

@Suite("Program sample")
struct ProgramSampleTests {

    /// A tiny disc: a setup program with version info and an installer
    /// maker's mark in its overlay, an autorun.inf, a shortcut, a MacBinary
    /// file, a picture, a file in a folder, and the Mac's own litter.
    static func makeDisc() throws -> URL {
        let disc = FileManager.default.temporaryDirectory
            .appendingPathComponent("program-sample-\(UUID().uuidString)/FAKE_DISC", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: disc.appendingPathComponent("DATA"), withIntermediateDirectories: true)
        try fm.createDirectory(at: disc.appendingPathComponent(".Spotlight-V100/Store"), withIntermediateDirectories: true)

        var setup = TestPE.image(versionInfo: TestPE.versionInfo(tables: [
            ("040904b0", [("ProductName", "Mystery of the Test Disc"), ("CompanyName", "Test Interactive")]),
        ]))
        setup.append(Data("Inno Setup Setup Data (5.5.0)".utf8))
        try setup.write(to: disc.appendingPathComponent("SETUP.EXE"))
        try Data("[autorun]\r\nopen=SETUP.EXE\r\nlabel=Test Disc\r\nicon=game.ico\r\n".utf8)
            .write(to: disc.appendingPathComponent("AUTORUN.INF"))
        try Fixture.shellLink(target: "C:\\Games\\Test\\Game.exe", icon: nil)
            .write(to: disc.appendingPathComponent("Play.lnk"))
        try Fixture.macBinary(name: "Test Game", type: "APPL", creator: "TsTg", data: [1, 2, 3], resource: [4, 5, 6])
            .write(to: disc.appendingPathComponent("Game.bin"))
        try Data([0x89, 0x50, 0x4E, 0x47] + [UInt8](repeating: 7, count: 100)).write(to: disc.appendingPathComponent("holiday.png"))
        try Data(repeating: 0xAB, count: 9000).write(to: disc.appendingPathComponent("DATA/LEVEL1.DAT"))
        try Data("junk".utf8).write(to: disc.appendingPathComponent(".DS_Store"))
        try Data("junk".utf8).write(to: disc.appendingPathComponent(".Spotlight-V100/Store/x"))
        try fm.createSymbolicLink(at: disc.appendingPathComponent("Home"), withDestinationURL: fm.homeDirectoryForCurrentUser)
        return disc
    }

    @Test("Each file and folder carries its dates, and whether it's flagged hidden")
    func recordsDatesAndHidden() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        // A date before the file was made moves its creation date back with
        // it, so the creation date is seen only when it's apart.
        let mastered = try #require(ISO8601DateFormatter().date(from: "1999-08-12T14:03:00Z"))
        let later = try #require(ISO8601DateFormatter().date(from: "2099-01-01T00:00:00Z"))
        try FileManager.default.setAttributes([.modificationDate: mastered], ofItemAtPath: disc.appendingPathComponent("DATA").path)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: disc.appendingPathComponent("SETUP.EXE").path)
        #expect(chflags(disc.appendingPathComponent("DATA/LEVEL1.DAT").path, UInt32(UF_HIDDEN)) == 0)
        let sample = try ProgramSample.make(of: disc)
        let setup = try #require(sample.entries.first { $0.path == "SETUP.EXE" })
        #expect(setup.modified == "2099-01-01T00:00:00Z")
        #expect(setup.created != nil)
        #expect(sample.entries.first { $0.path == "AUTORUN.INF" }?.created == nil)
        #expect(setup.hidden == nil)
        #expect(sample.entries.first { $0.path == "DATA/LEVEL1.DAT" }?.hidden == true)
        #expect(sample.folders.first { $0.path == "DATA" }?.modified == "1999-08-12T14:03:00Z")
        #expect(sample.summary().contains("to 2099-01-01\n"))
    }

    @Test("A Windows program's languages are read from every version table, its translations and its resources")
    func readsLanguages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("program-sample-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try TestPE.image(versionInfo: TestPE.versionInfo(tables: [
            ("040c04e4", [("ProductName", "Le Mystère du Disque"), ("CompanyName", "Test Interactive")]),
            ("040904b0", [("ProductName", "Mystery of the Test Disc"), ("CompanyName", "Test Interactive")]),
        ])).write(to: folder.appendingPathComponent("GAME.EXE"))
        let sample = try ProgramSample.make(of: folder)
        let analysis = try #require(sample.entries.first?.analysis)
        #expect(analysis.versionStrings?["ProductName"] == "Mystery of the Test Disc")
        #expect(analysis.versionLanguages == ["040c04e4", "040904b0"])
        #expect(analysis.versionTables?["040c04e4"]?["ProductName"] == "Le Mystère du Disque")
        #expect(analysis.translations == ["040904b0"])
        #expect(analysis.resourceLanguages == ["0409"])
        #expect(analysis.languageNames == ["fr_FR", "en_US"])
        let summary = sample.summary()
        #expect(summary.contains("ProductName[040c04e4]=Le Mystère du Disque"))
        #expect(summary.contains("languages=fr_FR,en_US"))
    }

    @Test("A Mac file's resource fork gives its resource types and 'vers' versions, carried or kept beside it")
    func readsResourceForks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("program-sample-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The strings are Mac Roman, where © is 0xA9.
        let long = [UInt8](try #require("1.0.2, © 1996 Test Interactive".data(using: .macOSRoman)))
        let vers = [0x01, 0x02, 0x80, 0x00, 0x00, 0x00] + Fixture.pascal("1.0.2") + [UInt8(long.count)] + long
        let fork = Fixture.resourceFork([
            ("CODE", 0, nil, [0, 1]), ("CODE", 1, nil, [2]), ("vers", 1, nil, vers), ("BNDL", 128, nil, [0]),
        ])
        try Fixture.macBinary(name: "Test Game", type: "APPL", creator: "TsTg", data: [1], resource: fork)
            .write(to: folder.appendingPathComponent("Game.bin"))
        let beside = folder.appendingPathComponent("Test Game")
        try Data([1]).write(to: beside)
        let written = fork.withUnsafeBytes { setxattr(beside.path, "com.apple.ResourceFork", $0.baseAddress, fork.count, 0, 0) }
        try #require(written == 0)

        let sample = try ProgramSample.make(of: folder)
        for path in ["Game.bin", "Test Game"] {
            let mac = try #require(sample.entries.first { $0.path == path }?.analysis?.mac)
            #expect(mac.resourceTypes == ["CODE", "vers", "BNDL"])
            #expect(mac.versions == ["1.0.2 — 1.0.2, © 1996 Test Interactive"])
        }
        #expect(sample.summary().contains("vers=1.0.2 — 1.0.2, © 1996 Test Interactive  resources=CODE,vers,BNDL"))
        #expect(FileAnalysis.MacInfo.version(Data([0x02, 0x10, 0x60, 0x03, 0, 0, 0, 0])) == "2.1b3")
        #expect(FileAnalysis.MacInfo.version(Data([0x02])) == nil)
    }

    @Test("Files and folders a copy protection leaves are named, with files hidden and unreadable counted")
    func findsProtectionTraces() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let fm = FileManager.default
        try fm.createDirectory(at: disc.appendingPathComponent("LASERLOK"), withIntermediateDirectories: true)
        try Data([1]).write(to: disc.appendingPathComponent("LASERLOK/LASERLOK.IN"))
        try Data([1]).write(to: disc.appendingPathComponent("CLCD32.DLL"))
        try Data([1]).write(to: disc.appendingPathComponent("GAME.ICD"))
        try Data([1]).write(to: disc.appendingPathComponent("NOTPROTECTION.DLL"))
        #expect(chflags(disc.appendingPathComponent("CLCD32.DLL").path, UInt32(UF_HIDDEN)) == 0)
        let sample = try ProgramSample.make(of: disc)
        #expect(sample.protectionTraces == [
            .init(path: "CLCD32.DLL", protection: "safedisc"), .init(path: "GAME.ICD", protection: "safedisc"),
            .init(path: "LASERLOK", protection: "laserlock"), .init(path: "LASERLOK/LASERLOK.IN", protection: "laserlock"),
        ])
        let summary = sample.summary()
        #expect(summary.contains("Copy protection signs:\n  CLCD32.DLL: left by safedisc\n"))
        #expect(summary.contains("  Flagged hidden: 1\n"))
    }

    @Test("Engines are told by programs' imports and marks, and by their data files' headers")
    func findsEngineSigns() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("program-sample-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var projector = TestPE.image(versionInfo: TestPE.versionInfo(tables: [("040904b0", [("ProductName", "Test")])]))
        projector.append(Data("XFIR".utf8) + Data(count: 4) + Data("LPPA".utf8))
        try projector.write(to: folder.appendingPathComponent("PLAY.EXE"))
        try (Data("XFIR".utf8) + Data(count: 4) + Data("39VM".utf8)).write(to: folder.appendingPathComponent("MAIN.DXR"))
        try (Data("RIFX".utf8) + Data(count: 4) + Data("MC95".utf8)).write(to: folder.appendingPathComponent("SHARED.CST"))
        try (Data("RIFF".utf8) + Data(count: 4) + Data("RMMP".utf8)).write(to: folder.appendingPathComponent("OLD.MMM"))
        try (Data("RIFF".utf8) + Data(count: 4) + Data("WAVE".utf8)).write(to: folder.appendingPathComponent("SOUND.WAV"))
        for name in ["A.BIK", "B.BIK"] { try Data("BIKi".utf8 + [0, 0, 0, 0]).write(to: folder.appendingPathComponent(name)) }
        try Data("MThd".utf8 + [0, 0, 0, 6]).write(to: folder.appendingPathComponent("THEME.MID"))
        try Data("Creative Voice File\u{1A}".utf8).write(to: folder.appendingPathComponent("SPEECH.VOC"))

        let sample = try ProgramSample.make(of: folder)
        func entry(_ path: String) -> ProgramSample.Entry? { sample.entries.first { $0.path == path } }
        #expect(entry("PLAY.EXE")?.analysis?.engineSigns == ["director-projector"])
        #expect(entry("MAIN.DXR")?.kind == "director")
        #expect(entry("MAIN.DXR")?.analysis?.engineSigns == ["director-movie"])
        #expect(entry("MAIN.DXR")?.headIncluded == true)
        #expect(entry("SHARED.CST")?.analysis?.engineSigns == ["director-cast"])
        #expect(entry("OLD.MMM")?.analysis?.engineSigns == ["director-movie"])
        #expect(entry("SOUND.WAV")?.analysis == nil)
        #expect(entry("THEME.MID")?.kind == "midi")
        #expect(entry("SPEECH.VOC")?.kind == "voc")
        let summary = sample.summary()
        #expect(summary.contains("Engine signs:\n  bink: 2 files, first A.BIK\n  director-cast: SHARED.CST\n"
                                 + "  director-movie: 2 files, first MAIN.DXR\n  director-projector: PLAY.EXE\n"
                                 + "  midi: THEME.MID\n  voc: SPEECH.VOC\n"))
        #expect(EngineSign.found(in: [], imports: ["SMACKW32.DLL", "kernel32.dll", "binkw32.dll"]) == ["smacker", "bink"])
    }

    static func remove(_ disc: URL) {
        try? FileManager.default.removeItem(at: disc.deletingLastPathComponent())
    }

    @Test("Every file is listed by its path from the top, the Mac's own files left out")
    func listsFiles() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let sample = try ProgramSample.make(of: disc)
        #expect(sample.rootName == "FAKE_DISC")
        #expect(sample.rootKind == .folder)
        #expect(sample.entries.map(\.path).sorted() == [
            "AUTORUN.INF", "DATA/LEVEL1.DAT", "Game.bin", "Home", "holiday.png", "Play.lnk", "SETUP.EXE",
        ].sorted())
        #expect(sample.skippedSystemItems == 2)
    }

    @Test("Every folder is listed, those with nothing in them (or only the Mac's own files) marked empty")
    func listsFolders() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let fm = FileManager.default
        try fm.createDirectory(at: disc.appendingPathComponent("MOVIES/EXTRA"), withIntermediateDirectories: true)
        try fm.createDirectory(at: disc.appendingPathComponent("SAVES"), withIntermediateDirectories: true)
        try Data("junk".utf8).write(to: disc.appendingPathComponent("SAVES/.DS_Store"))
        let sample = try ProgramSample.make(of: disc)
        #expect(sample.folders.map { "\($0.path) \($0.empty)" } == [
            "DATA false", "MOVIES false", "MOVIES/EXTRA true", "SAVES true",
        ])
        let summary = sample.summary()
        #expect(summary.contains("Folders: 4, 2 of them empty"))
        #expect(summary.contains("  SAVES/\n"))
        #expect(summary.contains("Empty folders:\n  MOVIES/EXTRA/\n  SAVES/"))
    }

    @Test("A link out of the folder isn't followed, and doesn't say where it goes")
    func linkOutside() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let sample = try ProgramSample.make(of: disc)
        let link = try #require(sample.entries.first { $0.path == "Home" })
        #expect(link.kind == "link")
        #expect(link.linkTarget == "outside")
        #expect(link.sha256 == nil)
    }

    @Test("Hashes: the md5 of the first 5000 bytes, as bundles' file-hash matchers, and the SHA-256 of the whole")
    func hashes() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let sample = try ProgramSample.make(of: disc)
        let level = try #require(sample.entries.first { $0.path == "DATA/LEVEL1.DAT" })
        let data = Data(repeating: 0xAB, count: 9000)
        #expect(level.size == 9000)
        #expect(level.md5Head == Insecure.MD5.hash(data: data.prefix(5000)).map { String(format: "%02x", $0) }.joined())
        #expect(level.sha256 == SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    @Test("Programs, shortcuts, autorun.inf and Mac files are read")
    func analyses() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let sample = try ProgramSample.make(of: disc)
        let entry = { (path: String) in sample.entries.first { $0.path == path } }

        let setup = try #require(entry("SETUP.EXE"))
        #expect(setup.kind == "pe")
        #expect(setup.analysis?.versionStrings?["ProductName"] == "Mystery of the Test Disc")
        #expect(setup.analysis?.installerFamilies == ["inno-setup"])
        #expect(setup.analysis?.overlaySize ?? 0 > 0)

        #expect(entry("AUTORUN.INF")?.analysis?.autorun == ["open": "SETUP.EXE", "label": "Test Disc", "icon": "game.ico"])
        #expect(entry("Play.lnk")?.kind == "lnk")
        #expect(entry("Play.lnk")?.analysis?.shortcut?.target == "C:\\Games\\Test\\Game.exe")
        #expect(entry("Game.bin")?.kind == "macbinary")
        #expect(entry("Game.bin")?.analysis?.mac?.type == "APPL")
        #expect(entry("Game.bin")?.analysis?.mac?.creator == "TsTg")
        #expect(entry("holiday.png")?.kind == "png")
    }

    @Test("First bytes go only for programs and installers' files, never a picture")
    func heads() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let sample = try ProgramSample.make(of: disc)
        #expect(sample.heads.keys.sorted() == ["AUTORUN.INF", "DATA/LEVEL1.DAT", "Game.bin", "Play.lnk", "SETUP.EXE"])
        #expect(sample.heads["DATA/LEVEL1.DAT"]?.count == 5000)
        #expect(sample.entries.first { $0.path == "holiday.png" }?.headIncluded == false)
    }

    @Test("Caps: files past the limit are counted, not listed; the hash budget and heads' caps are kept")
    func caps() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        var limits = ProgramSample.Limits()
        limits.maxFiles = 3
        limits.hashBudget = 2000
        limits.maxHeads = 1
        let sample = try ProgramSample.make(of: disc, limits: limits)
        #expect(sample.entries.count == 3)
        #expect(sample.filesNotListed == 4)
        #expect(sample.heads.count == 1)
        #expect(sample.entries.filter(\.headIncluded).count == 1)
        let hashed = sample.entries.filter { $0.sha256 != nil }
        #expect(hashed.reduce(0) { $0 + $1.size } <= 2000)
        #expect(sample.filesNotHashed > 0)
    }

    @Test("One file chosen: the sample is that file alone, by its name")
    func oneFile() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let sample = try ProgramSample.make(of: disc.appendingPathComponent("SETUP.EXE"))
        #expect(sample.rootKind == .file)
        #expect(sample.entries.map(\.path) == ["SETUP.EXE"])
    }

    @Test("Written out: a summary, the list and hex dumps, none naming where the disc was")
    func writesFiles() throws {
        let disc = try Self.makeDisc()
        defer { Self.remove(disc) }
        let sample = try ProgramSample.make(of: disc)
        let out = disc.deletingLastPathComponent().appendingPathComponent("out", isDirectory: true)
        let written = try sample.write(to: out, notes: [("Near miss", "none")])
        let names = written.map { String($0.path.dropFirst(out.path.count + 1)) }.sorted()
        #expect(names.contains("summary.txt"))
        #expect(names.contains("files.json"))
        #expect(names.contains("heads/DATA/LEVEL1.DAT.hex"))

        let summary = try String(contentsOf: out.appendingPathComponent("summary.txt"), encoding: .utf8)
        #expect(summary.hasPrefix("Near miss: none\n"))
        #expect(summary.contains("ProductName=Mystery of the Test Disc"))
        #expect(summary.contains("Installer makers' marks: inno-setup"))
        let listing = try String(contentsOf: out.appendingPathComponent("files.json"), encoding: .utf8)
        for text in [summary, listing] {
            #expect(!text.contains(disc.deletingLastPathComponent().path))
            #expect(!text.contains(NSHomeDirectory()))
        }
        let dump = try String(contentsOf: out.appendingPathComponent("heads/SETUP.EXE.hex"), encoding: .utf8)
        #expect(dump.hasPrefix("00000000: 4d5a"))
    }

    @Test("A head's path can't climb out of the folder it's written to")
    func safePaths() {
        let folder = URL(fileURLWithPath: "/tmp/x")
        #expect(ProgramSample.safeURL(for: "../etc/passwd", in: folder) == nil)
        #expect(ProgramSample.safeURL(for: "a/./b", in: folder) == nil)
        #expect(ProgramSample.safeURL(for: "DATA/A.DAT.hex", in: folder)?.path == "/tmp/x/DATA/A.DAT.hex")
    }

    @Test("Kinds by first bytes")
    func kinds() {
        #expect(FileKind.of(head: Data("MSCF\0\0\0\0".utf8), name: "x.cab", size: 8) == .cab)
        #expect(FileKind.of(head: Data("ISc(".utf8), name: "data1.cab", size: 4) == .installShieldCab)
        #expect(FileKind.of(head: Data("SZDD\u{88}".utf8), name: "SETUP.EX_", size: 5) == .msCompress)
        #expect(FileKind.of(head: Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]), name: "x.msi", size: 8) == .ole)
        #expect(FileKind.of(head: Data("[Setup]\r\nAppName=x\r\n".utf8), name: "setup.ini", size: 20) == .text)
        #expect(FileKind.of(head: Data(), name: "empty", size: 0) == .empty)
    }
}
