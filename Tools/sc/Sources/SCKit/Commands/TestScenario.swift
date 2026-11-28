import ArgumentParser
import Foundation

/// `sc test scenario`: one program's test, run by WrappPuppeteer on its
/// wrapp as it is, with no xcodebuild test run around it — for writing a
/// scenario or its needles and trying it in seconds plus the program's
/// launch (docs/testing.md#trying-a-scenario).
struct TestScenarioCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scenario",
        abstract: "Run a program's test on its wrapp, as the integration test would, without building or the test suite.",
        discussion: """
        WrappPuppeteer launches the wrapp already in the wrapps dir (or --wrapp) and runs the bundle's test, \
        reading its scenario, needles and fixtures from this checkout, so an edit to them is tried at once. \
        The wrapp isn't built or brought up to date: use sc wrapp build, or an integration run, for that. \
        It takes the screen, as a game's launch does: run it in a background login to leave yours free.
        """
    )

    @OptionGroup var global: GlobalOptions
    @OptionGroup var appBuild: AppBuildOptions
    @OptionGroup var wrapps: WrappsDirOptions

    @Option(help: ArgumentHelp("Which of the bundle's tests to run, by id (menu, play). Default: its first.", valueName: "id"))
    var test: String?

    @Option(help: ArgumentHelp("The wrapp to test, in place of the program's in the wrapps dir.", valueName: "app"))
    var wrapp: String?

    @Flag(help: "Let the program be heard (normally muted, its sound still measured).")
    var sound = false

    @Option(help: ArgumentHelp("Record the program's window into this folder, four frames a second.", valueName: "dir"))
    var record: String?

    @Argument(help: .programBundleID)
    var game: String?

    func run() async throws {
        let session = try Session.start(global)
        try await GUISession.ensure(session, need: .screen)
        let repo = session.repo
        try await Xcode(session: session).ensureAppBuild(appBuild)

        let app: URL
        if let wrapp {
            app = URL(fileURLWithPath: wrapp, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL
        } else {
            let wrappsDir = wrapps.resolve(repo)
            let game = try Games.resolve(game, candidates: Games.withWrapps(in: wrappsDir, repo: repo), candidateKind: "a wrapp",
                                         command: "test scenario", ui: session.ui)
            app = try WrappBuilder(session: session).existingWrapp(game, in: wrappsDir)
        }
        let puppeteer = repo.debugProducts.appendingPathComponent("WrappPuppeteer.app/Contents/MacOS/WrappPuppeteer")
        guard FileManager.default.isExecutableFile(atPath: puppeteer.path) else {
            throw SCError("There's no WrappPuppeteer in the app build.", hints: ["Build it with sc app build."])
        }

        let resultFile = FileManager.default.temporaryDirectory.appendingPathComponent("sc-test-scenario-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: resultFile) }
        var arguments = [app.path, "--result-file", resultFile.path]
        if let test { arguments += ["--test", test] }
        if let record { arguments += ["--record", record] }
        let env: [String: String?] = ["SECOND_CHANCE_MUTE": sound ? "0" : "1", "SECOND_CHANCE_LOG_STDERR": "1"]

        try await session.ui.logStep(
            "Test \(app.deletingPathExtension().lastPathComponent)\(test.map { " (\($0))" } ?? "")",
            log: "test-scenario", success: "Ran the test"
        ) { sink in
            let code = try await Proc.stream(puppeteer.path, arguments, env: env) { await sink.line($0) }
            // A failed run is the test's verdict, said below, not a broken step.
            return code == 1 ? 0 : code
        }
        try report(resultFile, ui: session.ui)
    }

    /// Say what the run came to, from its result file, and fail if it failed.
    private func report(_ file: URL, ui: UI) throws {
        guard let data = try? Data(contentsOf: file),
              let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SCError("WrappPuppeteer wrote no result, so the run ended before it could say how it went.",
                          hints: ["The log above, and DerivedData/sc-logs/, have what it did."])
        }
        let stages = (result["stages"] as? [[String: Any]] ?? []).map { stage in
            let id = stage["id"] as? String ?? "?"
            let seconds = stage["seconds"] as? Double ?? 0
            return "\(id) \((stage["reached"] as? Bool) == true ? "✓" : "✗") \(String(format: "%.1f", seconds))s"
        }
        for warning in result["warnings"] as? [String] ?? [] {
            ui.warning("\(warning)")
        }
        for capture in result["captures"] as? [String] ?? [] {
            ui.detail("Capture: \(capture)")
        }
        let summary = stages.isEmpty ? "" : " — \(stages.joined(separator: ", "))"
        switch result["outcome"] as? String {
        case "passed":
            ui.success("Passed\(summary)")
        default:
            let stage = (result["failedStage"] as? String).map { " at its \($0) stage" } ?? ""
            throw SCError("The test failed\(stage): \(result["reason"] as? String ?? "the game had to be force-quit")\(summary)")
        }
    }
}
