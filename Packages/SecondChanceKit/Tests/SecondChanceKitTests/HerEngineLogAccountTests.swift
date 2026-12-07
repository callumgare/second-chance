//
//  HerEngineLogAccountTests.swift
//  SecondChanceKitTests
//
//  What the later Her games' own log says of a run that ended badly.

import Foundation
@testable import SecondChanceKit
import Testing

@Suite("Her Interactive engine log's account of a bad run")
struct HerEngineLogAccountTests {
    /// A Documents folder with Labyrinth of Lies' folder in it, as a wrapp
    /// keeps it: its settings, its autosave and its log.
    private func documents(log: String, logModified: Date) throws -> URL {
        let documents = FileManager.default.temporaryDirectory
            .appendingPathComponent("HerEngineLogAccountTests-\(UUID().uuidString)")
        let folder = documents.appendingPathComponent("Labyrinth of Lies")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("[Nancy Data]\r\nWindowMode=2\r\n".utf8).write(to: folder.appendingPathComponent("Labyrinth.INI"))
        try Data(repeating: 7, count: 113).write(to: folder.appendingPathComponent("Attic.hia"))
        let logFile = folder.appendingPathComponent(HerEngineLog.fileName)
        try Data(log.utf8).write(to: logFile)
        try FileManager.default.setAttributes([.modificationDate: logModified], ofItemAtPath: logFile.path)
        return documents
    }

    private let started = Date()

    @Test("A run that stopped while loading its autosave says how far it got, and what its folder holds")
    func stopped() throws {
        let log = [
            "00008 000000000000:      Texture Filter: Linear",
            "00009 000000000000:  Attempting to load file 'Attic.hia'",
        ].joined(separator: "\r\n") + "\r\n"
        let documents = try documents(log: log, logModified: started.addingTimeInterval(2))
        defer { try? FileManager.default.removeItem(at: documents) }

        let account = try #require(HerEngineLog.account(inDocuments: documents, since: started))
        #expect(account.state == .stopped)
        #expect(account.tail.last == "00009 000000000000:  Attempting to load file 'Attic.hia'")
        #expect(account.files.map(\.name) == ["Attic.hia", "Debug.LOG", "Labyrinth.INI"])
        #expect(account.files.first?.size == 113)
    }

    @Test("A log that ends in the good exit says so; one from an earlier launch says that")
    func states() throws {
        let clean = "00024 000000004160:  Attempting to save game 'Attic.hia'\r\n00025 000000004160:  ExitInstance(), good exit...\r\n"
        let fresh = try documents(log: clean, logModified: started.addingTimeInterval(60))
        defer { try? FileManager.default.removeItem(at: fresh) }
        #expect(HerEngineLog.account(inDocuments: fresh, since: started)?.state == .goodExit)

        let old = try documents(log: clean, logModified: started.addingTimeInterval(-3_600))
        defer { try? FileManager.default.removeItem(at: old) }
        #expect(HerEngineLog.account(inDocuments: old, since: started)?.state == .earlier)
    }

    @Test("Only a log's last lines are kept")
    func tail() throws {
        let lines = (0..<100).map { String(format: "%05d 000000000000:  line %d", $0, $0) }
        let documents = try documents(log: lines.joined(separator: "\r\n"), logModified: started)
        defer { try? FileManager.default.removeItem(at: documents) }
        let account = try #require(HerEngineLog.account(inDocuments: documents, since: started))
        #expect(account.tail == Array(lines.suffix(HerEngineLog.Account.tailLength)))
    }

    // Labyrinth of Lies on Wine 11.23 (2026-12-07), given an Attic.hia cut
    // short and then an empty one: it quit 2 s in, before drawing, each time.
    @Test("An autosave the log says the game couldn't read is found, and set aside rather than deleted", arguments: [
        ["00010 000000000000:  Failed to read an OutputBuffer key from file", "00011 000000000000:  Failed to read main info"],
        ["00010 000000000000:  Failed to skip meta info"],
    ])
    func unreadableAutosave(failure: [String]) throws {
        let log = (["00009 000000000000:  Attempting to load file 'Attic.hia'"] + failure).joined(separator: "\r\n") + "\r\n"
        let documents = try documents(log: log, logModified: started.addingTimeInterval(2))
        defer { try? FileManager.default.removeItem(at: documents) }
        let account = try #require(HerEngineLog.account(inDocuments: documents, since: started))
        let autosave = try #require(HerEngineLog.unreadableAutosave(in: account))
        #expect(autosave.lastPathComponent == "Attic.hia")

        let aside = try HerEngineLog.setAside(autosave, now: Date(timeIntervalSince1970: 1_000))
        #expect(aside.lastPathComponent == "Attic.hia (unreadable 1000)")
        #expect(!FileManager.default.fileExists(atPath: autosave.path))
        #expect(try Data(contentsOf: aside).count == 113)
    }

    @Test("An autosave read without trouble, or a log from an earlier launch, blames nothing")
    func readableAutosave() throws {
        let loaded = "00009 000000000000:  Attempting to load file 'Attic.hia'\r\n00010 000000000027:  Ref file UI_FRAME_OVL has width 1028\r\n"
        let fine = try documents(log: loaded, logModified: started.addingTimeInterval(2))
        defer { try? FileManager.default.removeItem(at: fine) }
        #expect(HerEngineLog.unreadableAutosave(in: try #require(HerEngineLog.account(inDocuments: fine, since: started))) == nil)

        let failed = "00009 000000000000:  Attempting to load file 'Attic.hia'\r\n00010 000000000000:  Failed to skip meta info\r\n"
        let old = try documents(log: failed, logModified: started.addingTimeInterval(-60))
        defer { try? FileManager.default.removeItem(at: old) }
        #expect(HerEngineLog.unreadableAutosave(in: try #require(HerEngineLog.account(inDocuments: old, since: started))) == nil)
    }

    @Test("A game that keeps no such log has no account")
    func noLog() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("HerEngineLogAccountTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty.appendingPathComponent("Saves"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(HerEngineLog.account(inDocuments: empty, since: started) == nil)
        #expect(HerEngineLog.account(inDocuments: empty.appendingPathComponent("missing"), since: started) == nil)
    }
}
