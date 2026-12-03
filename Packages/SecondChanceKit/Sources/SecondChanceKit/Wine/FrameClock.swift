//
//  FrameClock.swift
//  SecondChanceKit
//
//  When the game last put a frame on screen, as its quit watch helper keeps
//  it in a file: the time of the latest frame and how many there have been.
//  A frozen game says nothing, and one stopped outright can't, so the helper
//  writes the clock as frames come (at most twice a second) and the wrapp
//  reads it, rather than waiting for a line that never comes. The freeze
//  watch judges what it reads (`FreezeJudge`).
//  docs/wine-in-process-helpers.md#the-frame-clock

import Foundation

public nonisolated struct FrameClock: Sendable {
    /// The variable that names the file to the quit watch helper.
    public static let variable = "SECOND_CHANCE_FRAME_CLOCK"

    /// What the clock says.
    public struct Reading: Equatable, Sendable {
        /// When the latest frame was presented, in seconds of the Mac's
        /// uptime (`FrameClock.now`), which stands still while it sleeps.
        public let lastFrame: TimeInterval
        /// How many frames there have been.
        public let frames: UInt64
        /// The thread that presented the latest, as `sample` names it
        /// (`Thread_<id>`); 0 from a helper that didn't say.
        public let thread: UInt64

        public init(lastFrame: TimeInterval, frames: UInt64, thread: UInt64 = 0) {
            self.lastFrame = lastFrame
            self.frames = frames
            self.thread = thread
        }
    }

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// This wrapp's own file, in `directory`: what `variable` names. By the
    /// wrapp's pid, so it's the same wherever the wrapp asks (the game's
    /// start, Steam's, Big Fish's), and never another wrapp's.
    public static func url(in directory: URL = FileManager.default.temporaryDirectory) -> URL {
        directory.appendingPathComponent("second-chance-frame-clock-\(getpid())")
    }

    /// Seconds of uptime now, on the helper's clock (`CLOCK_UPTIME_RAW`):
    /// the same in a translated game and the native wrapp.
    public static func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    /// What the file says; nil before the game's first frame.
    public func read() -> Reading? {
        guard let handle = FileHandle(forReadingAtPath: url.path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 24) else { return nil }
        return Self.decode(data)
    }

    /// Remove the file, at the end of the run.
    public func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    /// The helper's record: the latest frame's uptime in nanoseconds, the
    /// count and the presenting thread's id, each a little-endian UInt64
    /// (quit_watch.m's `noteFrame`); the thread may be missing.
    static func decode(_ data: Data) -> Reading? {
        guard data.count >= 16 else { return nil }
        let bytes = [UInt8](data.prefix(24))
        func word(at offset: Int) -> UInt64 {
            (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + $1]) << (8 * UInt64($1)) }
        }
        let nanoseconds = word(at: 0)
        guard nanoseconds > 0 else { return nil }
        return Reading(lastFrame: TimeInterval(nanoseconds) / 1_000_000_000, frames: word(at: 8),
                       thread: bytes.count >= 24 ? word(at: 16) : 0)
    }
}
