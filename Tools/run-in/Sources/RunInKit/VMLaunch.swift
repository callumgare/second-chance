import ArgumentParser
import Foundation

/// The integration tests' external launcher for a tart VM
/// (docs/testing.md#launching-somewhere-else): `run-in vm` hands it to
/// `sc test integration --launcher`, and the tests call it with
/// `capabilities` once and `launch …` for each game.
struct VMLaunchCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "vm-launch",
        abstract: "The integration tests' launcher for a tart VM: what run-in vm passes as sc's --launcher.",
        discussion: """
        Called by the tests, as `vm-launch [--user u] [--ssh-key k] [--target user@ip] <vm> capabilities` (prints what \
        the VM lacks, as JSON) or `… <vm> launch --wrapp <app> --puppeteer <app> --game <slug> --out <dir> \
        [--steam-sign-in <dir>] -- <WrappPuppeteer arguments>`. A launch starts the VM if it's stopped \
        (and stops it after), unless --target says where run-in vm has it running already; it copies WrappPuppeteer and the wrapp in, runs WrappPuppeteer in the VM's GUI \
        session, and writes its exit code, logs and diagnostics to --out. See docs/testing.md#testing-in-a-vm.
        """
    )

    @OptionGroup var access: VMAccess

    @Option(help: ArgumentHelp("The address, user@ip, of the VM run-in vm has prepared, so a launch needs only SSH and never tart.",
                               valueName: "user@ip"))
    var target: String?

    @Argument(help: ArgumentHelp("The tart VM.", valueName: "vm"))
    var name: String

    @Argument(parsing: .captureForPassthrough, help: ArgumentHelp("capabilities, or launch and its options.", valueName: "request"))
    var request: [String] = []

    func run() throws {
        switch request.first {
        case "capabilities":
            FileHandle.standardOutput.write(Data((Self.capabilitiesJSON(vm: name) + "\n").utf8))
        case "launch":
            let launch = try LaunchRequest.parse(Array(request.dropFirst()))
            if let target {
                // The tests run this with the test host as the process macOS
                // asks about files for, and tart reading a VM folder on an
                // external disk waited for ever on a question nobody could
                // answer. run-in vm has started the VM: SSH is enough.
                let shell = VMShell(name: name, target: target, sshKey: access.resolvedKey)
                try VMLaunchJob(shell: shell, request: launch, say: Self.say).run()
                return
            }
            let vm = TartVM(name: name, access: access, say: Self.say)
            let prepared = try vm.prepare()
            defer { if prepared.startedHere { vm.stop() } }
            let shell = VMShell(name: name, target: prepared.target, sshKey: vm.sshKey)
            try VMLaunchJob(shell: shell, request: launch, say: Self.say).run()
        default:
            throw ValidationError("vm-launch takes capabilities or launch after the VM's name.")
        }
    }

    /// A VM's GPU has Metal but no hardware OpenGL, so Wine's Direct3D gets no
    /// rendering context there.
    static func capabilitiesJSON(vm: String) -> String {
        #"{"name":"VM \#(vm)","lacks":["hardware-opengl"]}"#
    }

    static func say(_ message: String) {
        FileHandle.standardError.write(Data("[run-in] \(message)\n".utf8))
    }
}

/// What the tests ask a launch for.
struct LaunchRequest: ParsableArguments {
    @Option(help: ArgumentHelp("The wrapp to launch.", valueName: "app"))
    var wrapp: String

    @Option(help: ArgumentHelp("WrappPuppeteer.app.", valueName: "app"))
    var puppeteer: String

    @Option(help: ArgumentHelp("The game's slug: its logs' folder.", valueName: "slug"))
    var game: String

    @Option(help: ArgumentHelp("Where to put what the launch brings back.", valueName: "dir"))
    var out: String

    @Option(help: ArgumentHelp("A Steam sign-in store to carry in for the launch, and back out to --out/steam-sign-in.", valueName: "dir"))
    var steamSignIn: String?

    @Argument(parsing: .postTerminator, help: ArgumentHelp("WrappPuppeteer's arguments after the wrapp.", valueName: "argument"))
    var puppeteerArguments: [String] = []
}

/// One game's launch-and-quit in the VM.
struct VMLaunchJob {
    let shell: VMShell
    let request: LaunchRequest
    let say: (String) -> Void

    /// Every job's folder in the VM starts with this, and every LaunchAgent's
    /// label, so a run stopped partway is cleared up by the next.
    static let jobPrefix = "/tmp/run-in-vm-launch-"
    static let agentPrefix = "au.gare.callum.second-chance.run-in.vm-launch."

    func run() throws {
        let wrapp = URL(fileURLWithPath: request.wrapp)
        let puppeteer = URL(fileURLWithPath: request.puppeteer)
        let out = URL(fileURLWithPath: request.out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let puppeteerExecutable = Self.bundleValue("CFBundleExecutable", of: puppeteer) else {
            throw RunInError("\(puppeteer.path) isn't an app (it has no CFBundleExecutable).")
        }
        let id = UUID().uuidString.prefix(8).lowercased()
        let job = Self.jobPrefix + id
        let agent = Self.agentPrefix + id

        // A run stopped partway (the test host killed) leaves its job, and
        // whatever it was running, in the VM.
        _ = try? shell.run(Self.cleanupScript(agentPattern: Self.agentPrefix, jobPrefix: Self.jobPrefix))

        let steamRoot = request.steamSignIn.map { Self.guestPath(forLocal: $0, home: NSHomeDirectory()) }
        defer {
            if let steamRoot { _ = try? shell.run("rm -rf \(Shell.quotePath(steamRoot))") }
            _ = try? shell.run(Self.cleanupScript(agentPattern: agent, jobPrefix: job))
        }

        say("Copying \(wrapp.lastPathComponent) and \(puppeteer.lastPathComponent) into VM \(shell.name)…")
        try shell.check("mkdir -p \(job)/wrapp")
        try shell.send(puppeteer, to: job)
        try shell.send(wrapp, to: "\(job)/wrapp")
        if let steamSignIn = request.steamSignIn, let steamRoot { try copySteamSignIn(from: steamSignIn, to: steamRoot) }

        let script = Self.jobScript(job: job, bundleID: Self.bundleValue("CFBundleIdentifier", of: wrapp) ?? "", gameSlug: request.game,
                                    puppeteer: "\(puppeteer.lastPathComponent)/Contents/MacOS/\(puppeteerExecutable)",
                                    arguments: request.puppeteerArguments)
        try shell.write(script, to: "\(job)/run.sh")
        try shell.write(Self.agentPlist(label: agent, script: "\(job)/run.sh"), to: "\(job)/agent.plist")
        try shell.check("chmod +x \(job)/run.sh && launchctl bootstrap gui/$(id -u) \(job)/agent.plist")
        say("Launching \(wrapp.lastPathComponent) in VM \(shell.name)…")

        let exitCode = try waitForStatus(job: job)
        try Data("\(exitCode)\n".utf8).write(to: out.appendingPathComponent("exit-code"))
        for file in ["puppeteer.ndjson", "game.ndjson", "puppeteer.out"] {
            try shell.read("\(job)/\(file)").write(to: out.appendingPathComponent(file))
        }
        if let diagnostics = try? shell.read("\(job)/diagnostics.tar"), !diagnostics.isEmpty {
            try diagnostics.write(to: out.appendingPathComponent("diagnostics.tar"))
        }
        if let steamRoot {
            let back = out.appendingPathComponent("steam-sign-in")
            do {
                try FileManager.default.createDirectory(at: back, withIntermediateDirectories: true)
                try shell.receive(steamRoot + "/session", into: back)
            } catch {
                say("Couldn't bring the VM's Steam sign-in back: \(error.localizedDescription)")
            }
        }
    }

    /// WrappPuppeteer bounds every one of its own waits; this only stops a run
    /// that hangs outright, or a VM that went away. Each ssh waits in the VM
    /// for the status file, for up to 10 minutes, then asks again.
    private func waitForStatus(job: String) throws -> Int32 {
        let deadline = Date().addingTimeInterval(2 * 60 * 60)
        let wait = "for i in $(seq 1 300); do [ -s \(job)/status ] && break; sleep 2; done; cat \(job)/status 2>/dev/null"
        while Date() < deadline {
            if let result = try? shell.run(wait), result.status == 0,
               let code = Int32(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return code
            }
        }
        throw RunInError("WrappPuppeteer didn't finish in VM \(shell.name) within 2 hours.")
    }

    /// The sign-in store is put at the same place in the VM, under its user's
    /// home where it's under this one's.
    private func copySteamSignIn(from local: String, to root: String) throws {
        let session = URL(fileURLWithPath: local).appendingPathComponent("session")
        guard FileManager.default.fileExists(atPath: session.path) else {
            throw RunInError("There's no Steam sign-in in \(local) (no session/ there).")
        }
        try shell.check("mkdir -p \(Shell.quotePath(root)) && chmod 700 \(Shell.quotePath(root)) && rm -rf \(Shell.quotePath(root + "/session"))")
        try shell.send(session, to: root)
        try shell.check("chmod 700 \(Shell.quotePath(root + "/session")) && touch \(Shell.quotePath(root + "/session.lock"))")
    }

    static func guestPath(forLocal path: String, home: String) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        return path.hasPrefix(home + "/") ? "~/" + path.dropFirst(home.count + 1) : path
    }

    static func bundleValue(_ key: String, of app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return plist[key] as? String
    }

    // MARK: - The job in the VM

    /// Run in the VM's GUI session as a one-off LaunchAgent: WrappPuppeteer
    /// needs a WindowServer, which an SSH session doesn't have.
    static func jobScript(job: String, bundleID: String, gameSlug: String, puppeteer: String, arguments: [String]) -> String {
        let quotedArguments = arguments.map(Shell.quote).joined(separator: " ")
        return """
        #!/bin/bash
        # Written by run-in vm-launch: one game's launch-and-quit.
        J=\(job)
        wrapp=$(ls -d "$J"/wrapp/*.app | head -1)
        # Without a wrapp the patterns below would match every app's processes.
        if [ ! -d "$wrapp" ]; then echo 70 > "$J/status"; exit 0; fi
        # WrappPuppeteer expects the save warning; a leftover "don't show again" hides it
        # (in wrapp-settings/, or beside it for a wrapp built before volumes).
        rm -f "$HOME/Library/Application Support/\(bundleID)/wrapp-settings/dont-show-save-warning" \\
          "$HOME/Library/Application Support/\(bundleID)/dont-show-save-warning"
        # macOS checks a freshly copied app the first time it's opened, the
        # whole bundle, which on a VM's disk can take minutes: longer than
        # WrappPuppeteer waits for the save warning. Open it once the same way,
        # through LaunchServices, and quit it as soon as it's running — when its
        # launch log appears — so that's over before WrappPuppeteer's clock starts.
        logs="$HOME/Library/Logs/SecondChance/\(gameSlug)"
        open -g -j -n "$wrapp"
        for i in $(seq 1 900); do
          [ -n "$(find "$logs" -name 'launch-*.log' -newer "$J/run.sh" 2>/dev/null)" ] && break
          sleep 1
        done
        pkill -TERM -f "$wrapp/Contents/"
        for i in $(seq 1 30); do pgrep -f "$wrapp/Contents/" >/dev/null || break; sleep 1; done
        pkill -9 -f "$wrapp/Contents/"
        start=$(date -v-5S "+%Y-%m-%d %H:%M:%S")
        "$J/\(puppeteer)" "$wrapp" \(quotedArguments) > "$J/puppeteer.out" 2>&1 &
        pid=$!
        wait "$pid"
        code=$?
        log show --start "$start" --predicate "processIdentifier == $pid AND subsystem BEGINSWITH 'au.gare.callum.second-chance'" \\
          --style ndjson --info --debug > "$J/puppeteer.ndjson" 2>/dev/null
        log show --start "$start" --predicate "subsystem == 'au.gare.callum.second-chance.WrappTemplate'" --style ndjson --info --debug > "$J/game.ndjson" 2>/dev/null
        bundles=$(find "$HOME/Library/Logs/SecondChance/diagnostics" -mindepth 1 -maxdepth 1 -type d -newer "$J/run.sh" 2>/dev/null)
        [ -n "$bundles" ] && tar -cf "$J/diagnostics.tar" $bundles 2>/dev/null
        echo "$code" > "$J/status"
        """
    }

    static func agentPlist(label: String, script: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(label)</string>
        <key>ProgramArguments</key><array><string>/bin/bash</string><string>\(script)</string></array>
        <key>RunAtLoad</key><true/>
        <key>LimitLoadToSessionType</key><string>Aqua</string>
        </dict></plist>
        """
    }

    /// Stop LaunchAgents whose labels contain `agentPattern`, kill what's
    /// running from paths starting `jobPrefix`, and remove those paths. The
    /// pattern for pkill brackets its last letter (`launc[h]`), so this
    /// script's own command line doesn't match it. Both are fixed strings
    /// of run-in's, never empty, so neither can match everything.
    static func cleanupScript(agentPattern: String, jobPrefix: String) -> String {
        let last = jobPrefix.last.map(String.init) ?? ""
        let pkillPattern = String(jobPrefix.dropLast()) + "[\(last)]"
        return """
        for l in $(launchctl list | awk '{print $3}' | grep -F '\(agentPattern)'); do launchctl bootout gui/$(id -u)/$l 2>/dev/null; done
        pkill -9 -f '\(pkillPattern)' 2>/dev/null
        rm -rf \(jobPrefix)*
        true
        """
    }
}
