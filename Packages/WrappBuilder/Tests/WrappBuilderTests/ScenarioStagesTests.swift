import Foundation
import Testing
@testable import WrappBuilder

/// Scenarios in stages, fragments they include, the goals that move them on,
/// a bundle's runs and the fixtures they start from (docs/testing.md#scenarios).
struct ScenarioStagesTests {
    /// A modules folder and a bundle folder of its own, made from `files`
    /// (paths relative to a root holding `modules/` and `bundle/`).
    private final class Tree {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scenario-stages-\(UUID().uuidString)")
        var modules: URL { root.appendingPathComponent("modules") }
        var bundle: URL { root.appendingPathComponent("bundle") }

        init(_ files: [String: String]) throws {
            for (path, text) in files {
                let file = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: file, atomically: true, encoding: .utf8)
            }
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func scenario(_ name: String, overrides: [String: String] = [:]) throws -> Scenario {
            try Scenario.load(id: "m/\(name)", file: modules.appendingPathComponent("m/scenarios/\(name).yaml"), overrides: overrides)
        }
    }

    private let fragment = """
        parameters:
          retry: 2
        handlers:
          - { id: "splash", when: "splash", retry-after: "${retry}", do: ["click"] }
        """

    @Test("A scenario's stages each have their handlers, a goal and a time; the last ends with the program")
    func stages() throws {
        let tree = try Tree([
            "modules/m/scenarios/fragments/splashes.yaml": fragment,
            "modules/m/scenarios/play.yaml": """
                timeout: 100
                parameters:
                  save-name: "SC TEST"
                  store: "docs"
                stages:
                  - id: "to-menu"
                    until: { after: "load-game" }
                    handlers:
                      - { id: "load-game", when: "load-game", do: ["click"] }
                      - include: "m/splashes"
                  - id: "load"
                    timeout: 60
                    until: { log: { store: "docs", path: "Game/Debug.LOG", matches: "LOADING SCENE ([0-9]+)" } }
                    handlers:
                      - { id: "save", when: "fixture-save", do: ["click", { type: "${save-name}" }] }
                  - id: "save"
                    until: { file: { store: "${store}", path: "Game/*.sav" } }
                    handlers:
                      - { id: "save-game", when: "save-game", do: ["click"] }
                  - id: "quit"
                    handlers:
                      - { id: "exit", when: "quit", do: ["click", "expect-end"] }
                """,
        ])
        let scenario = try tree.scenario("play")
        #expect(scenario.stages.map(\.id) == ["to-menu", "load", "save", "quit"])
        #expect(scenario.stages.map(\.timeout) == [100, 60, 100, 100])
        #expect(scenario.timeout == 360)
        #expect(scenario.stages[0].goal == .after("load-game"))
        #expect(scenario.stages[0].handlers.map(\.id) == ["load-game", "splash"])
        #expect(scenario.stages[0].handlers[1].retryAfter == 2)
        #expect(scenario.stages[1].goal == .log(store: "docs", path: "Game/Debug.LOG", matches: "LOADING SCENE ([0-9]+)"))
        #expect(scenario.stages[1].handlers[0].actions == [.click, .type("SC TEST")])
        #expect(scenario.stages[2].goal == .file(store: "docs", path: "Game/*.sav"))
        #expect(scenario.stages[3].goal == .programEnds)
        #expect(scenario.includedTags.map(\.module) == ["m"])
        #expect(scenario.includedTags.first?.tags == ["splash"])
        // A fragment's parameter is the scenario's to set, as its own are.
        #expect(try tree.scenario("play", overrides: ["retry": "5"]).stages[0].handlers[1].retryAfter == 5)
    }

    @Test("A scenario without stages is one, called main, that ends with the program")
    func oneStage() throws {
        let tree = try Tree(["modules/m/scenarios/quit.yaml": """
            goal: "program-ends"
            timeout: 30
            handlers:
              - { id: "exit", when: "quit", do: ["click", "expect-end"] }
            """])
        let scenario = try tree.scenario("quit")
        #expect(scenario.stages.map(\.id) == ["main"])
        #expect(scenario.stages[0].goal == .programEnds)
        #expect(scenario.timeout == 30)
    }

    @Test("A stage that isn't last must have a goal, and the last can only end with the program",
          arguments: [
              // No goal before the last stage.
              """
              timeout: 10
              stages:
                - { id: "a", handlers: [{ id: "x", when: "x", do: ["click"] }] }
                - { id: "b", handlers: [{ id: "y", when: "y", do: ["click"] }] }
              """,
              // A last stage that ends some other way.
              """
              timeout: 10
              stages:
                - { id: "a", until: { seen: "menu" }, handlers: [{ id: "x", when: "x", do: ["click"] }] }
              """,
              // A goal after a handler the stage hasn't.
              """
              timeout: 10
              stages:
                - { id: "a", until: { after: "nobody" }, handlers: [{ id: "x", when: "x", do: ["click"] }] }
                - { id: "b", handlers: [{ id: "y", when: "y", do: ["click"] }] }
              """,
              // Two stages of one name.
              """
              timeout: 10
              stages:
                - { id: "a", until: { seen: "menu" }, handlers: [{ id: "x", when: "x", do: ["click"] }] }
                - { id: "a", handlers: [{ id: "y", when: "y", do: ["click"] }] }
              """,
              // A log goal whose pattern isn't one.
              """
              timeout: 10
              stages:
                - { id: "a", until: { log: { store: "s", path: "p", matches: "(" } }, handlers: [{ id: "x", when: "x", do: ["click"] }] }
                - { id: "b", handlers: [{ id: "y", when: "y", do: ["click"] }] }
              """,
              // Handlers both at the top and in stages.
              """
              timeout: 10
              handlers: [{ id: "x", when: "x", do: ["click"] }]
              stages:
                - { id: "b", handlers: [{ id: "y", when: "y", do: ["click"] }] }
              """,
              // A fragment that isn't there.
              """
              timeout: 10
              handlers: [{ include: "m/missing" }]
              """,
          ])
    func refused(yaml: String) throws {
        let tree = try Tree(["modules/m/scenarios/bad.yaml": yaml])
        #expect(throws: ScenarioError.self) { try tree.scenario("bad") }
    }

    @Test("Typing is keys pressed in turn, a short gap between, and text no key types is refused")
    func typing() throws {
        #expect(Scenario.keys(typing: "SC te") == "gap=120ms S C space t e")
        let tree = try Tree(["modules/m/scenarios/typed.yaml": """
            timeout: 10
            handlers: [{ id: "x", when: "x", do: [{ type: "naïve" }] }]
            """])
        #expect(throws: ScenarioError.self) { try tree.scenario("typed") }
    }

    @Test("A bundle's runs: its menu test first, then each of tests.runs, with its fixture for each edition")
    func runsAndFixtures() throws {
        let tree = try Tree([
            "modules/m/scenarios/quit.yaml": """
                goal: "program-ends"
                timeout: 30
                handlers: [{ id: "exit", when: "quit", do: ["click", "expect-end"] }]
                """,
            "bundle/tests/scenarios/play.yaml": """
                goal: "program-ends"
                timeout: 30
                parameters: { save-name: "x" }
                handlers: [{ id: "exit", when: "quit", do: ["click", "expect-end"] }]
                """,
            "bundle/manifest.yaml": """
                format: 1
                id: "test/game"
                version: 1
                title: "Game"
                volumes: { docs: { display-name: "saved games" } }
                editions:
                  - { id: "cd", source: "disc" }
                  - { id: "steam", source: "steam" }
                tests:
                  scenario: "m/quit"
                  runs:
                    - { id: "play", scenario: "./play", tier: "play", fixtures: { cd: "early" }, parameters: { save-name: "SC TEST" } }
                """,
            "bundle/tests/fixtures/early/fixture.yaml": """
                description: "In the lobby, just after arriving"
                save-name: "SC TEST"
                made-with: { edition: "cd", program: "Game.exe", sha256: "abc" }
                """,
            "bundle/tests/fixtures/early/docs/Game/save1.sav": "saved",
        ])
        let manifest = try Manifest.decode(YAML12.load(String(contentsOf: tree.bundle.appendingPathComponent("manifest.yaml"), encoding: .utf8)))
        let runs = ProgramTest.runs(of: manifest)
        #expect(runs.map(\.id) == ["menu", "play"])
        #expect(runs.map(\.tier) == ["smoke", "play"])
        #expect(runs[1].runs(in: "cd"))
        #expect(!runs[1].runs(in: "steam"))
        #expect(runs[0].runs(in: "steam"))
        // What an integration run launches after the menu test.
        #expect(ProgramTest.extraRuns(of: manifest, tiers: ["smoke"], edition: "cd").isEmpty)
        #expect(ProgramTest.extraRuns(of: manifest, tiers: ["play"], edition: "cd").map(\.id) == ["play"])
        #expect(ProgramTest.extraRuns(of: manifest, tiers: ["all"], edition: "cd").map(\.id) == ["play"])
        #expect(ProgramTest.extraRuns(of: manifest, tiers: ["all"], edition: "steam").isEmpty)

        let menu = try ProgramTest.load(bundleFolder: tree.bundle, modulesRoot: tree.modules)
        #expect(menu.id == "menu")
        #expect(menu.fixture == nil)
        let play = try ProgramTest.load(bundleFolder: tree.bundle, modulesRoot: tree.modules, run: "play", edition: "cd")
        #expect(play.scenario.parameters["save-name"] == "SC TEST")
        let fixture = try #require(play.fixture)
        #expect(fixture.stores == ["docs"])
        #expect(fixture.info.saveName == "SC TEST")
        #expect(fixture.info.madeWith?.sha256 == "abc")
        #expect(throws: ScenarioError.self) {
            try ProgramTest.load(bundleFolder: tree.bundle, modulesRoot: tree.modules, run: "play", edition: "steam")
        }
        #expect(throws: ScenarioError.self) { try ProgramTest.load(bundleFolder: tree.bundle, modulesRoot: tree.modules, run: "nope") }
        #expect(ProgramTest.problems(bundleFolder: tree.bundle, manifest: manifest, modulesRoot: tree.modules).isEmpty)

        // Laid into a launch's app support folder, where the wrapp mounts the store.
        let appSupport = tree.root.appendingPathComponent("app-support")
        try fixture.lay(into: appSupport, bundleID: "some.wrapp")
        let laid = appSupport.appendingPathComponent("some.wrapp/stores/app/docs/Game/save1.sav")
        #expect(try String(contentsOf: laid, encoding: .utf8) == "saved")
    }

    @Test("A fixture for an edition the bundle hasn't, or filling a store it hasn't, is a problem")
    func fixtureProblems() throws {
        let tree = try Tree([
            "modules/m/scenarios/quit.yaml": """
                goal: "program-ends"
                timeout: 30
                handlers: [{ id: "exit", when: "quit", do: ["click", "expect-end"] }]
                """,
            "bundle/manifest.yaml": """
                format: 1
                id: "test/game"
                version: 1
                title: "Game"
                volumes: { docs: { display-name: "saved games" } }
                editions: [{ id: "cd", source: "disc" }]
                tests:
                  scenario: "m/quit"
                  runs:
                    - { id: "play", scenario: "m/quit", tier: "play", fixtures: { dvd: "early", cd: "missing" } }
                """,
            "bundle/tests/fixtures/early/fixture.yaml": "description: \"x\"",
            "bundle/tests/fixtures/early/other/save.sav": "saved",
        ])
        let manifest = try Manifest.decode(YAML12.load(String(contentsOf: tree.bundle.appendingPathComponent("manifest.yaml"), encoding: .utf8)))
        let problems = ProgramTest.problems(bundleFolder: tree.bundle, manifest: manifest, modulesRoot: tree.modules).joined(separator: "\n")
        #expect(problems.contains("dvd, which isn't one of its editions"))
        #expect(problems.contains("folder other, which isn't one of its volumes"))
        #expect(problems.contains("no fixture missing"))
    }
}
