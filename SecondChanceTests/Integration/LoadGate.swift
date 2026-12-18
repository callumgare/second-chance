//
//  LoadGate.swift
//  SecondChanceTests
//
//  Giving a heavily loaded Mac a while to ease before a game's integration test.

import Foundation
@testable import ProcessKit
@testable import SecondChance
@testable import SecondChanceKit
@testable import WineKit

/// How loaded the Mac is before a game's build or launch.
///
/// With all but one performance core taken by other programs, Wine slows
/// sharply. So before a game's build, and again before its launch, the test
/// waits a while for the load to ease, and then goes ahead whatever it did,
/// noting the load as a warning on the game: a game is never held back for
/// load. The test host's own descendants (the other games building
/// alongside) aren't counted; another slot's games, in a sharded run, are.
/// `sc test integration --ignore-load` (`IGNORE_LOAD=1` in the test's
/// environment) skips the wait, for deliberate stress runs.
enum LoadGate {
    /// `sc` sets `TEST_RUNNER_IGNORE_LOAD`; xcodebuild drops the prefix.
    static var ignoringLoad: Bool { ProcessInfo.processInfo.environment["IGNORE_LOAD"] == "1" }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastGameWaitedOut = false

    /// The reading that stayed heavy for the whole wait, or nil once the Mac
    /// isn't heavily loaded. After a game that already waited it out, the
    /// next waits only briefly, so a Mac that stays busy doesn't cost every
    /// game in the run a minute.
    static func heavyAfterWaiting(patience: TimeInterval = 60, interval: TimeInterval = 10) async -> SystemLoadReading? {
        let wait = lock.withLock { lastGameWaitedOut } ? interval : patience
        let deadline = Date().addingTimeInterval(wait)
        var reading = SystemLoad.read(excludingDescendants: true)
        while let current = reading, current.isHeavy, Date() < deadline {
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            reading = SystemLoad.read(excludingDescendants: true)
        }
        let heavy = reading.flatMap { $0.isHeavy ? $0 : nil }
        lock.withLock { lastGameWaitedOut = heavy != nil }
        return heavy
    }

    /// The current reading if the Mac is heavily loaded.
    static func heavyReadingNow() -> SystemLoadReading? {
        SystemLoad.read(excludingDescendants: true).flatMap { $0.isHeavy ? $0 : nil }
    }
}
