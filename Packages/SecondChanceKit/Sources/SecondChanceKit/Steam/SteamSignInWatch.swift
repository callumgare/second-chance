//
//  SteamSignInWatch.swift
//  SecondChanceKit
//
//  What a starting Steam does until it signs in, one check at a time.

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Steam")

/// What a starting Steam does until it signs in, one check at a time, for a
/// build's sign-in wait and a wrapp's alike. Each runs its own loop and acts
/// on what `check` returns: the build's is async, has deadlines and starts
/// Steam once more if it exits; the wrapp's is on a thread, waits for as
/// long as the player does, and stops when the wrapp quits. The watch logs
/// what it sees, so either's log tells how far Steam got.
public nonisolated struct SteamSignInWatch: Sendable {
    public enum Event: Equatable, Sendable {
        /// Starting, updating itself or connecting: a new stage
        /// (`SteamStartupWatch`).
        case startup(SteamStartupStage)
        /// Steam is showing its sign-in window. Only the first time it asks,
        /// and no more `startup` events after it.
        case needsSignIn(reason: String?)
        case signedIn
        /// Steam was missing from `exitedChecks` running checks in a row. It
        /// exits and starts again when it has updated itself, so one check
        /// that finds it missing proves nothing.
        case exited
        /// Steam has written nothing to its logs for half of `quietLimit`,
        /// and has neither signed in nor asked for credentials: it counts as
        /// stuck at `stuckAt` unless it writes something first.
        case quiet(stuckAt: Date)
        /// Steam wrote to its logs again after `quiet`, before it was stuck.
        case active
        /// Steam has written nothing to its logs for `quietLimit`, and has
        /// neither signed in nor asked for credentials. Once per start.
        case stuck(quietFor: TimeInterval)
        /// Steam has stayed at `stage` (starting, or connecting) for
        /// `stageLimit` while its logs still changed: stuck all the same.
        /// Once per start, and only if `stuck` hasn't come first.
        case stalled(stage: SteamStartupStage, for: TimeInterval)
        /// Steam has stayed starting or connecting for `webHelperCheckAfter`,
        /// and again every `webHelperCheckInterval` after: time to look
        /// whether its web helper is deadlocked (`SteamWebHelperDeadlock`),
        /// which no amount of waiting gets out of.
        case webHelperCheckDue
    }

    /// How long Steam may write nothing to its logs, before it has signed in
    /// or asked for credentials, before it counts as stuck; it's `quiet` at
    /// half that. Both are three times as long while the Mac is heavily
    /// loaded (`LoadingStage.heavyLoadFactor`). Any write shows it's still
    /// getting somewhere, an update's progress included. A healthy start on
    /// a fully loaded Mac once went 83 s without any sign at all
    /// (`LoadingStage.stallAfter`).
    public static let quietLimit: TimeInterval = 240
    /// How long Steam may stay starting, or connecting, before it counts as
    /// stuck however busy its logs are; three times as long while the Mac is
    /// heavily loaded, and it's `quiet` at half that, as for quiet logs. A
    /// healthy Steam is connecting within seconds of finding its files up
    /// to date, except on its first start after an update, which sat at
    /// "Starting Steam" for 87 and 94 s on a Mac with a build going
    /// (2026-12-07); a stuck one has been seen to sit there for 6 and 20
    /// minutes writing to its logs every second, where starting it again
    /// signs in (SECOND-CHANCE-9). An update's download is a new stage at
    /// each figure, so isn't held to it.
    public static let stageLimit: TimeInterval = 240
    /// How long Steam may stay starting or connecting before its web helper
    /// is looked at for the deadlock that keeps it there for good. A healthy
    /// start is connecting well before this; the deadlock shows within 25 s
    /// of Steam starting (2026-12-12), and the look is certain, so it
    /// doesn't wait on the Mac's load.
    public static let webHelperCheckAfter: TimeInterval = 45
    /// How often it's looked at again while Steam stays there.
    public static let webHelperCheckInterval: TimeInterval = 60
    /// How often a "still waiting" line is logged while nothing changes.
    static let waitingLogInterval: TimeInterval = 60
    /// Logged as a watch starts, and once Steam has signed in: the
    /// integration tests expect both in a Steam build's log and a Steam
    /// game's launch log.
    public static let waitingMarker = "[Sign-in] Waiting for Steam to sign in"
    public static let signedInMarker = "[Sign-in] Steam signed in"

    private let client: SteamClientDriving
    private let exitedChecks: Int
    private let runningCheckInterval: TimeInterval
    private let quietLimit: TimeInterval?
    private let stageLimit: TimeInterval?
    private let isHeavilyLoaded: @Sendable () -> Bool
    private var startup = SteamStartupWatch()
    /// The stage Steam is at, nil until the first `startup` event: starting.
    public private(set) var stage: SteamStartupStage?
    /// When Steam reached `stage`, or started (again). This and the other
    /// times here are `AwakeClock`'s, so a Mac that sleeps meanwhile doesn't
    /// wake to a Steam that looks stuck; only `logWrites` are the files' own.
    public private(set) var stageSince: Date
    private var lastRunningCheck = AwakeClock.now()
    private var missingChecks = 0
    /// Whether Steam has asked for a sign-in.
    public private(set) var askedForSignIn = false
    /// When Steam last wrote to one of its logs, as far as the checks have
    /// seen, or when the watch (or Steam's restart) began if it hasn't since.
    public private(set) var lastLogActivity: Date
    /// When each of Steam's logs was last written, as last seen.
    private var logWrites: [String: Date]
    /// The logs written since the last "still waiting" line, which names them.
    private var writtenSinceLine: Set<String> = []
    private var startedAt: Date
    private var lastWaitingLog: Date
    private var reportedQuiet = false
    private var reportedStuck = false
    /// The slow notice is up because Steam has stayed at its stage, not
    /// because its logs are quiet: a write doesn't take it back.
    private var reportedSlowStage = false
    /// When the web helper was last looked at, in this stage.
    private var lastWebHelperCheck: Date?
    /// Whether the Mac was heavily loaded when last read, and when.
    private var heavyLoad: (heavy: Bool, at: Date)?

    /// Watch `client`, checking whether Steam is still running at most every
    /// `runningCheckInterval` seconds: every check when it's 0. A nil
    /// `quietLimit` never reports Steam stuck for quiet logs, nor a nil
    /// `stageLimit` for staying at its stage.
    public init(client: SteamClientDriving, exitedChecks: Int = 3, runningCheckInterval: TimeInterval = 0,
                quietLimit: TimeInterval? = Self.quietLimit, stageLimit: TimeInterval? = Self.stageLimit,
                isHeavilyLoaded: @escaping @Sendable () -> Bool = { SystemLoad.read()?.isHeavy ?? false }) {
        self.client = client
        self.exitedChecks = exitedChecks
        self.runningCheckInterval = runningCheckInterval
        self.quietLimit = quietLimit
        self.stageLimit = stageLimit
        self.isHeavilyLoaded = isHeavilyLoaded
        let now = AwakeClock.now()
        lastLogActivity = now
        startedAt = now
        stageSince = now
        lastWaitingLog = now
        logWrites = client.logWrites()
        logger.notice("\(Self.waitingMarker)")
    }

    /// The logs Steam wrote in the last minute, most recent first: what a
    /// stalled Steam is busy with, for its report.
    public func busyLogs(now: Date = Date()) -> [String] {
        SteamLogFiles.recentlyWritten(logWrites, now: now, window: Self.waitingLogInterval)
    }

    /// Look once: what has happened since the last check, in order.
    /// `signedIn` and `exited` end a wait; what follows is the caller's.
    public mutating func check(now: Date = AwakeClock.now()) -> [Event] {
        var events: [Event] = []
        let writes = client.logWrites()
        let written = writes.filter { logWrites[$0.key] != $0.value }.map(\.key)
        if !written.isEmpty {
            logWrites = writes
            writtenSinceLine.formUnion(written)
            lastLogActivity = now
            if reportedQuiet, !reportedStuck {
                reportedQuiet = false
                logger.notice("[Sign-in] Steam is writing to its logs again")
                // Still slow if it's the stage that has held it up.
                if !reportedSlowStage { events.append(.active) }
            }
        }
        switch client.loginState() {
        case .signedIn:
            logger.notice("\(Self.signedInMarker) after \(Self.duration(now.timeIntervalSince(startedAt)))")
            return [.signedIn]
        case .needsCredentials(let reason) where !askedForSignIn:
            askedForSignIn = true
            logger.notice("[Sign-in] Steam is asking for credentials\(reason.map { " (\($0))" } ?? "")")
            events.append(.needsSignIn(reason: reason))
        case .pending, .needsCredentials:
            break
        }
        if !askedForSignIn, let next = startup.check(client) {
            // An update's download is a new stage four times a second; only
            // a new step is worth the normal log.
            if next.message != stage?.message {
                logger.notice("[Sign-in] \(next.message)")
            } else if let text = next.downloadText {
                logger.debug("[Sign-in] \(next.message): \(text)")
            }
            stage = next
            stageSince = now
            lastWebHelperCheck = nil
            events.append(.startup(next))
            if reportedSlowStage, !reportedStuck {
                reportedSlowStage = false
                if !reportedQuiet { events.append(.active) }
            }
        }
        if now.timeIntervalSince(lastRunningCheck) >= runningCheckInterval {
            lastRunningCheck = now
            missingChecks = client.isRunning() ? 0 : missingChecks + 1
            if missingChecks >= exitedChecks {
                missingChecks = 0
                logger.warning("[Sign-in] Steam isn't running any more")
                events.append(.exited)
            }
        }
        let quiet = now.timeIntervalSince(lastLogActivity)
        if now.timeIntervalSince(lastWaitingLog) >= Self.waitingLogInterval {
            lastWaitingLog = now
            let doing = askedForSignIn ? "waiting for someone to sign in" : (stage?.message ?? "Starting Steam")
            let which = writtenSinceLine.isEmpty ? "" : " (\(writtenSinceLine.sorted().joined(separator: ", ")))"
            writtenSinceLine = []
            let waited = Self.duration(now.timeIntervalSince(startedAt))
            logger.notice("[Sign-in] Still waiting after \(waited): \(doing); Steam's logs last changed \(Self.duration(quiet)) ago\(which)")
        }
        if !askedForSignIn, !reportedStuck, let limit = quietLimit, quiet >= limit / 2 {
            let factor = loadFactor(now: now)
            if !reportedQuiet, !reportedSlowStage, quiet >= limit / 2 * factor {
                reportedQuiet = true
                let stuckAt = lastLogActivity.addingTimeInterval(limit * factor)
                let untilStuck = Self.duration(stuckAt.timeIntervalSince(now))
                logger.notice("[Sign-in] Nothing in Steam's logs for \(Self.duration(quiet)): it counts as stuck in \(untilStuck) unless it writes something")
                events.append(.quiet(stuckAt: stuckAt))
            }
            if quiet >= limit * factor {
                reportedStuck = true
                logger.warning("[Sign-in] Steam looks stuck: nothing in its logs for \(Self.duration(quiet)), and it has neither signed in nor asked for credentials")
                events.append(.stuck(quietFor: quiet))
            }
        }
        events += checkStage(now: now)
        return events
    }

    /// Steam held at starting or connecting: its web helper due a look
    /// (`webHelperCheckAfter`), and for `stageLimit`, whatever its logs do,
    /// quiet at half, then stalled.
    private mutating func checkStage(now: Date) -> [Event] {
        guard !askedForSignIn, !reportedStuck else { return [] }
        let current = stage ?? .starting
        guard current == .starting || current == .connecting else { return [] }
        let held = now.timeIntervalSince(stageSince)
        var events: [Event] = []
        let checkDue = lastWebHelperCheck.map { now.timeIntervalSince($0) >= Self.webHelperCheckInterval } ?? true
        if held >= Self.webHelperCheckAfter, checkDue {
            lastWebHelperCheck = now
            events.append(.webHelperCheckDue)
        }
        guard let limit = stageLimit, held >= limit / 2 else { return events }
        let factor = loadFactor(now: now)
        if !reportedSlowStage, !reportedQuiet, held >= limit / 2 * factor {
            reportedSlowStage = true
            let stuckAt = stageSince.addingTimeInterval(limit * factor)
            let untilStuck = Self.duration(stuckAt.timeIntervalSince(now))
            logger.notice("[Sign-in] Steam has been at \"\(current.message)\" for \(Self.duration(held)): it counts as stuck in \(untilStuck) unless it gets further")
            events.append(.quiet(stuckAt: stuckAt))
        }
        if held >= limit * factor {
            reportedStuck = true
            let busy = busyLogs()
            let which = busy.isEmpty ? "none in the last minute" : busy.joined(separator: ", ")
            logger.warning("""
                [Sign-in] Steam looks stuck: at "\(current.message)" for \(Self.duration(held)) with its logs still changing (\(which)), \
                and it has neither signed in nor asked for credentials
                """)
            events.append(.stalled(stage: current, for: held))
        }
        return events
    }

    /// Steam has been started again after it exited: a new start, which may
    /// update it all over again.
    public mutating func restarted() {
        startup = SteamStartupWatch()
        stage = nil
        missingChecks = 0
        let now = AwakeClock.now()
        lastLogActivity = now
        startedAt = now
        stageSince = now
        lastWaitingLog = now
        reportedQuiet = false
        reportedStuck = false
        reportedSlowStage = false
        lastWebHelperCheck = nil
        logger.notice("[Sign-in] Steam started again")
    }

    /// Steam's deadlocked web helper was ended, and Steam starts a new one:
    /// its stage starts afresh, so it isn't counted stuck for the time the
    /// deadlock held it.
    public mutating func webHelperEnded(now: Date = AwakeClock.now()) {
        stageSince = now
        lastLogActivity = now
        lastWebHelperCheck = nil
        logger.notice("[Sign-in] Waiting for Steam's new web helper")
    }

    /// How much longer Steam gets for being quiet while the Mac is heavily
    /// loaded (`LoadingStage.heavyLoadFactor`). Read at most every 30 s, and
    /// only once Steam has been quiet for long enough for it to matter.
    private mutating func loadFactor(now: Date) -> TimeInterval {
        if heavyLoad.map({ now.timeIntervalSince($0.at) >= 30 }) ?? true {
            heavyLoad = (isHeavilyLoaded(), now)
        }
        return heavyLoad?.heavy == true ? LoadingStage.heavyLoadFactor : 1
    }

    /// "45s" or "3m 20s".
    static func duration(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        return whole < 60 ? "\(whole)s" : "\(whole / 60)m \(whole % 60)s"
    }
}
