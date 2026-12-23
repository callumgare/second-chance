//
//  WineRuntime.swift
//  WrappTemplate
//
//  The Wine module in the wrapp: its desktop, the game started in it, what
//  watches the game, and ending its session.

import AppKit
import Foundation
import GameCatalog
import Logging
import SecondChanceKit
import Synchronization

/// Wine, in the wrapp: for a game it starts, or one Steam starts in it.
final class WineRuntime: GameStarting {
    nonisolated static let id = ModuleID.wine

    private let config: GameConfig
    /// The desktop `prepare` started, if it did; claimed once, by the
    /// game's end or a quit, whichever comes first (`releaseDesktop`).
    private let desktop = Mutex<WineDesktop?>(nil)
    /// Where the game's helpers' reports come from when they can't come
    /// through its output (`HelperReportFile`); stopped with the desktop.
    private let helperReports = Mutex<HelperReportFile?>(nil)
    /// The game's windows, when the wrapp shows them as its own
    /// (`GameConfig.wineHostService`, docs/wine.md).
    private var windowHost: WineWindowHost?
    /// Whether the game's launch arms cursor lock, which the window host does
    /// for windows that are the wrapp's own.
    private var grabsPointerEarly = false
    /// Whether a program window has shown in the wrapp yet, and who waits for it.
    private var shownInWrapp = false
    private var waitingUntilShown: [CheckedContinuation<Bool, Never>] = []
    /// When the player last asked a hosted game to quit, and whether that
    /// pressed its quit keys (a confirm press may follow).
    private var lastQuitAsked: (at: Date, pressedQuitKeys: Bool)?
    /// The game's frame clock, which a key held for frames is timed by.
    private var frameClock: FrameClock?
    /// Captures a diagnostics bundle if the game starts badly. Made with the
    /// module, so a launch that stalls before the game starts can be
    /// captured too.
    let diagnostics: StartupDiagnostics
    private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.GameLauncher")
    /// What Wine and the game print: a category of its own, so it reads
    /// apart from the launcher's lines about it.
    private nonisolated let outputLogger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.Wine")

    required init(config: GameConfig) {
        self.config = config
        diagnostics = StartupDiagnostics(gameSlug: config.gameSlug, gameTitle: config.gameTitle, wine: config.wine)
    }

    var stopsOnQuit: Bool { true }

    // Only this game's Wine counts as its launch's progress: another game's,
    // running alongside, would keep a stuck launch looking busy.
    var ownsProcess: (@Sendable (pid_t) -> Bool)? {
        let server = config.wine.server
        return { pid in !server.isElsewhere(pid) }
    }

    func connectSaves(_ saves: URL) throws(ModuleFailure) {
        let couldNot = String(localized: "Couldn't Open Your Saved Games")
        do {
            try config.wine.drives.mount(saves, as: "a")
            // A wrapp built when prefixes had a Z: showing the whole Mac
            // (WineDrives): the game never needed it.
            config.wine.drives.block("z")
            // A wrapp built before device links were blocked may hold one
            // Wine wrote for a disc the Mac had mounted during its build
            // (`y::` → `/dev/rdisk10`). Wine's mount manager would give that
            // letter to whichever disc is at that device when the game
            // starts, showing it the Mac's disc (WineDrives, "How Wine adds
            // the Mac's disks").
            config.wine.drives.blockDevices()
        } catch {
            logger.critical("ERROR: Failed to mount directory into Wine: \(error)")
            throw ModuleFailure(
                what: "Mounting the saves folder", error: error, title: couldNot,
                detail: String(localized: "The game couldn't reach the folder where your saved games are kept: \(error.localizedDescription)"))
        }
        // Where the game keeps its saves, linked to the player's saves folder.
        do {
            try SavesLink.link(config.wine.documents, to: saves)
        } catch {
            logger.critical("ERROR: Failed to create symbolic link for Documents directory: \(error)")
            throw ModuleFailure(
                what: "Linking the saves folder", error: error, title: couldNot,
                detail: String(localized: "The game couldn't reach the folder where your saved games are kept: \(error.localizedDescription)"))
        }
    }

    func armWatchers(_ watchers: LaunchWatchers, gameExe: URL?) {
        guard let gameExe else { return }
        let (graphics, declared) = Wine.graphicsAPI(
            gameExe: gameExe, game: GameInfoProvider.shared.gameInfo(for: config.gameSlug), launch: config.launch)
        let said = declared ? ", as its launch says" : ""
        let lock = config.launch.cursorLock(inferred: graphics.mayUseCncDdraw)
        let why = config.launch.choosesItsHelpers ? "its launch doesn't ask for it" : "it doesn't draw through cnc-ddraw"
        logger.notice("[Helpers] \(gameExe.lastPathComponent) draws with \(graphics.logDescription)\(said)\(lock ? "" : ", and cursor lock isn't armed: \(why)")")
        let armingVariables = Wine.inProcessHelperVariables(gameExe: gameExe, declared: graphics, launch: config.launch)
        watchers.helperReport = InProcessHelperReport(armingVariables: armingVariables, logger: logger)
        // With the game's windows the wrapp's own, the host does cursor
        // lock's clicking: the helper's would go to Wine's windows, which
        // it has none of.
        grabsPointerEarly = armingVariables["CURSOR_LOCK_EXE"] != nil
        windowHost?.grabsPointerEarly = grabsPointerEarly
        // Steam's launches are judged differently: Steam stays running. A
        // launcher's routine errors come down the game's stream as well.
        watchers.quitCheck = GameQuitCheck(
            graphicsAPI: graphics, throughSteam: config.composition.has(.steam),
            throughBigFish: config.composition.has(.bigFish),
            gameIs64Bit: WindowsExecutable(contentsOf: gameExe)?.is64)
        // A game whose frames say it's alive keeps a clock of them, which
        // the freeze watch reads once the game runs: afresh for this launch.
        if let path = armingVariables[FrameClock.variable] {
            let clock = FrameClock(url: URL(fileURLWithPath: path))
            clock.remove()
            watchers.frameClock = clock
            frameClock = clock
        }
        watchers.copyProtection = CopyProtection(exeAt: gameExe)
        if let copyProtection = watchers.copyProtection {
            logger.warning("[Game Launch] \(gameExe.lastPathComponent) is wrapped in \(copyProtection.name) copy protection, which may not run under Wine")
        }
    }

    /// Start Wine's desktop and wait until it has registered the display
    /// devices, before the game runs — while the save warning shows, when it
    /// does. There is no deadline: the loading window says meanwhile whether
    /// the wait looks stuck. See `WineDesktop`. Under Steam, Steam's start
    /// has started the session already. Meanwhile GStreamer's plugin cache
    /// is built if this copy has none (the build normally has), so the game
    /// doesn't build it as it first plays a sound or video (`GStreamerCache`).
    func prepare(_ launch: LaunchContext) async -> PrepareOutcome {
        let wine = config.wine, logger = logger
        async let cache: Void = wine.warmGStreamerCache(logger: logger)
        let outcome = await prepareSession(launch)
        await cache
        return outcome
    }

    private func prepareSession(_ launch: LaunchContext) async -> PrepareOutcome {
        clearLeftovers()
        if let path = config.wineSessionVariables[HelperReportFile.variable] {
            let file = HelperReportFile(url: URL(fileURLWithPath: path))
            let watchers = launch.watchers
            // A game Steam or Big Fish starts reports here, its fullscreen
            // requests among them, which the window host follows.
            file.start { [weak self] line in
                watchers.observe(line: line)
                self?.followFullScreenRequest(in: line)
            }
            helperReports.withLock { $0 = file }
        }
        await startWindowHost()
        guard !config.composition.has(.steam) else { return .ready }
        // Debug switch, for comparing against Wine's own on-demand start.
        guard ProcessInfo.processInfo.environment["SECOND_CHANCE_PRESTART_DESKTOP"] != "0" else {
            logger.notice("[Desktop] Not pre-starting the desktop (SECOND_CHANCE_PRESTART_DESKTOP=0)")
            return .ready
        }
        LogContext.enterStage("Starting Wine")
        let started = await WineDesktop.start(config.wine, timeout: .infinity, logger: logger, outputLogger: outputLogger)
        desktop.withLock { $0 = started }
        // A launch that says --wine.display-mode has the session in that mode
        // before the game looks at the screen. It needs the desktop: Wine's
        // displays are registered by it.
        if let mode = config.launch.displayMode {
            await WineDisplayMode.set(mode, in: config.wine, logger: logger)
        }
        return .ready
    }

    /// Takes the game's windows as the wrapp's own: the service the Wine
    /// session was told of, listening before the game starts, and
    /// `HostWindows` on for the game's program alone (its AppDefaults), so
    /// a launcher that starts it (Steam, Big Fish's Game Manager, whose
    /// windows the hidden windows helper keeps away) keeps Wine's own
    /// windows. Without it the game does too, as it always has.
    private func startWindowHost() async {
        guard let name = config.wineHostService, windowHost == nil else { return }
        let service = WineHostService(name: name, wine: config.wine)
        do {
            try service.start()
        } catch {
            logger.error("[Wine] Couldn't take the game's windows, so Wine shows them itself: \(error)")
            return
        }
        let host = WineWindowHost(service: service)
        // A driver that turns event times into Wine's ticks as the plain one
        // does is sent them on NSEvent's clock; any other, on its ticks' own.
        host.timesOnTickClock = !(config.wine.engineHas?.contains(Wine.Has.hostEventTime) ?? false)
        // A DirectDraw game draws through cnc-ddraw, which fits its picture
        // to the window (maintas) and starts its window covering the screen.
        if config.launch.graphics == .directDraw {
            host.keepsPictureShape = true
            host.holdsCoveringWindows = true
        }
        host.grabsPointerEarly = grabsPointerEarly
        // A Metal view's picture (DXMT, MoltenVK) shown as its layer tree,
        // where the driver offers it, unless the debug switch says not to.
        if ProcessInfo.processInfo.environment["SECOND_CHANCE_VIEW_LAYERS"] == "0" {
            host.takesViewLayers = false
            logger.notice("[Wine] Metal views' layer trees not taken (SECOND_CHANCE_VIEW_LAYERS=0): such a view shows nothing")
        }
        if let picture = config.launch.picture {
            host.programPicture = CGSize(width: picture.width, height: picture.height)
        }
        // A game that makes itself fullscreen gets a Space, as native
        // fullscreen gives Wine's own windows, unless its launch keeps it in
        // a window or the debug switch leaves native fullscreen off.
        host.takesCoveringWindowsToSpaces = !config.launch.keepsWindowed
            && ProcessInfo.processInfo.environment["SECOND_CHANCE_NATIVE_FULLSCREEN"] != "0"
        // A launch that says fullscreen has its window start in a Space,
        // whatever the program asks for, as the helper does for Wine's own.
        host.startsFullScreen = config.launch.forcesFullscreen
            && ProcessInfo.processInfo.environment["SECOND_CHANCE_NATIVE_FULLSCREEN"] != "0"
        host.scalesFixedWindows = config.launch.scalesFixedWindows
        host.keepsFocus = config.launch.keepsFocus
        installWindowMenu()
        // The game's first window brings the wrapp forward; the driver's
        // own orders say which later ones take focus.
        host.onWindowShown = { [weak self] window in
            guard let self, !self.shownInWrapp else { return }
            NSApp.activate()
            window.makeKey()
            self.shownInWrapp = true
            let waiting = self.waitingUntilShown
            self.waitingUntilShown = []
            waiting.forEach { $0.resume(returning: true) }
        }
        let logger = logger
        host.onQuitAnswered = { all in
            if !all { logger.notice("[Wine] The game turned the quit request down (it asked, or one of its programs refused)") }
        }
        host.onCloseRequested = { [weak self] window in self?.askBeforeClosing(window, host: host) }
        windowHost = host
        if let socket = config.wineHostPuppet {
            // A test: where the Mac's pointer can't be moved, the host's stands in.
            host.drivenByPuppet = true
            WineHostPuppet.start(path: socket, host: host)
        }
        // Written once per prefix: a Wine run here starts the session before
        // Wine's desktop is pre-started, seconds on every launch.
        let exe = (config.gameExePath as NSString).lastPathComponent
        let key = WineRegistry.Key(rawValue: #"HKEY_CURRENT_USER\Software\Wine\AppDefaults\"# + exe + #"\Mac Driver"#)
        if config.wine.registry.savedUserString("HostWindows", in: key)?.lowercased() != "y" {
            do {
                try await config.wine.registry.set(.string("y"), for: "HostWindows", in: key)
            } catch {
                logger.warning("[Wine] Couldn't turn the prefix's HostWindows on: \(error)")
            }
        }
        logger.notice("[Wine] The game's windows are the wrapp's own (\(name))")
    }

    /// The game's fullscreen requests, which its helpers report (a display
    /// mode set through cnc-ddraw, ddraw_mode_watch.m): with its windows the
    /// wrapp's own, the host follows them, as the native fullscreen helper
    /// does with Wine's own windows: from the game's output, or that of
    /// what starts it (Steam, Big Fish's Game Manager), or the report file.
    /// Any thread: the output's.
    nonisolated func followFullScreenRequest(in line: String) {
        guard line.contains("[NativeFullscreen]") else { return }
        let wanted: Bool
        if line.contains("it asks for fullscreen") { wanted = true } else if line.contains("no longer asks for fullscreen") { wanted = false } else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.windowHost?.gameAsksForFullScreen(wanted) }
        }
    }

    /// With the game's windows the wrapp's own: until the first shows, the
    /// game's window having appeared. Nil when Wine shows them itself.
    func waitUntilShownInWrapp() async -> Bool? {
        guard windowHost != nil else { return nil }
        if shownInWrapp { return true }
        return await withCheckedContinuation { waitingUntilShown.append($0) }
    }

    /// With the game's windows the wrapp's own: the game's process, once its
    /// Wine has connected to the host.
    func connectedProgram(named exeName: String) -> pid_t? {
        windowHost?.service.connections.values.first { $0.exeName.caseInsensitiveCompare(exeName) == .orderedSame }?.pid
    }

    /// The player's Quit, for a game whose windows are the wrapp's own: its
    /// launch's quit keys pressed into its window (then, within
    /// `quitConfirmSeconds`, its confirm keys), as the quit watch presses
    /// them for Wine's own windows; else Wine's quit request, which the game
    /// answers as it would a Quit on Windows. A Quit soon after one the game
    /// didn't act on is the wrapp's own (false), ending the session.
    func windowsInWrapp() -> [NSWindow]? {
        guard shownInWrapp, let host = windowHost else { return nil }
        return host.windows
    }

    func quitInWrapp() -> Bool {
        guard let host = windowHost, let window = host.windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        else { return false }
        let now = Date()
        let recent = lastQuitAsked.map { now.timeIntervalSince($0.at) < Self.quitConfirmSeconds } ?? false
        do {
            if let keys = try config.launch.quitKeySequence() {
                if recent, lastQuitAsked?.pressedQuitKeys == true, let confirm = try config.launch.quitConfirmKeySequence() {
                    lastQuitAsked = (now, false)
                    logger.notice("[Wine] Quit again: pressing the game's confirm keys")
                    press(confirm, in: window, host: host)
                    return true
                }
                guard !recent else { return false }
                lastQuitAsked = (now, true)
                logger.notice("[Wine] Quit: pressing the game's quit keys")
                press(keys, in: window, host: host)
                return true
            }
        } catch {
            logger.error("[Wine] The launch's quit keys can't be read, so Quit goes to the game as Wine's: \(error)")
        }
        guard !recent, host.requestQuit() else { return false }
        lastQuitAsked = (now, false)
        logger.notice("[Wine] Quit: asking the game, as Wine asks a program to quit")
        return true
    }

    /// The game window's close button: a game saves only from its own menu,
    /// so the player is asked first. Quit presses the launch's close keys
    /// (Iji's Alt+F4), or closes the window as Windows would, which the game
    /// answers as it always has; Cancel, the default, carries on playing.
    private func askBeforeClosing(_ window: NSWindow, host: WineWindowHost) {
        guard window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Quit \(config.gameTitle)?")
        alert.informativeText = String(localized: "To keep your progress, save from the game's own menu before you quit.")
        let quit = alert.addButton(withTitle: String(localized: "Quit"))
        quit.hasDestructiveAction = true
        quit.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\r"
        // Return made Cancel's key, Escape is no button's: it cancels too.
        let sheet = alert.window
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === sheet else { return event }
            window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
            return nil
        }
        let logger = logger
        alert.beginSheetModal(for: window) { [weak self] response in
            if let escape { NSEvent.removeMonitor(escape) }
            guard let self, response == .alertFirstButtonReturn else {
                logger.notice("[Wine] Close button: the player carried on")
                return
            }
            do {
                if let keys = try config.launch.closeKeySequence() {
                    logger.notice("[Wine] Close button: pressing the game's close keys")
                    press(keys, in: window, host: host)
                    return
                }
            } catch {
                logger.error("[Wine] The launch's close keys can't be read, so the window is closed as Windows would: \(error)")
            }
            logger.notice("[Wine] Close button: closing the game's window, as Windows would")
            host.close(window)
        }
    }

    /// How soon a second Quit counts as the same one: its confirm keys, or
    /// the wrapp quitting after all.
    nonisolated static let quitConfirmSeconds: TimeInterval = 10

    /// Presses `keys` into `window` as keycodes, each held 60 ms or as long
    /// as it says, with the sequence's waits between: a key held for frames
    /// until the game's frame clock has counted them, which is how long a
    /// game that looks at its keys once a frame sees it held, however slowly
    /// it runs (Iji's F12 on a busy Mac).
    /// Each press goes to the game's window as it is then, its largest: a key
    /// that closes the window it was pressed in (Alt+F4 on one of several,
    /// as Encarta 97's Media Features over its home screen) leaves the next
    /// for the window under it, and a key posted to a closed window is lost.
    private func press(_ keys: KeySequence, in first: NSWindow, host: WineWindowHost) {
        let presses = keys.presses(defaultGapMilliseconds: RecordedLaunch.quitKeyGapMilliseconds)
        Task { @MainActor in
            var window = first
            for press in presses {
                if let gap = press.gapMilliseconds { try? await Task.sleep(for: .milliseconds(gap)) }
                if let now = host.windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }), now !== window {
                    logger.notice("[Wine] The keys go on in the game's window now: \(now.title)")
                    window = now
                }
                guard let key = KeySequence.macKeyCode(for: press.step.key) else {
                    logger.error("[Wine] No keycode for \(press.step.key), so it isn't pressed")
                    continue
                }
                var modifiers = press.step.modifiers.map(Self.wineKeyCode)
                if key.shift, !press.step.modifiers.contains(.shift) { modifiers.append(KeySequence.Modifier.shift.macKeyCode) }
                modifiers.forEach { host.postKey($0, down: true, in: window) }
                host.postKey(key.code, down: true, in: window)
                if let frames = press.step.holdFrames {
                    await holdForFrames(frames, key: press.step.chord)
                } else {
                    try? await Task.sleep(for: .milliseconds(press.step.holdMilliseconds ?? 60))
                }
                host.postKey(key.code, down: false, in: window)
                modifiers.reversed().forEach { host.postKey($0, down: false, in: window) }
            }
        }
    }

    /// Waits while a key is held for `frames` of the game's: until its frame
    /// clock has counted that many more (it's written at most twice a
    /// second, so a little more), or `KeySequence.longestFramesHoldMilliseconds`
    /// have gone, as a game that has stopped drawing never draws them.
    private func holdForFrames(_ frames: Int, key: String) async {
        let started = FrameClock.now()
        let longest = TimeInterval(KeySequence.longestFramesHoldMilliseconds) / 1000
        guard let clock = frameClock else {
            logger.warning("[Wine] \(key) is held for \(frames) frames, but the game's frames aren't counted: held \(Int(longest)) s")
            try? await Task.sleep(for: .seconds(longest))
            return
        }
        let first = clock.read()?.frames ?? 0
        var counted: UInt64 = 0
        while FrameClock.now() - started < longest {
            try? await Task.sleep(for: .milliseconds(50))
            counted = (clock.read()?.frames ?? first) &- first
            if counted >= UInt64(frames) { break }
        }
        logger.notice("[Wine] \(key) held for \(counted) of the game's frames in \(String(format: "%.1f", FrameClock.now() - started)) s")
    }

    /// A modifier's Mac key as Wine's Mac driver reads it: Windows' Alt is
    /// Command there (Option it leaves for typing characters, no key of
    /// Windows' at all), so the keys' alt+f4 is Command+F4.
    nonisolated static func wineKeyCode(_ modifier: KeySequence.Modifier) -> UInt16 {
        modifier == .alt ? KeySequence.Modifier.cmd.macKeyCode : modifier.macKeyCode
    }

    /// `--wine.clear`: what the program left last time that would stop it
    /// starting now, removed (Webmaster's `wmLaunch.tmp`, which says it's
    /// already running).
    private func clearLeftovers() {
        for path in config.launch.clearedAtLaunch ?? [] {
            let url = WrappLayout.onDriveC(path, in: config.wine.driveC)
            guard (try? url.checkResourceIsReachable()) == true || FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                try FileManager.default.removeItem(at: url)
                logger.notice("[Launch] Removed C:\(path), which the launch clears before the program starts")
            } catch {
                logger.warning("[Launch] Couldn't remove C:\(path), which the launch clears: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Starting the game

    /// What Wine runs to start the game: by name, from its own folder, as
    /// games look for their files beside them, with the `LAUNCH`'s arguments
    /// after it (otvdm's is the Win16 program it runs).
    nonisolated static func launchInfo(_ config: GameConfig) -> GameLaunchInfo {
        let gameExeUnixPath = WrappLayout.onDriveC(config.gameExePath, in: config.wine.driveC).path
        let gameExeName = (gameExeUnixPath as NSString).lastPathComponent
        let gameExeDir = (gameExeUnixPath as NSString).deletingLastPathComponent
        let command = WineCommand.start(gameExeName, config.launch.arguments, unixPath: false,
                                        in: URL(fileURLWithPath: gameExeDir))
        return GameLaunchInfo(
            executable: command.executable(in: config.wine).path,
            arguments: command.processArguments,
            workingDirectory: gameExeDir,
            gameExeName: gameExeName,
            gameExePath: gameExeUnixPath,
            wineCommand: command
        )
    }

    var findsGame: GameDiscovery { .wineProgram }

    func startGame(_ launch: LaunchContext) async -> LaunchResult {
        let launchInfo = Self.launchInfo(config)

        logger.notice("Launching game: \(launchInfo.executable) with arguments: \(launchInfo.arguments.joined(separator: " "))")
        if let gameExeName = launchInfo.gameExeName {
            logger.notice("Game executable name: \(gameExeName)")
        }

        let wine = config.wine

        // Export commands for running Wine by hand against this prefix, as one
        // entry at debug: needed when reproducing, noise otherwise.
        logger.debug("Wine environment, for running Wine by hand:\n\(wine.shellExports)")

        // Print full command with proper quoting
        let fullCommand = launchInfo.formatLaunchCommand()
        logger.debug("Full command: \(fullCommand)")

        // Launch the game
        logger.notice("[Wine] Launching game process...")

        guard let command = launchInfo.wineCommand, let gameExeUnixPath = launchInfo.gameExePath else {
            logger.critical("ERROR: no game program to run for a Wine game")
            return .failed
        }

        // Wine's output is logged line by line (reaching the terminal, the
        // log window and the export). Diagnostics sees the same lines, to keep
        // recent context and spot crashes.
        let watchers = launch.watchers
        let diagnostics = diagnostics
        let game: WineProcess
        do {
            game = try wine.start(command,
                                  environment: Wine.inProcessHelperVariables(gameExe: URL(fileURLWithPath: gameExeUnixPath),
                                                                             game: GameInfoProvider.shared.gameInfo(for: config.gameSlug),
                                                                             launch: config.launch),
                                  output: .log(outputLogger, onLine: { [weak self] line in
                                      diagnostics.observe(line: line)
                                      watchers.observe(line: line)
                                      self?.followFullScreenRequest(in: line)
                                  }))
        } catch {
            logger.critical("ERROR: Failed to launch game: \(error)")
            return .failed
        }
        diagnostics.wineLaunched()
        let process = game.process

        logger.notice("[Wine] Game process started with PID \(process.processIdentifier)")
        return LaunchResult(process: process, gamePid: process.processIdentifier, gameExeName: launchInfo.gameExeName)
    }

    // MARK: - Stopping

    func finishAfterGame() async {
        releaseDesktop()
    }

    // The desktop's start.exe keeps the session going until it is let go, so
    // the session could never end by itself in its grace period, and every
    // quit waited it out.
    nonisolated func finishForQuit(onQuitStep: (@Sendable (InfoWindowViewModel.QuitStep) -> Void)?) {
        releaseDesktop()
        let server = config.wine.server
        logger.debug("[Cleanup/performCleanup] Shutting down Wine...")
        let periods = GameLauncher.quitPeriods()
        Blocking.wait {
            await server.shutDown(gracePeriod: periods.grace, stopPeriod: periods.stop) { onQuitStep?(.init($0)) }
        }
        logger.debug("[Cleanup/performCleanup] Wine shut down")
    }

    /// After the game has ended by itself: wait for the rest of its Wine
    /// session (explorer, Wine's services, the server) to finish, so the
    /// wrapp never quits leaving Wine running in the prefix.
    func waitForSessionToEnd(onQuitStep: (@Sendable (InfoWindowViewModel.QuitStep) -> Void)?) async {
        // Generous: it ends by itself in seconds, more on a loaded Mac, and
        // only a session that is stuck reaches the kill. Not for a Big Fish
        // game: its launcher outlives it, running the game's Big Fish
        // launcher again and then opening the Game Manager, which kept the
        // session going for the whole wait. None of that is needed now.
        let server = config.wine.server
        let periods = GameLauncher.quitPeriods(grace: config.composition.launcher == .bigFish ? 0 : 30)
        await server.shutDown(gracePeriod: periods.grace, stopPeriod: periods.stop) { onQuitStep?(.init($0)) }
    }

    /// Let the pre-started desktop shut down once the game has exited, or it
    /// keeps the whole Wine session alive. See `WineDesktop.release`. Any
    /// thread: the quit's cleanup releases it from its background queue.
    private nonisolated func releaseDesktop() {
        helperReports.withLock { file in
            file?.stop()
            file = nil
        }
        let claimed = desktop.withLock { desktop in
            defer { desktop = nil }
            return desktop
        }
        guard let claimed else { return }
        logger.notice("[Desktop] Game exited")
        claimed.release()
    }

    func launchShell() {
        launchWineShell(config)
    }
}
