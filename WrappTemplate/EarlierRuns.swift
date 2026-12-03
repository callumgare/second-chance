//
//  EarlierRuns.swift
//  WrappTemplate
//
//  This run's marker, and what earlier runs' markers say (`RunMarker`): a
//  run that left one behind ended without the wrapp's own say, and one
//  killed in this boot (Force Quit, or macOS) is reported now, as a crash of
//  the previous run is: its log, and the bundle captured if the game had
//  frozen. docs/failure-reports.md#a-run-that-was-killed

import Foundation
import Logging
import SecondChanceKit
import SecondChanceReporting

@MainActor enum EarlierRuns {
    /// Where a program's run markers are: beside its launch logs.
    static func directory(logs: URL) -> URL {
        logs.appendingPathComponent("runs", isDirectory: true)
    }

    /// Judge the markers earlier runs left in `directory`, log what each
    /// was, and remove them; report, once the app can ask, those killed in
    /// this boot. Then start this run's own.
    static func start(in directory: URL, config: GameConfig, log: URL?) -> RunMarkerFile {
        var killed: [RunMarker] = []
        for (url, marker) in RunMarkerFile.leftovers(in: directory) {
            let began = marker.started.formatted(date: .abbreviated, time: .standard)
            let run = "The run of \(began) (pid \(marker.pid))"
            switch marker.verdict() {
            case .running:
                mainLogger.notice("[Earlier runs] \(run) is still running: another copy of the game")
                continue
            case .earlierBoot:
                mainLogger.notice("[Earlier runs] \(run) didn't close: the Mac restarted, shut down or lost power while it ran, so it isn't reported")
            case .couldNotReport:
                mainLogger.notice("[Earlier runs] \(run) was ended from outside while \(marker.state.rawValue), with failure reports off in that run")
            case .alreadyReported:
                mainLogger.notice("[Earlier runs] \(run) was ended from outside while \(marker.state.rawValue), after its failure was reported")
            case .crashed(let crashReport):
                mainLogger.notice("[Earlier runs] \(run) crashed (\(crashReport.path)): the crash report has it")
            case .killed:
                let frozen = marker.frozenSince.map { ", frozen since \($0.formatted(date: .omitted, time: .standard))" } ?? ""
                mainLogger.error("[Earlier runs] \(run) was ended from outside (Force Quit, or macOS) while \(marker.state.rawValue)\(frozen): reporting it")
                killed.append(marker)
            }
            RunMarkerFile.remove(url)
        }
        if !killed.isEmpty {
            // Once the app is up to ask, as a crash of the previous run is.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    for marker in killed { report(marker, gameTitle: config.gameTitle) }
                }
            }
        }
        return RunMarkerFile(RunMarker(game: config.gameSlug, engine: config.composition.engineTag, source: config.gameSource,
                                       log: log?.path, canReport: FailureReporter.isEnabled),
                             in: directory)
    }

    /// The report of a run that was killed.
    static func report(_ marker: RunMarker, gameTitle: String) {
        let frozen = marker.state == .frozen
        // Gone, if ten bundles have been captured since.
        let diagnostics = marker.diagnostics.map(URL.init(fileURLWithPath:))
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        var tags = ["previous_run": "killed", "run_state": marker.state.rawValue]
        if frozen { tags["freeze_report"] = "killed" }
        if let controllers = marker.controllers { tags["controllers"] = controllers }
        var summary = """
            The run of \(marker.started.formatted(date: .abbreviated, time: .standard)) (pid \(marker.pid)) was ended from outside \
            while \(marker.state.rawValue): Force Quit, or macOS.
            """
        if let since = marker.frozenSince {
            summary += "\nThe game had frozen at \(since.formatted(date: .omitted, time: .standard))."
        }
        if let diagnostics { summary += "\nDiagnostics: \(diagnostics.path)" }
        var report = FailureReport(
            what: marker.state == .starting ? "Starting the game" : "Playing the game",
            kind: frozen ? "frozen" : "killed",
            stage: marker.state == .starting ? "Starting the game" : "Playing",
            game: marker.game, source: marker.source, engine: marker.engine, tags: tags, summary: summary,
            diagnostics: diagnostics.map { url in { @Sendable in url } })
        report.earlierRunLog = marker.log.map(URL.init(fileURLWithPath:))
        let title = frozen
            ? String(localized: "\(gameTitle) stopped responding last time, and was closed")
            : String(localized: "\(gameTitle) was closed suddenly last time")
        FailureReporter.reportEarlierRun(report, title: title, diagnostics: diagnostics)
    }
}
