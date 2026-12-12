//
//  SteamWebHelperDeadlock.swift
//  SecondChanceKit
//
//  Steam's web helper deadlocked inside Wine at start-up: told from a
//  `sample` of it, and ended so Steam starts a new one.

import Foundation
import Logging
import ProcessKit
import WineKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Steam")

/// Steam's main web helper (`steamwebhelper.exe`, Chromium) deadlocked at
/// start-up, which leaves Steam at "Starting Steam" for good
/// (SECOND-CHANCE-9; docs/wine.md#steams-web-helper-deadlock):
///
/// - its main thread is loading a library through Wine (dlopen, holding
///   dyld's lock) when Chromium's stack sampler suspends it, and Wine parks
///   it in its suspend handler (`usr1_handler` → `wait_suspend`) still
///   holding that lock;
/// - another thread holds Wine's `virtual_mutex` and waits in dlopen for
///   dyld's lock;
/// - the sampler, before it resumes the main thread, asks Wine about memory
///   (`get_basic_memory_info`) and waits for `virtual_mutex`.
///
/// None can move, however idle the Mac becomes. Killing that one process
/// frees it: steam.exe starts a new web helper and signs in, about 30 s
/// later in testing.
public nonisolated enum SteamWebHelperDeadlock {
    /// What a sample shows (`WineLockCycle.Finding`).
    public typealias Finding = WineLockCycle.Finding

    /// Read a macOS `sample` report (`WineLockCycle.analyse`).
    public static func analyse(sample: String) -> Finding {
        WineLockCycle.analyse(sample: sample)
    }

    /// The main web helper among `programs` (this prefix's Wine programs):
    /// the one whose arguments have no `--type=`, which every other helper
    /// (renderer, GPU, utility) has. `ps`'s listing has no arguments, so
    /// they're read for each web helper.
    public static func mainHelper(in programs: [ProcessList.Entry],
                                  arguments: (pid_t) -> [String]? = ProcessName.arguments(ofPID:)) -> ProcessList.Entry? {
        programs.first { entry in
            guard entry.name.lowercased() == "steamwebhelper.exe", let args = arguments(entry.pid) else { return false }
            return !args.contains { $0.hasPrefix("--type=") || $0.contains(" --type=") }
        }
    }

    /// Sample `pid` for a second and read it; nil when `sample` fails.
    static func sampleOnce(pid: pid_t) async -> Finding? {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("steamwebhelper-\(pid)-\(UUID().uuidString).txt")
        defer {
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                logger.debug("Couldn't remove \(file.path): \(error)")
            }
        }
        do {
            let result = try await Process.output(of: "/usr/bin/sample", [String(pid), "1", "-mayDie", "-file", file.path])
            guard result.succeeded else {
                logger.warning("[Sign-in] Couldn't sample Steam's web helper (pid \(pid)): sample exited \(result.status)")
                return nil
            }
            return analyse(sample: try String(contentsOf: file, encoding: .utf8))
        } catch {
            logger.warning("[Sign-in] Couldn't sample Steam's web helper (pid \(pid)): \(error)")
            return nil
        }
    }

    /// How long apart the two samples are. The stack sampler suspends a
    /// thread for a moment many times a second; only a cycle that holds
    /// across both is the deadlock.
    static let confirmAfter: Duration = .seconds(5)

    /// Look at Steam's main web helper among `programs`, and if it is
    /// deadlocked, kill it so steam.exe starts a new one. True when it did.
    public static func unstick(programs: [ProcessList.Entry]) async -> Bool {
        guard let helper = mainHelper(in: programs) else {
            logger.debug("[Sign-in] No main web helper running to check")
            return false
        }
        guard let first = await sampleOnce(pid: helper.pid), first.isDeadlock else {
            logger.notice("[Sign-in] Checked Steam's web helper (pid \(helper.pid)): not deadlocked")
            return false
        }
        do {
            try await Task.sleep(for: confirmAfter)
        } catch {
            return false
        }
        guard let second = await sampleOnce(pid: helper.pid), second.isDeadlock,
              !Set(second.suspendedInDyld).isDisjoint(with: first.suspendedInDyld) else {
            logger.notice("[Sign-in] Steam's web helper (pid \(helper.pid)) looked deadlocked once but has moved on")
            return false
        }
        logger.error("[Sign-in] Steam's web helper (pid \(helper.pid)) is deadlocked (\(second)); ending it so Steam starts a new one")
        guard kill(helper.pid, SIGKILL) == 0 else {
            logger.error("[Sign-in] Couldn't end Steam's web helper (pid \(helper.pid)): errno \(errno)")
            return false
        }
        return true
    }
}
