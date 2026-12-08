//
//  InstallerFilesTests.swift
//  WrappKitTests
//
//  What installers' own files say: an MSI's Property table, an
//  InstallShield header's file groups and components, and the text of
//  setup.ini, answer and registry files. The files are built here.

import Foundation
import Testing
@testable import ProgramSample
@testable import WindowsFormats

@Suite("Installer files")
struct InstallerFilesTests {

    /// An MSI whose Property table holds `properties`, its strings in a
    /// pool with `codePage`, references three bytes wide if `longReferences`.
    static func msi(_ properties: [(String, String)], codePage: Int = 1252, longReferences: Bool = false,
                    encoding: String.Encoding = .windowsCP1252) -> Data {
        var strings: [String] = []
        func id(_ string: String) -> Int {
            if let index = strings.firstIndex(of: string) { return index + 1 }
            strings.append(string)
            return strings.count
        }
        let keys = properties.map { id($0.0) }, values = properties.map { id($0.1) }
        var pool = [UInt8](repeating: 0, count: 4)
        pool.put16(codePage & 0xFFFF, at: 0)
        pool.put16((codePage >> 16) | (longReferences ? 0x8000 : 0), at: 2)
        var data: [UInt8] = []
        for string in strings {
            let bytes = [UInt8](string.data(using: encoding) ?? Data())
            var entry = [UInt8](repeating: 0, count: 4)
            entry.put16(bytes.count, at: 0)
            entry.put16(1, at: 2)
            pool += entry
            data += bytes
        }
        let width = longReferences ? 3 : 2
        var table: [UInt8] = []
        for reference in keys + values {
            table += [UInt8(reference & 0xFF), UInt8(reference >> 8 & 0xFF)] + (width == 3 ? [UInt8(reference >> 16)] : [])
        }
        return TestMSI.file(streams: [
            (TestMSI.encodedName("!_StringPool"), pool), (TestMSI.encodedName("!_StringData"), data),
            (TestMSI.encodedName("!Property"), table),
        ])
    }

    @Test("An MSI's Property table is read through its string pool")
    func readsMSIProperties() throws {
        let properties = [
            ("ProductName", "Mystère of the Test Disc"), ("ProductVersion", "1.0.2"), ("Manufacturer", "Test Interactive"),
            ("ProductCode", "{11111111-2222-3333-4444-555555555555}"), ("ProductLanguage", "1036"),
        ]
        for long in [false, true] {
            let read = try #require(MSIProperties.read(data: Self.msi(properties, longReferences: long)))
            #expect(read == Dictionary(uniqueKeysWithValues: properties))
        }
        let utf8 = try #require(MSIProperties.read(data: Self.msi(properties, codePage: 65001, encoding: .utf8)))
        #expect(utf8["ProductName"] == "Mystère of the Test Disc")
        #expect(MSIProperties.read(data: TestMSI.file(summary: TestMSI.summaryInformation(subject: "X"))) == nil)
        #expect(MSIProperties.read(data: Data()) == nil)
    }

    @Test("A damaged MSI gives fewer properties, never a crash")
    func survivesDamagedMSI() {
        let msi = Self.msi([("ProductName", "Test"), ("Manufacturer", "Test Interactive")])
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var damaged = msi
            for _ in 0..<4 {
                damaged[Int.random(in: 0..<damaged.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
            }
            _ = MSIProperties.read(data: damaged)
        }
    }

    /// An InstallShield header (`version`) whose descriptor lists `groups`
    /// and `components`, each in a chain from the first slot.
    static func installShieldHeader(version: Int, groups: [String], components: [String], wide: Bool = false) -> Data {
        let descriptor = 0x200
        var bytes = [UInt8](repeating: 0, count: descriptor + 0x15A + 71 * 4)
        bytes.put32(0x2863_5349, at: 0)
        bytes.put32(version, at: 4)
        bytes.put32(descriptor, at: 12)
        bytes.put32(0x1000, at: 16)
        func chain(_ names: [String], slot: Int) {
            var previous: Int?
            for name in names {
                let nameOffset = bytes.count - descriptor
                bytes += wide ? Array(name.utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } + [0, 0] : Array(name.utf8) + [0]
                let entry = bytes.count - descriptor
                bytes += [UInt8](repeating: 0, count: 12)
                bytes.put32(nameOffset, at: descriptor + entry)
                if let previous { bytes.put32(entry, at: descriptor + previous + 8) } else { bytes.put32(entry, at: slot) }
                previous = entry
            }
        }
        chain(groups, slot: descriptor + 0x3E)
        chain(components, slot: descriptor + 0x15A)
        return Data(bytes)
    }

    @Test("An InstallShield header's file groups and components are read, in either encoding")
    func readsInstallShieldHeader() throws {
        let header = try #require(InstallShieldHeader(data: Self.installShieldHeader(
            version: 0x0100_600C, groups: ["Program Files", "Movies"], components: ["Program", "Movies", "Help"])))
        #expect(header.majorVersion == 6)
        #expect(header.fileGroups == ["Program Files", "Movies"])
        #expect(header.components == ["Program", "Movies", "Help"])
        let wide = try #require(InstallShieldHeader(data: Self.installShieldHeader(
            version: 0x0200_0000 | 2010, groups: ["Données"], components: ["Jeu"], wide: true)))
        #expect(wide.majorVersion == 20)
        #expect(wide.fileGroups == ["Données"])
        #expect(InstallShieldHeader(data: Data("ISc(".utf8)) == nil)
        #expect(InstallShieldHeader(data: Data()) == nil)
    }

    @Test("A header whose chain loops ends rather than spinning")
    func survivesLoopingChain() {
        var bytes = [UInt8](Self.installShieldHeader(version: 0x0100_600C, groups: ["A"], components: []))
        // Point the one entry's next at itself.
        let entry = bytes.count - 12 - 0x200
        bytes.put32(entry, at: 0x200 + entry + 8)
        #expect(InstallShieldHeader(data: Data(bytes))?.fileGroups == ["A"])
    }

    @Test("A sample carries installers' properties, headers and text, and sums them up")
    func sampleCarriesInstallers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("installer-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("SETUP"), withIntermediateDirectories: true)
        try Self.msi([("ProductName", "Test Disc"), ("Manufacturer", "Test Interactive"), ("ARPHELPLINK", "http://x")])
            .write(to: folder.appendingPathComponent("Test.msi"))
        try Self.installShieldHeader(version: 0x0100_600C, groups: ["Program Files"], components: ["Program"])
            .write(to: folder.appendingPathComponent("SETUP/data1.hdr"))
        try Data("[Startup]\r\nAppName=Test Disc\r\nProduct=Test Disc\r\n; a comment=no\r\n".utf8)
            .write(to: folder.appendingPathComponent("SETUP/Setup.ini"))
        try Data("[InstallShield Silent]\r\nVersion=v6.00.000\r\n".utf8).write(to: folder.appendingPathComponent("setup.iss"))
        var reg = Data([0xFF, 0xFE])
        reg.append("Windows Registry Editor Version 5.00\r\n".data(using: .utf16LittleEndian) ?? Data())
        try reg.write(to: folder.appendingPathComponent("game.reg"))

        let sample = try ProgramSample.make(of: folder)
        func analysis(_ path: String) -> FileAnalysis? { sample.entries.first { $0.path == path }?.analysis }
        #expect(analysis("Test.msi")?.msiProperties == ["ProductName": "Test Disc", "Manufacturer": "Test Interactive"])
        #expect(analysis("SETUP/data1.hdr")?.installShield?.fileGroups == ["Program Files"])
        #expect(analysis("SETUP/Setup.ini")?.text?.contains("AppName=Test Disc") == true)
        #expect(analysis("setup.iss")?.text?.hasPrefix("[InstallShield Silent]") == true)
        #expect(analysis("game.reg")?.text?.contains("Windows Registry Editor") == true)
        let summary = sample.summary()
        #expect(summary.contains("Installers' own files:"))
        #expect(summary.contains("  Test.msi: Manufacturer=Test Interactive  ProductName=Test Disc"))
        #expect(summary.contains("  SETUP/data1.hdr: InstallShield 6\n    file groups: Program Files\n    components: Program"))
        #expect(summary.contains("  SETUP/Setup.ini:\n    AppName=Test Disc\n    Product=Test Disc\n"))
        #expect(summary.contains("  setup.iss: an answer file"))
        #expect(summary.contains("  game.reg: a registry file"))
    }
}

extension TestMSI {
    /// A compound file holding `streams`, each in the mini stream: the
    /// header, the FAT (sector 0), the directory (1, 2), the mini FAT (3),
    /// then the mini stream.
    static func file(streams: [(name: String, data: [UInt8])]) -> Data {
        let sector = 512, endOfChain = 0xFFFF_FFFE, free = 0xFFFF_FFFF
        var miniStream: [UInt8] = []
        var miniFAT = [UInt8](repeating: 0xFF, count: sector)
        var starts: [Int] = []
        for stream in streams {
            let first = miniStream.count / 64
            let count = max(1, (stream.data.count + 63) / 64)
            for index in 0..<count {
                miniFAT.put32(index == count - 1 ? endOfChain : first + index + 1, at: (first + index) * 4)
            }
            starts.append(first)
            miniStream += stream.data + [UInt8](repeating: 0, count: count * 64 - stream.data.count)
        }
        let dataSectors = max(1, (miniStream.count + sector - 1) / sector)
        miniStream += [UInt8](repeating: 0, count: dataSectors * sector - miniStream.count)

        var header = [UInt8](repeating: 0, count: sector)
        header.replaceSubrange(0..<8, with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
        header.put16(0x3E, at: 0x18)
        header.put16(3, at: 0x1A)
        header.put16(0xFFFE, at: 0x1C)
        header.put16(9, at: 0x1E)
        header.put16(6, at: 0x20)
        header.put32(1, at: 0x2C)
        header.put32(1, at: 0x30)
        header.put32(4096, at: 0x38)
        header.put32(3, at: 0x3C)
        header.put32(1, at: 0x40)
        header.put32(endOfChain, at: 0x44)
        for index in 0..<109 { header.put32(index == 0 ? 0 : free, at: 0x4C + index * 4) }

        var fat = [UInt8](repeating: 0xFF, count: sector)
        fat.put32(0xFFFF_FFFD, at: 0)
        fat.put32(2, at: 4)
        fat.put32(endOfChain, at: 8)
        fat.put32(endOfChain, at: 12)
        for index in 0..<dataSectors {
            fat.put32(index == dataSectors - 1 ? endOfChain : 4 + index + 1, at: (4 + index) * 4)
        }

        var directory = [UInt8](repeating: 0, count: sector * 2)
        func entry(_ index: Int, name: String, type: Int, start: Int, size: Int) {
            let offset = index * 128
            for (position, unit) in name.utf16.enumerated() { directory.put16(Int(unit), at: offset + position * 2) }
            directory.put16((name.utf16.count + 1) * 2, at: offset + 0x40)
            directory[offset + 0x42] = UInt8(type)
            for link in [0x44, 0x48, 0x4C] { directory.put32(free, at: offset + link) }
            directory.put32(start, at: offset + 0x74)
            directory.put32(size, at: offset + 0x78)
        }
        entry(0, name: "Root Entry", type: 5, start: 4, size: miniStream.count)
        for (index, stream) in streams.prefix(7).enumerated() {
            entry(index + 1, name: stream.name, type: 2, start: starts[index], size: stream.data.count)
        }
        return Data(header + fat + directory + miniFAT + miniStream)
    }

    /// A stream name as Windows Installer packs it (`MSIStreams.decode`
    /// unpacks it): `!` marks a table, then two characters to a unit.
    static func encodedName(_ name: String) -> String {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._")
        var units: [UInt16] = []
        var characters = Array(name)
        if characters.first == "!" {
            units.append(0x4840)
            characters.removeFirst()
        }
        var index = 0
        while index < characters.count {
            guard let first = alphabet.firstIndex(of: characters[index]) else {
                units += Array(String(characters[index]).utf16)
                index += 1
                continue
            }
            if index + 1 < characters.count, let second = alphabet.firstIndex(of: characters[index + 1]) {
                units.append(UInt16(0x3800 + first + (second << 6)))
                index += 2
            } else {
                units.append(UInt16(0x4800 + first))
                index += 1
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}
