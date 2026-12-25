//
//  StageClock.swift
//  PuppeteerCore
//
//  How long a program has had to show what a test waits for.

import Foundation

/// The time a stage has run, less what the test's own tools held it up.
///
/// A look at the screen takes a second or two, and that is part of any
/// test. One that takes minutes (Vision compiling its models again, after
/// macOS deleted them) is minutes in which nobody looked, so a program that
/// showed its screen on time would fail. What a look takes beyond
/// `ordinaryLook` is set aside, up to `mostSetAside` in all, so a reader
/// that is never quick still ends the stage.
public nonisolated struct StageClock {
    public static let ordinaryLook: TimeInterval = 10
    public static let mostSetAside: TimeInterval = 360

    private let started: Date
    private var setAside: TimeInterval = 0

    public init(started: Date = Date()) {
        self.started = started
    }

    /// Note a look that took `seconds`, and return how much of it is set aside.
    @discardableResult
    public mutating func looked(for seconds: TimeInterval) -> TimeInterval {
        let extra = min(max(0, seconds - Self.ordinaryLook), Self.mostSetAside - setAside)
        setAside += extra
        return extra
    }

    public func elapsed(at now: Date = Date()) -> TimeInterval {
        now.timeIntervalSince(started) - setAside
    }
}
