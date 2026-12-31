//
//  StayAwake.swift
//  SecondChance
//
//  Keeps the Mac from falling asleep by itself while an app is being made.

import Foundation
import Logging

/// Holds off the sleep a Mac left alone falls into, while a build runs: a
/// download or an install stops dead when it sleeps, and Steam or an
/// installer may not carry on when it wakes. The screen can still go dark,
/// and closing the lid or choosing Sleep still puts the Mac to sleep, which
/// is why the build's time limits don't count sleep either (`AwakeClock`).
///
/// Let go while a question waits on the person, who may have walked away.
final class StayAwake {
    private let logger = Logger(label: "au.gare.callum.second-chance.SecondChance.StayAwake")
    private var activity: (any NSObjectProtocol)?

    var isHeld: Bool { activity != nil }

    func hold() {
        guard activity == nil else { return }
        // `userInitiated` includes no idle system sleep, and no App Nap.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Adding a game")
        logger.debug("Keeping the Mac awake")
    }

    func release() {
        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
        logger.debug("The Mac can sleep again")
    }
}
