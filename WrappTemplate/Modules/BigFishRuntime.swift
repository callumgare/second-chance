//
//  BigFishRuntime.swift
//  WrappTemplate
//
//  The Big Fish module in the wrapp: a game Big Fish sold, started the way
//  Big Fish's own Play does, through its DRM service, in the wrapp's Wine.

import Foundation
import GameCatalog
import Logging
import SecondChanceKit

/// Big Fish's programs, starting a game they sold in the wrapp's Wine: the
/// launcher for a wrapp built from a Big Fish Games purchase
/// (docs/big-fish.md).
final class BigFishRuntime: GameStarting {
    nonisolated static let id = ModuleID.bigFish

    /// What Big Fish's Game Manager opens a game's `.bfg` files with.
    nonisolated static let processExe = #"C:\Program Files (x86)\bfgclient\bfgprocess.exe"#

    private let config: GameConfig
    /// A trial started through the Game Manager, watched for its DRM ending
    /// without starting the game (`whileWaitingForGame`).
    private var trial: TrialWatch?
    private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.GameLauncher")
    private nonisolated let outputLogger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.Wine")

    required init(config: GameConfig) {
        self.config = config
    }

    // Big Fish's copy protection makes the game slow to start.
    func firstStage(gameTitle: String) -> LoadingStage? { .bigFishStartingGame(title: gameTitle) }

    // MARK: - Starting the game

    /// As Big Fish's own Play shortcut does: bfgprocess hands the game's
    /// `.bfg` to Big Fish's DRM service, which runs its launcher, which runs
    /// the game. The game is still found, and watched, by its exe.
    nonisolated static func launchInfo(_ config: GameConfig) -> GameLaunchInfo {
        let game = WineRuntime.launchInfo(config)
        guard let launchFile = config.bigFishLaunchFile else { return game }
        let command = WineCommand.program(processExe, ["C:" + launchFile.replacingOccurrences(of: "/", with: "\\")])
        return GameLaunchInfo(
            executable: command.executable(in: config.wine).path,
            arguments: command.processArguments,
            workingDirectory: game.workingDirectory,
            gameExeName: game.gameExeName,
            gameExePath: game.gameExePath,
            wineCommand: command
        )
    }

    /// What every Wine program of an owned game's session runs with
    /// (`GameConfig.wineSessionVariables`): the game's in-process helpers,
    /// and the Game Manager's windows hidden, as Big Fish's launcher opens it
    /// as the game ends (never seen, as its file to show it is never made).
    /// Not just what `bfgprocess` is given: it hands the game to Big Fish's
    /// DRM service, which starts it with the environment `services.exe`
    /// passes on, the one the session's first program started with, and
    /// with no output of the wrapp's for its helpers' reports.
    /// Nothing for a trial, which `startTrial` starts with them itself, or a
    /// game that isn't Big Fish's.
    nonisolated static func sessionVariables(_ config: GameConfig) -> [String: String] {
        guard config.bigFishLaunchFile != nil, !config.bigFishTrial,
              let gameExe = WineRuntime.launchInfo(config).gameExePath else { return [:] }
        // The catalog says what the game draws with: Armadillo hides its .exe's imports.
        var variables = Wine.inProcessHelperVariables(gameExe: URL(fileURLWithPath: gameExe),
                                                      game: GameInfoProvider.shared.gameInfo(for: config.gameSlug),
                                                      launch: config.launch)
        let neverShown = FileManager.default.temporaryDirectory.appendingPathComponent("second-chance-never-shown")
        variables.merge(Wine.hiddenWindowsVariables(exe: "bfgclient.exe", showFile: neverShown)) { game, _ in game }
        // The service starts the game with no output of the wrapp's, so its
        // helpers' reports come through a file (`WineRuntime.prepare`).
        variables[HelperReportFile.variable] = HelperReportFile.url().path
        // Big Fish's game service waits ~60 s for the launcher, which Rosetta
        // and a busy Mac can make slower: its clock is held back while the DRM runs.
        variables.merge(BigFishLaunchClock.variables(gameExe: URL(fileURLWithPath: gameExe))) { _, clock in clock }
        return variables
    }

    var findsGame: GameDiscovery { .wineProgramStartedElsewhere }

    // Big Fish's games run under Armadillo as two processes of the same exe;
    // the window is the second's.
    var windowMayBeAnotherProcess: Bool { true }

    func startGame(_ launch: LaunchContext) async -> LaunchResult {
        if config.bigFishTrial { return await startTrial(launch) }
        let launchInfo = Self.launchInfo(config)
        guard let command = launchInfo.wineCommand, launchInfo.gameExePath != nil else {
            logger.critical("ERROR: no game program to run for a Big Fish game")
            return .failed
        }
        logger.notice("Launching game through Big Fish: \(launchInfo.executable) with arguments: \(launchInfo.arguments.joined(separator: " "))")
        let watchers = launch.watchers
        let diagnostics = launch.modules.module(WineRuntime.self)?.diagnostics
        // The helpers' variables are the session's (`sessionVariables`).
        do {
            _ = try config.wine.start(command,
                                      output: .log(outputLogger, onLine: { line in
                                          diagnostics?.observe(line: line)
                                          watchers.observe(line: line)
                                      }))
        } catch {
            logger.critical("ERROR: Failed to launch game: \(error)")
            return .failed
        }
        diagnostics?.wineLaunched()
        // bfgprocess hands the launch on and exits within seconds.
        return LaunchResult(process: nil, gamePid: 0, gameExeName: launchInfo.gameExeName)
    }

    /// Start a Big Fish free trial: through the Game Manager's Play Now, as
    /// launching its `.bfg` file only opens the Game Manager for a trial. Only
    /// the integration tests build trials (docs/big-fish.md).
    private func startTrial(_ launch: LaunchContext) async -> LaunchResult {
        let launchInfo = WineRuntime.launchInfo(config)
        guard let sku = config.bigFishSKU.flatMap(BigFishSKU.init) else {
            logger.critical("ERROR: no Big Fish SKU for a Big Fish trial")
            return .failed
        }
        // The game is the Game Manager's child, so it has the Game Manager's
        // environment and output: the helpers are armed through them.
        let watchers = launch.watchers
        let wine = launch.modules.module(WineRuntime.self)
        let diagnostics = wine?.diagnostics
        let manager = BigFishGameManager(wrappPath: config.appPath, prefixDir: config.winePrefix,
                                         gameExe: launchInfo.gameExePath.map(URL.init(fileURLWithPath:)),
                                         game: GameInfoProvider.shared.gameInfo(for: config.gameSlug),
                                         launch: config.launch, engineHas: config.wineEngineHas,
                                         onOutputLine: { line in
                                             diagnostics?.observe(line: line)
                                             watchers.observe(line: line)
                                             wine?.followFullScreenRequest(in: line)
                                         })
        do {
            try await manager.start(timeout: 600)
            try await manager.play(sku)
        } catch {
            logger.critical("ERROR: Couldn't have the Game Manager start the trial: \(error)")
            return .failed
        }
        diagnostics?.wineLaunched()
        trial = TrialWatch(manager: manager, sku: sku)
        return LaunchResult(process: nil, gamePid: 0, gameExeName: launchInfo.gameExeName)
    }

    /// How long neither Big Fish's launcher nor its activator may run, once
    /// one has, before the game counts as not started: between them they
    /// leave gaps of a few seconds.
    nonisolated static let trialDRMGoneFor: TimeInterval = 20

    /// A trial whose DRM is watched, and why its game won't start, once that
    /// is known.
    private final class TrialWatch {
        let manager: BigFishGameManager
        let sku: BigFishSKU
        var gaveUp: String?

        init(manager: BigFishGameManager, sku: BigFishSKU) {
            self.manager = manager
            self.sku = sku
        }
    }

    /// For a trial: when Big Fish's DRM (its activator and the game's
    /// launcher) has run and ended without starting the game, the launch has
    /// failed, and the wait ends rather than lasting for ever, as the Game
    /// Manager stays open. It isn't started again: a launch that fails has a
    /// cause to find (until 2026-12 it was, twice, for Wine 10's WMI
    /// deadlock, docs/wine.md#wmi-deadlock, which Wine 11.22 fixes).
    func whileWaitingForGame(_ launch: LaunchContext) -> (() -> Void)? {
        guard let trial else { return nil }
        var watched = ["gmactivator.exe"]
        if let launcher = trial.manager.installedGame(trial.sku)?.launcher { watched.append(launcher.lowercased()) }
        var drmRan = false
        var goneSince: Date?
        var lastCheck = Date.distantPast
        return { [logger] in
            guard trial.gaveUp == nil, Date().timeIntervalSince(lastCheck) >= 2,
                  let processes = ProcessList.recent(maxAge: .seconds(2)) else { return }
            lastCheck = Date()
            // This prefix's only: another wrapp's or a build's DRM, in the
            // same account, says nothing of this launch.
            let server = trial.manager.wine.server
            if processes.wine.contains(where: { watched.contains($0.name.lowercased()) && !server.isElsewhere($0.pid) }) {
                drmRan = true
                goneSince = nil
                return
            }
            guard drmRan else { return }
            let since = goneSince ?? Date()
            goneSince = since
            guard Date().timeIntervalSince(since) >= Self.trialDRMGoneFor else { return }
            logger.error("[Game Launch] Big Fish's DRM ended without starting the game")
            trial.gaveUp = "Big Fish's DRM ended without starting the game"
            Self.logWhyNot(trial, logger: logger)
        }
    }

    /// What the Game Manager says of a trial that didn't start: the end of
    /// its own log, and the game's state and last error on its page, for the
    /// cause of a launch that failed with nothing of Wine's in the log.
    private static func logWhyNot(_ trial: TrialWatch, logger: Logger) {
        let lines = trial.manager.recentLog(lines: 30)
        logger.error("[Game Launch] The Game Manager's log ends:\n\(lines.isEmpty ? "(empty)" : lines.joined(separator: "\n"))")
        Task {
            do {
                let status = try await trial.manager.status(of: trial.sku)
                logger.error("[Game Launch] The Game Manager's page has the game as \(status.map { String(describing: $0) } ?? "missing")")
            } catch {
                logger.error("[Game Launch] Couldn't read the game's state from the Game Manager's page: \(error)")
            }
        }
    }

    /// While Big Fish's DRM service starts the game there's nothing of ours to
    /// watch: the wait ends when bfgprocess and the service have both gone,
    /// three checks in a row, without the game appearing; for a trial, when
    /// its DRM has ended without starting the game.
    func abandonWaitingIf() -> ((Set<ProcessList.Entry>) -> String?)? {
        let trial = trial
        let server = config.wine.server
        let prefix = config.winePrefix
        var missing = 0
        return { [logger] processes in
            if let gaveUp = trial?.gaveUp { return gaveUp }
            // This prefix's: another Big Fish wrapp's service isn't this launch's.
            let running = processes.contains {
                ["bfgprocess.exe", "bfggameservices.exe"].contains($0.name.lowercased()) && !server.isElsewhere($0.pid)
            }
            missing = running ? 0 : missing + 1
            guard missing >= 3 else { return nil }
            let reason = "Big Fish's launcher has exited without starting the game"
            if let trial {
                // The Game Manager's account, as for a trial whose DRM ended.
                trial.gaveUp = reason
                Self.logWhyNot(trial, logger: logger)
            } else {
                // An owned game's launch ran Big Fish's service alone, which
                // logs to the Game Manager's log: its only account of why.
                let lines = BigFishGameManager.recentLog(inPrefix: prefix, lines: 30)
                logger.error("[Game Launch] The Game Manager's log ends:\n\(lines.isEmpty ? "(empty)" : lines.joined(separator: "\n"))")
            }
            return reason
        }
    }

    func launchShell() {
        launchWineShell(config)
    }
}
