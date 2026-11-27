import Foundation
import SystemConfiguration

/// Times and durations as sc writes and reads them.
enum TimeText {
    /// `14:05`.
    static func clock(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm"
        return format.string(from: date)
    }

    /// `30m`, `2h`, `90s`, or a bare number of minutes; at most 8 hours.
    static func parseDuration(_ text: String) -> TimeInterval? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        let units: [(String, Double)] = [("h", 3600), ("m", 60), ("s", 1)]
        var seconds: Double?
        for (suffix, scale) in units where trimmed.hasSuffix(suffix) {
            seconds = Double(trimmed.dropLast()).map { $0 * scale }
            break
        }
        if seconds == nil { seconds = Double(trimmed).map { $0 * 60 } }
        guard let seconds, seconds > 0, seconds <= 8 * 3600 else { return nil }
        return seconds
    }

    /// `under a minute`, `5 minutes`, `2 h 10 min`.
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}

/// This Mac's name, and its screens'.
enum HostName {
    /// The Mac's name as it's used to reach it: its local host name (`meeka`),
    /// which, unlike `ProcessInfo.hostName`, doesn't change with the network
    /// (that gave a different reverse-DNS name on every call on a Mac with IPv6).
    static func short() -> String {
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String?, !local.isEmpty { return local.lowercased() }
        return short(ProcessInfo.processInfo.hostName)
    }

    /// The first label of a host name: `meeka`, not `meeka.local`.
    static func short(_ name: String) -> String {
        String(name.split(separator: ".").first ?? Substring(name))
    }

    /// The screen this user's windows go on, for saying which one: the Mac's
    /// name when the user is the one at its console, else `user@mac` (a
    /// background login's screen).
    static func screen(of user: String = NSUserName(), host: String = short(), consoleUser: String? = consoleUser()) -> String {
        consoleUser == user ? host : "\(user)@\(host)"
    }

    /// Who is logged in at the console, if anyone.
    static func consoleUser() -> String? {
        var uid: uid_t = 0
        guard let name = SCDynamicStoreCopyConsoleUser(nil, &uid, nil) as String?, name != "loginwindow" else { return nil }
        return name
    }
}
