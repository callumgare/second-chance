import Foundation
import Testing
@testable import RunInKit

/// What run-in sends to a VM and says to the tests. The launches themselves
/// need a VM (`run-in vm`); these check the pieces.
@Suite("run-in vm-launch")
struct VMLaunchTests {
    /// Whether bash parses `script` (`bash -n`), without running it.
    private func parses(_ script: String) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n"]
        let input = Pipe()
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(Data(script.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    @Test("The job script is valid bash, opens the wrapp once before WrappPuppeteer, and passes the tests' arguments on")
    func jobScript() throws {
        let script = VMLaunchJob.jobScript(job: "/tmp/run-in-vm-launch-abcd1234", bundleID: "au.gare.callum.second-chance.program.nancy-drew.ghost-dogs",
                                           gameSlug: "ghost-dogs", puppeteer: "WrappPuppeteer.app/Contents/MacOS/WrappPuppeteer",
                                           arguments: ["--max-runtime", "2700", "it's"])
        #expect(try parses(script))
        #expect(script.contains("Logs/SecondChance/ghost-dogs"))
        let warmUp = try #require(script.range(of: "open -g -j -n \"$wrapp\""))
        let puppeteer = try #require(script.range(of: #""$J/WrappPuppeteer.app/Contents/MacOS/WrappPuppeteer" "$wrapp" '--max-runtime' '2700' 'it'\''s'"#))
        #expect(warmUp.lowerBound < puppeteer.lowerBound)
        #expect(script.contains("nancy-drew.ghost-dogs/wrapp-settings/dont-show-save-warning"))
        #expect(script.contains("nancy-drew.ghost-dogs/dont-show-save-warning"))
        // No wrapp, no pkill with a pattern that would match every app.
        let guardLine = try #require(script.range(of: "if [ ! -d \"$wrapp\" ]"))
        let firstKill = try #require(script.range(of: "pkill"))
        #expect(guardLine.lowerBound < firstKill.lowerBound)
    }

    @Test("Cleanup never matches its own command line, and removes the job", arguments: [
        ("/tmp/run-in-vm-launch-abcd1234", "pkill -9 -f '/tmp/run-in-vm-launch-abcd123[4]'", "rm -rf /tmp/run-in-vm-launch-abcd1234*"),
        (VMLaunchJob.jobPrefix, "pkill -9 -f '/tmp/run-in-vm-launch[-]'", "rm -rf /tmp/run-in-vm-launch-*"),
    ])
    func cleanup(jobPrefix: String, pkill: String, remove: String) throws {
        let script = VMLaunchJob.cleanupScript(agentPattern: VMLaunchJob.agentPrefix, jobPrefix: jobPrefix)
        #expect(try parses(script))
        #expect(script.contains(pkill))
        #expect(script.contains(remove))
    }

    @Test("Paths are quoted for the shell, leaving ~/ to expand")
    func quoting() {
        #expect(Shell.quotePath("~/Library/Application Support/SecondChance") == "~/'Library/Application Support/SecondChance'")
        #expect(Shell.quotePath("/tmp/it's") == #"'/tmp/it'\''s'"#)
    }

    @Test("A sign-in store under this user's home goes under the VM user's")
    func guestPath() {
        #expect(VMLaunchJob.guestPath(forLocal: "/Users/me/Library/Application Support/SecondChance/stores/steam/sign-in", home: "/Users/me")
            == "~/Library/Application Support/SecondChance/stores/steam/sign-in")
        #expect(VMLaunchJob.guestPath(forLocal: "/Users/Shared/sign-in", home: "/Users/me/") == "/Users/Shared/sign-in")
        #expect(VMLaunchJob.guestPath(forLocal: "/Users/meyer/x", home: "/Users/me") == "/Users/meyer/x")
    }

    @Test("A VM says it lacks hardware OpenGL, as JSON the tests read")
    func capabilities() throws {
        let json = try #require(try JSONSerialization.jsonObject(with: Data(VMLaunchCommand.capabilitiesJSON(vm: "sc-sequoia").utf8)) as? [String: Any])
        #expect(json["lacks"] as? [String] == ["hardware-opengl"])
        #expect(json["name"] as? String == "VM sc-sequoia")
    }

    @Test("The tests' request parses, WrappPuppeteer's arguments after --")
    func request() throws {
        let request = try LaunchRequest.parse(["--wrapp", "/a/Game.app", "--puppeteer", "/b/WrappPuppeteer.app", "--game", "old-clock",
                                               "--out", "/c", "--", "--max-runtime", "2700"])
        #expect(request.wrapp == "/a/Game.app" && request.game == "old-clock" && request.steamSignIn == nil)
        #expect(request.puppeteerArguments == ["--max-runtime", "2700"])
    }

    @Test("vm-launch takes the VM's name, then the tests' request whole")
    func vmLaunchParses() throws {
        let command = try #require(try RunIn.parseAsRoot(["vm-launch", "--user", "admin", "--ssh-key", "/k", "sc-sequoia", "launch",
                                                          "--wrapp", "/a.app", "--", "--quit-from-menu"]) as? VMLaunchCommand)
        #expect(command.name == "sc-sequoia")
        #expect(command.access.resolvedUser == "admin" && command.access.resolvedKey == "/k")
        #expect(command.request == ["launch", "--wrapp", "/a.app", "--", "--quit-from-menu"])
    }

    @Test("run-in vm takes only an integration test")
    func vmTakesIntegration() throws {
        #expect(throws: (any Error).self) { try RunIn.parseAsRoot(["vm", "sc-sequoia", "--", "app", "build"]) }
        let command = try #require(try RunIn.parseAsRoot(["vm", "sc-sequoia", "--", "test", "integration", "old-clock"]) as? VMCommand)
        #expect(command.scArguments == ["test", "integration", "old-clock"])
    }
}

@Suite("run-in vm")
struct VMCommandTests {
    @Test("The launcher it hands sc carries the VM's address and access, quoted for a shell")
    func launcherCommand() throws {
        let access = try VMAccess.parse(["--user", "admin", "--ssh-key", "/Volumes/My Disk/key"])
        let command = VMCommand.launcherCommand(name: "sc-sequoia", access: access, target: "admin@192.168.64.6")
        #expect(command.hasSuffix(" vm-launch '--user' 'admin' '--ssh-key' '/Volumes/My Disk/key' '--target' 'admin@192.168.64.6' 'sc-sequoia'"))
        let parsed = try #require(try RunIn.parseAsRoot(["vm-launch", "--user", "admin", "--ssh-key", "/Volumes/My Disk/key",
                                                         "--target", "admin@192.168.64.6", "sc-sequoia", "capabilities"]) as? VMLaunchCommand)
        #expect(parsed.target == "admin@192.168.64.6" && parsed.request == ["capabilities"])
    }
}

@Suite("run-in's tart VMs")
struct TartVMTests {
    @Test("tart's VM list maps names to states")
    func parseList() {
        let json = """
        [
          { "Name" : "sc-sequoia", "Running" : false, "State" : "stopped", "Source" : "local" },
          { "Name" : "sc-tahoe", "Running" : true, "State" : "running", "Source" : "local" },
          { "Name" : "no-state", "Running" : true, "Source" : "local" }
        ]
        """
        #expect(TartVM.parseList(json) == ["sc-sequoia": "stopped", "sc-tahoe": "running", "no-state": "running"])
        #expect(TartVM.parseList("not json").isEmpty)
    }

    @Test("A child's exit status, or 128 + the signal that killed it, comes back")
    func foreground() throws {
        #expect(try Shell.runInForeground(["/bin/sh", "-c", "exit 3"]) == 3)
        let killed = try Shell.runInForeground(["/bin/sh", "-c", "kill -TERM $$"])
        #expect(killed == 128 + SIGTERM, "\(killed)")
    }
}
