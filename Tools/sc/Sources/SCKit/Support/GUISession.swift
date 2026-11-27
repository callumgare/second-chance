import ArgumentParser
import Foundation

/// Running in the logged-in user's GUI (Aqua) session.
///
/// A shell started over SSH lives in launchd's Background session, which has
/// no WindowServer connection: Wine's graphics driver can't load there, so
/// installers exit 1 and games never appear. Commands that open windows call
/// `ensure` first, which refuses outside Aqua with what to do instead, rather
/// than letting Wine fail with a misleading exit 1, and refuses on a screen
/// someone is using (`ConsoleState`).
enum GUISession {
    /// Whether the command needs to *see or click* the screen
    /// (WrappPuppeteer), or only to open windows.
    enum Need {
        case windows
        case screen
    }

    static func managerName() async -> String {
        (try? await Proc.collect("/bin/launchctl", ["managername"]).output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
    }

    static func isScreenLocked() -> Bool {
        ConsoleState.logins().contains { $0.uid == getuid() && $0.locked }
    }

    /// Whether `uid`'s session is locked: its entry among the console users,
    /// not any of them. Another user's session in the background is locked
    /// while this one is in use at the Mac.
    static func isScreenLocked(ioregPlist data: Data, uid: uid_t) -> Bool {
        ConsoleState.logins(fromIORegPlist: data).contains { $0.uid == uid && $0.locked }
    }

    static let notInGUISessionHints = [
        "Run it in a GUI login instead: at the Mac, or in a background login of its own (docs/dev-cli.md#over-ssh).",
    ]

    /// Return when this process can open windows here; otherwise throw,
    /// saying why: no GUI session (over SSH), or someone using this screen.
    static func ensure(_ session: Session, need: Need) async throws {
        guard await managerName() == "Aqua" else {
            throw SCError("This command opens windows, and this shell isn't in a GUI session (as over SSH), so it can't.",
                          hints: notInGUISessionHints)
        }
        try await checkLock(session, need: need)
        if let refusal = ConsoleState.refusal(here: session.here) {
            throw SCError(refusal, hints: ConsoleState.hints)
        }
    }

    /// A locked screen still has a GUI session, so Wine runs — but synthetic
    /// clicks land on the lock screen and screenshots don't show the game.
    /// Commands that drive the screen fail up front; the rest warn.
    static func checkLock(_ session: Session, need: Need) async throws {
        guard isScreenLocked() else { return }
        let user = NSUserName()
        switch need {
        case .screen:
            throw SCError("\(user)'s screen is locked, and this command needs to see and click the game.",
                          hints: ["Unlock it, then run it again."])
        case .windows:
            session.ui.warning("\(user)'s screen is locked. Windows will open, but you won't see them until it's unlocked.")
        }
    }
}
