//
//  ProgramTestResult.swift
//  WrappBuilder
//
//  What a program's test run came to, as the test runner writes it for
//  whoever started it (WrappPuppeteer's `--result-file`): read by the
//  integration test rather than picking the runner's log apart.

import Foundation

/// A test run's result: its outcome, each stage of its scenario and how
/// long it took, where it failed, what it warned about and the captures it
/// kept (docs/testing.md#reading-a-runs-result).
public nonisolated struct ProgramTestResult: Codable, Equatable, Sendable {
    public struct Stage: Codable, Equatable, Sendable {
        public let id: String
        public let reached: Bool
        public let seconds: Double

        public init(id: String, reached: Bool, seconds: Double) {
            self.id = id
            self.reached = reached
            self.seconds = seconds
        }
    }

    /// `passed`, `failed` or `forced-quit`.
    public let outcome: String
    /// Why it failed, in a sentence.
    public let reason: String?
    /// The program's bundle id (`nancy-drew/old-clock`).
    public let program: String?
    /// The bundle's test that ran (`menu`, `play`).
    public let test: String?
    public let scenario: String?
    public let stages: [Stage]
    public let failedStage: String?
    public let failedHandler: String?
    /// The last scene the program said it loaded, where it says.
    public let lastScene: String?
    public let warnings: [String]
    /// Pictures kept for working out a failure, by path.
    public let captures: [String]

    public init(outcome: String, reason: String?, program: String?, test: String?, scenario: String?, stages: [Stage],
                failedStage: String?, failedHandler: String?, lastScene: String?, warnings: [String], captures: [String]) {
        self.outcome = outcome
        self.reason = reason
        self.program = program
        self.test = test
        self.scenario = scenario
        self.stages = stages
        self.failedStage = failedStage
        self.failedHandler = failedHandler
        self.lastScene = lastScene
        self.warnings = warnings
        self.captures = captures
    }

    public static func read(from file: URL) throws -> ProgramTestResult {
        try JSONDecoder().decode(ProgramTestResult.self, from: Data(contentsOf: file))
    }

    public func write(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: file, options: .atomic)
    }
}
