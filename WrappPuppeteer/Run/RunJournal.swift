//
//  RunJournal.swift
//  WrappPuppeteer
//
//  What happened during a run, gathered as it goes, for its result
//  (`ProgramTestResult`, written to `--result-file`).

import Foundation
import Logging
import PuppeteerCore
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.RunJournal")

/// Each stage of the scenario reached or not, warnings, the captures logged.
final class RunJournal {
    private var program: String?
    private var test: String?
    private var scenario: String?
    private var stages: [ProgramTestResult.Stage] = []
    private var warnings: [String] = []
    private var captures: [String] = []
    private var failedStage: String?
    private var failedHandler: String?
    private var lastScene: String?

    func identify(program: String, test: String?, scenario: String) {
        self.program = program
        self.test = test
        self.scenario = scenario
    }

    func stageStarted(_ id: String) {
        stages.append(ProgramTestResult.Stage(id: id, reached: false, seconds: 0))
    }

    func stageEnded(_ id: String, reached: Bool, seconds: Double) {
        guard let index = stages.lastIndex(where: { $0.id == id }) else { return }
        stages[index] = ProgramTestResult.Stage(id: id, reached: reached, seconds: (seconds * 10).rounded() / 10)
        if !reached, failedStage == nil { failedStage = id }
    }

    func failed(inHandler handler: String) {
        if failedHandler == nil { failedHandler = handler }
    }

    func warned(_ text: String) { warnings.append(text) }
    func captured(_ path: String) { captures.append(path) }

    /// A scene the program said it loaded.
    func sawScene(_ scene: String) {
        if scene != lastScene { logger.notice("  🎬 Scene \(scene)") }
        lastScene = scene
    }

    func result(_ outcome: PuppetResult) -> ProgramTestResult {
        let failed = outcome.exitCode == PuppetExitCode.failed.rawValue
        let (word, reason): (String, String?) = switch outcome {
        case .passed: ("passed", nil)
        case .forcedQuit: ("forced-quit", nil)
        case .failed(let why): ("failed", why)
        }
        return ProgramTestResult(outcome: word, reason: reason, program: program, test: test, scenario: scenario, stages: stages,
                                 failedStage: failed ? failedStage : nil, failedHandler: failed ? failedHandler : nil,
                                 lastScene: lastScene, warnings: warnings, captures: captures)
    }

    /// Write the result to `file`, logging rather than failing if it can't.
    func write(_ outcome: PuppetResult, to file: String) {
        do {
            try result(outcome).write(to: URL(fileURLWithPath: file))
        } catch {
            logger.error("❌ Couldn't write the run's result to \(file): \(error.localizedDescription)")
        }
    }
}
