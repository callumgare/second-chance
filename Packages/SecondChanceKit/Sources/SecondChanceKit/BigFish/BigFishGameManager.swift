//
//  BigFishGameManager.swift
//  SecondChanceKit
//
//  Big Fish's Game Manager, running in a build's Wine prefix: start it, see
//  whether the person has signed in, read their library, and have it download,
//  install and activate a game. Everything goes through its page (DevToolsPage),
//  using the functions its own buttons call, so it does what it would for a
//  person. See docs/big-fish.md.

import Foundation
import GameCatalog
import Logging
import ProcessKit
import WineKit
import WrappFormat

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.BigFish")
/// What the Game Manager and Wine print while it runs.
private nonisolated let outputLogger = Logger(label: "au.gare.callum.second-chance.Shared.Wine")

/// What a build needs from the Game Manager. The real one is
/// `BigFishGameManager`; tests drive the build with a fake.
nonisolated public protocol BigFishGameManaging: Sendable {
    /// Whether it's installed in the prefix.
    var isInstalled: Bool { get }
    /// Start it, and wait until its page can be driven.
    func start(timeout: TimeInterval) async throws
    func isSignedIn() async throws -> Bool
    /// Show its window, which is otherwise kept off the screen, open its
    /// sign-in form, and bring the window to the front.
    func showSignIn() async throws
    /// Take its window off the screen again once the person has signed in.
    func hideWindow()
    /// The Nancy Drew games (or anything else) the signed-in account owns.
    func ownedGames() async throws -> [BigFishOwnedGame]
    /// Ask it to download (then install and activate) `sku`: the full game,
    /// or its free trial.
    func download(_ sku: BigFishSKU, fullVersion: Bool) async throws
    /// Start the installed `sku`, as its Play button does: for a trial, the
    /// only way to start it (bfgprocess just opens the Game Manager).
    func play(_ sku: BigFishSKU) async throws
    /// Where it has got to with `sku`; nil while it has no entry for it.
    func status(of sku: BigFishSKU) async throws -> BigFishGameStatus?
    /// The game once installed.
    func installedGame(_ sku: BigFishSKU) -> BigFishInstalledGame?
    func isRunning() -> Bool
    /// The last `lines` lines of its own log (`bfglog.txt`), for a build's
    /// log when it fails; empty when there's none.
    func recentLog(lines: Int) -> [String]
    func signOut() async throws
    /// For test harnesses only (`BIG_FISH_TEST_SIGN_IN`): fill in and send the
    /// Game Manager's own sign-in form. A person always signs in themselves.
    func signInForTesting(email: String, password: String) async throws
    /// Quit it and end the prefix's Wine session.
    func shutdown(timeout: TimeInterval) async
    /// When its page has stopped answering: a `sample` of its main process,
    /// kept in the diagnostics folder, and whether it shows Wine's lock
    /// cycle (`WineLockCycle`). Nil when there's nothing to sample.
    func sampleWhileUnanswering() async -> String?
    /// When a download or install has stopped moving: the programs in its
    /// Wine session, with their CPU, and a `sample` of each but the Game
    /// Manager's own, kept in the diagnostics folder. Nil when none run.
    func sampleStalledSession() async -> String?
}

extension BigFishGameManaging {
    public func sampleWhileUnanswering() async -> String? { nil }
    public func sampleStalledSession() async -> String? { nil }
}

nonisolated public final class BigFishGameManager: BigFishGameManaging, @unchecked Sendable {
    /// The Game Manager inside the prefix, as Wine sees it and as macOS does.
    public static let clientDirInPrefix = "drive_c/Program Files (x86)/bfgclient"
    static let windowsClient = #"C:\Program Files (x86)\bfgclient\bfgclient.exe"#
    /// Its programs, by process name: the window's, and its background services.
    public static let programs: Set<String> = ["bfgclient.exe", "bfggameservices.exe", "bfgipcmonitor.exe", "bfgprocess.exe"]

    /// Where it keeps its sign-in in the registry, and the values that make
    /// one: its tokens and when they expire, and the account's address. It
    /// starts signed in from these alone (`BigFishSessionStore`).
    public static let accountKey: WineRegistry.Key = #"HKEY_CURRENT_USER\Software\Big Fish Games\Client"#
    public static let accountValues = ["AccessToken", "AccessExpires", "RefreshToken", "RefreshExpires", "Email", "EmailError"]

    public let wine: Wine
    private let state = NSLock()
    private var page: DevToolsPage?
    private var desktop: WineDesktop?
    /// The Game Manager this started: `wine` waits for it (`start.exe
    /// /exec`), so it runs exactly as long as the Game Manager does.
    private var client: WineProcess?
    /// What the launch clock has said of `bfgcommon.dll`'s wait for the game
    /// service's window, from the Game Manager's output.
    private var serviceWatch = BigFishLaunchClock.ServiceWatch()
    /// The exe of the game the Game Manager will start, whose in-process
    /// helpers (native fullscreen, mode scaling) are armed through the Game
    /// Manager's environment: a game it starts gets its, as one Steam starts
    /// gets Steam's.
    private let gameExe: URL?
    /// The game's launch, which says which of its helpers to arm.
    private let launch: RecordedLaunch?
    /// The game `gameExe` is, for what the catalog knows of it.
    private let game: GameInfo?
    private let onOutputLine: (@Sendable (String) -> Void)?

    /// `gameExe`, the game's .exe, when the Game Manager will start a game
    /// (a trial's Play Now) — not while a build installs one.
    public init(wrappPath: URL, prefixDir: URL? = nil, gameExe: URL? = nil, game: GameInfo? = nil, launch: RecordedLaunch? = nil,
                engineHas: Set<String>? = nil, onOutputLine: (@Sendable (String) -> Void)? = nil) {
        wine = Wine(wrapp: wrappPath, prefix: prefixDir, engineHas: engineHas)
        self.gameExe = gameExe
        self.launch = launch
        self.game = game
        self.onOutputLine = onOutputLine
    }

    /// While this file exists the Game Manager's windows are on screen; they
    /// are kept off it otherwise (`Wine.hiddenWindowsVariables`). Outside the
    /// prefix, so it never ships in a wrapp.
    let showWindowFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("second-chance-show-big-fish-\(UUID().uuidString)")

    /// What its processes are started with: its windows hidden, and the
    /// game's helpers armed when it will start a game. Without a game, the
    /// windows of everything it runs are hidden too (the game's installer,
    /// Microsoft's DirectX setup); with one, only its own, as the game is
    /// one of the programs it runs.
    var environment: [String: String] {
        var environment = Wine.hiddenWindowsVariables(exe: gameExe == nil ? "*" : "bfgclient.exe", showFile: showWindowFile)
        if let gameExe {
            environment.merge(Wine.inProcessHelperVariables(gameExe: gameExe, game: game, launch: launch)) { _, game in game }
            // A trial's game service is the Game Manager's child, so it reads the launch clock from here.
            environment.merge(BigFishLaunchClock.variables(gameExe: gameExe)) { _, clock in clock }
        } else {
            environment.merge(BigFishLaunchClock.installVariables()) { _, clock in clock }
        }
        return environment
    }

    var clientDir: URL { wine.prefix.appendingPathComponent(Self.clientDirInPrefix) }
    var programFiles: URL { wine.prefix.appendingPathComponent("drive_c/Program Files (x86)") }

    public var isInstalled: Bool {
        FileManager.default.fileExists(atPath: clientDir.appendingPathComponent("bfgclient.exe").path)
    }

    public func start(timeout: TimeInterval) async throws {
        guard let port = DevToolsPage.freePort() else { throw BigFishError.couldNotStart("no free port") }
        let desktop = await WineDesktop.start(wine, logger: logger, outputLogger: outputLogger)
        state.withLock { self.desktop = desktop }
        let onOutputLine = onOutputLine
        let client = try wine.start(.program(Self.windowsClient, ["--remote-debugging-port=\(port)"]),
                                    environment: environment,
                                    output: .log(outputLogger, onLine: { [weak self] line in
                                        if line.contains("[launch-clock]") {
                                            self?.state.withLock { self?.serviceWatch.read(line) }
                                        }
                                        onOutputLine?(line)
                                    }))
        state.withLock { self.client = client }
        logger.notice("Started the Game Manager (DevTools on port \(port))")

        let page = DevToolsPage(port: port)
        let deadline = AwakeClock.now().addingTimeInterval(timeout)
        while true {
            do {
                if await !page.isConnected {
                    try await page.connect(matching: Self.isUIPage)
                }
                if try await page.evaluate(Script.ready, as: Bool.self, timeout: 10) { break }
            } catch {
                // Not listening, or the page still loading: try again.
            }
            guard AwakeClock.now() < deadline else {
                await page.close()
                throw BigFishError.couldNotStart("its window didn't load within \(Int(timeout))s")
            }
            // One that crashes or loses its Wine session while starting
            // would otherwise be waited for until `timeout`.
            guard client.isRunning else {
                await page.close()
                throw BigFishError.exited
            }
            try await Task.sleep(for: .seconds(1))
        }
        state.withLock { self.page = page }
        logger.notice("The Game Manager's page is ready")
    }

    public func isSignedIn() async throws -> Bool {
        try await currentPage().evaluate(Script.signedIn, as: Bool.self)
    }

    public func showSignIn() async throws {
        let page = try await currentPage()
        try await waitForSignInForm(on: page)
        // Only the sign-in dialog, centred in the window. The window keeps
        // its size: the Game Manager holds it at its own minimum, whether
        // macOS or Windows resizes it.
        if try await !page.evaluate(Script.signInOnly, as: Bool.self) {
            logger.warning("The Game Manager's sign-in dialog has changed, so its whole window is shown")
        }
        FileManager.default.createFile(atPath: showWindowFile.path, contents: nil)
        logger.notice("Showing the Game Manager's sign-in form")
        await SteamSignInWindow.bringForward(window: "sign-in window", programs: ["bfgclient.exe"], store: "the Game Manager")
    }

    public func hideWindow() {
        try? FileManager.default.removeItem(at: showWindowFile)
    }

    public func ownedGames() async throws -> [BigFishOwnedGame] {
        let games = try await currentPage().evaluate(Script.ownedGames, as: [BigFishOwnedGame]?.self, timeout: 90)
        guard let games else { throw BigFishError.libraryUnavailable }
        logger.notice("The Big Fish account owns \(games.count) game(s): \(games.map(\.sku).joined(separator: ", "))")
        return games
    }

    public func download(_ sku: BigFishSKU, fullVersion: Bool) async throws {
        if fullVersion { try await waitForHardwareID() }
        try await currentPage().run(Script.download(sku: sku.description, fullVersion: fullVersion))
        logger.notice("Asked the Game Manager to download \(sku)\(fullVersion ? "" : " (free trial)")")
    }

    public func play(_ sku: BigFishSKU) async throws {
        // Play reads the game's record from the installed games, which the
        // page fills in after it has loaded: asked at once, a relaunch's
        // trial failed with "Cannot read property 'extraUrls' of undefined".
        // Meanwhile the Game Manager starts its activator and may start its
        // game service and look for its window. A Play reaches the service
        // only if it comes once the Game Manager has found the window, or,
        // with no look under way, once the activator has ended: the Play
        // then starts the service and the page holds it until the window is
        // up. One pressed while it looks, or that starts the service while
        // the activator runs, is lost without a word, the service idling
        // until its own timer ends it (docs/big-fish.md#the-launch-clock).
        // So Play waits for one of those (`playReachesService`), the page's
        // time not counted meanwhile, failing if the clock's 10 minutes for
        // a look pass first. The game can't start before the activator ends
        // whichever way, so waiting for it costs nothing.
        let started = AwakeClock.now()
        var saidWaiting = false
        while true {
            let asked = AwakeClock.now()
            let found: BigFishGameStatus?
            do {
                found = try await status(of: sku)
            } catch DevToolsPage.DevToolsError.timedOut where waitingForService {
                logger.notice("The Game Manager's page is busy while it waits for its game service")
                continue
            } catch let error as DevToolsPage.DevToolsError where error == .timedOut {
                // Its page stopped answering for good as its activator ended
                // in a December 2026 run, the game service never looked for:
                // looked at once, while it's stuck, before giving up.
                if let sampled = await sampleWhileUnanswering() {
                    logger.warning("The Game Manager's page isn't answering: \(sampled)")
                }
                throw error
            }
            let took = AwakeClock.now().timeIntervalSince(asked)
            if took >= 1 {
                logger.debug("The Game Manager's page answered after \(String(format: "%.1f", took))s")
            }
            let watch = state.withLock { serviceWatch }
            if watch.wait == .notUp { throw BigFishError.gameServiceDidNotStart }
            if found != nil, watch.playReachesService { break }
            // No activator at all, and no look: go after a while as before,
            // rather than wait for ever on a sign that isn't coming.
            if !watch.activatorSeen, watch.wait == nil, AwakeClock.now() >= started.addingTimeInterval(Self.noActivatorWait) {
                logger.warning("Pressing Play after \(Int(Self.noActivatorWait)) s with no activator or look for the game service seen")
                break
            }
            if found != nil, !saidWaiting {
                logger.notice("Waiting for the Game Manager's game service before pressing Play")
                saidWaiting = true
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        try await currentPage().run(Script.play(sku: sku.description))
        logger.notice("Asked the Game Manager to start \(sku)")
    }

    public func sampleWhileUnanswering() async -> String? {
        let wine = wine
        let programs = await Blocking.run { wine.server.programs() }
        // The main process: every other one (renderer, GPU, utility) has a --type=.
        guard let main = programs.first(where: { entry in
            entry.name.lowercased() == "bfgclient.exe"
                && !(ProcessName.arguments(ofPID: entry.pid) ?? []).contains { $0.contains("--type=") }
        }) else { return nil }
        do {
            let file = try await Self.sample(pid: main.pid, name: "bfgclient.exe")
            let finding = WineLockCycle.analyse(sample: try String(contentsOf: file, encoding: .utf8))
            return "bfgclient.exe (pid \(main.pid)) \(finding.isDeadlock ? "is in Wine's lock cycle" : "isn't in Wine's lock cycle")"
                + " (\(finding)); its sample: \(file.path)"
        } catch {
            return "couldn't sample bfgclient.exe (pid \(main.pid)): \(error)"
        }
    }

    public func sampleStalledSession() async -> String? {
        let wine = wine
        let programs = await Blocking.run { wine.server.programs() }
        guard !programs.isEmpty else { return nil }
        var lines: [String] = []
        for entry in programs {
            var line = "\(entry.name) (pid \(entry.pid), parent \(entry.parent)): \(Int(entry.cpuPercent))% CPU now, "
                + "\(Int(entry.cpuSeconds)) s of CPU in \(Int(entry.elapsedSeconds)) s"
            // The Game Manager's own (a browser's dozens of threads) is
            // sampled when its page stops answering; here, what it waits on.
            if !Self.programs.contains(entry.name.lowercased()) {
                do {
                    line += "; sample: \(try await Self.sample(pid: entry.pid, name: entry.name).path)"
                } catch {
                    line += "; couldn't sample it: \(error)"
                }
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// The diagnostics folder the wrapps' bundles are in, which the Game
    /// Manager's samples share.
    static var samplesFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SecondChance/diagnostics", isDirectory: true)
    }

    /// One second's `sample` of `pid`, kept in the diagnostics folder.
    private static func sample(pid: pid_t, name: String) async throws -> URL {
        struct Failed: Error, CustomStringConvertible { let description: String }
        let folder = samplesFolder
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime])
        let safeName = name.replacingOccurrences(of: "/", with: "-")
        let file = folder.appendingPathComponent("big-fish-game-manager-\(stamp)-\(safeName)-\(pid).txt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = try await Process.output(of: "/usr/bin/sample", [String(pid), "1", "-mayDie", "-file", file.path])
        guard result.succeeded else { throw Failed(description: "sample exited \(result.status)") }
        pruneSamples(in: folder, keep: samplesKept)
        return file
    }

    /// How many of its samples the diagnostics folder keeps: the wrapp's own
    /// bundles there are pruned apart from them.
    static let samplesKept = 20

    /// Keep the newest `keep` of the Game Manager's samples in `folder`.
    static func pruneSamples(in folder: URL, keep: Int) {
        let fm = FileManager.default
        let samples: [URL]
        do {
            samples = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
                .filter { $0.lastPathComponent.hasPrefix("big-fish-game-manager-") && $0.pathExtension == "txt" }
        } catch {
            logger.debug("Couldn't list the Game Manager's samples: \(error)")
            return
        }
        let created = { (url: URL) in (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        for old in samples.sorted(by: { created($0) > created($1) }).dropFirst(keep) {
            do {
                try fm.removeItem(at: old)
            } catch {
                logger.debug("Couldn't remove the old sample \(old.lastPathComponent): \(error)")
            }
        }
    }

    /// A game bought is activated with the Mac's hardware ID, which the
    /// Game Manager's native side gives its page (`hardwareIDUpdate`) some
    /// time after it starts. Once installed, the game is activated at once,
    /// and with no ID yet the page puts up error 1401 and the game fails: a
    /// White Wolf build did, its install ending 3 minutes after the Game
    /// Manager started on a loaded Mac. So a download waits until the page
    /// has the ID, having asked for it as the page does after a 1401, and
    /// goes ahead after `hardwareIDWait` regardless, for the 1401 to say so.
    private func waitForHardwareID() async throws {
        let started = AwakeClock.now()
        var asked = false
        while try await !currentPage().evaluate(Script.hasHardwareID, as: Bool.self) {
            let waited = AwakeClock.now().timeIntervalSince(started)
            if waited >= Self.hardwareIDWait {
                logger.warning("The Game Manager still has no hardware ID after \(Int(waited)) s: downloading regardless")
                return
            }
            if !asked {
                logger.notice("Waiting for the Game Manager's hardware ID, without which it can't activate the game")
                try await currentPage().run(Script.askHardwareID)
                asked = true
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        let waited = AwakeClock.now().timeIntervalSince(started)
        logger.notice("The Game Manager has its hardware ID\(asked ? String(format: " after %.1f s", waited) : "")")
    }

    /// How long a download waits for the Game Manager's hardware ID.
    static let hardwareIDWait: TimeInterval = 15 * 60

    /// How long Play waits when the Game Manager shows neither an activator
    /// nor a look for its game service (every trial's launch has shown its
    /// activator within seconds).
    static let noActivatorWait: TimeInterval = 120

    private var waitingForService: Bool { state.withLock { serviceWatch.wait == .waiting } }

    public func status(of sku: BigFishSKU) async throws -> BigFishGameStatus? {
        try await currentPage().evaluate(Script.status(sku: sku.description), as: BigFishGameStatus?.self)
    }

    public func installedGame(_ sku: BigFishSKU) -> BigFishInstalledGame? {
        BigFishInstalledGame.find(sku: sku, in: programFiles)
    }

    /// Whether the Game Manager is running: the one this started, or else
    /// one in this prefix (a build's or another wrapp's is another's).
    /// Blocks while it lists processes.
    public func isRunning() -> Bool {
        if let client = state.withLock({ self.client }) { return client.isRunning }
        return wine.server.programs().contains { $0.name.lowercased() == "bfgclient.exe" }
    }

    /// Where it logs what it does, inside the prefix.
    static let logInPrefix = "drive_c/BigFishCache/GameManager/log/bfglog.txt"

    public func recentLog(lines: Int) -> [String] {
        Self.recentLog(inPrefix: wine.prefix, lines: lines)
    }

    /// The end of the Game Manager's log in `prefix`: for an owned game's
    /// launch, which runs no Game Manager of ours to ask.
    public static func recentLog(inPrefix prefix: URL, lines: Int) -> [String] {
        let file = prefix.appendingPathComponent(logInPrefix)
        let text: String
        do {
            text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        } catch {
            logger.notice("No Game Manager log to show (\(file.lastPathComponent)): \(error.localizedDescription)")
            return []
        }
        return text.split(whereSeparator: \.isNewline).suffix(lines).map(String.init)
    }

    public func signOut() async throws {
        try await currentPage().run(Script.signOut)
        logger.notice("Signed the Game Manager out")
    }

    /// Open the sign-in form, and wait until it's there.
    private func waitForSignInForm(on page: DevToolsPage) async throws {
        try await page.run(Script.openSignIn)
        let deadline = AwakeClock.now().addingTimeInterval(60)
        while try await !page.evaluate(Script.signInFormShown, as: Bool.self) {
            guard AwakeClock.now() < deadline else { throw BigFishError.couldNotStart("its sign-in form didn't appear") }
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    public func signInForTesting(email: String, password: String) async throws {
        let page = try await currentPage()
        try await waitForSignInForm(on: page)
        // The expression holds the password: never log it.
        guard try await page.evaluate(Script.fillSignIn(email: email, password: password), as: Bool.self) else {
            throw BigFishError.couldNotStart("its sign-in form has changed")
        }
        logger.notice("Sent the Game Manager's sign-in form (test sign-in)")
    }

    public func shutdown(timeout: TimeInterval) async {
        let start = AwakeClock.now()
        hideWindow()
        if let page = state.withLock({ page }) { await page.close() }
        state.withLock { desktop }?.release()
        // The Game Manager has no quit command line; its whole session goes.
        await wine.server.stop()
        let stopped = await wine.server.waitUntilStopped(timeout: max(0, timeout - AwakeClock.now().timeIntervalSince(start)))
        logger.notice(stopped ? "The Game Manager and its Wine session stopped" : "The Game Manager's Wine session was still running after \(Int(timeout))s")
    }

    /// The page, connected again if it has gone away since (a reload drops
    /// the connection, and nothing reconnects it by itself).
    private func currentPage() async throws -> DevToolsPage {
        guard let page = state.withLock({ page }) else { throw BigFishError.notStarted }
        if await !page.isConnected {
            try await page.connect(matching: Self.isUIPage)
            logger.notice("Connected to the Game Manager's page again")
        }
        return page
    }

    /// Whether a DevTools page URL is the Game Manager's own window.
    static let isUIPage: @Sendable (String) -> Bool = { $0.contains("Game%20Manager/resources") || $0.contains("Game Manager/resources") }

    /// The scripts run in the Game Manager's page. They use what its own
    /// buttons call (site_output.js / global_output.js under
    /// ProgramData/Big Fish/Game Manager/resources), so they ask nothing of it
    /// a person couldn't.
    enum Script {
        static let ready = "!!(window.GM && GM.controller && GM.data && GM.data.userData && window.jQuery)"
        static let signedIn = "GM.data.userData.isLoggedIn === true"
        static let openSignIn = "(() => { const a = document.querySelector('li.sign_in a'); if (a) jQuery(a).trigger('click'); return !!a; })()"
        static let signOut = "GM.auth.logout(); true"
        static let signInFormShown = "!!document.querySelector('#o_login_email') && !!document.querySelector('#o_login_submit a.btn_login')"
        /// Show the sign-in dialog (SimpleModal's `#simplemodal-container`)
        /// alone, centred in the window, without its close button, and keep
        /// Escape from closing it. False when there's no such dialog.
        static let signInOnly = """
            (() => {
              const dialog = document.querySelector('#simplemodal-container');
              if (!dialog) return false;
              if (document.getElementById('second-chance-sign-in-only')) return true;
              const style = document.createElement('style');
              style.id = 'second-chance-sign-in-only';
              style.textContent = `
                body * { visibility: hidden !important; }
                #simplemodal-container, #simplemodal-container * { visibility: visible !important; }
                #simplemodal-container { position: fixed !important; left: 50% !important; top: 50% !important;
                  transform: translate(-50%, -50%) !important; }
                #simplemodal-container .simplemodal-close, #simplemodal-container .overlay_close { display: none !important; }
                .simplemodal-overlay { display: none !important; }
                html, body { background: #fff !important; overflow: hidden !important; }`;
              document.head.appendChild(style);
              document.addEventListener('keydown', event => {
                if (event.key === 'Escape') { event.stopImmediatePropagation(); event.preventDefault(); }
              }, true);
              return true;
            })()
            """

        /// Fill in the sign-in form and press its button, as a person would.
        static func fillSignIn(email: String, password: String) -> String {
            """
            (() => {
              const set = (selector, value) => {
                const field = document.querySelector(selector);
                if (!field) return false;
                field.value = value;
                jQuery(field).trigger('input').trigger('change');
                return true;
              };
              if (!set('#o_login_email', \(quoted(email))) || !set('#o_login_password', \(quoted(password)))) return false;
              const button = document.querySelector('#o_login_submit a.btn_login');
              if (!button) return false;
              jQuery(button).trigger('click');
              return true;
            })()
            """
        }
        /// The page's own library request (it adds the sign-in token and
        /// refreshes it), then what it filled in; null when it never answered.
        static let ownedGames = """
        (async () => {
          GM.data.userData.gameLibrary = null;
          GM.util.getPurchaseHistoryList('second-chance');
          for (let i = 0; i < 120 && !GM.data.userData.gameLibrary; i++) await new Promise(r => setTimeout(r, 500));
          const library = GM.data.userData.gameLibrary;
          return library ? library.map(g => ({sku: String(g.sku), title: String(g.title || '')})) : null;
        })()
        """

        /// Whether the page has the Mac's hardware ID, which activating a
        /// game bought needs (`activateSingleGame`, `gameReadyToActivate`).
        static let hasHardwareID = "!!GM.data.userData.hardwareID"
        /// Ask the native side for it, as the page does after a 1401.
        static let askHardwareID = "GM.util.retrieveHardwareID(); true"

        static func download(sku: String, fullVersion: Bool) -> String {
            "GM.controller.event_to_native('downloadNewGame', {wrappingID: \(quoted(sku)), downloadFullVersion: \(fullVersion)}); true"
        }

        static func play(sku: String) -> String {
            "GM.extendedFunctions.playGame(\(quoted(sku)), 'second-chance'); true"
        }

        /// The game's entry, and the last error the page put up. An error
        /// it is told of (`ErrorMessage`, such as an activation's 803) is
        /// only ever an overlay, which the next overlay replaces, so the
        /// first look has `GM.overlay.open` note each error's code as it
        /// opens, as the overlay works it out, and then open it as before.
        static func status(sku: String) -> String {
            """
            (() => {
              if (!window.__secondChanceErrors) {
                window.__secondChanceErrors = [];
                const open = GM.overlay.open;
                GM.overlay.open = function (type, params) {
                  try {
                    if (type === 'error') {
                      const p = params || {}, g = p.wrappingID && (GM.data.installedGames || {})[p.wrappingID];
                      const code = (g && g.gameState && g.gameState.errorCode > 0 && g.gameState.errorCode) || p.errorCode || GM.data.errorCode;
                      window.__secondChanceErrors.push(String(code || 'unknown'));
                    }
                  } catch (e) {}
                  return open.apply(this, arguments);
                };
              }
              const g = (GM.data.installedGames || {})[\(quoted(sku))];
              if (!g || !g.gameState) return null;
              const errors = window.__secondChanceErrors;
              return {state: Number(g.gameState.state), errorCode: Number(g.gameState.errorCode || 0),
                      downloadProgress: Number(g.downloadProgress || 0), downloadSize: Number(g.downloadSize || 0),
                      installProgress: Number(g.installProgress || 0),
                      pageError: errors.length ? errors[errors.length - 1] : null};
            })()
            """
        }

        /// A JavaScript string literal (JSON's quoting is JavaScript's).
        static func quoted(_ text: String) -> String {
            String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
        }
    }
}

nonisolated public enum BigFishError: Error, Equatable, CustomStringConvertible {
    case notStarted
    case couldNotStart(String)
    case exited
    case libraryUnavailable
    /// It started its game service, which never came up for it to hand a launch to.
    case gameServiceDidNotStart

    public var description: String {
        switch self {
        case .notStarted: "the Game Manager hasn't been started"
        case .couldNotStart(let why): "the Game Manager couldn't start: \(why)"
        case .exited: "the Game Manager quit"
        case .libraryUnavailable: "the Game Manager didn't get the account's library"
        case .gameServiceDidNotStart: "the Game Manager's game service didn't come up"
        }
    }
}
