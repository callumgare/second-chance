//
//  ModuleStageVersionsTests.swift
//  WrappBuilderTests
//
//  Two versions of one module's stage in a plan: two stages, each with its
//  own engine, each FROM taking the one its constraint picks.

import Foundation
import Testing
@testable import WrappBuilder

struct ModuleStageVersionsTests {
    /// The shipped modules, copied, with the wine module offering
    /// `11.23-macfixes.98`, a copy of its newest version, as a preview
    /// beside the rest, as a Wine build being tried is.
    private func modulesWithPreview() throws -> (modules: [ModuleFolder], folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("module-stage-versions-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: modulesRoot, to: folder)
        let manifest = folder.appendingPathComponent("wine/module.yaml")
        let text = try String(contentsOf: manifest, encoding: .utf8)
        let entry = "  - version: \"11.23-macfixes.4\"\n"
        let start = try #require(text.range(of: entry))
        let end = try #require(text.range(of: "\nruntime:", range: start.upperBound..<text.endIndex))
        let preview = String(text[start.lowerBound..<end.lowerBound])
            .replacingOccurrences(of: entry, with: "  - version: \"11.23-macfixes.98\"\n    preview: true\n")
        try (String(text[..<end.lowerBound]) + "\n" + preview + String(text[end.lowerBound...]))
            .write(to: manifest, atomically: true, encoding: .utf8)
        return (try ModuleLoader(root: folder).loadAll().get(), folder)
    }

    /// The plan of a Wrappfile of a test's own, over Old Clock's bundle.
    private func plan(_ text: String, modules: [ModuleFolder]) throws -> BuildPlan {
        let loader = try ProgramBundleLoader(root: bundlesRoot, modules: modules)
        let bundle = try loader.load(bundlesRoot.appendingPathComponent("nancy-drew/old-clock")).get()
        let planner = BuildPlanner(bundle: bundle, wrappfile: try WrappfileParser.parse(text), modules: modules)
        return try planner.plan(edition: bundle.manifest.editions[0].id, target: "only", conditions: BuildConditions(arch: "arm64", macos: 15))
    }

    private func engine(of stage: PlannedStage) -> String? {
        stage.steps.first { $0.module == nil && $0.instruction == "ENGINE" }?.arguments.first
    }

    @Test("Steam's files from its client stage, the target from a preview Wine's prefix: two prefixes, each its own Wine")
    func twoVersionsAreTwoStages() throws {
        let (modules, folder) = try modulesWithPreview()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = try plan("""
        FROM --module=steam@1 client AS steam-files
        FROM --module=wine@11.23-macfixes.98 prefix AS only
        COPY --from=steam-files "C:/Program Files (x86)/Steam/" "C:/Program Files (x86)/Steam/"
        LAUNCH --wine.graphics=direct-3d C:/Game/Game.exe
        """, modules: modules)
        // The client stage's prefix, at the Wine it names, keeps its name;
        // the target's, at the preview, is a stage of its own.
        #expect(plan.stages.map(\.name) == ["wine/prefix", "steam/client", "steam-files", "wine/prefix@11.23-macfixes.98", "only"])
        #expect(engine(of: plan.stages[0]) == "wine@11.23-macfixes.4")
        #expect(engine(of: plan.stages[3]) == "wine@11.23-macfixes.98")
        #expect(plan.stages[1].parent == "wine/prefix")
        #expect(plan.stages[3].parent == nil)
        #expect(plan.stages[3].unversionedName == "wine/prefix")
        #expect(plan.target?.parent == "wine/prefix@11.23-macfixes.98")
        // The app is the target's chain, and has the preview Wine.
        #expect(plan.targetChain.map(\.name) == ["wine/prefix@11.23-macfixes.98", "only"])
        #expect(plan.engineVersion("wine") == "11.23-macfixes.98")
        // Each tree carries on its own prefix's.
        let trees = StageTrees(plan: plan, in: URL(fileURLWithPath: "/builds/x"))
        #expect(trees.target == URL(fileURLWithPath: "/builds/x/wine-prefix@11.23-macfixes.98.app"))
    }

    @Test("A FROM with no constraint, or one picking a version already planned, shares that version's stage")
    func sameVersionIsOneStage() throws {
        let (modules, folder) = try modulesWithPreview()
        defer { try? FileManager.default.removeItem(at: folder) }
        // No constraint never picks a preview: 11.23-macfixes.4, as Steam's client has.
        let plan = try plan("""
        FROM --module=steam@1 client AS steam-files
        FROM --module=wine prefix AS only
        COPY --from=steam-files "C:/Program Files (x86)/Steam/" "C:/Program Files (x86)/Steam/"
        LAUNCH --wine.graphics=direct-3d C:/Game/Game.exe
        """, modules: modules)
        #expect(plan.stages.map(\.name) == ["wine/prefix", "steam/client", "steam-files", "only"])
        #expect(plan.target?.parent == "wine/prefix")
        #expect(plan.engineVersion("wine") == "11.23-macfixes.4")
    }

    @Test("A module's stage built from another module's picks the version its own FROM names")
    func moduleStageFromModuleStage() throws {
        // The bundle's own prefix first, at 11.22; then Steam's client, whose
        // stage is FROM --module=wine@11.23-macfixes.4 prefix.
        let plan = try plan("""
        FROM --module=wine@11.22-macfixes.1 prefix AS base
        FROM --module=steam@1 client AS steam-files
        FROM base AS only
        COPY --from=steam-files "C:/Program Files (x86)/Steam/" "C:/Program Files (x86)/Steam/"
        LAUNCH --wine.graphics=direct-3d C:/Game/Game.exe
        """, modules: try shippedModules())
        #expect(plan.stages.map(\.name) == ["wine/prefix", "base", "wine/prefix@11.23-macfixes.4", "steam/client", "steam-files", "only"])
        #expect(engine(of: plan.stages[0]) == "wine@11.22-macfixes.1")
        #expect(engine(of: plan.stages[2]) == "wine@11.23-macfixes.4")
        #expect(plan.stages[1].parent == "wine/prefix")
        #expect(plan.stages[3].parent == "wine/prefix@11.23-macfixes.4")
        #expect(plan.targetChain.map(\.name) == ["wine/prefix", "base", "only"])
        #expect(plan.engineVersion("wine") == "11.22-macfixes.1")
    }

    @Test("A plan with one version of a module's stage names it as before")
    func oneVersionKeepsItsName() throws {
        let plan = try plan("""
        FROM --module=steam@1 client AS only
        LAUNCH --wine.graphics=direct-3d C:/Game/Game.exe
        """, modules: try shippedModules())
        #expect(plan.stages.map(\.name) == ["wine/prefix", "steam/client", "only"])
        #expect(plan.stages.map(\.parent) == [nil, "wine/prefix", "steam/client"])
        #expect(plan.targetChain.map(\.name) == ["wine/prefix", "steam/client", "only"])
    }

    @Test("A second version's stage is keyed as that version's prefix alone is: the same layers")
    func secondVersionSharesLayers() async throws {
        let modules = try shippedModules()
        let two = try plan("""
        FROM --module=steam@1 client AS steam-files
        FROM --module=wine@11.22-macfixes.1 prefix AS only
        COPY --from=steam-files "C:/Program Files (x86)/Steam/" "C:/Program Files (x86)/Steam/"
        LAUNCH --wine.graphics=direct-3d C:/Game/Game.exe
        """, modules: modules)
        let one = try plan("""
        FROM --module=wine@11.22-macfixes.1 prefix AS only
        LAUNCH --wine.graphics=direct-3d C:/Game/Game.exe
        """, modules: modules)
        #expect(two.stages.map(\.name).contains("wine/prefix@11.22-macfixes.1"))
        var configuration = RunnerConfiguration(emitter: PlanRunnerTests.Recorder(), fetch: { _, _, _ in throw StepFailure.failed("no downloads") })
        configuration.engine = { module, version in
            EngineStore.Engine(module: module, version: version, hash: "\(module)-\(version)", tree: URL(fileURLWithPath: "/"), prepared: false)
        }
        let twoKeys = try await StepKeys.make(for: two, configuration: configuration, trees: [:])
        let oneKeys = try await StepKeys.make(for: one, configuration: configuration, trees: [:])
        let shared = try #require(twoKeys.last(of: "wine/prefix@11.22-macfixes.1"))
        #expect(shared == oneKeys.last(of: "wine/prefix"))
        #expect(shared != twoKeys.last(of: "wine/prefix"))
    }
}
