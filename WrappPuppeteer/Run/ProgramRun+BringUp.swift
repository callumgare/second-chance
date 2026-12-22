//
//  ProgramRun+BringUp.swift
//  WrappPuppeteer
//
//  From launching the wrapp to its program's window up, in front and where
//  its test expects it: the save warning, the game's process and window,
//  the wrapp's loading window closing, focus, and fullscreen or not.

import Foundation
import AppKit
import CoreGraphics
import Logging
import SecondChanceKit
import PuppeteerCore
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.ProgramRun")

extension ProgramRun {
    enum BringUp {
        case up(Session)
        /// The run is over before the scenario: failed, the wrapp ended.
        case over(PuppetResult)
        /// The wrapp froze (`WrappHeartbeat`), and has been force quit, its
        /// stacks taken: the test fails saying so.
        case frozen(String)
    }

    /// Launch the wrapp with its control sockets in `directory` and its app
    /// support folder at `dataDirectory`, and bring the program up.
    func bringUp(directory: String, dataDirectory: String, test: ProgramTest) -> BringUp {
        let wrappSocket = ControlSocket(path: directory + "/wrapp.sock")

        // A game started with the cursor at the top of the screen has its
        // fullscreen window's title bar showing until the mouse moves, over
        // the top of every capture (docs/testing.md). The middle of the left
        // edge is in the bar beside the picture on a widescreen display, so
        // a game that draws its own cursor doesn't draw it over the splash
        // screens, and is clear of the menu bar, the Dock and hot corners.
        // Moving the cursor needs no permission; all the test's clicks go
        // through the game's socket, so nothing moves it back.
        let screen = CGDisplayBounds(CGMainDisplayID())
        CGWarpMouseCursorPosition(CGPoint(x: screen.minX + 2, y: screen.midY))

        // Muted, its sound still measured, unless whoever started this said
        // SECOND_CHANCE_MUTE=0 (docs/testing.md#muted).
        // A ScummVM game logs each scene it loads beside its saves, for a
        // stage waiting on a scene (docs/testing.md#tests-and-tiers).
        let environment = ["SECOND_CHANCE_PUPPET_DIR": directory, "SECOND_CHANCE_APP_SUPPORT_DIR": dataDirectory,
                           WrappMute.variable: ProcessInfo.processInfo.environment[WrappMute.variable] ?? "1",
                           "SECOND_CHANCE_SCUMMVM_DEBUG": ProcessInfo.processInfo.environment["SECOND_CHANCE_SCUMMVM_DEBUG"] ?? "Scene"]
        let launchedAt = Date()
        guard let app = ProcessControl.launch(appPath: wrapp.appPath, arguments: options.debugMode ? ["--debug"] : [],
                                              environment: environment) else {
            return .over(.failed("Failed to launch game"))
        }
        ProcessCleanup.track(appPid: app.processIdentifier, helperPid: nil)
        // Every way out of the bring-up from here is a failure: catch what
        // the wrapp and the game were doing first (`FailureCapture`).
        let forceQuit = {
            FailureCapture.capture(wrappPid: app.processIdentifier, gamePid: GameSockets(directory: directory).pids().first)
            ProcessControl.forceQuit(app) { wrapp.endEngine() }
        }
        // A wait that fails because the wrapp froze is a freeze, not the
        // game failing: told apart before the force quit.
        let heartbeat = WrappHeartbeat(socket: wrappSocket)
        let fail = { (reason: String) -> BringUp in
            let frozen = !app.isTerminated && heartbeat.confirmFrozen()
            forceQuit()
            return frozen ? .frozen("The wrapp froze (\(reason))") : .over(.failed(reason))
        }

        let appName = app.localizedName ?? "WrappTemplate"
        logger.notice("ℹ️  Game process: \(appName) (PID: \(app.processIdentifier))")

        if wrapp.runsInWine {
            logger.notice("ℹ️  Wine game - checking for info window...")
            Thread.sleep(forTimeInterval: 1)
            guard InfoWindow.dismiss(wrapp: wrappSocket, timeout: options.infoWindowTimeout) else {
                return fail("Failed to dismiss info window")
            }
        }

        let gamePid: Int32
        let windowPid: Int32
        switch waitForGameWindow(directory: directory, launchedAt: launchedAt, heartbeat: heartbeat) {
        case .found(let pid, let shownBy, _):
            gamePid = pid
            windowPid = shownBy
        case .failed(let reason):
            return fail(reason)
        }

        logger.notice("ℹ️  Game process PID: \(gamePid)")
        ProcessCleanup.track(appPid: app.processIdentifier, helperPid: gamePid)
        // Each process the helper is in serves on a socket of its own: a game
        // that runs as two processes, as Armadillo's do, has it in both, and
        // the one to talk to is the one with the window.
        let game = WindowControl(socket: ControlSocket(path: directory + "/game-\(gamePid).sock"))

        // The game refuses captures until its window is in its fullscreen
        // Space, so the frames start there.
        let recorder = options.recordDirectory.map { WindowRecorder(window: game, directory: $0, interval: 0.25) }
        recorder?.start()
        let session = Session(wrapp: wrapp, options: options, app: app, directory: directory, wrappSocket: wrappSocket, game: game,
                              gamePid: gamePid, windowPid: windowPid, journal: journal, recorder: recorder)
        let over = { (reason: String) -> BringUp in
            recorder?.stop()
            return fail(reason)
        }

        // Checked before waiting for focus: a wrapp that missed the game
        // starting leaves "Loading…" over the game until it exits, and never
        // brings the game to the front either, so the focus wait would fail
        // first and hide the cause.
        guard InfoWindow.waitForClose(wrapp: wrappSocket, timeout: options.infoWindowCloseTimeout) else {
            session.optionalScreenshot(prefix: "info-window-still-open")
            return over("The wrapp's info window was still open \(Int(options.infoWindowCloseTimeout))s after the game's window appeared")
        }

        switch waitForGameFocus(session) {
        case .focused:
            break
        case .timedOut:
            return over("Game window did not become active in time")
        case .blocked(let reason):
            recorder?.stop()
            forceQuit()
            return .over(.failed("Game window couldn't become active: \(reason)"))
        }

        // What window the bundle's test expects (`tests.window`): a game
        // meant to be fullscreen must reach a fullscreen Space (native
        // fullscreen for Wine, `-f` for ScummVM), since a game left in a
        // window still plays and nothing else here would notice; one meant
        // to stay windowed must not. With no expectation, a game whose launch
        // doesn't keep it windowed is expected fullscreen, as every one was.
        let expectsFullscreen = test.window.map { $0 == "fullscreen" } ?? !wrapp.keepsWindowed
        if !expectsFullscreen {
            if !staysWindowed(session) {
                return over("Game window went into a fullscreen Space, but its test expects it windowed")
            }
        } else {
            let waited = Date()
            if !waitForFullScreen(session, heartbeat: heartbeat) {
                return over("Game window did not go into a fullscreen Space within \(Int(Date().timeIntervalSince(waited)))s")
            }
        }
        return .up(session)
    }

    private enum GameWindowWait {
        /// `pid` serves the game's socket; `windowPid` has its window.
        case found(pid: Int32, windowPid: Int32, windows: [WindowInfo])
        case failed(String)
    }

    /// Wait for the game's process, then its window. Found: the PID of the
    /// game process with the window, and its windows.
    ///
    /// The game is whichever process serves `game-<pid>.sock` in this run's
    /// control `directory`: the helper arms only in the game's own program,
    /// started by the wrapp this run launched
    /// (docs/wine-in-process-helpers.md#puppet-control). So another game of
    /// the same name — most Nancy Drew games are `Game.exe` — started by
    /// someone else meanwhile is never taken for it, as it could be when the
    /// game was found by its name.
    private func waitForGameWindow(directory: String, launchedAt: Date, heartbeat: WrappHeartbeat) -> GameWindowWait {
        let processName = wrapp.gameProcessName
        let games = GameSockets(directory: directory)
        logger.notice("⏳ Waiting for game process (while the launch shows progress, at most \(Int(options.processDetectTimeout))s), then its window...")
        let start = Date()
        let timedOut = "Game process or window did not appear in time"

        logger.notice("[Step 1] Waiting for \(processName) to serve its control socket...")
        let processDeadline = start.addingTimeInterval(options.processDetectTimeout)
        var lastLog = start
        var first = games.pids()
        while first.isEmpty {
            guard Date() < processDeadline, !heartbeat.isFrozen() else {
                return .failed(noSocket(processName: processName, launchedAt: launchedAt) ?? timedOut)
            }
            // The wrapp itself has said the launch failed: nothing more to
            // wait for (a Big Fish game whose DRM ended without starting it
            // once kept a run waiting out its 40 minutes).
            if heartbeat.launchFailed {
                logger.critical("❌ The wrapp says the launch failed, and \(processName) never appeared")
                return .failed(noSocket(processName: processName, launchedAt: launchedAt)
                    ?? "The wrapp said the launch failed, and \(processName) never appeared")
            }
            if let quiet = heartbeat.secondsWithoutProgress, quiet >= options.noProgressTimeout {
                logger.critical("❌ The wrapp's launch has shown no sign of progress for \(Int(quiet))s")
                return .failed(noSocket(processName: processName, launchedAt: launchedAt)
                    ?? "The launch showed no sign of progress for \(Int(quiet))s, and \(processName) never appeared")
            }
            if Date().timeIntervalSince(lastLog) >= 5 {
                let quiet = heartbeat.secondsWithoutProgress.map { ", last sign of progress \(Int($0))s ago" } ?? ""
                logger.notice("   [\(Int(Date().timeIntervalSince(start)))s] Waiting for \(processName)\(quiet)...")
                lastLog = Date()
            }
            Thread.sleep(forTimeInterval: 0.5)
            first = games.pids()
        }
        let firstPid = first[0]
        logger.notice("✅ \(processName) process detected (PID: \(first.map(String.init).joined(separator: ", ")))")
        // A program whose screen another process shows (the wrapp, for
        // Basilisk II's Mac) has no window of its own: its helper names the
        // process whose window it is.
        // Asked until the helper answers: its socket is served once it
        // exists, but may not be listening yet, and a hello refused then
        // left a hosted game's window, which is the wrapp's, never matched
        // (a December 2026 run waited out its 5 minutes on one).
        let helloSocket = ControlSocket(path: directory + "/game-\(firstPid).sock")
        var shownBy: Int32?
        var helloAnswered = false
        var lastHello = Date.distantPast
        let askHello = {
            guard !helloAnswered, Date().timeIntervalSince(lastHello) >= 1 else { return }
            lastHello = Date()
            guard let reply = helloSocket.request(.hello, timeout: 10) else { return }
            helloAnswered = true
            shownBy = PuppetHello(reply).shownBy
            if let shownBy {
                logger.notice("   Its screen is shown in another process's window (PID: \(shownBy))")
            }
        }
        askHello()
        // That process has other windows (the wrapp's loading window): the
        // game's is the one at least as big as the screen it shows, once
        // the helper knows the screen's size.
        let gameSocket = ControlSocket(path: directory + "/game-\(firstPid).sock")
        var screenSize: CGSize?
        let showsScreen = { (window: WindowInfo) -> Bool in
            if screenSize == nil { screenSize = gameSocket.request(.state, timeout: 5).flatMap(PuppetWindowState.init)?.size }
            guard let screenSize, screenSize.width > 0 else { return false }
            return window.bounds.width >= screenSize.width && window.bounds.height >= screenSize.height
        }

        // Any process serving a socket here counts, not only the first: a
        // game wrapped in Armadillo (Big Fish's) runs as two, and the window
        // is the second's, the first running it under its own debugger; and
        // a launcher stub (Steam's DRM wrapper, say) can start the exe again,
        // which serves a socket of its own. Once none is left for a while, the
        // game has gone without a window: waiting out the full window timeout
        // would only delay the failure by minutes.
        logger.notice("[Step 2] Monitoring for windows from \(processName)...")
        var lastAlive = Date()
        let windows = WindowFinder.waitForWindows(
            timeout: options.windowDetectTimeout,
            where: { $0.ownerPid == shownBy ? showsScreen($0) : games.pids().contains($0.ownerPid) },
            giveUp: {
                askHello()
                if !games.pids().isEmpty { lastAlive = Date() }
                return Date().timeIntervalSince(lastAlive) > 10 || heartbeat.isFrozen()
            })
        guard let windows else {
            if games.pids().isEmpty {
                logger.critical("❌ \(processName) exited before showing a window")
                return .failed("\(processName) exited before showing a window")
            }
            logger.critical("❌ Timeout: \(processName) process found but no windows appeared")
            WindowFinder.logAllWindows()
            return .failed(timedOut)
        }
        logger.notice("✅ Game window detected after \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
        for (index, window) in windows.enumerated() {
            logger.notice("   [\(index + 1)] \(window.title) - \(Int(window.bounds.width))x\(Int(window.bounds.height))")
        }
        let owner = windows.first?.ownerPid ?? firstPid
        if owner == shownBy {
            return .found(pid: firstPid, windowPid: owner, windows: windows.filter { $0.ownerPid == owner })
        }
        if owner != firstPid {
            logger.notice("   The window is another \(processName) process's (PID: \(owner)), not the first's (PID: \(firstPid))")
        }
        return .found(pid: owner, windowPid: owner, windows: windows.filter { $0.ownerPid == owner })
    }

    /// Why no game served a socket in time, when it was started all the same:
    /// its puppet control never armed. Nil when it never started at all.
    private func noSocket(processName: String, launchedAt: Date) -> String? {
        let started = ProcessFinder.processes(named: processName, startedSince: launchedAt)
        guard !started.isEmpty else {
            logger.critical("❌ Timeout: \(processName) process not detected")
            return nil
        }
        let pids = started.map { String($0.pid) }.joined(separator: ", ")
        logger.critical("❌ \(processName) is running (PID: \(pids)) but never served its control socket")
        logger.critical("   Its puppet control didn't arm — look for '[Helpers] Puppet control' in the wrapp's log")
        return "\(processName) started, but its puppet control never armed"
    }

    /// The game processes serving sockets in the run's control directory,
    /// listed again at most every half second: a window wait asks once for
    /// every window on screen, several times a second.
    private final class GameSockets {
        let directory: String
        private var listed: (at: Date, pids: [Int32])?

        init(directory: String) {
            self.directory = directory
        }

        func pids() -> [Int32] {
            if let listed, Date().timeIntervalSince(listed.at) < 0.5 { return listed.pids }
            let pids = ProcessSockets.livePids(in: directory, prefix: "game-")
            listed = (Date(), pids)
            return pids
        }
    }

    /// Wait for the game's window to take focus.
    private func waitForGameFocus(_ session: Session) -> FocusWaitResult {
        logger.notice("[Step 3] Waiting for game to become active...")
        // 120s, not the default 10: on a loaded machine a game's first window
        // can take a while before macOS will bring it in front (Ghost of
        // Thornton Hall's has stayed behind the wrapp for over 10s). No
        // settling once it's focused: everything after polls the screen, and
        // a game's splash screens are only skipped if they're still up.
        let result = FocusDetector.waitForFocus(pid: session.windowPid, strategy: session.focusStrategy, activate: wrapp.activatesForFocus,
                                                timeout: 120, settleDelay: 0)
        switch result {
        case .focused:
            NSSound.beep()
            // What was on screen, for diagnosing later failures
            session.diagnosticCapture(prefix: "game-window-detected")
        case .timedOut:
            WindowFinder.logAllWindows()
            session.optionalScreenshot(prefix: "game-not-focused")
        case .blocked:
            // Nothing on screen but loginwindow, or nothing at all.
            break
        }
        return result
    }

    /// Whether the game's window stays out of a fullscreen Space, as a game
    /// whose test expects it windowed must: asked a few times over a few
    /// seconds, as native fullscreen takes a window once it's up.
    private func staysWindowed(_ session: Session) -> Bool {
        logger.notice("[Step 4] The game's test expects it windowed: checking it stays in its window...")
        for _ in 0..<10 {
            if let state = session.game.state(), state.native {
                logger.error("❌ The game's window went into a fullscreen Space")
                return false
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        logger.notice("✅ Game window stays in its window")
        return true
    }

    /// Wait for the game to report its window in a macOS fullscreen Space.
    /// Every engine's game should get one; a Direct3D game's borderless window
    /// merely covering the screen means the wrapp's native fullscreen didn't
    /// take it over, which is a failure. Asked of the game itself, so the
    /// display's shape doesn't come into it (on a display with a notch, a
    /// fullscreen Space's window sits below its strip).
    private func waitForFullScreen(_ session: Session, heartbeat: WrappHeartbeat) -> Bool {
        logger.notice("[Step 4] Waiting for the game's window to go fullscreen...")
        let start = Date()
        var lastLog = Date.distantPast
        var everAnswered = false
        while Date().timeIntervalSince(start) < options.fullScreenTimeout, !heartbeat.isFrozen() {
            let state = session.game.state()
            if state != nil { everAnswered = true }
            if let state, state.native {
                logger.notice("✅ Game window is in its own fullscreen Space (\(Int(state.size.width))x\(Int(state.size.height)) points, scale \(state.scale))")
                return true
            }
            if Date().timeIntervalSince(lastLog) >= 5 {
                let gameSays = state.map {
                    "\(Int($0.size.width))x\(Int($0.size.height)), native=\($0.native), covering the screen=\($0.fullscreen && !$0.native)"
                } ?? "nothing"
                logger.notice("   [\(Int(Date().timeIntervalSince(start)))s] Not in a fullscreen Space yet (game says: \(gameSays))")
                lastLog = Date()
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if everAnswered {
            logger.error("❌ The game's window never went into a fullscreen Space — look for '[Helpers] Native fullscreen' in the wrapp's log")
        } else {
            logger.error("❌ The game never answered on \(session.game.socket.path): its puppet control didn't arm — look for '[Helpers] Puppet control' in the wrapp's log")
        }
        WindowFinder.logAllWindows()
        session.optionalScreenshot(prefix: "game-not-fullscreen")
        return false
    }
}
