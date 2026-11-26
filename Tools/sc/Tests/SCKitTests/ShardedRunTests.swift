import Foundation
import Testing
@testable import SCKit
import WrappBuilder

@Suite("Sharded integration runs")
struct ShardedRunTests {
    private typealias Game = ShardPlan.Game
    private typealias Slot = ShardPlan.Slot

    private func game(_ slug: String, _ weight: Int64 = 1, needs: Set<String> = []) -> Game {
        Game(slug: slug, weight: weight, needs: needs)
    }

    private func row(_ slug: String, _ status: String = "passed", source: String = "disk") -> GameBoard.Row {
        GameBoard.Row(source: source, slug: slug, engine: "wine", status: status)
    }

    // MARK: Handing out games

    @Test("A Steam game goes only to a slot with a Steam sign-in, and none is unrunnable")
    func steamSlots() {
        let steam = Game(slug: "s", weight: 1, needs: [], signsIn: true, sources: [.steam])
        let disc = Game(slug: "d", weight: 1, needs: [], sources: [.disk])
        let plan = ShardPlan.assign([steam, disc], to: [Slot(name: "one", has: [], steam: false), Slot(name: "two", has: [], steam: true)])
        #expect(plan.shards.map { $0.map(\.slug) } == [["d"], ["s"]])
        let none = ShardPlan.assign([steam], to: [Slot(name: "one", has: [], steam: false)])
        #expect(none.unrunnable.map(\.slug) == ["s"])
    }

    @Test("--slot's :steam marks a slot with a Steam sign-in")
    func slotNames() {
        #expect(TestIntegrationCommand.parseSlot("slot-2:steam") == ("slot-2", true))
        #expect(TestIntegrationCommand.parseSlot("slot-3") == ("slot-3", false))
        #expect(TestResultsMergeCommand.parse("slot-2=a/b.json")! == ("slot-2", "a/b.json"))
        #expect(TestResultsMergeCommand.parse("=x") == nil)
        #expect(TestResultsMergeCommand.parse("slot=") == nil)
    }

    @Test("Merging takes each slot's results files in its runs' order, and a run with none is unrun")
    func mergeFromPlan() throws {
        let plan = ShardPlanFile(order: ["a", "b", "c"], shards: [
            .init(slot: "one", runs: [.init(sources: ["disk"], games: ["a"], rows: [row("a", "pending")]),
                                      .init(sources: ["steam"], games: ["b"], rows: [row("b", "pending", source: "steam")])]),
            .init(slot: "two", runs: [.init(sources: ["disk"], games: ["c"], rows: [row("c", "pending")])]),
        ], unrunnable: [])
        let data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(ShardPlanFile.self, from: data) == plan)
        let first = URL(fileURLWithPath: "/r/one-1.json"), second = URL(fileURLWithPath: "/r/one-2.json")
        let outcomes = TestResultsMergeCommand.outcomes(plan: plan, files: ["one": [first, second]]) { url in
            ShardResult(status: 0, rows: [row(url == first ? "a" : "b", source: url == first ? "disk" : "steam")], failures: [])
        }
        #expect(outcomes.count == 3)
        let merged = ShardReport.merge(outcomes, order: plan.order)
        #expect(merged.rows.map { "\($0.row.slug):\($0.row.status)" } == ["a:passed", "b:passed", "c:\(ShardReport.infrastructureStatus)"])
        #expect(merged.failed)
    }

    @Test("Games that need no installers go round-robin when their sizes are the same")
    func roundRobin() {
        let plan = ShardPlan.assign([game("a"), game("b"), game("c"), game("d")],
                                    to: [Slot(name: "one", has: []), Slot(name: "two", has: [])])
        #expect(plan.shards.map { $0.map(\.slug) } == [["a", "c"], ["b", "d"]])
        #expect(plan.unrunnable.isEmpty)
    }

    @Test("The biggest builds go first, each to the least loaded Mac")
    func biggestFirst() {
        let plan = ShardPlan.assign([game("small", 1), game("big", 10), game("medium", 5), game("tiny", 1)],
                                    to: [Slot(name: "one", has: []), Slot(name: "two", has: [])])
        #expect(plan.shards.map { $0.map(\.slug) } == [["big"], ["medium", "small", "tiny"]])
    }

    @Test("A disc game goes only to a Mac with its installers")
    func installersDecide() {
        let slots = [Slot(name: "one", has: ["disk/a"]), Slot(name: "two", has: ["disk/b", "disk/c"])]
        let plan = ShardPlan.assign([game("a", needs: ["disk/a"]), game("b", needs: ["disk/b"]), game("c", needs: ["disk/c"])], to: slots)
        #expect(plan.shards.map { $0.map(\.slug) } == [["a"], ["b", "c"]])
    }

    @Test("A game no Mac can run is reported, not dropped")
    func unrunnable() {
        let plan = ShardPlan.assign([game("a", needs: ["disk/a"]), game("b")], to: [Slot(name: "one", has: [])])
        #expect(plan.shards.map { $0.map(\.slug) } == [["b"]])
        #expect(plan.unrunnable.map(\.slug) == ["a"])
    }

    @Test("Installers only this Mac has go where they'll be sent, but a Mac that has them comes first")
    func sentFromHere() {
        let slots = [Slot(name: "one", has: []), Slot(name: "two", has: ["disk/b"])]
        let plan = ShardPlan.assign([game("a", needs: ["disk/a"]), game("b", needs: ["disk/b"])], to: slots, sentFromHere: ["disk/a", "disk/b"])
        #expect(plan.shards.map { $0.map(\.slug) } == [["a"], ["b"]])
        #expect(plan.unrunnable.isEmpty)
    }

    @Test("Games that sign in to an account all go to one shard, the rest balancing around them")
    func signingInTogether() {
        let games = [
            Game(slug: "steam-big", weight: 10, needs: [], signsIn: true),
            Game(slug: "steam-small", weight: 1, needs: [], signsIn: true),
            Game(slug: "disc", weight: 9, needs: []),
            Game(slug: "big-fish", weight: 5, needs: [], signsIn: true),
            Game(slug: "trial", weight: 2, needs: []),
        ]
        let plan = ShardPlan.assign(games, to: [Slot(name: "one", has: []), Slot(name: "two", has: [])])
        #expect(plan.shards.map { $0.map(\.slug) } == [["steam-big", "big-fish", "steam-small"], ["disc", "trial"]])
    }

    @Test("A game's sources that sign in are split from the rest, so only they are held to one shard")
    func splitSources() {
        #expect(ShardPlan.split([.disk, .steam, .herDownload, .bigFish, .bigFishTrial]) == [[.disk, .herDownload, .bigFishTrial], [.steam, .bigFish]])
        #expect(ShardPlan.split([.disk]) == [[.disk]])
        #expect(ShardPlan.split([.steam]) == [[.steam]])
    }

    @Test("A shard makes one run for each set of sources it was handed, in the order they came")
    func runsBySources() {
        let shard = [
            Game(slug: "a", weight: 1, needs: [], signsIn: true, sources: [.steam, .bigFish]),
            Game(slug: "b", weight: 1, needs: [], sources: [.disk]),
            Game(slug: "a", weight: 1, needs: [], sources: [.disk]),
            Game(slug: "c", weight: 1, needs: [], signsIn: true, sources: [.steam, .bigFish]),
        ]
        let runs = ShardPlan.runs(shard)
        #expect(runs.map(\.sources) == [[.steam, .bigFish], [.disk]])
        #expect(runs.map { $0.games.map(\.slug) } == [["a", "c"], ["b", "a"]])
    }

    @Test("A shard's run names only its own sources")
    func withSources() {
        let options = ["--source", "all", "--refresh-wrapp", "full"]
        #expect(ShardCoordinator.withSources([.steam, .bigFish], options) == ["--source", "steam,big-fish", "--refresh-wrapp", "full"])
        #expect(ShardCoordinator.withSources([.disk], ["--skip-app-build"]) == ["--skip-app-build", "--source", "disk"])
    }

    @Test("Steam and owned Big Fish games sign in; trials and other sources don't")
    func signsIn() {
        #expect(ShardPlan.signsIn([.disk, .steam]))
        #expect(ShardPlan.signsIn([.bigFish]))
        #expect(!ShardPlan.signsIn([.disk, .herDownload, .bigFishTrial, .download]))
    }

    @Test("With no Mac, every game is unrunnable")
    func noMacs() {
        let plan = ShardPlan.assign([game("a")], to: [])
        #expect(plan.shards.isEmpty)
        #expect(plan.unrunnable.map(\.slug) == ["a"])
    }

    @Test("A store's listing names games whose disc edition is all there, and those with a Her download")
    func installerKeys() {
        let manifests = InstallersStore.manifests(bundles: repoRoot.appendingPathComponent("Bundles"))
        let keys = ShardPlan.installerKeys(listing: [
            "nancy-drew/ghost-dogs/cd/disc-1.iso", "nancy-drew/trail-of-the-twister/cd/disc-1.iso",
            "nancy-drew/scarlet-hand/her-windows/installer.exe", "nancy-drew/scarlet-hand/extras/guide.pdf",
            "nancy-drew/trail-of-the-twister/her-mac/installer.dmg", "loose-file.iso",
        ], manifests: manifests)
        #expect(keys == ["disk/ghost-dogs", "her-download/scarlet-hand", "her-download/trail-of-the-twister"])
    }

    @Test("Only the disc and Her suites need installers")
    func needs() {
        #expect(ShardPlan.needs("x", sources: [.disk, .steam, .herDownload, .download]) == ["disk/x", "her-download/x"])
        #expect(ShardPlan.needs("x", sources: [.download, .bigFishTrial]).isEmpty)
    }

    // MARK: Gathering the results

    @Test("Shards' rows merge in the catalogue's order, each naming its Mac and session")
    func mergeOrder() {
        let outcomes = [
            ShardOutcome(mac: "two", session: "user-b", planned: [row("c")], result: .reported(
                ShardResult(status: 0, rows: [row("c")], failures: [], bundle: nil))),
            ShardOutcome(mac: "one", session: "user-a", planned: [row("a")], result: .reported(
                ShardResult(status: 0, rows: [row("a"), row("a", source: "steam")], failures: [], bundle: nil))),
        ]
        let merged = ShardReport.merge(outcomes, order: ["a", "b", "c"])
        #expect(merged.rows.map { "\($0.mac)/\($0.session) \($0.row.source)/\($0.row.slug)" }
            == ["one/user-a disk/a", "one/user-a steam/a", "two/user-b disk/c"])
        #expect(!merged.failed)
    }

    @Test("A failed game fails the run")
    func testFailure() {
        let outcome = ShardOutcome(mac: "one", session: "s", planned: [row("a")], result: .reported(
            ShardResult(status: 65, rows: [row("a", "failed")], failures: ["a: it quit"], bundle: nil)))
        #expect(ShardReport.merge([outcome], order: ["a"]).failed)
    }

    @Test("A shard that didn't report shows its games as an infrastructure failure, not a test failure")
    func infrastructure() {
        let outcome = ShardOutcome(mac: "one", session: "s", planned: [row("a", "pending"), row("b", "pending")],
                                   result: .infrastructure("lost the connection"))
        let merged = ShardReport.merge([outcome], order: ["a", "b"])
        #expect(merged.rows.map(\.row.status) == [ShardReport.infrastructureStatus, ShardReport.infrastructureStatus])
        #expect(merged.failed)
    }

    @Test("Games no Mac could run are rows of their own, and fail the run")
    func unrunnableRows() {
        let passing = ShardOutcome(mac: "one", session: "s", planned: [row("b")], result: .reported(
            ShardResult(status: 0, rows: [row("b")], failures: [], bundle: nil)))
        let merged = ShardReport.merge([passing], unrunnable: [row("a", "pending")], order: ["a", "b"])
        #expect(merged.rows.map { "\($0.mac):\($0.row.slug):\($0.row.status)" } == [":a:\(ShardReport.unrunnableStatus)", "one:b:passed"])
        #expect(merged.failed)
    }

    @Test("A Her download's Mac row sorts with its game")
    func herMacRow() {
        let outcome = ShardOutcome(mac: "one", session: "s", planned: [], result: .reported(ShardResult(
            status: 0, rows: [row("b", source: "her-download"), row("a mac", source: "her-download"), row("a", source: "her-download")],
            failures: [], bundle: nil)))
        #expect(ShardReport.merge([outcome], order: ["a", "b"]).rows.map(\.row.slug) == ["a", "a mac", "b"])
    }

    @Test("The merged table puts each row's session first, as <user>@<mac>")
    func table() {
        let rows = [ShardReport.Row(mac: "one", session: "s", row: row("a"))]
        let table = ShardReport.table(rows, showSource: false)
        #expect(table.headers.prefix(2) == ["Session", "Game"])
        #expect("\(table.rows[0][0])".contains("s@one"))
    }

    @Test("--shard's sessions: <user> is this Mac's, <user>@<host> another's, either with :<path>")
    func parseSessions() {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("repos/second-chance")
        let here = ShardCoordinator.parseSession("second-chance-testing-4", localRoot: root)
        #expect(here.wantedUser == "second-chance-testing-4" && here.host == "localhost" && here.isThisMac)
        #expect(here.path == "~/repos/second-chance")
        #expect(here.sessionTarget("second-chance-testing-4") == "second-chance-testing-4@localhost:~/repos/second-chance")
        #expect(here.consoleArguments.isEmpty)
        let there = ShardCoordinator.parseSession("second-chance-testing-5@another-mac:~/tmp/second-chance", localRoot: root)
        #expect(there.wantedUser == "second-chance-testing-5" && there.host == "another-mac" && !there.isThisMac)
        #expect(there.path == "~/tmp/second-chance")
        #expect(there.consoleArguments == ["--on", "another-mac:~/tmp/second-chance"])
        #expect(there.label("second-chance-testing-5") == "second-chance-testing-5@another-mac")
        let plan = ShardCoordinator.plan(["a", "b@meeka", "c", "d@meeka"].map { ShardCoordinator.parseSession($0, localRoot: root) })
        #expect(plan.macs.map(\.host) == ["localhost", "meeka"])
        #expect(plan.users == ["localhost": ["a", "c"], "meeka": ["b", "d"]])
    }

    @Test("--shard and --shard-on are one or the other, and a session is named once")
    func shardOption() {
        #expect((try? SC.parseAsRoot(["test", "integration", "--shard", "a,b@meeka"])) != nil)
        #expect(throws: (any Error).self) { _ = try SC.parseAsRoot(["test", "integration", "--shard", "a", "--shard-on", "meeka"]) }
        #expect(throws: (any Error).self) { _ = try SC.parseAsRoot(["test", "integration", "--shard", "a,a"]) }
        #expect(throws: (any Error).self) { _ = try SC.parseAsRoot(["test", "integration", "--shard", "a", "--shards-per-mac", "2"]) }
    }

    @Test("A shard's result survives the trip as JSON")
    func resultRoundTrip() throws {
        var passed = row("a")
        passed.buildSeconds = 12
        passed.warnings = ["slow"]
        let result = ShardResult(status: 0, rows: [passed], failures: [], bundle: "/x.xcresult")
        let decoded = try JSONDecoder().decode(ShardResult.self, from: JSONEncoder().encode(result))
        #expect(decoded == result)
    }

    @Test("The claim's JSON line is found among the run's other output")
    func claimLine() {
        #expect(ShardCoordinator.Claim.parse("Claimed host/sctest until 15:00.") == nil)
        let claim = ShardCoordinator.Claim.parse(#"{"expires":"2026-11-05T05:00:00Z","host":"host","user":"sctest"}"# + "\r")
        #expect(claim?.user == "sctest")
        #expect(claim?.expires != nil)
    }

    @Test("--shard-on splits on commas and keeps each Mac's path")
    func parseMacs() {
        #expect(ShardCoordinator.parseMacs("one, two:~/tmp/x,") == ["one", "two:~/tmp/x"])
    }

    @Test("Homebrew's folders join a bare PATH once, after what's there")
    func homebrewPath() {
        #expect(ToolPath.withHomebrew("/usr/bin:/bin") == "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin")
        #expect(ToolPath.withHomebrew("/opt/homebrew/bin:/usr/bin") == "/opt/homebrew/bin:/usr/bin:/usr/local/bin")
    }

    @Test("A Mac runs a shard per four performance cores, or as many as --shards-per-mac says")
    func shardsPerMac() {
        #expect(ShardCoordinator.shardCount(performanceCores: 8, requested: nil) == 2)
        #expect(ShardCoordinator.shardCount(performanceCores: 6, requested: nil) == 1)
        #expect(ShardCoordinator.shardCount(performanceCores: 2, requested: nil) == 1)
        #expect(ShardCoordinator.shardCount(performanceCores: 12, requested: nil) == 3)
        #expect(ShardCoordinator.shardCount(performanceCores: 8, requested: 4) == 4)
    }

    @Test("Shards sharing a Mac build a game at a time, unless --build-concurrency was given")
    func shardOptions() {
        let forwarded = ["--source", "disk", "--skip-app-build"]
        #expect(ShardCoordinator.shardOptions(forwarded, shardsOnMac: 1, buildConcurrencyGiven: false) == forwarded)
        #expect(ShardCoordinator.shardOptions(forwarded, shardsOnMac: 2, buildConcurrencyGiven: false) == forwarded + ["--build-concurrency", "1"])
        #expect(ShardCoordinator.shardOptions(forwarded, shardsOnMac: 2, buildConcurrencyGiven: true) == forwarded)
    }

    @Test("--shards-per-mac goes with --shard-on, and is at least 1")
    func shardsPerMacOption() {
        #expect((try? SC.parseAsRoot(["test", "integration", "--shard-on", "a,b", "--shards-per-mac", "2"])) != nil)
        #expect(throws: (any Error).self) { _ = try SC.parseAsRoot(["test", "integration", "--shards-per-mac", "2"]) }
        #expect(throws: (any Error).self) { _ = try SC.parseAsRoot(["test", "integration", "--shard-on", "a", "--shards-per-mac", "0"]) }
    }
}
