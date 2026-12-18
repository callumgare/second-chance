import Foundation
import Testing
@testable import RunInKit

@Suite("run-in's slots")
struct SlotTests {
    /// A list as `screen-slots slots list --json` gives it, cut down.
    static let listJSON = #"""
    {"host": "mac-a", "build": "x", "slots": [
      {"name": "slot-1", "host": "mac-a", "user": "slot-1", "state": "inUse",
       "claim": {"purpose": "mine", "holder": {"pid": 4242, "host": "mac-a", "agentName": "me"}, "runs": ["a", "b"]}},
      {"name": "slot-2", "host": "mac-a", "user": "slot-2", "state": "inUse",
       "claim": {"purpose": "theirs", "holder": {"pid": 9999, "host": "mac-a"}}},
      {"name": "slot-3", "host": "mac-a", "user": "slot-3", "state": "free"},
      {"name": "slot-1@mac-b", "host": "mac-b", "user": "slot-1", "state": "asleep"},
      {"name": "person", "host": "mac-a", "user": "person", "state": "free", "console": true, "adopted": true}
    ]}
    """#

    static func list() throws -> SlotsList { try JSONDecoder().decode(SlotsList.self, from: Data(listJSON.utf8)) }

    @Test("A slot is this session's when its holder is one of this process's ancestors on this Mac")
    func held() throws {
        let list = try Self.list()
        let ancestors: Set<Int32> = [100, 4242]
        #expect(try SlotChoice.held(named: nil, in: list, ancestors: ancestors)?.name == "slot-1")
        #expect(try SlotChoice.held(named: "slot-2", in: list, ancestors: ancestors) == nil)
        #expect(try SlotChoice.held(named: nil, in: list, ancestors: [100]) == nil)
        #expect(list.slots[3].address(from: list.host) == "slot-1@mac-b")
        #expect(SlotChoice.ownScreen(in: list, user: "person")?.name == "person")
        #expect(SlotChoice.ownScreen(in: list, user: "someone") == nil)
    }

    @Test("The person's own screen, held, is found only when asked for: release, not where a run goes")
    func ownScreenHeld() throws {
        let json = Self.listJSON.replacingOccurrences(
            of: #""state": "free", "console": true"#,
            with: #""state": "inUse", "claim": {"holder": {"pid": 7, "host": "mac-a"}}, "console": true"#)
        let list = try JSONDecoder().decode(SlotsList.self, from: Data(json.utf8))
        #expect(try SlotChoice.held(named: nil, in: list, ancestors: [7]) == nil)
        #expect(try SlotChoice.held(named: nil, in: list, ancestors: [7], includingOwnScreen: true)?.name == "person")
    }

    @Test("A claim's slot is the one this session holds now and didn't before, named as the list names it")
    func newlyHeld() throws {
        let list = try Self.list()
        #expect(SlotRun.newlyHeld(in: list, before: [], ancestors: [4242])?.name == "slot-1")
        #expect(SlotRun.newlyHeld(in: list, before: ["slot-1"], ancestors: [4242]) == nil)
    }

    @Test("Status names this session's slots and what's free")
    func status() throws {
        let lines = StatusCommand.lines(try Self.list(), ancestors: [4242])
        #expect(lines == ["Yours: slot-1: mine (2 runs)", "Free: slot-3, slot-1@mac-b"])
    }

    @Test("A refusal is read with what to do next")
    func refusal() throws {
        let json = #"{"error": {"code": "busy", "message": "slot-2 is held.", "next": "Claim another."}}"#
        let refusal = try JSONDecoder().decode(ScreenSlots.Refusal.self, from: Data(json.utf8))
        #expect(refusal.error.message == "slot-2 is held." && refusal.error.next == "Claim another.")
    }

    @Test("What sc's copy needs follows the command", arguments: [
        (["test", "integration", "old-clock"], "tests", nil),
        (["test", "integration", "--source", "steam,big-fish"], "tests", "steam,big-fish"),
        (["test", "scenario", "old-clock"], "app", nil),
        (["wrapp", "build", "iji"], "app", nil),
        (["wrapp", "build", "white-wolf", "--from", "big-fish"], "app", "big-fish"),
        (["wrapp", "build", "white-wolf", "--from=big-fish", "--big-fish-trial"], "app", nil),
        (["wrapp", "build", "white-wolf", "--from", "steam"], "app", "steam"),
        (["puppet", "start", "x"], "app", nil),
        (["bundle", "check"], "none", nil),
    ] as [([String], String, String?)])
    func needs(arguments: [String], build: String, environment: String?) {
        let variables = SCNeeds.of(arguments).variables
        #expect(variables["SC_RUNTIME_BUILD"] == build)
        #expect(variables["SC_RUNTIME_ENV"] == environment)
    }

    @Test("A slot's run shows a build's window unless told not to")
    func showsWindows() {
        var unset: [String: String] = [:]
        SlotRun.showWindows(in: &unset)
        #expect(unset["SECOND_CHANCE_SHOW_UI"] == "1")
        var hidden = ["SECOND_CHANCE_SHOW_UI": "0"]
        SlotRun.showWindows(in: &hidden)
        #expect(hidden["SECOND_CHANCE_SHOW_UI"] == "0")
    }

    @Test("A --bundle outside Bundles/ is carried into the slot's home; one in Bundles/ goes with the copy")
    func bundles() {
        let root = URL(fileURLWithPath: "/repo")
        let carry = BundleCarry.plan(["wrapp", "build", "iji", "--bundle", ".local/porting/iji/bundle", "--bundle=Bundles/x/y"],
                                     repoRoot: root, slotHome: "/Users/slot-1")
        #expect(carry.arguments == ["wrapp", "build", "iji", "--bundle", "/Users/slot-1/run-in-bundles/bundle", "--bundle=Bundles/x/y"])
        #expect(carry.carried.map(\.local.path) == ["/repo/.local/porting/iji/bundle"])
        #expect(carry.carried.map(\.remote) == ["/Users/slot-1/run-in-bundles/bundle"])
    }

    @Test("A carried bundle keeps its folders, reached through a link as a worktree's .local is")
    func bundleFolders() throws {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("run-in-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: scratch) }
        let real = scratch.appendingPathComponent("main/.local/port/bundle")
        try fm.createDirectory(at: real.appendingPathComponent("assets/sub"), withIntermediateDirectories: true)
        for file in ["Wrappfile", "assets/a.pl", "assets/sub/b.ini"] {
            try Data().write(to: real.appendingPathComponent(file))
        }
        let worktree = scratch.appendingPathComponent("worktree")
        try fm.createDirectory(at: worktree, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: worktree.appendingPathComponent(".local"),
                                  withDestinationURL: scratch.appendingPathComponent("main/.local"))
        for local in [real, worktree.appendingPathComponent(".local/port/bundle")] {
            let folders = BundleCarry.filesByFolder(local, base: "run-in-bundles/bundle")
                .mapValues { $0.map { ($0 as NSString).lastPathComponent }.sorted() }
            #expect(folders == ["run-in-bundles/bundle": ["Wrappfile"],
                                "run-in-bundles/bundle/assets": ["a.pl"],
                                "run-in-bundles/bundle/assets/sub": ["b.ini"]])
        }
    }

    @Test("Bare run-in, and its options, go to slot")
    func defaultsToSlot() throws {
        let bare = try #require(try RunIn.parseAsRoot(["--purpose", "x", "--", "test", "integration"]) as? SlotCommand)
        #expect(bare.claim.purpose == "x" && bare.name == nil && bare.scArguments == ["test", "integration"])
        let named = try #require(try RunIn.parseAsRoot(["slot", "slot-1@mac-b", "--", "test", "unit"]) as? SlotCommand)
        #expect(named.name == "slot-1@mac-b")
        let here = try #require(try RunIn.parseAsRoot(["here", "--", "app", "build", "--sign", "identity"]) as? HereCommand)
        #expect(here.scArguments == ["app", "build", "--sign", "identity"])
    }

    @Test("This process's ancestors include itself and its parent")
    func ancestors() {
        let mine = Processes.ancestors()
        #expect(mine.contains(getpid()) && mine.contains(getppid()))
    }
}
