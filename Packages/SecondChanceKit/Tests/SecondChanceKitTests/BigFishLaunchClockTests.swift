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
        ("[launch-clock] 464: the game service's window is up at the first look", .up),
        ("[launch-clock] 464: the game service's window isn't up after 10 minutes: the clock keeps real time while bfgcommon.dll looks for it",
         .notUp),
    ])
    func readsTheServiceWait(line: String, wait: BigFishLaunchClock.ServiceWait) {
        #expect(BigFishLaunchClock.serviceWait(in: line) == wait)
    }

    @Test(arguments: [
        "[launch-clock] 464: gmActivator.exe is running: the clock creeps at 0.02 until it ends",
        "[launch-clock] 464: bfgcommon.dll hasn't looked for the game service's window for 10 s: still waiting",
        "[launch-clock] 464: bfgcommon.dll is looking for the game service's window again, after 12.0 s without",
        "[launch-clock] 464: bfgcommon.dll started bfggameservices.exe (pid 512) in 0.3 s",
        "the game service's window is up after 0.5 s",
    ])
    func otherLinesSayNothingOfIt(line: String) {
        #expect(BigFishLaunchClock.serviceWait(in: line) == nil)
    }

    @Test(arguments: [
        (Self.installLine(waits: "yes"), Optional(true)),
        (Self.installLine(waits: "no"), false),
        ("[launch-clock] 488: bfgcommon.dll isn't loaded: the clock is left alone", false),
        ("[launch-clock] 488: gmActivator.exe is running: the clock creeps at 0.02 until it ends", nil),
    ])
    func readsWhetherTheWaitIsWatched(line: String, watched: Bool?) {
        #expect(BigFishLaunchClock.watchesServiceWait(in: line) == watched)
    }

    private nonisolated static func installLine(waits: String) -> String {
        "[launch-clock] 488: bfgcommon.dll's clock creeps at 0.02 while the DRM runs, until Thornton.exe starts (GetTickCount yes, "
            + "QueryPerformanceCounter yes, timeGetTime yes, SetTimer yes, timeSetEvent yes, waits for the game service \(waits), logs its starts yes)"
    }
}
