//
//  HerSettingsFileTests.swift
//  SecondChanceKitTests
//
//  Keeping the later Her games' settings file safe, and putting it back.

import Foundation
@testable import SecondChanceKit
import Testing

@Suite("Her Interactive engine's settings file, kept and put back")
struct HerSettingsFileTests {
    /// A game's folder in Documents and a wrapp's settings folder, in a
    /// folder of their own.
    private struct Place {
        let root: URL
        let game: URL
        let wrappSettings: URL
        var settings: URL { game.appendingPathComponent("Attic.hia") }
        var copy: URL { HerSettingsFile.lastGoodCopy(inWrappSettings: wrappSettings) }

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("HerSettingsFileTests-\(UUID().uuidString)")
            game = root.appendingPathComponent("Documents/Labyrinth of Lies")
            wrappSettings = root.appendingPathComponent("wrapp-settings")
            try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        }

        func account(_ state: HerEngineLog.Account.State) -> HerEngineLog.Account {
            HerEngineLog.Account(state: state, log: game.appendingPathComponent("Debug.LOG"), tail: [], files: [])
        }

        /// Everything in the game's folder, by name.
        func names() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: game.path).sorted()
        }
    }

    private let good = Data("good settings".utf8)
    private let damaged = Data(repeating: 0, count: 50)
    private let now = Date(timeIntervalSince1970: 1_000)

    @Test("A clean quit's settings file is copied into the wrapp's settings, replacing the last copy")
    func keptAfterCleanQuit() throws {
        let place = try Place()
        defer { try? FileManager.default.removeItem(at: place.root) }
        try Data("older".utf8).write(to: place.settings)
        #expect(try HerSettingsFile.keepLastGood(after: place.account(.goodExit), inWrappSettings: place.wrappSettings))
        try good.write(to: place.settings)
        #expect(try HerSettingsFile.keepLastGood(after: place.account(.goodExit), inWrappSettings: place.wrappSettings))
        #expect(try Data(contentsOf: place.copy) == good)
        #expect(place.copy.path.hasPrefix(place.wrappSettings.path))
    }

    @Test("Nothing is kept from a run that didn't quit cleanly, or with no settings file", arguments: [
        HerEngineLog.Account.State.stopped, .earlier,
    ])
    func notKept(state: HerEngineLog.Account.State) throws {
        let place = try Place()
        defer { try? FileManager.default.removeItem(at: place.root) }
        try damaged.write(to: place.settings)
        #expect(try !HerSettingsFile.keepLastGood(after: place.account(state), inWrappSettings: place.wrappSettings))
        try FileManager.default.removeItem(at: place.settings)
        #expect(try !HerSettingsFile.keepLastGood(after: place.account(.goodExit), inWrappSettings: place.wrappSettings))
        #expect(!FileManager.default.fileExists(atPath: place.copy.path))
    }

    @Test("An unreadable settings file is set aside and the last clean quit's copy put back, the copy kept")
    func restored() throws {
        let place = try Place()
        defer { try? FileManager.default.removeItem(at: place.root) }
        try good.write(to: place.settings)
        try HerSettingsFile.keepLastGood(after: place.account(.goodExit), inWrappSettings: place.wrappSettings)
        try damaged.write(to: place.settings)

        let repair = HerSettingsFile.repair(place.settings, inWrappSettings: place.wrappSettings, copyFailed: false, now: now)
        #expect(repair == .restored)
        #expect(try Data(contentsOf: place.settings) == good)
        #expect(try Data(contentsOf: place.game.appendingPathComponent("Attic.hia (unreadable 1000)")) == damaged)
        #expect(try Data(contentsOf: place.copy) == good)
    }

    @Test("With no copy, the unreadable settings file is set aside and the game starts without one")
    func resetWithoutCopy() throws {
        let place = try Place()
        defer { try? FileManager.default.removeItem(at: place.root) }
        try damaged.write(to: place.settings)

        let repair = HerSettingsFile.repair(place.settings, inWrappSettings: place.wrappSettings, copyFailed: false, now: now)
        #expect(repair == .reset)
        #expect(try place.names() == ["Attic.hia (unreadable 1000)"])
    }

    @Test("A copy put back that fails too is set aside, and the game starts without one")
    func copyFailedToo() throws {
        let place = try Place()
        defer { try? FileManager.default.removeItem(at: place.root) }
        try damaged.write(to: place.settings)
        try FileManager.default.createDirectory(at: place.copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try damaged.write(to: place.copy)

        let repair = HerSettingsFile.repair(place.settings, inWrappSettings: place.wrappSettings, copyFailed: true, now: now)
        #expect(repair == .reset)
        #expect(try place.names() == ["Attic.hia (unreadable 1000)"])
        #expect(!FileManager.default.fileExists(atPath: place.copy.path))
        let copies = try FileManager.default.contentsOfDirectory(atPath: place.copy.deletingLastPathComponent().path)
        #expect(copies == ["Attic.hia (unreadable 1000)"])
    }

    @Test("A settings file that can't be moved is left as it was")
    func couldntMove() throws {
        let place = try Place()
        defer { try? FileManager.default.removeItem(at: place.root) }
        let repair = HerSettingsFile.repair(place.settings, inWrappSettings: place.wrappSettings, copyFailed: false, now: now)
        #expect(repair == .couldntMove)
    }

    @Test("Each repair round-trips through the argument the wrapp starts itself afresh with")
    func arguments() {
        for repair in HerSettingsFile.Repair.allCases {
            let options = WrappLaunchOptions(arguments: ["WrappTemplate", WrappLaunchOptions.afterGameSettingsArgument(repair)])
            #expect(options.afterGameSettings == repair)
        }
    }
}
