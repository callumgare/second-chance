//
//  AppDelegate.swift
//  WrappTemplate
//
//  The wrapp's application delegate: quitting, which ends the game and its
//  Wine session first, and opening the game again afterwards.

import Foundation
import AppKit
import Logging
import os
import SecondChanceKit
import SecondChanceReporting
import GameCatalog

// MARK: - Application Delegate

class AppDelegate: NSObject, NSApplicationDelegate {
    /// The app menu's Failure Reports…: what the shared settings are, and
    /// that Second Chance is where they change.
    @objc func showFailureReportSettings() {
        let preferences = ReportingPreferences.load()
        let level = preferences.level
        let alert = NSAlert()
        alert.messageText = String(localized: "Failure Reports")
        let current: String
        switch level {
        case .detailed: current = String(localized: "When the game fails to start, a detailed report is sent, with the log (your name and folders taken out).")
        case .basic: current = String(localized: "When the game fails to start, a basic report is sent: which game, and what failed.")
        case .manual: current = String(localized: "When the game fails to start, you're asked what to send.")
        case .off: current = String(localized: "Failure reports are turned off: nothing is sent when the game fails to start.")
        }
        let success = preferences.successReports == true
            ? String(localized: "Success reports are on: Second Chance counts when a game starts, and whether it worked.")
            : String(localized: "Success reports are off.")
        let changing = String(localized: "You can change these in Second Chance → Settings. They apply to all your games.")
        alert.informativeText = [current, success, changing].joined(separator: "\n\n")
        alert.runModal()
    }

    let config: GameConfig
    let gameLauncher: GameLauncher?
    var isCleaningUp = false
    /// Set when the game crashes during loading, so quitting propagates the game's exit code.
    var gameExitCode: Int32 = 0
    /// Set when the player chose "Start Without Steam": once this launch is
    /// cleaned up, the wrapp opens again with `--launch-without-steam`.
    var relaunchWithoutSteam = false
    /// The player chose Try Again on a launch that seemed stuck, or the game
    /// had no display driver: once Wine has finished, a fresh copy starts,
    /// with these arguments.
    var tryAgain: [String]?
    /// The game has ended and the wrapp is closing down: waiting for Wine,
    /// hidden from the Dock. Set from the game's thread, read on main.
    private let closingState = OSAllocatedUnfairLock(initialState: (closing: false, openAgain: false))
    var isClosing: Bool {
        get { closingState.withLock { $0.closing } }
        set { closingState.withLock { $0.closing = newValue } }
    }
    /// Someone opened the game again while it was closing down: once Wine
    /// has finished, a fresh copy starts.
    var openAgainWhenClosed: Bool { closingState.withLock { $0.openAgain } }

    /// The launch's `files=` mounts, connected before the game started:
    /// what the game made beside its program is kept in their stores once
    /// it has ended.
    var filesMounts: [FilesMount] = []

    /// Whether `keepFullscreenChoice` has run: each exit's path collects.
    private var keptFullscreenChoice = false

    /// The files the game made beside its program moved into their stores
    /// (`FilesMount.collect`), each exit's last step before the wrapp goes,
    /// the player's fullscreen choice kept in the game's setting first.
    func collectLaunchFiles() {
        keepFullscreenChoice()
        for mount in filesMounts {
            do {
                for line in try mount.collect() { mainLogger.notice("[User files] \(mount.folder.lastPathComponent): \(line)") }
            } catch {
                mainLogger.error("[User files] Couldn't keep the files the game made in \(mount.folder.lastPathComponent): \(error)")
            }
        }
    }

    /// When the player last moved the game's window into or out of
    /// fullscreen themselves (the green button), their choice is written
    /// into the game's own setting, where its launch says it keeps it
    /// (`--wine.fullscreen-setting`), so the next launch opens as they left
    /// it: the game wrote its own choice as it quit. A change the game made
    /// last is its own setting already. Never fails the launch: a file that
    /// isn't as expected is left alone, saying why.
    /// docs/wine-in-process-helpers.md#the-players-choice-kept
    func keepFullscreenChoice() {
        guard !keptFullscreenChoice, let setting = config.launch.fullscreenSetting else { return }
        keptFullscreenChoice = true
        let name = (setting.file as NSString).lastPathComponent
        guard let change = gameLauncher?.lastFullscreenChange else {
            mainLogger.notice("[Fullscreen setting] The window didn't go into or out of fullscreen: \(name) left as the game wrote it")
            return
        }
        let choice = change.fullscreen ? "fullscreen" : "windowed"
        guard change.byPlayer else {
            mainLogger.notice("[Fullscreen setting] The game made the last change, to \(choice): \(name) left as it wrote it")
            return
        }
        guard let url = WrappLayout(app: config.appPath).location("wine:" + setting.file, places: .shipped) else {
            mainLogger.warning("[Fullscreen setting] \(setting.file) has no place in the app: the player's choice of \(choice) isn't kept")
            return
        }
        switch setting.apply(fullscreen: change.fullscreen, at: url) {
        case .written:
            mainLogger.notice("[Fullscreen setting] The player chose \(choice) last: set it in \(name)")
        case .alreadySet:
            mainLogger.notice("[Fullscreen setting] The player chose \(choice) last, and \(name) says so already")
        case .leftAlone(let why):
            mainLogger.warning("[Fullscreen setting] The player chose \(choice) last, but \(name) is left alone: \(why)")
        }
    }

    /// Told to quit (a SIGTERM, SIGINT or SIGHUP): an opening queued while
    /// the game closed is dropped, as the sender meant it to stop. A test
    /// that relaunched a game while its Steam was closing, then ended it,
    /// otherwise found a copy started again once its wrapp was gone.
    func cancelOpenAgain() {
        let was = closingState.withLock { state in defer { state.openAgain = false }; return state.openAgain }
        if was { mainLogger.notice("Told to quit: not starting again, though it was opened while closing") }
    }

    init(config: GameConfig, gameLauncher: GameLauncher?) {
        self.config = config
        self.gameLauncher = gameLauncher
        super.init()
    }

    /// Chosen in Cmd-Tab while the game runs: the game is in a process of
    /// its own, so the wrapp passes it on. Not while one of the
    /// wrapp's own windows is up (the log window, in debug mode), which the
    /// person may have clicked to get to.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard !isCleaningUp, !isClosing, !NSApp.windows.contains(where: { $0.isVisible }) else { return }
        _ = gameLauncher?.bringGameForward()
    }

    /// While the game runs, clicking the wrapp in the Dock brings the game,
    /// which runs in a process of its own, forward.
    ///
    /// Opening the game while this copy is closing down reaches this copy
    /// (macOS reactivates a running app rather than starting another), which
    /// would do nothing. Remember it, and start again once Wine has finished.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard isCleaningUp || isClosing else {
            guard gameLauncher?.hasGameWindow == true else { return true }
            // A click in the Dock sends the reopen before the wrapp is made
            // active, and only an active app can hand activation on: then
            // applicationDidBecomeActive, which follows, does it.
            if NSApp.isActive { _ = gameLauncher?.bringGameForward() }
            return false
        }
        mainLogger.notice("Opened again while the game is closing: it starts again once Wine has finished")
        closingState.withLock { $0.openAgain = true }
        return false
    }

    /// Whether macOS is quitting the app as it logs out, restarts or shuts
    /// down (the quit Apple event's reason), rather than the player.
    private static var isSystemQuit: Bool {
        guard let reason = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue else { return false }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown]
            .map { OSType($0) }.contains(reason)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        mainLogger.debug("[Cleanup/AppDelegate] applicationShouldTerminate called")

        // Quitting a launch that seems stuck: report it, then quit again.
        // Not on the way to relaunching without Steam, which isn't giving up.
        // Nor when the game had no display driver, or couldn't read its
        // settings file, already reported.
        if !isCleaningUp, !relaunchWithoutSteam, tryAgain != [WrappLaunchOptions.afterNoDisplayArgument],
           !HerSettingsFile.Repair.allCases.contains(where: { tryAgain == [WrappLaunchOptions.afterGameSettingsArgument($0)] }),
           globalInfoWindow?.giveUpIfStuck() == true {
            mainLogger.notice("Quitting while the launch seems stuck: reporting it before quitting")
            return .terminateCancel
        }

        // Quitting a game that has frozen: report it, then quit again. A
        // logout or shutdown isn't held up for it: sent without asking, if
        // the setting does, on the way out.
        if !isCleaningUp, !relaunchWithoutSteam, (tryAgain ?? []).isEmpty, gameLauncher?.isFrozen == true {
            if Self.isSystemQuit {
                gameLauncher?.reportFreezeWithoutAsking()
            } else if globalInfoWindow?.giveUpIfFrozen() == true {
                mainLogger.notice("Quitting while the game is frozen: reporting it before quitting")
                return .terminateCancel
            }
        }

        // Quitting with the first-failure question unanswered: send the
        // report basic, the error window saying so, then quit again.
        if !isCleaningUp, FailureReporter.sendUnansweredBeforeQuitting(then: {
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        }) {
            return .terminateCancel
        }

        // A game whose windows are the wrapp's own is asked, as its own
        // Quit would have asked it; a second Quit soon after quits anyway.
        // Only the player's Quit: a log-out, restart or shutdown isn't held
        // up waiting on the game (the cleanup below ends it), nor is a
        // relaunch.
        // Not a frozen one, which can't answer.
        if !isCleaningUp, !Self.isSystemQuit, !relaunchWithoutSteam, (tryAgain ?? []).isEmpty,
           gameLauncher?.isFrozen != true, gameLauncher?.quitInWrapp() == true {
            mainLogger.notice("[Cleanup/AppDelegate] The game was asked to quit")
            return .terminateCancel
        }

        // Prevent multiple cleanup attempts
        guard !isCleaningUp else {
            mainLogger.debug("[Cleanup/AppDelegate] Already cleaning up, returning .terminateNow")
            return .terminateNow
        }

        mainLogger.debug("[Cleanup/AppDelegate] Setting isCleaningUp = true")
        isCleaningUp = true

        guard let gameLauncher = gameLauncher else {
            mainLogger.debug("[Cleanup/AppDelegate] No gameLauncher, returning .terminateNow")
            return .terminateNow
        }

        mainLogger.notice("[Cleanup/AppDelegate] Application terminating, performing cleanup...")

        // Perform cleanup and wait for completion
        mainLogger.debug("[Cleanup/AppDelegate] About to call gameLauncher.performCleanup...")
        gameLauncher.performCleanup {
            mainLogger.debug("[Cleanup/AppDelegate] Inside performCleanup completion handler")
            // Quitting from the error window: let its report finish going.
            FailureReporter.wait(for: gameLauncher.reportTask, timeout: 10)
            DispatchQueue.main.async {
                mainLogger.debug("[Cleanup/AppDelegate] On main queue, about to call NSApp.reply")
                mainLogger.notice("[Cleanup] All cleanup complete, terminating application")
                self.collectLaunchFiles()
                // Drain pending entries so the disk mirror / stderr keep the last lines.
                if self.relaunchWithoutSteam {
                    self.openAgain(arguments: [WrappLaunchOptions.withoutSteamArgument], why: "to start without Steam")
                } else if let arguments = self.tryAgain {
                    self.openAgain(arguments: arguments, why: "to try the launch again")
                } else if self.openAgainWhenClosed {
                    self.openAgain(arguments: [], why: "as it was opened while closing")
                }
                LogStore.shared.flush()
                if self.gameExitCode != 0 {
                    exit(self.gameExitCode)
                }
                NSApp.reply(toApplicationShouldTerminate: true)
                mainLogger.debug("[Cleanup/AppDelegate] NSApp.reply(toApplicationShouldTerminate: true) called")
            }
        }

        mainLogger.debug("[Cleanup/AppDelegate] Returning .terminateLater")
        // Return later - we'll call reply when cleanup is done
        return .terminateLater
    }

    /// Open a new instance of this wrapp, with `arguments`. Called once Steam
    /// and the Wine session have been stopped, so the new instance finds the
    /// prefix free. Through `open`, so it outlives us.
    func openAgain(arguments wrappArguments: [String], why: String) {
        // Marked, as this copy may not have quite gone when the new one looks
        // for another already running (`main`).
        var arguments = ["-n", config.appPath.path, "--args", WrappLaunchOptions.openedAgainArgument] + wrappArguments
        if CommandLine.arguments.contains("--debug") { arguments.append("--debug") }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = arguments
        do {
            try open.run()
            open.waitUntilExit()
            if open.terminationStatus == 0 {
                mainLogger.notice("[Cleanup] Opened \(config.gameTitle) again, \(why)")
            } else {
                mainLogger.error("[Cleanup] Couldn't open \(config.gameTitle) again (\(why)): open exited \(open.terminationStatus)")
            }
        } catch {
            mainLogger.error("[Cleanup] Couldn't open \(config.gameTitle) again (\(why)): \(error.localizedDescription)")
        }
    }
}
