//
//  ScummVMRuntime.swift
//  WrappTemplate
//
//  The ScummVM module in the wrapp: the game is ScummVM's own process,
//  reading the game's data folder.

import Foundation
import Logging
import SecondChanceKit

/// ScummVM, which runs a game from its data, with no Wine.
final class ScummVMRuntime: GameStarting {
    nonisolated static let id = ModuleID.scummvm

    private let config: GameConfig
    private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.GameLauncher")
    /// What ScummVM prints: a category of its own.
    private nonisolated let outputLogger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.ScummVM")

    required init(config: GameConfig) {
        self.config = config
    }

    /// What loads the in-process helpers into scummvm and arms them, made
    /// once a launch. Wine games get them through winemac.so; scummvm is an
    /// ordinary binary (ad-hoc signed, no hardened runtime), so dyld inserts
    /// the dylib. Two are for it, and the rest stay unarmed, since their
    /// variables aren't set:
    ///
    /// - ScummVM asks macOS for its voices as it starts, speech on or off,
    ///   and a Mac whose background scheduler has deadlocked never answers.
    ///   While the player has speech off, scummvm_speech.m answers for it.
    /// - When WrappPuppeteer started the wrapp, puppet control, so it can
    ///   capture and click the game without any permission.
    ///
    /// See docs/wine-in-process-helpers.md.
    private lazy var helperVariables: [String: String] = {
        var arming: [String: String] = [:]
        if !speechIsOn { arming["SCUMMVM_NO_SPEECH_EXE"] = "scummvm" }
        if Wine.puppetDirectory() != nil { arming["PUPPET_CONTROL_EXE"] = "scummvm" }
        guard !arming.isEmpty else { return [:] }
        let dylib = config.appPath.appendingPathComponent("Contents/Frameworks/in_process_helpers.dylib").path
        // dyld kills a process whose inserted dylib is missing, so a wrapp
        // built without it runs the game without the helpers instead.
        guard FileManager.default.fileExists(atPath: dylib) else {
            logger.error("[Helpers] The in-process helpers can't be loaded into scummvm: \(dylib) is missing")
            return [:]
        }
        return arming.merging(["DYLD_INSERT_LIBRARIES": dylib]) { $1 }
    }()

    /// Whether the player has turned ScummVM's text-to-speech on. No settings
    /// file yet is a first launch, with speech off.
    private var speechIsOn: Bool {
        let file = config.scummvmConfigPath
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        do {
            return ScummVMSettings.speechIsOn(in: try String(contentsOf: file, encoding: .utf8))
        } catch {
            logger.warning("[ScummVM] Couldn't read its settings to see whether speech is on, so it's left as it is: \(error)")
            return true
        }
    }

    func armWatchers(_ watchers: LaunchWatchers, gameExe: URL?) {
        let variables = helperVariables
        guard !variables.isEmpty else { return }
        watchers.helperReport = InProcessHelperReport(armingVariables: variables, logger: logger)
    }

    nonisolated static func launchInfo(_ config: GameConfig) -> GameLaunchInfo {
        let layout = WrappLayout(app: config.appPath)
        let scummvmIni = layout.resources.appendingPathComponent("scummvm.ini").path
        // The game's data: where its launch says, in the app; for a wrapp
        // built before launches were recorded, in its prefix, whose copy the
        // wrapp may be running from.
        let dataDir = config.launchRecorded
            ? (layout.location(config.launch.program, places: .shipped)?.path ?? config.launch.path)
            : WrappLayout.onDriveC(config.gameInstallerDir, in: config.wine.driveC).path
        // The game its launch names (`nancy:nancy7`), or for an older wrapp,
        // whichever ScummVM detects in the folder.
        let game = config.launch.arguments.first ?? "--auto-detect"
        let arguments = [
            "-f",                                            // Fullscreen
            "--config=\(config.scummvmConfigPath.path)",     // User config file location
            "--initial-cfg=\(scummvmIni)",                   // Configuration template to copy into configPath if there's no existing config
            "--path=\(dataDir)",                             // Game files location
            "--savepath=\(config.appSupportPath.path)",      // Save files location
        ] + debugArguments(logFolder: config.appSupportPath) + [
            game,                                            // The game to start
        ]
        return GameLaunchInfo(
            executable: layout.scummvm.path,
            arguments: arguments,
            workingDirectory: nil,
            gameExeName: nil,  // ScummVM doesn't have a separate game exe
            gameExePath: nil
        )
    }

    /// `SECOND_CHANCE_SCUMMVM_DEBUG=<channels>` (`Scene`, `Scene,ActionRecord`):
    /// the engine's debug channels written to `scummvm-debug.log` beside the
    /// saves, where a test reads which scene the game loaded
    /// (docs/testing.md#tests-and-tiers). Off unless set; a player never sets it.
    nonisolated static func debugArguments(logFolder: URL,
                                           environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        guard let channels = environment[debugVariable], !channels.isEmpty, channels != "0" else { return [] }
        return ["--debuglevel=1", "--debugflags=\(channels)",
                "--logfile=\(logFolder.appendingPathComponent(debugLogName).path)"]
    }

    nonisolated static let debugVariable = "SECOND_CHANCE_SCUMMVM_DEBUG"
    /// The log `SECOND_CHANCE_SCUMMVM_DEBUG` writes, in the saves store.
    nonisolated static let debugLogName = "scummvm-debug.log"

    var findsGame: GameDiscovery { .ownProcess }

    func startGame(_ launch: LaunchContext) async -> LaunchResult {
        let launchInfo = Self.launchInfo(config)

        logger.notice("ScummVM binary: \(launchInfo.executable)")
        logger.notice("Launching ScummVM with arguments:")
        for arg in launchInfo.arguments {
            logger.notice("  \(arg)")
        }

        // Print full command with proper quoting
        let fullCommand = launchInfo.formatLaunchCommand()
        logger.notice("Full command: \(fullCommand)")

        // Execute ScummVM with output captured line-by-line through the
        // logger (terminal users still see it via stderr when isatty, and it
        // now also reaches the log window and the export).
        let task = TaggedProcess(logger: outputLogger)
        task.executableURL = URL(fileURLWithPath: launchInfo.executable)
        task.arguments = launchInfo.arguments
        let helperVariables = helperVariables
        if !helperVariables.isEmpty {
            task.environment = ProcessInfo.processInfo.environment.merging(helperVariables) { $1 }
        }
        let helperReport = launch.watchers.helperReport
        let activity = launch.watchers.activity
        task.onLine = { line in
            helperReport?.observe(line: line)
            activity?.noteOutput()
        }

        do {
            try task.run()
            logger.notice("[ScummVM] Game process started with PID \(task.processIdentifier)")
            return LaunchResult(process: task.process, gamePid: task.processIdentifier, gameExeName: nil)
        } catch {
            logger.critical("ERROR: Failed to launch ScummVM: \(error.localizedDescription)")
            return .failed
        }
    }

    func launchShell() {
        launchScummvmShell(config)
    }
}
