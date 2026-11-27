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
        guard let ioreg = quickly("/usr/sbin/ioreg", ["-a", "-d1", "-k", "IOConsoleUsers"]), ioreg.status == 0,
              let hid = quickly("/usr/sbin/ioreg", ["-c", "IOHIDSystem", "-d", "4", "-r", "-k", "HIDIdleTime"])
        else { return nil }
        return refusal(consoleLogins: logins(fromIORegPlist: ioreg.output), uid: getuid(),
                       idleSeconds: idleSeconds(fromIORegHID: String(decoding: hid.output, as: UTF8.self)))
    }

    /// The decision, from what was read.
    static func refusal(consoleLogins: [Login], uid: uid_t, idleSeconds: TimeInterval?) -> String? {
        guard let console = consoleLogins.first(where: { $0.onConsole }), console.uid == uid, !console.locked,
              let idle = idleSeconds, idle < activeWithin else { return nil }
        let ago = idle < 60 ? "\(Int(idle)) s" : "\(Int(idle / 60)) min"
        return "Someone is using this Mac's screen as \(console.user) (its last input was \(ago) ago), "
            + "and this command would open windows on it."
    }

    static let hints = [
        "Run it where nobody is using the screen instead: another user's background login, or a Mac nobody is at (docs/dev-cli.md#someone-using-the-screen).",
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

    // MARK: GUI logins

    /// A GUI login, from the console users WindowServer lists.
    struct Login: Equatable {
        var user: String
        var uid: uid_t
        /// Its screen is the one on the display (or a viewer's).
        var onConsole: Bool
        var locked: Bool
    }

    /// Every GUI login on this Mac, from `ioreg -a`'s console users: unlike
    /// launchd's per-user domains, it's readable by any user, and says whether
    /// each is locked. The one reader of them: `GUISession.isScreenLocked`
    /// asks it too.
    static func logins() -> [Login] {
        guard let result = quickly("/usr/sbin/ioreg", ["-a", "-d1", "-k", "IOConsoleUsers"]), result.status == 0 else { return [] }
        return logins(fromIORegPlist: result.output)
    }

    static func logins(fromIORegPlist data: Data) -> [Login] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let users = root["IOConsoleUsers"] as? [[String: Any]] else { return [] }
        return users.compactMap { entry in
            guard let uid = (entry["kCGSSessionUserIDKey"] as? NSNumber)?.uint32Value else { return nil }
            return Login(user: (entry["kCGSSessionUserNameKey"] as? String) ?? "", uid: uid,
                         onConsole: (entry["kCGSSessionOnConsoleKey"] as? Bool) ?? false,
                         locked: (entry["CGSSessionScreenIsLocked"] as? Bool) ?? false)
        }
    }

    /// A small program's exit status and output, by Foundation's `Process`:
    /// quick, synchronous reads (`ioreg`) that needn't go through `Proc`.
    static func quickly(_ path: String, _ arguments: [String]) -> (status: Int32, output: Data)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }
}
