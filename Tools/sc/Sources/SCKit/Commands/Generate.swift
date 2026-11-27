import ArgumentParser
import Foundation
import ProcessKit
import WrappBuilder
import WrappBuilderTool

struct GenerateCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate",
        abstract: "Write the Swift made from Bundles/ and Modules/.",
        discussion: """
        Code that reads no YAML — GameCatalog, and the wrapp — gets what it needs \
        of bundles and modules as Swift, generated and checked in: GameCatalog's \
        table of games, and the wrapp's routine Wine errors and Her engine log; and each \
        module's and bundle's icons, compiled from Icon Composer's .icon to the .icns an app is given. \
        Run this after changing a bundle or a module's data; a test fails while a file is stale.
        """
    )

    @OptionGroup var global: GlobalOptions

    func run() async throws {
        let session = try Session.start(global)
        // icons first: a Wrappfile's COPY of its .icns is checked when the bundles load
        try await compileIcons(session)
        let bundles: [ProgramBundle]
        switch try ProgramBundleLoader(root: session.repo.bundles, modules: try loadModules(session)).loadAll() {
        case .success(let loaded): bundles = loaded
        case .failure(let problems):
            for problem in problems.all { session.ui.line(problem.description) }
            throw SCError("Some bundles have problems; fix them first.")
        }
        let modules = try ModuleLoader(root: session.repo.modules)
        let games = try GameCatalogSource.games(from: bundles, modules: try loadModules(session), places: ModuleKits.places)
        let files = [(GameCatalogSource.path, GameCatalogSource.source(for: games))]
            + (try ModuleDataSource.generatedFiles(modules: modules)).map { ($0.path, $0.source) }
            + [(EmitVocabularySource.path, EmitVocabularySource.source(
                for: try EmitVocabulary.load(session.repo.root.appendingPathComponent(EmitVocabularySource.vocabularyPath))))]
        for (path, source) in files {
            let file = session.repo.root.appendingPathComponent(path)
            if (try? String(contentsOf: file, encoding: .utf8)) == source {
                session.ui.line("\(path) is up to date")
            } else {
                try source.write(to: file, atomically: true, encoding: .utf8)
                session.ui.line("Wrote \(path)")
            }
        }
        session.ui.success("Generated files are up to date.")
    }

    /// Each module's and bundle's Icon Composer icons (`assets/<name>.icon`) as
    /// the `.icns` a Wrappfile's `APP --icon` names (`assets/<name>.icns`): an
    /// app is built on Macs without Xcode, which alone compiles an `.icon`.
    /// actool renders an icon a little differently on each Mac, so an
    /// `.icns` whose `.icon` hashes as `IconSources` recorded is left be,
    /// and only a changed or new icon is compiled.
    func compileIcons(_ session: Session) async throws {
        let files = FileManager.default
        let root = session.repo.root
        let recordFile = root.appendingPathComponent(IconSources.path)
        let recorded = try IconSources.load(recordFile)
        var sources = IconSources()
        // every assets/ folder of a module (Modules/<name>/) or a bundle (Bundles/<group>/<name>/)
        var folders: [URL] = []
        for module in ((try? files.contentsOfDirectory(atPath: session.repo.modules.path)) ?? []).sorted() {
            folders.append(session.repo.modules.appendingPathComponent(module).appendingPathComponent("assets"))
        }
        for group in ((try? files.contentsOfDirectory(atPath: session.repo.bundles.path)) ?? []).sorted() {
            let g = session.repo.bundles.appendingPathComponent(group)
            for bundle in ((try? files.contentsOfDirectory(atPath: g.path)) ?? []).sorted() {
                folders.append(g.appendingPathComponent(bundle).appendingPathComponent("assets"))
            }
        }
        for assets in folders {
            for icon in ((try? files.contentsOfDirectory(atPath: assets.path)) ?? []).sorted() where icon.hasSuffix(".icon") {
                let name = String(icon.dropLast(".icon".count))
                let rel = String(assets.path.dropFirst(root.path.count + 1))
                let path = "\(rel)/\(name).icns"
                let target = assets.appendingPathComponent("\(name).icns")
                let hash = try IconSources.hash(of: assets.appendingPathComponent(icon), name: name)
                sources.hashes[path] = hash
                if recorded.hashes[path] == hash, files.fileExists(atPath: target.path) {
                    session.ui.line("\(path) is up to date")
                    continue
                }
                let data: Data
                do {
                    data = try await IconCompile.icns(from: assets.appendingPathComponent(icon), name: name)
                } catch let failure as IconCompile.Failure {
                    throw SCError("actool couldn't compile \(rel)/\(icon).", hints: [failure.detail])
                }
                if (try? Data(contentsOf: target)) == data {
                    session.ui.line("\(path) is up to date")
                } else {
                    try data.write(to: target)
                    session.ui.line("Wrote \(path)")
                }
            }
        }
        if sources != recorded {
            try sources.encoded.write(to: recordFile)
            session.ui.line("Wrote \(IconSources.path)")
        }
    }
}
