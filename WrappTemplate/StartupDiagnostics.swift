//
//  StartupDiagnostics.swift
//  WrappTemplate
//
//  Captures a diagnostics bundle when a Wine game starts badly — no window
//  after a few seconds, a crash, a hang, Wine's launcher giving up before the
//  game appears, or the game quitting moments after its window does — so an
//  intermittent failure leaves evidence behind instead of only a log line.
//
//  The motivating case: Secrets Can Kill Remastered sometimes stalls while
//  Wine's Mac driver initialises, and if Direct3D isn't up ~10s in, the game
//  crashes on a null pointer. Whatever stalls it happens outside the game's own
//  output, so the bundle samples the process's native thread stacks and records
//  what the rest of the machine was doing at the time.
//
//  Costs nothing on a normal launch: the only work before a trigger is a timer
//  and a ring buffer of recent Wine output lines.
//
//  It also captures whenever the wrapp asks: when the loading window says the
//  launch may have failed (`stalled`, at any stage, Wine's desktop included),
//  when the game freezes once it runs (`frozen`, FreezeWatch), and when the wrapp is sent SIGUSR1 (`manual`) — which, sent twice a minute
//  apart, tells a launch that is stuck (the same stacks both times) from one
//  that is only slow.
//
//  Bundles land in ~/Library/Logs/SecondChance/diagnostics/<slug>-<time>-<reason>/
//  and the newest `maxBundles` are kept. SECOND_CHANCE_DIAGNOSTICS=0 turns this
//  off; SECOND_CHANCE_DIAG_SLOW_SECONDS changes the slow-start threshold.
//

import Foundation
import Logging
import SecondChanceKit
import Synchronization

/// `@unchecked Sendable`: every piece of mutable state is confined to `queue`.
nonisolated final class StartupDiagnostics: @unchecked Sendable {

    enum Reason: String {
        /// The game process is up but has no window after `slowSeconds`.
        case slowStart = "slow-start"
        /// Wine reported an unhandled exception in the game.
        case crash
        /// Still no window after `hangSeconds`.
        case hang
        /// The game exited without ever showing a window.
        case exitedBeforeWindow = "exited-before-window"
        /// Wine's launcher exited before the game's exe ever appeared: a
        /// missing exe, a DLL that won't load.
        case exitedBeforeGame = "exited-before-game"
        /// The game quit within `quickQuitSeconds` of its window appearing,
        /// as a game missing its data files does.
        case quitEarly = "quit-early"
        /// The loading window says the launch may have failed: no sign of
        /// progress for the stage's `stallAfter` (`LoadingClock`).
        case stalled
        /// Asked for, with SIGUSR1. Captured every time it is asked.
        case manual
        /// The game froze while it ran: no frame for a while, in front of
        /// the player (`FreezeWatch`). Captured at each freeze.
        case frozen
    }

    private let gameSlug: String
    private let gameTitle: String
    private let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.Diagnostics")
    private let queue = DispatchQueue(label: "au.gare.callum.second-chance.WrappTemplate.Diagnostics")

    private let enabled: Bool
    private let slowSeconds: Double
    private let hangSeconds: Double = 25
    private let quickQuitSeconds: Double = 15
    private let maxBundles = 10
    private let recentLineLimit = 300

    // State below is only touched on `queue`.
    private var launchTime = Date()
    private var gamePid: Int32?
    private var gameStartTime: Date?
    private var windowAppeared = false
    private var windowTime: Date?
    private var captured: Set<Reason> = []
    private var recentLines: [String] = []
    private var timers: [DispatchWorkItem] = []
    private var latestBundle: URL?
    private var latestReason: Reason?
    /// Entered while a bundle's slow part (samples, top, the system log) runs.
    private let capturing = DispatchGroup()

    /// The game's Wine: the session whose programs are sampled.
    private let wine: Wine
    /// What other modules add to each bundle, into its folder: Steam's logs.
    private let additions = Mutex<[@Sendable (URL) -> Void]>([])
    /// Where a sample showed a Wine program stuck for good on a thread
    /// suspended inside dyld (`WineLockCycle`): `game`, or `other` for
    /// another program of its session. Nil when none has.
    private let lockCycleWhere = Mutex<String?>(nil)

    init(gameSlug: String, gameTitle: String, wine: Wine) {
        self.gameSlug = gameSlug
        self.gameTitle = gameTitle
        self.wine = wine
        let env = ProcessInfo.processInfo.environment
        enabled = env["SECOND_CHANCE_DIAGNOSTICS"] != "0"
        slowSeconds = env["SECOND_CHANCE_DIAG_SLOW_SECONDS"].flatMap(Double.init) ?? 8
    }

    // MARK: - Events from the launcher

    /// Have every bundle from now on carry what `write` puts in its folder,
    /// called off the main thread as the bundle's slow part runs.
    func addToBundles(_ write: @escaping @Sendable (URL) -> Void) {
        additions.withLock { $0.append(write) }
    }

    /// Call when the Wine process is launched, before the game exe appears.
    func wineLaunched() {
        queue.async { self.launchTime = Date() }
    }

    /// Feed every line of Wine's stdout/stderr. Keeps a ring buffer for the
    /// bundle and triggers a crash capture on Wine's unhandled-exception line.
    func observe(line: String) {
        guard enabled else { return }
        queue.async {
            self.recentLines.append("\(Self.timestamp(Date())) \(line)")
            if self.recentLines.count > self.recentLineLimit {
                self.recentLines.removeFirst(self.recentLines.count - self.recentLineLimit)
            }
            if line.contains("Unhandled page fault")
                || line.contains("Unhandled exception")
                || line.contains("Unhandled stack overflow") {
                self.capture(.crash)
            }
        }
    }

    /// Capture a bundle now, for `reason`: `.stalled` or `.manual`.
    func captureNow(_ reason: Reason) {
        guard enabled else { return }
        queue.async { self.capture(reason) }
    }

    /// Capture a bundle now, for `reason`, and say where it is going, once
    /// its quick part is written (the slow part carries on): for a caller
    /// that records it, as the run marker does a freeze's. Nil when none
    /// was begun. Not on the main thread.
    /// `inside` puts the bundle in a folder of an earlier one, named
    /// `as`: a second look at a freeze, beside the first.
    func captureNowAndSayWhere(_ reason: Reason, inside parent: URL? = nil, as name: String? = nil) -> URL? {
        guard enabled else { return nil }
        return queue.sync { capture(reason, inside: parent.map { ($0, name ?? reason.rawValue) }) }
    }

    /// Call once the game's own process (not the wine launcher) is found.
    func gameStarted(pid: Int32) {
        guard enabled else { return }
        // A game on a heavily loaded Mac takes many times as long to show
        // its window; sampling every Wine process at the usual 8 s would only
        // add to the load, so the thresholds stretch as the loading window's do.
        let factor = SystemLoad.read()?.isHeavy == true ? LoadingStage.heavyLoadFactor : 1
        queue.async {
            self.gamePid = pid
            self.gameStartTime = Date()
            for (delay, reason) in [(self.slowSeconds * factor, Reason.slowStart), (self.hangSeconds * factor, Reason.hang)] {
                let item = DispatchWorkItem { [weak self] in
                    guard let self, !self.windowAppeared else { return }
                    self.capture(reason)
                }
                self.timers.append(item)
                self.queue.asyncAfter(deadline: .now() + delay, execute: item)
            }
        }
    }

    /// Call when the game's first window is detected.
    func gameWindowAppeared() {
        queue.async {
            self.windowAppeared = true
            self.windowTime = Date()
            self.timers.forEach { $0.cancel() }
            self.timers.removeAll()
        }
    }

    /// The most recent bundle this launch captured, if any.
    var lastBundle: URL? {
        queue.sync { latestBundle }
    }

    /// Why the most recent bundle was captured, if one was.
    var lastReason: Reason? {
        queue.sync { latestReason }
    }

    /// Whether any sample so far showed a program of the game's session stuck
    /// for good on a thread suspended inside dyld: `game` when it was the
    /// game, `other` when another program, nil when none. For a report's
    /// `wine_lock_cycle` tag.
    var lockCycle: String? {
        lockCycleWhere.withLock { $0 }
    }

    /// The most recent bundle, once every capture under way has finished —
    /// for a detailed failure report, which should carry the samples too.
    /// Bounded by the capture's own command timeouts.
    func bundleWhenComplete() async -> URL? {
        await withCheckedContinuation { continuation in
            // Through `queue` first, so a capture already queued (by
            // `gameExited`) has entered the group before we wait on it.
            queue.async {
                self.capturing.notify(queue: self.queue) {
                    continuation.resume(returning: self.latestBundle)
                }
            }
        }
    }

    /// Whether the game's first window was seen.
    var hasSeenWindow: Bool {
        queue.sync { windowAppeared }
    }

    /// Call when the game has exited. A quick quit that was asked for
    /// (`quitRequested`) is no sign of trouble, and is left uncaptured: the
    /// capture samples the session's programs, suspending each in turn,
    /// while they're ending: a Steam wrapp's session didn't end after one.
    func gameExited(exitCode: Int32, quitRequested: Bool = false) {
        guard enabled else { return }
        queue.async {
            self.timers.forEach { $0.cancel() }
            self.timers.removeAll()
            let note = "\(Self.timestamp(Date())) [diagnostics] game exited with code \(exitCode)"
            if self.gameStartTime == nil {
                self.recentLines.append(note)
                self.capture(.exitedBeforeGame)
            } else if !self.windowAppeared {
                self.recentLines.append(note)
                self.capture(.exitedBeforeWindow)
            } else if !quitRequested, let windowTime = self.windowTime, Date().timeIntervalSince(windowTime) < self.quickQuitSeconds {
                self.recentLines.append(note)
                self.capture(.quitEarly)
            }
        }
    }

    // MARK: - Capture

    /// Runs on `queue`. Each reason is captured at most once per launch,
    /// except `.manual`, captured whenever asked, and `.frozen`, at each
    /// freeze. Returns the bundle begun, if one was.
    @discardableResult
    private func capture(_ reason: Reason, inside parent: (folder: URL, name: String)? = nil) -> URL? {
        guard reason == .manual || reason == .frozen || !captured.contains(reason) else { return nil }
        captured.insert(reason)

        let now = Date()
        let dir: URL
        do {
            if let parent {
                dir = parent.folder.appendingPathComponent(parent.name, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } else {
                dir = try makeBundleDirectory(reason: reason, at: now)
            }
        } catch {
            logger.warning("[Diagnostics] could not create bundle directory: \(error)")
            return nil
        }
        if parent == nil {
            latestBundle = dir
            latestReason = reason
        }
        let sinceStart = gameStartTime.map { String(format: "%.1fs", now.timeIntervalSince($0)) } ?? "n/a"
        logger.error("[Diagnostics] \(reason.rawValue) (\(sinceStart) after game start) — capturing to \(dir.path)")

        // Snapshot the shared state now; the slow commands below don't touch it.
        let pid = gamePid
        let lines = recentLines
        let summary = """
            reason: \(reason.rawValue)
            game: \(gameTitle) (\(gameSlug))
            captured: \(Self.timestamp(now))
            wine launched: \(Self.timestamp(launchTime))
            game started: \(gameStartTime.map(Self.timestamp) ?? "not detected")
            since game start: \(sinceStart)
            game pid: \(pid.map(String.init) ?? "unknown")
            window appeared: \(windowAppeared)
            wrapp version: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")
            macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
            WINEDEBUG: \(ProcessInfo.processInfo.environment["SECOND_CHANCE_WINEDEBUG"].flatMap { $0.isEmpty ? nil : $0 } ?? Wine.defaultWineDebug)

            Files: sample.txt (thread stacks of the game process), sample-<name>-<pid>.txt
            (every other Wine process, sampled at the same moment), top.txt (CPU/memory),
            processes.txt, session.txt (display/lock/screen-sharing), log.txt (system
            log for the game process), wine-output.txt (last \(recentLineLimit) Wine lines),
            wrapp-log.txt (this launch's whole log so far, every level), for a game
            that needs Steam, steam-logs.txt (Steam's logs by when each was last written,
            and the end of the busiest), and lock-cycle.txt when a sample shows a program
            stuck for good on a thread suspended inside dyld.

            """
        write(summary, to: dir.appendingPathComponent("summary.txt"))
        write(lines.joined(separator: "\n") + "\n", to: dir.appendingPathComponent("wine-output.txt"))
        let wrappLog = LogStore.shared.snapshot().entries.map { LogFormatter.full(entry: $0) }
        write(wrappLog.joined(separator: "\n") + "\n", to: dir.appendingPathComponent("wrapp-log.txt"))

        // The slow part runs off `queue` so later lines and triggers still get in,
        // at .userInitiated: on a Mac with every core busy, which is when a
        // capture matters most, .utility work waits for seconds at a time.
        capturing.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { self.capturing.leave() }
            // The process list first: sampling takes seconds once symbolication
            // is counted, long enough for a crashing game to be gone by the end.
            let processList = self.runToString("/bin/ps", ["-A", "-o", "pid,ppid,pcpu,pmem,etime,comm"], timeout: 10)
            self.write(processList, to: dir.appendingPathComponent("processes.txt"))

            // Then top and the samples, all at once. Every Wine process of
            // the game's session is sampled, not just the game: a stalled
            // game is often waiting on another one (explorer.exe, a child it
            // launched, wineserver). Only its own session's: sampling stops a
            // process while it's read, and another wrapp's or a build's
            // wineserver, stopped like that, has killed that session's
            // programs (an integration run's build, beside a slow launch).
            var targets: [(pid: Int32, file: String)] = []
            if let pid { targets.append((pid, "sample.txt")) }
            for process in Self.sessionPrograms(of: self.wine) where process.pid != pid {
                let name = process.name.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
                targets.append((process.pid, "sample-\(name)-\(process.pid).txt"))
            }
            let group = DispatchGroup()
            for target in targets {
                DispatchQueue.global(qos: .userInitiated).async(group: group) {
                    self.run("/usr/bin/sample", [String(target.pid), "2", "-mayDie", "-file", dir.appendingPathComponent(target.file).path],
                             timeout: 30, into: dir.appendingPathComponent("sample-stdout-\(target.pid).txt"))
                }
            }
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                self.run("/usr/bin/top", ["-l", "2", "-s", "1", "-o", "cpu", "-n", "25", "-stats", "pid,command,cpu,mem,state"],
                         timeout: 15, into: dir.appendingPathComponent("top.txt"))
            }
            group.wait()
            self.checkLockCycles(in: dir, samples: targets, gamePid: pid)

            self.captureSession(into: dir.appendingPathComponent("session.txt"))
            for write in self.additions.withLock({ $0 }) { write(dir) }
            if let pid {
                self.run("/usr/bin/log", ["show", "--last", "60s", "--style", "compact", "--predicate", "processIdentifier == \(pid)"],
                         timeout: 45, into: dir.appendingPathComponent("log.txt"))
            }
            self.logger.error("[Diagnostics] \(reason.rawValue) bundle complete: \(dir.path)")
        }
        return dir
    }

    /// Look in each sample for a program stuck for good on a thread
    /// suspended inside dyld (`WineLockCycle`), which no wait gets it out
    /// of: say so in the log and in the bundle's `lock-cycle.txt`, and
    /// remember it for the report's tag. Off `queue`.
    private func checkLockCycles(in dir: URL, samples: [(pid: Int32, file: String)], gamePid: Int32?) {
        var found: [String] = []
        for sample in samples {
            let file = dir.appendingPathComponent(sample.file)
            let text: String
            do {
                text = try String(contentsOf: file, encoding: .utf8)
            } catch {
                // A process that exited before it could be sampled leaves none.
                logger.debug("[Diagnostics] no sample to check in \(sample.file): \(error.localizedDescription)")
                continue
            }
            let finding = WineLockCycle.analyse(sample: text)
            guard finding.isDeadlock else { continue }
            logger.error("""
                [Diagnostics] \(sample.file) (pid \(sample.pid)) is stuck for good on a thread suspended inside dyld \
                (\(finding)): docs/wine.md#steams-web-helper-deadlock
                """)
            found.append("\(sample.file) (pid \(sample.pid)): \(finding)")
            let place = sample.pid == gamePid ? "game" : "other"
            lockCycleWhere.withLock { current in
                if current != "game" { current = place }
            }
        }
        guard !found.isEmpty else { return }
        write("""
            Stuck for good on a thread suspended inside dyld (docs/wine.md#steams-web-helper-deadlock):
            \(found.joined(separator: "\n"))

            """, to: dir.appendingPathComponent("lock-cycle.txt"))
    }

    /// The Wine processes of `wine`'s session: its prefix's programs, and
    /// what runs from its own Wine's folder (wineserver, which works in a
    /// folder of Wine's own).
    nonisolated static func sessionPrograms(of wine: Wine, in processes: ProcessList? = ProcessList.current()) -> [ProcessList.Entry] {
        guard let processes else { return [] }
        let inPrefix = Set(wine.server.programs(in: processes).map(\.pid))
        // `WINE` is <Wine's folder>/bin/wine.
        let wineFolder = wine.variables["WINE"].map { URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent().path + "/" }
        return processes.wine.filter { entry in
            inPrefix.contains(entry.pid) || wineFolder.map { entry.command.contains($0) } == true
        }
    }

    /// A freeze's own page in its bundle, `freeze.txt`: the Mac's state as
    /// the freeze was found (load, memory, heat, power), the controllers
    /// connected, and the minute before it second by second (`history`,
    /// FreezeWatch's). Not on the main thread: it runs a few commands.
    func writeFreezeState(into dir: URL, quiet: TimeInterval, history: String, controllers: String) {
        let info = ProcessInfo.processInfo
        let thermal = switch info.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        let loadAverage = runToString("/usr/sbin/sysctl", ["-n", "vm.loadavg"], timeout: 5).trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = [
            "The game drew nothing for \(Int(quiet)) s while in front of the player (FreezeWatch).",
            "",
            "== controllers connected",
            controllers,
            "",
            "== the Mac",
            "load: \(SystemLoad.read()?.summary ?? "couldn't be read")",
            "load average: \(loadAverage)",
            "thermal state: \(thermal)",
            "low power mode: \(info.isLowPowerModeEnabled ? "on" : "off")",
            "App Nap: off for the wrapp for its whole run (ProcessInfo.beginActivity); the game's process is Wine's to say",
            "physical memory: \(info.physicalMemory >> 30) GB",
            "",
            "== memory pressure",
            runToString("/usr/bin/memory_pressure", ["-Q"], timeout: 10),
            "== vm_stat",
            runToString("/usr/bin/vm_stat", [], timeout: 5),
            "== the last minute, second by second",
            history,
        ]
        write(lines.joined(separator: "\n"), to: dir.appendingPathComponent("freeze.txt"))
    }

    private func captureSession(into file: URL) {
        var text = ""
        text += "== load average\n" + runToString("/usr/sbin/sysctl", ["-n", "vm.loadavg"], timeout: 5)
        text += "\n== memory pressure\n" + runToString("/usr/bin/memory_pressure", ["-Q"], timeout: 10)
        text += "\n== thermal\n" + runToString("/usr/bin/pmset", ["-g", "therm"], timeout: 5)
        let ioreg = runToString("/usr/sbin/ioreg", ["-n", "Root", "-d1", "-a"], timeout: 5)
        text += "\n== screen locked: \(ioreg.contains("<key>CGSSessionScreenIsLocked</key>"))\n"
        let screenSharing = runToString("/usr/bin/pgrep", ["-x", "screensharingd"], timeout: 5)
        text += "== screen sharing active: \(!screenSharing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)\n"
        text += "\n== displays\n" + runToString("/usr/sbin/system_profiler", ["SPDisplaysDataType"], timeout: 20)
        write(text, to: file)
    }

    // MARK: - Helpers

    private func makeBundleDirectory(reason: Reason, at date: Date) throws -> URL {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SecondChance/diagnostics", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        prune(base)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dir = base.appendingPathComponent("\(gameSlug)-\(formatter.string(from: date))-\(reason.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Keep the newest `maxBundles - 1`, making room for the one about to be
    /// written — but none from the last 15 minutes, which may be another
    /// game's, still being written while several start at once. Only bundles
    /// (folders) count: a file here is someone else's, such as a sample of Big
    /// Fish's Game Manager, which keeps its own.
    private func prune(_ base: URL) {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey])
        else { return }
        let entries = all.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let created = { (url: URL) in (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        let sorted = entries.sorted { created($0) > created($1) }
        let recent = Date().addingTimeInterval(-15 * 60)
        for old in sorted.dropFirst(maxBundles - 1) where created(old) < recent {
            do {
                try fm.removeItem(at: old)
            } catch {
                logger.warning("[Diagnostics] could not prune \(old.lastPathComponent): \(error)")
            }
        }
    }

    private func write(_ text: String, to file: URL) {
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            logger.warning("[Diagnostics] could not write \(file.lastPathComponent): \(error)")
        }
    }

    private func run(_ path: String, _ args: [String], timeout: TimeInterval, into file: URL) {
        write(runToString(path, args, timeout: timeout), to: file)
    }

    /// Runs a command, killing it after `timeout`; returns stdout+stderr.
    private func runToString(_ path: String, _ args: [String], timeout: TimeInterval) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return "failed to run \(path): \(error)\n"
        }
        // Drain while it runs so a large output can't fill the pipe and block
        // it, keeping what has come so far for one that has to be given up on.
        let output = Mutex(Data())
        let drained = DispatchSemaphore(value: 0)
        let reader = Thread {
            while case let data = pipe.fileHandleForReading.availableData, !data.isEmpty {
                output.withLock { $0.append(data) }
            }
            drained.signal()
        }
        reader.name = "diagnostics reader"
        reader.qualityOfService = .userInitiated
        reader.start()

        var note = ""
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 2)
            note = "\n[timed out after \(Int(timeout))s]\n"
        }
        // Not waited for without a limit: a `ps` the kernel holds up can't be
        // killed, and its output ends only when it does. Captures once stopped
        // there for good, with no samples taken.
        if drained.wait(timeout: .now() + 2) == .timedOut { note += "\n[its output hadn't ended]\n" }
        return String(decoding: output.withLock { $0 }, as: UTF8.self) + note
    }

    /// Made once: this runs for every line Wine prints.
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private static func timestamp(_ date: Date) -> String {
        timestampFormatter.string(from: date)
    }
}
