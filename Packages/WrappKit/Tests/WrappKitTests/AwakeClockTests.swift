//
//  AwakeClockTests.swift
//  WrappKitTests

import Foundation
import Testing
@testable import ProcessKit

@Suite("AwakeClock")
struct AwakeClockTests {
    @Test("Only time awake counts: an hour asleep between two readings a second of uptime apart is a second")
    func sleepIsntCounted() {
        let start = (date: Date(timeIntervalSinceReferenceDate: 1000), uptime: TimeInterval(50))
        let before = AwakeClock.date(uptime: 60, start: start)
        // The wall clock may have moved on by an hour; the uptime hasn't.
        let after = AwakeClock.date(uptime: 61, start: start)
        #expect(before == Date(timeIntervalSinceReferenceDate: 1010))
        #expect(after.timeIntervalSince(before) == 1)
    }

    @Test("It never goes back")
    func movesOn() {
        let first = AwakeClock.now()
        #expect(AwakeClock.now() >= first)
    }
}
