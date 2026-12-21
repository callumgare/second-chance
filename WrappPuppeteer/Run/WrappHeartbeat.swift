//
//  WrappHeartbeat.swift
//  WrappPuppeteer
//
//  Whether the wrapp still answers on its socket. Its `info` is answered on
//  its main thread (WrappTemplate/PuppetServer.swift), so a wrapp that stops
//  answering has a main thread stuck for good: twice in one sharded run a
//  wrapp hosting a Direct3D game's window froze a fraction of a second after
//  showing it, taking the game with it, and the run waited out its window
//  checks before failing. A frozen wrapp is caught, and the test fails
//  as a freeze (`ProgramRun`) rather than as the wait it was in.

import Foundation
import Logging
import PuppeteerCore

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.WrappHeartbeat")

final class WrappHeartbeat {
    /// How long the wrapp may go without answering before it counts as
    /// frozen. Long enough that a main thread a loaded Mac holds up for a
    /// while isn't taken for one stuck for good; a relaunch costs a minute,
    /// not the game.
    static let frozenAfter: TimeInterval = 45
    /// How often to ask, and how long each ask waits.
    static let interval: TimeInterval = 5
    static let askTimeout: TimeInterval = 5

    let socket: ControlSocket
    private var lastAnswer = Date()
    private var lastAsked = Date.distantPast
    /// What the last answer said of the launch's progress: how long it had
    /// gone without a sign, and when that was said (`WrappInfo.quiet`).
    private var lastQuiet: (seconds: TimeInterval, at: Date)?
    /// Whether the last answer said the launch had failed (`WrappInfo.failed`).
    private(set) var launchFailed = false

    init(socket: ControlSocket) {
        self.socket = socket
    }

    /// Asks the wrapp, at most every `interval`; true once it has gone
    /// `frozenAfter` without answering. Cheap to call in a wait's loop.
    func isFrozen() -> Bool {
        if Date().timeIntervalSince(lastAsked) >= Self.interval {
            lastAsked = Date()
            if let reply = socket.request(.info, timeout: Self.askTimeout) {
                lastAnswer = Date()
                let info = WrappInfo(reply)
                lastQuiet = info?.quiet.map { ($0, Date()) }
                launchFailed = info?.failed ?? false
            }
        }
        let quiet = Date().timeIntervalSince(lastAnswer)
        if quiet >= Self.frozenAfter {
            logger.error("❌ The wrapp hasn't answered on \(socket.path) for \(Int(quiet))s: it's frozen")
            return true
        }
        return false
    }

    /// How long the wrapp's launch has gone without a sign of progress, as
    /// of the last answer (`isFrozen` asks), counting the time since it was
    /// given: nil while it isn't loading the game, or hasn't said.
    var secondsWithoutProgress: TimeInterval? {
        lastQuiet.map { $0.seconds + Date().timeIntervalSince($0.at) }
    }

    /// Whether the wrapp is frozen, asking until it answers or has gone
    /// `frozenAfter` without: for a wait that has already failed, to tell a
    /// frozen wrapp from a game that simply didn't do what was waited for.
    func confirmFrozen() -> Bool {
        while true {
            lastAsked = .distantPast
            if isFrozen() { return true }
            if Date().timeIntervalSince(lastAnswer) < Self.interval { return false }
            Thread.sleep(forTimeInterval: 1)
        }
    }
}
