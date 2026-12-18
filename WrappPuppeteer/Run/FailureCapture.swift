//
//  FailureCapture.swift
//  WrappPuppeteer
//
//  What the wrapp and the game were doing when a run failed, caught
//  before they're force quit.

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.FailureCapture")

/// Before a failed run force quits the wrapp: a few seconds of the wrapp's
/// and the game's thread stacks (`sample`), which show where a hang is even
/// when the wrapp can't answer, then the wrapp's own diagnostics bundle
/// (SIGUSR1, `StartupDiagnostics`), with every Wine process's stacks and the
/// log so far. A run that only force quit left nothing: on 2026-12-18 a
/// Steam game's wrapp stopped logging four seconds after its window showed,
/// its game stopped answering, and the run failed two minutes later with no
/// sign of why. The stacks' paths are logged after `🧵 `, the bundle's
/// after `📦 `, and the integration test attaches both.
enum FailureCapture {
    /// How long each `sample` runs.
    static let sampleSeconds = 3
    /// How long to wait for the wrapp's bundle. It samples every Wine
    /// process (2 s each, side by side) and copies its logs; a wrapp too
    /// stuck to make one at all has its stacks above instead.
    static let bundleWait: TimeInterval = 45

    static func capture(wrappPid: pid_t, gamePid: pid_t?) {
        logger.notice("🔎 Capturing what the wrapp (PID \(wrappPid))\(gamePid.map { " and the game (PID \($0))" } ?? "") were doing")
        let stamp = Int(Date().timeIntervalSince1970)
        var targets = [("wrapp", wrappPid)]
        if let gamePid, gamePid != wrappPid { targets.append(("game", gamePid)) }
        // Side by side, before the bundle, so they show the stuck moment
        // rather than the wrapp busy making its bundle.
        let samplers = targets.compactMap { name, pid -> (Process, String)? in
            guard kill(pid, 0) == 0 else {
                logger.notice("   The \(name) (PID \(pid)) has already gone")
                return nil
            }
            let path = "/tmp/failed-run-\(stamp)-\(name)-\(pid)-stacks.txt"
            let sampler = Process()
            sampler.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            sampler.arguments = [String(pid), String(sampleSeconds), "-file", path]
            sampler.standardOutput = FileHandle.nullDevice
            sampler.standardError = FileHandle.nullDevice
            do {
                try sampler.run()
                return (sampler, path)
            } catch {
                logger.warning("   Couldn't sample the \(name): \(error.localizedDescription)")
                return nil
            }
        }
        for (sampler, path) in samplers {
            sampler.waitUntilExit()
            if sampler.terminationStatus == 0, FileManager.default.fileExists(atPath: path) {
                logger.notice("🧵 Stacks: \(path)")
            }
        }

        guard kill(wrappPid, 0) == 0 else { return }
        let before = Set(bundles())
        guard kill(wrappPid, SIGUSR1) == 0 else { return }
        let deadline = Date().addingTimeInterval(bundleWait)
        while Date() < deadline {
            // A bundle is done once its summary is written, last.
            if let made = bundles().first(where: { !before.contains($0) && hasSummary($0) }) {
                logger.notice("📦 Diagnostics bundle: \(made)")
                return
            }
            Thread.sleep(forTimeInterval: 1)
        }
        logger.warning("   The wrapp made no diagnostics bundle within \(Int(bundleWait))s of being asked")
    }

    static var bundlesDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SecondChance/diagnostics", isDirectory: true)
    }

    private static func bundles() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: bundlesDirectory.path)) ?? []
        return names.map { bundlesDirectory.appendingPathComponent($0).path }
    }

    private static func hasSummary(_ bundle: String) -> Bool {
        FileManager.default.fileExists(atPath: bundle + "/summary.txt")
    }
}
