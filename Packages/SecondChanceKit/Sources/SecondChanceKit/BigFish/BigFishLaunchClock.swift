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
}
