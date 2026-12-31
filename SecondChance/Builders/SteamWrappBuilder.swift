//
//  SteamWrappBuilder.swift
//  SecondChance
//
//  The per-source orchestrator for building a wrapp from Steam.
//
//  Unlike the installer-based sources no setup.exe runs: the steam
//  module's client stage installs Steam into the wrapp, it is signed in with
//  the shared session (or by the user, once), and the game's Steam edition's
//  steps install the game (`STEAM.INSTALL`), take the sign-in out
//  (`STEAM.SIGN-OUT`) and, for a game started without Steam, Steam itself
//  (`STEAM.REMOVE`). docs/steam.md has why each step is as it is.
//

import Foundation
import Logging
import SecondChanceKit
import GameCatalog
import WrappBuilder
import WrappFormat

/// Makes the tree Steam signs in in to say which games the account owns:
/// the wine module's prefix and the steam module's `client` stage, built by
/// the runner (so the edition's build restores them from their layers).
/// Tests stand in a small fake bundle, and stand in for the module stages
/// and Wine's steps in the edition's build too.
///
/// A protocol rather than an injected `async` closure: an optional async
/// closure given a default with `??` crossed the main actor in as its first
/// argument under this project's concurrency settings, and the "URL" the
/// closure got was the `MainActor` object.
protocol SteamWrappPreparing: Sendable {
    /// The client stage's tree, in `folder`.
    func prepare(in folder: URL, runner configuration: RunnerConfiguration) async throws -> URL
    /// One of the Wine steps a game's Steam stage has of its own
    /// (cnc-ddraw's), carried out in the wrapp's prefix.
    func run(_ step: PlannedStep, in path: URL) async throws
    /// Whether it made `stage` in `tree` itself, as a test's fake does the
    /// module stages; the runner makes the rest.
    func makeStage(_ stage: PlannedStage, in tree: URL) async throws -> Bool
    /// What carries out the wine module's steps: the wine executor, or a
    /// test's stand-in, which runs nothing.
    func wineExecutor(_ real: any ModuleExecutor) -> any ModuleExecutor
}

extension SteamWrappPreparing {
    func wineExecutor(_ real: any ModuleExecutor) -> any ModuleExecutor { real }
}

struct SteamWrappPreparer: SteamWrappPreparing {
    let helper: WrappBuildHelper
    let clientCache: SteamClientCache

    /// The wine module's prefix and the steam module's client stage, with
    /// the modules' stores their steps use.
    nonisolated static func clientPlan(modules root: URL) async throws -> BuildPlan {
        try await Blocking.run {
            let modules = try ModuleLoader(root: root, added: AddedModules.folder()).loadAll().get()
            var plan = BuildPlan(edition: "steam-client", stages: try BuildPlanner.moduleStages("steam", "client", constraint: nil, modules: modules))
            plan.stores = StoreDeclarations(of: modules)
            return plan
        }
    }

    func run(_ step: PlannedStep, in path: URL) async throws {
        try await ModuleSteps(bus: helper.bus).run(step, wrappPath: path)
    }

    func makeStage(_ stage: PlannedStage, in tree: URL) async throws -> Bool { false }

    /// The wine module's prefix, then the steam module's `client` stage
    /// (`FROM --module=steam@1 client`): Steam installed, and ⌘ acting as
    /// Ctrl in its windows. Built before the game is known, as Steam must be
    /// signed in to say which games the account owns, in a tree that's thrown
    /// away after: the edition's build starts from the same stage's layer.
    func prepare(in folder: URL, runner configuration: RunnerConfiguration) async throws -> URL {
        guard let resources = Bundle.main.resourceURL else { throw WrappBuildError.templateDamaged("Second Chance has no resources") }
        let plan = try await Self.clientPlan(modules: resources.appendingPathComponent("Modules"))
        return try await PlanRunner(plan: plan, configuration: configuration).build(in: folder)
    }
}

/// The steam module's executor, until its kit moves into its package:
/// `STEAM.CLIENT`, `INSTALL`, `SIGN-OUT` and `REMOVE`, carried out by the
/// Steam builder's own code. A Steam started by `INSTALL` runs until
/// `SIGN-OUT` (or the build's end), which stops it and saves its sign-in.
nonisolated final class SteamExecutor: ModuleExecutor, @unchecked Sendable {
    static let handles = ["CLIENT", "INSTALL", "SIGN-OUT", "REMOVE"]

    let builder: SteamWrappBuilder
    let game: GameInfo
    let appID: Int
    let installDir: String
    let plan: BuildPlan
    let input: WrappBuildInput
    /// Lets go of the one-Steam-at-a-time lock, once nothing uses Steam.
    let releaseLock: @Sendable () -> Void
    private let lock = NSLock()
    private var running: (client: SteamClientDriving, run: SteamRun, prefix: URL, quit: UUID)?

    init(builder: SteamWrappBuilder, game: GameInfo, appID: Int, installDir: String, plan: BuildPlan, input: WrappBuildInput,
         releaseLock: @escaping @Sendable () -> Void) {
        self.builder = builder
        self.game = game
        self.appID = appID
        self.installDir = installDir
        self.plan = plan
        self.input = input
        self.releaseLock = releaseLock
    }

    /// The game: Steam installs whatever version it has now, which nothing
    /// says beforehand, so an install is keyed on the game alone.
    func keyInputs(for step: PlannedStep, in context: any StepContext) async throws -> KeyInputs {
        step.instruction == "INSTALL" ? KeyInputs([KeyInput("steam app", String(appID))]) : KeyInputs()
    }

    func run(_ step: PlannedStep, in context: any StepContext) async throws {
        let tree = context.tree
        switch step.instruction {
        case "CLIENT":
            // The client store, held for the install.
            _ = try await context.store(try Self.store(step, "client-store"))
            try await builder.installClient(in: tree)
        case "INSTALL":
            // The sign-in and client stores, held for the install: the
            // builder keeps both where the stores are (SteamSessionStore,
            // SteamClientCache), which taking them here declares and locks.
            _ = try await context.store(try Self.store(step, "sign-in-store"))
            _ = try await context.store(try Self.store(step, "client-store"))
            let client = await builder.makeClient(tree)
            let run = SteamRun(), prefix = WrappLayout(app: tree).prefix
            let quit = await builder.registerQuitStop(client: client, run: run, prefix: prefix)
            lock.withLock { running = (client, run, prefix, quit) }
            try await builder.install(appID: appID, installDir: installDir, step: step, client: client, run: run, tree: tree, input: input)
        case "SIGN-OUT":
            await stop()
            await builder.saveClientCache(from: WrappLayout(app: tree).prefix)
            // Nothing from here on uses Steam or its sign-in. Holding the lock
            // through patching and saving had a wrapp opened as the build
            // finished find Steam taken by the build.
            releaseLock()
        case "REMOVE":
            try await builder.removeSteam(from: tree, keeping: plan)
        default:
            throw StepFailure.recipe("\(step.origin): the steam module has no instruction \(step.instruction)")
        }
    }

    /// The store a step's `option` names, in full.
    static func store(_ step: PlannedStep, _ option: String) throws -> String {
        guard let name = step.option(option) else { throw StepFailure.recipe("\(step.origin): \(step.keyword) needs --\(option)") }
        return name
    }

    /// A Steam this build started, stopped, its sign-in saved and taken out.
    func stop() async {
        guard let running = lock.withLock({ () -> (client: SteamClientDriving, run: SteamRun, prefix: URL, quit: UUID)? in
            defer { self.running = nil }
            return self.running
        }) else { return }
        if running.run.claimStop() {
            await builder.stopSteam(running.client, prefix: running.prefix, signedIn: running.run.signedIn)
        }
        await builder.unregisterQuitStop(running.quit)
    }

    func checkpoint(_ context: any StepContext) async throws { await stop() }

    func finish() async { await stop() }
}

/// Builds a wrapp from a game in the user's Steam library.
final class SteamWrappBuilder: WrappBuildStrategy {
    private let helper: WrappBuildHelper
    private let installerRunner: GameInstallerRunner
    private let gameInfoProvider: GameInfoProvider
    private let sessionStore: SteamSessionStore
    private let clientCache: SteamClientCache
    private let lockFile: URL
    private let clientMaker: (URL) -> SteamClientDriving
    private let preparer: SteamWrappPreparing
    /// How often the sign-in wait looks at Steam.
    private let signInPollInterval: Duration
    /// How often the install wait looks at Steam.
    private let installPollInterval: Duration
    /// What Wine has received, for the download's progress.
    private let networkCounter: WineNetworkCounting
    /// How long a download may get nowhere before the person is told, and
    /// before the build gives up on it. Steam keeps retrying by itself, and
    /// a connection that drops for a while is worth waiting out.
    private let downloadStallNote: TimeInterval
    private let downloadStallLimit: TimeInterval
    /// How many looks in a row must find Steam missing before it counts as
    /// exited: it restarts itself after an update (exit 42), which leaves a
    /// moment with no steam.exe.
    private let steamExitedChecks: Int
    /// How long Steam may write nothing to its logs, before it has signed
    /// in or asked for credentials, before it counts as stuck
    /// (`SteamSignInWatch.quietLimit`).
    private let signInQuietLimit: TimeInterval
    /// How long the account's licences are read again for when the game
    /// wanted isn't among them (`ownedGames`).
    private let licenceRecheck: TimeInterval
    let bus: EventBus<AppEvent>
    private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.SecondChance.SteamWrappBuilder")

    /// How long a person gets to sign in to the window Steam shows.
    static let signInTimeout: TimeInterval = 30 * 60
    /// Steam's first start in a wrapp updates the client before it signs in.
    static let startTimeout: TimeInterval = 20 * 60
    /// A whole download, for the slowest connection worth waiting on.
    static let installTimeout: TimeInterval = 4 * 60 * 60
    /// How long a quit waits for Steam to shut down before ending its Wine
    /// session by force: the user is waiting for the app to go.
    static let quitShutdownTimeout: TimeInterval = 10

    init(
        helper: WrappBuildHelper = .shared,
        installerRunner: GameInstallerRunner = .shared,
        gameInfoProvider: GameInfoProvider = .shared,
        sessionStore: SteamSessionStore = SteamSessionStore(),
        clientCache: SteamClientCache = .shared,
        lockFile: URL = SteamActiveLock.defaultFile,
        makeClient: ((URL) -> SteamClientDriving)? = nil,
        preparer: SteamWrappPreparing? = nil,
        signInPollInterval: Duration = .seconds(2),
        installPollInterval: Duration = .seconds(2),
        networkCounter: WineNetworkCounting = NettopNetworkCounter(),
        downloadStallNote: TimeInterval = 60,
        downloadStallLimit: TimeInterval = 30 * 60,
        steamExitedChecks: Int = 8,
        signInQuietLimit: TimeInterval = SteamSignInWatch.quietLimit,
        licenceRecheck: TimeInterval = 15,
        bus: EventBus<AppEvent> = .app
    ) {
        self.signInPollInterval = signInPollInterval
        self.installPollInterval = installPollInterval
        self.networkCounter = networkCounter
        self.downloadStallNote = downloadStallNote
        self.downloadStallLimit = downloadStallLimit
        self.steamExitedChecks = steamExitedChecks
        self.signInQuietLimit = signInQuietLimit
        self.licenceRecheck = licenceRecheck
        self.helper = helper
        self.installerRunner = installerRunner
        self.gameInfoProvider = gameInfoProvider
        self.sessionStore = sessionStore
        self.clientCache = clientCache
        self.lockFile = lockFile
        self.clientMaker = makeClient ?? { SteamClient(wrappPath: $0) }
        self.preparer = preparer ?? SteamWrappPreparer(helper: helper, clientCache: clientCache)
        self.bus = bus
    }

    /// Take the one-Steam-at-a-time lock, asking the person what to do while
    /// a game holds it: they can quit it themselves and try again, have it
    /// quit for them, or give up, which is a cancel rather than a failure.
    private func takeSteamLock(input: WrappBuildInput, token: UUID) async throws -> SteamActiveLock {
        let taking = try await SteamActiveLock.take(file: lockFile, bundleID: SteamLockHolder.buildBundleID,
                                                    token: token) {
            await input.askAboutSteamInUse($0)
        }
        switch taking {
        case .acquired(let lock): return lock
        case .cancelled: throw WrappBuildError.userCancelledBeforeStart
        case .held(let holder): throw WrappBuildError.steamInUse(holder)
        }
    }

    func build(input: WrappBuildInput) async throws -> URL {
        await bus.publishWrappBuild(.started(source: .steam))
        // The next step shows at once: what's before the first step that says
        // what it's doing (the engine, Windows set up) can take minutes.
        await bus.publishWrappBuild(.progress(.settingUpWrapp(substep: BuildEventTranslator.gettingReady)))

        // A game named up front (headless, tests) is queued before Steam's
        // first start; otherwise the user picks once Steam has signed in, from
        // the games the account owns, and Steam restarts to install it.
        let preselected: GameInfo?
        do {
            preselected = try input.steamGameFromEnvironment(among: gameInfoProvider.allGames())
        } catch {
            await bus.publishWrappBuild(.failed(WrappBuildError(error)))
            throw error
        }

        // ── One Steam at a time ────────────────────────────────────────
        // Held for the build's token, which its runner's steps hold the
        // steam module's lock by too: the same lock (`ProcessLocks`).
        let lockToken = UUID()
        let lock: SteamActiveLock
        do {
            lock = try await takeSteamLock(input: input, token: lockToken)
        } catch {
            await bus.publishWrappBuild(.failed(WrappBuildError(error)))
            throw error
        }
        defer { lock.release() }

        // ── Which game: signed in, in a tree of its own ─────────────────
        // The steam module's client stage, built by the runner, where Steam
        // signs in and says which games the account owns; then thrown
        // away. The edition's build starts from the same stage's layer, and
        // Steam starts again there to install the game.
        let scratch = helper.createBuildFolder()
        let identified: (game: GameInfo, launchMode: String?)
        do {
            identified = try await identify(in: scratch, preselected: preselected, input: input, lockToken: lockToken)
        } catch {
            await helper.removeFailedBuild(scratch)
            await bus.publishWrappBuild(.failed(WrappBuildError(error)))
            throw error
        }
        await helper.removeTempWrapp(scratch)
        let gameInfo = identified.game, launchMode = identified.launchMode

        // ── Build ──────────────────────────────────────────────────────
        let folder = helper.createBuildFolder()
        logger.notice("Working folder: \(folder.path)")
        await bus.publishWrappBuild(.wrappStarted(path: folder))
        do {
            guard let steam = Self.steamData(gameInfo) else {
                throw WrappBuildError.internalError("\(gameInfo.title) has no Steam app data")
            }
            // The game's Steam edition, as the person's answer decides it.
            let slug = gameInfo.id
            let plan = try await Blocking.run {
                try ShippedBundles.plan(forGame: slug, edition: "steam", choices: launchMode.map { ["launch-mode": $0] } ?? [:])
            }
            guard let plan, let launch = plan.launch else {
                throw WrappBuildError.buildRecipeProblem("\(gameInfo.id)'s Steam edition has no stage")
            }
            let composition = Composition(launch: launch)
            await bus.publishWrappBuild(.engineRouted(composition: composition, gameInfo: gameInfo))
            logger.notice("Building \(gameInfo.title) from Steam (app \(steam.appID)), engine \(composition.engineTag)\(launchMode.map { ", launching \($0)" } ?? "")")
            let template = try await helper.template()

            let executor = SteamExecutor(builder: self, game: gameInfo, appID: steam.appID, installDir: steam.installDir, plan: plan,
                                         input: input, releaseLock: { lock.release() })
            let (configuration, emitter) = await runnerConfiguration(game: gameInfo, input: input, executors: ["steam": executor],
                                                               lockToken: lockToken)
            let wrappPath: URL
            do {
                wrappPath = try await PlanRunner(plan: plan, configuration: configuration).build(in: folder)
            } catch let error as StepFailure {
                await emitter.finish()
                throw WrappBuildError(stepFailure: error)
            } catch {
                await emitter.finish()
                throw error
            }
            await emitter.finish()
            try await Blocking.run { try WrappAssembler.layIn(template, into: wrappPath) }

            // What the game is, as the build's events and the legacy settings say it.
            let runsWithoutSteam = !composition.has(.steam)
            let gameExePath = composition.launcher == .scummvm ? "/SharedSupport/game"
                : drivePath(launch.options["steam.exe"] ?? launch.program)
            await bus.publishWrappBuild(.gameExeDetected(path: gameExePath, gameInfo: gameInfo))

            let finalPath = try await helper.completeBuild(
                wrapp: wrappPath, gameInfo: gameInfo, source: .steam,
                gameExePath: composition.launcher == .scummvm ? "" : gameExePath,
                installerDir: composition.launcher == .scummvm ? "" : (gameExePath as NSString).deletingLastPathComponent,
                steamID: runsWithoutSteam ? nil : String(steam.appID), composition: composition,
                steamLaunchMode: launchMode, edition: "steam",
                launch: launch, app: plan.app, input: input
            )
            await helper.removeTempWrapp(folder)
            await helper.launchIfAsked(finalPath, input: input)
            return finalPath
        } catch {
            await helper.removeFailedBuild(folder)
            let buildError = WrappBuildError(error)
            await bus.publishWrappBuild(.failed(buildError))
            throw error
        }
    }

    /// What the runner is given: Second Chance's, with the steam executor
    /// and Wine's steps through the preparer, which a test stands in for.
    private func runnerConfiguration(game: GameInfo, input: WrappBuildInput, executors: [String: any ModuleExecutor],
                                     lockToken: UUID) async -> (RunnerConfiguration, OrderedEmitter) {
        var (configuration, emitter) = await AppRunner.configuration(bus: bus, input: input, game: game, inputs: GivenInputs([:]),
                                                               downloader: DownloadWrappBuilder.standardDownloader(), helper: helper,
                                                               executors: executors)
        configuration.buildToken = lockToken
        if let wine = configuration.executors["wine"] { configuration.executors["wine"] = preparer.wineExecutor(wine) }
        let preparer = preparer
        configuration.moduleStage = { stage, tree in try await preparer.makeStage(stage, in: tree) }
        return (configuration, emitter)
    }

    /// Sign in to Steam in the client stage's tree, list what the account
    /// owns and ask which to build (or check a game named up front is
    /// owned), and the launch mode; then stop Steam, its sign-in saved.
    private func identify(in folder: URL, preselected: GameInfo?, input: WrappBuildInput,
                          lockToken: UUID) async throws -> (game: GameInfo, launchMode: String?) {
        let executor = SteamExecutor(builder: self, game: .unknownGame, appID: 0, installDir: "", plan: BuildPlan(edition: "", stages: []),
                                     input: input, releaseLock: {})
        let (configuration, emitter) = await runnerConfiguration(game: GameInfo.unknownGame, input: input, executors: ["steam": executor],
                                                           lockToken: lockToken)
        let tree: URL
        do {
            tree = try await preparer.prepare(in: folder, runner: configuration)
        } catch {
            await emitter.finish()
            throw error
        }
        await emitter.finish()
        let prefix = WrappLayout(app: tree).prefix
        let clientCache = self.clientCache
        _ = await Blocking.run { clientCache.restore(into: prefix) }
        let client = makeClient(tree)
        let run = SteamRun()
        let quitStop = registerQuitStop(client: client, run: run, prefix: prefix)
        defer { unregisterQuitStop(quitStop) }
        do {
            // Sign in with the shared session when there is one.
            await bus.publishWrappBuild(.progress(.installingGame(substep: SteamStartupStage.starting.message)))
            let restored = try await client.restoreLogin(from: sessionStore)
            if !restored && !input.canSignInToSteam { throw WrappBuildError.steamSignInRequired }
            try await client.start(silent: true)
            run.started()
            run.signedIn = try await signIn(client: client, prefix: prefix, input: input)
            await bus.publishWrappBuild(.instructions(nil))

            await bus.publishWrappBuild(.progress(.installingGame(substep: String(localized: "Checking which games your Steam account owns"))))
            let (owned, ownedGames) = try await ownedGames(client, wanting: preselected)
            logger.notice("The Steam account owns \(ownedGames.count) of the games: \(ownedGames.map(\.id).joined(separator: ", "))")
            await bus.publishWrappBuild(.steamGamesOwned(ownedGames))
            let gameInfo: GameInfo
            if let preselected {
                guard ownedGames.contains(where: { $0.id == preselected.id }) else {
                    throw WrappBuildError.steamGameNotOwned(title: preselected.title)
                }
                gameInfo = preselected
            } else {
                guard !ownedGames.isEmpty else { throw WrappBuildError.steamNoGamesOwned(apps: owned.count) }
                gameInfo = try await input.chooseSteamGame(from: ownedGames)
            }
            await bus.publishWrappBuild(.gameDetected(gameInfo))
            try await input.onGameDetected(gameInfo)
            let launchMode = gameInfo.offersSteamLaunchChoice ? try await input.getSteamLaunchMode(for: gameInfo) : nil
            if run.claimStop() {
                await stopSteam(client, prefix: prefix, signedIn: run.signedIn)
            }
            return (gameInfo, launchMode)
        } catch {
            if run.claimStop() {
                await stopSteam(client, prefix: prefix, signedIn: run.signedIn)
            }
            throw error
        }
    }

    /// The apps the account has licences for, and which of them are the
    /// games. When what's wanted (any of the games, or `preselected`) isn't
    /// among them, the licences are read again for `licenceRecheck` before
    /// that's believed, as Steam writes them after it has signed in, and
    /// nothing in its logs says they're all there.
    private func ownedGames(_ client: SteamClientDriving, wanting preselected: GameInfo?) async throws -> (apps: Set<Int>, games: [GameInfo]) {
        func games(_ apps: Set<Int>) -> [GameInfo] {
            gameInfoProvider.allGames().filter { $0.isOnSteam && $0.steamAppID.map(apps.contains) == true }
        }
        func hasWanted(_ games: [GameInfo]) -> Bool {
            preselected.map { wanted in games.contains { $0.id == wanted.id } } ?? !games.isEmpty
        }
        var apps = try await client.ownedAppIDs(timeout: 120)
        let first = apps.count
        let deadline = AwakeClock.now().addingTimeInterval(licenceRecheck)
        while !hasWanted(games(apps)), AwakeClock.now() < deadline {
            try await Task.sleep(for: installPollInterval)
            apps = try await client.ownedAppIDs(timeout: 120)
        }
        if apps.count != first {
            logger.notice("Steam's licences were still arriving: \(first) app(s) when first read, \(apps.count) now")
        }
        logger.notice("The Steam account has licences for \(apps.count) app(s)")
        return (apps, games(apps))
    }

    // MARK: - For the executor

    /// `STEAM.CLIENT`: Steam's client installed in the tree.
    func installClient(in tree: URL) async throws {
        try await helper.installSteamClient(in: tree)
    }

    func makeClient(_ tree: URL) -> SteamClientDriving { clientMaker(tree) }

    /// Quitting the app stops this build's Steam: it would otherwise keep
    /// running, its window open, from a working folder the quit deletes.
    func registerQuitStop(client: SteamClientDriving, run: SteamRun, prefix: URL) -> UUID {
        RunningSteam.shared.register { [self] in
            if run.claimStop() {
                await stopSteam(client, prefix: prefix, signedIn: run.signedIn, timeout: Self.quitShutdownTimeout)
            }
        }
    }

    func unregisterQuitStop(_ token: UUID) { RunningSteam.shared.unregister(token) }

    /// `STEAM.INSTALL`: Steam started with the game queued, signed in with
    /// the shared session, the install waited for, and `--into` made a link
    /// to the folder Steam put the game in.
    func install(appID: Int, installDir: String, step: PlannedStep, client: SteamClientDriving, run: SteamRun, tree: URL,
                 input: WrappBuildInput) async throws {
        let prefix = WrappLayout(app: tree).prefix
        let clientCache = self.clientCache
        _ = await Blocking.run { clientCache.restore(into: prefix) }
        await bus.publishWrappBuild(.progress(.installingGame(substep: SteamStartupStage.starting.message)))
        let restored = try await client.restoreLogin(from: sessionStore)
        if !restored && !input.canSignInToSteam { throw WrappBuildError.steamSignInRequired }
        try client.queueInstall(appID: appID, installDir: installDir)
        try await client.start(silent: true)
        run.started()
        run.signedIn = try await signIn(client: client, prefix: prefix, input: input)
        await bus.publishWrappBuild(.instructions(nil))
        try await waitForInstall(client: client, appID: appID)
        try linkInstalledGame(step, installDir: installDir, wrappPath: tree)
    }

    func saveClientCache(from prefix: URL) async {
        let clientCache = self.clientCache
        await Blocking.run { clientCache.save(from: prefix) }
    }

    // MARK: - Steps

    /// What Steam needs to install `game`: its app and the folder Steam
    /// puts it in, under `steamapps/common/`.
    private static func steamData(_ game: GameInfo) -> (appID: Int, installDir: String)? {
        guard let appID = game.steamAppID, let installDir = game.steamInstallDir else { return nil }
        return (appID, installDir)
    }

    /// The steam module's `client` stage, as the app's modules plan it.
    nonisolated static func clientStage(in bundle: Bundle = .main) async throws -> PlannedStage {
        guard let resources = bundle.resourceURL else { throw WrappBuildError.templateDamaged("Second Chance has no resources") }
        return try await Blocking.run {
            let modules = try ModuleLoader(root: resources.appendingPathComponent("Modules"), added: AddedModules.folder()).loadAll().get()
            guard let stage = try BuildPlanner.moduleStage("steam", "client", constraint: nil, modules: modules) else {
                throw WrappBuildError.buildRecipeProblem("the steam module has no client stage")
            }
            return stage
        }
    }

    /// A Wine program as a path from the root of C: (`/Nancy Drew/Game.exe`),
    /// as the legacy settings say it.
    private func drivePath(_ program: String) -> String {
        program.hasPrefix("wine:C:") ? String(program.dropFirst("wine:C:".count)) : program
    }

    /// `STEAM.INSTALL --into`: a link to the folder Steam installed the game
    /// in, so every later step, and the launch, name the game where the
    /// bundle says.
    private func linkInstalledGame(_ step: PlannedStep, installDir: String, wrappPath: URL) throws {
        let layout = WrappLayout(app: wrappPath)
        let steamGameDir = layout.prefix.appendingPathComponent(SteamClient.steamDirInPrefix)
            .appendingPathComponent("steamapps/common").appendingPathComponent(installDir)
        guard let into = step.option("into"), let link = layout.location(into, places: helper.places) else {
            throw WrappBuildError.buildRecipeProblem("\(step.origin): STEAM.INSTALL's --into isn't in the app")
        }
        guard FileManager.default.fileExists(atPath: steamGameDir.path) else {
            logger.critical("Steam finished, but there's no \(steamGameDir.path)")
            throw WrappBuildError.gameExecutableNotFound
        }
        guard !FileManager.default.fileExists(atPath: link.path) else {
            throw WrappBuildError.buildRecipeProblem("\(step.origin): \(into) is there already")
        }
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: link.path, withDestinationPath: GameInstallerRunner.relativePath(from: link.deletingLastPathComponent(), to: steamGameDir))
        logger.notice("Steam installed the game in \(steamGameDir.path); \(into) links to it")
    }

    /// What the progress screen says while Steam wants a sign-in.
    static let signInInstructions = "Steam opens in its own window. Sign in there, or scan its QR code with the Steam app on your phone. "
        + "You'll stay signed in for your other Nancy Drew games, until you sign out "
        + "by choosing Sign Out of Steam from the Second Chance menu in the menu bar at the top of the screen."

    /// Wait for Steam to sign in, asking the user when it shows its
    /// sign-in window, and saying meanwhile whether it's updating itself or
    /// connecting (`SteamStartupWatch`). True once signed in.
    ///
    /// A Steam that exits first is started once more: its first start
    /// updates it, and one that crashed part-way through the download sat
    /// for the whole timeout before, then updated and signed in on the next
    /// build. Exiting again fails the build.
    ///
    /// Steam slow or stuck signing in is handled as `SteamStallPolicy`
    /// decides, its notices shown on the progress screen
    /// (`.steamSignInNotice`). Taking up its offer to sign in afresh signs
    /// out of Steam, takes the sign-in out of the prefix, and starts Steam
    /// again to ask for one. A Steam that keeps writing but neither signs in
    /// nor asks within `startTimeout` fails too.
    private func signIn(client: SteamClientDriving, prefix: URL, input: WrappBuildInput) async throws -> Bool {
        var deadline = AwakeClock.now().addingTimeInterval(Self.startTimeout)
        var restarted = false
        var policy = SteamStallPolicy(canOfferFreshSignIn: input.canSignInToSteam)
        var watch = SteamSignInWatch(client: client, exitedChecks: steamExitedChecks, quietLimit: signInQuietLimit)
        // Once Steam asks, coming back to the app brings its window forward.
        var follow: SignInWindowFollow?
        defer { follow?.stop() }
        func startAgain(_ substep: String) async throws {
            await bus.publishWrappBuild(.progress(.installingGame(substep: substep)))
            await client.shutdown(timeout: 30)
            watch.restarted()
            try await client.start(silent: true)
            deadline = AwakeClock.now().addingTimeInterval(Self.startTimeout)
        }
        func carryOut(_ actions: [SteamStallPolicy.Action]) async throws {
            for action in actions {
                switch action {
                case .notice(let notice):
                    await bus.publishWrappBuild(.steamSignInNotice(notice))
                    // As long as someone signing in gets, once it's up to them.
                    if notice == .stuck { deadline = AwakeClock.now().addingTimeInterval(Self.signInTimeout) }
                case .restart:
                    logger.warning("Steam got stuck signing in; starting it again")
                    try await startAgain("Steam got stuck, so it's being started again")
                case .unstickWebHelper:
                    if await client.unstickWebHelper() {
                        watch.webHelperEnded()
                        deadline = AwakeClock.now().addingTimeInterval(Self.startTimeout)
                    }
                case .fail:
                    await logStall(client: client, watch: watch)
                    throw WrappBuildError.steamStoppedResponding
                }
            }
        }
        while AwakeClock.now() < deadline {
            if policy.notice == .stuck, input.takeSteamSignInAfreshRequest() {
                logger.notice("Signing out of Steam and starting it again, as the person asked")
                try await carryOut(policy.signingInAfresh())
                await client.shutdown(timeout: 30)
                do {
                    try sessionStore.signOut()
                } catch {
                    logger.error("Couldn't sign out of Steam: \(error)")
                }
                await Blocking.run { SteamSessionStore.strip(from: prefix) }
                try await startAgain(SteamStartupStage.starting.message)
            }
            // Off the main thread: a check lists the processes (`ps`) and
            // reads Steam's logs, every couple of seconds while it updates.
            let (checked, events) = await Blocking.run { [watch] in
                var watch = watch
                let events = watch.check()
                return (watch, events)
            }
            watch = checked
            for event in events {
                try await carryOut(policy.handle(event))
                switch event {
                case .signedIn:
                    return true
                case .needsSignIn:
                    guard input.canSignInToSteam else { throw WrappBuildError.steamSignInRequired }
                    await bus.publishWrappBuild(.progress(.installingGame(substep: String(localized: "Waiting for you to sign in to Steam"))))
                    // Told to sign in in Steam's window once it's there: this
                    // waits for it to appear (up to a minute) and brings it forward.
                    await client.bringSignInWindowForward()
                    if follow == nil { follow = SignInWindowFollow() }
                    await bus.publishWrappBuild(.instructions(Self.signInInstructions))
                    deadline = AwakeClock.now().addingTimeInterval(Self.signInTimeout)
                case .startup(let stage):
                    await bus.publishWrappBuild(.progress(.installingGame(substep: stage.message)))
                    if let download = stage.download, let text = stage.downloadText {
                        await bus.publishWrappBuild(.stepProgress(StepProgress(
                            fraction: Double(download.doneKB) / Double(download.totalKB), text: text)))
                    }
                case .quiet, .active, .stuck, .stalled, .webHelperCheckDue:
                    break
                case .exited:
                    guard !restarted else {
                        logger.error("Steam exited again before it signed in")
                        throw WrappBuildError.steamExited
                    }
                    logger.warning("Steam exited before it signed in; starting it again")
                    restarted = true
                    watch.restarted()
                    await bus.publishWrappBuild(.progress(.installingGame(substep: SteamStartupStage.starting.message)))
                    try await client.start(silent: true)
                    if !watch.askedForSignIn { deadline = AwakeClock.now().addingTimeInterval(Self.startTimeout) }
                }
            }
            try await Task.sleep(for: signInPollInterval)
        }
        try await carryOut([.notice(nil)])
        if watch.askedForSignIn {
            logger.warning("Nobody signed in to Steam within \(Int(Self.signInTimeout))s")
            throw WrappBuildError.steamSignInTimedOut
        }
        logger.warning("Steam neither signed in nor asked for credentials in time")
        await logStall(client: client, watch: watch)
        throw WrappBuildError.steamStoppedResponding
    }

    /// Where a Steam that never signed in had got to, in the words a wrapp's
    /// report tags it with (`SteamClient.stallTags`), for the log a detailed
    /// report carries.
    private func logStall(client: SteamClientDriving, watch: SteamSignInWatch) async {
        guard let client = client as? SteamClient else { return }
        let stage = watch.askedForSignIn ? "sign-in-asked" : (watch.stage ?? .starting).tag
        let busy = watch.busyLogs()
        let tags = await Blocking.run { client.stallTags(stage: stage, busyLogs: busy) }
        let text = tags.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        logger.error("[Sign-in] Steam never signed in: \(text)")
    }

    /// Wait for Steam to install the game, showing how far its download has
    /// got (`SteamDownloadMeter`). A Steam that exits — missing from
    /// `steamExitedChecks` checks in a row, as for the sign-in — fails the
    /// build: it would otherwise sit out the whole timeout for a Steam that
    /// was gone. A download that stops getting anywhere is told to the
    /// person after `downloadStallNote`, and fails the build after
    /// `downloadStallLimit`, and so is a Steam that lost its connection: a
    /// Mac busy enough, or an internet that drops out, stops an install that
    /// can still finish.
    private func waitForInstall(client: SteamClientDriving, appID: Int) async throws {
        let deadline = AwakeClock.now().addingTimeInterval(Self.installTimeout)
        var lastSubstep = ""
        var missingChecks = 0
        var meter: SteamDownloadMeter?
        var meterUnavailable = false
        var loggedTenth = -1
        var stalled = false
        var offlineSince: Date?
        while AwakeClock.now() < deadline {
            let phase = client.installPhase(appID: appID)
            if !phase.isOffline, let since = offlineSince {
                offlineSince = nil
                logger.notice("[Steam] Back online after \(Int(AwakeClock.now().timeIntervalSince(since)))s; the install carries on")
            }
            switch phase {
            case .installed:
                if client.manifest(appID: appID)?.isFullyInstalled != false {
                    if stalled { await bus.publishWrappBuild(.instructions(nil)) }
                    return
                }
            case .failed(let reason) where reason == "Not enough disk space":
                throw WrappBuildError.notEnoughSpace(needed: nil, available: nil)
            case .failed(let reason) where phase.isOffline:
                let since = offlineSince ?? AwakeClock.now()
                if offlineSince == nil {
                    offlineSince = since
                    logger.warning("[Steam] The install stopped, with Steam offline (\(reason)); waiting for it to reconnect")
                }
                let offline = AwakeClock.now().timeIntervalSince(since)
                if offline >= downloadStallNote, !stalled {
                    stalled = true
                    await bus.publishWrappBuild(.instructions(Self.downloadStalledInstructions))
                } else if offline >= downloadStallLimit, stalled {
                    logger.error("Steam was still offline after \(Int(offline))s (\(reason))")
                    throw WrappBuildError.steamDownloadStalled
                }
            case .failed(let reason):
                throw WrappBuildError.steamInstallFailed(reason: reason)
            case .waiting, .updating:
                break
            }
            let substep = Self.substep(for: phase)
            if substep != lastSubstep {
                lastSubstep = substep
                await bus.publishWrappBuild(.progress(.installingGame(substep: substep)))
            }

            // ── The download's progress ────────────────────────────────
            if case .updating(let name, let total?) = phase, Self.downloadPhases.contains(name), !meterUnavailable {
                if let count = await networkCounter.bytesReceived() {
                    let now = AwakeClock.now()
                    if meter == nil {
                        logger.notice("Steam is downloading \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)); measuring it by Wine's network traffic")
                        meter = SteamDownloadMeter(total: total, now: now)
                    }
                    meter?.add(count, at: now)
                    if let meter {
                        await bus.publishWrappBuild(.stepProgress(StepProgress(fraction: meter.fraction, text: meter.text(now: now))))
                        let tenth = Int(meter.fraction * 10)
                        if tenth > loggedTenth {
                            loggedTenth = tenth
                            logger.notice("[Steam] Downloaded \(meter.text(now: now))")
                        }
                        let quiet = meter.quietFor(now: now)
                        // The person is always told before the build gives
                        // up, even when one check finds it past both.
                        if quiet >= downloadStallNote, !stalled {
                            stalled = true
                            logger.warning("Steam's download has got nowhere for \(Int(quiet))s, at \(meter.text(now: now))")
                            await bus.publishWrappBuild(.instructions(Self.downloadStalledInstructions))
                        } else if quiet >= downloadStallLimit, stalled {
                            logger.error("Steam's download got nowhere for \(Int(quiet))s, at \(meter.text(now: now))")
                            throw WrappBuildError.steamDownloadStalled
                        } else if quiet < downloadStallNote, stalled {
                            stalled = false
                            logger.notice("Steam's download is moving again")
                            await bus.publishWrappBuild(.instructions(nil))
                        }
                    }
                } else {
                    // Phases only, as before there was a meter.
                    meterUnavailable = true
                    logger.warning("Can't read Wine's network traffic, so the download's progress won't show")
                }
            } else if phase.isOffline {
                // Measured afresh once it carries on.
                meter = nil
            } else if meter != nil || stalled {
                // Past the download: checking and committing it are the
                // disk's work, with nothing to measure.
                meter = nil
                if stalled {
                    stalled = false
                    await bus.publishWrappBuild(.instructions(nil))
                }
            }

            missingChecks = await Blocking.run { client.isRunning() } ? 0 : missingChecks + 1
            if missingChecks >= steamExitedChecks {
                logger.error("Steam exited while installing the game (\(substep))")
                throw WrappBuildError.steamExitedWhileInstalling
            }
            try await Task.sleep(for: installPollInterval)
        }
        throw WrappBuildError.steamInstallFailed(reason: "it was still going after \(Int(Self.installTimeout / 3600)) hours")
    }

    /// Steam's phases in which it is downloading.
    private static let downloadPhases: Set<String> = ["Downloading", "Staging"]

    /// What the progress screen says while Steam's download is stuck.
    static let downloadStalledInstructions = "Steam hasn't downloaded anything for a while. Check that this Mac is connected to the internet. "
        + "The download carries on by itself once it can."

    /// What the progress line says during an install: Steam's phase. How far
    /// the download has got goes beside it (`stepProgress`).
    static func substep(for phase: SteamLogs.InstallPhase) -> String {
        switch phase {
        case .waiting:
            return "Waiting for Steam to start the download"
        case .updating(let name, let total):
            let size = total.map { " " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
            switch name {
            case "Downloading", "Staging": return "Downloading\(size) through Steam"
            case "Verifying Staged", "Verifying Install": return "Checking the download"
            case "Committing": return "Finishing the install"
            default: return "Preparing the download"
            }
        case .installed:
            return "Installed"
        case .failed where phase.isOffline:
            return "Waiting for Steam to reconnect"
        case .failed(let reason):
            return "Install failed: \(reason)"
        }
    }

    /// Stop Steam, save a signed-in session to the shared store, then take
    /// the sign-in out of the wrapp: it would otherwise ship inside the app,
    /// and anyone given a copy could use the account. `keepSignIn` leaves it
    /// in for Steam to start again with, as the build itself does.
    func stopSteam(_ client: SteamClientDriving, prefix: URL, signedIn: Bool, keepSignIn: Bool = false,
                   timeout: TimeInterval = 90) async {
        await client.shutdown(timeout: timeout)
        // Off the main thread: the store is copied under its lock, which
        // another app or build may be holding.
        let sessionStore = sessionStore
        do {
            let result = try await Blocking.run { try client.saveLogin(to: sessionStore, signedIn: signedIn) }
            logger.notice("Steam session: \(String(describing: result))")
        } catch {
            logger.warning("Couldn't save the Steam session: \(error.localizedDescription)")
        }
        if !keepSignIn { await Blocking.run { SteamSessionStore.strip(from: prefix) } }
    }

    /// `STEAM.REMOVE`: each link `STEAM.INSTALL` made replaced by the game
    /// itself, moved out of Steam's library, then the Steam client and the
    /// settings its client stage gave its programs taken out of the wrapp.
    func removeSteam(from wrappPath: URL, keeping plan: BuildPlan) async throws {
        let layout = WrappLayout(app: wrappPath)
        let files = FileManager.default
        for install in plan.bundleSteps where install.module == "steam" && install.instruction == "INSTALL" {
            guard let into = install.option("into"), let link = layout.location(into, places: helper.places),
                  let target = try? files.destinationOfSymbolicLink(atPath: link.path) else { continue }
            let gameDir = link.deletingLastPathComponent().appendingPathComponent(target).standardizedFileURL
            try files.removeItem(at: link)
            try files.moveItem(at: gameDir, to: link)
            logger.notice("Moved the game out of Steam's library to \(into)")
        }
        for path in [SteamClient.steamDirInPrefix, "drive_c/Program Files (x86)/Common Files/Steam"] {
            let url = layout.prefix.appendingPathComponent(path)
            if files.fileExists(atPath: url.path) {
                try files.removeItem(at: url)
            }
        }
        // Each setting the client stage made, removed as WINE.REGISTRY --remove would.
        for step in try await Self.clientStage().steps where step.module == "wine" && step.instruction == "REGISTRY" && step.has("set") {
            guard let target = step.arguments.first else { continue }
            try await preparer.run(PlannedStep(instruction: "REGISTRY", module: "wine", options: ["remove": [""]], arguments: [target],
                                               name: nil, origin: "STEAM.REMOVE, undoing \(step.origin)"), in: wrappPath)
        }
        logger.notice("Removed the Steam client from the wrapp")
    }
}
