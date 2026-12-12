//
//  WineLockCycle.swift
//  WineKit
//
//  A Wine program stuck for good on a thread suspended inside dyld, told
//  from a macOS `sample` of it.

import Foundation

/// A Wine program stuck for good because a thread was suspended inside dyld
/// (docs/wine.md#steams-web-helper-deadlock):
///
/// - a thread is loading a library (dlopen, holding dyld's lock) when
///   another thread of the program suspends it (`SuspendThread`), and Wine
///   parks it in its suspend handler (`usr1_handler` → `wait_suspend`)
///   still holding that lock;
/// - another thread waits in dlopen for dyld's lock, often while holding
///   Wine's `virtual_mutex`;
/// - the thread that suspended it, before it resumes it, waits for one of
///   the two (Chromium's stack sampler asks about memory, which takes
///   `virtual_mutex`).
///
/// Wine before `ntdll-unixlib-load-no-suspend` lets a suspend land inside
/// the by-name Unix library load (`load_unixlib_by_name`: mmdevapi loading
/// `winecoreaudio.so` as a program first opens sound). Steam's web helper
/// is where it was found; any program whose threads suspend each other
/// (Chromium, a garbage collector that stops the world, a crash reporter
/// writing a minidump) can meet it.
nonisolated public enum WineLockCycle {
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

}
