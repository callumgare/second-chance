import ArgumentParser
import Foundation

/// `run-in`: Second Chance's developer CLI, run somewhere other than where
/// it's started. sc itself only ever runs where it's started; this uses its
/// command line, never its code.
public struct RunIn: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "run-in",
        abstract: "Run sc's commands somewhere other than here: a Screen Slots slot, the person's own screen, a tart VM.",
        discussion: "sc itself only runs where it's started. See docs/dev-cli.md#run-in.",
        subcommands: [SlotCommand.self, HostCommand.self, HereCommand.self, ClaimCommand.self, ReleaseCommand.self,
                      StatusCommand.self, ShardsCommand.self, PuppetCommand.self, VMCommand.self, VMLaunchCommand.self],
        defaultSubcommand: SlotCommand.self
    )

    public init() {}

    /// The checkout, from the `./run-in` script.
    static var repoRoot: URL {
        if let root = ProcessInfo.processInfo.environment["RUN_IN_REPO_ROOT"], !root.isEmpty {
            return URL(fileURLWithPath: root)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    /// How to run this tool again, as a command for a shell: the `./run-in`
    /// script, which rebuilds only when something changed.
    static var selfCommand: String {
        Shell.quote(repoRoot.appendingPathComponent("run-in").path)
    }
}

/// `run-in vm <name> -- test integration …`.
struct VMCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "vm",
        abstract: "Run an sc integration test here with each game's launch in a tart VM.",
        discussion: """
        Builds stay on this Mac; each game's launch-and-quit runs in the VM, through sc's --launcher \
        (run-in vm-launch). A stopped VM is started headless first and stopped afterwards; one already \
        running is left so. The VM must accept the SSH key (--ssh-key or RUN_IN_VM_SSH_KEY) for its \
        user (--user or RUN_IN_VM_USER, default admin), have that user logged in at its console, and \
        tart finds it through TART_HOME. A VM has no hardware OpenGL, so games that draw with Direct3D \
        are built but not launched.

        Example: run-in vm sc-sequoia -- test integration old-clock
        """
    )

    @OptionGroup var access: VMAccess

    @Argument(help: ArgumentHelp("The tart VM.", valueName: "vm"))
    var name: String

    @Argument(parsing: .postTerminator, help: ArgumentHelp("The sc command, after --.", valueName: "sc-argument"))
    var scArguments: [String] = []

    func validate() throws {
        guard scArguments.starts(with: ["test", "integration"]) else {
            throw ValidationError("run-in vm runs an integration test: give it `-- test integration …`.")
        }
    }

    func run() throws {
        let say = VMLaunchCommand.say
        let vm = TartVM(name: name, access: access, say: say)
        let prepared = try vm.prepare()
        say("VM \(name) is ready (\(prepared.target)).")
        let launcher = Self.launcherCommand(name: name, access: access, target: prepared.target)
        let sc = RunIn.repoRoot.appendingPathComponent("sc").path
        let status: Int32
        do {
            status = try Shell.runInForeground([sc] + scArguments + ["--launcher", launcher])
        } catch {
            if prepared.startedHere { vm.stop() }
            throw error
        }
        if prepared.startedHere {
            say("Stopping VM \(name)…")
            vm.stop()
        }
        if status != 0 { throw ExitCode(status) }
    }

    /// The `--launcher` sc passes on to its tests: the VM's address, so a
    /// launch never runs tart. They run it with the test host's environment,
    /// which has nothing of this one's but what sc puts there, so the access
    /// goes in the command itself.
    static func launcherCommand(name: String, access: VMAccess, target: String) -> String {
        ([RunIn.selfCommand, "vm-launch"] + (access.flags + ["--target", target]).map(Shell.quote) + [Shell.quote(name)])
            .joined(separator: " ")
    }
}
