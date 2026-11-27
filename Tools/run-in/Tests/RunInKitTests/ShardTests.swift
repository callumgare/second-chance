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
