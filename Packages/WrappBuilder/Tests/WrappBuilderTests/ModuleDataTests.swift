import Foundation
import Testing
@testable import WrappBuilder

nonisolated let modulesRoot = repoRoot.appendingPathComponent("Modules")

struct ModuleDataTests {
    @Test func everyModuleIsValidAndItsReleaseRecorded() throws {
        let loader = try ModuleLoader(root: modulesRoot)
        let modules = try loader.loadAll().get()
        #expect(modules.map(\.manifest.id).sorted() == [
            "basilisk", "big-fish", "disc", "dosbox", "her-download", "installer", "nancy-drew", "scummvm", "steam", "wine",
        ])
        let releases = try ModuleReleases.read(from: modulesRoot.appendingPathComponent("releases.json"))
        for module in modules {
            #expect(try releases.problems(with: module) == [], "\(module.manifest.id)")
        }
    }

    @Test func theGeneratedSwiftIsWhatTheDataMakes() throws {
        for (path, generated) in try ModuleDataSource.generatedFiles(modules: try ModuleLoader(root: modulesRoot)) {
            let checkedIn = try String(contentsOf: repoRoot.appendingPathComponent(path), encoding: .utf8)
            #expect(generated == checkedIn, "\(path) is stale: run `sc generate`")
        }
    }

    @Test func aChangedModuleNeedsANewRelease() throws {
        let (loader, folder) = try temporaryModule()
        var releases = ModuleReleases()
        try releases.record(try #require(loader.module("demo")))
        try "changed".write(to: folder.appendingPathComponent("extra.txt"), atomically: true, encoding: .utf8)
        let problems = try releases.problems(with: try #require(loader.module("demo")))
        #expect(problems.count == 1)
        #expect(problems.first?.contains("has changed since release 1 was recorded (extra.txt)") == true)
        #expect(throws: ModuleReleases.RecordError.self) { try releases.record(try #require(loader.module("demo"))) }
    }

    @Test func aModulesNotesAreNotPartOfItsRelease() throws {
        let (loader, folder) = try temporaryModule()
        var releases = ModuleReleases()
        try releases.record(try #require(loader.module("demo")))
        let notes = folder.appendingPathComponent("notes/a-game")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try "What we found".write(to: notes.appendingPathComponent("screen-modes.md"), atomically: true, encoding: .utf8)
        #expect(try releases.problems(with: try #require(loader.module("demo"))) == [])
        // Only the folder at the top: one named notes deeper in is data.
        let deeper = folder.appendingPathComponent("functions/notes")
        try FileManager.default.createDirectory(at: deeper, withIntermediateDirectories: true)
        try "data".write(to: deeper.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        #expect(try releases.problems(with: try #require(loader.module("demo"))).first?.contains("functions/notes/file.txt") == true)
    }

    @Test func aCommentOrLayoutChangeNeedsNoRelease() throws {
        let (loader, folder) = try temporaryModule()
        let manifest = folder.appendingPathComponent("module.yaml")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("functions"), withIntermediateDirectories: true)
        let function = folder.appendingPathComponent("functions/patch")
        try "RUN /bin/true --a\n".write(to: function, atomically: true, encoding: .utf8)
        try "format: 1\nid: \"demo\"\nrelease: 1\nversions: [{ version: \"1\" }]\nfunctions: [\"functions/patch\"]\n"
            .write(to: manifest, atomically: true, encoding: .utf8)
        var releases = ModuleReleases()
        try releases.record(try #require(loader.module("demo")))

        // Comments, quoting and layout: what a build reads is the same.
        try """
        # The demo module.
        format: 1
        id: demo   # its folder's name
        release: 1
        versions:
          - version: "1"
        functions: [functions/patch]

        """.write(to: manifest, atomically: true, encoding: .utf8)
        try "# Patches it.\n\nRUN /bin/true \\\n    --a  # and why\n".write(to: function, atomically: true, encoding: .utf8)
        #expect(try releases.problems(with: try #require(loader.module("demo"))) == [])

        // A value or an instruction is a change.
        try "RUN /bin/true --b\n".write(to: function, atomically: true, encoding: .utf8)
        #expect(try releases.problems(with: try #require(loader.module("demo"))).first?.contains("(functions/patch)") == true)
        try "RUN /bin/true --a\n".write(to: function, atomically: true, encoding: .utf8)
        try "format: 1\nid: demo\nrelease: 1\nversions: [{ version: \"2\" }]\nfunctions: [functions/patch]\n"
            .write(to: manifest, atomically: true, encoding: .utf8)
        #expect(try releases.problems(with: try #require(loader.module("demo"))).first?.contains("(module.yaml)") == true)
    }

    @Test func aFileIsHashedByWhatABuildReadsOfIt() {
        let yaml = ModuleReleases.hash(of: Data("a: 1 # one\n".utf8), at: "table.yaml", wrappfiles: [])
        #expect(yaml.hasPrefix("yaml:"))
        #expect(yaml == ModuleReleases.hash(of: Data("a: 1\n".utf8), at: "table.yaml", wrappfiles: []))
        // A Wrappfile only when the manifest names it as one; else its bytes.
        #expect(ModuleReleases.hash(of: Data("RUN x\n".utf8), at: "functions/x", wrappfiles: ["functions/x"]).hasPrefix("wrappfile:"))
        #expect(!ModuleReleases.hash(of: Data("RUN x\n".utf8), at: "script.au3", wrappfiles: []).contains(":"))
        // YAML that doesn't parse is hashed by its bytes; the loader says what's wrong.
        #expect(!ModuleReleases.hash(of: Data("a: [\n".utf8), at: "bad.yaml", wrappfiles: []).contains(":"))
    }

    @Test func aReleaseMayNotDropWhatAVersionHad() throws {
        let previous = ModuleReleases.Release(release: 1, versions: ["1"], functions: ["functions/patch"], data: ["patches.yaml"], files: [:])
        let next = ModuleReleases.Release(release: 2, versions: ["1"], functions: [], data: ["patches.yaml"], files: [:])
        #expect(ModuleReleases.compatibilityProblems(from: previous, to: next).count == 1)
        // A new version may drop it.
        let newVersion = ModuleReleases.Release(release: 2, versions: ["2"], functions: [], data: [], files: [:])
        #expect(ModuleReleases.compatibilityProblems(from: previous, to: newVersion).isEmpty)
        // Data the module retires, never a bundle's to read, may go too.
        let retiring = ModuleReleases.Release(release: 2, versions: ["1"], functions: ["functions/patch"], data: [], files: [:])
        #expect(ModuleReleases.compatibilityProblems(from: previous, to: retiring, retired: ["patches.yaml"]).isEmpty)
        // So may a function it retires, and only that one.
        let withoutFunction = ModuleReleases.Release(release: 2, versions: ["1"], functions: [], data: ["patches.yaml"], files: [:])
        #expect(ModuleReleases.compatibilityProblems(from: previous, to: withoutFunction, retired: ["functions/patch"]).isEmpty)
        #expect(ModuleReleases.compatibilityProblems(from: previous, to: withoutFunction, retired: ["functions/other"]).count == 1)
    }

    /// A modules folder with the schema and one module, `demo`.
    private func temporaryModule() throws -> (ModuleLoader, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: modulesRoot.appendingPathComponent("module.schema.json"),
                                         to: root.appendingPathComponent("module.schema.json"))
        try """
        format: 1
        id: "demo"
        release: 1
        versions: [{ version: "1" }]

        """.write(to: folder.appendingPathComponent("module.yaml"), atomically: true, encoding: .utf8)
        return (try ModuleLoader(root: root), folder)
    }
}
