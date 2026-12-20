//
//  SecondChanceApp.swift
//  SecondChance

import SwiftUI
import Logging
import SecondChanceKit
import SecondChanceReporting
import Synchronization
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.SecondChance.App")

// Keeps the DispatchSourceSignal handlers alive for the app's lifetime.
// (SwiftUI may discard the App struct after building the view hierarchy.)
private var signalSources: [DispatchSourceSignal] = []

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before anything uses Steam's or Big Fish's sign-in.
        AppMigrations.run()
        // No Dock icon, and not brought to the front as it starts (TestHost).
        if TestHost.hidesUI {
            NSApp.setActivationPolicy(.accessory)
        }
        Self.keepUnattendedBuildsInBackground()
    }

    /// With nobody at the build (headless, or under test), the Wine programs
    /// it runs, installers and their children included, never come to the
    /// front (`Wine.keepsProgramsInBackground`): under test, a game another
    /// test is launching keeps the screen. Only the programs a build runs
    /// get it: the game's app, which a test or a headless run opens through
    /// LaunchServices with this process's environment, must come to the
    /// front. A person's build leaves it off: an installer that falls back to
    /// its wizard must come forward for them.
    private static func keepUnattendedBuildsInBackground() {
        guard CLIBuilder.isEnabled || TestHost.isRunning else { return }
        Wine.keepsProgramsInBackground.store(true, ordering: .relaxed)
        logger.notice("Unattended build: the Wine programs it runs stay in the background (WINEMAC_ACTIVATION_POLICY=accessory)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Nobody to ask in a headless run or under test.
        if !CLIBuilder.isEnabled && !TestHost.isRunning {
            AppMover.offerIfTranslocated()
        }
    }

    /// Keep running with no window open. SwiftUI quits an app whose only
    /// scene is a `Window` once its last window closes, which under test
    /// (where each build has a window of its own, `BuildWindow`) quit the
    /// test host as soon as a build's window closed; and for anyone else,
    /// closing the window isn't a request to quit.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Quitting part way through installing a game throws the install
        // away: check that's meant. (An update's relaunch waits for the
        // build instead: `AppUpdater`.)
        if WrappBuildHelper.hasTemporaryWrapps, !CLIBuilder.isEnabled, !TestHost.isRunning, !Self.confirmQuitDuringBuild() {
            return .terminateCancel
        }
        // Quitting with the first-failure question unanswered: send the
        // report basic, the error screen saying so, then quit again.
        if FailureReporter.sendUnansweredBeforeQuitting(then: {
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        }) {
            return .terminateCancel
        }
        logger.notice("🛑 Application terminating, cleaning up...")
        guard !RunningSteam.shared.isEmpty || WrappBuildHelper.hasTemporaryWrapps else {
            finishTerminating()
            return .terminateNow
        }
        // A build may have Steam running — perhaps its sign-in window, left
        // open — or an installer. Stop them before the temporary wrapps they
        // run from are deleted: Steam first, as it keeps Wine going.
        Task { @MainActor in
            if !RunningSteam.shared.isEmpty {
                logger.notice("Stopping the build's Steam before quitting")
                await RunningSteam.shared.stopAll()
            }
            await WrappBuildHelper.endWineInTemporaryWrapps()
            self.finishTerminating()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Whether to quit with a game still being installed.
    private static func confirmQuitDuringBuild() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "A game is still being installed")
        alert.informativeText = String(localized: "If you quit now, installing stops, and you'll need to start again from the beginning.")
        alert.addButton(withTitle: String(localized: "Keep Installing"))
        alert.addButton(withTitle: String(localized: "Quit"))
        alert.buttons[1].hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func finishTerminating() {
        WrappBuildHelper.shared.cleanupTemporaryWrapps()
        // A failure report sent from the error screen moments ago.
        FailureReporter.wait(timeout: 10)
        // Drain anything still pending so the disk mirror / stderr don't lose the last lines.
        LogStore.shared.flush()
    }
}

@main
struct SecondChanceApp: App {
    /// The main window's scene id, by which `NSApp.installerWindow` finds it.
    static let mainWindowID = "main"

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var wrappBuildViewModel: WrappBuildViewModel
    @State private var signIns = StoreSignIns()
    @AppStorage(DebugCommands.settingKey) private var showDebugMenu = false

    private let appStartTime = Date()

    init() {
        // Bootstrap logging before anything else can construct a Logger —
        // a Logger built before this is permanently bound to swift-log's
        // default StreamLogHandler and never reaches LogStore or the window.
        // (Stored-property initialisers that run before init()'s body — e.g.
        // @NSApplicationDelegateAdaptor's AppDelegate — construct no loggers.)
        AppLogging.bootstrap(subsystem: "au.gare.callum.second-chance.SecondChance")
        // Bundles `sc --bundle` names join the catalogue before anything asks it for a game.
        ShippedBundles.addExtraGames()
        // `sc screenshot`: draw the catalogued screens and quit, before any window.
        UIStateShots.runIfConfigured(app: "app") { UIStateCatalog.shots }
        MainThreadWatchdog.start()
        // A log per run, for a crash report to carry the run that crashed.
        // Not under test: every test run would push a real run's log out.
        let appLogs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SecondChance/app", isDirectory: true)
        let runLog = TestHost.isRunning ? nil : RotatingLogFile.start(in: appLogs, prefix: "run", logger: logger)
        RunContext.logHeader(logger, extra: [("log", runLog?.path ?? "none")])
        // FailureReporter first: when Sentry handles crashes, CrashMarker
        // installs no handler of its own (docs/failure-reports.md).
        FailureReporter.start(process: .app)
        // What each mounted volume is, for a report to redact a path on it.
        VolumeKinds.start()
        FailureReporter.setRunLogs(in: appLogs, prefix: "run")
        CrashMarker.install(in: appLogs, logger: logger)
        // Wine a killed or crashed run left running goes before the folders
        // it runs from can be swept.
        Task {
            await WrappBuildHelper.killWineLeftInOrphanedBuildFolders()
            WrappBuildHelper.shared.sweepStaleTemporaryWrapps()
        }
        LaunchHistory.record()
        // Layers unused for a month, or beyond the cache's size, go: at most
        // once a day, and never one a build is using.
        let layers = WineManager.shared.layers
        Task.detached(priority: .utility) {
            let removed = layers.prune()
            if !removed.isEmpty { logger.notice("Removed \(removed.count) cached layers no build has used lately") }
        }

        // Clear the layer cache, the Wine prefix among it, before anything else touches it. Works in
        // both GUI and headless launches (`--clear-wine-cache`).
        if CommandLine.arguments.contains("--clear-wine-cache") {
            logger.notice("Clearing the layer cache...")
            do {
                try WineManager.shared.clearCache()
            } catch {
                logger.critical("Failed to clear the layer cache: \(error.localizedDescription)")
                LogStore.shared.flush()
                exit(1)
            }
        }

        let debugMode = CommandLine.arguments.contains("--debug")

        // The window's view model, which a headless run builds with too.
        let viewModel = WrappBuildViewModel()
        _wrappBuildViewModel = State(initialValue: viewModel)

        if CLIBuilder.isEnabled {
            if !CLIBuilder.showsUI {
                // NSApp may not exist yet during init; defer to first run loop cycle
                DispatchQueue.main.async {
                    NSApp?.setActivationPolicy(.prohibited)
                }
            }
            // Validate synchronously so misconfigured runs fail before the UI
            // starts, then run the build detached so it can drive termination.
            let source = CLIBuilder.validatedSource()
            Task { await CLIBuilder.run(source: source, viewModel: viewModel) }
        }

        Task { await AutomationBridge.shared.startIfConfigured() }

        // Starts the scheduled update checks (off in headless runs).
        _ = AppUpdater.shared

        if debugMode {
            LogWindow.shared.showLogWindow(title: "Installation Log")
        }

        setupSignalHandlers()
    }

    private func setupSignalHandlers() {
        // DispatchSourceSignal delivers on the main queue where normal logging
        // is safe. A raw signal() handler must not touch LogStore — the mutex
        // is not async-signal-safe and would deadlock if the signal lands on a
        // thread already holding the store's lock.
        // A stopped `sc` stops reading the output it pipes from us before
        // its SIGINT is handled here, and the log's next line to stderr
        // would then kill the app with SIGPIPE before it had cleaned up.
        // Ignored, the write fails with EPIPE, which LogStore drops.
        // (`Process` gives the programs it starts SIGPIPE's default back.)
        signal(SIGPIPE, SIG_IGN)

        let sigintSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigintSource.setEventHandler { Self.stop(after: "interrupt signal", exitCode: 130) }
        sigintSource.resume()
        signal(SIGINT, SIG_IGN)
        signalSources.append(sigintSource)

        let sigtermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigtermSource.setEventHandler { Self.stop(after: "termination signal", exitCode: 143) }
        sigtermSource.resume()
        signal(SIGTERM, SIG_IGN)
        signalSources.append(sigtermSource)
    }

    /// Whether a signal has started the app's exit, so the SIGTERM sc sends
    /// 3 s after a SIGINT doesn't start a second.
    private static var stopping = false

    /// Exit for a signal: kill the Wine a build is running before deleting
    /// the temporary wrapp it runs from, or its server and services stay
    /// running with nothing left to end them.
    private static func stop(after signalName: String, exitCode: Int32) {
        guard !stopping else { return }
        stopping = true
        logger.critical("🛑 Received \(signalName), cleaning up...")
        Task { @MainActor in
            await WrappBuildHelper.killWineInTemporaryWrapps()
            WrappBuildHelper.shared.cleanupTemporaryWrapps()
            LogStore.shared.flush()
            exit(exitCode)
        }
    }

    var body: some Scene {
        // One window, not a group: a second would show the same build, and
        // closing it mid-build would leave the build running out of sight.
        Window("Second Chance", id: Self.mainWindowID) {
            ContentView()
                .environment(wrappBuildViewModel)
        }
        .windowResizability(.contentSize)
        // Under test, each integration-test build has a window of its own
        // (`BuildWindow`), so this one would only show the welcome screen.
        .defaultLaunchBehavior(TestHost.isRunning ? .suppressed : .automatic)
        .restorationBehavior(TestHost.isRunning ? .disabled : .automatic)
        .commands {
            InstallCommands(viewModel: wrappBuildViewModel)
            if DebugCommands.isAlwaysShown || showDebugMenu {
                DebugCommands()
            }
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: .shared)
            }
            // Only while there's a sign-in to sign out of.
            CommandGroup(after: .appSettings) {
                if signIns.steam {
                    Button("Sign Out of Steam") {
                        Self.signOutOfSteam()
                        signIns.refresh()
                    }
                }
                if signIns.bigFish {
                    Button("Sign Out of Big Fish Games") {
                        Self.signOutOfBigFish()
                        signIns.refresh()
                    }
                }
            }
        }

        Settings {
            SettingsView()
        }

        // Debug ▸ Icon Lab… (a tool for designing the bundles' icons)
        Window("Icon Lab", id: IconLabWindow.id) {
            IconLabWindow(host: .shared)
        }
        // twice its smallest size, 900 × 600, as far as the screen has room
        .defaultWindowPlacement { _, context in
            let room = context.defaultDisplay.visibleRect.size
            return WindowPlacement(size: CGSize(width: min(1800, room.width), height: min(1200, room.height)))
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }

    /// Forget the Steam sign-in every wrapp shares (docs/steam.md). The next
    /// Steam build, or Steam wrapp, asks for it again.
    private static func signOutOfSteam() {
        let alert = NSAlert()
        do {
            try SteamSessionStore().signOut()
            alert.messageText = String(localized: "Signed out of Steam")
            alert.informativeText = String(localized: "Your games will ask you to sign in to Steam again the next time they need it.")
        } catch {
            logger.error("Couldn't sign out of Steam: \(error.localizedDescription)")
            alert.messageText = String(localized: "Couldn't sign out of Steam")
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
        }
        alert.runModal()
    }
}

/// Forget the Big Fish sign-in Second Chance keeps for the next build
/// (docs/big-fish.md). The games' apps never have it, so they're unaffected.
private extension SecondChanceApp {
    static func signOutOfBigFish() {
        let alert = NSAlert()
        do {
            try BigFishSessionStore().signOut()
            alert.messageText = String(localized: "Signed out of Big Fish Games")
            alert.informativeText = String(localized: "The next game you get from Big Fish Games will ask you to sign in. The games you have already play as before.")
        } catch {
            logger.error("Couldn't sign out of Big Fish Games: \(error.localizedDescription)")
            alert.messageText = String(localized: "Couldn't sign out of Big Fish Games")
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
        }
        alert.runModal()
    }
}

/// Whether Second Chance has been opened before, for the welcome screen's
/// greeting. Read and recorded once per launch, so the greeting doesn't
/// change while the window is open.
enum LaunchHistory {
    private static let key = "hasLaunchedBefore"
    private(set) static var isReturning = false

    static func record() {
        // Neither a test nor a headless run is someone opening the app.
        guard !TestHost.isRunning, !CLIBuilder.isEnabled else { return }
        isReturning = UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
    }
}
