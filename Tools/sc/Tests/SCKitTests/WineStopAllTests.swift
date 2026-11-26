import Darwin
import Foundation
import Synchronization
import Testing
@testable import SCKit

@Suite("sc wine stop-all")
struct WineStopAllTests {
    /// A process table: what's running, and how each takes a signal.
    final class Table: Sendable {
        struct State {
            var running: [WineStopAll.Process]
            /// Ignore SIGTERM (die only on SIGKILL).
            var stubborn: Set<pid_t> = []
            /// Started when the first SIGTERM goes out.
            var spawnOnTerm: [WineStopAll.Process] = []
            var signals: [(pid_t, Int32)] = []
        }
        let state: Mutex<State>
        init(_ state: State) { self.state = Mutex(state) }

        var stopper: WineStopAll {
            WineStopAll(
                list: { self.state.withLock { $0.running } },
                signal: { pid, signal in
                    self.state.withLock { state in
                        state.signals.append((pid, signal))
                        if signal == SIGKILL || !state.stubborn.contains(pid) { state.running.removeAll { $0.pid == pid } }
                        if signal == SIGTERM, !state.spawnOnTerm.isEmpty {
                            state.running += state.spawnOnTerm
                            state.spawnOnTerm = []
                        }
                    }
                },
                pause: { _ in }
            )
        }
    }

    static let server = WineStopAll.Process(pid: 100, name: "wineserver")
    static let game = WineStopAll.Process(pid: 101, name: "Game.exe")
    static let late = WineStopAll.Process(pid: 102, name: "explorer.exe")

    @Test("Nothing running: nothing signalled")
    func nothing() throws {
        let table = Table(.init(running: []))
        let outcome = try table.stopper.run()
        #expect(outcome == WineStopAll.Outcome())
        #expect(table.state.withLock { $0.signals.isEmpty })
    }

    @Test("Every Wine process is asked to stop, and one that ignores it is killed")
    func stubborn() throws {
        let table = Table(.init(running: [Self.server, Self.game], stubborn: [101]))
        let outcome = try table.stopper.run()
        #expect(outcome.signalled == [Self.server, Self.game])
        #expect(outcome.left.isEmpty)
        let signals = table.state.withLock { $0.signals }
        #expect(signals.contains { $0 == (100, SIGTERM) })
        #expect(signals.contains { $0 == (101, SIGTERM) })
        #expect(signals.contains { $0 == (101, SIGKILL) })
        #expect(!signals.contains { $0 == (100, SIGKILL) })
    }

    @Test("A Wine program started while stopping is found and stopped too")
    func startedMeanwhile() throws {
        let table = Table(.init(running: [Self.server], spawnOnTerm: [Self.late]))
        let outcome = try table.stopper.run()
        #expect(outcome.signalled == [Self.server, Self.late])
        #expect(outcome.left.isEmpty)
    }

    @Test("A process that can't be killed is reported as left, after the last pass")
    func unkillable() throws {
        let table = Table(.init(running: [Self.game], stubborn: [101]))
        var stopper = table.stopper
        stopper.signal = { pid, signal in table.state.withLock { $0.signals.append((pid, signal)) } }
        let outcome = try stopper.run()
        #expect(outcome.left == [Self.game])
        #expect(table.state.withLock { $0.signals.filter { $0.1 == SIGKILL }.count } == stopper.passes)
    }

    @Test("When processes can't be listed it says so rather than reporting nothing running")
    func noListing() {
        var stopper = Table(.init(running: [])).stopper
        stopper.list = { nil }
        #expect(throws: SCError.self) { try stopper.run() }
    }
}
