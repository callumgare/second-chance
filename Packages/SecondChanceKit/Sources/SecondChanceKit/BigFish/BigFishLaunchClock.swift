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

    /// Whether the proxy watches that wait, from the line it logs once it's
    /// in place (`… waits for the game service yes, …`): nil for any other
    /// line. Without it watching (turned off, or `bfgcommon.dll` not as
    /// expected), nothing is said of the wait, and Play can't wait on it.
    public nonisolated static func watchesServiceWait(in line: String) -> Bool? {
        guard line.contains("[launch-clock]") else { return nil }
        if line.contains("waits for the game service yes") { return true }
        if line.contains("waits for the game service no") || line.contains("the clock is left alone") { return false }
        return nil
    }

    /// What a line of the proxy's output says of that wait, if anything.
    public nonisolated static func serviceWait(in line: String) -> ServiceWait? {
        guard line.contains("[launch-clock]") else { return nil }
        if line.contains("is waiting for the game service's window") { return .waiting }
        if line.contains("the game service's window is up") { return .up }
        if line.contains("the game service's window isn't up after") { return .notUp }
        return nil
    }
}
