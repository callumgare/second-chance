import Foundation
import Testing
@testable import RunInKit

@Suite("run-in's shards")
struct ShardTests {
    @Test("sc's arguments split into games, sources and the rest, values kept with their options")
    func split() throws {
        let arguments = try ShardArguments(["old-clock", "--source", "disk,steam", "--build-concurrency", "2", "iji", "--sound",
                                            "--wrapps-dir=/tmp/w"])
        #expect(arguments.games == ["old-clock", "iji"])
        #expect(arguments.sources == "disk,steam")
        #expect(arguments.rest == ["--build-concurrency", "2", "--sound", "--wrapps-dir=/tmp/w"])
        #expect(try ShardArguments(["--source=steam"]).sources == "steam")
    }

    @Test("What run-in gives each shard itself can't be given", arguments: ["--results-json", "--slot=a", "--launcher", "--plan-shards"])
    func refused(_ option: String) {
        #expect(throws: (any Error).self) { try ShardArguments([option, "x"]) }
    }

    @Test("A shard's run has its own games, sources and results, and opens no report unless told to")
    func forRun() throws {
        let arguments = try ShardArguments(["--source", "all", "--sound"])
        #expect(arguments.forRun(games: ["iji"], sources: ["disk", "download"], results: "r/a.json")
            == ["test", "integration", "iji", "--source", "disk,download", "--sound", "--results-json", "r/a.json", "--open-report", "never"])
        let opening = try ShardArguments(["--open-report", "always"])
        #expect(!opening.forRun(games: [], sources: ["disk"], results: "r").suffix(2).contains("never"))
    }

    @Test("A Mac takes a shard for each 4 performance cores not busy", arguments: [
        (8, 0.0, 2), (8, 1.5, 1), (8, 7.9, 0), (6, 1.8, 1), (12, 0.0, 3),
    ] as [(Int, Double, Int)])
    func budget(cores: Int, busy: Double, shards: Int) {
        #expect(ShardBudget.shards(HostLoad(performanceCores: cores, performanceBusy: busy)) == shards)
    }

    @Test("Shards go to the Macs in the order given, each up to its room")
    func spread() {
        #expect(ShardBudget.spread(3, over: ["a", "b"], room: ["a": 2, "b": 2]) == ["a", "a", "b"])
        #expect(ShardBudget.spread(5, over: ["a", "b"], room: ["a": 1, "b": 0]) == ["a"])
        #expect(ShardBudget.describe(["a", "a", "b"]) == "2 on a, 1 on b")
    }

    @Test("A detached run's id is read from after what the project's before printed")
    func detachReply() {
        let output = Data("Building sc…\n{ not json\n{\n  \"note\" : \"Started.\",\n  \"run\" : { \"id\" : \"20261127-1\" }\n}\n".utf8)
        #expect(ShardSession.detachReply(output) == "20261127-1")
        #expect(ShardSession.detachReply(Data("nothing".utf8)) == nil)
    }

    @Test("Each Mac's load comes from the slot list: this one's at the top, others' by name")
    func load() throws {
        let json = #"""
        {"host": "mac-a", "slots": [], "load": {"performanceCores": 8, "performanceBusy": 1.5},
         "hosts": [{"name": "mac-b", "load": {"performanceCores": 6, "performanceBusy": 2}}]}
        """#
        let list = try JSONDecoder().decode(SlotsList.self, from: Data(json.utf8))
        #expect(list.load(of: "mac-a")?.performanceCores == 8)
        #expect(list.load(of: "mac-b")?.performanceBusy == 2)
        #expect(list.load(of: "elsewhere") == nil)
    }
}

@Suite("Stopping shards")
struct ShardStopTests {
    /// Stands in for `screen-slots`: `run` starts a run and gives its id, and
    /// `runs attach` follows it until `runs stop` ends it. Every call is
    /// added to `calls`.
    private static let fake = #"""
    #!/bin/sh
    cd "$(dirname "$0")"
    echo "$*" >> calls
    case "$1 $2" in
      "runs attach") n=0; until [ -e "stopped-$3" ] || [ $n -gt 600 ]; do sleep 0.05; n=$((n+1)); done; exit 143;;
      "runs stop") touch "stopped-$3";;
      run*) printf '{"run": {"id": "run-%s"}}\n' "$(grep -c '^run ' calls)";;
    esac
    """#

    @Test("A stop ends the run a shard is on, and none of its others start")
    func stopStartsNoMore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shard-stop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appendingPathComponent("screen-slots")
        try Self.fake.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        func calls(_ prefix: String) -> [String] {
            ((try? String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init).filter { $0.hasPrefix(prefix) }
        }

        let slots = try ScreenSlots(executable: program.path)
        let session = ShardSession(slots: slots) { _ in }
        let run = ShardPlan.Run(sources: ["disk"], games: ["old-clock"])
        let plan = ShardPlan(shards: [ShardPlan.Shard(slot: "slot-1", runs: [run, run, run])])
        let arguments = try ShardArguments([])
        async let ended: Void = withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                _ = session.runShards(plan, arguments: arguments, folder: folder, relative: "results")
                continuation.resume()
            }
        }
        let deadline = ContinuousClock.now + .seconds(30)
        while calls("runs attach").isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }

        let ids = session.runsToStop()
        #expect(ids == ["run-1"])
        for id in ids { _ = try Shell.collectData(slots.executable, ["runs", "stop", id]) }
        await ended
        #expect(calls("run ").count == 1)
    }
}

@Suite("Losing touch with Screen Slots")
struct ShardLostTouchTests {
    /// Stands in for `screen-slots`: the first `runs attach` loses touch, and
    /// `runs describe` is out of reach while `unreachable` is there.
    private static let fake = #"""
    #!/bin/sh
    cd "$(dirname "$0")"
    echo "$*" >> calls
    case "$1 $2" in
      "runs attach") [ "$(grep -c "^runs attach $3" calls)" -gt 1 ] || { echo "part"; exit 69; }; echo "whole"; exit 0;;
      "runs describe") [ ! -e unreachable ] || exit 69; echo '{"run": {"id": "x", "state": "running"}}';;
      run*) printf '{"run": {"id": "run-%s"}}\n' "$(grep -c '^run ' calls)";;
    esac
    """#

    /// Runs one shard of two runs against the fake; its calls, and the first log.
    private func runShard(outOfReach: Bool, within: Duration) throws -> (calls: [String], log: String, said: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shard-lost-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appendingPathComponent("screen-slots")
        try Self.fake.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        if outOfReach { try Data().write(to: folder.appendingPathComponent("unreachable")) }
        let said = Said()
        let session = ShardSession(slots: try ScreenSlots(executable: program.path), reachAgainWithin: within) { said.add($0) }
        let run = ShardPlan.Run(sources: ["disk"], games: ["old-clock"])
        let plan = ShardPlan(shards: [ShardPlan.Shard(slot: "slot-1", runs: [run, run])])
        _ = session.runShards(plan, arguments: try ShardArguments([]), folder: folder, relative: "results")
        let calls = try String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8).split(separator: "\n").map(String.init)
        return (calls, try String(contentsOf: folder.appendingPathComponent("slot-1-1.log"), encoding: .utf8), said.text)
    }

    private final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var text: String { lock.withLock { lines.joined(separator: "\n") } }
    }

    @Test("A run still going is followed again, and the next starts only after it ends")
    func followsAgain() throws {
        let (calls, log, _) = try runShard(outOfReach: false, within: .seconds(60))
        #expect(log == "whole\n")
        let first = try #require(calls.lastIndex(of: "runs attach run-1"))
        let second = try #require(calls.lastIndex { $0.hasPrefix("run ") })
        #expect(calls.filter { $0 == "runs attach run-1" }.count == 2)
        #expect(first < second)
    }

    @Test("When Screen Slots doesn't come back, nothing more is started in the slot")
    func startsNoMore() throws {
        let (calls, _, said) = try runShard(outOfReach: true, within: .zero)
        #expect(calls.filter { $0.hasPrefix("run ") }.count == 1)
        #expect(said.contains("may still be going"))
    }

    @Test("How a run stands is read from runs describe")
    func described() {
        let ended = ShardSession.describedRun(Data(#"{"run": {"id": "a", "state": "exited", "exitStatus": 69}}"#.utf8))
        #expect(ended?.state == "exited" && ended?.exitStatus == 69)
        #expect(ShardSession.describedRun(Data("nothing".utf8)) == nil)
    }
}

@Suite("Which slot runs Steam's games")
struct SteamSlotTests {
    private static let slots = [(address: "slot-1", steam: true), (address: "slot-2", steam: false), (address: "slot-3", steam: true)]

    @Test("With none named, every slot with a sign-in may")
    func unnamed() throws {
        #expect(try ShardsCommand.steamOnly(in: nil, Self.slots).map(\.steam) == [true, false, true])
    }

    @Test("Named, only that one does")
    func named() throws {
        #expect(try ShardsCommand.steamOnly(in: "slot-3", Self.slots).map(\.steam) == [false, false, true])
    }

    @Test("A slot with no sign-in, or not in the run, is refused", arguments: ["slot-2", "slot-4"])
    func refused(slot: String) {
        #expect(throws: RunInError.self) { try ShardsCommand.steamOnly(in: slot, Self.slots) }
    }
}

@Suite("run-in's puppet")
struct PuppetFilesTests {
    @Test("The files a verb names in the slot's puppet folder are found once each, without trailing punctuation")
    func paths() {
        let text = """
        /Users/slot-1/Library/Caches/SecondChance/puppet/lure/shots/lure-001.png  1280x800 at 1.00 px/pt
        {"path":"/Users/slot-1/Library/Caches/SecondChance/puppet/lure/shots/lure-001.png"}
        kept: /Users/slot-1/Library/Caches/SecondChance/puppet/lure/near-miss.png.
        /Users/someone/Library/Caches/SecondChance/puppet/x.png
        """
        let paths = PuppetFiles.paths(in: text, user: "slot-1")
        #expect(paths == ["/Users/slot-1/Library/Caches/SecondChance/puppet/lure/shots/lure-001.png",
                          "/Users/slot-1/Library/Caches/SecondChance/puppet/lure/near-miss.png"])
        #expect(PuppetFiles.relative(paths[0], user: "slot-1") == "lure/shots/lure-001.png")
        let replaced = PuppetFiles.replacing([paths[0]: "/here/lure-001.png"], in: text)
        #expect(replaced.hasPrefix("/here/lure-001.png  1280x800"))
    }
}
