//
//  BigFishMacLockTests.swift
//  SecondChanceTests
//
//  Big Fish's games one Mac account at a time, but side by side within one.

import Foundation
import Synchronization
import Testing
@testable import SecondChance

@Suite("Big Fish's Mac-wide lock")
struct BigFishMacLockTests {
    /// Two locks on one file stand for two test processes: flock locks
    /// belong to the open file, so they shut each other out as two
    /// processes' would.
    private func lockPair() -> (BigFishMacLock, BigFishMacLock, String) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("big-fish-\(UUID().uuidString).lock").path
        return (BigFishMacLock(path: path, pollInterval: .milliseconds(10)),
                BigFishMacLock(path: path, pollInterval: .milliseconds(10)), path)
    }

    @Test("Another process's Big Fish game waits until this one's are done")
    func anotherProcessWaits() async throws {
        let (first, second, path) = lockPair()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let order = Mutex<[String]>([])
        let (held, holding) = AsyncStream<Void>.makeStream()
        let (release, releasing) = AsyncStream<Void>.makeStream()

        let firstRun = Task {
            try await first.withLock(for: "first") {
                holding.yield()
                for await _ in release { break }
                order.withLock { $0.append("first done") }
            }
        }
        for await _ in held { break }
        let secondRun = Task {
            try await second.withLock(for: "second") {
                order.withLock { $0.append("second ran") }
            }
        }
        // The second can't get in while the first holds it: give it every
        // chance to, then let the first finish.
        for _ in 0..<20 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(order.withLock { $0 }.isEmpty)
        releasing.yield()
        try await firstRun.value
        try await secondRun.value
        #expect(order.withLock { $0 } == ["first done", "second ran"])
    }

    @Test("One process's Big Fish games run side by side")
    func sameProcessSideBySide() async throws {
        let (lock, _, path) = lockPair()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let inside = Mutex(0)
        let most = Mutex(0)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<3 {
                group.addTask {
                    try await lock.withLock(for: "game \(index)") {
                        let now = inside.withLock { $0 += 1; return $0 }
                        most.withLock { $0 = max($0, now) }
                        try await Task.sleep(for: .milliseconds(100))
                        inside.withLock { $0 -= 1 }
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(most.withLock { $0 } > 1)
        #expect(await lock.holderCount == 0)
    }
}
