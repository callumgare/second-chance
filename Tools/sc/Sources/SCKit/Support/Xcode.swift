import Foundation

/// The one place xcodebuild is run from.
///
/// Every invocation passes `ONLY_ACTIVE_ARCH=NO`, and that is load-bearing:
/// WrappTemplate is `ARCHS = x86_64` (Wine is 32-bit) while everything else is
/// universal, so an active-arch-only build on Apple Silicon emits swift-log
/// for arm64 alone and WrappTemplate then fails to resolve or link `Logging`
/// — which surfaces as a failing *test* run when it is really a build failure.
struct Xcode {
    let session: Session
    /// `--sign`: nil goes by `SC_SIGN`, else the identity when it can be used.
    var sign: Signing.Mode?
    var repo: Repo { session.repo }
    var ui: UI { session.ui }

    static let scheme = "SecondChance"

    /// Tests run on the host architecture only. Without pinning, xcodebuild
    /// matches both arm64 and x86_64 and launches two test runners in
    /// parallel, doubling Wine installs.
    static var destination: String {
        #if arch(arm64)
        "platform=macOS,arch=arm64"
        #else
        "platform=macOS,arch=x86_64"
        #endif
    }

    private func arguments(configuration: String, signing: Signing.Choice) -> [String] {
        [
            "-project", repo.project.path,
            "-scheme", Self.scheme,
            "-configuration", configuration,
            "-derivedDataPath", repo.derivedData.path,
            "ONLY_ACTIVE_ARCH=NO",
        ] + signing.overrides
    }

    /// How this build signs (`Signing`), saying so when it's ad hoc for a
    /// reason someone may not expect.
    private func signing() async throws -> Signing.Choice {
        let choice = try await Signing.choose(sign)
        if let note = choice.note { ui.detail(note) }
        return choice
    }

    private static let environment: [String: String?] = ["NSUnbufferedIO": "YES"]

    /// A runtime copy (`Repo.isRuntimeCopy`) has nothing to build from:
    /// what it runs was built on the Mac that sent it.
    private func refuseInRuntimeCopy(_ what: String) throws {
        guard repo.isRuntimeCopy else { return }
        throw SCError("This is a copy made to run in, with no sources, so it can't \(what).",
                      hints: ["Build in the checkout it came from (sc runtime prepare), and send that build here."])
    }

    /// Build Second Chance.app (and WrappTemplate.app inside it, WrappPuppeteer
    /// and the tests' dependencies) incrementally.
    func buildApp(configuration: String = "Debug") async throws {
        try refuseInRuntimeCopy("build the app")
        try Proc.require("xcbeautify", brew: "xcbeautify")
        let args = arguments(configuration: configuration, signing: try await signing()) + ["build"]
        try await ui.logStep(
            configuration == "Debug" ? "Build Second Chance" : "Build Second Chance (\(configuration))",
            log: "build-\(configuration.lowercased())", formatting: .xcbeautify,
            success: configuration == "Debug" ? "Built Second Chance" : "Built Second Chance (\(configuration))"
        ) { sink in
            try await LoginKeychain.stream("xcodebuild", args, env: Self.environment, cwd: repo.root) { await sink.line($0) }
        }
    }

    /// The app build every command that needs the app starts with, unless
    /// `--skip-app-build` says to use what's already there.
    func ensureAppBuild(_ options: AppBuildOptions) async throws {
        if options.skipAppBuild || repo.isRuntimeCopy {
            try repo.requireDebugApp()
            ui.detail("Using the existing app build (--skip-app-build).")
            warnIfAppDataIsStale()
        } else {
            try await buildApp()
        }
    }

    /// Say when the checkout's Bundles/ or Modules/ has changed since the
    /// app was built: a build reads the app's own copies, so the change
    /// isn't in what --skip-app-build builds. Not in a runtime copy, whose
    /// app and folders were sent together.
    private func warnIfAppDataIsStale() {
        guard !repo.isRuntimeCopy else { return }
        let changed = StaleAppData.differences(checkout: repo.root, appResources: repo.app.appendingPathComponent("Contents/Resources"))
        guard !changed.isEmpty else { return }
        let files = changed.joined(separator: " and ")
        let advice = "Leave out --skip-app-build to build the app again."
        ui.warning("The app was built before \(files) changed, and a build reads the app's own copy: this run won't see the change. \(advice)")
    }

    private var testArguments: [String] {
        ["-scheme", Self.scheme, "-destination", Self.destination, "-derivedDataPath", repo.derivedData.path]
    }

    /// What runs tests from an existing build: the scheme in a checkout, the
    /// build's `.xctestrun` file in a runtime copy, which has no project.
    private func testRunArguments() throws -> [String] {
        guard repo.isRuntimeCopy else { return testArguments }
        guard let xctestrun = repo.xctestrun else {
            throw SCError("This copy has no test build to run (no .xctestrun in \(repo.display(repo.derivedData))/Build/Products).",
                          hints: ["Build for testing in the checkout it came from (sc runtime prepare), and send that build here."])
        }
        return ["-xctestrun", xctestrun.path, "-destination", Self.destination]
    }

    /// Build the app and the test bundle.
    func buildForTesting() async throws {
        try refuseInRuntimeCopy("build for testing")
        try Proc.require("xcbeautify", brew: "xcbeautify")
        let args = ["build-for-testing"] + testArguments + ["ONLY_ACTIVE_ARCH=NO"] + (try await signing()).overrides
        try await ui.logStep("Build for testing", log: "build-for-testing", formatting: .xcbeautify, success: "Built for testing") { sink in
            try await LoginKeychain.stream("xcodebuild", args, env: Self.environment, cwd: repo.root) { await sink.line($0) }
        }
    }

    func ensureTestBuild(_ options: AppBuildOptions) async throws {
        if options.skipAppBuild || repo.isRuntimeCopy {
            guard FileManager.default.isDirectory(repo.testBundle) else {
                throw SCError(
                    "The existing build has no tests in it (\(repo.display(repo.testBundle)) is missing).",
                    hints: ["A plain app build (sc app build) removes them. Drop --skip-app-build to build for testing."]
                )
            }
            ui.detail("Using the existing test build (--skip-app-build).")
            warnIfAppDataIsStale()
        } else {
            try await buildForTesting()
        }
    }

    /// How many tests a selection would run, from `-enumerate-tests`.
    func countTests(selection: [String]) async throws -> Int? {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("sc-enumerate-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }
        let args = ["test-without-building"] + (try testRunArguments()) + selection + [
            "-enumerate-tests", "-test-enumeration-format", "json",
            "-test-enumeration-style", "hierarchical", "-test-enumeration-output-path", output.path,
        ]
        let result = try await Proc.collect("xcodebuild", args, env: Self.environment, cwd: repo.root)
        guard result.succeeded, let data = try? Data(contentsOf: output),
              let count = TestEnumeration.countEnabledTests(json: data), count > 0 else { return nil }
        return count
    }

    /// Run tests from an existing test build. Returns xcodebuild's status;
    /// the caller decides how to present the result. Raw lines go to `sink`.
    func runTests(
        selection: [String],
        environment: [String: String],
        resultBundle: URL,
        sink: LogSink
    ) async throws -> Int32 {
        let args = ["test-without-building"] + (try testRunArguments()) + ["-resultBundlePath", resultBundle.path] + selection
        var env = Self.environment
        for (key, value) in environment { env[key] = value }
        return try await Proc.stream("xcodebuild", args, env: env, cwd: repo.root) { await sink.line($0) }
    }
}
