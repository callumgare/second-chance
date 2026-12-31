//
//  SecondDisc.swift
//  SecondChance
//
//  Whether what was given as disc 2 can be it.

import Foundation
import GameCatalog
import Logging
import SecondChanceKit
import SecondChanceReporting
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.SecondChance.SecondDisc")

/// What's wrong with a folder or disc given as disc 2. An empty folder was
/// once copied as White Wolf's disc 2, and its installer then failed with
/// "could not find a file", every try after it too (SECOND-CHANCE-Q).
nonisolated enum SecondDiscProblem: String, Equatable, Sendable {
    case empty
    /// Disc 1 again: the same files, of the same sizes.
    case sameAsFirst = "same-as-disc-1"

    /// Nil when nothing is wrong, or when it can't be read, which the copy
    /// then fails on, saying why.
    static func of(_ disc: URL, firstDisc: String?) -> SecondDiscProblem? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: disc.path) else { return nil }
        if names.allSatisfy({ $0.hasPrefix(".") }) { return .empty }
        if let firstDisc, listing(of: disc) == firstDisc { return .sameAsFirst }
        return nil
    }

    /// Every file's path and size, as one short text; nil when the disc
    /// can't be read.
    static func listing(of disc: URL) -> String? {
        do {
            return try LayerKey.listing(of: disc)
        } catch {
            logger.warning("Couldn't list \(disc.path), so disc 2 isn't compared with it: \(error.localizedDescription)")
            return nil
        }
    }
}

extension WrappBuildInput {
    /// Disc 2, asked for (`getDisk2Path`) and opened with `mount`, and asked
    /// for again while what's given can't be it; nil for a one-disc game.
    /// Named up front (`DISK_2_PATH`), it fails instead, as nobody is there
    /// to ask.
    func secondDisc(of gameInfo: GameInfo, disk1: URL, mount: (URL) async throws -> URL) async throws -> URL? {
        // Before disc 1 is ejected to make way for it.
        let first = gameInfo.diskCount > 1 ? await Blocking.run { SecondDiscProblem.listing(of: disk1) } : nil
        var problem: SecondDiscProblem?
        while let chosen = try await getDisk2Path(gameInfo: gameInfo, disk1: disk1, problem: problem) {
            try Task.checkCancellation()
            logger.notice("Disk 2: \(chosen.path)")
            let disc = try await mount(chosen)
            problem = await Blocking.run { SecondDiscProblem.of(disc, firstDisc: first) }
            guard let problem else {
                FailureReporter.addToTrail("disc", "disc-2:ok")
                return disc
            }
            logger.warning("What was given as disc 2 can't be it (\(problem.rawValue)): \(disc.path)")
            FailureReporter.addToTrail("disc", "disc-2:\(problem.rawValue)")
            if isDisk2NamedUpFront {
                throw WrappBuildError.invalidPath("Disk 2 can't be the game's second disc (\(problem.rawValue)): \(chosen.path)")
            }
        }
        return nil
    }
}
