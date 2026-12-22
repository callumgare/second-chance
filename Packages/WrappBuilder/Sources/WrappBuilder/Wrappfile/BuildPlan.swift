//
//  BuildPlan.swift
//  WrappBuilder
//
//  An edition's build, worked out from its Wrappfile before anything runs.

import CryptoKit
import Foundation
import WrappModules
import KeyNotation
import WrappFormat
// A plan's steps are the executors' API's: whoever plans one can run it.
@_exported import WrappModuleKit

/// What a build of one edition runs, in order: the stages its target needs,
/// each with its steps, functions expanded, `${…}` substituted and `IF`s
/// decided for this build. Worked out before anything runs (`BuildPlanner`), so a
/// mistake shows before a disc is copied, and the plan can be logged,
/// compared and keyed.
public nonisolated struct BuildPlan: Sendable, Equatable {
    public let edition: String
    /// Dependencies first; the last is the target.
    public let stages: [PlannedStage]
    /// The bundle's and modules' files its steps read, by their full form
    /// (`bundle:assets/disc.iss`, `module:nancy-drew:/assets/x.au3`), with
    /// where each is: what install layers hash and builders read.
    public var files: [String: URL] = [:]
    /// How the wrapp starts its program: the target's `LAUNCH`, with the
    /// store mounts it has. Nil only for an update's plan built from its old
    /// app (`FROM ${input.previous}`), which keeps the old app's.
    public var launch: RecordedLaunch?
    /// What `APP` says the app is, the target's: its icon
    /// (`/Resources/<name>.icns`, nil for the template's own), its name, and
    /// the id to give it when the caller gives none.
    public var app = RecordedApp()
    public var icon: String? { app.icon }
    /// The stores and locks its steps and launch may use, by full name.
    public var stores = StoreDeclarations()
    /// The signals its steps and `EMIT --on`s name, by full name.
    public var signals: [String: PlannedSignal] = [:]

    public init(edition: String, stages: [PlannedStage]) {
        self.edition = edition
        self.stages = stages
    }

    public var target: PlannedStage? { stages.last }

    /// The stages whose trees `stage` carries on in, the first first, and
    /// `stage` last: what its tree is made by, as a stage it only copies
    /// from (`COPY --from`) isn't.
    public func chain(of stage: PlannedStage) -> [PlannedStage] {
        var chain = [stage]
        while let parent = chain[0].parent, let found = stages.last(where: { $0.name == parent }), !chain.contains(found) {
            chain.insert(found, at: 0)
        }
        return chain
    }

    /// The target's chain: what the built app's tree is made by.
    public var targetChain: [PlannedStage] { target.map(chain(of:)) ?? [] }

    /// The version of `module`'s engine the built app has: the last
    /// `ENGINE` of it in the target's chain, which is the one its tree
    /// keeps, whatever other version a stage it copies from has.
    public func engineVersion(_ module: String) -> String? {
        targetChain.flatMap(\.steps).last { $0.module == nil && $0.instruction == "ENGINE" && $0.arguments.first?.hasPrefix("\(module)@") == true }?
            .arguments.first.map { String($0.dropFirst(module.count + 1)) }
    }

    /// The steps of the bundle's own stages: what a builder runs, a module's
    /// stage (`wine/prefix`, the prefix Wine's build makes) being the
    /// module's to make. Not the steps only the runner carries out: a
    /// module's setup, which the base wrapp has, and `APP`, which a
    /// builder records.
    public var bundleSteps: [PlannedStep] {
        stages.filter { !$0.isModuleStage }.flatMap(\.steps).filter { !$0.setup && !($0.module == nil && $0.instruction == "APP") }
    }

    /// The file a step names in full form, if the plan read one.
    public func file(_ fullForm: String) -> URL? { files[fullForm] }
}

public nonisolated struct PlannedStage: Sendable, Equatable {
    /// Its name: the bundle's, or a module's stage's, `<module>/<stage>`
    /// (`wine/prefix`). A plan with a second version of the same module
    /// stage (`FROM --module=wine@11.23-macfixes.3 prefix` beside the
    /// steam module's client stage, from 11.23-macfixes.4's) names the one
    /// planned second `<module>/<stage>@<version>`
    /// (`wine/prefix@11.23-macfixes.3`), so each is a stage of its own.
    public let name: String
    public let from: StageSource
    /// The planned stage it's built from, by name, whose tree it carries on
    /// in: `from`'s stage, or for a module's stage, the one at the version
    /// its constraint picks. Nil for one from scratch or an input.
    public let parent: String?
    /// The modules it has, by id, its dependencies' and `FROM`'s included.
    public let modules: [String]
    public let steps: [PlannedStep]
    /// The module whose stage it is, by id; nil for the bundle's own.
    public let module: String?
    /// Its `EMIT`s, each with the step it comes before: not steps, so in no
    /// key, and passed to the caller unread as the build reaches them.
    public let emits: [PlannedEmit]

    /// `parent` defaults to the stage `from` names (`wine/prefix` for
    /// `FROM --module=wine@… prefix`), as when the plan has one version of it.
    public init(name: String, from: StageSource, modules: [String], steps: [PlannedStep], module: String? = nil,
                emits: [PlannedEmit] = [], parent: String? = nil) {
        self.name = name
        self.from = from
        self.parent = parent ?? Self.parentName(from)
        self.modules = modules
        self.steps = steps
        self.module = module
        self.emits = emits
    }

    /// The `EMIT`s expanded among `steps` taken out, each kept with the
    /// index of the step it came before.
    static func separatingEmits(_ steps: [PlannedStep]) -> (steps: [PlannedStep], emits: [PlannedEmit]) {
        var run: [PlannedStep] = []
        var emits: [PlannedEmit] = []
        for step in steps {
            if step.module == nil, step.instruction == "EMIT" {
                emits.append(PlannedEmit(before: run.count, text: step.arguments.first ?? "", origin: step.origin,
                                         on: step.option("on"), off: step.option("off"), name: step.name))
            } else {
                run.append(step)
            }
        }
        return (run, emits)
    }

    /// The strings emitted before step `index` (`steps.count` for after the last).
    public func emits(before index: Int) -> [PlannedEmit] { emits.filter { $0.before == index } }

    /// A module's stage (`wine/prefix`, named `<module>/<stage>`).
    public var isModuleStage: Bool { module != nil }

    /// The stage `from` names, as the plan names it when it has one
    /// version of it: `<module>/<stage>` for a module's.
    static func parentName(_ from: StageSource) -> String? {
        switch from {
        case .scratch, .input: nil
        case .stage(let name): name
        case .module(let id, _, let stage): "\(id.lowercased())/\(stage)"
        }
    }

    /// Its name without the version that tells it from another version of
    /// the same module stage (`wine/prefix` for
    /// `wine/prefix@11.23-macfixes.3`): what its layers are keyed by, so
    /// they're the same layers whichever version a plan has first. The
    /// version is in the keys all the same, through its `ENGINE` step.
    public var unversionedName: String {
        guard isModuleStage, let at = name.firstIndex(of: "@") else { return name }
        return String(name[..<at])
    }

    /// What its steps say, one a line, as planned: what a wrapp's lock
    /// records of a module's stage, so its `when-changed` update runs when
    /// what the stage does changes, never for a comment or a reformat.
    public var plannedText: String { steps.map(\.description).joined(separator: "\n") }

    /// `plannedText`'s sha256.
    public var plannedTextHash: String {
        SHA256.hash(data: Data(plannedText.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// An `EMIT`: its string, where it was written, and the step it comes
/// before. With `on`, a listener: the string is emitted each time that
/// signal fires, from here to the end of the build or an `EMIT --off` of
/// its name (its `--name`, else its signal's), with its `${signal.…}` and
/// `${program.…}` filled in then.
public nonisolated struct PlannedEmit: Sendable, Equatable {
    public let before: Int
    public let text: String
    public let origin: String
    /// The signal it listens for, in full.
    public var on: String?
    /// The listener it stops.
    public var off: String?
    /// Its listener's name, given.
    public var name: String?

    public init(before: Int, text: String, origin: String, on: String? = nil, off: String? = nil, name: String? = nil) {
        self.before = before
        self.text = text
        self.origin = origin
        self.on = on
        self.off = off
        self.name = name
    }

    /// The listener's name: its `--name`, else its signal's.
    public var listener: String? { on.map { name ?? $0 } }
}

/// What `APP` records: `--icon`, `--name` and `--default-id`, the last of
/// each a stage reaches winning, inherited through `FROM`.
public nonisolated struct RecordedApp: Sendable, Equatable {
    public var icon: String?
    public var name: String?
    public var defaultID: String?

    public init(icon: String? = nil, name: String? = nil, defaultID: String? = nil) {
        self.icon = icon
        self.name = name
        self.defaultID = defaultID
    }

    /// The app's id: the caller's, which wins, else the Wrappfile's
    /// default, else none, which is an error (decision 25 of the builders
    /// plan): an app is never named by accident.
    public func id(given: String?) throws(BuildPlanner.PlanError) -> String {
        if let given, !given.isEmpty { return given }
        if let defaultID { return defaultID }
        throw BuildPlanner.PlanError(description: "the app needs an id: give one, or the Wrappfile's APP --default-id")
    }
}

/// What a build knows before it starts, which `IF`s and `${…}` read.
public nonisolated struct BuildConditions: Sendable {
    /// `${platform.arch}`: `arm64` or `x86_64`, the Mac building the wrapp.
    public var arch: String
    /// `${platform.macos}`: its major version.
    public var macos: Int
    /// Values given to the edition's inputs (a choice's answer), by name,
    /// over their defaults.
    public var choices: [String: String]
    /// The updates this build applies (empty on a fresh build): the value
    /// of an `INPUT updates`, a list of their names.
    public var updates: [String]
    /// What the old app recorded, for an update (empty otherwise): the
    /// fields of an `INPUT previous` (`${input.previous.bundle}`,
    /// `${input.previous.wine}`), whose tree `FROM ${input.previous}` is.
    public var previous: [String: String]

    /// What the caller gives an INPUT the edition doesn't: `updates` and,
    /// on an update, `previous` (decision 21 of the builders plan).
    func given(_ input: String) -> WrappValue? {
        switch input {
        case "updates": .list(updates.map(WrappValue.text))
        case "previous" where !previous.isEmpty: .object(previous.mapValues(WrappValue.text))
        default: nil
        }
    }

    public init(arch: String, macos: Int, choices: [String: String] = [:], updates: [String] = [], previous: [String: String] = [:]) {
        self.arch = arch
        self.macos = macos
        self.choices = choices
        self.updates = updates
        self.previous = previous
    }

    /// The Mac this runs on.
    public static var thisMac: BuildConditions {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return BuildConditions(arch: arch, macos: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }
}

/// Works out a `BuildPlan` from a checked bundle and the modules.
public nonisolated struct BuildPlanner {
    let bundle: ProgramBundle
    let wrappfile: Wrappfile
    let modules: [String: ModuleFolder]
    let pathTypes: PathTypeRegistry
    /// What each module declares: its `module.yaml`'s `build:`, unless a
    /// test gives its own.
    let declarations: @Sendable (ModuleFolder) -> ModuleDeclarations
    /// Where on the Mac the build may read the bundle's files from: the
    /// caller's grant (decision 24 of the builders plan).
    let hostPaths: HostPaths
    /// The Wrappfile's stores and locks, and every module's
    /// (docs/wrappfile.md#stores); or what's wrong with the Wrappfile's.
    let stores: Result<StoreDeclarations, StoreDeclarations.Problem>

    public struct PlanError: Error, CustomStringConvertible, Equatable {
        public let description: String
    }

    /// `pathTypes` are those `modules` declare unless a test gives its own.
    public init(bundle: ProgramBundle, wrappfile: Wrappfile, modules: [ModuleFolder],
                pathTypes: PathTypeRegistry? = nil,
                declarations: @escaping @Sendable (ModuleFolder) -> ModuleDeclarations = { $0.declarations },
                hostPaths: HostPaths? = nil) {
        self.hostPaths = hostPaths ?? HostPaths(allowed: bundle.manifest.allowPaths ?? [])
        self.bundle = bundle
        self.wrappfile = wrappfile
        self.modules = Dictionary(modules.map { ($0.manifest.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        self.pathTypes = pathTypes ?? PathTypeRegistry(modules: modules)
        self.declarations = declarations
        stores = Result { () throws(StoreDeclarations.Problem) -> StoreDeclarations in
            var all = try StoreDeclarations.parse(wrappfile.storeDeclarations, module: nil, origin: "Wrappfile")
            for module in modules { all.merge(module.stores) }
            return all
        }
    }

    /// The stores and locks, or why the Wrappfile's can't be read.
    func storeDeclarations() throws(PlanError) -> StoreDeclarations {
        switch stores {
        case .success(let stores): stores
        case .failure(let problem): throw PlanError(description: problem.description)
        }
    }

    /// The problems planning finds in any edition's target, for either kind
    /// of Mac and every value of every choice: what only a plan shows (a
    /// function's path in a stage without its module, an input given but
    /// never used) found when a bundle is checked, not when it's built.
    public func problemsPlanningEveryTarget() -> [String] { findingsPlanningEveryTarget().problems }

    /// What's worth fixing in each edition's plan though it builds
    /// (`warnings(of:)`), planned as `problemsPlanningEveryTarget` plans them:
    /// for `sc bundle check` and `sc lint`.
    public func warningsPlanningEveryTarget() -> [String] { findingsPlanningEveryTarget().warnings }

    private func findingsPlanningEveryTarget() -> (problems: [String], warnings: [String]) {
        var problems: [String] = [], warnings: [String] = []
        for edition in bundle.manifest.editions where edition.build?.target != nil {
            var combinations: [[String: String]] = [[:]]
            for (name, choice) in (edition.choices ?? [:]).sorted(by: { $0.key < $1.key }) {
                combinations = combinations.flatMap { combination in choice.options.map { combination.merging([name: $0]) { $1 } } }
            }
            for arch in ["arm64", "x86_64"] {
                for combination in combinations {
                    do {
                        if let plan = try plan(edition: edition.id, conditions: BuildConditions(arch: arch, macos: 15, choices: combination)) {
                            warnings += Self.warnings(of: plan).map { "edition \(edition.id): \($0)" }
                        }
                    } catch {
                        let chosen = combination.sorted { $0.key < $1.key }.map { ", \($0.key)=\($0.value)" }.joined()
                        problems.append("edition \(edition.id) (\(arch)\(chosen)) doesn't plan: \(error.description)")
                    }
                }
            }
        }
        return (Array(Set(problems)).sorted(), Array(Set(warnings)).sorted())
    }

    /// Whether a plan's stages set cnc-ddraw up (`DO wine.cnc-ddraw`).
    static func setsCncDdrawUp(_ plan: BuildPlan) -> Bool {
        plan.stages.flatMap(\.steps).contains {
            $0.module == ModuleID.wine.rawValue && $0.instruction == "WINETRICKS" && $0.arguments == ["cnc_ddraw"]
        }
    }

    /// What a plan builds with but shouldn't: a cnc-ddraw game whose launch
    /// doesn't say what cnc-ddraw does with the mouse, so its first click is
    /// swallowed unless it's played with the keyboard and says so.
    static func warnings(of plan: BuildPlan) -> [String] {
        guard let launch = plan.launch, setsCncDdrawUp(plan), launch.options["wine.mouse"] == nil else { return [] }
        return ["its launch draws through cnc-ddraw (DO wine.cnc-ddraw) but doesn't say --wine.mouse: grab-early (cnc-ddraw takes "
                + "the mouse at the start, or the game's first click is swallowed) or free (never, for a game played with the keyboard)"]
    }

    /// cnc-ddraw's ddraw.ini section for a launch's program: the name of the
    /// Windows program it starts (or Steam or Big Fish start), less its
    /// extension, as cnc-ddraw names a game's own settings.
    static func cncDdrawSection(of launch: RecordedLaunch) -> String? {
        let candidates = [launch.program, launch.options["steam.exe"], launch.options["big-fish.exe"]].compactMap { $0 }
        guard let program = candidates.first(where: { $0.lowercased().hasSuffix(".exe") }) else { return nil }
        let name = program.split(whereSeparator: { $0 == "/" || $0 == "\\" || $0 == ":" }).last.map(String.init) ?? program
        return String(name.dropLast(4)).lowercased()
    }

    /// The plan for `editionID`, built for `conditions`. Nil for an edition
    /// with no target: its builder builds it, as it did before Wrappfiles.
    /// An input the edition gives that the target never reads is an error,
    /// as it's a typo or something asked for no reason.
    public func plan(edition editionID: String, conditions: BuildConditions) throws(PlanError) -> BuildPlan? {
        guard let edition = bundle.manifest.editions.first(where: { $0.id == editionID }) else {
            throw PlanError(description: "\(bundle.manifest.id) has no edition called \(editionID)")
        }
        guard let target = edition.build?.target else { return nil }
        let recorder = Recorder()
        let plan = try plan(edition: edition, target: target, conditions: conditions, recorder: recorder)
        // cnc-ddraw is for a game that draws with DirectDraw, and such a game
        // needs it: the two are written together.
        if let launch = plan.launch, launch.options["wine.graphics"] != nil {
            let cncDdraw = Self.setsCncDdrawUp(plan)
            if cncDdraw != (launch.options["wine.graphics"] == "direct-draw") {
                throw PlanError(description: cncDdraw
                    ? "\(target) sets cnc-ddraw up, but its launch doesn't draw with DirectDraw (--wine.graphics=direct-draw)"
                    : "\(target)'s launch draws with DirectDraw, but nothing sets cnc-ddraw up (DO wine.cnc-ddraw)")
            }
            // A cnc-ddraw launch that doesn't say --wine.mouse builds (its
            // first click is swallowed): sc lint says so (warnings(of:)).
            if !cncDdraw, launch.options["wine.mouse"] != nil {
                throw PlanError(description: "\(target)'s launch says --wine.mouse, which is for a game cnc-ddraw draws (DO wine.cnc-ddraw)")
            }
        }
        let unused = (edition.build?.inputs ?? []).map(\.id).filter { !recorder.usedInputs.contains($0) }
        if !unused.isEmpty {
            throw PlanError(description: "manifest.yaml's edition \(editionID) gives \(unused.joined(separator: ", ")), "
                + "which \(target) never reads")
        }
        return plan
    }

    /// The plan that builds the stage `target` for `editionID`: the
    /// edition's own target, or an update's (`updates[].build.target`).
    public func plan(edition editionID: String, target: String, conditions: BuildConditions) throws(PlanError) -> BuildPlan {
        guard let edition = bundle.manifest.editions.first(where: { $0.id == editionID }) else {
            throw PlanError(description: "\(bundle.manifest.id) has no edition called \(editionID)")
        }
        return try plan(edition: edition, target: target, conditions: conditions, recorder: Recorder())
    }

    func plan(edition: Manifest.Edition, target: String, conditions: BuildConditions,
              recorder: Recorder) throws(PlanError) -> BuildPlan {
        let context = Context(planner: self, edition: edition, conditions: conditions, recorder: recorder)
        var order: [String] = []
        try context.collect(target.lowercased(), into: &order)
        let globals = try context.globalScope()
        var stages: [PlannedStage] = []
        var modulesByStage: [String: StageModules] = [:]
        var moduleStageNames: [String: String] = [:]
        for name in order {
            guard let stage = wrappfile.stage(named: name) else {
                throw PlanError(description: "the Wrappfile has no stage called \(name)")
            }
            // A module's stage that is a Wrappfile (`FROM wine@10/prefix`) is
            // planned first, once for each version of it, as a stage of its
            // own (`wine/prefix`), after the module stage it's built from, if any.
            try context.planModuleStages(stage.from, into: &stages, known: &modulesByStage, names: &moduleStageNames)
            let planned = try context.plan(stage, globals: globals, inheriting: modulesByStage, moduleStages: moduleStageNames)
            modulesByStage[name] = planned.modules
            stages.append(planned.stage)
        }
        var plan = BuildPlan(edition: edition.id, stages: stages)
        plan.files = recorder.files
        plan.stores = try storeDeclarations()
        plan.signals = recorder.signals
        let recorded = modulesByStage[target.lowercased()] ?? StageModules()
        if var launch = recorded.launch {
            launch.mounts = recorded.mounts
            plan.launch = launch
            // What an install expects to make is what the launch runs, when
            // the launch is in the folder it installs into, so the two can't
            // drift.
            for step in stages.flatMap(\.steps) {
                guard let creates = step.option("creates"), let into = step.option("into"),
                      launch.program.hasPrefix(into + "/"), creates != launch.program else { continue }
                throw PlanError(description: "\(step.origin): --creates=\(creates), but \(target) launches \(launch.program)")
            }
        } else if !recorded.fromInput {
            throw PlanError(description: "manifest.yaml's edition \(edition.id) builds \(target), which reaches no LAUNCH")
        }
        plan.app = recorded.app
        return plan
    }

    /// A module's stage that is a Wrappfile (`stages/prefix`), parsed; nil
    /// for one its Swift provides (`steam/client`) or none.
    func moduleStageFile(_ name: String, of module: ModuleFolder) throws(PlanError) -> Stage? {
        try Self.moduleStageFile(name, of: module)
    }

    static func moduleStageFile(_ name: String, of module: ModuleFolder) throws(PlanError) -> Stage? {
        guard let path = module.manifest.stages?.first(where: { ($0 as NSString).lastPathComponent.lowercased() == name.lowercased() })
        else { return nil }
        guard let text = try? String(contentsOf: module.file(path), encoding: .utf8) else {
            throw PlanError(description: "the \(module.manifest.id) module's \(path) can't be read")
        }
        do {
            guard let stage = try WrappfileParser.parse(text).stage(named: name) else {
                throw PlanError(description: "the \(module.manifest.id) module's \(path) has no stage called \(name)")
            }
            return stage
        } catch let error as WrappfileError {
            throw PlanError(description: "the \(module.manifest.id) module's \(path): \(error)")
        } catch {
            throw PlanError(description: "the \(module.manifest.id) module's \(path): \(error)")
        }
    }

    /// Whether a module's stage is built from an input (`FROM
    /// ${input.previous}`, an update's), and so plans only for an update.
    public static func isBuiltFromInput(_ id: String, _ name: String, modules: [ModuleFolder]) -> Bool {
        guard let module = modules.first(where: { $0.manifest.id == id }),
              let stage = try? Self.moduleStageFile(name, of: module) else { return false }
        if case .input = stage.from { return true }
        return false
    }

    /// What an update runs over an old app of `edition` before the bundle's
    /// own update stages (decision 21 of the builders plan), as a plan of
    /// its own: a module's update stage (`FROM --module=wine update`) when
    /// one applies, else the old app's tree as it is (`FROM
    /// ${input.previous}`); then `USE` of each of `engines`, giving the tree
    /// this Second Chance's; then `then`'s lines (`DO wine.cnc-ddraw`).
    /// `conditions` give `previous`, whose tree is in the runner's inputs,
    /// and `updates`.
    public func updatePlan(moduleStage: (module: String, stage: String)?, engines: [String], then: [String] = [],
                           edition: String, conditions: BuildConditions) throws(PlanError) -> BuildPlan {
        let from = moduleStage.map { "FROM --module=\($0.module) \($0.stage) AS update" } ?? "FROM ${input.previous} AS update"
        let text = ([from] + engines.map { "USE \($0)" } + then).joined(separator: "\n")
        let wrappfile: Wrappfile
        do {
            wrappfile = try WrappfileParser.parse(text)
        } catch {
            throw PlanError(description: "the update as a plan: \(error)")
        }
        return try BuildPlanner(bundle: bundle, wrappfile: wrappfile, modules: Array(modules.values), pathTypes: pathTypes,
                                declarations: declarations, hostPaths: hostPaths)
            .plan(edition: edition, target: "update", conditions: conditions)
    }

    /// The modules of `ids` whose versions are engines a tree is given
    /// (`ENGINE`): Wine, ScummVM, DOSBox.
    public func engineModules(_ ids: [String]) -> [String] {
        ids.filter { modules[$0.lowercased()]?.manifest.versions.contains { $0.package != nil } == true }
    }

    /// A module's stage planned on its own (`wine/prefix`, as Wine's every
    /// prefix is made), at the version `constraint` picks: what the build
    /// makes the prefix with, and its layer is keyed on.
    public static func moduleStage(_ id: String, _ name: String, constraint: String?, modules: [ModuleFolder]) throws -> PlannedStage? {
        try moduleStages(id, name, constraint: constraint, modules: modules).last
    }

    /// A module's stage, after each module stage it's built from, in the
    /// order they're made (`wine/prefix`, then `steam/client`).
    public static func moduleStages(_ id: String, _ name: String, constraint: String?, modules: [ModuleFolder]) throws -> [PlannedStage] {
        guard let module = modules.first(where: { $0.manifest.id == id }) else { return [] }
        let manifest = try Manifest.decode(["format": 1, "id": "module/\(id)", "version": 1, "title": id,
                                            "editions": [["id": "module", "source": "download"]]])
        let planner = BuildPlanner(bundle: ProgramBundle(folder: module.folder, manifest: manifest), wrappfile: Wrappfile(), modules: modules)
        let context = Context(planner: planner, edition: manifest.editions[0], conditions: .thisMac, recorder: Recorder())
        var stages: [PlannedStage] = []
        var known: [String: StageModules] = [:]
        var names: [String: String] = [:]
        try context.planModuleStages(StageSource.module(id: id, constraint: constraint, stage: name), into: &stages, known: &known,
                                     names: &names)
        return stages
    }

    /// A module's function's steps, planned in a stage with nothing but
    /// the module: what a builder with no plan of its own runs (cnc-ddraw
    /// for a Steam or Big Fish DirectDraw game, until their editions have
    /// stages).
    public static func functionSteps(_ id: String, _ function: String, modules: [ModuleFolder]) throws -> [PlannedStep] {
        guard let module = modules.first(where: { $0.manifest.id == id }) else { return [] }
        let manifest = try Manifest.decode(["format": 1, "id": "module/\(id)", "version": 1, "title": id,
                                            "editions": [["id": "module", "source": "download"]]])
        let file = try WrappfileParser.parse("FROM scratch AS only\nUSE \(id)\nDO \(id).\(function)\n")
        let planner = BuildPlanner(bundle: ProgramBundle(folder: module.folder, manifest: manifest), wrappfile: file, modules: modules)
        let context = Context(planner: planner, edition: manifest.editions[0], conditions: .thisMac, recorder: Recorder())
        guard let stage = file.stage(named: "only") else { return [] }
        return try context.plan(stage, globals: try context.globalScope(), inheriting: [:]).stage.steps
    }

    /// The Wrappfile's global `CONST`s as `editionID` has them
    /// (`install-dir`), for its lock.
    public func globalConstants(edition editionID: String) -> [String: String] {
        guard let edition = bundle.manifest.editions.first(where: { $0.id == editionID }),
              let scope = try? Context(planner: self, edition: edition, conditions: .thisMac, recorder: Recorder()).globalScope()
        else { return [:] }
        var values: [String: String] = [:]
        for (name, binding) in scope.frames.first ?? [:] {
            if case .const(let value) = binding, let text = value.text { values[name] = text }
        }
        return values
    }

    /// What planning records as it goes: the edition's inputs read, and the
    /// files steps name.
    final class Recorder: @unchecked Sendable {
        var usedInputs: Set<String> = []
        var files: [String: URL] = [:]
        /// The tables read since the last step was planned, which it's given.
        var tablesRead: [String] = []
        /// The signals the plan's steps name, planned, by full name.
        var signals: [String: PlannedSignal] = [:]
    }

    /// A stage's modules, by the name it knows each by, and the version of
    /// each it has; and what's recorded rather than run, inherited through
    /// `FROM` as the modules are: its launch, the stores it mounts, and `APP`.
    struct StageModules {
        var aliases: [String: String] = [:]
        /// The modules in the order the stage used them, those it was built
        /// from first: of short forms that more than one claims, the last's
        /// wins.
        var order: [String] = []
        var versions: [String: String] = [:]
        var launch: RecordedLaunch?
        var mounts: [RecordedLaunch.Mount] = []
        var app = RecordedApp()
        /// The modules the stage's tree has been set up with (an engine, a
        /// module's `setup:` steps): what `USE` plans no second time.
        var setUp: Set<String> = []
        /// Built from an input's tree (`FROM ${input.previous}`, an update's
        /// old app), whose launch it keeps.
        var fromInput = false
    }

    // MARK: - Working it out

    struct Context {
        let planner: BuildPlanner
        let edition: Manifest.Edition
        let conditions: BuildConditions
        let recorder: Recorder

        /// What a name is bound to in a scope.
        enum Binding {
            /// An `INPUT`: the edition's input, by name, for a global one;
            /// a value for a function's; nil when nothing gives it one.
            case input(WrappValue?, editionInput: String?, secret: Bool)
            case const(WrappValue)
            /// A `VAR`: nil until something sets it.
            case variable(WrappValue?)
        }

        /// What a stage, function or branch knows as it's planned.
        struct Scope {
            var modules = StageModules()
            /// Innermost last: the file's, a stage's or function's, then each
            /// branch's.
            var frames: [[String: Binding]] = [[:]]
            /// In a module's function: the module, `self`.
            var module: ModuleFolder?
            /// In a function, which reads its caller's values only through
            /// its own `INPUT`s, and those declared where it's defined.
            var inFunction = false
            /// The stages planned before this one, with their modules: where
            /// a `COPY --from=<stage>` path is.
            var otherStages: [String: StageModules] = [:]

            func binding(_ name: String) -> Binding? {
                for frame in frames.reversed() {
                    if let found = frame[name] { return found }
                }
                return nil
            }

            mutating func declare(_ name: String, _ binding: Binding) {
                frames[frames.count - 1][name] = binding
            }

            /// Sets the innermost `VAR` called `name`; false when there's none.
            mutating func set(_ name: String, _ value: WrappValue) -> Bool {
                for index in frames.indices.reversed() {
                    if case .variable = frames[index][name] {
                        frames[index][name] = .variable(value)
                        return true
                    }
                    if frames[index][name] != nil { return false }
                }
                return false
            }

            var moduleIDs: [ModuleID] { modules.order.map(ModuleID.init(rawValue:)) }
        }

        /// The file's `INPUT`s, `CONST`s and `VAR`s, in order.
        func globalScope() throws(PlanError) -> Scope {
            var scope = Scope()
            for instruction in planner.wrappfile.globals {
                try declare(instruction, in: &scope, origin: "Wrappfile:\(instruction.line)")
            }
            return scope
        }

        /// The stages `name` needs, dependencies first.
        func collect(_ name: String, into order: inout [String]) throws(PlanError) {
            guard !order.contains(name) else { return }
            guard let stage = planner.wrappfile.stage(named: name) else {
                throw PlanError(description: "the Wrappfile has no stage called \(name)")
            }
            if case .stage(let parent) = stage.from {
                try collect(parent, into: &order)
            }
            for instruction in stage.body.flatMap(\.instructions) where instruction.keyword == "COPY" {
                if let from = instruction.option("from")?.value?.raw, planner.wrappfile.stage(named: from) != nil {
                    try collect(from.lowercased(), into: &order)
                }
            }
            order.append(name)
        }

        /// `inheriting` has the stages planned before it, by name, and
        /// `moduleStages` the names of the module stages among them, by
        /// `moduleStageKey`.
        func plan(_ stage: Stage, globals: Scope, inheriting: [String: StageModules],
                  moduleStages: [String: String] = [:]) throws(PlanError) -> (stage: PlannedStage, modules: StageModules) {
            var scope = globals
            scope.frames.append([:])
            scope.otherStages = inheriting
            var parent: String?
            switch stage.from {
            case .input(let name):
                // The tree an input names, whose launch it keeps (an
                // update's old app): its modules are whichever it `USE`s.
                // A module's stage reads its caller's: its file's INPUTs
                // aren't planned with it.
                if case .input(_, let editionInput, _)? = scope.binding(name) {
                    if let editionInput { recorder.usedInputs.insert(editionInput) }
                } else if conditions.given(name) == nil {
                    throw PlanError(description: "Wrappfile:\(stage.line): FROM ${input.\(name)}, but there's no INPUT \(name)")
                }
                scope.modules.fromInput = true
            case .stage(let name):
                scope.modules = inheriting[name] ?? StageModules()
                parent = name
            case .module(let id, let constraint, _):
                // The module's stage at the version the constraint picks.
                if let name = moduleStageName(stage.from, in: moduleStages), let inherited = inheriting[name] {
                    scope.modules = inherited
                    parent = name
                } else {
                    try addModule(id, constraint: constraint, as: nil, to: &scope, origin: "Wrappfile:\(stage.line)")
                }
            case .scratch: break
            }
            var steps: [PlannedStep] = []
            try expand(stage.body, scope: &scope, origin: "Wrappfile", into: &steps)
            let (run, emits) = PlannedStage.separatingEmits(steps)
            let planned = PlannedStage(name: stage.name ?? "", from: stage.from,
                                       modules: Array(Set(scope.modules.aliases.values)).sorted(), steps: run, emits: emits,
                                       parent: parent)
            return (planned, scope.modules)
        }

        /// The version of a module a stage that has none of it yet takes
        /// for `constraint`: the highest it picks, a preview only when the
        /// constraint names it exactly (`WrappfileChecker.picks`).
        func pickedVersion(_ id: String, constraint: String?) -> String? {
            (planner.modules[id.lowercased()]?.manifest.versions ?? [])
                .filter { WrappfileChecker.picks($0.version, preview: $0.preview == true, for: constraint) }
                .map(\.version)
                .max { WrappfileChecker.compare($0, $1) == .orderedAscending }
        }

        /// What tells a module's stage at one version from the same stage
        /// at another, as `planModuleStages` records its name by.
        func moduleStageKey(_ id: String, _ stage: String, constraint: String?) -> String {
            "\(id.lowercased())/\(stage.lowercased())@\(pickedVersion(id, constraint: constraint) ?? "")"
        }

        /// The planned name of the module stage `from` names, at the
        /// version its constraint picks; nil when it's no module stage, or
        /// one not planned.
        func moduleStageName(_ from: StageSource, in names: [String: String]) -> String? {
            guard case .module(let id, let constraint, let stage) = from else { return nil }
            return names[moduleStageKey(id, stage, constraint: constraint)]
        }

        /// A module's stage, planned with the module as `self` and at the
        /// version the bundle's `FROM` picked, which its own `USE` of the
        /// module takes.
        /// The module stage `from` names, if it's one that is a Wrappfile, and
        /// each it's built from before it, each planned once for each version
        /// of its module the constraints pick: added to `stages` and `known`,
        /// by `<module>/<stage>`, or `<module>/<stage>@<version>` for a
        /// second version of one, and to `names` by `moduleStageKey`.
        func planModuleStages(_ from: StageSource, into stages: inout [PlannedStage],
                              known: inout [String: StageModules], names: inout [String: String]) throws(PlanError) {
            guard case .module(let id, let constraint, let name) = from, let module = planner.modules[id.lowercased()],
                  let found = try planner.moduleStageFile(name, of: module) else { return }
            let key = moduleStageKey(id, name, constraint: constraint)
            guard names[key] == nil else { return }
            try planModuleStages(found.from, into: &stages, known: &known, names: &names)
            // The first version keeps the name a plan with one has, so its
            // layers and everything naming it (`wine/prefix`) are as before.
            let plain = "\(module.manifest.id)/\(name)"
            let stageName = stages.contains { $0.name == plain }
                ? "\(plain)@\(pickedVersion(id, constraint: constraint) ?? "")" : plain
            let planned = try planModuleStage(found, named: stageName, module: module, constraint: constraint, inheriting: known,
                                              parent: moduleStageName(found.from, in: names))
            known[stageName] = planned.modules
            names[key] = stageName
            stages.append(planned.stage)
        }

        func planModuleStage(_ stage: Stage, named name: String, module: ModuleFolder, constraint: String?,
                             inheriting: [String: StageModules] = [:], parent: String? = nil) throws(PlanError) -> (stage: PlannedStage, modules: StageModules) {
            var scope = Scope()
            if let parent, let inherited = inheriting[parent] {
                scope.modules = inherited
            }
            // An update stage, from the old app its caller gives
            // (`FROM ${input.previous}`): there's none on a fresh build.
            if case .input(let input) = stage.from {
                guard conditions.given(input) != nil else {
                    throw PlanError(description: "\(name) is built from ${input.\(input)}, which this build isn't given")
                }
                scope.modules.fromInput = true
            }
            scope.module = module
            try addModule(module.manifest.id, constraint: constraint, as: nil, to: &scope, origin: name)
            var steps: [PlannedStep] = []
            let path = module.manifest.stages?.first { ($0 as NSString).lastPathComponent == stage.name } ?? "stages/\(stage.name ?? "")"
            try expand(stage.body, scope: &scope, origin: "\(module.manifest.id)/\(path)", into: &steps)
            let (run, emits) = PlannedStage.separatingEmits(steps)
            let planned = PlannedStage(name: name, from: stage.from, modules: Array(Set(scope.modules.aliases.values)).sorted(), steps: run,
                                       module: module.manifest.id, emits: emits, parent: parent)
            return (planned, scope.modules)
        }

        func addModule(_ id: String, constraint: String?, as alias: String?, to scope: inout Scope, origin: String) throws(PlanError) {
            let id = id.lowercased()
            let module = planner.modules[id]
            if let had = scope.modules.versions[id], let constraint, !WrappfileChecker.matches(had, constraint) {
                throw PlanError(description: "\(origin): the stage has \(id) \(had) already, which isn't \(constraint)")
            }
            if scope.modules.versions[id] == nil, let picked = pickedVersion(id, constraint: constraint) { scope.modules.versions[id] = picked }
            scope.modules.aliases[(alias ?? WrappfileChecker.ownName(id)).lowercased()] = id
            for dependency in module?.manifest.dependsOn ?? [] {
                let (dependencyID, dependencyConstraint) = WrappfileChecker.splitConstraint(dependency)
                if !scope.modules.aliases.values.contains(dependencyID.lowercased()) {
                    try addModule(dependencyID, constraint: dependencyConstraint, as: nil, to: &scope, origin: origin)
                }
            }
            // Used now: after what it needs, and after any earlier use of it.
            scope.modules.order.removeAll { $0 == id }
            scope.modules.order.append(id)
        }

        func expand(_ body: [Step], scope: inout Scope, origin: String, into steps: inout [PlannedStep]) throws(PlanError) {
            for step in body {
                switch step {
                case .instruction(let instruction):
                    try expand(instruction, scope: &scope, origin: origin, into: &steps)
                case .layer(let inner, _):
                    // A block's steps are one layer: kept after its last,
                    // none after the rest. The outermost block decides.
                    let start = steps.count
                    try expand(inner, scope: &scope, origin: origin, into: &steps)
                    let real = steps.indices.filter { $0 >= start && !(steps[$0].module == nil && steps[$0].instruction == "EMIT") }
                    for index in real {
                        steps[index].inLayerHint = true
                        steps[index].endsLayerHint = index == real.last
                    }
                case .conditional(let branches):
                    for branch in branches {
                        if let condition = branch.condition {
                            guard try holds(condition, scope: scope, origin: Self.locate(origin, line: branch.line)) else { continue }
                        }
                        // A branch is a scope: its declarations are its own, and
                        // a SET of an outer VAR changes it. What it records (a
                        // LAUNCH, a VOLUME) and the modules it uses are the
                        // stage's, as the branch taken decides them.
                        var inner = scope
                        inner.frames.append([:])
                        try expand(branch.steps, scope: &inner, origin: origin, into: &steps)
                        inner.frames.removeLast()
                        scope.frames = inner.frames
                        scope.modules = inner.modules
                        break
                    }
                }
            }
        }

        func expand(_ instruction: Instruction, scope: inout Scope, origin: String,
                    into steps: inout [PlannedStep]) throws(PlanError) {
            let at = Self.locate(origin, line: instruction.line)
            switch instruction.keyword {
            case "INPUT", "CONST", "VAR", "SET":
                try declare(instruction, in: &scope, origin: at)
            case "USE":
                let words = instruction.arguments.map(\.raw)
                let (id, constraint) = WrappfileChecker.splitConstraint(words.first ?? "")
                try addModule(id, constraint: constraint, as: words.count == 3 ? words[2] : nil, to: &scope, origin: at)
                planSetup(in: &scope, origin: at, into: &steps)
            case "DO":
                try expandFunction(instruction, scope: &scope, origin: at, into: &steps)
            case _ where InstructionSpec.recorded.contains(instruction.keyword):
                let before = scope.modules.app
                try record(instruction, scope: &scope, origin: at)
                // A launch whose mouse is free has cnc-ddraw leave it alone,
                // for its exe only: devmode, in the exe's section.
                if instruction.keyword == "LAUNCH", let launch = scope.modules.launch, launch.options["wine.mouse"] == "free" {
                    guard let section = BuildPlanner.cncDdrawSection(of: launch) else {
                        throw PlanError(description: "\(at): --wine.mouse=free needs the launch's Windows program, to set cnc-ddraw's devmode for it")
                    }
                    steps.append(PlannedStep(instruction: "EDIT", module: nil, options: ["ini": ["\(section).devmode=true"]],
                                             arguments: ["wine:C:/windows/syswow64/ddraw.ini"], name: nil, origin: "\(at) (--wine.mouse=free)"))
                }
                // APP is a step too, which writes the tree's Info.plist.
                if instruction.keyword == "APP" {
                    let app = scope.modules.app
                    var options: [String: [String]] = [:]
                    if app.icon != before.icon, let icon = app.icon { options["icon"] = [icon] }
                    if app.name != before.name, let name = app.name { options["name"] = [name] }
                    if app.defaultID != before.defaultID, let id = app.defaultID { options["default-id"] = [id] }
                    steps.append(PlannedStep(instruction: "APP", module: nil, options: options, arguments: [], name: nil, origin: at))
                }
            default:
                let module = instruction.moduleAlias.map { scope.modules.aliases[$0] ?? $0 }
                let spec = spec(of: instruction, module: module)
                let stageModules = scope.moduleIDs
                var options: [String: [String]] = [:]
                for option in instruction.options {
                    if InstructionSpec.signalOptions.contains(option.name) || (module == nil && instruction.keyword == "EMIT" && option.name == "on") {
                        let written = try option.value.map { word throws(PlanError) in try substitute(word, in: scope, origin: at, as: .text) } ?? ""
                        options[option.name, default: []].append(try plannedSignal(written, scope: scope, origin: at).name)
                        continue
                    }
                    var role = spec?.role(ofOption: option.name) ?? .text
                    if instruction.keyword == "COPY", option.name == "from" { role = .input }
                    var value = try option.value.map { word throws(PlanError) in
                        try substitute(word, in: scope, origin: at, as: role)
                    } ?? ""
                    if option.name == "mount" {
                        value = try plannedMount(value, scope: scope, modules: stageModules, origin: at)
                    } else if role != .input {
                        value = try fullForm(value, role: role, scope: scope, modules: stageModules, origin: at)
                    }
                    options[moduleOptionName(option.name, scope: scope), default: []].append(value)
                }
                // Its module's default signals, for those it names none of.
                if let module, let spec {
                    for (option, signal) in spec.defaultSignals.sorted(by: { $0.key < $1.key }) where options[option] == nil {
                        var ownScope = scope
                        ownScope.module = planner.modules[module]
                        options[option] = [try plannedSignal(signal, scope: ownScope, origin: at).name]
                    }
                }
                var arguments: [String] = []
                // An EMIT --on's string is filled in as its signal fires.
                let listening = module == nil && instruction.keyword == "EMIT" ? options["on"]?.first : nil
                for (index, word) in instruction.arguments.enumerated() {
                    let role = spec?.role(ofArgument: index) ?? .text
                    let value = try substitute(word, in: scope, origin: at, as: role, runTime: listening != nil)
                    if let listening, let signal = recorder.signals[listening] {
                        try checkSignalFields(value, of: signal, origin: at)
                    }
                    if role == .copySource, instruction.option("from") == nil {
                        // Without --from, a file of the bundle's or a module's.
                        arguments.append(try fileFullForm(value, scope: scope, origin: at))
                        continue
                    }
                    if role == .copySource {
                        // A path in the stage copied from is that stage's; one in an input is the input's.
                        guard let from = instruction.option("from")?.value?.raw.lowercased(),
                              let copied = scope.otherStages[from] else {
                            arguments.append(value)
                            continue
                        }
                        let modules = copied.order.map(ModuleID.init(rawValue:))
                        arguments.append(try fullForm(value, role: .location, scope: scope, modules: modules, origin: at))
                        continue
                    }
                    arguments.append(role == .input ? value : try fullForm(value, role: role, scope: scope, modules: stageModules, origin: at))
                }
                if module == nil, instruction.keyword == "RUN" {
                    if let program = arguments.first, planner.pathTypes.split(program) == nil, let text = instruction.shellText {
                        // No module's program type takes it: a shell command,
                        // given as written, run on the Mac in a sandbox.
                        if let option = options.keys.sorted().first(where: { $0.contains(".") }) {
                            throw PlanError(description: "\(at): --\(option) is for a program a module runs, and \(program) is "
                                            + "a shell command's (no module of the stage runs it)")
                        }
                        // A command is logged and keyed: a secret reaches one only through --env.
                        for expression in text.substitutions {
                            if let reference = try? Reference.parse(expression), reference.root == "input",
                               let name = reference.plainPath.first, case .input(_, _, true)? = scope.binding(name) {
                                throw PlanError(description: "\(at): ${\(expression)} is a secret, which reaches a shell command "
                                                + "only through --env NAME=${\(expression)}, never its text")
                            }
                        }
                        options["shell"] = [""]
                        arguments = [try substitute(text, in: scope, origin: at, as: .text, runTime: false)]
                    } else {
                        try checkScreenOptions(options.compactMapValues(\.first), origin: at)
                    }
                }
                var step = PlannedStep(instruction: instruction.name, module: module, options: options,
                                       arguments: arguments, name: options["name"]?.first, origin: at)
                step.tables = recorder.tablesRead
                recorder.tablesRead = []
                steps.append(step)
            }
        }

        /// The setup of each module the stage has but its tree hasn't been
        /// set up with, dependencies first: its engine, as a core `ENGINE`
        /// step, then the instructions its `build:` lists under `setup:`
        /// (decision 2 of the builders plan).
        func setupSteps(in scope: inout Scope, origin: String) -> [PlannedStep] {
            let ids = Set(scope.modules.aliases.values).subtracting(scope.modules.setUp)
            var ordered: [String] = []
            func visit(_ id: String) {
                guard ids.contains(id), !ordered.contains(id) else { return }
                for dependency in planner.modules[id]?.manifest.dependsOn ?? [] {
                    visit(WrappfileChecker.splitConstraint(dependency).0.lowercased())
                }
                ordered.append(id)
            }
            ids.sorted().forEach(visit)
            var steps: [PlannedStep] = []
            for id in ordered {
                scope.modules.setUp.insert(id)
                guard let module = planner.modules[id] else { continue }
                if module.manifest.versions.contains(where: { $0.package != nil }), let version = scope.modules.versions[id] {
                    steps.append(PlannedStep(instruction: "ENGINE", module: nil, options: [:], arguments: ["\(id)@\(version)"], name: nil,
                                             origin: origin, setup: true))
                }
                let declared = planner.declarations(module)
                for name in scope.modules.fromInput ? declared.updateSetup : declared.setup {
                    steps.append(PlannedStep(instruction: name, module: id, options: [:], arguments: [], name: nil, origin: origin, setup: true))
                }
            }
            return steps
        }

        func planSetup(in scope: inout Scope, origin: String, into steps: inout [PlannedStep]) {
            steps += setupSteps(in: &scope, origin: origin)
        }

        /// `INPUT`, `CONST`, `VAR` or `SET`, in `scope`.
        func declare(_ instruction: Instruction, in scope: inout Scope, origin: String) throws(PlanError) {
            guard let declaration = Declaration(instruction) else { return }
            let name = declaration.name
            switch declaration.kind {
            case .input:
                let secret = instruction.option("secret") != nil
                let fallback = try declaration.value.map { word throws(PlanError) in try evaluate(word, in: scope, origin: origin) }
                if scope.inFunction {
                    // Given by DO (bound before the body runs), or else read
                    // from the caller by name, or else the default.
                    if case .input(let given?, let editionInput, _) = scope.binding(name) {
                        scope.declare(name, .input(given, editionInput: editionInput, secret: secret))
                    } else {
                        scope.declare(name, .input(fallback, editionInput: nil, secret: secret))
                    }
                } else if let input = edition.input(name) {
                    let value: WrappValue
                    if input.type == .choice {
                        value = .text(conditions.choices[name] ?? input.default ?? "")
                    } else {
                        value = .object(input.fields.mapValues(WrappValue.text))
                    }
                    scope.declare(name, .input(value, editionInput: name, secret: secret))
                } else if let given = conditions.choices[name] {
                    scope.declare(name, .input(.text(given), editionInput: nil, secret: secret))
                } else if let given = conditions.given(name) {
                    scope.declare(name, .input(given, editionInput: nil, secret: secret))
                } else {
                    scope.declare(name, .input(fallback, editionInput: nil, secret: secret))
                }
            case .const:
                guard let word = declaration.value else { return }
                scope.declare(name, .const(try evaluate(word, in: scope, origin: origin)))
            case .variable:
                scope.declare(name, .variable(try declaration.value.map { word throws(PlanError) in
                    try evaluate(word, in: scope, origin: origin)
                }))
            case .set:
                guard let word = declaration.value else { return }
                let value = try evaluate(word, in: scope, origin: origin)
                if !scope.set(name, value) {
                    throw PlanError(description: "\(origin): SET \(name), but there's no VAR called that")
                }
            }
        }

        func expandFunction(_ instruction: Instruction, scope: inout Scope, origin: String,
                            into steps: inout [PlannedStep]) throws(PlanError) {
            guard let name = instruction.arguments.first?.raw.lowercased() else { return }
            var inner = Scope(modules: scope.modules, frames: [[:]], module: nil, inFunction: true, otherStages: scope.otherStages)
            let function: WrappfileFunction
            let source: String
            if let dot = name.firstIndex(of: ".") {
                let alias = String(name[..<dot])
                let functionName = String(name[name.index(after: dot)...])
                let module: ModuleFolder?
                if alias == "self" {
                    module = scope.module
                } else if alias == "module" {
                    module = nil
                } else {
                    module = scope.modules.aliases[alias].flatMap { planner.modules[$0] }
                }
                guard let module, let path = module.manifest.functions?.first(where: {
                          ($0 as NSString).lastPathComponent.lowercased() == functionName
                      }),
                      let text = try? String(contentsOf: module.file(path), encoding: .utf8),
                      let file = try? WrappfileParser.parse(text), let found = file.function(named: functionName) else {
                    throw PlanError(description: "\(origin): no function \(name)")
                }
                function = found
                source = "\(module.manifest.id)/\(path)"
                inner.module = module
            } else {
                guard let found = planner.wrappfile.function(named: name) else {
                    throw PlanError(description: "\(origin): no function \(name)")
                }
                function = found
                source = "Wrappfile"
                inner.module = scope.module
                // A function sees what's declared where it's defined: a
                // bundle's, the file's globals, the first of any scope's
                // frames. A module's sees its own file's, which declares none.
                inner.frames = [scope.frames.first ?? [:], [:]]
            }
            // Its INPUTs: the DO's options; its own default otherwise. Never
            // a caller's value that happens to have the same name.
            for parameter in function.parameters {
                if let option = instruction.option(parameter.name) {
                    let value = try option.value.map { word throws(PlanError) in try evaluate(word, in: scope, origin: origin) } ?? .text("")
                    var editionInput: String?
                    if let reference = option.value?.lone, reference.root == "input", reference.segments.count == 2,
                       case .input(_, let fromEdition, _) = scope.binding(reference.plainPath.first ?? "") {
                        editionInput = fromEdition
                    }
                    inner.declare(parameter.name, .input(value, editionInput: editionInput, secret: false))
                }
            }
            for option in instruction.options where option.name != "name" && !function.parameters.contains(where: { $0.name == option.name }) {
                throw PlanError(description: "\(origin): DO \(name) takes no --\(option.name)")
            }
            try expand(function.body, scope: &inner, origin: "\(source) from \(origin)", into: &steps)
            // What a function records (its LAUNCH and its mounts, APP) and the
            // modules it USEs are the calling stage's, as if written there.
            scope.modules = inner.modules
        }

        /// `LAUNCH` or `APP`: recorded with the stage, in full form, rather
        /// than run. The last `LAUNCH` with a program a stage reaches wins,
        /// fallback and all; its store mounts build up, and one with
        /// `remove` takes the store's off.
        func record(_ instruction: Instruction, scope: inout Scope, origin: String) throws(PlanError) {
            guard let spec = InstructionSpec.core[instruction.keyword] else { return }
            let modules = scope.moduleIDs
            var options: [String: String] = [:]
            var environment: [String: String] = [:]
            var mounts: [String] = []
            for option in instruction.options {
                if option.name == "mount" {
                    if let word = option.value { mounts.append(try substitute(word, in: scope, origin: origin, as: .text)) }
                    continue
                }
                let key = moduleOptionName(option.name, scope: scope)
                let role = moduleOptionRole(key, of: instruction.keyword) ?? spec.role(ofOption: option.name)
                let text = try option.value.map { word throws(PlanError) in try substitute(word, in: scope, origin: origin, as: role) } ?? ""
                if text.contains("${input.") {
                    throw PlanError(description: "\(origin): a secret can't be recorded in the app: \(option.name)")
                }
                if option.name == "env" {
                    let pair = text.split(separator: "=", maxSplits: 1)
                    environment[String(pair[0])] = pair.count > 1 ? String(pair[1]) : ""
                } else {
                    options[key] = try fullForm(text, role: role, scope: scope, modules: modules, origin: origin)
                }
            }
            var arguments: [String] = []
            for (index, word) in instruction.arguments.enumerated() {
                let role = spec.role(ofArgument: index)
                let text = try substitute(word, in: scope, origin: origin, as: role)
                arguments.append(try fullForm(text, role: role, scope: scope, modules: modules, origin: origin))
            }
            switch instruction.keyword {
            case "LAUNCH":
                for mount in mounts { try recordMount(mount, scope: &scope, modules: modules, origin: origin) }
                guard let program = arguments.first else {
                    guard !mounts.isEmpty else { throw PlanError(description: "\(origin): LAUNCH names its program, or the stores it mounts") }
                    return
                }
                let fallback = options.removeValue(forKey: "fallback")
                if let mouse = options["wine.mouse"], !["grab-early", "free"].contains(mouse) {
                    throw PlanError(description: "\(origin): --wine.mouse=\(mouse): it's grab-early (cnc-ddraw takes the mouse at the start, so the "
                                    + "first click counts) or free (it never takes it, for a game played with the keyboard)")
                }
                if let window = options["wine.window"], !["fullscreen", "windowed"].contains(window) {
                    throw PlanError(description: "\(origin): --wine.window=\(window): it's fullscreen or windowed, or left out for what the program asks for")
                }
                if let resize = options["wine.resize"], resize != "scale" {
                    throw PlanError(description: "\(origin): --wine.resize=\(resize): it's scale (a window the program won't let be resized "
                                    + "can be, its picture scaled), or left out for what the program allows")
                }
                if let focus = options["wine.focus"], focus != "keep" {
                    throw PlanError(description: "\(origin): --wine.focus=\(focus): it's keep (the program isn't told it lost focus "
                                    + "when the person switches to another app), or left out for told as ever")
                }
                if let host = options["wine.window-host"], host != "off" {
                    throw PlanError(description: "\(origin): --wine.window-host=\(host): it's off (the program's windows stay Wine's own), "
                                    + "or left out for the wrapp's own whenever its Wine can")
                }
                try checkScreenOptions(options, origin: origin)
                if options["wine.quit-confirm-key"] != nil, options["wine.quit-key"] == nil {
                    throw PlanError(description: "\(origin): --wine.quit-confirm-key is pressed on a second Quit after --wine.quit-key's: name the quit key too")
                }
                for option in ["wine.quit-key", "wine.quit-confirm-key", "wine.close-key"] {
                    guard let keys = options[option] else { continue }
                    let sequence: KeySequence
                    do {
                        sequence = try KeySequence(parsing: keys)
                    } catch {
                        throw PlanError(description: "\(origin): --\(option)=\(keys): \(error) (docs/wrappfile.md#key-sequences)")
                    }
                    // Only a Direct3D game's frames are counted (FrameClock).
                    if sequence.holdsForFrames, options["wine.graphics"] != "direct-3d" {
                        throw PlanError(description: "\(origin): --\(option)=\(keys): a key is held for frames only in a program "
                                        + "drawing with Direct3D, whose frames are counted: say --wine.graphics=direct-3d, "
                                        + "or hold it for a time (docs/wrappfile.md#key-sequences)")
                    }
                }
                if let setting = options[FullscreenSetting.option] {
                    do {
                        _ = try FullscreenSetting(parsing: setting)
                    } catch {
                        throw PlanError(description: "\(origin): --wine.fullscreen-setting=\(setting): \(error)")
                    }
                }
                // What starts it: the module whose path type its program is
                // (by now in full form); none, the core's, for a bare one.
                let launch = RecordedLaunch(program: program, arguments: Array(arguments.dropFirst()), environment: environment,
                                            options: options, fallback: fallback, format: RecordedLaunch.currentFormat,
                                            module: planner.pathTypes.split(program)?.type.module)
                try checkLaunch(launch, origin: origin)
                scope.modules.launch = launch
            default:
                if let icon = options["icon"] { scope.modules.app.icon = icon }
                if let name = options["name"] { scope.modules.app.name = name }
                if let id = options["default-id"] { scope.modules.app.defaultID = id }
            }
        }

        /// The signal `written` names, planned for the stage `scope` is in: a
        /// Wrappfile's by its name, a module's as `<module>.<signal>`, and in a
        /// module's own files `self.<signal>` or its name alone.
        func plannedSignal(_ written: String, scope: Scope, origin: String) throws(PlanError) -> PlannedSignal {
            let name = written.lowercased()
            let found: (signal: WrappfileSignal, module: ModuleFolder?)?
            var full = name
            if let dot = name.firstIndex(of: ".") {
                let prefix = String(name[..<dot]), rest = String(name[name.index(after: dot)...])
                let module = prefix == "self" ? scope.module : planner.modules[scope.modules.aliases[prefix] ?? prefix]
                full = module.map { "\($0.manifest.id).\(rest)" } ?? name
                found = module.flatMap { module in module.signals.first { $0.name == rest }.map { ($0, module) } }
            } else if let module = scope.module {
                full = "\(module.manifest.id).\(name)"
                found = module.signals.first { $0.name == name }.map { ($0, module) }
            } else {
                found = planner.wrappfile.signals.first { $0.name == name }.map { ($0, nil) }
            }
            guard let found else {
                throw PlanError(description: "\(origin): there's no signal called \(written) (SIGNAL <name> … END)")
            }
            if let planned = recorder.signals[full] { return planned }
            var watchScope = scope
            watchScope.module = found.module ?? scope.module
            var watches: [PlannedWatch] = []
            for watch in found.signal.watches {
                watches.append(try plannedWatch(watch, scope: watchScope,
                                                origin: Self.locate(found.module.map { "\($0.manifest.id)/signals" } ?? "Wrappfile", line: watch.line)))
            }
            let planned = PlannedSignal(name: full, combine: found.signal.combine == .any ? .any : .all, watches: watches)
            // `--all` fires with every watch's fields together, so no two may
            // give one; `--any`, with the one that fired's.
            var seen: Set<String> = []
            for field in watches.flatMap(\.fields) where planned.combine == .all && !seen.insert(field).inserted {
                throw PlanError(description: "\(origin): SIGNAL \(written)'s watches give \(field) twice")
            }
            recorder.signals[full] = planned
            return planned
        }

        /// One `WATCH`: one kind, with a line's text or pattern where it reads
        /// lines; its paths in full form for the stage, `${program.…}` left.
        func plannedWatch(_ watch: Instruction, scope: Scope, origin: String) throws(PlanError) -> PlannedWatch {
            func text(_ name: String) throws(PlanError) -> String? {
                try watch.option(name)?.value.map { word throws(PlanError) in try substitute(word, in: scope, origin: origin, as: .text, runTime: true) }
            }
            func path(_ name: String) throws(PlanError) -> String {
                guard let value = try text(name), !value.isEmpty else { throw PlanError(description: "\(origin): WATCH --\(name) names a path") }
                return value.hasPrefix("${") ? value : try fullForm(value, role: .location, scope: scope, modules: scope.moduleIDs, origin: origin)
            }
            func pattern() throws(PlanError) -> LinePattern {
                if let contains = try text("contains") { return .contains(contains) }
                if let matches = try text("matches") {
                    do { _ = try NSRegularExpression(pattern: matches) } catch {
                        throw PlanError(description: "\(origin): WATCH --matches=\(matches) isn't a regex")
                    }
                    return .matches(matches)
                }
                throw PlanError(description: "\(origin): WATCH says what a line has: --contains=\"…\" or --matches=\"…\"")
            }
            let kinds = watch.options.map(\.name).filter { !["contains", "matches"].contains($0) }
            guard kinds.count == 1, let kind = kinds.first, watch.arguments.isEmpty else {
                throw PlanError(description: "\(origin): a WATCH is one kind: --log, --file, --process, --process-has-window, --output, --exits, "
                    + "--grows or a module's")
            }
            switch kind {
            case "log": return .log(path: try path("log"), pattern: try pattern())
            case "output": return .output(pattern: try pattern())
            case "file": return .file(path: try path("file"))
            case "grows": return .grows(path: try path("grows"))
            case "process":
                guard let name = try text("process"), !name.isEmpty else { throw PlanError(description: "\(origin): WATCH --process names one") }
                return .process(name: name)
            case "process-has-window": return .processHasWindow(name: try text("process-has-window").flatMap { $0.isEmpty ? nil : $0 })
            case "exits":
                let code = try text("exits")
                guard code.map({ $0.isEmpty || Int32($0) != nil }) ?? true else {
                    throw PlanError(description: "\(origin): WATCH --exits takes a code, a number")
                }
                return .exits(code: code.flatMap { Int32($0) })
            default:
                guard let dot = kind.firstIndex(of: ".") else {
                    throw PlanError(description: "\(origin): WATCH --\(kind) isn't a watch")
                }
                let alias = String(kind[..<dot]), name = String(kind[kind.index(after: dot)...])
                let id = alias == "self" ? scope.module?.manifest.id ?? alias : scope.modules.aliases[alias] ?? alias
                guard let module = planner.modules[id], planner.declarations(module).watches.contains(name) else {
                    throw PlanError(description: "\(origin): WATCH --\(kind): the \(id) module has no watch \(name)")
                }
                return .module(id: id, watch: name, value: try text(kind).flatMap { $0.isEmpty ? nil : $0 })
            }
        }

        /// Each `${signal.<field>}` in an `EMIT --on`'s string is a field its
        /// signal gives.
        func checkSignalFields(_ text: String, of signal: PlannedSignal, origin: String) throws(PlanError) {
            guard let regex = try? NSRegularExpression(pattern: #"\$\{signal\.([A-Za-z0-9_-]+)\}"#) else { return }
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let field = String(text[range])
                guard signal.fields.contains(field) else {
                    throw PlanError(description: "\(origin): ${signal.\(field)}, but \(signal.name) gives no \(field)"
                        + (signal.fields.isEmpty ? "" : " (it gives \(signal.fields.sorted().joined(separator: ", ")))"))
                }
            }
        }

        /// One of `LAUNCH`'s `--mount=`s: a store, where the program sees it,
        /// added to the stage's; or with `remove`, the store's taken off.
        func recordMount(_ value: String, scope: inout Scope, modules: [ModuleID], origin: String) throws(PlanError) {
            let fields = PlannedStep.fields(ofMount: try plannedMount(value, scope: scope, modules: modules, origin: origin))
            guard fields["type"] == "store", let store = fields["source"] else {
                throw PlanError(description: "\(origin): a launch mounts stores: --mount=type=store,source=<store>,target=<path>")
            }
            if fields["remove"] != nil {
                guard scope.modules.mounts.contains(where: { $0.store == store }) else {
                    throw PlanError(description: "\(origin): the launch doesn't mount \(store) to remove it")
                }
                scope.modules.mounts.removeAll { $0.store == store }
                return
            }
            guard let target = fields["target"] else {
                throw PlanError(description: "\(origin): a launch's mount names its target: --mount=type=store,source=\(store),target=<path>")
            }
            if let files = fields["files"] {
                // The files beside a program: the app's own kept store, as
                // the app finds it with no Wrappfile, in a folder of the tree.
                guard !FilesMount.patterns(files).isEmpty else {
                    throw PlanError(description: "\(origin): files= lists the names that are the store's: files=\"LaserTank.ini;*.hs\"")
                }
                let declared = try planner.storeDeclarations().stores[store]
                guard let declared, declared.scope == .app, declared.retention == .keep, declared.owner == "app" else {
                    throw PlanError(description: "\(origin): a files= mount's store is one of the app's own, kept: STORE <name> in the Wrappfile")
                }
                guard target.hasSuffix("/") else {
                    throw PlanError(description: "\(origin): a files= mount's target is the folder the files are in, ending in /: target=\(target)/")
                }
            }
            var options = fields
            for key in ["type", "source", "target", "files"] { options.removeValue(forKey: key) }
            // Its modules' fields (dosbox.overlay) alone.
            for key in options.keys.sorted() where !key.contains(".") {
                throw PlanError(description: "\(origin): a launch's store mount takes no \(key)")
            }
            if let files = fields["files"] { options["files"] = files }
            let mount = RecordedLaunch.Mount(store: store, target: target, options: options)
            scope.modules.mounts.removeAll { $0.store == store && $0.target == target }
            scope.modules.mounts.append(mount)
        }

        /// What a launch must say for the module that starts it.
        /// The screen a `LAUNCH` or a `RUN` asks Wine to show its program:
        /// `--wine.display-mode` a size, with a depth Wine emulates when it
        /// names one.
        func checkScreenOptions(_ options: [String: String], origin: String) throws(PlanError) {
            if let mode = options["wine.display-mode"], RecordedLaunch.DisplayMode(parsing: mode) == nil {
                let sizes = RecordedLaunch.DisplayMode.sizes
                let depths = RecordedLaunch.DisplayMode.depths.map(String.init).joined(separator: ", ")
                throw PlanError(description: "\(origin): --wine.display-mode=\(mode): it's a width and height, each "
                                + "\(sizes.lowerBound) to \(sizes.upperBound), and optionally a colour depth (\(depths)): 800x600 or 800x600x8")
            }
            if let picture = options["wine.picture"], RecordedLaunch(program: "", options: ["wine.picture": picture]).picture == nil {
                let sizes = RecordedLaunch.DisplayMode.sizes
                throw PlanError(description: "\(origin): --wine.picture=\(picture): it's the picture's width and height, each "
                                + "\(sizes.lowerBound) to \(sizes.upperBound): 800x600")
            }
        }

        func checkLaunch(_ launch: RecordedLaunch, origin: String) throws(PlanError) {
            func checkGraphics(_ what: String) throws(PlanError) {
                let graphics = launch.options["wine.graphics"]
                guard let graphics, ["direct-draw", "direct-3d", "unknown"].contains(graphics) else {
                    throw PlanError(description: "\(origin): \(what) says what it draws with: --wine.graphics=direct-draw, direct-3d or unknown")
                }
            }
            switch launch.launcher() {
            case .wine?:
                try checkGraphics("a Wine launch")
                // The app starts a Wine program from its folder on C: (a
                // folder another drive letter is can be named through C:).
                guard launch.program.uppercased().hasPrefix("WINE:C:") else {
                    throw PlanError(description: "\(origin): a Wine launch starts a program on C:, not \(launch.program.dropFirst(5))")
                }
                if launch.clearedAtLaunch == nil {
                    throw PlanError(description: "\(origin): --wine.clear names files or folders on C:, split by ;, "
                                    + "with no . or .. in them: C:/users/crossover/AppData/Local/Temp/wmLaunch.tmp")
                }
            case .steam?, .bigFish?:
                // Steam, or Big Fish's DRM, starts a Windows game in the app's
                // Wine, so the launch says what it draws with too, and the
                // program that's started.
                let module = launch.launcher()?.rawValue ?? ""
                let what = module == "steam" ? "a Steam launch" : "a Big Fish launch"
                try checkGraphics(what)
                guard launch.options["\(module).exe"]?.hasPrefix("wine:") == true else {
                    throw PlanError(description: "\(origin): \(what) names the program it starts: --\(module).exe=<its path in Wine>")
                }
                guard launch.arguments.isEmpty else {
                    throw PlanError(description: "\(origin): \(what) takes no arguments")
                }
            case .scummvm?:
                guard !launch.arguments.isEmpty else {
                    throw PlanError(description: "\(origin): a ScummVM launch names its game: LAUNCH <folder> <game id>")
                }
            case nil:
                // The core starts a program the app carries: a file in it.
                guard launch.program.hasPrefix("/"), !launch.program.hasSuffix("/") else {
                    throw PlanError(description: "\(origin): LAUNCH \(launch.program): no module of the stage starts it; "
                        + "a program the app starts itself is a file in it, /MacOS/<name>")
                }
            default:
                break
            }
        }

        /// `origin` with `line` after its file: `nancy-drew/functions/patch:30
        /// from Wrappfile:16`.
        static func locate(_ origin: String, line: Int) -> String {
            guard let from = origin.range(of: " from ") else { return "\(origin):\(line)" }
            return "\(origin[..<from.lowerBound]):\(line)\(origin[from.lowerBound...])"
        }

        // MARK: - Paths and modules' additions

        /// The spec of `instruction`, a core one or `module`'s.
        func spec(of instruction: Instruction, module: String?) -> InstructionSpec? {
            guard let module else { return InstructionSpec.core[instruction.keyword] }
            return planner.modules[module].map(planner.declarations)?.instruction(instruction.name)
        }

        /// What a module's option on a core instruction is (`steam.exe`, a
        /// location); nil for a core option, or a module's that is text.
        func moduleOptionRole(_ key: String, of keyword: String) -> InstructionSpec.Role? {
            guard let dot = key.firstIndex(of: ".") else { return nil }
            let module = planner.modules[String(key[..<dot])]
            return module.map(planner.declarations)?.coreOptionRoles[keyword]?[String(key[key.index(after: dot)...])]
        }

        /// `--<alias>.<option>` keyed by the module's id: `--w.drive` after
        /// `USE wine AS w` is `wine.drive`, so nothing after planning sees an
        /// alias.
        func moduleOptionName(_ name: String, scope: Scope) -> String {
            guard let dot = name.firstIndex(of: ".") else { return name }
            let alias = name[..<dot].lowercased()
            return "\(scope.modules.aliases[alias] ?? alias).\(name[name.index(after: dot)...])"
        }

        /// A `--mount=` value with its fields' aliases made ids and its
        /// paths and files in full form, and a store's source its full name.
        func plannedMount(_ value: String, scope: Scope, modules: [ModuleID], origin: String) throws(PlanError) -> String {
            var fields: [String] = []
            let isStore = PlannedStep.fields(ofMount: value)["type"] == "store"
            for part in value.split(separator: ",", omittingEmptySubsequences: false) {
                let pair = part.split(separator: "=", maxSplits: 1)
                let key = moduleOptionName(String(pair[0]), scope: scope)
                guard pair.count > 1 else {
                    fields.append(key)
                    continue
                }
                var text = String(pair[1])
                if isStore, key == "source" {
                    text = try storeName(text, scope: scope, origin: origin)
                } else if let role = InstructionSpec.mountFieldRoles[key] {
                    text = try fullForm(text, role: role, scope: scope, modules: modules, origin: origin)
                }
                fields.append("\(key)=\(text)")
            }
            return fields.joined(separator: ",")
        }

        /// A store's full name, as the file `scope` is in names it: the
        /// Wrappfile by a short name it declares, a module by its own short
        /// names; either by a full name.
        func storeName(_ name: String, scope: Scope, origin: String) throws(PlanError) -> String {
            let stores = try planner.storeDeclarations()
            guard let full = stores.resolve(name, module: scope.module?.manifest.id) else {
                throw PlanError(description: "\(origin): there's no store called \(name) (a store is declared with STORE <name>)")
            }
            return full
        }

        /// `path` in its full form (`C:/x` as `wine:C:/x`, `assets/disc.iss`
        /// as `bundle:assets/disc.iss`), for the stage's `modules`: what `sc
        /// bundle plan`, layer keys and builders see, so each says which type
        /// took a path. The stage-dependent checks the checker can't make in a
        /// function's body are made here.
        func fullForm(_ path: String, role: InstructionSpec.Role, scope: Scope, modules: [ModuleID],
                      origin: String) throws(PlanError) -> String {
            let pathRole: PathType.Role
            switch role {
            case .location, .copySource: pathRole = .location
            case .program: pathRole = .program
            case .file: return try fileFullForm(path, scope: scope, origin: origin)
            case .input, .text: return path
            case .store: return try storeName(path, scope: scope, origin: origin)
            }
            if let (type, _) = planner.pathTypes.split(path) {
                guard type.roles.contains(pathRole) else {
                    throw PlanError(description: "\(origin): \(path): a \(type.name): path isn't a \(pathRole.rawValue)")
                }
                guard modules.contains(type.module) else {
                    throw PlanError(description: "\(origin): \(path): \(type.name): paths are \(type.module)'s, which the stage doesn't have")
                }
                return path
            }
            if let problem = WrappfileChecker.shortFormProblem(path, as: pathRole, modules: modules, types: planner.pathTypes) {
                throw PlanError(description: "\(origin): \(path): \(problem)")
            }
            // The type of the module the stage used last that claims it; a
            // bare `/…`, or what no module claims, stays as it is: the core's.
            return planner.pathTypes.claiming(path, as: pathRole, among: modules)?.fullForm(path) ?? path
        }

        /// A file the build reads, in full form: a relative path is the
        /// bundle's, or in a module's function the module's; `module:<id>:/…`
        /// is another module's. Recorded with where it is, and refused when
        /// it isn't there (but for one a module's Swift provides).
        func fileFullForm(_ path: String, scope: Scope, origin: String) throws(PlanError) -> String {
            let fullForm: String
            let location: URL?
            if path.hasPrefix("bundle:") || path.hasPrefix("module:") || path.hasPrefix("/") {
                fullForm = path
            } else if let module = scope.module {
                fullForm = "module:\(module.manifest.id):/\(path)"
            } else {
                fullForm = "bundle:\(path)"
            }
            if fullForm.hasPrefix("bundle:") {
                let relative = String(fullForm.dropFirst("bundle:".count))
                guard planner.hostPaths.allows(relative) else {
                    throw PlanError(description: "\(origin): \(fullForm): the build may not read it. "
                        + HostPaths.howToAllow(relative, of: "the bundle's manifest"))
                }
                location = planner.bundle.folder.appendingPathComponent(relative)
            } else if fullForm.hasPrefix("module:") {
                // `module:<id>:/<path>`: a namespaced id's `/` can't be
                // mistaken for the path's.
                let rest = fullForm.dropFirst("module:".count)
                guard let separator = rest.range(of: ":/") else {
                    throw PlanError(description: "\(origin): \(fullForm): a module's file is written module:<id>:/<path> now")
                }
                let id = String(rest[..<separator.lowerBound]).lowercased()
                let file = String(rest[separator.upperBound...])
                guard let module = planner.modules[id] else {
                    throw PlanError(description: "\(origin): \(fullForm): there's no \(id) module")
                }
                if planner.declarations(module).providedFiles.contains(file) { return fullForm }
                guard HostPaths(allowed: module.manifest.allowPaths ?? []).allows(file) else {
                    throw PlanError(description: "\(origin): \(fullForm): the build may not read it. "
                        + HostPaths.howToAllow(file, of: "the \(id) module's module.yaml"))
                }
                location = module.file(file)
            } else {
                return path
            }
            if let location {
                guard FileManager.default.fileExists(atPath: location.path) else {
                    throw PlanError(description: "\(origin): \(fullForm): there's no such file")
                }
                recorder.files[fullForm] = location
            }
            return fullForm
        }

        // MARK: - Values

        func holds(_ condition: Condition, scope: Scope, origin: String) throws(PlanError) -> Bool {
            if condition.comparison == .has {
                let right = try substitute(condition.right, in: scope, origin: origin, as: .text)
                guard case .list(let items) = try evaluate(condition.left, in: scope, origin: origin) else {
                    throw PlanError(description: "\(origin): has is true of a list holding the text on its right; \(condition.left.raw) isn't a list")
                }
                return items.contains(.text(right))
            }
            let left = try substitute(condition.left, in: scope, origin: origin, as: .text)
            let right = try substitute(condition.right, in: scope, origin: origin, as: .text)
            switch condition.comparison {
            case .equals: return left == right
            case .notEquals: return left != right
            case .has: return false  // Answered above, from the list.
            }
        }

        /// A declaration's right-hand side: a lone `${…}` keeps its value as
        /// it is (an object stays one), an unquoted JSON list is a list
        /// (`INPUT updates --default=[]`); anything else is text.
        func evaluate(_ word: Word, in scope: Scope, origin: String) throws(PlanError) -> WrappValue {
            if !word.quoted, let reference = word.lone {
                return try value(of: reference, in: scope, origin: origin, whole: true)
            }
            if !word.quoted, word.substitutions.isEmpty, word.raw.hasPrefix("["),
               let list = try? JSONSerialization.jsonObject(with: Data(word.raw.utf8)) as? [Any] {
                return WrappValue(list)
            }
            return .text(try substitute(word, in: scope, origin: origin, as: .text))
        }

        /// A word as text. A whole input where an input is taken is its
        /// token (`input:disc-1`); a secret input's reference is left as it
        /// is, for the builder to fill in, so it never reaches a step's text.
        func substitute(_ word: Word, in scope: Scope, origin: String, as role: InstructionSpec.Role,
                        runTime: Bool = false) throws(PlanError) -> String {
            if role == .input, let reference = word.lone, reference.root == "input", reference.segments.count == 2,
               let name = reference.plainPath.first, case .input(_, let editionInput?, _) = scope.binding(name) {
                recorder.usedInputs.insert(editionInput)
                if case .input(.text?, _, _)? = scope.binding(name) {
                    throw PlanError(description: "\(origin): ${\(reference)} is a choice, not an input to take things from")
                }
                return PlannedStep.inputToken(editionInput)
            }
            var result = ""
            for part in word.parts {
                switch part {
                case .text(let text):
                    result += text
                case .substitution(let expression):
                    let reference: Reference
                    do {
                        reference = try Reference.parse(expression)
                    } catch {
                        throw PlanError(description: "\(origin): \(error.message)")
                    }
                    if reference.root == "input", let name = reference.plainPath.first,
                       case .input(_, _, true)? = scope.binding(name) {
                        result += "${\(expression)}"
                        continue
                    }
                    // Known only as the step runs: a signal's watches and an
                    // EMIT --on's string, which the builder fills in then.
                    if runTime, ["program", "signal"].contains(reference.root) {
                        result += "${\(expression)}"
                        continue
                    }
                    switch try value(of: reference, in: scope, origin: origin, whole: false) {
                    case .text(let text): result += text
                    default:
                        throw PlanError(description: "\(origin): ${\(expression)} isn't text: name a field of it")
                    }
                }
            }
            return result
        }

        /// What `reference` names.
        func value(of reference: Reference, in scope: Scope, origin: String, whole: Bool) throws(PlanError) -> WrappValue {
            let at = "\(origin): ${\(reference)}"
            var remaining = Array(reference.segments.dropFirst())
            func nextName() throws(PlanError) -> String {
                guard case .name(let name)? = remaining.first else {
                    throw PlanError(description: "\(at): a name is missing")
                }
                remaining.removeFirst()
                return name
            }
            var current: WrappValue
            switch reference.root {
            case "input":
                let name = try nextName()
                guard case .input(let value, let editionInput, _)? = scope.binding(name) else {
                    throw PlanError(description: "\(at): no INPUT called \(name) here")
                }
                if let editionInput { recorder.usedInputs.insert(editionInput) }
                guard let value else {
                    throw PlanError(description: "\(at): manifest.yaml's edition \(edition.id) gives no \(name), and the INPUT has no default")
                }
                current = value
            case "const", "var":
                let name = try nextName()
                switch scope.binding(name) {
                case .const(let value) where reference.root == "const":
                    current = value
                case .variable(let value) where reference.root == "var":
                    guard let value else { throw PlanError(description: "\(at): VAR \(name) is read before anything sets it") }
                    current = value
                default:
                    throw PlanError(description: "\(at): no \(reference.root.uppercased()) called \(name) here")
                }
            case "platform":
                switch try nextName() {
                case "arch": current = .text(conditions.arch)
                case "macos": current = .text(String(conditions.macos))
                case let other: throw PlanError(description: "\(at): platform has no \(other) (arch, macos)")
                }
            case "program", "signal":
                throw PlanError(description: "\(at): \(reference.root) is only read in a SIGNAL's watches and an EMIT --on's string")
            case "self":
                guard let module = scope.module else { throw PlanError(description: "\(at): self is only in a module's files") }
                current = try moduleValue(module, remaining: &remaining, scope: scope, at: at)
            case "module":
                let name = try nextName()
                guard let id = scope.modules.aliases[name.lowercased()], let module = planner.modules[id] else {
                    throw PlanError(description: "\(at): the stage has no module called \(name)")
                }
                current = try moduleValue(module, remaining: &remaining, scope: scope, at: at)
            case let root:
                guard let id = scope.modules.aliases[root.lowercased()], let module = planner.modules[id] else {
                    throw PlanError(description: "\(at): \(root) is no namespace, and no module of the stage")
                }
                current = try moduleValue(module, remaining: &remaining, scope: scope, at: at)
            }
            return try walk(current, remaining, scope: scope, origin: origin, at: at)
        }

        /// A module's `version`, or a table of its `data`.
        func moduleValue(_ module: ModuleFolder, remaining: inout [Reference.Segment], scope: Scope, at: String) throws(PlanError) -> WrappValue {
            guard case .name(let field)? = remaining.first else { throw PlanError(description: "\(at): name version or data") }
            remaining.removeFirst()
            switch field {
            case "version":
                let id = module.manifest.id.lowercased()
                guard let version = scope.modules.versions[id] ?? module.manifest.versions.last?.version else {
                    throw PlanError(description: "\(at): \(id) has no version")
                }
                return .text(version)
            case "data":
                guard case .name(let table)? = remaining.first else { throw PlanError(description: "\(at): name a table") }
                remaining.removeFirst()
                guard let file = module.manifest.data?.first(where: { ($0 as NSString).deletingPathExtension == table }) else {
                    throw PlanError(description: "\(at): \(module.manifest.id) has no data table \(table)")
                }
                do {
                    let fullForm = "module:\(module.manifest.id):/\(file)"
                    recorder.files[fullForm] = module.file(file)
                    if !recorder.tablesRead.contains(fullForm) { recorder.tablesRead.append(fullForm) }
                    return try ModuleTables.shared.table(file, of: module)
                } catch {
                    throw PlanError(description: "\(at): \(module.manifest.id)'s \(file) couldn't be read: \(error)")
                }
            default:
                throw PlanError(description: "\(at): a module has version and data, not \(field)")
            }
        }

        /// `value` down `segments`: each a property, or an item of a list by
        /// its `id`, a bracket's key worked out first.
        func walk(_ value: WrappValue, _ segments: [Reference.Segment], scope: Scope, origin: String, at: String) throws(PlanError) -> WrappValue {
            var current = value
            for segment in segments {
                let key: String
                switch segment {
                case .name(let name): key = name
                case .key(let inner):
                    guard let text = try self.value(of: inner, in: scope, origin: origin, whole: false).text else {
                        throw PlanError(description: "\(at): [\(inner)] isn't text")
                    }
                    key = text
                }
                guard let next = current.member(key) else {
                    throw PlanError(description: "\(at): there's no \(key)")
                }
                current = next
            }
            return current
        }
    }
}

/// Modules' data tables, read once each, with their schemas' defaults
/// filled in.
nonisolated final class ModuleTables: @unchecked Sendable {
    static let shared = ModuleTables()
    private let lock = NSLock()
    private var cache: [URL: WrappValue] = [:]

    func table(_ file: String, of module: ModuleFolder) throws -> WrappValue {
        let url = module.file(file)
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[url] { return cached }
        var data = try ModuleLoader.table(file, of: module)
        let schemaFile = module.file((file as NSString).deletingPathExtension + ".schema.json")
        if let schemaData = try? Data(contentsOf: schemaFile),
           let schema = try JSONSerialization.jsonObject(with: schemaData) as? [String: Any] {
            data = SchemaDefaults.fill(data, schema: schema, root: schema)
        }
        let value = WrappValue(data)
        cache[url] = value
        return value
    }
}
