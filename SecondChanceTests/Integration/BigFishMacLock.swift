//
//  BigFishMacLock.swift
//  SecondChanceTests
//
//  Big Fish's games, one Mac account at a time. Its DRM (Armadillo)
//  decrypts itself in place, layer by layer, each layer rewriting the page
//  it runs from, and under Rosetta every such write makes the code be
//  translated again: an activation that takes 20 to 55 s on a quiet Mac can
//  answer after Big Fish's game service has stopped waiting (error 802) on
//  a busy one, though the launch clock gives it more time
//  (docs/big-fish.md#the-launch-clock). Activations overlapping another's, in this account
//  or another, fail far more often. A test process launches its games one
//  at a time, so the overlap that's left is between accounts: the test
//  process running Big Fish holds a lock every account shares, and other
//  accounts' Big Fish games wait their turn; their other sources' games
//  don't. It makes a pass likelier, not certain.

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.SecondChance.BigFishMacLock")

actor BigFishMacLock {
    static let shared = BigFishMacLock()

    /// In /tmp, which every account on a Mac shares, as the disk image
    /// attach locks are (`AttachSlots`).
    nonisolated let path: String
    nonisolated let pollInterval: Duration

    private var holders = 0
    private var descriptor: Int32 = -1
    private var taking: Task<Void, Never>?

    init(path: String = "/tmp/second-chance-integration-big-fish.lock", pollInterval: Duration = .seconds(2)) {
        self.path = path
        self.pollInterval = pollInterval
    }

    /// Run `work` holding the lock for this process: the first Big Fish game
    /// in the process takes it, waiting for any other process holding it,
    /// and the last lets it go.
    func withLock<T: Sendable>(for what: String, _ work: @Sendable () async throws -> T) async throws -> T {
        await acquire(for: what)
        defer { release() }
        return try await work()
    }

    /// How many of this process's games hold it, for the tests.
    var holderCount: Int { holders }

    private func acquire(for what: String) async {
        if holders == 0 {
            if let taking {
                await taking.value
            } else {
                let task = Task { await self.take(for: what) }
                taking = task
                await task.value
                taking = nil
            }
        }
        holders += 1
    }

    private func release() {
        holders -= 1
        guard holders == 0, descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }

    /// Wait until no other process holds the lock. If it can't be opened at
    /// all, go ahead without it: a lock that fails mustn't fail the run.
    private func take(for what: String) async {
        let fd = open(path, O_RDONLY | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            logger.warning("Couldn't open \(path) (\(String(cString: strerror(errno)))): \(what) runs without waiting for other accounts' Big Fish games")
            return
        }
        let start = ContinuousClock.now
        var said = false
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            if !said {
                logger.notice("Another account on this Mac is running a Big Fish game: \(what) waits for it")
                said = true
            }
            try? await Task.sleep(for: pollInterval)
        }
        if said { logger.notice("\(what) has Big Fish to itself after \(ContinuousClock.now - start)") }
        descriptor = fd
    }
}
