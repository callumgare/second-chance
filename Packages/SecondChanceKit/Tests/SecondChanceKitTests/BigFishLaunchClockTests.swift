//
//  BigFishLaunchClockTests.swift
//  SecondChanceKitTests
//

import Foundation
@testable import SecondChanceKit
import Testing

struct BigFishLaunchClockTests {
    private let gameExe = URL(fileURLWithPath: "/prefix/drive_c/Program Files (x86)/Some Game/Game.exe")

    @Test func namesTheGamesExe() {
        #expect(BigFishLaunchClock.variables(gameExe: gameExe, environment: [:])
            == ["SECOND_CHANCE_LAUNCH_CLOCK_GAME": "Game.exe"])
    }

    @Test func switchedOffSetsNothing() {
        #expect(BigFishLaunchClock.variables(gameExe: gameExe,
                                             environment: ["SECOND_CHANCE_LAUNCH_CLOCK": "0"]).isEmpty)
    }

    @Test func anyOtherValueLeavesItOn() {
        #expect(BigFishLaunchClock.variables(gameExe: gameExe,
                                             environment: ["SECOND_CHANCE_LAUNCH_CLOCK": "1"]).count == 1)
    }

    // The proxy's own lines (launch_clock.c), as Wine's output carries them.
    @Test(arguments: [
        ("[launch-clock] 464: bfgcommon.dll is waiting for the game service's window: the clock creeps until it's up",
         BigFishLaunchClock.ServiceWait.waiting),
        ("[launch-clock] 464: the game service's window is up after 0.5 s (33 looks)", .up),
        ("[launch-clock] 464: the game service's window is up, after bfgcommon.dll had stopped looking for it", .up),
        ("[launch-clock] 464: bfgcommon.dll stopped looking for the game service's window after 29.5 s (3905 looks) without finding it",
         .gaveUp),
    ])
    func readsTheServiceWait(line: String, wait: BigFishLaunchClock.ServiceWait) {
        #expect(BigFishLaunchClock.serviceWait(in: line) == wait)
    }

    @Test(arguments: [
        "[launch-clock] 464: gmActivator.exe is running: the clock creeps at 0.02 until it ends",
        "[launch-clock] 464: the game service's window isn't up after 10 minutes: the clock keeps real time while bfgcommon.dll looks for it",
        "the game service's window is up after 0.5 s",
    ])
    func otherLinesSayNothingOfIt(line: String) {
        #expect(BigFishLaunchClock.serviceWait(in: line) == nil)
    }
}
