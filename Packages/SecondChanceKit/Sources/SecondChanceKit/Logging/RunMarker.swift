//
//  RunMarker.swift
//  SecondChanceKit
//
//  A file a wrapp keeps for as long as it runs, and removes on every way
//  out it takes itself, so that one left behind says the run was ended from
//  outside: Force Quit, which is SIGKILL and runs nothing of ours, or macOS
//  killing it. It holds what a report of that run needs — when it began, on
//  which boot, its log, and how the game was doing (frozen since when, with
//  which diagnostics bundle) — kept up to date as that changes, so a run
//  killed while the game was frozen says so at the next start.
//
//  At the next start the wrapp reads what earlier runs left (`leftovers`)
//  and decides what each was (`verdict`): one from an earlier boot ended
//  with the Mac (a power cut, a panic, a forced restart), not with anything
//  of ours, and is only logged; one that crashed is the crash reports'
//  (Sentry's, or `CrashMarker`'s); one whose freeze was already reported,
//  or that couldn't report at all, is let go. The rest were killed, and are
//  reported. docs/failure-reports.md#a-run-that-was-killed

import Foundation
import Logging
import Synchronization

nonisolated public struct RunMarker: Codable, Equatable, Sendable {
    /// How the game was doing, as far as the wrapp knew.
    public enum State: String, Codable, Sendable {
        /// Starting: the game's window hadn't come yet.
        case starting
        /// Running, its window up.
        case playing
        /// Frozen (`FreezeJudge`): no frame for a while, in view.
        case frozen
    }

    /// The wrapp's process.
    public var pid: Int32
    /// When that process started, as the kernel says: with `pid`, which
    /// process this is, as a pid alone is used again.
    public var processStarted: Date
    /// The boot it ran in.
    public var boot: BootIdentity
    /// When the run began.
    public var started: Date
    /// The game's slug, engine and source, for the report.
    public var game: String
    public var engine: String?
    public var source: String?
    /// The run's log.
    public var log: String?
    /// Whether that run could send a report (`FailureReporter.isEnabled`):
    /// one that couldn't (a Debug build, a test) isn't reported later
    /// either.
    public var canReport: Bool
    public var state: State
    /// When the game froze, and the bundle captured then.
    public var frozenSince: Date?
    public var diagnostics: String?
    /// A report of this run has gone already: its freeze, at a quit.
    public var reported = false
    /// The game controllers connected, as a report's tag says them
    /// (`GameControllers.reportTag`): ids and how each is connected.
    public var controllers: String?

    public init(pid: Int32 = getpid(), processStarted: Date? = nil, boot: BootIdentity = .current(),
                started: Date = Date(), game: String, engine: String? = nil, source: String? = nil,
                log: String? = nil, canReport: Bool, state: State = .starting) {
        self.pid = pid
        self.processStarted = processStarted ?? Self.startTime(of: pid) ?? started
        self.boot = boot
        self.started = started
        self.game = game
        self.engine = engine
        self.source = source
        self.log = log
        self.canReport = canReport
        self.state = state
    }

    // MARK: Judging one left behind

    /// What a marker left behind says about its run.
    public enum Verdict: Equatable, Sendable {
        /// Its process is still running: another copy of the wrapp.
        case running
        /// It ran in an earlier boot, which ended under it: nothing of ours.
        case earlierBoot
        /// It couldn't report (reporting was off in that run).
        case couldNotReport
        /// Its failure has been reported already.
        case alreadyReported
        /// It crashed, as macOS's crash report says: the crash reports' to report.
        case crashed(URL)
        /// It was killed: Force Quit, or macOS.
        case killed
    }

    /// What became of this marker's run, judged in `boot`; `isRunning` says
    /// whether a pid that started when given is running still, and
    /// `crashReport` finds macOS's crash report of a pid written since a
    /// time.
    public func verdict(in boot: BootIdentity = .current(),
                        isRunning: (Int32, Date) -> Bool = RunMarker.isRunning,
                        crashReport: (Int32, Date) -> URL? = CrashMarker.crashReport(ofPid:after:)) -> Verdict {
        guard self.boot.isSame(as: boot) else { return .earlierBoot }
        if isRunning(pid, processStarted) { return .running }
        if let report = crashReport(pid, started) { return .crashed(report) }
        if !canReport { return .couldNotReport }
        if reported { return .alreadyReported }
        return .killed
    }

    // MARK: The kernel's view

    /// When process `pid` started, as the kernel says; nil if there's none.
    public static func startTime(of pid: Int32) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }

    /// Whether `pid` runs still as the process that started at `started`.
    public static func isRunning(_ pid: Int32, started: Date) -> Bool {
        guard let now = startTime(of: pid) else { return false }
        return abs(now.timeIntervalSince(started)) < 1
    }
}

/// Which boot of the Mac: its session's UUID, which macOS makes afresh at
/// each boot, and the boot's time, which the wall clock's corrections can
/// move a little, for a Mac that can't give the UUID.
nonisolated public struct BootIdentity: Codable, Equatable, Sendable {
    public var session: String?
    public var time: Date

    public init(session: String?, time: Date) {
        self.session = session
        self.time = time
    }

    /// This boot.
    public static func current() -> BootIdentity {
        BootIdentity(session: sessionUUID(), time: bootTime() ?? .distantPast)
    }

    /// Whether `other` is the same boot: by the UUID when both have one,
    /// else by the time, within what the clock's corrections move it (a
    /// restart, by contrast, takes longer than that).
    public func isSame(as other: BootIdentity) -> Bool {
        if let session, let theirs = other.session { return session == theirs }
        return abs(time.timeIntervalSince(other.time)) < 5
    }

    /// `kern.bootsessionuuid`.
    static func sessionUUID() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return text.isEmpty ? nil : text
    }

    /// `kern.boottime`.
    static func bootTime() -> Date? {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000)
    }
}

/// This run's marker, in a folder of the program's own (beside its launch
/// logs), as `run-<pid>.json`: removed by every exit the process takes
/// itself (`exit`, which AppKit's quit ends in too, runs `atexit`'s
/// handlers), left by a kill or a crash.
nonisolated public final class RunMarkerFile: Sendable {
    public let url: URL
    private let marker: Mutex<RunMarker>
    private static let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.RunMarker")

    /// The file this run's marker would be in, in `directory`.
    public static func url(in directory: URL, pid: Int32 = getpid()) -> URL {
        directory.appendingPathComponent("run-\(pid).json")
    }

    /// Write `marker` in `directory`, and remove it whenever the process
    /// exits by its own hand.
    public init(_ marker: RunMarker, in directory: URL) {
        url = Self.url(in: directory, pid: marker.pid)
        self.marker = Mutex(marker)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            Self.logger.warning("[Run marker] Can't make \(directory.path): \(error.localizedDescription)")
        }
        write(marker)
        Self.removeAtExit(url)
    }

    /// The marker as it stands.
    public var current: RunMarker { marker.withLock { $0 } }

    /// Change the marker, and write it at once: a kill can come any moment.
    public func update(_ change: (inout RunMarker) -> Void) {
        let updated = marker.withLock { marker in
            change(&marker)
            return marker
        }
        write(updated)
    }

    /// Remove it now: the run is ending as it should.
    public func remove() {
        Self.remove(url)
    }

    private func write(_ marker: RunMarker) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(marker).write(to: url, options: .atomic)
        } catch {
            Self.logger.warning("[Run marker] Couldn't write \(url.path): \(error.localizedDescription)")
        }
    }

    /// The markers earlier runs left in `directory`, by their files, other
    /// than this process's own. A file that can't be read is passed over
    /// (and logged); the caller removes what it has dealt with.
    public static func leftovers(in directory: URL, excluding pid: Int32 = getpid()) -> [(url: URL, marker: RunMarker)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.lastPathComponent.hasPrefix("run-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                do {
                    let marker = try decoder.decode(RunMarker.self, from: Data(contentsOf: url))
                    return marker.pid == pid ? nil : (url, marker)
                } catch {
                    logger.warning("[Run marker] Can't read \(url.lastPathComponent), so it's removed: \(error.localizedDescription)")
                    remove(url)
                    return nil
                }
            }
    }

    public static func remove(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            // Gone already.
        } catch {
            logger.warning("[Run marker] Couldn't remove \(url.path): \(error.localizedDescription)")
        }
    }

    // MARK: At exit

    /// The marker `exit` removes: a C path, as an `atexit` handler can
    /// capture nothing.
    private static let atExitPath = Mutex<String?>(nil)
    private static let atExitInstalled = Atomic<Bool>(false)

    private static func removeAtExit(_ url: URL) {
        atExitPath.withLock { $0 = url.path }
        guard !atExitInstalled.exchange(true, ordering: .relaxed) else { return }
        atexit {
            guard let path = RunMarkerFile.atExitPath.withLock({ $0 }) else { return }
            unlink(path)
        }
    }
}
