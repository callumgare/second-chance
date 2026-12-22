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
    /// What the Game Manager's wait has reached after `lines`, read in order.
    private func wait(after lines: [String]) -> BigFishLaunchClock.ServiceWait? {
        var watch = BigFishLaunchClock.ServiceWatch()
        lines.forEach { watch.read($0) }
        return watch.wait
    }

    // A trial's launch, from a December 2026 run: the Game Manager (464)
    // starts its service (796), looks for its window, and finds it.
    private let managerStartsService = [
        "[launch-clock] 464: bfgcommon.dll started gmActivator.exe (pid 780) in 0.1 s",
        "[launch-clock] 464: bfgcommon.dll started bfggameservices.exe (pid 796) in 0.1 s",
        "[launch-clock] 464: bfgcommon.dll is waiting for the game service's window: the clock creeps until it's up",
        "[launch-clock] 796: bfgcommon.dll's clock creeps at 0.02 while the DRM runs, until Game.exe starts",
    ]

    @Test func nothingBeforeALook() {
        #expect(wait(after: Array(managerStartsService.prefix(2))) == nil)
    }

    @Test func theManagersLookIsTheWait() {
        #expect(wait(after: managerStartsService) == .waiting)
        #expect(wait(after: managerStartsService + ["[launch-clock] 464: the game service's window is up after 1.5 s (71 looks)"])
            == .up)
    }

    @Test("The service's own look for its window says nothing of the Game Manager's")
    func theServicesOwnLookIsntTheManagers() {
        // As in the launches whose Play was lost: the Game Manager never
        // found the window, while the service said it was up.
        #expect(wait(after: managerStartsService + ["[launch-clock] 796: the game service's window is up at the first look"])
            == .waiting)
    }

    @Test("A relaunch's Game Manager finds a service already running at its first look")
    func relaunchFindsTheServiceUp() {
        #expect(wait(after: ["[launch-clock] 488: the game service's window is up at the first look"]) == .up)
    }

    @Test func readsTheLinesPid() {
        #expect(BigFishLaunchClock.pid(in: "x [launch-clock] 464: anything") == 464)
        #expect(BigFishLaunchClock.pid(in: "no pid here") == nil)
        #expect(BigFishLaunchClock.startedServicePid(in: managerStartsService[1]) == 796)
        #expect(BigFishLaunchClock.startedServicePid(in: managerStartsService[0]) == nil)
    }
    @Test("The activator's start is when the Game Manager's clock first creeps, not the service's")
    func activatorStart() {
        let first = Date(timeIntervalSince1970: 1000), later = Date(timeIntervalSince1970: 1060)
        var watch = BigFishLaunchClock.ServiceWatch()
        watch.read("[launch-clock] 464: bfgcommon.dll started bfggameservices.exe (pid 848) in 0.1 s", at: first)
        // The service's Armadillo launcher, which says nothing of the activator.
        watch.read("[launch-clock] 848: ztjwjlb.exe is running: the clock creeps at 0.02 until it ends", at: first)
        #expect(watch.activatorStarted == nil)
        watch.read("[launch-clock] 464: gmActivator.exe is running: the clock creeps at 0.02 until it ends", at: first)
        watch.read("[launch-clock] 464: gmActivator.exe is running: the clock creeps at 0.02 until it ends", at: later)
        #expect(watch.activatorStarted == first)
    }
}
