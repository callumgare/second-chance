import Foundation

/// Whether someone is using this Mac's screen as this user: what stops a
/// command opening windows in the middle of a person's work.
///
/// It's refused only when both hold: this process runs as the user logged in
/// at the Mac's console (not a background login, another user's or a test
/// account's), and the Mac has had keyboard or mouse input within
/// `activeWithin`. A background login's user isn't at the console, a VM's
/// console has nobody at it, CI has no input, and an unattended Mac's input
/// is old, so none of those are refused. The person passes `--here` (or sets
/// `SC_HERE=1` in their shell) to run on their own screen.
enum ConsoleState {
    /// How recent input must be for the screen to count as in use.
    static let activeWithin: TimeInterval = 5 * 60

    /// Why this command shouldn't open windows here, or nil when it may.
    static func refusal(here: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if here || environment["SC_HERE"] == "1" { return nil }
        guard let ioreg = SessionPool.quickly("/usr/sbin/ioreg", ["-a", "-d1", "-k", "IOConsoleUsers"]), ioreg.status == 0,
              let hid = SessionPool.quickly("/usr/sbin/ioreg", ["-c", "IOHIDSystem", "-d", "4", "-r", "-k", "HIDIdleTime"])
        else { return nil }
        return refusal(consoleLogins: SessionPool.logins(fromIORegPlist: ioreg.output), uid: getuid(),
                       idleSeconds: idleSeconds(fromIORegHID: String(decoding: hid.output, as: UTF8.self)))
    }

    /// The decision, from what was read.
    static func refusal(consoleLogins: [SessionPool.Login], uid: uid_t, idleSeconds: TimeInterval?) -> String? {
        guard let console = consoleLogins.first(where: { $0.onConsole }), console.uid == uid, !console.locked,
              let idle = idleSeconds, idle < activeWithin else { return nil }
        let ago = idle < 60 ? "\(Int(idle)) s" : "\(Int(idle / 60)) min"
        return "Someone is using this Mac's screen as \(console.user) (its last input was \(ago) ago), "
            + "and this command would open windows on it."
    }

    static let hints = [
        "Run it in a background login instead (./run-in, or screen-slots run <slot> -- ./sc …).",
        "To run it on this screen anyway, pass --here (or set SC_HERE=1 in your own shell).",
    ]

    /// `ioreg -c IOHIDSystem`'s `"HIDIdleTime" = <nanoseconds>`, in seconds.
    static func idleSeconds(fromIORegHID output: String) -> TimeInterval? {
        for line in output.split(whereSeparator: \.isNewline) where line.contains("\"HIDIdleTime\"") {
            guard let equals = line.lastIndex(of: "="),
                  let nanoseconds = UInt64(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)) else { continue }
            return TimeInterval(nanoseconds) / 1_000_000_000
        }
        return nil
    }
}
