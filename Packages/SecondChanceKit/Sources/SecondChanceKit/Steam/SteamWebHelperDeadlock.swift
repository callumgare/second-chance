//
//  SteamWebHelperDeadlock.swift
//  SecondChanceKit
//
//  Steam's web helper deadlocked inside Wine at start-up: told from a
//  `sample` of it, and ended so Steam starts a new one.

import Foundation
import Logging
import ProcessKit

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
    /// What a sample shows: the suspended thread holding dyld's lock, and
    /// the threads waiting behind it.
    public struct Finding: Equatable, Sendable, CustomStringConvertible {
        public var suspendedInDyld: [String]
        public var waitingForDyld: [String]
        public var waitingForMemoryLock: [String]

        /// The cycle is closed: a thread suspended inside dyld, and another
        /// waiting on either lock.
        public var isDeadlock: Bool {
            !suspendedInDyld.isEmpty && !(waitingForDyld.isEmpty && waitingForMemoryLock.isEmpty)
        }

        public var description: String {
            "suspended in dyld: \(suspendedInDyld); waiting for dyld: \(waitingForDyld); waiting for virtual_mutex: \(waitingForMemoryLock)"
        }
    }

    /// Read a macOS `sample` report's call graph, thread by thread.
    public static func analyse(sample: String) -> Finding {
        var finding = Finding(suspendedInDyld: [], waitingForDyld: [], waitingForMemoryLock: [])
        for (name, frames) in threads(in: sample) {
            let text = frames.joined(separator: "\n")
            if text.contains("wait_suspend"), let handler = text.range(of: "usr1_handler") {
                let below = text[..<handler.lowerBound]
                if below.contains("dyld") || below.contains("dlopen") { finding.suspendedInDyld.append(name) }
            }
            if text.contains("dlopen"), !text.contains("usr1_handler"),
               text.contains("_os_unfair_lock_lock_slow") || frames.last?.contains("dlopen") == true {
                finding.waitingForDyld.append(name)
            }
            if waitsForMemoryLock(frames) { finding.waitingForMemoryLock.append(name) }
        }
        return finding
    }

    /// Wine's memory calls that take `virtual_mutex`, followed further up
    /// the same stack by a wait for a pthread mutex.
    private static let memoryCalls = ["get_basic_memory_info", "allocate_virtual_memory", "virtual_map_",
                                      "virtual_locked_server_call", "NtProtectVirtualMemory", "NtFreeVirtualMemory"]

    private static func waitsForMemoryLock(_ frames: [String]) -> Bool {
        guard let call = frames.firstIndex(where: { frame in memoryCalls.contains { frame.contains($0) } }) else { return false }
        return frames[call...].contains {
            $0.contains("_pthread_mutex_firstfit_lock_wait") || $0.contains("_pthread_mutex_firstfit_lock_slow")
        }
    }

    /// Each thread's frames, outermost first, from the report's call graph:
    /// a thread starts at a four-space-indented `<count> Thread_…` line.
    static func threads(in sample: String) -> [(name: String, frames: [String])] {
        var result: [(name: String, frames: [String])] = []
        var inGraph = false
        for line in sample.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.contains("Call graph:") { inGraph = true; continue }
            guard inGraph else { continue }
            if line.contains("Total number in stack") { break }
            let trimmed = line.drop { " +!:|".contains($0) }
            guard let space = trimmed.firstIndex(of: " "), Int(trimmed[..<space]) != nil else { continue }
            let frame = trimmed[trimmed.index(after: space)...].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("    "), !line.hasPrefix("     "), frame.hasPrefix("Thread_") {
                let name = frame.split(separator: ":", maxSplits: 1).dropFirst().first
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                result.append((name: name.flatMap { $0.isEmpty ? nil : $0 } ?? frame, frames: []))
            } else if !result.isEmpty {
                result[result.count - 1].frames.append(frame)
            }
        }
        return result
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
