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

    @Test func aBuildsGameManagerHoldsItBackWithNoGameToStart() {
        #expect(BigFishLaunchClock.installVariables(environment: [:]) == ["SECOND_CHANCE_LAUNCH_CLOCK_INSTALL": "1"])
        #expect(BigFishLaunchClock.installVariables(environment: ["SECOND_CHANCE_LAUNCH_CLOCK": "0"]).isEmpty)
        let wrapp = URL(fileURLWithPath: "/tmp/none.app")
        #expect(BigFishGameManager(wrappPath: wrapp).environment[BigFishLaunchClock.installVariable] == "1")
        #expect(BigFishGameManager(wrappPath: wrapp, gameExe: gameExe).environment[BigFishLaunchClock.installVariable] == nil)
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
    /// Whether Play reaches the service after `lines`, read in order.
    private func playReaches(after lines: [String]) -> Bool {
        var watch = BigFishLaunchClock.ServiceWatch()
        lines.forEach { watch.read($0) }
        return watch.playReachesService
    }

    private let activatorRuns = "[launch-clock] 464: gmActivator.exe is running: the clock creeps at 0.02 until it ends"
    private let activatorEnds = "[launch-clock] 464: gmActivator.exe has ended after 36.0 s: the clock keeps real time"

    @Test("Play waits while the activator runs with no service found")
    func notWhileTheActivatorRuns() {
        #expect(!playReaches(after: []))
        #expect(!playReaches(after: [activatorRuns]))
    }

    @Test("Play goes once the activator has ended, with no look under way")
    func onceTheActivatorHasEnded() {
        #expect(playReaches(after: [activatorRuns, activatorEnds]))
        #expect(!playReaches(after: [activatorRuns, activatorEnds] + managerStartsService))
    }

    @Test("Play goes once the Game Manager has found the window, the activator running or not")
    func onceTheWindowIsFound() {
        #expect(playReaches(after: [activatorRuns] + managerStartsService
            + ["[launch-clock] 464: the game service's window is up after 0.8 s (52 looks)"]))
    }

    @Test("The service's own programs say nothing of the Game Manager's activator")
    func theServicesLauncherIsntTheActivator() {
        #expect(!playReaches(after: [activatorRuns, managerStartsService[1],
                                     "[launch-clock] 796: ztjwjlb.exe has ended after 35.0 s: the clock keeps real time"]))
    }
}
