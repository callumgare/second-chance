import ArgumentParser
import Foundation

struct WineSessionsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "wine",
        abstract: "Wine sessions of this user's, whatever wrapp or build started them.",
        subcommands: [WineStopAllCommand.self]
    )
}

struct WineStopAllCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stop-all",
        abstract: "End every Wine session this user has.",
        discussion: """
        Each wrapp and each build runs Wine in a prefix of its own, with its own wineserver, so \
        `wineserver -k` ends only one. This asks every Wine process of this user's to stop, \
        kills what's left 5 s later, and looks again for any started meanwhile. Other users' Wine \
        is left alone. Exits non-zero if any is still running at the end.
        """
    )

    @OptionGroup var global: GlobalOptions

    func run() async throws {
        let session = try Session.start(global)
        let ui = session.ui
        let outcome = try WineStopAll.live.run()
        guard !outcome.signalled.isEmpty else {
            ui.result("No Wine was running.")
            return
        }
        let names = outcome.signalled.map { "\($0.name) (\($0.pid))" }.joined(separator: ", ")
        ui.detail("Stopped: \(names)")
        guard outcome.left.isEmpty else {
            let left = outcome.left.map { "\($0.name) (\($0.pid))" }.joined(separator: ", ")
            throw SCError("Wine still running after being killed: \(left).")
        }
        ui.result("Stopped \(outcome.signalled.count) Wine processes.")
    }
}
