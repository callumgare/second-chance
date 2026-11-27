import ArgumentParser
import Foundation

/// How to reach a VM: the account and the key. Flags, else `RUN_IN_VM_USER`
/// and `RUN_IN_VM_SSH_KEY`, else `admin` (Cirrus Labs' images) and ssh's own
/// keys.
struct VMAccess: ParsableArguments {
    @Option(help: ArgumentHelp("The account to sign in to the VM as (default: RUN_IN_VM_USER, else admin).", valueName: "user"))
    var user: String?

    @Option(help: ArgumentHelp("The SSH key the VM accepts (default: RUN_IN_VM_SSH_KEY, else ssh's own).", valueName: "file"))
    var sshKey: String?

    var resolvedUser: String {
        user ?? ProcessInfo.processInfo.environment["RUN_IN_VM_USER"].flatMap { $0.isEmpty ? nil : $0 } ?? "admin"
    }

    var resolvedKey: String? {
        (sshKey ?? ProcessInfo.processInfo.environment["RUN_IN_VM_SSH_KEY"].flatMap { $0.isEmpty ? nil : $0 })
            .map { ($0 as NSString).expandingTildeInPath }
    }

    /// The same, as flags for another run-in.
    var flags: [String] {
        ["--user", resolvedUser] + (resolvedKey.map { ["--ssh-key", $0] } ?? [])
    }
}

/// A tart VM to launch games in. tart finds its VMs through `TART_HOME`, as
/// always.
struct TartVM {
    let name: String
    let user: String
    let sshKey: String?
    /// Says what's happening, to standard error.
    let say: (String) -> Void

    init(name: String, access: VMAccess, say: @escaping (String) -> Void) {
        self.name = name
        self.user = access.resolvedUser
        self.sshKey = access.resolvedKey
        self.say = say
    }

    /// A VM ready for launches: running, reachable, someone logged in at its
    /// console, and Rosetta installed.
    struct Prepared {
        /// `user@ip`.
        let target: String
        /// Whether this run started it, and so should stop it.
        let startedHere: Bool
    }

    func prepare() throws -> Prepared {
        let startedHere = try startIfStopped()
        do {
            say("Waiting for VM \(name)'s address…")
            let ip = try address()
            let target = "\(user)@\(ip)"
            let shell = VMShell(name: name, target: target, sshKey: sshKey)
            try waitForSSH(shell)
            try checkConsole(shell)
            try ensureRosetta(shell)
            return Prepared(target: target, startedHere: startedHere)
        } catch {
            if startedHere { stop() }
            throw error
        }
    }

    /// Stop the VM, saying so if that fails.
    func stop() {
        do {
            let result = try Shell.tart(["stop", name])
            if result.status != 0 {
                say("Couldn't stop VM \(name): \(result.error.trimmingCharacters(in: .whitespacesAndNewlines)). Stop it with: tart stop \(name)")
            }
        } catch {
            say("Couldn't stop VM \(name): \(error.localizedDescription). Stop it with: tart stop \(name)")
        }
    }

    // MARK: - Steps

    /// Start the VM headless unless it's running. Returns whether it started it.
    private func startIfStopped() throws -> Bool {
        if try state() == "running" { return false }
        say("Starting VM \(name)…")
        // Detached, so the VM outlives this call; `stop` stops it. `tart run`
        // only prints if it fails to start, which the wait for an address
        // then reports.
        let result = try Shell.collect("/bin/sh", ["-c", "nohup \"$0\" run \"$1\" --no-graphics >/dev/null 2>&1 &", try Shell.tartPath(), name])
        guard result.status == 0 else {
            throw RunInError("Couldn't start VM \(name): \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return true
    }

    /// The VM's state from `tart list`.
    private func state() throws -> String {
        let result = try Shell.tart(["list", "--format", "json", "--source", "local"])
        guard result.status == 0 else {
            throw RunInError("`tart list` failed: \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let vms = Self.parseList(result.output)
        guard let state = vms[name] else {
            throw RunInError("There's no tart VM named \(name).",
                             hints: ["VMs: \(vms.keys.sorted().joined(separator: ", "))",
                                     "TART_HOME says where tart keeps them.",
                                     "docs/testing.md#testing-in-a-vm"])
        }
        return state
    }

    /// Name → state, from `tart list --format json`.
    static func parseList(_ json: String) -> [String: String] {
        guard let entries = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return [:] }
        var states: [String: String] = [:]
        for entry in entries {
            guard let name = entry["Name"] as? String else { continue }
            states[name] = (entry["State"] as? String) ?? ((entry["Running"] as? Bool) == true ? "running" : "stopped")
        }
        return states
    }

    private func address() throws -> String {
        let result = try Shell.tart(["ip", name, "--wait", "180"])
        let ip = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0, !ip.isEmpty else {
            throw RunInError("VM \(name) didn't get a network address within 3 minutes.",
                             hints: ["Start it with a window to see why: tart run \(name)"])
        }
        return ip
    }

    /// sshd can lag the address by a few seconds after a boot. Retries while
    /// the connection is refused, up to 90 s; a refused key fails at once.
    private func waitForSSH(_ shell: VMShell) throws {
        let deadline = Date().addingTimeInterval(90)
        var last = ""
        while true {
            let result = try shell.run("true")
            if result.status == 0 { return }
            last = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if last.contains("Permission denied") || Date() > deadline { break }
            Thread.sleep(forTimeInterval: 3)
        }
        throw RunInError("Can't sign in to VM \(name) as \(shell.target) over SSH: \(last)",
                         hints: ["It signs in with a key, never a password: copy yours in with `ssh-copy-id \(shell.target)`, "
                                    + "or name one with --ssh-key or RUN_IN_VM_SSH_KEY.",
                                 "--user or RUN_IN_VM_USER picks the account (default: admin)."])
    }

    /// WrappPuppeteer runs in the VM's GUI session, so someone must be logged
    /// in at its console, with the screen unlocked. Just after a boot, SSH
    /// answers before automatic login has started that session, so this
    /// waits for it, up to 2 minutes.
    private func checkConsole(_ shell: VMShell) throws {
        let command = "launchctl print gui/$(id -u) >/dev/null 2>&1 || echo no-session; ioreg -n Root -d1 -a | grep -q CGSSessionScreenIsLocked && echo locked; true"
        let deadline = Date().addingTimeInterval(120)
        var result = try shell.run(command)
        while result.output.contains("no-session"), Date() < deadline {
            say("Waiting for \(user) to be logged in at VM \(name)'s console…")
            Thread.sleep(forTimeInterval: 3)
            result = try shell.run(command)
        }
        if result.output.contains("no-session") {
            throw RunInError("Nobody is logged in at VM \(name)'s console as \(user), so games can't open windows there.",
                             hints: ["Turn on automatic login for \(user) in the VM (Cirrus Labs' images have it on)."])
        }
        if result.output.contains("locked") {
            throw RunInError("VM \(name)'s screen is locked, so games can't come to the front there.",
                             hints: ["Unlock it (tart run \(name) shows its screen), and turn off its screen lock."])
        }
    }

    /// The wrapps' Wine is x86_64, so it runs under Rosetta, which a fresh
    /// macOS install doesn't have.
    private func ensureRosetta(_ shell: VMShell) throws {
        if try shell.run("/usr/bin/arch -x86_64 /usr/bin/true").status == 0 { return }
        say("Installing Rosetta in VM \(name)…")
        let install = try shell.run("sudo -n /usr/sbin/softwareupdate --install-rosetta --agree-to-license")
        guard install.status == 0 else {
            throw RunInError("Rosetta isn't installed in VM \(name), and installing it failed: \(install.output.trimmingCharacters(in: .whitespacesAndNewlines))",
                             hints: ["Install it in the VM: softwareupdate --install-rosetta --agree-to-license"])
        }
    }
}
