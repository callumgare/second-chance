import ArgumentParser
import Foundation
import WrappFormat

struct SteamCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "steam",
        abstract: "The Steam sign-in every Steam wrapp of this user's shares.",
        subcommands: [SteamCopySignInCommand.self]
    )
}

struct SteamCopySignInCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "copy-sign-in",
        abstract: "Copy this user's Steam sign-in to a folder, or from one into this user's.",
        discussion: """
        The sign-in is the steam module's sign-in store's session/ (docs/steam.md#one-sign-in-for-every-wrapp). \
        --to writes it to a folder (made mode 700: it signs in as you), for another user or Mac; --from \
        puts one written so into this user's store, replacing any there. For a background login's user: \
        --to here, carry the folder over, --from there, once per user.
        """
    )

    @OptionGroup var global: GlobalOptions

    @Option(help: ArgumentHelp("Put the sign-in in this folder.", valueName: "folder"))
    var to: String?

    @Option(help: ArgumentHelp("Take the sign-in from this folder, one --to wrote (or a sign-in store).", valueName: "folder"))
    var from: String?

    func validate() throws {
        guard (to == nil) != (from == nil) else { throw ValidationError("Give one of --to and --from.") }
    }

    func run() async throws {
        let session = try Session.start(global)
        let store = StoreLocations.shared(owner: "steam", name: "sign-in")
        if let to {
            let target = URL(fileURLWithPath: (to as NSString).expandingTildeInPath)
            try SteamSignInCopy.copy(from: store, to: target)
            session.ui.result("Copied the Steam sign-in to \(target.path).")
        } else if let from {
            let source = URL(fileURLWithPath: (from as NSString).expandingTildeInPath)
            try SteamSignInCopy.copy(from: source, to: store)
            session.ui.result("This user now has the Steam sign-in from \(source.path).")
        }
    }
}

/// Copying a sign-in store's `session/`, the whole of a remembered Steam
/// sign-in, between two folders.
enum SteamSignInCopy {
    static let sessionFolder = "session"

    /// Replace `target/session` with `source/session`. Both folders are kept
    /// mode 700, as the sign-in store is.
    static func copy(from source: URL, to target: URL) throws {
        let fm = FileManager.default
        let from = source.appendingPathComponent(sessionFolder)
        guard fm.fileExists(atPath: from.path) else {
            throw SCError("There's no Steam sign-in in \(source.path) (no \(sessionFolder)/ there).",
                          hints: ["Sign in to Steam by building a Steam game once, or copy one with --to from a user who has."])
        }
        try fm.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path)
        let to = target.appendingPathComponent(sessionFolder)
        let incoming = target.appendingPathComponent(".\(sessionFolder)-\(UUID().uuidString)")
        try fm.copyItem(at: from, to: incoming)
        if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
        try fm.moveItem(at: incoming, to: to)
    }
}
