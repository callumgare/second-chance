//
//  Session.swift
//  WrappPuppeteer
//
//  One launched program under test: the wrapp and the game, the control
//  sockets they serve, and what every part of a run does with them —
//  diagnostic captures, warnings, focus, ending the wrapp.

import Foundation
import AppKit
import CoreGraphics
import Logging
import PuppeteerCore
import SecondChanceKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.Session")

/// A program launched and up: its window found, in front, and where its
/// test expects it (`ProgramRun.bringUp`). What the scenario runner and its
/// checks act through.
final class Session {
    let wrapp: Wrapp
    let options: ProgramRun.Options
    let app: NSRunningApplication
    /// The run's private directory, holding the control sockets and the
    /// wrapp's app support folder (`data/`).
    let directory: String
    let wrappSocket: ControlSocket
    let game: WindowControl
    /// The game's process: the one serving the socket whose window is the
    /// game's.
    let gamePid: Int32
    /// The process whose window is the game's, whose focus is the game's:
    /// the game's own, or the wrapp's when it shows the game's screen
    /// (Basilisk II's Mac).
    let windowPid: Int32
    /// What happened, for the run's result (`ProgramTestResult`).
    let journal: RunJournal
    /// Recording the game's window (`--record`), from when it appeared.
    let recorder: WindowRecorder?
    let recordingStart = Date()

    init(wrapp: Wrapp, options: ProgramRun.Options, app: NSRunningApplication, directory: String, wrappSocket: ControlSocket,
         game: WindowControl, gamePid: Int32, windowPid: Int32, journal: RunJournal, recorder: WindowRecorder?) {
        self.wrapp = wrapp
        self.options = options
        self.app = app
        self.directory = directory
        self.wrappSocket = wrappSocket
        self.game = game
        self.gamePid = gamePid
        self.windowPid = windowPid
        self.journal = journal
        self.recorder = recorder
    }

    /// The launch's own app support folder (`SECOND_CHANCE_APP_SUPPORT_DIR`),
    /// where its stores are.
    var dataDirectory: URL { URL(fileURLWithPath: directory + "/data", isDirectory: true) }

    /// One of the wrapp's own stores, in this launch's app support folder.
    func storeFolder(_ name: String) -> URL {
        UserFilesLayout(appSupport: dataDirectory, bundleID: wrapp.bundleID).volume(name)
    }

    var focusStrategy: FocusStrategy {
        Self.focusStrategy(wrapp: wrapp, game: game)
    }

    static func focusStrategy(wrapp: Wrapp, game: WindowControl) -> FocusStrategy {
        wrapp.judgesFocusByFullscreen ? .reportsFullscreen({ game.state()?.fullscreen == true }) : .frontmost
    }

    /// Capture the game window, through the game, into /tmp for diagnosing a
    /// failure later, and log where. The integration test attaches every
    /// capture logged with 📸 to its results.
    func diagnosticCapture(prefix: String) {
        Self.diagnosticCapture(game, prefix: prefix, journal: journal)
    }

    static func diagnosticCapture(_ game: WindowControl, prefix: String, journal: RunJournal) {
        let path = "/tmp/\(prefix)-window-\(Int(Date().timeIntervalSince1970)).png"
        if game.capture(to: path) != nil {
            logger.notice("📸 Game window: \(path)")
            journal.captured(path)
        }
    }

    /// A screenshot of the whole screen, which shows what else was in front —
    /// but only if WrappPuppeteer happens to have Screen Recording, which it
    /// doesn't need. Named apart from `diagnosticCapture`'s, which is often
    /// taken in the same second.
    static func optionalScreenshot(prefix: String, journal: RunJournal) {
        guard CGPreflightScreenCaptureAccess() else {
            logger.notice("No full-screen screenshot: WrappPuppeteer doesn't have Screen Recording")
            return
        }
        if let path = ScreenCapture.captureScreen(prefix: "\(prefix)-screen") {
            logger.notice("📸 Full screen screenshot: \(path)")
            journal.captured(path)
        }
    }

    func optionalScreenshot(prefix: String) {
        Self.optionalScreenshot(prefix: prefix, journal: journal)
    }

    /// A warning for the integration test, which records it without failing
    /// the game (`AppPuppetRunner.judge`): something that slows the run or
    /// may stop working, rather than the game not working.
    func warnForTest(_ text: String) {
        logger.warning("WRAPP_PUPPETEER: warning: \(text)")
        journal.warned(text)
    }

    /// End the wrapp, then its engine, each firmly only if it won't go.
    func forceQuit() {
        ProcessControl.forceQuit(app) { wrapp.endEngine() }
    }

    /// Show the click ring where a window point is on screen. The game's
    /// window position comes from the on-screen window list, which needs no
    /// permission.
    func showClick(at point: CGPoint) {
        guard let window = WindowFinder.mainWindow(ofPid: windowPid) else { return }
        InputControl.showClick(at: CGPoint(x: window.bounds.minX + point.x, y: window.bounds.minY + point.y))
    }

    /// How long a window may blink in front of the game, the game coming
    /// back by itself, before the game counts as having lost focus. Iji's
    /// relaunch lost a run to one: by the time the front was named, the
    /// game was in front again. Nothing signals a blink's end, so it's timed.
    static let focusBlink: TimeInterval = 1.5

    /// Nil while the game is in front, or comes back within `focusBlink` by
    /// itself; otherwise what was in front when it was first missed, named
    /// then rather than once the moment has passed.
    func lostFocus() -> String? {
        let strategy = focusStrategy
        guard !FocusDetector.isFocused(pid: windowPid, strategy: strategy) else { return nil }
        let front = WindowFinder.describeFront()
        let deadline = Date().addingTimeInterval(Self.focusBlink)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            if FocusDetector.isFocused(pid: windowPid, strategy: strategy) {
                logger.warning("    ⚠️  \(front) came in front for a moment; the game is back")
                return nil
            }
        }
        return front
    }

    /// Whether the game is in front now.
    var isFocused: Bool { FocusDetector.isFocused(pid: windowPid, strategy: focusStrategy) }

    /// Bring the game back in front after something else took it during a
    /// sequence of keys, saying what was in front, so the log tells a lost
    /// key from one the program ignored.
    func regainFocus(before key: String) -> FocusWaitResult {
        logger.warning("    ⚠️  The game isn't in front before \(key) (\(WindowFinder.describeFront()) is): bringing it back to start its keys again")
        let result = FocusDetector.waitForFocus(pid: windowPid, strategy: focusStrategy, activate: wrapp.activatesForFocus, timeout: 60,
                                                settleDelay: 1)
        // What the game's own window says: in front and key, yet a program
        // may still ignore its keys after being switched away from (Iji does).
        if result == .focused, let state = game.state() {
            logger.notice("    Back in front: the game's window says active \(state.active), key \(state.key)")
        }
        return result
    }

    /// The game's picture now, for telling when a key has taken effect.
    func pictureProbe() -> ImageFingerprint? {
        let path = "\(directory)/key-probe.png"
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard game.capture(to: path) != nil else { return nil }
        return ImageFingerprint(imageAt: path)
    }

    /// How long a key that changes little (a menu's cursor) is waited on
    /// before the next goes anyway.
    static let keyChangeWait: TimeInterval = 10

    /// Wait until the picture differs from `before`: the program has taken the
    /// key, and a screen it opens has come up, before the next key is pressed
    /// (Iji's title screen takes seconds to open, and keys sent meanwhile are
    /// lost). A key that changes little (a menu's cursor) is waited on for at
    /// most `keyChangeWait`, then the next goes anyway.
    func waitForChange(from before: ImageFingerprint?, after key: String) {
        let started = Date()
        guard let before else {
            Thread.sleep(forTimeInterval: 1.5)
            return
        }
        while Date().timeIntervalSince(started) < Self.keyChangeWait {
            Thread.sleep(forTimeInterval: 0.5)
            if let now = pictureProbe(), now.distance(to: before) > SplashScreen.matchDistance {
                // A moment more for it to finish drawing.
                Thread.sleep(forTimeInterval: 0.5)
                logger.notice("    \(key) took effect after \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
                return
            }
        }
        logger.notice("    no visible change \(Int(Self.keyChangeWait))s after \(key); going on")
    }
}
