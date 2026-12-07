//
//  StartupFilesTests.swift
//  SecondChanceKitTests
//
//  The files a game reads as it starts, as a failure report lists them.

import CryptoKit
import Foundation
@testable import SecondChanceKit
import Testing

@Suite("A game's start-up files, listed for a failure report")
struct StartupFilesTests {

    /// A settings file as the later Her games write it: a count, then each
    /// value's name in 64 bytes, its length in 4, and that many bytes;
    /// `header` puts the 4 bytes later games have before the count.
    private func attic(values: [(String, Int)], header: Bool) -> Data {
        var data = Data()
        func word(_ value: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
        }
        if header { word(0) }
        word(values.count)
        for (name, length) in values {
            var field = Data(name.utf8)
            field.append(Data(repeating: 0, count: 64 - field.count))
            data.append(field)
            word(length)
            data.append(Data(repeating: 0x41, count: length))
        }
        return data
    }

    @Test("A settings file in either layout is whole; one cut short, empty or with bytes over isn't")
    func atticLayouts() {
        let older = attic(values: [("ABSOLUTETIME", 44), ("RECORDCOUNTER", 44)], header: false)
        let later = attic(values: [("FASTCONVO", 37)], header: true)
        #expect(older.count == 228)
        #expect(later.count == 113)
        #expect(HerSettingsFile.isWellFormed(older))
        #expect(HerSettingsFile.isWellFormed(later))
        #expect(HerSettingsFile.isWellFormed(Data(repeating: 0, count: 8)))
        #expect(!HerSettingsFile.isWellFormed(Data()))
        #expect(!HerSettingsFile.isWellFormed(later.prefix(100)))
        #expect(!HerSettingsFile.isWellFormed(Data(repeating: 0, count: 50)))
        #expect(!HerSettingsFile.isWellFormed(later + Data([1])))
    }

    @Test("An .INI is whole when every line is a section, a setting, a comment or blank")
    func iniLines() {
        let good = Data("[Nancy Data]\r\nDebugOutput=0\t\t; 1=enable debug output\r\n;ForceWidth=0\r\n\r\nWindowMode=2\r\n".utf8)
        #expect(StartupFiles.isWellFormedINI(good))
        #expect(!StartupFiles.isWellFormedINI(Data()))
        #expect(!StartupFiles.isWellFormedINI(Data(repeating: 0, count: 40)))
        #expect(!StartupFiles.isWellFormedINI(good.prefix(20) + Data(repeating: 0, count: 20)))
        #expect(!StartupFiles.isWellFormedINI(Data("[Nancy Data]\r\nWindowMo".utf8)))
    }

    @Test("Each file is checked by its kind, a set-aside settings file as one")
    func checksByName() {
        let later = attic(values: [("FASTCONVO", 37)], header: true)
        #expect(StartupFiles.check(later, name: "Attic.hia") == .wellFormed)
        #expect(StartupFiles.check(later, name: "attic.HIA (unreadable 1765000000)") == .wellFormed)
        #expect(StartupFiles.check(Data(repeating: 0, count: 10), name: "Attic.hia") == .malformed)
        #expect(StartupFiles.check(Data("x".utf8), name: "readme.txt") == .unchecked)
    }

    @Test("The listing has the bundle's files, and one set aside as unreadable, but never a saved game")
    func listsOnlyStartupFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StartupFilesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let game = root.appendingPathComponent("Labyrinth of Lies")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        let settings = attic(values: [("FASTCONVO", 37)], header: true)
        try settings.write(to: game.appendingPathComponent("Attic.hia"))
        try Data(repeating: 0, count: 30).write(to: game.appendingPathComponent("Attic.hia (unreadable 1765000000)"))
        try Data("[Nancy Data]\r\nWindowMode=2\r\n".utf8).write(to: game.appendingPathComponent("Labyrinth.INI"))
        try Data("a saved game".utf8).write(to: game.appendingPathComponent("Amphitheatre.HiLieSave"))
        try Data("log".utf8).write(to: game.appendingPathComponent("Debug.LOG"))

        let files = StartupFiles(places: [.init(name: "wine-documents", root: root,
                                                patterns: ["Labyrinth of Lies/Attic.hia", "Labyrinth of Lies/*.ini"])])
        let entries = files.list()
        #expect(entries.map(\.path) == [
            "wine-documents/Labyrinth of Lies/Attic.hia",
            "wine-documents/Labyrinth of Lies/Attic.hia (unreadable 1765000000)",
            "wine-documents/Labyrinth of Lies/Labyrinth.INI",
        ])
        #expect(entries.map(\.check) == [.wellFormed, .malformed, .wellFormed])
        let expected = SHA256.hash(data: settings).map { String(format: "%02x", $0) }.joined()
        #expect(entries.first?.sha256 == expected)
        #expect(entries.first?.size == settings.count)
        #expect(StartupFiles.status(of: entries) == .unreadable)
        #expect(StartupFiles.status(of: Array(entries.prefix(1))) == .ok)
        #expect(StartupFiles.status(of: []) == .missing)

        let listing = StartupFiles.listing(entries, included: ["wine-documents/Labyrinth of Lies/Labyrinth.INI"])
        #expect(listing.contains("wine-documents/Labyrinth of Lies/Attic.hia\n  113 bytes, changed "))
        #expect(listing.contains("sha256 \(expected)"))
        #expect(listing.components(separatedBy: "its contents are in this report").count == 2)
        #expect(!listing.contains("HiLieSave"))
    }

    @Test("A wrapp's lock names them by volume, in the stores its folder keeps")
    func fromLock() {
        let layout = UserFilesLayout(appSupport: URL(fileURLWithPath: "/tmp/support"), bundleID: "test.program")
        let files = StartupFiles(volumes: [
            VolumeRule(name: "wine-documents", patterns: nil, startupFiles: ["Game/Attic.hia"]),
            VolumeRule(name: "scummvm-saves", patterns: nil),
        ], layout: layout)
        #expect(files.places == [.init(name: "wine-documents", root: layout.volume("wine-documents"), patterns: ["Game/Attic.hia"])])
        #expect(StartupFiles(volumes: [VolumeRule(name: "x", patterns: nil)], layout: layout).isEmpty)
    }
}
