import Foundation

/// The big-fish module's launch clock (docs/big-fish.md#the-launch-clock):
/// the proxy `shfolder.dll` the manager stage lays in holds back the clock
/// Big Fish's client library reads while the game's DRM runs, so its game
/// service still
/// takes the Armadillo launcher's answer when Rosetta and a busy Mac make the
/// launcher slower than the ~60 s the service waits for it. The proxy acts
/// only in processes whose environment names the game's program, as it
/// puts the clock back to real time once that program runs.
public enum BigFishLaunchClock {
    /// What names the game's program to the proxy.
    public nonisolated static let gameVariable = "SECOND_CHANCE_LAUNCH_CLOCK_GAME"
    /// `0` leaves the clock alone, for an experiment.
    public nonisolated static let switchVariable = "SECOND_CHANCE_LAUNCH_CLOCK"

    /// The variables for a Wine session that starts `gameExe` through Big
    /// Fish's programs: none when `SECOND_CHANCE_LAUNCH_CLOCK=0`.
    public nonisolated static func variables(
        gameExe: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        guard environment[switchVariable] != "0" else { return [:] }
        return [gameVariable: gameExe.lastPathComponent]
    }

    /// Where `bfgcommon.dll` has got to in waiting for the game service's
    /// window, which it does before handing the service a launch: until the
    /// window is up a Play pressed is dropped without a word. The proxy
    /// holds the wait for up to 10 minutes; `notUp` is when that has passed.
    nonisolated public enum ServiceWait: Equatable, Sendable {
        case waiting
        case up
        case notUp
    }

    /// What a line of the proxy's output says of that wait, if anything.
    public nonisolated static func serviceWait(in line: String) -> ServiceWait? {
        guard line.contains("[launch-clock]") else { return nil }
        if line.contains("is waiting for the game service's window") { return .waiting }
        if line.contains("the game service's window is up") { return .up }
        if line.contains("the game service's window isn't up after") { return .notUp }
        return nil
    }

    /// The Windows pid of the process a line of the proxy's comes from:
    /// `[launch-clock] 464: …` is process 464's.
    nonisolated static func pid(in line: String) -> Int? {
        guard let range = line.range(of: "[launch-clock] ") else { return nil }
        let digits = line[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }

    /// The pid of the game service `bfgcommon.dll` started, from the
    /// proxy's `started bfggameservices.exe (pid 796)`.
    nonisolated static func startedServicePid(in line: String) -> Int? {
        guard line.contains("[launch-clock]"), let range = line.range(of: "started bfggameservices.exe (pid ") else {
            return nil
        }
        return Int(line[range.upperBound...].prefix { $0.isNumber })
    }

    /// The Game Manager's wait for its game service, followed through the
    /// proxy's lines. The game service loads `bfgcommon.dll`, and so the
    /// proxy, too, and its own look for its window ("up at the first look")
    /// says nothing of the Game Manager's: only the lines of processes other
    /// than the services it started count.
    nonisolated public struct ServiceWatch: Equatable, Sendable {
        /// Where the Game Manager's wait has got to; nil before it begins.
        public private(set) var wait: ServiceWait?
        /// When the Game Manager's activator (or another program it started
        /// that slows its clock) was first said to be running.
        public private(set) var activatorStarted: Date?
        private var servicePids: Set<Int> = []

        public init() {}

        public mutating func read(_ line: String, at now: Date = Date()) {
            if let service = BigFishLaunchClock.startedServicePid(in: line) {
                servicePids.insert(service)
                return
            }
            if let pid = BigFishLaunchClock.pid(in: line), servicePids.contains(pid) { return }
            if activatorStarted == nil, line.contains(" is running: the clock creeps") {
                activatorStarted = now
            }
            if let said = BigFishLaunchClock.serviceWait(in: line) { wait = said }
        }
    }
}
