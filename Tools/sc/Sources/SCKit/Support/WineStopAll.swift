import Darwin
import Foundation
import ProcessKit

/// Ends every Wine session this user has: each wrapp's and each build's,
/// whatever its prefix. Each prefix has its own wineserver, so
/// `wineserver -k` (one prefix's) won't do; the processes are found by
/// `ProcessList.isWine`, the one test the build and the wrapp use, and only
/// this user's (a Mac can have several users running games).
///
/// They're asked to stop first (SIGTERM, all at once), then whatever is left
/// after `grace` is killed (SIGKILL). A Wine program started meanwhile is
/// found by the next look, up to `passes` rounds.
struct WineStopAll {
    /// One of this user's Wine processes.
    struct Process: Equatable, Sendable {
        let pid: pid_t
        let name: String
    }

    /// What it did.
    struct Outcome: Equatable {
        /// Every process it signalled, each once.
        var signalled: [Process] = []
        /// Still running at the end.
        var left: [Process] = []
    }

    /// This user's Wine processes, or nil when they couldn't be listed.
    var list: @Sendable () -> [Process]?
    var signal: @Sendable (pid_t, Int32) -> Void
    /// Wait this long (seconds).
    var pause: @Sendable (Double) -> Void
    var grace: Double = 5
    var passes = 3

    static let live = WineStopAll(
        list: {
            ProcessList.current().map { list in list.wine.map { Process(pid: $0.pid, name: $0.name) } }
        },
        signal: { pid, signal in _ = Darwin.kill(pid, signal) },
        pause: { Thread.sleep(forTimeInterval: $0) }
    )

    func run() throws -> Outcome {
        guard var running = list() else {
            throw SCError("Couldn't list the running processes (ps), so no Wine was stopped.")
        }
        var outcome = Outcome()
        var seen: Set<pid_t> = []
        func note(_ processes: [Process]) {
            for process in processes where seen.insert(process.pid).inserted { outcome.signalled.append(process) }
        }
        var pass = 0
        while !running.isEmpty, pass < passes {
            pass += 1
            note(running)
            for process in running { signal(process.pid, SIGTERM) }
            running = waitForEnd(of: running)
            for process in running { signal(process.pid, SIGKILL) }
            if !running.isEmpty { running = waitForEnd(of: running, within: 1) }
            // What's left, and anything started meanwhile.
            guard let now = list() else { break }
            running = now
        }
        outcome.left = running
        return outcome
    }

    /// Poll until none of `processes` is running, for at most `within`
    /// seconds. Those still running.
    private func waitForEnd(of processes: [Process], within: Double? = nil) -> [Process] {
        let limit = within ?? grace
        let step = 0.25
        var waited = 0.0
        var remaining = processes
        while !remaining.isEmpty, waited < limit {
            pause(step)
            waited += step
            guard let now = list() else { return remaining }
            let alive = Set(now.map(\.pid))
            remaining = remaining.filter { alive.contains($0.pid) }
        }
        return remaining
    }
}
