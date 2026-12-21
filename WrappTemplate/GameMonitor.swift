//
//  GameMonitor.swift
//  WrappTemplate
//
//  Game process monitoring for Nancy Drew game wrappers

import Foundation
import AppKit
import Logging
import SecondChanceKit
import GameCatalog

// MARK: - Game Monitor Delegate

// MARK: - Game Monitor

class GameMonitor {
    private let config: GameConfig
    /// How the game is found and watched, as the module that starts it says.
    private let discovery: GameDiscovery
    private var isMonitoring = false
    private let debugMode: Bool
    private let exitCodeLock = NSLock()
    private var _exitCode: Int32?
    private var _exitSignal: Int32?
    private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.GameMonitor")

    var exitCode: Int32? {
        exitCodeLock.withLock { _exitCode }
    }

    /// The signal that killed the game's launcher, when one did; `exitCode`
    /// then holds the signal number too.
    var exitSignal: Int32? {
        exitCodeLock.withLock { _exitSignal }
    }

    private func setExitCode(_ code: Int32?, signal: Int32? = nil) {
        exitCodeLock.withLock {
            _exitCode = code
            _exitSignal = signal
        }
    }

    /// Record how `process` ended: its exit status, or the signal that killed it.
    private func setExit(from process: Process) {
        if process.terminationReason == .uncaughtSignal {
            setExitCode(process.terminationStatus, signal: process.terminationStatus)
        } else {
            setExitCode(process.terminationStatus)
        }
    }

    init(config: GameConfig, discovery: GameDiscovery, debugMode: Bool = false) {
        self.config = config
        self.discovery = discovery
        self.debugMode = debugMode
    }

    // MARK: - Game Lifecycle Monitoring

    /// Wait for game to start (works for both Wine and ScummVM games)
    /// `launcher` is the `wine start` process: if it exits before the game's
    /// exe appears, the game never started and there is nothing to wait for.
    /// Without one (Steam starts the game), `abandonIf` says when there is
    /// nothing left to wait for: it sees each check's Wine processes (never a
    /// check whose listing couldn't be taken), and
    /// returns why when the game can no longer start. There is no time limit:
    /// a launch that may still work is waited for until the player gives up.
    /// `connected` gives the game's pid once it has connected to the wrapp's
    /// window host: seen there, it has started, whatever `ps` says.
    func waitForGameToStart(gameExeName: String, gamePid: Int32, launcher: Process? = nil,
                            abandonIf: ((Set<ProcessList.Entry>) -> String?)? = nil,
                            connected: ((String) -> pid_t?)? = nil,
                            whileWaiting: (() -> Void)? = nil) async -> Int32? {
        switch discovery {
        case .wineProgram, .wineProgramStartedElsewhere:
            return await waitForWineGameToStart(gameExeName: gameExeName, launcher: launcher, abandonIf: abandonIf,
                                                connected: connected, whileWaiting: whileWaiting)
        case .ownProcess:
            return waitForScummVMGameToStart(gamePid: gamePid)
        }
    }

    /// Wait for game to stop (works for both Wine and ScummVM games)
    func waitForGameToStop(gamePid: Int32, process: Process? = nil) async {
        guard !isMonitoring else {
            logger.notice("[Game Monitor] Already monitoring, skipping duplicate start")
            return
        }

        isMonitoring = true

        switch discovery {
        case .wineProgram, .wineProgramStartedElsewhere:
            await waitForWineGameToStop(winePid: gamePid, process: process)
        case .ownProcess:
            await waitForOwnProcessToStop(gamePid: gamePid, process: process)
        }
    }

    /// Waits for the game's first window and activates it, for as long as
    /// the game runs. Returns whether a window appeared: false when the game
    /// exited first.
    @discardableResult
    func activateGameWindow(gamePid: Int32, infoWindow: InfoWindowController?) async -> Bool {
        await waitForWindowAndActivate(pid: gamePid, infoWindow: infoWindow) != nil
    }

    /// As `activateGameWindow`, but a window of any process of this session
    /// running `exeName` counts too, and returns the pid of the one that showed
    /// it. A game wrapped in Armadillo (Big Fish's) runs as two processes of
    /// the same exe, and the window is the second's: the first runs it under
    /// its own debugger.
    func activateGameWindow(gamePid: Int32, infoWindow: InfoWindowController?, anyRunning exeName: String) async -> Int32? {
        await waitForWindowAndActivate(pid: gamePid, infoWindow: infoWindow, anyRunning: exeName)
    }

    // MARK: - Process Detection (Wine Games)

    /// Wine's processes, the game among them. Listed off the main thread.
    /// Nil when no listing could be taken (`ps` held up by the kernel, which
    /// a busy Mac does for half a minute at a time): unknown, not none, so a
    /// wait doesn't take the launcher for gone.
    func getAllWineProcesses() async -> Set<ProcessList.Entry>? {
        // Checked twice a second while waiting for the game: no staler.
        guard let processes = await Blocking.run({ ProcessList.recent(maxAge: .milliseconds(500)) }) else {
            logger.warning("[Wine Processes] Couldn't list processes")
            return nil
        }
        let wine = Set(processes.wine)
        logWineChanges(wine)
        return wine
    }

    /// This session's processes running `exeName` that own one of the
    /// windows in `windowList` (`CGWindowListCopyWindowInfo`'s, all on
    /// screen if nil). Each window's owner is asked of by its pid rather than
    /// every process listed: on a loaded Mac the kernel has held up listings
    /// for minutes at a time while the game was up and drawing, and the
    /// launch, waiting on a listing, never saw it (December 2026). One
    /// process's name and folder come straight back. Not remembered between
    /// calls: Wine renames a process to its program's once it has started.
    func windowOwners(named exeName: String, in windowList: [[String: Any]]? = nil) async -> Set<Int32> {
        let windows = windowList
            ?? CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let candidates = Set(windows.compactMap { $0[kCGWindowOwnerPID as String] as? Int32 })
        let server = config.wine.server
        return await Blocking.run {
            candidates.filter { candidate in
                ProcessName.executable(ofPID: candidate)?.lowercased() == exeName.lowercased() && !server.isElsewhere(candidate)
            }
        }
    }

    /// The Wine processes the last listing had, by pid, to log only what changed.
    private var lastWine: [pid_t: ProcessList.Entry] = [:]

    /// Logs the Wine processes that started or ended since the last listing,
    /// each with its parent and whether it's this wrapp's: the listing has
    /// every Wine program of this user, another wrapp's or a build's among
    /// them, and a list of bare pids once had a build's sessions taken for
    /// a launcher starting again and again.
    private func logWineChanges(_ wine: Set<ProcessList.Entry>) {
        let now = Dictionary(wine.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let started = now.values.filter { lastWine[$0.pid] == nil }.sorted { $0.pid < $1.pid }
        let ended = lastWine.values.filter { now[$0.pid] == nil }.sorted { $0.pid < $1.pid }
        lastWine = now
        guard !started.isEmpty || !ended.isEmpty else { return }
        let folder = Self.prefixFolder(config.winePrefix)
        let describe: (ProcessList.Entry) -> String = { entry in
            let whose = ProcessList.workingDirectory(of: entry.pid).map {
                $0 == folder || $0.hasPrefix(folder + "/") ? "" : ", elsewhere"
            } ?? ""
            return "\(entry.name) (\(entry.pid), parent \(entry.parent)\(whose))"
        }
        let startedText = started.map(describe).joined(separator: ", ")
        let endedText = ended.map { "\($0.name) (\($0.pid))" }.joined(separator: ", ")
        logger.debug("[Wine Processes] \(wine.count) running; started: \(startedText.isEmpty ? "none" : startedText); ended: \(endedText.isEmpty ? "none" : endedText)")
    }

    /// The folder a prefix's programs work in (as `WineServer.isInPrefix`
    /// has it): the one the prefix is in, symlinks resolved.
    private static func prefixFolder(_ prefix: URL) -> String {
        let folder = prefix.deletingLastPathComponent()
        guard let resolved = realpath(folder.path, nil) else { return folder.standardizedFileURL.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Wait for Wine game executable to start
    /// `whileWaiting` runs on every check (about twice a second) until the
    /// game appears: what else the launcher wants to watch meanwhile.
    private func waitForWineGameToStart(gameExeName: String, launcher: Process?,
                                        abandonIf: ((Set<ProcessList.Entry>) -> String?)?,
                                        connected: ((String) -> pid_t?)? = nil,
                                        whileWaiting: (() -> Void)? = nil) async -> Int32? {
        logger.notice("[Game Monitor] Waiting for Wine game executable: \(gameExeName)")
        logger.debug("[Game Monitor] Wine prefix: \(self.config.winePrefix.path)")

        let startTime = Date()
        var gamePid: Int32?

        while gamePid == nil {
            // Connected to the window host: started, with no listing needed,
            // which a busy Mac can hold up for a minute (ProcessList.current).
            if let pid = connected?(gameExeName) {
                let after = String(format: "%.1f", Date().timeIntervalSince(startTime))
                logger.notice("[Game Monitor] ✅ \(gameExeName) started (pid \(pid)) after \(after)s, as the window host saw it connect")
                return pid
            }
            if let launcher, !launcher.isRunning {
                setExit(from: launcher)
                let how = launcher.terminationReason == .uncaughtSignal
                    ? "was killed by \(SubprocessWatch.signalName(launcher.terminationStatus))"
                    : "exited \(launcher.terminationStatus)"
                let ran = SubprocessWatch.duration(Date().timeIntervalSince(startTime))
                logger.error("[Game Monitor] Wine's launcher \(how) after \(ran) and \(gameExeName) never appeared — the game did not start")
                return nil
            }
            guard let processes = await getAllWineProcesses() else {
                // No listing: nothing known, so nothing decided on it, but a
                // window the game shows says it's running.
                if let pid = await windowOwners(named: gameExeName).min() {
                    let after = String(format: "%.1f", Date().timeIntervalSince(startTime))
                    logger.notice("[Game Monitor] ✅ \(gameExeName) started (pid \(pid)) after \(after)s, as a window of its showed, with no process listing to be had")
                    return pid
                }
                whileWaiting?()
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }

            // Not another session's copy of the game: one a killed session
            // left behind, or another copy of this wrapp's.
            let server = config.wine.server
            for process in processes where process.name.lowercased() == gameExeName.lowercased()
                && !server.isElsewhere(process.pid) {
                logger.notice("[Game Monitor] ✅ \(process.name) started (pid \(process.pid)) after \(String(format: "%.1f", Date().timeIntervalSince(startTime)))s")
                logger.debug("[Game Monitor]   parent pid \(process.parent), path \(process.command)")

                gamePid = process.pid

                // Log all related wine processes
                let list = processes.sorted(by: { $0.name < $1.name })
                    .map { "  - \($0.name) (PID \($0.pid))\($0.name.lowercased() == gameExeName.lowercased() ? " 🎮" : "")" }
                    .joined(separator: "\n")
                logger.debug("[Game Monitor] All Wine processes in this session:\n\(list)")

                break
            }

            if gamePid == nil {
                if let reason = abandonIf?(processes) {
                    let waited = SubprocessWatch.duration(Date().timeIntervalSince(startTime))
                    logger.error("[Game Monitor] Stopped waiting for \(gameExeName) after \(waited): \(reason)")
                    return nil
                }
                whileWaiting?()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }

        return gamePid
    }

    /// Wait for ScummVM game to start (ScummVM starts immediately)
    private func waitForScummVMGameToStart(gamePid: Int32) -> Int32? {
        logger.notice("[Game Monitor] The game's process started with PID \(gamePid)")
        return gamePid
    }

    /// Wait for game window to appear and activate it. Returns the pid that
    /// showed it, nil when the game exited first.
    private func waitForWindowAndActivate(pid: Int32, infoWindow: InfoWindowController?, anyRunning exeName: String? = nil) async -> Int32? {
        logger.notice("[Game Monitor] Monitoring for windows...")

        var windowDetected = false
        var shownBy: Int32?
        // For as long as the game runs: on a loaded machine its window has
        // taken minutes, and the game is only brought to the front once it's
        // up. The loading window says meanwhile whether that looks stuck, and
        // the player can give up there.
        let windowStartTime = Date()

        while !windowDetected {
            // The window may show in the wrapp instead, which ends this.
            if Task.isCancelled { return nil }
            guard isProcessRunning(pid: pid) else {
                let waited = SubprocessWatch.duration(Date().timeIntervalSince(windowStartTime))
                logger.error("[Game Monitor] The game exited \(waited) into waiting for its window, without showing one")
                return nil
            }
            let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []

            var owners: Set<Int32> = [pid]
            if let exeName {
                owners.formUnion(await windowOwners(named: exeName, in: windowList))
            }
            let gameWindows = windowList.filter { window in
                if let windowPID = window[kCGWindowOwnerPID as String] as? Int32 {
                    return owners.contains(windowPID)
                }
                return false
            }

            if !gameWindows.isEmpty {
                windowDetected = true
                let windowWaitTime = Date().timeIntervalSince(windowStartTime)
                logger.notice("[Game Monitor] ✅ Window detected after \(String(format: "%.1f", windowWaitTime))s")

                // Print window details
                logger.notice("[Game Monitor] Game process windows (\(gameWindows.count)):")
                for (index, window) in gameWindows.enumerated() {
                    let windowName = window[kCGWindowName as String] as? String ?? "(unnamed)"
                    let windowNumber = window[kCGWindowNumber as String] as? Int32 ?? 0
                    let windowLayer = window[kCGWindowLayer as String] as? Int32 ?? 0
                    let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
                    let width = bounds["Width"] ?? 0
                    let height = bounds["Height"] ?? 0

                    logger.notice("[Game Monitor]   [\(index + 1)] \"\(windowName)\"")
                    logger.notice("[Game Monitor]       Window ID: \(windowNumber)")
                    logger.notice("[Game Monitor]       Size: \(Int(width)) x \(Int(height))")
                    logger.notice("[Game Monitor]       Layer: \(windowLayer)")
                }

                // Notify info window if it exists
                if let infoWindow = infoWindow {
                    logger.notice("[Game Monitor] Notifying info window that game has loaded...")
                    infoWindow.notifyGameLoaded()
                }

                // Activate the game process
                shownBy = gameWindows.first?[kCGWindowOwnerPID as String] as? Int32 ?? pid
                if let gameApp = NSRunningApplication(processIdentifier: pid_t(shownBy ?? pid)) {
                    logger.notice("[Game Monitor] Activating game process...")
                    let activated = gameApp.activate(options: [.activateAllWindows])
                    if activated {
                        logger.notice("[Game Monitor] ✅ Game process activated successfully")
                    } else {
                        logger.warning("[Game Monitor] ⚠️ Failed to activate game process")
                    }
                }
                break
            }

            try? await Task.sleep(for: .milliseconds(200)) // Check every 200ms
        }
        return windowDetected ? (shownBy ?? pid) : nil
    }

    /// Hide the wrapp from the Dock, for a ScummVM game, as it always has:
    /// scummvm's own icon stands for the game. A Wine game's wrapp stays in
    /// the Dock beside Wine's icon for the game, and brings the game forward
    /// when clicked (`GameLauncher.bringGameForward`).
    func hideWrapperFromDock() {
        // Don't hide dock icon in debug mode so log window stays accessible
        guard !debugMode else {
            logger.notice("[Game Monitor] Skipping dock hide (debug mode enabled)")
            return
        }
        logger.notice("[Game Monitor] Hiding wrapper app from dock...")
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - Game Stop Monitoring

    /// Wait for Wine game to stop. With the launcher's `Process`, its exit
    /// status (which `wine start /wait` passes through from the game) or the
    /// signal that killed it is recorded; without one, only that it ended.
    private func waitForWineGameToStop(winePid: Int32, process: Process?) async {
        logger.notice("[Process Monitor] Waiting for Wine game to stop (PID \(winePid))")

        var lastProcessList: Set<String> = []

        // Told the moment it exits, so the exit's time is exact: the quit check
        // (GameQuitCheck) measures how soon after a Wine error it came. A
        // process that has already gone can't be watched, so the check below
        // covers one that exited before the source was armed.
        let (ended, exitSource) = Self.watchExit(of: process?.processIdentifier ?? winePid)
        defer { exitSource.cancel() }

        // The process tree is checked often while the game starts, when it
        // changes and when a launch goes wrong, then once a minute: each
        // check is a `ps`, for as long as the game runs.
        let watchStarted = Date()
        while process?.isRunning ?? isProcessRunning(pid: winePid) {
            let interval: TimeInterval = Date().timeIntervalSince(watchStarted) < 120 ? 3 : 60
            if await ended.wait(timeout: .seconds(interval)) { break }
            // Log the session's process tree when it changes.
            let wineProcesses = await getAllWineProcessesDetailed()
            lastProcessList = self.logWineProcesses(wineProcesses, mainWinePid: winePid, lastProcessList: lastProcessList)
        }

        if let process {
            // Foundation may not have reaped it yet, and asking a Process it
            // thinks is still running for its exit status throws.
            await Self.waitUntilReaped(process)
            setExit(from: process)
        } else {
            // No Process to ask, so no exit status to report.
            setExitCode(nil)
        }

        logger.notice("[Process Monitor] Wine process \(winePid) has ended")
        self.isMonitoring = false
    }

    /// Whether a process with this pid exists (`kill(pid, 0)`).
    private func isProcessRunning(pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Wait for the game's own process (ScummVM, DOSBox, Basilisk II) to stop
    private func waitForOwnProcessToStop(gamePid: Int32, process: Process?) async {
        logger.notice("[Process Monitor] Waiting for the game's process to stop (PID \(gamePid))")

        // If we have the process object, use it directly for better reliability
        if let process = process {
            if process.isRunning {
                let (ended, exitSource) = Self.watchExit(of: process.processIdentifier)
                while process.isRunning, await !ended.wait(timeout: .seconds(60)) {}
                exitSource.cancel()
            }
            await Self.waitUntilReaped(process)
            // Capture how it ended while we safely have access to the process object
            self.setExit(from: process)
            logger.notice("[Process Monitor] The game's process \(gamePid) has ended")
        } else {
            // No Process to wait on: watch the pid exit instead.
            let (ended, exitSource) = Self.watchExit(of: gamePid)
            while isProcessRunning(pid: gamePid), await !ended.wait(timeout: .seconds(60)) {}
            exitSource.cancel()
            logger.notice("[Process Monitor] The game's process \(gamePid) has terminated")
            self.setExitCode(nil)  // Process is gone; its status is unknown
        }

        self.isMonitoring = false
        logger.notice("[Process Monitor] Monitoring stopped")
    }

    /// Signalled the moment `pid` exits, while the source is kept. A process
    /// that has already gone can't be watched, so callers check it is still
    /// running too. Nonisolated, so its handler is: the source calls it on a
    /// global queue, where a main-actor closure traps.
    private nonisolated static func watchExit(of pid: Int32) -> (OneTimeSignal, DispatchSourceProcess) {
        let ended = OneTimeSignal()
        let exitSource = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        exitSource.setEventHandler { ended.signal() }
        exitSource.resume()
        return (ended, exitSource)
    }

    /// Until Foundation has reaped `process`, moments after it exits: off
    /// the main thread, as `waitUntilExit` blocks.
    private static func waitUntilReaped(_ process: Process) async {
        await Blocking.run { process.waitUntilExit() }
    }

    /// Wine's processes, for the log of what is running.
    private func getAllWineProcessesDetailed() async -> [(pid: String, ppid: String, name: String)] {
        guard let processes = await Blocking.run({ ProcessList.recent(maxAge: .seconds(2)) }) else {
            logger.error("[Process Monitor] Couldn't list processes")
            return []
        }
        return processes.wine.map { (pid: String($0.pid), ppid: String($0.parent), name: $0.command) }
    }

    /// Log Wine processes (with change detection)
    private func logWineProcesses(_ wineProcesses: [(pid: String, ppid: String, name: String)], mainWinePid: Int32, lastProcessList: Set<String>) -> Set<String> {
        var currentProcessList: Set<String> = []

        if wineProcesses.isEmpty {
            if !lastProcessList.isEmpty {
                logger.notice("[Process Monitor] No wine-related processes left")
            }
            return currentProcessList
        }

        // Group processes by Wine session
        var sessionGroups: [String: [(pid: String, ppid: String, name: String, basename: String)]] = [:]

        for proc in wineProcesses {
            var sessionId = "unknown"
            var basename = proc.name

            if let range = proc.name.range(of: "/winetemp-[^/]+/") {
                let tempPath = String(proc.name[..<range.upperBound])
                sessionId = tempPath
                basename = String(proc.name[range.upperBound...])
            } else if proc.name.contains("wineserver") {
                sessionId = "wineserver-\(proc.pid)"
                basename = "wineserver"
            } else if proc.name.hasPrefix("/") {
                basename = (proc.name as NSString).lastPathComponent
            }

            if sessionGroups[sessionId] == nil {
                sessionGroups[sessionId] = []
            }
            sessionGroups[sessionId]?.append((pid: proc.pid, ppid: proc.ppid, name: proc.name, basename: basename))
        }

        // Build hierarchical output
        var processLines: [String] = []

        // Sort sessions: main wine session first
        let sortedSessions = sessionGroups.keys.sorted { key1, key2 in
            let hasMainWine1 = sessionGroups[key1]?.contains { $0.pid == String(mainWinePid) } ?? false
            let hasMainWine2 = sessionGroups[key2]?.contains { $0.pid == String(mainWinePid) } ?? false
            if hasMainWine1 && !hasMainWine2 { return true }
            if !hasMainWine1 && hasMainWine2 { return false }
            return key1 < key2
        }

        for sessionId in sortedSessions {
            guard let processes = sessionGroups[sessionId] else { continue }

            let wineserver = processes.first { $0.basename == "wineserver" }
            let mainWine = processes.first { $0.basename == "wine" }
            let gameExe = processes.first { proc in
                let base = proc.basename.lowercased()
                return base.hasSuffix(".exe") &&
                       !base.contains("service") &&
                       !base.contains("winedevice") &&
                       !base.contains("plugplay") &&
                       !base.contains("svchost") &&
                       !base.contains("start") &&
                       !base.contains("explorer") &&
                       !base.contains("rpcss") &&
                       !base.contains("wineboot")
            }

            // Build session header
            if let mainWine = mainWine {
                let wineserverInfo = wineserver.map { " via wineserver \($0.pid)" } ?? ""
                processLines.append("Wine Session (PID \(mainWine.pid)\(wineserverInfo)):")
            } else if let wineserver = wineserver {
                processLines.append("Wine Session (wineserver \(wineserver.pid)):")
            } else {
                processLines.append("Wine Processes:")
            }

            // Sort processes within session
            let sortedProcesses = processes.sorted { proc1, proc2 in
                if proc1.basename == "wine" { return true }
                if proc2.basename == "wine" { return false }
                if proc1.basename == "wineserver" { return true }
                if proc2.basename == "wineserver" { return false }
                if proc1.pid == gameExe?.pid { return true }
                if proc2.pid == gameExe?.pid { return false }
                return proc1.basename < proc2.basename
            }

            // Print processes in session
            for proc in sortedProcesses {
                let isGameExe = proc.pid == gameExe?.pid
                let marker = isGameExe ? " 🎮" : ""
                let procLine = "  ├─ \(proc.basename) (PID \(proc.pid), parent \(proc.ppid))\(marker)"
                processLines.append(procLine)
                currentProcessList.insert(procLine)
            }

            processLines.append("")
        }

        // Only print if the process list has changed
        // One entry, so the tree reads as one block and can't be interleaved.
        if currentProcessList != lastProcessList {
            let tree = processLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            logger.notice("[Process Monitor] Wine processes changed (\(wineProcesses.count) total):\n\(tree)")
        }

        return currentProcessList
    }
}
