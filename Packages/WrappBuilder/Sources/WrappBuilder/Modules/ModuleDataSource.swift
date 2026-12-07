//
//  ModuleDataSource.swift
//  WrappBuilder
//
//  Swift generated from modules' data, for code that can't read YAML.

import Foundation

/// The parts of modules' data the wrapp needs at launch, as Swift: the
/// wrapp reads no YAML (only the builder does), so `sc generate` writes
/// these, and a test fails when one isn't what the data makes.
public nonisolated enum ModuleDataSource {
    /// A line pattern and why it's routine.
    struct RoutineError: Decodable {
        let pattern: String
        let why: String
    }

    /// Where the routine errors' Swift lives, from the repo's root.
    public static let routineErrorsPath = "Packages/SecondChanceKit/Sources/SecondChanceKit/Wine/GameQuitCheck+RoutineErrors.swift"

    /// `GameQuitCheck`'s routine errors: the wine module's, the steam
    /// module's for a game launched through Steam, and the big-fish module's
    /// for one started by Big Fish's Game Manager.
    public static func routineErrorsSource(modules loader: ModuleLoader) throws -> String {
        func errors(_ module: String) throws -> [RoutineError] {
            guard let folder = loader.module(module) else {
                throw ModuleReleases.RecordError(description: "the \(module) module is missing or has problems")
            }
            return try ModuleLoader.table("routine-errors.yaml", of: folder, as: [RoutineError].self)
        }
        func list(_ name: String, _ errors: [RoutineError], doc: String) -> [String] {
            ["    /// \(doc)", "    static let \(name) = ["]
                + errors.flatMap { error in
                    wrapped(error.why, width: 70).map { "        // \($0)" } + ["        \(literal(error.pattern)),"]
                }
                + ["    ]"]
        }
        var lines = [
            "//",
            "//  GameQuitCheck+RoutineErrors.swift",
            "//  Shared",
            "//",
            "//  Generated from Modules/wine/routine-errors.yaml,",
            "//  Modules/steam/routine-errors.yaml and Modules/big-fish/routine-errors.yaml",
            "//  by `sc generate`. Don't edit it: change the modules' data and run",
            "//  that again. A test fails when this file isn't what the data makes.",
            "",
            "nonisolated extension GameQuitCheck {",
        ]
        lines += list("routineErrors", try errors("wine"),
                      doc: "Wine's err: lines that say nothing is wrong (the wine module's).")
        lines.append("")
        lines += list("routineSteamErrors", try errors("steam"),
                      doc: "What Steam logs as it starts, as well, for a game launched through it (the steam module's).")
        lines.append("")
        lines += list("routineBigFishErrors", try errors("big-fish"),
                      doc: "What Big Fish's Game Manager logs, as well, for a game it starts (the big-fish module's).")
        lines += ["}", ""]
        return lines.joined(separator: "\n")
    }

    /// Where the clean-exit log's Swift lives, from the repo's root.
    public static let cleanExitLogPath = "Packages/SecondChanceKit/Sources/SecondChanceKit/HerEngineLog+Data.swift"

    struct CleanExitLog: Decodable {
        let file: String
        let marker: String
        let settingsFile: String
        let settingsLoading: String
        let settingsFailed: String
    }

    /// `HerEngineLog`'s file and clean-exit line: the nancy-drew module's.
    public static func cleanExitLogSource(modules loader: ModuleLoader) throws -> String {
        guard let module = loader.module("nancy-drew") else {
            throw ModuleReleases.RecordError(description: "the nancy-drew module is missing or has problems")
        }
        let log = try ModuleLoader.table("clean-exit-log.yaml", of: module, as: CleanExitLog.self)
        return [
            "//",
            "//  HerEngineLog+Data.swift",
            "//  Shared",
            "//",
            "//  Generated from Modules/nancy-drew/clean-exit-log.yaml by `sc generate`.",
            "//  Don't edit it: change the module's data and run that again. A test",
            "//  fails when this file isn't what the data makes.",
            "",
            "nonisolated extension HerEngineLog {",
            "    /// The log's name, in the game's folder in Documents.",
            "    static let fileName = \(literal(log.file))",
            "    /// What its last line ends with once the game has finished its cleanup.",
            "    static let cleanExitLine = \(literal(log.marker))",
            "    /// The game's settings file beside it, loaded at every start.",
            "    static let settingsFileName = \(literal(log.settingsFile))",
            "    /// The line the log starts loading the settings file on.",
            "    static let settingsLoadingLine = \(literal(log.settingsLoading))",
            "    /// How the line after it starts when the game couldn't read it.",
            "    static let settingsFailedLine = \(literal(log.settingsFailed))",
            "}",
            "",
        ].joined(separator: "\n")
    }

    /// Every generated file, by its path from the repo's root.
    public static func generatedFiles(modules loader: ModuleLoader) throws -> [(path: String, source: String)] {
        [
            (routineErrorsPath, try routineErrorsSource(modules: loader)),
            (cleanExitLogPath, try cleanExitLogSource(modules: loader)),
            (saveWarningPath, try saveWarningSource(modules: loader)),
        ]
    }

    /// Where the save warning's Swift lives, from the repo's root.
    public static let saveWarningPath = "Packages/WrappKit/Sources/WrappModules/ModuleID+SaveWarning.swift"

    /// The modules whose programs get the save warning: each module's
    /// `runtime: { save-warning }`.
    public static func saveWarningSource(modules loader: ModuleLoader) throws -> String {
        let warned = try loader.loadAll().get().filter { $0.manifest.runtime?.saveWarning == true }.map(\.manifest.id).sorted()
        return ([
            "//",
            "//  ModuleID+SaveWarning.swift",
            "//  WrappModules",
            "//",
            "//  Generated from each module's `runtime: { save-warning }` by",
            "//  `sc generate`. Don't edit it: change the modules' module.yaml and run",
            "//  that again. A test fails when this file isn't what the data makes.",
            "",
            "nonisolated extension ModuleID {",
            "    /// The modules whose programs get the save warning before they start.",
            "    static let showingSaveWarning: Set<ModuleID> = [\(warned.map(literal).joined(separator: ", "))]",
            "",
            "    /// Whether a program this module runs gets the save warning before it",
            "    /// starts, as its module.yaml says.",
            "    public var showsSaveWarning: Bool { Self.showingSaveWarning.contains(self) }",
            "}",
            "",
        ]).joined(separator: "\n")
    }

    /// `text`'s words in lines of at most `width` characters.
    static func wrapped(_ text: String, width: Int) -> [String] {
        var lines: [String] = []
        var line = ""
        for word in text.split(whereSeparator: \.isWhitespace) {
            if !line.isEmpty, line.count + 1 + word.count > width {
                lines.append(line)
                line = ""
            }
            line += (line.isEmpty ? "" : " ") + word
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    static func literal(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
