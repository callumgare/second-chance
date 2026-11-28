import ArgumentParser
import CryptoKit
import Foundation

/// `sc puppet fixture`: a puppet session's saved games made into a test's
/// fixture (docs/testing.md#fixtures), its stores' files and a
/// `fixture.yaml` saying what made them.
struct PuppetFixtureCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "fixture",
        abstract: "Make the session's saved games into a test fixture: its stores' files and a fixture.yaml.",
        discussion: """
        Takes every file in the session's stores (its app support folder) but the ones a program writes for itself \
        (a debug log, ScummVM's timestamps, an .ini of settings, unless --keep-settings), or only those --only names, \
        and lays them out as a bundle's tests/fixtures/<id>/ wants them, with a fixture.yaml naming the edition and \
        the program they were made with. With --into, it's written into that bundle's folder; otherwise into the \
        session's folder, each file's path printed, for whatever ran this elsewhere to copy back. Fill in the description \
        (and scene) it leaves for you. See docs/dev-cli.md#fixtures.
        """
    )

    @OptionGroup var global: GlobalOptions

    @Argument var name: String

    @Argument(help: "The fixture's id: lower-case words joined by dashes, where in the program it was saved (after-lodge).")
    var id: String

    @Option(help: ArgumentHelp("Only files matching this glob, relative to the store's folder (repeat for more).", valueName: "glob"))
    var only: [String] = []

    @Flag(help: "Keep the settings files a program writes beside its saves (.ini).")
    var keepSettings = false

    @Option(help: ArgumentHelp("The bundle's folder to write the fixture into (Bundles/nancy-drew/white-wolf).", valueName: "folder"))
    var into: String?

    @Option(help: "What it is, for people: where in the program it was saved.")
    var description: String?

    @Option(help: "The saved game's name as the program lists it.")
    var saveName: String?

    @Option(help: "The difficulty it was played at.")
    var difficulty: String?

    func validate() throws {
        guard id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil else {
            throw ValidationError("The fixture's id is lower-case words joined by dashes, like after-lodge.")
        }
    }

    func run() async throws {
        let session = try Session.start(global)
        let puppet = try PuppetSession.load(name)
        let app = URL(fileURLWithPath: puppet.app)
        let stores = Self.storesFolder(appSupport: puppet.appSupport)
        guard let stores else {
            throw SCError("The session has no stores yet: nothing has been saved.", hints: ["Save in the program, then run this again."])
        }
        let files = Self.files(in: stores, only: only, keepSettings: keepSettings)
        guard !files.isEmpty else {
            throw SCError("Nothing in the session's stores to make a fixture of\(only.isEmpty ? "" : " matching \(only.joined(separator: ", "))").")
        }

        let target = into.map { URL(fileURLWithPath: $0).appendingPathComponent("tests/fixtures/\(id)") }
            ?? puppet.folder.appendingPathComponent("fixtures/\(id)")
        if FileManager.default.fileExists(atPath: target.path) {
            throw SCError("There's already a fixture at \(target.path).", hints: ["Pick another id, or remove it first."])
        }
        for relative in files {
            let destination = target.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: stores.appendingPathComponent(relative), to: destination)
        }
        let info = Self.fixtureYAML(description: description, saveName: saveName, difficulty: difficulty,
                                    madeWith: Self.madeWith(app: app, appSupport: stores))
        try info.write(to: target.appendingPathComponent("fixture.yaml"), atomically: true, encoding: .utf8)

        session.ui.success("Made fixture \(id) from \(files.count) file(s)")
        for relative in ["fixture.yaml"] + files {
            session.ui.line(target.appendingPathComponent(relative).path)
        }
        if into == nil {
            session.ui.detail("Copy the folder into the bundle's tests/fixtures/, and name it in its tests.runs fixtures (docs/testing.md#fixtures).")
        }
    }

    /// The folder holding the wrapp's stores in a session's app support:
    /// `<bundle id>/stores/app/`.
    static func storesFolder(appSupport: URL) -> URL? {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: appSupport.path)) ?? []
        return ids.lazy.map { appSupport.appendingPathComponent("\($0)/stores/app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// What a program writes for itself beside its saves, which a fixture
    /// leaves out: logs, ScummVM's cloud timestamps, and settings unless kept.
    static func isLeftOut(_ name: String, keepSettings: Bool) -> Bool {
        let lower = name.lowercased()
        if lower == "timestamps" || lower == ".ds_store" || lower.hasSuffix(".log") { return true }
        return !keepSettings && (lower.hasSuffix(".ini") || lower == "scummvm.ini")
    }

    /// Every file under `stores` a fixture takes, relative to it
    /// (`<store>/<path>`), sorted.
    static func files(in stores: URL, only: [String], keepSettings: Bool) -> [String] {
        guard let walker = FileManager.default.enumerator(at: stores, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let base = stores.standardizedFileURL.path + "/"
        var found: [String] = []
        for case let file as URL in walker {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let relative = String(file.standardizedFileURL.path.dropFirst(base.count))
            guard !isLeftOut(file.lastPathComponent, keepSettings: keepSettings) else { continue }
            if !only.isEmpty {
                let inStore = relative.split(separator: "/", maxSplits: 1).dropFirst().first.map(String.init) ?? relative
                guard only.contains(where: { fnmatch($0, inStore, 0) == 0 || fnmatch($0, relative, 0) == 0 }) else { continue }
            }
            found.append(relative)
        }
        return found.sorted()
    }

    /// The edition and program a wrapp's saves were made with: a Wine
    /// game's program file and its SHA-256, or ScummVM and its version.
    static func madeWith(app: URL, appSupport: URL) -> (edition: String?, program: String?, sha256: String?) {
        let lockFile = app.appendingPathComponent("Contents/Resources/WrappLock.json")
        let lock = (try? Data(contentsOf: lockFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let edition = lock?["edition"] as? String
        let launch = lock?["launch"] as? [String: Any]
        let options = launch?["options"] as? [String: String] ?? [:]
        let program = options["steam.exe"] ?? options["big-fish.exe"] ?? launch?["program"] as? String
        if let program, program.hasPrefix("wine:C:") {
            let path = String(program.dropFirst("wine:C:".count))
            let file = app.appendingPathComponent("Contents/SharedSupport/prefix/drive_c").appendingPathComponent(path)
            let hash = (try? Data(contentsOf: file)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
            return (edition, (path as NSString).lastPathComponent, hash)
        }
        if program?.hasPrefix("scummvm:") == true {
            let ini = appSupport.appendingPathComponent("scummvm-settings/scummvm.ini")
            let version = (try? String(contentsOf: ini, encoding: .utf8))?.split(separator: "\n")
                .first { $0.hasPrefix("versioninfo=") }.map { String($0.dropFirst("versioninfo=".count)) }
            return (edition, "ScummVM \(version ?? "?")", nil)
        }
        return (edition, program, nil)
    }

    static func fixtureYAML(description: String?, saveName: String?, difficulty: String?,
                            madeWith: (edition: String?, program: String?, sha256: String?)) -> String {
        func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        var lines = ["# A test's saved games (docs/testing.md#fixtures)."]
        lines.append("description: \(quoted(description ?? "TODO: where in the program it was saved"))")
        if let saveName { lines.append("save-name: \(quoted(saveName))") }
        lines.append("# scene: \"\"                        # the scene it loads into, where the program logs one")
        if let difficulty { lines.append("difficulty: \(quoted(difficulty))") }
        lines.append("made-by: \"played by hand in a puppet session\"")
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        lines.append("made: \(quoted(day.string(from: Date())))")
        var made: [String] = []
        if let edition = madeWith.edition { made.append("edition: \(quoted(edition))") }
        if let program = madeWith.program { made.append("program: \(quoted(program))") }
        if let sha = madeWith.sha256 { made.append("sha256: \(quoted(sha))") }
        if !made.isEmpty { lines.append("made-with: { \(made.joined(separator: ", ")) }") }
        return lines.joined(separator: "\n") + "\n"
    }
}
