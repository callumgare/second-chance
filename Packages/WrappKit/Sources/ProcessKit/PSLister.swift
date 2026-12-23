//
//  PSLister.swift
//  ProcessKit
//
//  Runs `ps` for `ProcessList`, and leaves it alone while the kernel holds it up.

import Darwin
import Dispatch
import Foundation
import Logging
import Synchronization
import WrappLogging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.ProcessList")

/// Runs `ps`, giving up on one that takes too long.
///
/// A `ps` the kernel holds up can't be killed: SIGKILL only takes effect once
/// the kernel lets it go, which on an overloaded Mac has taken 40 minutes. So
/// while one that was given up on is still there, no other is started. Each
/// would be held up the same way, adding to the Mac's load, and its reader
/// with it: with a new one tried every half minute, 784 were once waiting on
/// one Mac.
nonisolated final class PSLister: Sendable {
    private struct State {
        /// Until when `ps` is left alone, having been given up on.
        var restingUntil: ContinuousClock.Instant?
        /// How many given up on haven't ended yet.
        var stuck = 0
    }

    private let executable: URL
    private let arguments: [String]
    private let timeLimit: Duration
    private let restTime: Duration
    private let state = Mutex(State())

    init(executable: URL = URL(fileURLWithPath: "/bin/ps"),
         arguments: [String] = ["-A", "-o", "pid=,ppid=,uid=,pcpu=,time=,etime=,comm="],
         timeLimit: Duration = ProcessList.psTimeLimit, restTime: Duration = ProcessList.psRestTime) {
        self.executable = executable
        self.arguments = arguments
        self.timeLimit = timeLimit
        self.restTime = restTime
    }

    /// How many given up on haven't ended yet.
    var stuck: Int { state.withLock { $0.stuck } }

    /// Every process, from `ps`; nil when it couldn't be run, was given up on,
    /// or is being left alone.
    func list() -> ProcessList? {
        let leftAlone = state.withLock { state in
            state.stuck > 0 || state.restingUntil.map { ContinuousClock.now < $0 } ?? false
        }
        guard !leftAlone else { return nil }

        let ps = Process()
        ps.executableURL = executable
        ps.arguments = arguments
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        // Left once by its exit and once by the end of its output.
        let ended = DispatchGroup()
        ended.enter()
        ps.terminationHandler = { _ in ended.leave() }
        do {
            try ps.run()
        } catch {
            ended.leave()
            logger.warning("[ProcessList] Couldn't run ps: \(error)")
            state.withLock { $0.restingUntil = ContinuousClock.now + restTime }
            return nil
        }
        let output = Mutex<Data?>(nil)
        ended.enter()
        read(pipe.fileHandleForReading) { data in
            output.withLock { $0 = data }
            ended.leave()
        }

        let limit = timeLimit.components
        let deadline = DispatchTime.now() + Double(limit.seconds) + Double(limit.attoseconds) / 1e18
        guard ended.wait(timeout: deadline) == .success else {
            giveUp(on: ps, ended: ended)
            return nil
        }
        state.withLock { $0.restingUntil = nil }
        return ProcessList(psOutput: String(decoding: output.withLock { $0 } ?? Data(), as: UTF8.self))
    }

    private func giveUp(on ps: Process, ended: DispatchGroup) {
        state.withLock {
            $0.stuck += 1
            $0.restingUntil = ContinuousClock.now + restTime
        }
        kill(ps.processIdentifier, SIGKILL)
        logger.warning("""
            [ProcessList] ps took longer than \(timeLimit) and was given up on: the kernel is holding up \
            process listings, so this user's processes are listed one by one for \(restTime), and until that ps ends
            """)
        let since = ContinuousClock.now
        ended.notify(queue: .global(qos: .userInitiated)) {
            self.state.withLock { $0.stuck -= 1 }
            logger.debug("[ProcessList] The ps given up on ended \(ContinuousClock.now - since) later")
        }
    }

    /// Reads to the end on a thread of its own, as the list can be bigger than
    /// the pipe's buffer. Never one of GCD's: a read lasts as long as its `ps`,
    /// and GCD runs at most 64 blocked threads at a priority. Readers of `ps`
    /// that had been given up on once took them all, and nothing else sent
    /// there ran again (`Blocking.run`): a wrapp never saw its game's window.
    private func read(_ handle: FileHandle, then done: @escaping @Sendable (Data) -> Void) {
        let thread = Thread {
            let data = handle.readDataToEndOfFile()
            // Closed now, not when the handle is freed: freed later, every
            // listing's pipe, grown to 64 KB by a whole Mac's processes,
            // stayed open with it. Run every second or so, they held megabytes
            // of the Mac's 16 MB of pipe memory
            // (docs/logging.md#subprocess-output).
            do { try handle.close() } catch { logger.debug("[ProcessList] Couldn't close ps's pipe: \(error)") }
            done(data)
        }
        thread.name = "ps reader"
        thread.qualityOfService = .userInitiated
        thread.start()
    }
}
