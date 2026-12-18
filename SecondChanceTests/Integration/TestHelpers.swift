//
//  TestHelpers.swift
//  SecondChanceTests
//
//  Helpers for the per-game integration tests. Resolves installer ISO paths,
//  detects whether installers are present (for test disabling), and reads
//  wrapp Info.plist values for post-install assertions.

import Foundation
import Darwin
import AppKit
import Testing
@testable import ProcessKit
@testable import SecondChance
@testable import SecondChanceKit
@testable import WindowsFormats
@testable import WineKit
@testable import WrappFormat
@testable import WrappLogging
import GameCatalog
import WrappBuilder

// Rename the kevent C syscall so it doesn't collide with Swift's kevent struct init.
@_silgen_name("kevent")
private func keventCall(
    _ kq: Int32,
    _ changelist: UnsafePointer<kevent>?,
    _ nchanges: Int32,
    _ eventlist: UnsafeMutablePointer<kevent>?,
    _ nevents: Int32,
    _ timeout: UnsafePointer<timespec>?
) -> Int32

/// Reads log entries from Apple's unified logging system via `log show`.
enum SystemLogReader {

    /// WrappPuppeteer's log, from the file it was told to keep
    /// (`SECOND_CHANCE_LOG_FILE`), as compact lines. A file, not `log show`:
    /// a standard user (a background login's) may not read the system log, and a
    /// file is this user's alone.
    static func puppeteerLog(file: URL) -> Data {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return Data(compactLines(fromLogFile: text, process: "WrappPuppeteer").utf8)
    }

    /// The wrapp's own log since `start`: every launch keeps one in
    /// `~/Library/Logs/SecondChance/<slug>/launch-<time>.log`, with its lines,
    /// the shared package's it logged, and its engine's (the in-process
    /// helpers' among them). Those begun since `start`, oldest first, not
    /// simply the newest, which may be a later run's.
    static func gameLog(slug: String, since start: Date,
                        logs: URL = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent("Library/Logs/SecondChance")) -> Data {
        let folder = logs.appendingPathComponent(slug, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let files = names.filter { $0.hasPrefix("launch-") && $0.hasSuffix(".log") }.sorted().map { folder.appendingPathComponent($0) }
            .filter { file in
                let created = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                return created >= start.addingTimeInterval(-5)
            }
        let text = files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        return Data(compactLines(fromLogFile: text, process: "WrappTemplate").utf8)
    }

    /// A log file in Second Chance's full format (`<ISO time>  <level>
    /// <label>  <message>`) as compact lines, `<time>  <level>
    /// <process>/<category>  <message>`, as `log show`'s were, so they read
    /// like the rest of the test output. A line that doesn't start with a
    /// time (a message's continuation) is kept as it is.
    static func compactLines(fromLogFile text: String, process: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "HH:mm:ss.SSS"
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let fields = line.components(separatedBy: "  ")
            guard fields.count >= 4, let date = parser.date(from: fields[0]) else {
                lines.append(String(line))
                continue
            }
            let category = fields[2].split(separator: ".").last.map(String.init) ?? fields[2]
            let message = fields[3...].joined(separator: "  ")
            lines.append("\(time.string(from: date))  \(fields[1])  \(process)/\(category)  \(message)")
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    /// `log show --style ndjson` output as compact lines (a launch elsewhere,
    /// which an external launcher brings back: `ExternalLaunch`).
    static func compactLines(fromNDJSON data: Data) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "HH:mm:ss.SSS"
        var lines: [String] = []
        for raw in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  let message = object["eventMessage"] as? String else { continue }
            let stamp = (object["timestamp"] as? String).flatMap(parser.date(from:)).map(time.string(from:)) ?? "??:??:??.???"
            // OSLogHandler maps warning and error both to OSLog's error type.
            let level: String
            switch object["messageType"] as? String {
            case "Debug": level = "debug"
            case "Error": level = "error"
            case "Fault": level = "critical"
            default: level = "notice"
            }
            let process = ((object["processImagePath"] as? String) ?? "?").split(separator: "/").last.map(String.init) ?? "?"
            let category = (object["category"] as? String) ?? ""
            lines.append("\(stamp)  \(level)  \(process)/\(category)  \(message)")
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }
}

/// Echoes captured subprocess logs into the test output. Second Chance's own
/// logs show up because the tests run inside it; WrappPuppeteer and the game are
/// separate processes, so their logs only reach the console via this.
enum TestConsole {
    static func echo(_ data: Data, title: String) {
        guard let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        // Debug detail stays in the attachment; the console gets notice and up.
        let shown = text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.contains("  debug  ") }
            .joined(separator: "\n")
        let rule = String(repeating: "─", count: 10)
        print("\(rule) \(title) \(rule)")
        print(shown, terminator: shown.hasSuffix("\n") ? "" : "\n")
        print("\(rule) end \(title) \(rule)")
        fflush(stdout)
    }
}

/// Enumerate the repo root regardless of test working directory.
enum TestPaths {
    /// The repository root directory (parent of `SecondChanceTests/`).
    ///
    /// `REPO_ROOT` (set by `sc test` as `TEST_RUNNER_REPO_ROOT`) wins over
    /// `#filePath`, which is baked in at compile time and so points at the
    /// wrong place when a build is copied to another machine.
    static let repoRoot: URL = {
        if let override = ProcessInfo.processInfo.environment["REPO_ROOT"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        // Tests run with the host app's bundle; derive repo root from #filePath.
        let thisFile = URL(fileURLWithPath: #filePath)
        // thisFile = .../SecondChanceTests/Integration/TestHelpers.swift
        return thisFile
            .deletingLastPathComponent()  // Integration/
            .deletingLastPathComponent()  // SecondChanceTests/
            .deletingLastPathComponent()  // repo root
    }()

    /// The Mac's installers store: `SECOND_CHANCE_INSTALLERS` (set by `sc
    /// test` as `TEST_RUNNER_SECOND_CHANCE_INSTALLERS`), else
    /// `/Users/Shared/second-chance/installers` (docs/testing.md#the-installers-store).
    static let installers = InstallersStore.current()

    /// The repo's program bundles' manifests, which say where in the
    /// installers store each game's installers are.
    static let manifests: [Manifest] = ExtraBundles.load(shippedRoot: repoRoot.appendingPathComponent("Bundles"), modules: nil).map(\.manifest)
        + InstallersStore.manifests(bundles: repoRoot.appendingPathComponent("Bundles"))

    /// Where prebuilt wrapps live: `WRAPPS_DIR` (set by `sc test` as
    /// `TEST_RUNNER_WRAPPS_DIR` from its `--wrapps-dir`), else `built-apps/`.
    static let wrappsDir: URL = {
        if let override = ProcessInfo.processInfo.environment["WRAPPS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return repoRoot.appendingPathComponent("built-apps")
    }()
}

/// A game's installers in the installers store, found from its manifest.
enum InstallerPaths {
    static func manifest(of game: GameInfo) -> Manifest? {
        TestPaths.manifests.first { $0.id == game.programID }
    }

    /// The game's disc images, its disc edition's `disc-1`, `disc-2`… in
    /// order, or `nil` unless every one is there.
    static func discs(for game: GameInfo) -> [URL]? {
        manifest(of: game).flatMap { TestPaths.installers.discs(of: $0)?.files }
    }

    /// Where the game's disc images go, for a message saying they aren't there.
    static func discFolder(for game: GameInfo) -> String {
        guard let manifest = manifest(of: game) else { return TestPaths.installers.folder(program: game.programID).path }
        return TestPaths.installers.discFolder(of: manifest).path
    }

    /// The game's Her Interactive downloads, one for each of its Her
    /// editions in the store: the Windows installer and the Mac download,
    /// in the manifest's order.
    static func herDownloads(for game: GameInfo) -> [InstallersStore.Found] {
        manifest(of: game).map { TestPaths.installers.herDownloads(of: $0) } ?? []
    }
}

/// Whether any game's disc images are in the installers store. Used by the
/// `.disabled(if:)` trait so integration tests no-op cleanly on CI / machines
/// without the real installers.
enum InstallersPresent {
    /// Set by `sc test integration` (as `TEST_RUNNER_REQUIRE_INSTALLERS`) when the
    /// integration suite was asked for by name. Then a missing image must fail
    /// the run — the per-game `#require` reports where it looked —
    /// rather than disable the suite and let it pass having tested nothing.
    static let required = ProcessInfo.processInfo.environment["REQUIRE_INSTALLERS"] == "1"

    /// Whether the integration suite should run: always when required,
    /// otherwise only if some game's disc images are in the store.
    static func shouldRun() -> Bool {
        required || check()
    }

    static func check() -> Bool {
        TestPaths.manifests.contains { TestPaths.installers.discs(of: $0) != nil }
    }
}

/// Filters which games integration tests run. Supports two methods:
///
/// 1. `TEST_RUNNER_TEST_GAMES` environment variable (preferred — parallel-safe):
///    Use the `TEST_RUNNER_` prefix so xcodebuild forwards it to the test process
///    (with the prefix stripped) as `TEST_GAMES`:
///      TEST_RUNNER_TEST_GAMES=secrets-can-kill xcodebuild test ...
///      TEST_RUNNER_TEST_GAMES=secrets-can-kill,blackmoor-manor xcodebuild test ...
///
/// 2. Filter file at `/tmp/sc-test-games.txt` (fallback — not parallel-safe):
///    Write slugs (one per line or comma-separated) to the file.
///      echo secrets-can-kill > /tmp/sc-test-games.txt
///
/// The env var takes priority. When neither is set, all games run.
enum TestGameFilter {
    /// The slugs asked for, or `nil` when no filter is set (run everything).
    static let requestedSlugs: Set<String>? = {
        // Method 1: env var (parallel-safe, preferred)
        if let envFilter = ProcessInfo.processInfo.environment["TEST_GAMES"],
           !envFilter.isEmpty {
            return Set(envFilter.split(separator: ",").map {
                String($0).trimmingCharacters(in: .whitespaces)
            })
        }

        // Method 2: file (not parallel-safe, fallback)
        let filterPath = "/tmp/sc-test-games.txt"
        if let content = try? String(contentsOfFile: filterPath, encoding: .utf8),
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Set(
                content.split(whereSeparator: { $0 == "," || $0.isWhitespace })
                    .map { String($0) }
                    .filter { !$0.isEmpty }
            )
        }

        return nil
    }()

    static let selectedGames: [GameInfo] = {
        let allGames = GameInfoProvider.shared.allGames()
        guard let slugs = requestedSlugs else { return allGames }
        return allGames.filter { slugs.contains($0.id) }
    }()

    /// Requested slugs that match no game. A typo would otherwise filter the
    /// parameterized test down to zero cases, which passes having run nothing.
    static var unknownSlugs: [String] {
        guard let slugs = requestedSlugs else { return [] }
        let known = Set(GameInfoProvider.shared.allGames().map(\.id))
        return slugs.subtracting(known).sorted()
    }
}

/// Reads values from a built wrapp's `Info.plist` for post-install assertions.
enum WrappInfo {

    /// Locate the built WrappPuppeteer.app bundle. Returns `nil` if not found.
    static func wrappPuppeteerBundle() -> URL? {
        let url = TestPaths.repoRoot
            .appendingPathComponent("DerivedData/Build/Products/Debug/WrappPuppeteer.app")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The outermost `.app` bundle containing `url`, if any.
    static func enclosingAppBundle(of url: URL) -> URL? {
        var bundle = URL(fileURLWithPath: "/")
        for component in url.pathComponents.dropFirst() {
            bundle.appendPathComponent(component)
            if component.hasSuffix(".app") { return bundle }
        }
        return nil
    }
}

/// Points a disk build at the game a wrapp has installed, as someone might
/// choose an installed game's folder instead of its disc, and expects it
/// turned down with `installedGameNotInstaller` before anything is copied,
/// by its bundle's `installed` signs. Run on a built wrapp before it is
/// deleted, for every source: its installed game is what such a folder
/// holds. A ScummVM wrapp holds only the copied disc, and its bundle turns
/// no installed copy down, so it has nothing to check; nor has a program
/// whose bundle names no installed signs yet (Webmaster, played from its
/// disc, whose installed folder looks just like it).
enum InstalledGameCheck {
    static func run(wrapp: URL, game: GameInfo, outcome: GameOutcome) async {
        guard WrappInfo.gameEngine(at: wrapp) != .scummvm, hasInstalledSigns(game),
              let installedGame = WrappInfo.gameExe(at: wrapp)?.deletingLastPathComponent() else {
            return
        }
        outcome.phase("checking installed game")

        let outputDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sc-installed-game-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDir) }

        // Its own bus, not EventBus.app: the test host's window follows
        // that, and would show this expected failure as its error screen.
        let bus = EventBus<AppEvent>()
        let recorder = RecordingEventSubscriber()
        await recorder.subscribe(to: bus)
        // A log context of its own, so its lines aren't another game's
        // build's untagged ones.
        let build = LogContext.$build.withValue(BuildLogContext()) {
            Task { @MainActor in
                let builder = DiskWrappBuilder(installerRunner: GameInstallerRunner(bus: bus), bus: bus)
                _ = try await builder.build(input: WrappBuildInput(disk1: installedGame, outputDir: outputDir))
            }
        }
        // It's turned down before the copy, so in moments.
        let completed = await recorder.waitForCompletion(timeout: 120)
        if !completed && recorder.failedError == nil {
            // Not turned down, and an installer is running: left alone it
            // carries on into the next game's test, waiting on a dialog.
            build.cancel()
            if let installer = recorder.resolvedInstaller?.exePath,
               let tempWrapp = WrappInfo.enclosingAppBundle(of: URL(fileURLWithPath: installer)) {
                await Wine(wrapp: tempWrapp).server.stop()
            }
            _ = await recorder.waitForCompletion(timeout: 60)
        }
        await recorder.unsubscribe(from: bus)

        let eventTrace = recorder.events.map { "\($0)" }.joined(separator: "\n")
        Attachment.record(Data(eventTrace.utf8), named: "installed-game-check-events-\(game.id).txt")

        outcome.expect(!completed && recorder.completedWrapp == nil,
                       "A build from \(game.id)'s installed game (\(installedGame.path)) made a wrapp")
        // Named, or not when another program's signs tie with its own.
        let turnedDown = if case .installedGameNotInstaller(let title) = recorder.failedError {
            title == nil || title == game.title
        } else {
            false
        }
        outcome.expect(turnedDown,
                       "A build from \(game.id)'s installed game failed with \(String(describing: recorder.failedError)), not installedGameNotInstaller")
    }

    /// Whether the game's bundle says how to tell an installed copy of it.
    /// A bundle that can't be read counts as saying so, so the check runs
    /// and fails rather than going quiet.
    private static func hasInstalledSigns(_ game: GameInfo) -> Bool {
        guard let manifest = TestPaths.manifests.first(where: { $0.id == game.program }) else { return true }
        return !manifest.installedSigns.isEmpty
    }
}

/// Invokes WrappPuppeteer as a subprocess to launch a wrapp and verify the
/// game quits cleanly. Returns the exit code from WrappPuppeteer.
enum AppPuppetRunner {
    @discardableResult
    /// `onWarning` hears each warning WrappPuppeteer gave
    /// (`WRAPP_PUPPETEER: warning:`): something to look into that doesn't
    /// fail the game, such as a splash screen it no longer recognises.
    ///
    /// `quitFromMenu` quits the game through its Quit menu item (⌘⌥Q) once
    /// at the menu, rather than its Exit button. Not in a VM.
    static func run(
        wrappURL: URL,
        game: GameInfo,
        quitFromMenu: Bool = false,
        testID: String? = nil,
        onWarning: @escaping (String) -> Void = { _ in }
    ) async throws -> Int32 {
        guard let bundle = WrappInfo.wrappPuppeteerBundle() else {
            throw TestError.wrappPuppeteerNotFound
        }
        let slug = game.id

        // A Wine game has to arm the helpers the wrapp arms for it — native
        // fullscreen, cursor lock and mode scaling as its launch and what it
        // draws with decide, and quit watch; nothing else would notice if they
        // didn't (the game still plays, in a window, or in a corner of the
        // screen). Every game arms puppet control, which WrappPuppeteer drives
        // it through; naming it here says so when it didn't, rather than
        // leaving WrappPuppeteer's failure to explain it.
        let requiredHelpers: [InProcessHelperReport.Helper]
        if WrappInfo.gameEngine(at: wrappURL)?.runsInWine == true {
            // As the wrapp decides, through the same call: what its launch
            // declares, or for a wrapp built before launches were recorded,
            // its .exe's imports (or the catalog, for a Big Fish .exe, whose
            // imports Armadillo hides).
            let launch = WrappInfo.settings(at: wrappURL)?.launch
            let gameExe = WrappInfo.gameExe(at: wrappURL)
            let declared = GameGraphicsAPI(declared: launch?.options["wine.graphics"])
            let graphicsAPI = declared ?? gameExe.map { GameGraphicsAPI(exeAt: $0, game: game) } ?? .unknown
            let armed = Wine.inProcessHelperVariables(gameExe: gameExe ?? URL(fileURLWithPath: "game.exe"), declared: graphicsAPI,
                                                      launch: launch, environment: [:])
            requiredHelpers = InProcessHelperReport.Helper.allCases.filter { armed[$0.variable] != nil } + [.puppetControl]
        } else {
            requiredHelpers = [.puppetControl]
        }
        // A game that starts Steam logs how far its sign-in got, so a stalled
        // one can be followed in the log.
        let requiredLines = WrappInfo.gameEngine(at: wrappURL)?.needsSteam == true
            ? [SteamSignInWatch.waitingMarker, SteamSignInWatch.signedInMarker] : []

        // `sc test integration --launcher`: launch it there instead.
        if let launcher = ExternalLauncher.current {
            return try await ExternalLaunch.run(through: launcher, puppeteer: bundle, wrappURL: wrappURL, gameSlug: slug,
                                                requiredHelpers: requiredHelpers, requiredLines: requiredLines,
                                                onWarning: onWarning)
        }

        let attempt = try await Self.launchAndCollect(
            appBundle: bundle,
            wrappURL: wrappURL,
            gameSlug: slug,
            attemptLabel: testID ?? (quitFromMenu ? "menu-quit" : "initial"),
            extraArguments: (quitFromMenu ? ["--quit-from-menu"] : []) + (testID.map { ["--test", $0] } ?? []),
            requiredHelpers: requiredHelpers,
            requiredLines: requiredLines,
            onWarning: onWarning
        )

        return attempt.exitCode
    }

    /// `sc test integration --keep-recordings`: keep every launch's screen
    /// recording, not only a failed or warned one's, and let it run longer.
    /// `sc` sets `TEST_RUNNER_KEEP_RECORDINGS`; xcodebuild drops the prefix.
    static var keepsRecordings: Bool { ProcessInfo.processInfo.environment["KEEP_RECORDINGS"] == "1" }

    /// `--screen-recording-limit` for WrappPuppeteer, when `sc` set one.
    static var recordingLimitArguments: [String] {
        ProcessInfo.processInfo.environment["RECORDING_LIMIT"].map { ["--screen-recording-limit", $0] } ?? []
    }

    private static func launchAndCollect(
        appBundle: URL,
        wrappURL: URL,
        gameSlug: String,
        attemptLabel: String,
        extraArguments: [String] = [],
        requiredHelpers: [InProcessHelperReport.Helper],
        requiredLines: [String],
        onWarning: (String) -> Void
    ) async throws -> (exitCode: Int32, pid: Int32) {
        let launchTime = Date()
        // WrappPuppeteer isn't this process's child, so its exit status can't
        // be read from here: it writes it to this file instead.
        let exitCodeFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("wrapp-puppeteer-exit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: exitCodeFile) }
        // The whole screen as the game starts, if WrappPuppeteer has Screen
        // Recording: kept, as an attachment, when the launch fails or
        // WrappPuppeteer warns (a splash screen it no longer recognises is
        // only seen there), or always with `--keep-recordings`.
        // WrappPuppeteer's whole log, as a file: the system log isn't
        // readable by a standard user, as a background login's often is.
        let puppeteerLogFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("wrapp-puppeteer-log-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: puppeteerLogFile) }
        let screenRecording = FileManager.default.temporaryDirectory
            .appendingPathComponent("wrapp-puppeteer-screen-\(UUID().uuidString).mp4")
        // The same, with what happened marked in it.
        let annotatedRecording = screenRecording.deletingPathExtension().appendingPathExtension("mov")
        // What the run came to, as WrappPuppeteer writes it (`ProgramTestResult`).
        let resultFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("wrapp-puppeteer-result-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: resultFile) }
        defer {
            try? FileManager.default.removeItem(at: screenRecording)
            try? FileManager.default.removeItem(at: annotatedRecording)
        }
        do {
            let (observedExitCode, pid) = try await Self.launchViaLaunchServices(
                appBundle: appBundle,
                // So a stopped or crashed test run takes the puppeteer, and the
                // wrapp it's driving, down with it.
                arguments: [wrappURL.path, "--max-runtime", String(Int(Self.maxRuntime)), "--exit-code-file", exitCodeFile.path,
                            "--result-file", resultFile.path,
                            "--parent-pid", String(getpid()), "--screen-recording", screenRecording.path]
                    + recordingLimitArguments + extraArguments,
                // Muted unless the run says otherwise (`sc test integration --sound`).
                environment: ["SECOND_CHANCE_LOG_FILE": puppeteerLogFile.path,
                              WrappMute.variable: ProcessInfo.processInfo.environment[WrappMute.variable] ?? "1"],
                exitCodeFile: exitCodeFile
            )

            let logData = SystemLogReader.puppeteerLog(file: puppeteerLogFile)
            // The game runs in its own process inside the wrapp, which keeps
            // a log of its own for each launch.
            let gameLogData = SystemLogReader.gameLog(slug: gameSlug, since: launchTime)
            attachScreenshots(loggedIn: String(decoding: logData, as: UTF8.self), gameSlug: gameSlug, attemptLabel: attemptLabel)
            attachFailureCaptures(loggedIn: String(decoding: logData, as: UTF8.self), gameSlug: gameSlug, attemptLabel: attemptLabel)
            var warned = false
            let result: ProgramTestResult?
            do {
                result = try ProgramTestResult.read(from: resultFile)
            } catch {
                result = nil
                TestConsole.echo(Data("WrappPuppeteer wrote no result (\(error.localizedDescription)); judging the run from its log\n".utf8),
                                 title: "WrappPuppeteer result (\(attemptLabel)) — \(gameSlug)")
            }
            try judge(puppeteerLog: logData, gameLog: gameLogData, result: result, exitCode: observedExitCode, gameSlug: gameSlug,
                      attemptLabel: attemptLabel, requiredHelpers: requiredHelpers, requiredLines: requiredLines) { warning in
                warned = true
                onWarning(warning)
            }
            if warned || keepsRecordings {
                attachScreenRecording(annotatedRecording, else: screenRecording, gameSlug: gameSlug, attemptLabel: attemptLabel)
            }
            return (exitCode: observedExitCode, pid: pid)
        } catch {
            attachScreenRecording(annotatedRecording, else: screenRecording, gameSlug: gameSlug, attemptLabel: attemptLabel)
            throw error
        }
    }

    /// Judge a run from WrappPuppeteer's result and log and the game's log
    /// (compact lines, as `SystemLogReader` gives them), attaching and
    /// echoing both. Throws the reason a run failed; a local run and one
    /// through a launcher (`ExternalLaunch`) are judged alike. Without a
    /// result (a launcher's run, or a WrappPuppeteer from before results),
    /// its log's `WRAPP_PUPPETEER:` lines say how it went.
    static func judge(
        puppeteerLog logData: Data,
        gameLog gameLogData: Data,
        result: ProgramTestResult? = nil,
        exitCode observedExitCode: Int32,
        gameSlug: String,
        attemptLabel: String,
        requiredHelpers: [InProcessHelperReport.Helper],
        requiredLines: [String] = [],
        onWarning: (String) -> Void = { _ in }
    ) throws {
        guard !logData.isEmpty else {
            throw NSError(
                domain: "AppPuppetRunner",
                code: Int(observedExitCode),
                userInfo: [
                    NSLocalizedDescriptionKey: "WrappPuppeteer produced no logs (exit code: \(observedExitCode), attempt: \(attemptLabel))"
                ]
            )
        }

        Attachment.record(logData, named: "wrapp-puppeteer-\(attemptLabel)-\(gameSlug).txt")
        for warning in result?.warnings ?? warnings(in: String(decoding: logData, as: UTF8.self)) { onWarning(warning) }
        TestConsole.echo(logData, title: "WrappPuppeteer log (\(attemptLabel)) — \(gameSlug)")

        if !gameLogData.isEmpty {
            Attachment.record(gameLogData, named: "game-\(attemptLabel)-\(gameSlug).txt")
            TestConsole.echo(gameLogData, title: "Game log (\(attemptLabel)) — \(gameSlug)")
        }

        let gameLog = String(decoding: gameLogData, as: UTF8.self)
        // Steam held the launch on its "playing on another computer"
        // question: the puppeteer only sees a game that never appeared.
        if gameLog.contains(SteamLogs.playingElsewhereMarker) {
            throw NSError(
                domain: "AppPuppetRunner",
                code: Int(observedExitCode),
                userInfo: [NSLocalizedDescriptionKey: "Steam wouldn't start the game: the Steam account was playing a game on another computer, "
                    + "and Steam asked whether to stop it there (attempt: \(attemptLabel)). Stop the other game and run this one again."]
            )
        }

        // The wrapp's own verdict on the game's exit says more than the
        // puppeteer's, which only sees the game gone or the wrapp still open.
        if let verdict = gameLog.components(separatedBy: "\n").first(where: { $0.contains(GameQuitCheck.failureMarker) }),
           let range = verdict.range(of: GameQuitCheck.failureMarker) {
            throw NSError(
                domain: "AppPuppetRunner",
                code: Int(observedExitCode),
                userInfo: [NSLocalizedDescriptionKey: "The game quit unexpectedly\(verdict[range.upperBound...]) (attempt: \(attemptLabel))"]
            )
        }

        // A game that exited non-zero with nothing to say it quit cleanly is
        // reported to the player as a failure, even when the puppeteer quit
        // it from its menu: the Her games that exit 1 on a clean quit and
        // aren't judged by their log were (SECOND-CHANCE-R).
        if let verdict = gameLog.components(separatedBy: "\n").first(where: { $0.contains(GameQuitCheck.badExitMarker) }),
           let range = verdict.range(of: "■ ") {
            throw NSError(
                domain: "AppPuppetRunner",
                code: Int(observedExitCode),
                userInfo: [NSLocalizedDescriptionKey: "The wrapp reported the game's exit as a failure: \(verdict[range.upperBound...]) (attempt: \(attemptLabel))"]
            )
        }

        if let result {
            if let data = try? JSONEncoder().encode(result) {
                Attachment.record(data, named: "wrapp-puppeteer-result-\(attemptLabel)-\(gameSlug).json")
            }
            guard result.outcome == "passed" else {
                let stage = result.failedStage.map { " at its \($0) stage" } ?? ""
                let reason = result.reason ?? (result.outcome == "forced-quit" ? "the game had to be force-quit" : result.outcome)
                throw NSError(
                    domain: "AppPuppetRunner",
                    code: Int(observedExitCode),
                    userInfo: [NSLocalizedDescriptionKey: "WrappPuppeteer failed\(stage): \(reason) (exit code: \(observedExitCode), attempt: \(attemptLabel))"]
                )
            }
        } else if let logText = String(data: logData, encoding: .utf8) {
            let runSucceeded = logText.contains("WRAPP_PUPPETEER: run_succeeded")

            if !runSucceeded {
                let failureMarker = "WRAPP_PUPPETEER: run_failed: "
                let reason = logText.components(separatedBy: "\n")
                    .last(where: { $0.contains(failureMarker) })?
                    .components(separatedBy: failureMarker).last
                let description = reason.map { "WrappPuppeteer failed: \($0) (exit code: \(observedExitCode), attempt: \(attemptLabel))" }
                    ?? "WrappPuppeteer did not emit success marker (exit code: \(observedExitCode), attempt: \(attemptLabel))"
                throw NSError(
                    domain: "AppPuppetRunner",
                    code: Int(observedExitCode),
                    userInfo: [NSLocalizedDescriptionKey: description]
                )
            }
        } else {
            throw NSError(
                domain: "AppPuppetRunner",
                code: Int(observedExitCode),
                userInfo: [
                    NSLocalizedDescriptionKey: "WrappPuppeteer logs were not UTF-8 decodable (exit code: \(observedExitCode), attempt: \(attemptLabel))"
                ]
            )
        }

        // Checked after the puppeteer's own verdict, which says more when the
        // game didn't get as far as its window at all.
        let unarmed = requiredHelpers.filter { !gameLog.contains($0.armedMarker) }
        if !unarmed.isEmpty {
            throw NSError(
                domain: "AppPuppetRunner",
                code: Int(observedExitCode),
                userInfo: [NSLocalizedDescriptionKey: "\(unarmed.map(\.name).joined(separator: " and ")) never armed in the game "
                    + "(no \"\(unarmed[0].armedMarker)\" in the wrapp's log, attempt: \(attemptLabel))"]
            )
        }

        if let missing = requiredLines.first(where: { !gameLog.contains($0) }) {
            throw NSError(
                domain: "AppPuppetRunner",
                code: Int(observedExitCode),
                userInfo: [NSLocalizedDescriptionKey: "The wrapp's log has no \"\(missing)\" line (attempt: \(attemptLabel))"]
            )
        }

        let exitCodeSummary = "WrappPuppeteer exit code (\(attemptLabel)) for \(gameSlug): \(observedExitCode)\n"
        Attachment.record(
            Data(exitCodeSummary.utf8),
            named: "wrapp-puppeteer-exit-code-\(attemptLabel)-\(gameSlug).txt"
        )
    }

    /// What WrappPuppeteer warned about, from its `WRAPP_PUPPETEER: warning:`
    /// lines, in order.
    static func warnings(in log: String) -> [String] {
        let marker = "WRAPP_PUPPETEER: warning: "
        return log.components(separatedBy: "\n").compactMap { line in
            line.range(of: marker).map { String(line[$0.upperBound...]).trimmingCharacters(in: .whitespaces) }
        }
    }

    /// The paths of the screenshots WrappPuppeteer logs, with 📸, when a run
    /// goes wrong: the game window, and the whole screen when it has Screen
    /// Recording.
    static func screenshotPaths(in log: String) -> [String] {
        log.components(separatedBy: "\n").compactMap { line in
            guard let marker = line.range(of: "📸 ") else { return nil }
            let path = line[marker.upperBound...].components(separatedBy: ": ").last?
                .trimmingCharacters(in: .whitespaces) ?? ""
            return path.hasPrefix("/") && path.hasSuffix(".png") ? path : nil
        }
    }

    /// Attach the run's screen recording: the `.mov` with what happened
    /// marked (`annotated`) when WrappPuppeteer made one, else the plain one.
    /// Nothing when WrappPuppeteer had no Screen Recording, so made none.
    private static func attachScreenRecording(_ annotated: URL, else plain: URL, gameSlug: String, attemptLabel: String) {
        let file = FileManager.default.fileExists(atPath: annotated.path) ? annotated : plain
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            Attachment.record(try Data(contentsOf: file), named: "screen-recording-\(attemptLabel)-\(gameSlug).\(file.pathExtension)")
        } catch {
            Attachment.record(Data("Couldn't read \(file.path): \(error.localizedDescription)\n".utf8),
                              named: "screen-recording-\(attemptLabel)-\(gameSlug).txt")
        }
    }

    /// Attach the screenshots the run logged, as they're otherwise left in
    /// the test Mac's /tmp. Only for a run on this Mac: a run in a VM leaves
    /// them in the VM.
    private static func attachScreenshots(loggedIn log: String, gameSlug: String, attemptLabel: String) {
        for path in screenshotPaths(in: log) {
            let url = URL(fileURLWithPath: path)
            do {
                let data = try Data(contentsOf: url)
                Attachment.record(data, named: "screenshot-\(attemptLabel)-\(gameSlug)-\(url.lastPathComponent)")
            } catch {
                Attachment.record(Data("Couldn't read \(path): \(error.localizedDescription)\n".utf8),
                                  named: "screenshot-\(attemptLabel)-\(gameSlug)-\(url.lastPathComponent).txt")
            }
        }
    }

    /// The paths a failed run logged after `marker` (`🧵 ` for thread
    /// stacks, `📦 ` for a diagnostics bundle: WrappPuppeteer's
    /// `FailureCapture`).
    static func capturedPaths(in log: String, marker: String) -> [String] {
        log.components(separatedBy: "\n").compactMap { line in
            guard let found = line.range(of: marker) else { return nil }
            let path = line[found.upperBound...].components(separatedBy: ": ").last?
                .trimmingCharacters(in: .whitespaces) ?? ""
            return path.hasPrefix("/") ? path : nil
        }
    }

    /// Attach what a failed run caught of the wrapp and the game before
    /// force quitting them: their stacks, and the diagnostics bundle's
    /// summary and any lock cycle it found (the whole bundle stays in
    /// `~/Library/Logs/SecondChance/diagnostics`, named in the attachment).
    private static func attachFailureCaptures(loggedIn log: String, gameSlug: String, attemptLabel: String) {
        var files = capturedPaths(in: log, marker: "🧵 ").map { URL(fileURLWithPath: $0) }
        for bundle in capturedPaths(in: log, marker: "📦 ") {
            let folder = URL(fileURLWithPath: bundle, isDirectory: true)
            Attachment.record(Data("\(bundle)\n".utf8), named: "diagnostics-bundle-\(attemptLabel)-\(gameSlug).txt")
            files += ["summary.txt", "lock-cycle.txt"].map { folder.appendingPathComponent($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        for file in files {
            do {
                let name = file.deletingLastPathComponent().lastPathComponent + "-" + file.lastPathComponent
                Attachment.record(try Data(contentsOf: file), named: "failure-\(attemptLabel)-\(gameSlug)-\(name)")
            } catch {
                Attachment.record(Data("Couldn't read \(file.path): \(error.localizedDescription)\n".utf8),
                                  named: "failure-\(attemptLabel)-\(gameSlug)-\(file.lastPathComponent).txt")
            }
        }
    }

    /// The most a WrappPuppeteer run may take (`--max-runtime`), above its
    /// phases' own limits added up; the test gives up on it a little after.
    static let maxRuntime: TimeInterval = 2700

    /// Wait for `pid` to exit, then read the exit code it wrote to
    /// `exitCodeFile`. 1 when it wrote none (it was killed), or when it is
    /// still running well past `maxRuntime`, in which case it is killed.
    private static func waitForProcessExitCode(pid: Int32, exitCodeFile: URL) -> Int32 {
        guard waitForProcessExit(pid: pid, timeout: maxRuntime + 120) else {
            kill(pid, SIGTERM)
            return 1
        }
        guard let text = try? String(contentsOf: exitCodeFile, encoding: .utf8),
              let code = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return 1 }
        return code
    }

    /// Whether `pid` exited within `timeout`; true too if it had already gone.
    private static func waitForProcessExit(pid: Int32, timeout: TimeInterval) -> Bool {
        let kqueueDescriptor = Darwin.kqueue()
        guard kqueueDescriptor >= 0 else { return true }
        defer { Darwin.close(kqueueDescriptor) }

        var exitEventRegistration = kevent()
        exitEventRegistration.ident = UInt(pid)
        exitEventRegistration.filter = Int16(EVFILT_PROC)
        exitEventRegistration.flags = UInt16(EV_ADD) | UInt16(EV_ONESHOT)
        exitEventRegistration.fflags = UInt32(NOTE_EXIT)

        let registerResult = withUnsafePointer(to: exitEventRegistration) {
            keventCall(kqueueDescriptor, $0, 1, nil, 0, nil)
        }
        // ESRCH: it exited before the registration.
        guard registerResult >= 0 else { return true }

        let deadline = Date().addingTimeInterval(timeout)
        var exitEvent = kevent()
        while true {
            let remaining = max(0, deadline.timeIntervalSinceNow)
            var wait = timespec(tv_sec: Int(remaining), tv_nsec: 0)
            let waitResult = withUnsafeMutablePointer(to: &exitEvent) { event in
                withUnsafePointer(to: &wait) { keventCall(kqueueDescriptor, nil, 0, event, 1, $0) }
            }
            if waitResult == 1 { return true }
            if waitResult == -1 && Darwin.errno == EINTR { continue }
            if waitResult == 0 { return false }
            return true
        }
    }

    /// Launch WrappPuppeteer through LaunchServices, as an app of its own. It
    /// needs no permissions (the wrapp and the game capture and click their
    /// own windows), so this is only how it has always run: its own process,
    /// found by pid for its log, and stopped with the test by `--parent-pid`.
    private static func launchViaLaunchServices(appBundle: URL, arguments: [String], environment: [String: String] = [:],
                                                exitCodeFile: URL) async throws -> (exitCode: Int32, pid: Int32) {
        let launchRequestTime = Date()
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = arguments
        // An app opened this way gets these and not the opener's, and passes
        // none on to the apps it opens: the wrapp keeps its own launch log.
        config.environment = environment
        config.activates = false
        config.createsNewApplicationInstance = true

        let app = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<NSRunningApplication, Error>) in
            NSWorkspace.shared.openApplication(at: appBundle, configuration: config) { runningApp, error in
                if let error {
                    cont.resume(throwing: error)
                } else if let app = runningApp {
                    cont.resume(returning: app)
                } else {
                    cont.resume(throwing: NSError(domain: NSCocoaErrorDomain, code: 0))
                }
            }
        }

        let pid = try await resolveValidProcessIdentifier(
            for: app,
            appBundle: appBundle,
            launchRequestTime: launchRequestTime
        )

        // waitpid only works on child processes; NSWorkspace parents to launchd so we
        // use kqueue NOTE_EXIT instead, which works on any process we can observe,
        // but says nothing of its exit status: that comes from the file.
        let exitCode = await Blocking.run {
            waitForProcessExitCode(pid: pid, exitCodeFile: exitCodeFile)
        }
        return (exitCode: exitCode, pid: pid)
    }

    private static func resolveValidProcessIdentifier(
        for launchedApp: NSRunningApplication,
        appBundle: URL,
        launchRequestTime: Date
    ) async throws -> Int32 {
        if launchedApp.processIdentifier > 0 {
            return launchedApp.processIdentifier
        }

        guard let bundleIdentifier = Bundle(url: appBundle)?.bundleIdentifier else {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "WrappPuppeteer bundle identifier is missing"]
            )
        }

        let deadline = Date().addingTimeInterval(5)
        let launchDateThreshold = launchRequestTime.addingTimeInterval(-1)

        while Date() < deadline {
            let runningCandidates = NSRunningApplication
                .runningApplications(withBundleIdentifier: bundleIdentifier)
                .filter { $0.processIdentifier > 0 && !$0.isTerminated }
                .sorted {
                    ($0.launchDate ?? .distantPast) > ($1.launchDate ?? .distantPast)
                }

            if let matchedCandidate = runningCandidates.first(where: {
                guard let launchDate = $0.launchDate else { return true }
                return launchDate >= launchDateThreshold
            }) ?? runningCandidates.first {
                return matchedCandidate.processIdentifier
            }

            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        throw NSError(
            domain: NSCocoaErrorDomain,
            code: 0,
            userInfo: [
                NSLocalizedDescriptionKey: "WrappPuppeteer launched with invalid PID: \(launchedApp.processIdentifier)"
            ]
        )
    }
}

enum TestError: Error, LocalizedError {
    case wrappPuppeteerNotFound

    var errorDescription: String? {
        switch self {
        case .wrappPuppeteerNotFound:
            return "WrappPuppeteer.app not found in DerivedData — it builds as a SecondChanceTests dependency, so this means the build did not complete"
        }
    }
}

// MARK: - WrappInfo plist readers

extension WrappInfo {
    /// Read the raw Info.plist dictionary from a wrapp `.app`.
    static func readPlist(at wrappPath: URL) throws -> [String: Any] {
        let plistPath = WrappLayout(app: wrappPath).infoPlist
        guard FileManager.default.fileExists(atPath: plistPath.path) else {
            throw NSError(domain: "WrappInfo", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Info.plist not found at \(plistPath.path)"
            ])
        }
        let data = try Data(contentsOf: plistPath)
        guard let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw NSError(domain: "WrappInfo", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Info.plist is not a valid dictionary"
            ])
        }
        return plist
    }

    /// The `GameExePath` value from the wrapp's Info.plist (the exe path the
    /// wrapp was configured to launch).
    static func gameExePath(at wrappPath: URL) throws -> String? {
        let plist = try readPlist(at: wrappPath)
        return plist["GameExePath"] as? String
    }

    /// The wrapp's AppSettings.plist; nil when it has none it can read.
    static func settings(at wrappPath: URL) -> WrappSettings? {
        try? WrappSettings(of: WrappLayout(app: wrappPath))
    }

    /// The game's slug from the wrapp's AppSettings.plist.
    static func gameSlug(at wrappPath: URL) throws -> String? {
        settings(at: wrappPath)?.gameSlug
    }

    /// The program the wrapp's launch starts, in the wrapp: a Wine or DOSBox
    /// program on its C:, or a ScummVM game's data folder; nil for a wrapp
    /// with no settings, or a launch whose program isn't in it (Steam's).
    static func gameExe(at wrappPath: URL) -> URL? {
        guard let launch = settings(at: wrappPath)?.launch else { return nil }
        // Steam's and Big Fish's launches name the program they start.
        return WrappLayout(app: wrappPath).location(launch.startedProgram, places: .shipped)
    }

    /// The game's engine from the wrapp's AppSettings.plist.
    static func gameEngine(at wrappPath: URL) -> GameInfo.GameEngine? {
        settings(at: wrappPath)?.engine
    }
}
