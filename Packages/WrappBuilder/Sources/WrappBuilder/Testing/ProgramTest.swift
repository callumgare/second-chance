//
//  ProgramTest.swift
//  WrappBuilder
//
//  What a program's tests are, from its bundle: each run's scenario, from
//  the module (or bundle) that has it, with the bundle's parameters, the
//  needles from its folders nearest first, and the saved games it starts
//  from. Generic: it knows bundles and modules, not any program.

import Foundation
import WrappFormat

/// One of a program's tests, ready to run.
public nonisolated struct ProgramTest: Sendable {
    /// The run's id (`menu`, `play`).
    public let id: String
    /// Which runs of the integration suite it's in (`smoke`, `play`).
    public let tier: String
    public let scenario: Scenario
    public let needles: NeedleLibrary
    /// The window the program is expected to end up in (`tests.window`):
    /// `fullscreen`, `windowed`, or nil for whatever its wrapp gives it.
    public var window: String?
    /// The saved games laid into the program's stores before it starts.
    public let fixture: Fixture?

    /// The id of the run a bundle's top-level `tests.scenario` is.
    public static let firstRunID = "menu"
    /// The tier a run is in when it doesn't say: the menu test every
    /// program has, and every run before tiers.
    public static let defaultTier = "smoke"

    /// A run as the bundle lists it, before its scenario is read.
    public struct Listed: Sendable, Equatable {
        public let id: String
        public let tier: String
        public let scenario: String
        public let parameters: [String: String]
        /// Fixture ids by edition (`*` for any); nil when it starts from
        /// none, and runs in every edition.
        public let fixtures: [String: String]?

        /// Whether it can run in `edition`: it needs no fixture, or has one
        /// for it.
        public func runs(in edition: String?) -> Bool {
            guard let fixtures else { return true }
            return fixtures["*"] != nil || edition.map { fixtures[$0] != nil } == true
        }

        public func fixtureID(for edition: String?) -> String? {
            guard let fixtures else { return nil }
            return edition.flatMap { fixtures[$0] } ?? fixtures["*"]
        }
    }

    /// The bundle's runs, in order: its `tests.scenario` as `menu`, then
    /// each of `tests.runs`.
    public static func runs(of manifest: Manifest) -> [Listed] {
        guard let tests = manifest.tests else { return [] }
        var listed: [Listed] = []
        if let scenario = tests.scenario {
            listed.append(Listed(id: firstRunID, tier: defaultTier, scenario: scenario,
                                 parameters: (tests.parameters ?? [:]).mapValues(\.text), fixtures: nil))
        }
        for run in tests.runs ?? [] {
            listed.append(Listed(id: run.id, tier: run.tier ?? defaultTier, scenario: run.scenario,
                                 parameters: (run.parameters ?? [:]).mapValues(\.text), fixtures: run.fixtures))
        }
        return listed
    }

    /// The runs of the bundle at `bundleFolder`, as `runs(of:)` lists them.
    public static func runs(bundleFolder: URL) throws -> [Listed] {
        runs(of: try Manifest.decode(YAML12.load(String(contentsOf: bundleFolder.appendingPathComponent("manifest.yaml"), encoding: .utf8))))
    }

    /// The runs an integration run launches after a program's menu test,
    /// which every run launches: those in one of `tiers` (`all` for any),
    /// that can run in `edition` (docs/testing.md#tests-and-tiers).
    public static func extraRuns(of manifest: Manifest, tiers: Set<String>, edition: String?) -> [Listed] {
        runs(of: manifest).filter { run in
            run.id != firstRunID && (tiers.contains("all") || tiers.contains(run.tier)) && run.runs(in: edition)
        }
    }

    /// The test of the bundle at `bundleFolder`, with modules in
    /// `modulesRoot`: the run called `run`, or its first; its fixture for
    /// `edition`. A scenario is `<module>/<name>`, or `./<name>` for the
    /// bundle's own (`tests/scenarios/<name>.yaml`).
    public static func load(bundleFolder: URL, modulesRoot: URL, run runID: String? = nil, edition: String? = nil) throws -> ProgramTest {
        let manifest = try Manifest.decode(YAML12.load(String(contentsOf: bundleFolder.appendingPathComponent("manifest.yaml"), encoding: .utf8)))
        let runs = runs(of: manifest)
        guard !runs.isEmpty else { throw ScenarioError(description: "\(manifest.id) names no test scenario") }
        let listed: Listed
        if let runID {
            guard let found = runs.first(where: { $0.id == runID }) else {
                throw ScenarioError(description: "\(manifest.id) has no test called \(runID) (it has \(runs.map(\.id).joined(separator: ", ")))")
            }
            listed = found
        } else {
            listed = runs[0]
        }
        let (scenarioFile, moduleNeedles) = try locate(scenario: listed.scenario, of: manifest.id, bundleFolder: bundleFolder,
                                                       modulesRoot: modulesRoot)
        let scenario = try Scenario.load(id: listed.scenario, file: scenarioFile, overrides: listed.parameters, modulesRoot: modulesRoot)
        var needles = try NeedleLibrary.load([bundleFolder.appendingPathComponent("tests/needles")] + moduleNeedles)
        // And the needles a fragment it includes waits for, from the
        // fragment's module: a bundle's own scenario including the splash
        // screens' fragment waits for that module's splash screens, but not
        // for its other needles, which its own screens may look like.
        for (module, tags) in scenario.includedTags {
            let folder = modulesRoot.appendingPathComponent(module).appendingPathComponent("needles")
            guard !moduleNeedles.contains(folder) else { continue }
            let have = Set(needles.needles.map(\.id))
            let wanted = try NeedleLibrary.load([folder]).needles.filter { !have.contains($0.id) && $0.spec.tags.contains(where: tags.contains) }
            needles = NeedleLibrary(needles: needles.needles + wanted)
        }
        var fixture: Fixture?
        if listed.fixtures != nil {
            guard let fixtureID = listed.fixtureID(for: edition) else {
                throw ScenarioError(description: "\(manifest.id)'s \(listed.id) test has no fixture for the \(edition ?? "unknown") edition")
            }
            fixture = try Fixture.load(id: fixtureID, bundleFolder: bundleFolder)
        }
        return ProgramTest(id: listed.id, tier: listed.tier, scenario: scenario, needles: needles, window: manifest.tests?.window,
                           fixture: fixture)
    }

    /// Where a run's scenario is, and the needles of the module it's in
    /// (none for the bundle's own, whose needles are its bundle's).
    static func locate(scenario: String, of program: String, bundleFolder: URL, modulesRoot: URL) throws -> (URL, [URL]) {
        if scenario.hasPrefix("./") {
            let name = String(scenario.dropFirst(2))
            return (bundleFolder.appendingPathComponent("tests/scenarios/\(name).yaml"), [])
        }
        let parts = scenario.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw ScenarioError(description: "\(program): \(scenario) isn't <module>/<scenario> or ./<scenario>") }
        let module = modulesRoot.appendingPathComponent(parts[0])
        return (module.appendingPathComponent("scenarios/\(parts[1]).yaml"), [module.appendingPathComponent("needles")])
    }

    /// Every one of the bundle's runs read, for every edition it has a
    /// fixture for: what's wrong with any, for `sc bundle check`.
    public static func problems(bundleFolder: URL, manifest: Manifest, modulesRoot: URL) -> [String] {
        var messages: [String] = []
        let editions = Set(manifest.editions.map(\.id))
        let runs = runs(of: manifest)
        var ids = Set<String>()
        for run in runs {
            if !ids.insert(run.id).inserted { messages.append("has two tests called \(run.id)") }
            for (edition, fixtureID) in run.fixtures ?? [:] {
                if edition != "*", !editions.contains(edition) {
                    messages.append("its \(run.id) test has a fixture for \(edition), which isn't one of its editions")
                }
                do {
                    let fixture = try Fixture.load(id: fixtureID, bundleFolder: bundleFolder)
                    let volumes = Set((manifest.volumes ?? [:]).keys)
                    for store in fixture.stores where !volumes.contains(store) {
                        messages.append("its fixture \(fixtureID) has a folder \(store), which isn't one of its volumes")
                    }
                } catch {
                    messages.append("its \(run.id) test: \(error)")
                }
            }
            let editionsToRead: [String?] = run.fixtures.map { Array($0.keys).map { $0 == "*" ? nil : $0 } } ?? [nil]
            for edition in editionsToRead {
                do {
                    _ = try load(bundleFolder: bundleFolder, modulesRoot: modulesRoot, run: run.id, edition: edition)
                } catch {
                    messages.append("its \(run.id) test: \(error)")
                    break
                }
            }
        }
        return messages
    }
}

/// Saved games a test starts from (`tests/fixtures/<id>/`): a folder for
/// each of the program's stores, laid into a launch's own app support
/// folder before it starts, and `fixture.yaml` saying what it is
/// (docs/testing.md#fixtures).
public nonisolated struct Fixture: Sendable, Equatable {
    public let id: String
    public let folder: URL
    /// The stores it fills, by name: the folders beside `fixture.yaml`.
    public let stores: [String]
    public let info: Info

    /// `fixture.yaml`.
    public struct Info: Decodable, Sendable, Equatable {
        /// What it is, for people: where in the program it was saved.
        public let description: String
        /// The name the saved game shows under in the program.
        public let saveName: String?
        /// The scene the program is in once it's loaded, where the program
        /// says (a log line).
        public let scene: String?
        /// The difficulty it was played at, where the program has one.
        public let difficulty: String?
        /// How it was made: played by hand, set up with a program's own
        /// tools, replayed.
        public let madeBy: String?
        /// When it was made (`2026-11-28`).
        public let made: String?
        /// What it was made with: the edition, and the program file's
        /// SHA-256, so a fixture isn't taken on trust for another build.
        public let madeWith: MadeWith?

        public struct MadeWith: Decodable, Sendable, Equatable {
            public let edition: String?
            public let program: String?
            public let sha256: String?
        }
    }

    public static func load(id: String, bundleFolder: URL) throws -> Fixture {
        let folder = bundleFolder.appendingPathComponent("tests/fixtures/\(id)", isDirectory: true)
        let infoFile = folder.appendingPathComponent("fixture.yaml")
        guard FileManager.default.fileExists(atPath: infoFile.path) else {
            throw ScenarioError(description: "no fixture \(id) (tests/fixtures/\(id)/fixture.yaml)")
        }
        let info: Info
        do {
            info = try Manifest.decodeKebab(Info.self, from: YAML12.load(String(contentsOf: infoFile, encoding: .utf8)))
        } catch {
            throw ScenarioError(description: "fixture \(id): \(error)")
        }
        let stores = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent).sorted()
        guard !stores.isEmpty else { throw ScenarioError(description: "fixture \(id) has no store's folder beside its fixture.yaml") }
        return Fixture(id: id, folder: folder, stores: stores, info: info)
    }

    /// Copy each store's folder into a launch's app support folder
    /// (`SECOND_CHANCE_APP_SUPPORT_DIR`), where the wrapp with `bundleID`
    /// mounts it, replacing nothing that's there.
    public func lay(into appSupport: URL, bundleID: String) throws {
        let layout = UserFilesLayout(appSupport: appSupport, bundleID: bundleID)
        for store in stores {
            let target = layout.volume(store)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let source = folder.appendingPathComponent(store, isDirectory: true)
            for item in try FileManager.default.contentsOfDirectory(atPath: source.path) where item != ".DS_Store" {
                try FileManager.default.copyItem(at: source.appendingPathComponent(item), to: target.appendingPathComponent(item))
            }
        }
    }
}
