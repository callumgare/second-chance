//
//  AwakeClock.swift
//  ProcessKit
//
//  The time, not counting the time the Mac was asleep.

import Foundation

/// A clock for time limits: it stands still while the Mac sleeps, as
/// everything waited on does. Measured by `Date()`, a Mac asleep for an hour
/// woke to find a 20-minute limit long past, and failed a build that had
/// only been paused.
///
/// It gives a `Date`, so code that takes one works with it, but one that
/// falls behind the real time at each sleep: compare it only with itself,
/// never with a file's time.
public nonisolated enum AwakeClock {
    private static let start = (date: Date(), uptime: ProcessInfo.processInfo.systemUptime)

    public static func now() -> Date {
        date(uptime: ProcessInfo.processInfo.systemUptime, start: start)
    }

    /// The time at `uptime` (seconds the Mac has been awake since it
    /// started), by a clock set to `start.date` at `start.uptime`.
    static func date(uptime: TimeInterval, start: (date: Date, uptime: TimeInterval)) -> Date {
        start.date.addingTimeInterval(uptime - start.uptime)
    }
}
