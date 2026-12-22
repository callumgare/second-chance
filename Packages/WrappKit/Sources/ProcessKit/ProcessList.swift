//
//  ProcessList.swift
//  ProcessKit
//
//  Every process running at one moment, as `ps` lists it, or this user's
//  alone, as the kernel lists them, while `ps` is held up.

import Darwin
import Foundation
import Logging
import Synchronization
import WrappLogging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.ProcessList")

/// Every process running at one moment, as `ps` lists it: where Second
/// Chance, the wrapp and WrappPuppeteer ask what is running, and the one
/// place that says which processes are Wine's. While `ps` is held up, this
/// user's processes alone, read from the kernel one by one (`onlyMine`).
nonisolated public struct ProcessList: Sendable {
    nonisolated public struct Entry: Sendable, Hashable {
        public let pid: pid_t
        public let parent: pid_t
        /// Recent CPU use, as `ps`'s `pcpu`: 100 is one core.
        public let cpuPercent: Double
        /// CPU time used so far, in seconds.
        public let cpuSeconds: Double
        /// How long it has been running, in seconds.
        public let elapsedSeconds: Double
        /// `ps`'s `comm`: the executable's path, or for a Windows program
        /// under Wine 10, its Windows path (`ProcessName`).
        public let command: String
        /// The user it runs as; nil when the listing didn't say, which counts
        /// as this process's user.
        public let uid: uid_t?

        public init(pid: pid_t, parent: pid_t = 1, cpuPercent: Double = 0, cpuSeconds: Double = 0,
                    elapsedSeconds: Double = 0, command: String, uid: uid_t? = nil) {
            self.pid = pid
            self.parent = parent
            self.cpuPercent = cpuPercent
            self.cpuSeconds = cpuSeconds
            self.elapsedSeconds = elapsedSeconds
            self.command = command
            self.uid = uid
        }

        /// Whether it runs as the same user as this process. A Mac can have
        /// several users logged in at once (another user's background login, say),
        /// each running games of their own: those are never this process's
        /// game, its Wine, or a sign its launch is progressing.
        public var isMine: Bool { uid.map { $0 == getuid() } ?? true }

        /// The executable's file name: "Game.exe", "wineserver".
        public var name: String { ProcessName.executable(fromPSCommand: command) }

        /// Whether it is one of Wine's (`ProcessList.isWine`).
        public var isWine: Bool { ProcessList.isWine(command: command) }
    }

    public let entries: [Entry]
    /// Whether it holds only this user's processes, read one by one while
    /// `ps` was held up, with no CPU percentages: everything asking about
    /// this user's processes can use it, but not the Mac's load.
    public let onlyMine: Bool
    /// Each process's parent, by pid.
    private let parents: [pid_t: pid_t]

    public init(entries: [Entry], onlyMine: Bool = false) {
        self.entries = entries
        self.onlyMine = onlyMine
        parents = Dictionary(entries.map { ($0.pid, $0.parent) }) { first, _ in first }
    }

    /// The last listing taken, and when: what `recent(maxAge:)` reuses.
    private static let latest = Mutex<(list: ProcessList, at: ContinuousClock.Instant)?>(nil)

    /// A listing no older than `maxAge`: the last one taken, if it's new
    /// enough, else a fresh one. For what samples every few seconds (the
    /// load, the game's process tree, an install's stall watch): while a
    /// launch's activity monitor lists every second, they share its
    /// listings rather than each running `ps` on a Mac that is often busy.
    public static func recent(maxAge: Duration) -> ProcessList? {
        if let latest = latest.withLock({ $0 }), ContinuousClock.now - latest.at <= maxAge {
            return latest.list
        }
        return current()
    }

    /// How long `ps` may take before a listing is given up on. It takes a
    /// tenth of a second, but blocks on any process the kernel is busy with:
    /// on a Mac where something crashed every few seconds (another login's
    /// `dtarbiter`), every `ps` stalled for a minute while ReportCrash took
    /// each corpse apart, and a wrapp waiting on one never saw its game start.
    public static let psTimeLimit: Duration = .seconds(5)

    /// How long after `ps` is given up on listings come straight from the
    /// kernel, before `ps` is tried again.
    static let psRestTime: Duration = .seconds(30)

    /// Until when `ps` is left alone, having been given up on.
    private static let psHeldUpUntil = Mutex<ContinuousClock.Instant?>(nil)

    /// A fresh listing, from `ps`. When `ps` takes longer than `psTimeLimit`,
    /// it's given up on for `psRestTime`, and meanwhile this user's processes
    /// are listed from the kernel instead (`mine()`), which doesn't wait where
    /// `ps` does. Nil when neither can be had, so a caller that polls tries
    /// again.
    public static func current() -> ProcessList? {
        let taken = ContinuousClock.now
        if let until = psHeldUpUntil.withLock({ $0 }), taken < until { return mineAsLatest(taken: taken) }
        guard let list = listedByPS() else {
            psHeldUpUntil.withLock { $0 = ContinuousClock.now + psRestTime }
            return mineAsLatest(taken: taken)
        }
        psHeldUpUntil.withLock { $0 = nil }
        latest.withLock { $0 = (list, taken) }
        return list
    }

    private static func mineAsLatest(taken: ContinuousClock.Instant) -> ProcessList? {
        guard let list = mine() else { return nil }
        latest.withLock { $0 = (list, taken) }
        return list
    }

    /// Every process, from `ps`; nil when it couldn't be run or was given up on.
    private static func listedByPS() -> ProcessList? {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-A", "-o", "pid=,ppid=,uid=,pcpu=,time=,etime=,comm="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        ps.terminationHandler = { _ in exited.signal() }
        do {
            try ps.run()
        } catch {
            logger.warning("[ProcessList] Couldn't run ps: \(error)")
            return nil
        }
        // Read on a thread of its own, as the list can be bigger than the
        // pipe's buffer, while this one waits no longer than the limit.
        let output = Mutex<Data?>(nil)
        let read = DispatchSemaphore(value: 0)
        let reading = pipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            let data = reading.readDataToEndOfFile()
            // Closed now, not when the handle is freed: freed on this queue's
            // thread, it lingered, and every listing's pipe, grown to 64 KB
            // by a whole Mac's processes, stayed open with it. Run every
            // second or so, they held megabytes of the Mac's 16 MB of pipe
            // memory (docs/logging.md#subprocess-output).
            do { try reading.close() } catch { logger.debug("[ProcessList] Couldn't close ps's pipe: \(error)") }
            output.withLock { $0 = data }
            read.signal()
        }
        let limit = psTimeLimit.components
        let deadline = DispatchTime.now() + Double(limit.seconds) + Double(limit.attoseconds) / 1e18
        guard exited.wait(timeout: deadline) == .success, read.wait(timeout: deadline) == .success else {
            // Killed, the reader's end comes when the kernel lets it go.
            kill(ps.processIdentifier, SIGKILL)
            logger.warning("""
                [ProcessList] ps took longer than \(psTimeLimit) and was given up on: the kernel is holding up \
                process listings, so this user's processes are listed one by one for \(psRestTime)
                """)
            return nil
        }
        return ProcessList(psOutput: String(decoding: output.withLock { $0 } ?? Data(), as: UTF8.self))
    }

    /// This user's processes, read from the kernel one at a time: its list of
    /// pids, then each one's parent, user, start, CPU time and command. `ps`
    /// asks the kernel for every process at once, which waits behind a
    /// process the kernel is busy with (seconds to minutes on a loaded Mac:
    /// docs/wrapp-launch.md#under-load), where these questions don't. Another
    /// user's processes are left out, as their CPU time and command can't be
    /// read without being root; so are CPU percentages, which only `ps` has.
    static func mine() -> ProcessList? {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let listed = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard listed > 0 else { return nil }
        let me = getuid()
        let now = Date().timeIntervalSince1970
        let entries = pids.prefix(Int(listed)).compactMap { pid -> Entry? in
            guard pid > 0 else { return nil }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == me else { return nil }
            let started = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6
            let name = withUnsafeBytes(of: info.pbi_comm) { raw in
                raw.bindMemory(to: CChar.self).baseAddress.map { String(cString: $0) } ?? ""
            }
            return Entry(pid: pid, parent: pid_t(info.pbi_ppid), cpuSeconds: cpuSeconds(of: pid) ?? 0,
                         elapsedSeconds: max(0, now - started), command: firstArgument(of: pid) ?? name, uid: me)
        }
        return ProcessList(entries: entries, onlyMine: true)
    }

    /// `pid`'s `argv[0]`, which is what `ps` shows as its `comm`: for a
    /// Windows program under Wine, its Windows path. Nil when it can't be
    /// read (gone, or another user's).
    static func firstArgument(of pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        // argc, then the executable's path, then padding, then argv[0].
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        guard index < size else { return nil }
        let end = buffer[index..<size].firstIndex(of: 0) ?? size
        let argument = String(decoding: buffer[index..<end], as: UTF8.self)
        return argument.isEmpty ? nil : argument
    }

    /// The CPU time `pid` has used, in seconds; nil if it can't be read
    /// (gone, or another user's). The kernel counts it in ticks of the Mac's
    /// timebase, `hw.tbfrequency` a second; Mach's own conversion won't do,
    /// as under Rosetta it says the ticks are nanoseconds when they aren't.
    public static func cpuSeconds(of pid: pid_t) -> Double? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard result == 0, ticksPerSecond > 0 else { return nil }
        return Double(usage.ri_user_time + usage.ri_system_time) / ticksPerSecond
    }

    /// `hw.tbfrequency`: 24 MHz on Apple silicon, natively and under
    /// Rosetta alike; a billion on an Intel Mac, whose ticks are nanoseconds.
    static let ticksPerSecond: Double = {
        var frequency: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.tbfrequency", &frequency, &size, nil, 0) == 0 else { return 0 }
        return Double(frequency)
    }()

    /// From `ps -A -o pid=,ppid=,uid=,pcpu=,time=,etime=,comm=`. The command
    /// is last because it can hold spaces. A line without the `uid` column
    /// (`pid=,ppid=,pcpu=,…`) is read too, as this user's.
    init(psOutput: String) {
        self.init(entries: psOutput.split(whereSeparator: \.isNewline).compactMap(Self.entry(fromPSLine:)))
    }

    private static func entry(fromPSLine line: Substring) -> Entry? {
        let fields = line.split(separator: " ", maxSplits: 6, omittingEmptySubsequences: true)
        // A uid is a whole number; a CPU percentage, in the same place
        // without one, always has a decimal point.
        let hasUID = fields.count == 7 && uid_t(fields[2]) != nil
        let rest = hasUID ? Array(fields[3...]) : Array(line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true).dropFirst(2))
        guard fields.count >= 6, rest.count == 4, let pid = pid_t(fields[0]), let parent = pid_t(fields[1]),
              let cpuPercent = Double(rest[0]), let cpuSeconds = seconds(fromPSTime: String(rest[1])),
              let elapsedSeconds = seconds(fromPSTime: String(rest[2])) else { return nil }
        return Entry(pid: pid, parent: parent, cpuPercent: cpuPercent, cpuSeconds: cpuSeconds,
                     elapsedSeconds: elapsedSeconds, command: String(rest[3]), uid: hasUID ? uid_t(fields[2]) : nil)
    }

    /// Wine's processes, the game among them: this user's only.
    public var wine: [Entry] { entries.filter { $0.isWine && $0.isMine } }

    /// The processes whose executable is `name`, compared without case: this
    /// user's only, so another user's game of the same name is never taken
    /// for ours.
    public func named(_ name: String) -> [Entry] {
        let wanted = name.lowercased()
        return entries.filter { $0.isMine && $0.name.lowercased() == wanted }
    }

    /// Whether `pid` is `ancestor`, or was started by it or by something it
    /// started.
    public func descends(_ pid: pid_t, from ancestor: pid_t) -> Bool {
        var next: pid_t? = pid
        var steps = 0
        while let current = next, current > 1, steps < 64 {
            if current == ancestor { return true }
            next = parents[current]
            steps += 1
        }
        return false
    }

    /// Whether a process named `name` (compared without case: "steam.exe")
    /// is running. True when no listing can be had, so a caller waiting for one
    /// to go doesn't give up on a failed check.
    public static func isRunning(_ name: String) -> Bool {
        current().map { !$0.named(name).isEmpty } ?? true
    }

    /// Wine's own processes: the loader and server, and every Windows program
    /// it runs (named by its `.exe`, or from a `winetemp-` directory).
    public static func isWine(command: String) -> Bool {
        ProcessName.executable(fromPSCommand: command).lowercased().hasSuffix(".exe")
            || command.contains("/winetemp-")
            || command.contains("/wine/bin/")
            || command.contains("/wine/lib/")
    }

    /// `ps`'s `time` and `etime`: "[[dd-]hh:]mm:ss[.cc]".
    public static func seconds(fromPSTime text: String) -> Double? {
        var rest = Substring(text)
        var days = 0.0
        if let dash = rest.firstIndex(of: "-") {
            guard let value = Double(rest[..<dash]) else { return nil }
            days = value
            rest = rest[rest.index(after: dash)...]
        }
        var seconds = 0.0
        for part in rest.split(separator: ":") {
            guard let value = Double(part) else { return nil }
            seconds = seconds * 60 + value
        }
        return days * 86_400 + seconds
    }
}

nonisolated extension ProcessList {
    /// The folder `pid` is working in, as the kernel has it (symlinks
    /// resolved); nil when it can't be read: gone, or another user's.
    public static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw -> String? in
            guard let base = raw.bindMemory(to: CChar.self).baseAddress else { return nil }
            let path = String(cString: base)
            return path.isEmpty ? nil : path
        }
    }
}
