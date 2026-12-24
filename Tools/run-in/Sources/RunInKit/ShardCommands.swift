import ArgumentParser
import Foundation

/// `./run-in shards <n> [--host <mac>…] -- test integration …`.
struct ShardsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "shards",
        abstract: "Split an sc integration run across several slots, at once, and merge their results.",
        discussion: """
        Takes as many slots as the Macs have room for (a shard for each 4 performance cores not busy, \
        as Screen Slots measures them; --ignore-load takes the number asked), using those this session \
        holds first and claiming the rest (--purpose). Each slot gets the copy once, and says whether it \
        has a Steam sign-in; sc then plans which games each runs (--plan-shards), each runs its share \
        with --results-json, their output in test-results/shards/<slot>.log, and sc test results merge \
        makes one table of them, failing if any game failed or a shard didn't report. The slots it \
        claimed are released at the end, or at Ctrl-C, which stops the runs.

        Example: run-in shards 3 --host <mac> --host <mac2> --purpose "Full run" -- test integration
        """
    )

    @OptionGroup var claim: ClaimOptions

    @Argument(help: ArgumentHelp("How many shards, at most.", valueName: "n"))
    var count: Int

    @Option(name: .customLong("host"), help: ArgumentHelp("A Mac to run shards on, as Screen Slots names it; repeat for more. Default: this one.",
                                                          valueName: "mac"))
    var hosts: [String] = []

    @Flag(help: "Run as many shards as asked whatever the Macs' load.")
    var ignoreLoad = false

    @Option(help: ArgumentHelp("The slot to run the Steam games in: one whose account owns them. Default: the least loaded one with a Steam sign-in.",
                               valueName: "slot"))
    var steamSlot: String?

    @Argument(parsing: .postTerminator, help: ArgumentHelp("The sc command, after --: test integration ….", valueName: "sc-argument"))
    var scArguments: [String] = []

    func validate() throws {
        guard count > 0 else { throw ValidationError("Ask for at least one shard.") }
        guard scArguments.starts(with: ["test", "integration"]) else {
            throw ValidationError("run-in shards splits an integration run: give it `-- test integration …`.")
        }
        _ = try ShardArguments(Array(scArguments.dropFirst(2)))
    }

    func run() throws {
        let slots = try ScreenSlots()
        let arguments = try ShardArguments(Array(scArguments.dropFirst(2)))
        let list = try slots.list()
        let wanted = hosts.isEmpty ? [list.host] : hosts
        let say = VMLaunchCommand.say

        var perHost: [String: Int] = [:]
        for host in wanted {
            guard let load = list.load(of: host) else {
                if ignoreLoad { perHost[host] = count; continue }
                throw RunInError("Screen Slots has no load for \(host).", hints: ["`screen-slots hosts list` names the Macs it reaches."])
            }
            perHost[host] = ignoreLoad ? count : ShardBudget.shards(load)
        }
        let plan = ShardBudget.spread(count, over: wanted, room: perHost)
        guard !plan.isEmpty else {
            throw RunInError("No Mac has room for a shard now: every performance core is busy or nearly.",
                             hints: ["Wait for the load to drop, or pass --ignore-load."])
        }
        if plan.count < count { say("Room for \(plan.count) shard(s) of the \(count) asked for: \(ShardBudget.describe(plan)).") }

        let session = ShardSession(slots: slots, say: say)
        session.trapInterrupts()
        defer { session.finish() }
        try session.gather(plan, list: list, claim: claim)

        let needs = SCNeeds.of(scArguments)
        let wantsSteam = needs.environment.contains("steam")
        let marked = try Self.steamOnly(in: steamSlot, session.warmUp(needs: needs, probeSteam: wantsSteam))

        // A folder of its own: a slot's workspace keeps earlier runs'
        // results, which mustn't stand in for a shard that didn't report.
        let stamp = Self.stamp()
        let shardsFolder = RunIn.repoRoot.appendingPathComponent("test-results/shards/\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: shardsFolder, withIntermediateDirectories: true)
        let planFile = shardsFolder.appendingPathComponent("plan.json")
        let planned = try Self.plan(arguments, slots: marked, to: planFile)

        let results = session.runShards(planned, arguments: arguments, folder: shardsFolder, relative: "test-results/shards/\(stamp)")
        let merge = [RunIn.repoRoot.appendingPathComponent("sc").path, "test", "results", "merge", "--plan", planFile.path]
            + results.flatMap { ["--result", "\($0.slot)=\($0.file.path)"] }
        let status = try Shell.runInForeground(merge)
        if status != 0 { throw ExitCode(status) }
    }

    /// The slots with Steam's games kept to the one named, as each slot's
    /// Steam account can own different games.
    static func steamOnly(in slot: String?, _ slots: [(address: String, steam: Bool)]) throws -> [(address: String, steam: Bool)] {
        guard let slot else { return slots }
        guard slots.contains(where: { $0.address == slot && $0.steam }) else {
            throw RunInError("--steam-slot \(slot) isn't one of this run's slots with a Steam sign-in.",
                             hints: ["Claim it first (run-in claim … \(slot)): a run uses the slots this session holds before others."])
        }
        return slots.map { ($0.address, $0.address == slot) }
    }

    static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    /// sc's plan for these slots, saved where merge will read it.
    static func plan(_ arguments: ShardArguments, slots: [(address: String, steam: Bool)], to file: URL) throws -> ShardPlan {
        let sc = RunIn.repoRoot.appendingPathComponent("sc").path
        let command = ["test", "integration"] + arguments.games + arguments.sourceArguments + arguments.rest + ["--plan-shards"]
            + slots.flatMap { ["--slot", $0.steam ? "\($0.address):steam" : $0.address] }
        let (status, output, error) = try Shell.collectData(sc, command, directory: RunIn.repoRoot)
        guard status == 0 else {
            throw RunInError("sc couldn't plan the shards (\(status)): \(String(decoding: error, as: UTF8.self).suffix(2000))")
        }
        try output.write(to: file)
        do {
            return try JSONDecoder().decode(ShardPlan.self, from: output)
        } catch {
            throw RunInError("Couldn't read sc's plan: \(error)")
        }
    }
}

/// `sc test integration`'s arguments, split so each shard can be given its
/// own games and sources and keep the rest.
struct ShardArguments: Equatable {
    var games: [String] = []
    var sources: String?
    var rest: [String] = []

    /// sc's options that take a value, so a value isn't taken for a game.
    static let valued: Set<String> = ["--logs", "--bundle", "--refresh-wrapp", "--build-concurrency",
                                      "--disk-margin", "--source", "--launcher", "--wrapps-dir", "--open-report",
                                      "--slot", "--results-json", "--debug"]
    /// What run-in gives each shard itself, or what a shard doesn't do.
    static let refused: Set<String> = ["--launcher", "--slot", "--results-json", "--plan-shards"]

    init(_ arguments: [String]) throws {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            let name = argument.split(separator: "=", maxSplits: 1).first.map(String.init) ?? argument
            if Self.refused.contains(name) {
                throw ValidationError("run-in shards gives each shard its own slot and results: leave out \(name).")
            }
            if !argument.hasPrefix("-") {
                games.append(argument)
                index += 1
                continue
            }
            let joined = argument.contains("=")
            let takesValue = Self.valued.contains(name) && !joined && index + 1 < arguments.count
            let value = joined ? String(argument.dropFirst(name.count + 1)) : (takesValue ? arguments[index + 1] : nil)
            if name == "--source" {
                sources = value
            } else {
                rest += takesValue ? [argument, arguments[index + 1]] : [argument]
            }
            index += takesValue ? 2 : 1
        }
    }

    var sourceArguments: [String] { sources.map { ["--source", $0] } ?? [] }

    /// One shard's run of the plan: its games and sources, the rest as given.
    func forRun(games: [String], sources: [String], results: String) -> [String] {
        var arguments = ["test", "integration"] + games + ["--source", sources.joined(separator: ",")] + rest
            + ["--results-json", results]
        if !rest.contains(where: { $0 == "--open-report" || $0.hasPrefix("--open-report=") }) { arguments += ["--open-report", "never"] }
        return arguments
    }
}

/// The parts of `sc test integration --plan-shards`'s JSON run-in reads.
struct ShardPlan: Decodable {
    struct Run: Decodable {
        let sources: [String]
        let games: [String]
    }
    struct Shard: Decodable {
        let slot: String
        let runs: [Run]
    }
    let shards: [Shard]
}

/// How many shards a Mac takes. Wine slows sharply once every performance
/// core is busy, and a shard (builds side by side, then a game at a time)
/// keeps about 4 busy, so a Mac takes a shard for each 4 that aren't.
enum ShardBudget {
    static let coresPerShard = 4.0

    static func shards(_ load: HostLoad) -> Int {
        max(0, Int(((Double(load.performanceCores) - load.performanceBusy) / coresPerShard).rounded(.down)))
    }

    /// `count` shards over the hosts in the order given, each up to its room.
    static func spread(_ count: Int, over hosts: [String], room: [String: Int]) -> [String] {
        var plan: [String] = []
        for host in hosts {
            let take = min(room[host] ?? 0, count - plan.count)
            plan += Array(repeating: host, count: max(0, take))
        }
        return plan
    }

    static func describe(_ plan: [String]) -> String {
        var counts: [(String, Int)] = []
        for host in plan {
            if let index = counts.firstIndex(where: { $0.0 == host }) { counts[index].1 += 1 } else { counts.append((host, 1)) }
        }
        return counts.map { "\($0.1) on \($0.0)" }.joined(separator: ", ")
    }
}

/// The slots a sharded run uses, and the runs in them: released and stopped
/// however it ends.
final class ShardSession: @unchecked Sendable {
    let slots: ScreenSlots
    let say: (String) -> Void
    private let lock = NSLock()
    /// Each shard's slot, as Screen Slots' commands name it.
    private(set) var addresses: [String] = []
    /// Those this run claimed, released at the end; the rest were held before.
    private var claimed: [String] = []
    private var runs: [String] = []
    private var finished = false
    private var stopping = false
    private var signalSources: [DispatchSourceSignal] = []
    /// One run starts at a time: each start runs the project's `before` here
    /// (sc runtime prepare), and two builds into one DerivedData collide.
    private let starting = NSLock()

    /// How long Screen Slots may stay out of reach before a run is given up on.
    private let reachAgainWithin: Duration

    init(slots: ScreenSlots, reachAgainWithin: Duration = .seconds(15 * 60), say: @escaping (String) -> Void) {
        self.slots = slots
        self.reachAgainWithin = reachAgainWithin
        self.say = say
    }

    /// Slots on each host in `plan`: those this session holds there first,
    /// then claims.
    func gather(_ plan: [String], list: SlotsList, claim: ClaimOptions) throws {
        let ancestors = Processes.ancestors()
        var held = list.slots.filter { $0.isHeld(byAncestors: ancestors, localHost: list.host) && !$0.isOwnScreen }
        for host in plan {
            if let index = held.firstIndex(where: { $0.host == host }) {
                addresses.append(held.remove(at: index).address(from: list.host))
                continue
            }
            do {
                let (slot, newList) = try SlotRun.claimAndFind((host == list.host ? [] : ["--host", host]) + claim.claimArguments(),
                                                               slots: slots)
                let address = slot.address(from: newList.host)
                lock.withLock {
                    claimed.append(address)
                    addresses.append(address)
                }
            } catch let error as ValidationError {
                throw error
            } catch {
                guard !addresses.isEmpty else { throw error }
                say("Couldn't claim another slot on \(host) (\(error)); going on with \(addresses.count).")
                break
            }
        }
    }

    /// One project run in each slot, one after another, so each has the copy
    /// before the shards start; and, if the run tests Steam, which slots
    /// have a Steam sign-in (sc runtime check, told to look for one).
    func warmUp(needs: SCNeeds, probeSteam: Bool) throws -> [(address: String, steam: Bool)] {
        var plain = needs
        plain.environment.removeAll { $0 == "steam" }
        var marked: [(String, Bool)] = []
        for address in addresses {
            say("Sending the copy to \(address)…")
            let status = try slots.foreground(["run", address, "--", "./sc", "runtime", "check"], environment: environment(plain))
            guard status == 0 else { throw RunInError("\(address) couldn't get the copy ready (\(status)).") }
            var steam = false
            if probeSteam {
                let probe = try Shell.collectData(slots.executable, ["run", address, "--no-sync", "--", "./sc", "runtime", "check"],
                                                  environment: environment(SCNeeds(build: needs.build, environment: ["steam"])),
                                                  directory: RunIn.repoRoot)
                steam = probe.0 == 0
                say(steam ? "\(address) has a Steam sign-in." : "\(address) has no Steam sign-in, so it runs no Steam games.")
            }
            marked.append((address, steam))
        }
        return marked
    }

    func environment(_ needs: SCNeeds) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["SC_RUNTIME_ENV"] = nil
        environment.merge(needs.variables) { _, new in new }
        return environment
    }

    struct Result {
        let slot: String
        let file: URL
    }

    /// Each shard's runs in its slot, the shards at once; the results files
    /// in the order merge takes them.
    func runShards(_ plan: ShardPlan, arguments: ShardArguments, folder: URL, relative: String) -> [Result] {
        let group = DispatchGroup()
        let results = ResultBox()
        for shard in plan.shards {
            group.enter()
            DispatchQueue.global().async {
                defer { group.leave() }
                for (index, run) in shard.runs.enumerated() {
                    if self.isStopping { return }
                    let name = "\(shard.slot)-\(index + 1).json"
                    let command = arguments.forRun(games: run.games, sources: run.sources, results: "\(relative)/\(name)")
                    let log = folder.appendingPathComponent("\(shard.slot)\(shard.runs.count > 1 ? "-\(index + 1)" : "").log")
                    do {
                        let status = try self.runOne(slot: shard.slot, command: command, log: log)
                        self.say("\(shard.slot): run \(index + 1) of \(shard.runs.count) ended (\(status)); its output is in \(log.path).")
                    } catch let error as LostRun {
                        // It may still be going, and two runs in one slot
                        // play their games over each other.
                        self.say("\(shard.slot): \(error) Starting none of its other runs.")
                        results.add(Result(slot: shard.slot, file: folder.appendingPathComponent(name)), order: shard.slot, index: index)
                        return
                    } catch {
                        self.say("\(shard.slot): run \(index + 1) didn't run: \(error)")
                    }
                    results.add(Result(slot: shard.slot, file: folder.appendingPathComponent(name)), order: shard.slot, index: index)
                }
            }
        }
        group.wait()
        let order = plan.shards.map(\.slot)
        return results.sorted(by: order)
    }

    /// Start one run detached (one start at a time), then follow it to its
    /// end, its output to `log`. Its outputs are back by the time it ends.
    private func runOne(slot: String, command: [String], log: URL) throws -> Int32 {
        let id: String = try starting.withLock {
            guard !isStopping else { throw RunInError("The shards are being stopped.") }
            say("\(slot): ./sc \(command.joined(separator: " "))")
            let (status, output, error) = try Shell.collectData(
                slots.executable, ["run", slot, "--detach", "--json", "--", "./sc"] + command,
                environment: environment(SCNeeds.of(command)), directory: RunIn.repoRoot)
            guard status == 0, let reply = Self.detachReply(output) else {
                if status == Self.unreachable {
                    throw LostRun(description: "Lost touch with Screen Slots while starting a run, which may be going: screen-slots runs list.")
                }
                let text = String(decoding: error + output, as: UTF8.self).suffix(2000)
                throw RunInError("Couldn't start the run in \(slot) (\(status)): \(text)")
            }
            // Before `starting` is let go, so a stop that waits for it finds this run.
            lock.withLock { runs.append(reply) }
            return reply
        }
        return try follow(id, slot: slot, log: log)
    }

    /// A run that can't be followed any more, though it may be going.
    struct LostRun: Error, CustomStringConvertible {
        let description: String
    }

    /// What `screen-slots` exits with when it can't reach Screen Slots' core.
    static let unreachable: Int32 = 69

    /// Follow run `id` to its end. A run outlives a restart of Screen Slots
    /// (an update of it, say), but following one doesn't: `runs attach` exits
    /// 69 with the run still going, so it's attached to again. Its output comes
    /// from the start each time, so `log` ends up whole.
    private func follow(_ id: String, slot: String, log: URL) throws -> Int32 {
        var lostSince: ContinuousClock.Instant?
        while true {
            let status = try Shell.runLogged([slots.executable, "runs", "attach", id], log: log)
            // The run's own status could be 69 too, so ask how it stands.
            guard status == Self.unreachable, !isStopping else { return status }
            let (described, output, _) = try Shell.collectData(slots.executable, ["runs", "describe", id, "--json"])
            if described == 0, let run = Self.describedRun(output) {
                if run.state != "running" { return run.exitStatus ?? status }
                say("\(slot): lost touch with run \(id), which is still going; following it again.")
                lostSince = nil
            } else {
                let since = lostSince ?? .now
                if lostSince == nil { say("\(slot): lost touch with Screen Slots during run \(id); waiting for it to come back.") }
                lostSince = since
                guard .now - since < reachAgainWithin else {
                    throw LostRun(description: "Screen Slots didn't come back, so run \(id) can't be followed. It may still be going: "
                        + "screen-slots runs attach \(id).")
                }
            }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    struct DescribedRun: Decodable {
        let state: String
        let exitStatus: Int32?
    }

    static func describedRun(_ output: Data) -> DescribedRun? {
        struct Reply: Decodable { let run: DescribedRun }
        return try? JSONDecoder().decode(Reply.self, from: output).run
    }

    /// The run's id from `run --detach --json`, whose output starts with what
    /// the project's `before` printed: the JSON is the last object in it.
    static func detachReply(_ output: Data) -> String? {
        struct Reply: Decodable {
            struct Run: Decodable { let id: String }
            let run: Run
        }
        let bytes = [UInt8](output)
        var starts = bytes.indices.filter { bytes[$0] == UInt8(ascii: "{") && ($0 == 0 || bytes[$0 - 1] == UInt8(ascii: "\n")) }
        while let start = starts.popLast() {
            if let reply = try? JSONDecoder().decode(Reply.self, from: Data(bytes[start...])) { return reply.run.id }
        }
        return nil
    }

    /// Ctrl-C (or a TERM) stops the runs and releases what was claimed.
    func trapInterrupts() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [self] in
                say("Stopping the shards…")
                for id in runsToStop() { _ = try? Shell.collectData(slots.executable, ["runs", "stop", id]) }
                finish()
                exit(130)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private var isStopping: Bool { lock.withLock { stopping } }

    /// Stops any more runs starting, and gives those started, once one that
    /// was starting has. Without that, a shard whose run had been stopped went
    /// on to its next, which kept running in a slot already released.
    func runsToStop() -> [String] {
        lock.withLock { stopping = true }
        return starting.withLock { lock.withLock { runs } }
    }

    /// Release the slots this run claimed, once.
    func finish() {
        let toRelease: [String] = lock.withLock {
            guard !finished else { return [] }
            finished = true
            return claimed
        }
        for address in toRelease {
            let status = (try? slots.foreground(["release", address, "--wait"])) ?? 1
            if status != 0 { say("Couldn't release \(address); `./run-in release \(address)` does.") }
        }
    }
}

/// Results files gathered from the shards' threads.
private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [(order: String, index: Int, result: ShardSession.Result)] = []

    func add(_ result: ShardSession.Result, order: String, index: Int) {
        lock.withLock { results.append((order, index, result)) }
    }

    func sorted(by order: [String]) -> [ShardSession.Result] {
        lock.withLock {
            results.sorted { ((order.firstIndex(of: $0.order) ?? 0), $0.index) < ((order.firstIndex(of: $1.order) ?? 0), $1.index) }
                .map(\.result)
        }
    }
}
