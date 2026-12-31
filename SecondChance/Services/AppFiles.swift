//
//  AppFiles.swift
//  SecondChance
//
//  Whether Second Chance's own files are still where it was opened from.
//  Moved to Applications or deleted while open, it goes on running, but
//  nothing it reads from itself (modules, bundles, the template) is there,
//  and every build fails on some missing file of its own. Only opening it
//  again, from where it is now, fixes that.

import AppKit
import Foundation
import Logging
import SecondChanceKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.SecondChance.AppFiles")

nonisolated enum AppFiles {
    /// What every build reads, in the app's resources.
    static let needed = ["Modules/module.schema.json", "Bundles/manifest.schema.json", "WrappTemplate.app"]

    /// Whether `resources` has gone from under a running app: none of what
    /// a build needs is there. One missing by itself is a damaged copy,
    /// which opening it again wouldn't fix.
    static func haveGone(from resources: URL?) -> Bool {
        guard let resources else { return true }
        return !needed.contains { FileManager.default.fileExists(atPath: resources.appendingPathComponent($0).path) }
    }

    /// `error`, or, when Second Chance has been moved from under the build
    /// that threw it, that.
    static func explaining(_ error: Error, resources: URL? = Bundle.main.resourceURL) -> Error {
        if WrappBuildViewModel.isCancellation(error) || error as? WrappBuildError == .secondChanceMoved || !haveGone(from: resources) { return error }
        logger.error("Second Chance's own files have gone, which is why: \(ErrorChain.describe(error))")
        return WrappBuildError.secondChanceMoved
    }

    /// Where Second Chance is now: of `copies` (every one macOS knows of),
    /// one that's really there and isn't in the Trash, in an Applications
    /// folder sooner than elsewhere; nil when there's none.
    static func newHome(among copies: [URL]) -> URL? {
        let there = copies.filter { copy in
            !copy.pathComponents.contains(".Trash") && !haveGone(from: copy.appendingPathComponent("Contents/Resources"))
        }
        return there.first { $0.deletingLastPathComponent().lastPathComponent == "Applications" } ?? there.first
    }

    /// Where Second Chance is now, as Launch Services knows.
    static func newHome() -> URL? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return newHome(among: NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id))
    }
}
