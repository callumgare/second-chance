import Darwin
import Foundation

/// Screen Slots, through its command line with `--json`: its only stable
/// interface. Nothing of its code is linked.
struct ScreenSlots {
    /// Where its installer puts the command line for every user, else PATH.
    let executable: String

    init(executable: String? = nil) throws {
        if let executable {
            self.executable = executable
            return
        }
        let installed = "/Users/Shared/ScreenSlots/bin/screen-slots"
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/screen-slots" }
        guard let found = ([installed] + path).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw RunInError("Screen Slots isn't installed here (no screen-slots command).",
                             hints: ["Install the Screen Slots app, which puts its command line in /Users/Shared/ScreenSlots/bin."])
        }
        self.executable = found
    }

    /// Run a command that answers with JSON, and decode its answer. A refusal
    /// (`{"error": {…}}`) is thrown with what Screen Slots says to do next.
    func json<T: Decodable>(_ type: T.Type, _ arguments: [String]) throws -> T {
        let (status, output, error) = try Shell.collectData(executable, arguments + ["--json"])
        if let refusal = try? JSONDecoder().decode(Refusal.self, from: output) {
            throw RunInError(refusal.error.message, hints: refusal.error.next.map { [$0] } ?? [])
        }
        guard status == 0 else {
            let text = String(decoding: error + output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw RunInError("`screen-slots \(arguments.joined(separator: " "))` failed (\(status)): \(text)")
        }
        do {
            return try JSONDecoder().decode(T.self, from: output)
        } catch {
            throw RunInError("Couldn't read what `screen-slots \(arguments.joined(separator: " "))` answered: \(error)")
        }
    }

    /// Run a command in the foreground, its output ours, and return its status.
    func foreground(_ arguments: [String], environment: [String: String]? = nil) throws -> Int32 {
        try Shell.runInForeground([executable] + arguments, environment: environment)
    }

    func list() throws -> SlotsList { try json(SlotsList.self, ["slots", "list"]) }

    struct Refusal: Decodable {
        struct Body: Decodable {
            let code: String?
            let message: String
            let next: String?
        }
        let error: Body
    }
}

/// `screen-slots slots list --json`, the parts run-in reads.
struct SlotsList: Decodable {
    /// This Mac, as Screen Slots names it.
    let host: String
    let slots: [Slot]
    /// This Mac's load.
    var load: HostLoad?
    /// The other Macs it reaches.
    var hosts: [Host]?

    struct Host: Decodable {
        let name: String
        let load: HostLoad?
    }

    /// A Mac's load, by name: this one or another.
    func load(of host: String) -> HostLoad? {
        host == self.host ? load : hosts?.first { $0.name == host }?.load
    }
}

/// How busy a Mac's cores are, as Screen Slots measures it.
struct HostLoad: Decodable, Equatable {
    let performanceCores: Int
    /// How many performance cores' worth of work is running.
    let performanceBusy: Double
}

struct Slot: Decodable, Equatable {
    let name: String
    let host: String
    let user: String
    let state: String
    /// The person's own screen, rather than a background login.
    let console: Bool?
    let claim: Claim?
    let summary: String?

    struct Claim: Decodable, Equatable {
        let purpose: String?
        let expires: String?
        let holder: Holder
        let runs: [String]?
    }

    struct Holder: Decodable, Equatable {
        let pid: Int32?
        let host: String?
        let agentName: String?
    }

    /// How Screen Slots' commands name it from here: `slot-1`, or
    /// `slot-1@other-mac` for another Mac's, which its list already calls so.
    func address(from localHost: String) -> String {
        host == localHost || name.hasSuffix("@\(host)") ? name : "\(name)@\(host)"
    }

    /// Whether this session holds it: its holder is one of this process's
    /// ancestors (the agent session Screen Slots counts as the holder) on
    /// this Mac.
    func isHeld(byAncestors ancestors: Set<Int32>, localHost: String) -> Bool {
        guard let holder = claim?.holder, let pid = holder.pid else { return false }
        return ancestors.contains(pid) && (holder.host ?? localHost) == localHost
    }

    var isOwnScreen: Bool { console == true }
}

enum Processes {
    /// This process and every process above it, up to launchd.
    static func ancestors(of pid: Int32 = getpid()) -> Set<Int32> {
        var found: Set<Int32> = []
        var current = pid
        while current > 1, !found.contains(current) {
            found.insert(current)
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
            current = info.kp_eproc.e_ppid
        }
        return found
    }
}
