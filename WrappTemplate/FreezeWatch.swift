//
//  FreezeWatch.swift
//  WrappTemplate
//
//  Watches a running game for a freeze: once a second it reads the game's
//  frame clock (`FrameClock`, kept by its quit watch helper) and whether the
//  game is in front of the player, and has `FreezeJudge` decide. Armed only
//  for a game whose frames say it's alive, one drawing with Direct3D
//  (`Wine.inProcessHelperVariables`). docs/wrapp-launch.md#a-game-that-freezes

import AppKit
import CoreGraphics
import Foundation
import Logging
import SecondChanceKit

@MainActor final class FreezeWatch {
    private let clock: FrameClock
    /// Whether the game is in front of the player now: its window shown,
    /// not minimised or hidden, its app the active one, with no dialog of
    /// its own over it.
    private let gameInView: () -> Bool
    private var judge = FreezeJudge()
    private var timer: Timer?
    /// The load as last read, and when (uptime): read only when the judge
    /// needs it, off the main thread, as `ps` can take seconds.
    private var load: (heavy: Bool, at: TimeInterval)?
    private var readingLoad = false
    private var wakeObservers: [NSObjectProtocol] = []
    /// Until when (uptime) the game counts as out of view, after the Mac
    /// or its display wakes: it takes a moment to draw again.
    private var outOfViewUntil: TimeInterval = 0
    private let logger = Logger(label: "au.gare.callum.second-chance.WrappTemplate.FreezeWatch")

    /// The game's process and Wine's server, whose CPU each tick samples
    /// for the history; set as they're found.
    var gamePid: pid_t?
    var serverPid: pid_t?
    /// The last `historyLength` ticks: what a freeze's diagnostics show of
    /// how the game got there, slowing to a stop or stopping dead.
    private var history: [Sample] = []
    static let historyLength = 60

    /// One tick's look.
    struct Sample {
        let at: TimeInterval
        let reading: FrameClock.Reading?
        let inView: Bool
        /// CPU seconds each has used so far.
        let gameCPU: TimeInterval?
        let serverCPU: TimeInterval?
    }

    /// Told when the game froze, with how long it had drawn nothing.
    var onFroze: ((TimeInterval) -> Void)?
    /// Told when it drew again, with how long it had been frozen.
    var onResumed: ((TimeInterval) -> Void)?

    init(clock: FrameClock, gameInView: @escaping () -> Bool) {
        self.clock = clock
        self.gameInView = gameInView
    }

    /// Whether the game is frozen now.
    var isFrozen: Bool { judge.isFrozen }

    /// How long it has been frozen; nil when it isn't.
    var frozenFor: TimeInterval? { judge.frozenFor(at: FrameClock.now()) }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            wakeObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.outOfViewUntil = FrameClock.now() + 5 }
            })
        }
        logger.notice("[Freeze] Watching the game's frames: no frame for \(Int(judge.quietAfter)) s while it's in front counts as frozen")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for observer in wakeObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        wakeObservers = []
    }

    private func tick() {
        let now = FrameClock.now()
        let inView = now >= outOfViewUntil && ScreenState.blockedReason() == nil && gameInView()
        let heavy = load.flatMap { now - $0.at < 30 ? $0.heavy : nil }
        let reading = clock.read()
        history.append(Sample(at: now, reading: reading, inView: inView,
                              gameCPU: gamePid.flatMap(Self.cpuSeconds), serverCPU: serverPid.flatMap(Self.cpuSeconds)))
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
        let event = judge.tick(now: now, reading: reading, inView: inView, heavyLoad: heavy)
        if judge.needsLoad { readLoad() }
        switch event {
        case .froze(let quiet)?:
            let busy = heavy == true ? " (the Mac is heavily loaded)" : ""
            logger.error("[Freeze] The game has drawn nothing for \(Int(quiet)) s while in front of the player\(busy): it seems frozen")
            onFroze?(quiet)
        case .resumed(let frozen)?:
            logger.notice("[Freeze] The game is drawing again, after \(Int(frozen)) s")
            onResumed?(frozen)
        case nil:
            break
        }
    }

    private func readLoad() {
        guard !readingLoad, load.map({ FrameClock.now() - $0.at >= 10 }) ?? true else { return }
        readingLoad = true
        Task.detached(priority: .userInitiated) {
            let heavy = SystemLoad.read()?.isHeavy
            await MainActor.run {
                self.readingLoad = false
                if let heavy { self.load = (heavy, FrameClock.now()) }
            }
        }
    }

    // MARK: What led up to it

    /// The last minute, second by second, for a freeze's diagnostics: the
    /// frames each second (so a slowing game reads apart from one that
    /// stopped dead), the game's and Wine's server's CPU, and whether the
    /// game was in view; then the last frame and the thread that presented it.
    func historyText() -> String {
        let now = FrameClock.now()
        var lines = ["seconds ago  frames  fps   game CPU  wineserver CPU  in view"]
        for (previous, sample) in zip(history, history.dropFirst()) {
            let span = max(sample.at - previous.at, 0.001)
            let frames = sample.reading.map { reading in
                Int(reading.frames) - Int(previous.reading?.frames ?? reading.frames)
            }
            func cores(_ path: KeyPath<Sample, TimeInterval?>) -> String {
                guard let now = sample[keyPath: path], let then = previous[keyPath: path] else { return "-" }
                return String(format: "%.2f", (now - then) / span)
            }
            func right(_ text: String, _ width: Int) -> String { String(repeating: " ", count: max(0, width - text.count)) + text }
            lines.append([right(String(format: "%.1f", now - sample.at), 11), right(frames.map(String.init) ?? "-", 6),
                          right(frames.map { String(format: "%.0f", Double($0) / span) } ?? "-", 4),
                          right(cores(\.gameCPU), 8), right(cores(\.serverCPU), 14), sample.inView ? "yes" : "no"]
                .joined(separator: "  "))
        }
        if let last = history.last?.reading {
            lines.append("")
            lines.append(String(format: "Last frame: %.1f s ago, frame %llu, presented by Thread_%llu (0x%llx) — `sample` names threads so",
                                now - last.lastFrame, last.frames, last.thread, last.thread))
        }
        lines.append("Game pid: \(gamePid.map(String.init) ?? "unknown"); wineserver pid: \(serverPid.map(String.init) ?? "unknown")")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The CPU time process `pid` has used, in seconds; nil if it can't be
    /// read (gone, or another user's). The kernel counts it in Mach ticks.
    nonisolated static func cpuSeconds(_ pid: pid_t) -> TimeInterval? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard result == 0 else { return nil }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = Double(usage.ri_user_time + usage.ri_system_time)
        return ticks * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    // MARK: Whether the game is in view

    /// Whether a game whose windows are Wine's own, in process `pid`, is in
    /// front: its app the active one, with one window of a game's size on
    /// screen (a second would be a dialog over it, which a game waits on
    /// without drawing). Window lists need no permission for owners and
    /// bounds.
    static func ownWindowInView(pid: pid_t) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let shown = windows.filter { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return isGameSized(rect.size)
        }
        return shown.count == 1
    }

    /// Whether a game whose windows are the wrapp's own (`windows`, its
    /// program windows) is in front: the wrapp active, and one of a game's
    /// size shown, not minimised or covered.
    static func hostedWindowInView(_ windows: [NSWindow]) -> Bool {
        guard NSApp.isActive else { return false }
        let shown = windows.filter { window in
            window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
                && isGameSized(window.frame.size)
        }
        return shown.count == 1
    }

    /// Big enough to be a game's window rather than a helper's (Game
    /// Maker's 1x1 owner window) or a tooltip.
    nonisolated static func isGameSized(_ size: CGSize) -> Bool {
        size.width >= 200 && size.height >= 150
    }
}
