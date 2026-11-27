import ArgumentParser
import Foundation

/// A runtime copy made by hand or by another tool: what a checkout builds
/// and stages here so that a copy of it can run somewhere else (another
/// user's login, another Mac, a VM) with nothing compiled there.
struct RuntimeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "runtime",
        abstract: "Build and stage what a copy of this checkout needs to run elsewhere, and check a copy that's arrived.",
        discussion: """
        A runtime copy is the checkout's sc, its build and the data it reads, with no sources: \
        the ./sc script there runs the staged .sc/sc instead of building. What carries the copy \
        across (rsync, a file sync, another tool) is up to whoever runs it; these commands only \
        prepare one end and check the other. See docs/dev-cli.md#runtime-copies.
        """,
        subcommands: [RuntimePrepareCommand.self, RuntimeCheckCommand.self]
    )
}

/// What a run elsewhere needs, from `SC_RUNTIME_BUILD` and `SC_RUNTIME_ENV`:
/// what calls `prepare` usually can't pass it arguments, but its environment
/// passes through.
struct RuntimeNeeds: Equatable {
    enum Build: String, CaseIterable {
        /// The app alone (sc app run, wrapp build/run).
        case app
        /// The app and the test bundle (sc test).
        case tests
        /// Nothing: use the build already there.
        case none
    }

    var build: Build = .tests
    /// Big Fish's test account goes along (`SC_RUNTIME_ENV=big-fish`).
    var bigFishAccount = false
    /// The run needs the Steam sign-in there (`SC_RUNTIME_ENV=steam`): only checked, never sent.
    var steamSignIn = false

    static func from(_ environment: [String: String]) throws -> RuntimeNeeds {
        var needs = RuntimeNeeds()
        if let value = environment["SC_RUNTIME_BUILD"], !value.isEmpty {
            guard let build = Build(rawValue: value) else {
                throw SCError("SC_RUNTIME_BUILD is \(value), which isn't \(Build.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            needs.build = build
        }
        for word in (environment["SC_RUNTIME_ENV"] ?? "").split(whereSeparator: { $0 == "," || $0 == " " }) {
            switch word {
            case "big-fish": needs.bigFishAccount = true
            case "steam": needs.steamSignIn = true
            default: throw SCError("SC_RUNTIME_ENV names \(word), which isn't big-fish or steam.")
            }
        }
        return needs
    }

    /// `.slot.env`'s lines: only what a run elsewhere needs. Throws when the
    /// Big Fish account is asked for and `.env` doesn't have it.
    static func runtimeEnv(_ needs: RuntimeNeeds, dotEnv: [String: String]) throws -> String {
        var lines = ["# Written by sc runtime prepare for a copy that runs elsewhere. Not committed.",
                     "\(TestRunner.hideUISetting)=1"]
        if needs.bigFishAccount {
            guard let account = BigFishSourceOptions.testAccount(dotEnv: dotEnv) else {
                throw SCError("SC_RUNTIME_ENV asks for the Big Fish test account, which .env doesn't have.",
                              hints: ["Set \(BigFishSourceOptions.accountKeys.joined(separator: " and ")) in .env (see .env.example)."])
            }
            lines += account.keys.sorted().compactMap { key in account[key].map { "\(key)='\($0.replacingOccurrences(of: "'", with: ""))'" } }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

struct RuntimePrepareCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "prepare",
        abstract: "Build here and stage a runtime copy's own files in this checkout.",
        discussion: """
        Builds the app and the tests (SC_RUNTIME_BUILD=app builds the app alone, none builds \
        nothing), copies this sc to .sc/sc, and writes .slot.env with the settings a run elsewhere \
        needs: SECOND_CHANCE_HIDE_TEST_UI=1, and with SC_RUNTIME_ENV=big-fish the Big Fish test \
        account from .env. .sc/ and .slot.env aren't committed. The checkout itself stays a \
        checkout: it still builds its own sc.
        """
    )

    @OptionGroup var global: GlobalOptions

    func run() async throws {
        let session = try Session.start(global)
        let repo = session.repo
        guard !repo.isRuntimeCopy else {
            throw SCError("This is already a runtime copy: prepare one in the checkout it came from.")
        }
        let needs = try RuntimeNeeds.from(ProcessInfo.processInfo.environment)
        let env = try RuntimeNeeds.runtimeEnv(needs, dotEnv: DotEnv.load(repo.root.appendingPathComponent(DotEnv.fileName)))
        let xcode = Xcode(session: session)
        switch needs.build {
        case .tests: try await xcode.buildForTesting()
        case .app: try await xcode.buildApp()
        case .none: break
        }
        let staged = try RuntimeCopy.stageExecutable(into: repo.root.appendingPathComponent(".sc"))
        try Self.stageTestRun(repo)
        let envFile = repo.root.appendingPathComponent(DotEnv.runtimeFileName)
        try Data(env.utf8).write(to: envFile, options: .atomic)
        // It can hold a password.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: envFile.path)
        session.ui.detail("Staged \(repo.display(staged)) and \(repo.display(envFile)).")
        session.ui.result(repo.root.path)
    }

    /// The test build's `.xctestrun` is named for the SDK
    /// (`SecondChance_SecondChance_macosx27.2-arm64-x86_64.xctestrun`), so a
    /// list of paths to send can't name it. A copy beside it has a name that
    /// stays, and being the newest, it's the one a copy runs tests from
    /// (`Repo.xctestrun`). Its paths are relative to its folder, so a copy
    /// there works as the original does.
    static let stagedTestRun = "runtime.xctestrun"

    static func stageTestRun(_ repo: Repo) throws {
        guard let source = repo.xctestrun, source.lastPathComponent != stagedTestRun else { return }
        let target = source.deletingLastPathComponent().appendingPathComponent(stagedTestRun)
        let fm = FileManager.default
        try? fm.removeItem(at: target)
        try fm.copyItem(at: source, to: target)
    }
}

struct RuntimeCheckCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Check a runtime copy that's arrived has what its run needs, failing early if not.",
        discussion: """
        Run in the copy before the command it's for: the app build is there (and the tests, \
        unless SC_RUNTIME_BUILD=app, built by the Xcode this Mac has), and with SC_RUNTIME_ENV=steam this user has a Steam sign-in, \
        with big-fish the Big Fish test account came along. Quick when all is well. In a checkout \
        rather than a copy it checks nothing.
        """
    )

    @OptionGroup var global: GlobalOptions

    func run() async throws {
        let session = try Session.start(global)
        let repo = session.repo
        guard repo.isRuntimeCopy else { return }
        let needs = try RuntimeNeeds.from(ProcessInfo.processInfo.environment)
        let testsExist = FileManager.default.fileExists(atPath: repo.testBundle.path)
        let xcode = needs.build == .tests && testsExist
            ? (built: Self.builtWith(repo.app), here: await Self.xcodeHere()) : (built: nil, here: nil)
        let problems = RuntimeCheckCommand.problems(
            needs: needs, appExists: FileManager.default.fileExists(atPath: repo.app.path), testsExist: testsExist,
            steamSignedIn: Repo.steamSession.contains { FileManager.default.fileExists(atPath: $0.path) },
            dotEnv: DotEnv.load(repo), xcode: xcode)
        guard problems.isEmpty else {
            throw SCError("This copy can't run that yet: " + problems.joined(separator: "; ") + ".")
        }
    }

    /// The Xcode build a built app came from (`DTXcodeBuild`, `27B52`).
    static func builtWith(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["DTXcodeBuild"] as? String
    }

    /// This Mac's Xcode build, from `xcodebuild -version`'s "Build version 27B52".
    static func xcodeHere() async -> String? {
        guard let result = try? await Proc.collect("/usr/bin/xcodebuild", ["-version"]), result.status == 0 else { return nil }
        return result.output.split(separator: "\n").first { $0.hasPrefix("Build version ") }
            .map { String($0.dropFirst("Build version ".count)).trimmingCharacters(in: .whitespaces) }
    }

    static func problems(needs: RuntimeNeeds, appExists: Bool, testsExist: Bool, steamSignedIn: Bool,
                         dotEnv: [String: String], xcode: (built: String?, here: String?) = (nil, nil)) -> [String] {
        var problems: [String] = []
        if needs.build != .none, !appExists { problems.append("it has no app build (run sc runtime prepare in the checkout)") }
        if needs.build == .tests, !testsExist {
            problems.append("its build has no tests (SC_RUNTIME_BUILD=tests, the default, builds them)")
        }
        // A test bundle loads only under the Xcode it was built with: under
        // another, Swift Testing's symbols don't match and no test runs.
        if let built = xcode.built, let here = xcode.here, built != here {
            problems.append("its tests were built with Xcode build \(built) and this Mac has \(here), and tests only load under "
                            + "the Xcode that built them (make the two Xcodes match, or run them where they do)")
        }
        if needs.steamSignIn, !steamSignedIn {
            problems.append("this user has no Steam sign-in (sc steam copy-sign-in --from gives it one)")
        }
        if needs.bigFishAccount, BigFishSourceOptions.testAccount(dotEnv: dotEnv) == nil {
            problems.append("the Big Fish test account didn't come along (SC_RUNTIME_ENV=big-fish when preparing)")
        }
        return problems
    }
}
