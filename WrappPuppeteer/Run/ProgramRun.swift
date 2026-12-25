//
//  ProgramRun.swift
//  WrappPuppeteer
//
//  Launch a wrapp, bring its program up — the save warning dismissed, its
//  window found, in front and where its test expects it — run its test's
//  scenario, and see the program end. The same for every test: what a test
//  does in between is its scenario's (ScenarioRunner).

import Foundation
import AppKit
import CoreGraphics
import Logging
import SecondChanceKit
import PuppeteerCore
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.ProgramRun")

struct ProgramRun {
    struct Options {
        // The waits are sized for a machine with every core busy, where Wine
        // runs many times slower than on an idle one; each ends as soon as
        // what it waits for happens, so they only cost time on a failure.

        /// How long to wait for the game's window once its process is up.
        var windowDetectTimeout: TimeInterval = 300
        /// The longest to wait for the game's process to appear, however
        /// the launch is going: under `--max-runtime`. What ends a launch
        /// that has stopped is `noProgressTimeout`: a launch on a busy Mac
        /// keeps showing progress for as long as it takes, which for a Big
        /// Fish trial's copy protection has been 12 minutes, and a Wine
        /// wrapp may wait up to 600 s for Wine's desktop first
        /// (`GameLauncher.prepareDesktop`).
        var processDetectTimeout: TimeInterval = 2400
        /// How long the wrapp's launch may go without a sign of progress,
        /// as its loading window judges it (`WrappInfo.quiet`), before the
        /// wait for the game's process gives up.
        var noProgressTimeout: TimeInterval = 600
        var infoWindowTimeout: TimeInterval = 60
        /// How long the info window may stay up once the game's window is.
        /// The wrapp closes it as soon as it sees that window, so this is
        /// only slack for a loaded machine.
        var infoWindowCloseTimeout: TimeInterval = 30
        /// How long the game's window may take to go fullscreen once it
        /// has focus. Native fullscreen waits for the window to settle
        /// first, which on a loaded machine can take a while.
        var fullScreenTimeout: TimeInterval = 120
        var quitTimeout: TimeInterval = 300
        /// How long the wrapp's cursor lock may take to finish before the
        /// first click. It waits up to 100 s for the window to settle, then
        /// spends up to ~35 s on middle clicks.
        var cursorLockSettleTimeout: TimeInterval = 180
        /// The most the whole run may take (`ProcessCleanup.limitRuntime`):
        /// above the phases' own limits added up, so only a wedged run meets it.
        var maxRuntime: TimeInterval = 2700
        /// Launch the wrapp with `--debug`
        var debugMode = false
        /// Record the game window into this directory from when it appears
        /// until the run ends — for seeing what a game shows before its menu,
        /// and what the clicks did (`--record`).
        var recordDirectory: URL?
        /// Click nothing: record for this long, then quit (`--record-seconds`).
        var watchOnlySeconds: TimeInterval?
        /// While only watching: when to click the game, in seconds from its
        /// window going fullscreen, to see what a click skips.
        var watchClicks: [TimeInterval] = []
        /// Once at the menu, quit through the game's Quit menu item (⌘⌥Q)
        /// rather than its Exit button (`--quit-from-menu`).
        var quitFromMenu = false
        /// How long the game may take to close once asked to from its menu:
        /// the wrapp waits for Wine, which takes seconds.
        var menuQuitTimeout: TimeInterval = 60
        /// Which of the bundle's tests to run (`menu`, `play`); nil runs its
        /// first (`--test`).
        var testID: String?
        /// Where to write the run's result as JSON (`--result-file`).
        var resultFile: String?
    }

    let wrapp: Wrapp
    let options: Options
    let journal = RunJournal()

    func run() -> PuppetResult {
        let result = runTest()
        if let file = options.resultFile { journal.write(result, to: file) }
        return result
    }

    private func runTest() -> PuppetResult {
        logger.notice("🎮 Starting a test run")
        logger.notice("   App: \(wrapp.appPath)")
        logger.notice("   Engine: \(wrapp.engineSetting)")
        logger.notice("   Executable: \(wrapp.gameExeName)")
        if wrapp.runsInWine {
            logger.notice("   Wine prefix: \(wrapp.winePrefix.path)")
        }
        logger.notice("   Max runtime: \(Int(options.maxRuntime))s")

        ProcessCleanup.install(cleanupCommands: wrapp.cleanupCommands)

        // What to do once the game is up: its bundle's test, its scenario,
        // parameters and needles (docs/testing.md#scenarios).
        let program = TestData.program(of: wrapp)
        let test: ProgramTest
        do {
            test = try TestData.test(forProgram: program, run: options.testID, edition: TestData.edition(of: wrapp))
        } catch {
            return .failed("Couldn't read \(program)'s test: \(error)")
        }
        journal.identify(program: program, test: test.id, scenario: test.scenario.id)
        logger.notice("   Test: \(test.id) (\(test.scenario.id), \(test.tier))")

        // The wrapp and the game serve their windows on sockets here
        // (docs/wine-in-process-helpers.md#puppet-control).
        guard let directory = makeControlDirectory() else {
            return .failed("Couldn't create a directory for the wrapp's control sockets")
        }
        defer { try? FileManager.default.removeItem(atPath: directory) }

        // Saves and settings go in here too, gone with it, not the player's
        // (WrappTemplate/Configuration.swift): one the player set to play
        // in a window would fail the fullscreen check, and a test mustn't
        // change theirs. A test that starts from saved games has them laid
        // in first (`tests.runs[].fixtures`, docs/testing.md#fixtures).
        let dataDirectory = directory + "/data"
        // A wrapp that freezes (`WrappHeartbeat`) is caught, its stacks taken
        // (`FailureCapture`), and the test fails saying so: a freeze is a
        // fault to find and fix, not one to launch past.
        if let failure = layData(into: dataDirectory, fixture: test.fixture) { return failure }
        // Before the launch: what the test's tools need setting up isn't the
        // program's time (docs/testing.md).
        if options.watchOnlySeconds == nil, test.needles.needles.contains(where: { $0.spec.kind == .text }) {
            TextRecognizer.prepare()
        }
        let session: Session
        switch bringUp(directory: directory, dataDirectory: dataDirectory, test: test) {
        case .up(let up):
            if let seconds = options.watchOnlySeconds {
                defer { up.recorder?.stop() }
                return watchOnly(up, seconds: seconds)
            }
            let runner = ScenarioRunner(session: up, test: test)
            // A failed scenario leaves the wrapp and the game running, so
            // what they were doing is caught before they're ended (a frozen
            // Lost Queen was once ended first, leaving nothing of it).
            if let failure = runner.run() {
                let wrappFrozen = !up.app.isTerminated && WrappHeartbeat(socket: up.wrappSocket).confirmFrozen()
                FailureCapture.capture(wrappPid: up.app.processIdentifier, gamePid: up.gamePid)
                up.recorder?.stop()
                up.forceQuit()
                return .failed(wrappFrozen ? "The wrapp froze (\(failure))" : failure)
            }
            session = up
        case .over(let result):
            return result
        case .frozen(let reason):
            return .failed(reason)
        }
        defer { session.recorder?.stop() }

        logger.notice("⏳ Waiting for game to exit...")
        let quitTimeout = options.quitFromMenu ? options.menuQuitTimeout : options.quitTimeout
        if ProcessControl.waitForTermination(session.app, helperPid: session.gamePid, timeout: quitTimeout) {
            logger.notice("✅ Game exited cleanly")
            return .passed
        }
        // Wine's Quit has hung for good before (with the game's process made
        // an accessory app), stuck in -[NSApplication terminate:].
        if options.quitFromMenu {
            logger.error("❌ Quitting from the game's menu didn't close it within \(Int(quitTimeout))s")
            session.diagnosticCapture(prefix: "menu-quit")
            FailureCapture.capture(wrappPid: session.app.processIdentifier, gamePid: session.gamePid)
            session.forceQuit()
            return .failed("Quitting from the game's menu (as ⌘⌥Q does) didn't close the game within \(Int(quitTimeout))s")
        }

        logger.warning("⚠️  Game did not exit cleanly, force quitting...")
        session.forceQuit()
        Thread.sleep(forTimeInterval: 2)
        if session.app.isTerminated {
            logger.notice("✅ Game force-quit successful")
            return .forcedQuit
        }
        return .failed("Failed to quit game even after force-quit")
    }

    /// The saves and settings directory for a launch, emptied, with the
    /// test's fixture laid in (`tests.runs[].fixtures`,
    /// docs/testing.md#fixtures). The failure, if it couldn't be.
    private func layData(into dataDirectory: String, fixture: Fixture?) -> PuppetResult? {
        if FileManager.default.fileExists(atPath: dataDirectory) {
            do {
                try FileManager.default.removeItem(atPath: dataDirectory)
            } catch {
                return .failed("Couldn't empty \(dataDirectory) for the launch: \(error)")
            }
        }
        guard let fixture else { return nil }
        do {
            try fixture.lay(into: URL(fileURLWithPath: dataDirectory, isDirectory: true), bundleID: wrapp.bundleID)
            logger.notice("   Fixture: \(fixture.id) (\(fixture.info.description)), laid into \(fixture.stores.joined(separator: ", "))")
            return nil
        } catch {
            return .failed("Couldn't lay the test's fixture \(fixture.id) in: \(error)")
        }
    }

    /// Click nothing but the clicks asked for, record, then quit
    /// (`--record-seconds`).
    private func watchOnly(_ session: Session, seconds: TimeInterval) -> PuppetResult {
        let fullscreenAt = Date()
        for at in options.watchClicks {
            let wait = at - Date().timeIntervalSince(fullscreenAt)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            // Inside a 4:3 picture on a wide screen, near its top-left
            // corner, where no menu has a button: as a splash's click is.
            guard let size = session.game.state()?.size else { continue }
            let point = CGPoint(x: size.width * 0.2, y: size.height * 0.12)
            logger.notice("🖱️  [\(String(format: "%.1f", Date().timeIntervalSince(fullscreenAt)))s after fullscreen] Clicking at \(Int(point.x)),\(Int(point.y))")
            session.game.click(at: point)
        }
        let remaining = seconds - Date().timeIntervalSince(session.recordingStart)
        logger.notice("🎥 Watching for another \(Int(max(remaining, 0)))s\(options.watchClicks.isEmpty ? ", clicking nothing" : "")...")
        if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
        session.forceQuit()
        return .passed
    }

    /// A private directory for the sockets, short enough for a socket's path.
    private func makeControlDirectory() -> String? {
        let directory = "/tmp/wrapp-puppeteer-\(getpid())"
        try? FileManager.default.removeItem(atPath: directory)
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            return directory
        } catch {
            logger.critical("❌ Couldn't create \(directory): \(error.localizedDescription)")
            return nil
        }
    }
}
