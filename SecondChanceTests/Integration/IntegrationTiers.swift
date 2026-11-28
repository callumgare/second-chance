//
//  IntegrationTiers.swift
//  SecondChanceTests
//
//  Which of a game's tests an integration run launches beyond its menu
//  test: those in the tiers the run takes (`sc test integration --tier`),
//  and only in an edition they have saved games for
//  (docs/testing.md#tests-and-tiers).

import Foundation
import GameCatalog
import WrappBuilder
import WrappFormat

enum IntegrationTiers {
    /// The tiers this run takes: `TIERS` (set by `sc test` as
    /// `TEST_RUNNER_TIERS`), comma-separated, else `smoke`.
    static var current: Set<String> {
        let value = ProcessInfo.processInfo.environment["TIERS"] ?? ProgramTest.defaultTier
        return Set(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }

    /// The game's tests to launch after its menu test, which every run
    /// launches: in a tier this run takes, and with saved games for the
    /// edition `wrapp` was built from. None for a Big Fish free trial, which
    /// is built as the full game's edition but stops partway into the game
    /// and after a few launches.
    static func runs(of game: GameInfo, wrapp: URL, source: String, tiers: Set<String> = current) -> [ProgramTest.Listed] {
        guard source != "big-fish-trial", let manifest = TestPaths.manifests.first(where: { $0.id == game.programID }) else { return [] }
        let edition = (try? WrappLock(of: WrappLayout(app: wrapp)))??.edition
        return ProgramTest.extraRuns(of: manifest, tiers: tiers, edition: edition)
    }
}
