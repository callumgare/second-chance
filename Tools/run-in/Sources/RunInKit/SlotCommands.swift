import ArgumentParser
import Foundation

/// What an sc command needs of the copy a slot gets, as `sc runtime prepare`
/// reads it (`SC_RUNTIME_BUILD`, `SC_RUNTIME_ENV`): the repo's
/// screen-slots.yaml passes both through to it.
struct SCNeeds: Equatable {
    var build = "tests"
    var environment: [String] = []

    static func of(_ arguments: [String]) -> SCNeeds {
        var needs = SCNeeds()
        switch arguments.first {
        // A scenario on a wrapp needs only WrappPuppeteer, which the app's build makes.
        case "test" where arguments.dropFirst().first == "scenario": needs.build = "app"
        case "test": needs.build = "tests"
        case "app", "wrapp", "puppet", "screenshot": needs.build = "app"
        default: needs.build = "none"
        }
        var sources = option("--source", in: arguments)?.split(separator: ",").map(String.init) ?? []
        // A wrapp built from Steam, or as Big Fish's test account, needs them as a test of that source does.
        if arguments.prefix(2) == ["wrapp", "build"], let from = option("--from", in: arguments),
           from != "big-fish" || !arguments.contains("--big-fish-trial") {
            sources.append(from)
        }
        if sources.contains("steam") || sources.contains("all") { needs.environment.append("steam") }
        if sources.contains("big-fish") || sources.contains("all") { needs.environment.append("big-fish") }
        return needs
    }

    var variables: [String: String] {
        var variables = ["SC_RUNTIME_BUILD": build]
        if !environment.isEmpty { variables["SC_RUNTIME_ENV"] = environment.joined(separator: ",") }
        return variables
    }

    /// An option's value, as `--name value` or `--name=value`.
    static func option(_ name: String, in arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument == name, index + 1 < arguments.count { return arguments[index + 1] }
            if argument.hasPrefix(name + "=") { return String(argument.dropFirst(name.count + 1)) }
        }
        return nil
    }
}

/// How long and why, for a claim run-in makes.
struct ClaimOptions: ParsableArguments {
    @Option(help: ArgumentHelp("What it's for, as others will see it: needed when run-in has to claim a slot.", valueName: "text"))
    var purpose: String?

    @Option(name: .customLong("for"), help: ArgumentHelp("How long a claim run-in makes lasts, like 2h (Screen Slots' default if left out).",
                                                         valueName: "time"))
    var duration: String?

    func claimArguments() throws -> [String] {
        guard let purpose, !purpose.isEmpty else {
            throw ValidationError("This session holds no slot to use, so run-in claims one, and a claim needs --purpose \"…\".")
        }
        return ["--purpose", purpose] + (duration.map { ["--for", $0] } ?? [])
    }
}

/// Where a run goes, worked out against Screen Slots' list.
enum SlotChoice {
    /// A slot this session holds, named or the only one; or nil to claim.
    /// The person's own screen counts only when asked for (`release`): a
    /// run goes there only through `run-in here`.
    static func held(named name: String?, in list: SlotsList, ancestors: Set<Int32>, host: String? = nil,
                     includingOwnScreen: Bool = false) throws -> Slot? {
        let mine = list.slots.filter {
            $0.isHeld(byAncestors: ancestors, localHost: list.host) && (includingOwnScreen || !$0.isOwnScreen)
        }
        if let name {
            return mine.first { $0.address(from: list.host) == name || $0.name == name && $0.host == list.host }
        }
        let candidates = host.map { host in mine.filter { $0.host == host } } ?? mine
        if candidates.count > 1 {
            throw RunInError("This session holds \(candidates.count) slots: name one.",
                             hints: candidates.map { "./run-in slot \($0.address(from: list.host)) -- …" })
        }
        return candidates.first
    }

    /// The person's own screen on this Mac.
    static func ownScreen(in list: SlotsList, user: String = NSUserName()) -> Slot? {
        list.slots.first { $0.isOwnScreen && $0.host == list.host && $0.user == user }
    }
}

/// `--bundle` paths a slot's copy doesn't have, a port in progress in
/// `.local/` above all: put in the slot's home and the argument pointed there.
enum BundleCarry {
    static let folder = "run-in-bundles"

    /// Each `--bundle` value outside the paths a project run sends, with
    /// where it goes in the slot.
    static func plan(_ arguments: [String], repoRoot: URL, slotHome: String) -> (arguments: [String], carried: [(local: URL, remote: String)]) {
        var rewritten: [String] = []
        var carried: [(URL, String)] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            var value: String?
            var joined = false
            if argument == "--bundle", index + 1 < arguments.count {
                value = arguments[index + 1]
            } else if argument.hasPrefix("--bundle=") {
                value = String(argument.dropFirst("--bundle=".count))
                joined = true
            }
            guard let path = value else {
                rewritten.append(argument)
                index += 1
                continue
            }
            let expanded = (path as NSString).expandingTildeInPath
            let local = (expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : repoRoot.appendingPathComponent(expanded)).standardizedFileURL
            let inBundles = local.path.hasPrefix(repoRoot.appendingPathComponent("Bundles").path + "/")
            if inBundles {
                rewritten += joined ? [argument] : [argument, path]
            } else {
                let remote = "\(slotHome)/\(folder)/\(local.lastPathComponent)"
                carried.append((local, remote))
                rewritten += joined ? ["--bundle=\(remote)"] : ["--bundle", remote]
            }
            index += joined ? 1 : 2
        }
        return (rewritten, carried)
    }

    /// Put a bundle's files in the slot, folder by folder.
    static func put(_ local: URL, as remote: String, slot: String, slotHome: String, slots: ScreenSlots) throws {
        let fm = FileManager.default
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: local.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw RunInError("--bundle \(local.path) isn't a folder.")
        }
        let base = String(remote.dropFirst(slotHome.count + 1))
        for (folder, files) in filesByFolder(local, base: base).sorted(by: { $0.key < $1.key }) {
            let status = try slots.foreground(["put", slot] + files + ["--to", folder])
            guard status == 0 else { throw RunInError("Couldn't put \(local.lastPathComponent)'s files in \(slot).") }
        }
    }

    /// A bundle's files, by the folder each goes to under `base`. The folder
    /// is walked with its links resolved first: a worktree's `.local` is a
    /// link to the main checkout's, and the walk hands back each file's
    /// resolved path, which an unresolved prefix doesn't match, so every file
    /// went to the top folder.
    static func filesByFolder(_ local: URL, base: String) -> [String: [String]] {
        let root = local.resolvingSymlinksInPath().standardizedFileURL
        var byFolder: [String: [String]] = [:]
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        while let file = walker?.nextObject() as? URL {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let folder = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            let relative = folder == root.path ? "" : String(folder.dropFirst(root.path.count))
            byFolder[base + relative, default: []].append(file.path)
        }
        return byFolder
    }
}

/// Run sc where a slot (or the person's own screen) is.
enum SlotRun {
    static func run(slot: Slot, list: SlotsList, slots: ScreenSlots, scArguments: [String], ownScreen: Bool) throws -> Int32 {
        let address = slot.address(from: list.host)
        var arguments = scArguments
        var environment = ProcessInfo.processInfo.environment
        if ownScreen {
            // The person's own screen runs in the checkout itself, which
            // builds what it runs; sc there must be told it may use it.
            environment["SC_RUNTIME_BUILD"] = "none"
            if !arguments.contains("--here") { arguments.append("--here") }
        } else {
            environment.merge(SCNeeds.of(arguments).variables) { _, new in new }
            showWindows(in: &environment)
            let home = "/Users/\(slot.user)"
            let carry = BundleCarry.plan(arguments, repoRoot: RunIn.repoRoot, slotHome: home)
            for bundle in carry.carried {
                VMLaunchCommand.say("Putting \(bundle.local.lastPathComponent) in \(address)…")
                try BundleCarry.put(bundle.local, as: bundle.remote, slot: address, slotHome: home, slots: slots)
            }
            arguments = carry.arguments
        }
        VMLaunchCommand.say("Running in \(address): ./sc \(arguments.joined(separator: " "))")
        let workspace = ownScreen ? ["--workspace", "checkout"] : []
        return try slots.foreground(["run", address] + workspace + ["--", "./sc"] + arguments, environment: environment)
    }

    /// What tells a headless build to show Second Chance's window
    /// (CLIBuilder), as `sc --debug show-ui` does.
    static let showUISetting = "SECOND_CHANCE_SHOW_UI"

    /// A slot is a screen nobody works at, so a build there shows its window,
    /// as a person building would see it, for whoever watches the slot. A
    /// setting already made (`SECOND_CHANCE_SHOW_UI=0` hides it) is kept.
    static func showWindows(in environment: inout [String: String]) {
        if environment[showUISetting] == nil { environment[showUISetting] = "1" }
    }

    /// Claim, then decode which slot it gave.
    static func claim(_ arguments: [String], slots: ScreenSlots) throws -> String {
        let reply = try slots.json(ClaimReply.self, ["claim"] + arguments)
        VMLaunchCommand.say(reply.note ?? "Claimed \(reply.slot.name).")
        return reply.slot.name
    }

    /// Claim, wait until the slot is logged in, and find it in the list: the
    /// slot this session holds now that it didn't before. (A claim's reply
    /// names another Mac's slot without its `@host`, the list with it.) The
    /// list shows another Mac's claim a moment after the claim returns, so
    /// it's read until the slot turns up.
    static func claimAndFind(_ arguments: [String], slots: ScreenSlots) throws -> (Slot, SlotsList) {
        let ancestors = Processes.ancestors()
        let before = try slots.list()
        let heldBefore = Set(before.slots.filter { $0.isHeld(byAncestors: ancestors, localHost: before.host) }.map { $0.address(from: before.host) })
        _ = try claim(arguments, slots: slots)
        let deadline = Date().addingTimeInterval(60)
        var list = try slots.list()
        var found = newlyHeld(in: list, before: heldBefore, ancestors: ancestors)
        while found == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            list = try slots.list()
            found = newlyHeld(in: list, before: heldBefore, ancestors: ancestors)
        }
        guard let claimed = found else {
            throw RunInError("Claimed a slot but it didn't appear as yours in Screen Slots' list within a minute.",
                             hints: ["`./run-in status` shows what this session holds; `./run-in release` lets it go."])
        }
        let address = claimed.address(from: list.host)
        if claimed.state != "inUse" {
            VMLaunchCommand.say("Waiting for \(address) to be logged in…")
            let status = try slots.foreground(["wait-for-slot", address, "--timeout", "3m"])
            guard status == 0 else { throw RunInError("\(address) wasn't ready within 3 minutes.") }
            list = try slots.list()
        }
        return (list.slots.first { $0.address(from: list.host) == address } ?? claimed, list)
    }

    static func newlyHeld(in list: SlotsList, before: Set<String>, ancestors: Set<Int32>) -> Slot? {
        list.slots.first { $0.isHeld(byAncestors: ancestors, localHost: list.host) && !before.contains($0.address(from: list.host)) }
    }

    struct ClaimReply: Decodable {
        struct Named: Decodable {
            let name: String
            let host: String?
        }
        let note: String?
        let slot: Named
    }
}

/// `./run-in [slot [<name>]] -- <sc arguments>`.
struct SlotCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "slot",
        abstract: "Run an sc command in a Screen Slots slot (the default).",
        discussion: """
        Uses the slot this agent session holds (or the one named), else claims a free one on this Mac \
        (run-in host any lets Screen Slots pick the Mac with the most room), which \
        needs --purpose. The repo's screen-slots.yaml builds and stages here first (sc runtime \
        prepare) and sends the copy over; run-in sets SC_RUNTIME_BUILD and SC_RUNTIME_ENV from the \
        command (tests for sc test, the app for app, wrapp and puppet, the Steam sign-in or Big Fish \
        account for those --source values). A --bundle outside Bundles/ (a port in .local/) is put in \
        the slot's home first. The slot stays claimed for the next command: ./run-in release ends it.

        Examples:
          ./run-in --purpose "Old Clock's menus" -- test integration old-clock
          ./run-in slot slot-2 -- wrapp build iji --bundle .local/porting/iji/bundle
        """
    )

    @OptionGroup var claim: ClaimOptions

    @Argument(help: ArgumentHelp("The slot, as slot-1 or slot-1@other-mac.", valueName: "slot"))
    var name: String?

    @Argument(parsing: .postTerminator, help: ArgumentHelp("The sc command, after --.", valueName: "sc-argument"))
    var scArguments: [String] = []

    func validate() throws {
        if scArguments.isEmpty { throw ValidationError("Give the sc command after --.") }
    }

    func run() throws {
        let slots = try ScreenSlots()
        var list = try slots.list()
        var slot = try SlotChoice.held(named: name, in: list, ancestors: Processes.ancestors())
        if slot == nil {
            let found = try SlotRun.claimAndFind((name.map { [$0] } ?? []) + claim.claimArguments(), slots: slots)
            (slot, list) = (found.0, found.1)
        }
        guard let slot else { throw RunInError("No slot to run in.") }
        let status = try SlotRun.run(slot: slot, list: list, slots: slots, scArguments: scArguments, ownScreen: false)
        if status != 0 { throw ExitCode(status) }
    }
}

/// `./run-in host <mac> -- …`.
struct HostCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "host",
        abstract: "Run an sc command in a slot on a given Mac, or on whichever has the most room (any).",
        discussion: "Uses a slot this session holds there, else claims one (--purpose). Otherwise as run-in slot."
    )

    @OptionGroup var claim: ClaimOptions

    @Argument(help: ArgumentHelp("The Mac, as Screen Slots names it, or any.", valueName: "mac"))
    var host: String

    @Argument(parsing: .postTerminator, help: ArgumentHelp("The sc command, after --.", valueName: "sc-argument"))
    var scArguments: [String] = []

    func validate() throws {
        if scArguments.isEmpty { throw ValidationError("Give the sc command after --.") }
    }

    func run() throws {
        let slots = try ScreenSlots()
        var list = try slots.list()
        let ancestors = Processes.ancestors()
        var slot = host == "any" ? try SlotChoice.held(named: nil, in: list, ancestors: ancestors)
                                 : try SlotChoice.held(named: nil, in: list, ancestors: ancestors, host: host)
        if slot == nil {
            let found = try SlotRun.claimAndFind(["--host", host] + claim.claimArguments(), slots: slots)
            (slot, list) = (found.0, found.1)
        }
        guard let slot else { throw RunInError("No slot to run in.") }
        let status = try SlotRun.run(slot: slot, list: list, slots: slots, scArguments: scArguments, ownScreen: false)
        if status != 0 { throw ExitCode(status) }
    }
}

/// `./run-in here -- …`.
struct HereCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "here",
        abstract: "Run an sc command on the person's own screen, in their GUI session: for signed builds.",
        discussion: """
        Only with the person's say-so for the task: its windows are on their screen. It runs in this \
        checkout itself (Screen Slots' workspace: checkout), where sc builds what it runs, with sc's \
        --here, in their login, where their keychain opens, so `./run-in here -- app build --sign identity` \
        signs with their certificate. Claims their screen first if this session doesn't hold it (--purpose).
        """
    )

    @OptionGroup var claim: ClaimOptions

    @Argument(parsing: .postTerminator, help: ArgumentHelp("The sc command, after --.", valueName: "sc-argument"))
    var scArguments: [String] = []

    func validate() throws {
        if scArguments.isEmpty { throw ValidationError("Give the sc command after --.") }
    }

    func run() throws {
        let slots = try ScreenSlots()
        var list = try slots.list()
        guard var screen = SlotChoice.ownScreen(in: list) else {
            throw RunInError("Screen Slots doesn't offer \(NSUserName())'s own screen on this Mac.",
                             hints: ["Its Settings say whether agents may use the person's screen."])
        }
        if !screen.isHeld(byAncestors: Processes.ancestors(), localHost: list.host) {
            _ = try SlotRun.claim([screen.name] + claim.claimArguments(), slots: slots)
            list = try slots.list()
            screen = SlotChoice.ownScreen(in: list) ?? screen
        }
        let status = try SlotRun.run(slot: screen, list: list, slots: slots, scArguments: scArguments, ownScreen: true)
        if status != 0 { throw ExitCode(status) }
    }
}

/// `./run-in claim`.
struct ClaimCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "claim",
        abstract: "Claim a slot for the commands that follow (any free one, the one named, or one on --host)."
    )

    @OptionGroup var claim: ClaimOptions

    @Option(help: ArgumentHelp("A Mac to claim on, or any for the one with the most room.", valueName: "mac"))
    var host: String?

    @Argument(help: ArgumentHelp("The slot.", valueName: "slot"))
    var name: String?

    func run() throws {
        let slots = try ScreenSlots()
        let claimed = try SlotRun.claim((name.map { [$0] } ?? []) + (host.map { ["--host", $0] } ?? []) + claim.claimArguments(),
                                        slots: slots)
        FileHandle.standardOutput.write(Data((claimed + "\n").utf8))
    }
}

/// `./run-in release`.
struct ReleaseCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "release",
        abstract: "Release the slot this session holds (or the one named), waiting for its clean.",
        discussion: "The clean stops what was left running in it (sc's on-release, ./sc wine stop-all, among it) and says what it stopped."
    )

    @Argument(help: ArgumentHelp("The slot.", valueName: "slot"))
    var name: String?

    @Flag(help: "Leave it as it is for the person to look at, rather than cleaning it.")
    var keep = false

    func run() throws {
        let slots = try ScreenSlots()
        let list = try slots.list()
        guard let slot = try SlotChoice.held(named: name, in: list, ancestors: Processes.ancestors(),
                                                    includingOwnScreen: true) else {
            throw RunInError(name.map { "This session doesn't hold \($0)." } ?? "This session holds no slot.")
        }
        let status = try slots.foreground(["release", slot.address(from: list.host), "--wait"]
                                          + (keep ? ["--disposition", "keep"] : []))
        if status != 0 { throw ExitCode(status) }
    }
}

/// `./run-in status`.
struct StatusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "The slots this session holds, and what's free."
    )

    func run() throws {
        let list = try ScreenSlots().list()
        FileHandle.standardOutput.write(Data(Self.lines(list, ancestors: Processes.ancestors()).joined(separator: "\n").appending("\n").utf8))
    }

    static func lines(_ list: SlotsList, ancestors: Set<Int32>) -> [String] {
        let mine = list.slots.filter { $0.isHeld(byAncestors: ancestors, localHost: list.host) }
        var lines = mine.isEmpty ? ["This session holds no slot."] : mine.map { slot in
            let purpose = slot.claim?.purpose.map { ": \($0)" } ?? ""
            let runs = slot.claim?.runs?.count ?? 0
            return "Yours: \(slot.address(from: list.host))\(purpose) (\(runs) run\(runs == 1 ? "" : "s"))"
        }
        let free = list.slots.filter { !$0.isOwnScreen && ($0.state == "free" || $0.state == "asleep") }
        lines.append(free.isEmpty ? "No slot is free." : "Free: " + free.map { $0.address(from: list.host) }.joined(separator: ", "))
        return lines
    }
}
