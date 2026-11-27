//
//  ExternalLauncher.swift
//  SecondChanceTests
//
//  The launch-and-quit somewhere other than this Mac's screen
//  (`sc test integration --launcher <command>`): the game is built here as
//  usual, then the launcher is handed the wrapp and WrappPuppeteer, runs the
//  launch wherever it runs things (`run-in vm-launch`, a tart VM), and
//  brings back WrappPuppeteer's exit code and logs, which are judged exactly
//  as a local run's are (`AppPuppetRunner.judge`).
//  docs/testing.md#launching-somewhere-else has the protocol.

import Foundation
import Testing
@testable import ProcessKit
@testable import SecondChance
@testable import SecondChanceKit
@testable import WindowsFormats
@testable import WineKit
import GameCatalog

/// The command `--launcher` named, run through a shell with the request's
/// words after it.
struct ExternalLauncher: Sendable {
    let command: String

    /// Set when `sc test integration --launcher` runs the suite: it passes
    /// `TEST_RUNNER_LAUNCHER`, and xcodebuild drops the prefix.
    static let current: ExternalLauncher? = {
        guard let command = ProcessInfo.processInfo.environment["LAUNCHER"], !command.isEmpty else { return nil }
        return ExternalLauncher(command: command)
    }()

    /// What the launcher says of where it launches: `capabilities` prints
    /// `{"name": "VM sc-sequoia", "lacks": ["hardware-opengl"]}`.
    struct Capabilities: Decodable, Sendable, Equatable {
        var name: String?
        var lacks: [String]?

        static let hardwareOpenGL = "hardware-opengl"

        func lacks(_ capability: String) -> Bool { lacks?.contains(capability) == true }
        var label: String { name ?? "the launcher's machine" }
    }

    /// Asked once, the first time a launch needs it. A launcher that can't
    /// answer is taken to lack nothing; its launches will say what's wrong.
    static let capabilities: Capabilities = {
        guard let launcher = current else { return Capabilities() }
        do {
            let result = try launcher.collect(["capabilities"])
            if result.status == 0, let parsed = parseCapabilities(result.output) { return parsed }
            console("`\(launcher.command) capabilities` said nothing usable (exit \(result.status)); assuming it lacks nothing")
        } catch {
            console("Couldn't ask \(launcher.command) what it lacks: \(error.localizedDescription)")
        }
        return Capabilities()
    }()

    static func parseCapabilities(_ data: Data) -> Capabilities? {
        try? JSONDecoder().decode(Capabilities.self, from: data)
    }

    /// Why this game can't be launch-tested where the launcher launches, if
    /// it can't. A VM's GPU has Metal but no hardware OpenGL, so Wine's
    /// Direct3D gets no rendering context and the game quits before drawing
    /// anything: a result about the VM, not the game. The build was still
    /// tested.
    static func launchSkipReason(wrappURL: URL) -> String? {
        guard current != nil else { return nil }
        return skipReason(wrappURL: wrappURL, capabilities: capabilities)
    }

    static func skipReason(wrappURL: URL, capabilities: Capabilities) -> String? {
        guard capabilities.lacks(Capabilities.hardwareOpenGL),
              WrappInfo.gameEngine(at: wrappURL)?.runsInWine == true,
              let exe = WrappInfo.gameExe(at: wrappURL),
              GameGraphicsAPI(exeAt: exe) == .direct3D else { return nil }
        return "draws with Direct3D, which \(capabilities.label) can't render (it has no hardware OpenGL); the build was tested, the launch wasn't"
    }

    /// Why nothing launched on this Mac's screen could come to the front,
    /// if so. With a launcher the game launches elsewhere, so this Mac's
    /// screen doesn't matter.
    static func screenBlockedReason() -> String? {
        current == nil ? ScreenState.blockedReason() : nil
    }

    /// The request's words for one launch.
    static func launchArguments(wrapp: URL, puppeteer: URL, gameSlug: String, out: URL, steamSignIn: URL?,
                                puppeteerArguments: [String]) -> [String] {
        ["launch", "--wrapp", wrapp.path, "--puppeteer", puppeteer.path, "--game", gameSlug, "--out", out.path]
            + (steamSignIn.map { ["--steam-sign-in", $0.path] } ?? [])
            + ["--"] + puppeteerArguments
    }

    /// The command through a shell, which splits it into words as a person
    /// would type it, with `arguments` after it.
    func process(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "\(command) \"$@\"", "sh"] + arguments
        process.standardInput = FileHandle.nullDevice
        return process
    }

    private func collect(_ arguments: [String]) throws -> (status: Int32, output: Data) {
        let process = process(arguments)
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}

/// One launch through the launcher, and its judging.
enum ExternalLaunch {
    /// What went wrong before there was a result to judge.
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// What a launch brought back, read from its `--out` folder.
    struct Outcome: Sendable {
        let exitCode: Int32
        let puppeteerLog: Data
        let gameLog: Data
        let diagnostics: Data?
    }

    /// Launch `wrappURL` with WrappPuppeteer through `launcher` and judge the
    /// result as `AppPuppetRunner` judges a local run. Returns WrappPuppeteer's
    /// exit code.
    static func run(through launcher: ExternalLauncher, puppeteer: URL, wrappURL: URL, gameSlug: String,
                    requiredHelpers: [InProcessHelperReport.Helper], requiredLines: [String] = [],
                    onWarning: (String) -> Void) async throws -> Int32 {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("sc-launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let usesSteam = WrappInfo.gameEngine(at: wrappURL)?.needsSteam == true
        let steamStore = SteamSessionStore()
        if usesSteam && !steamStore.hasSession {
            throw Failure(description: "This game launches through Steam, and there's no saved Steam sign-in on this Mac to carry to the launcher. "
                + "Build a Steam game from the app first.")
        }
        let arguments = ExternalLauncher.launchArguments(
            wrapp: wrappURL, puppeteer: puppeteer, gameSlug: gameSlug, out: out,
            steamSignIn: usesSteam ? steamStore.root : nil,
            puppeteerArguments: ["--max-runtime", String(Int(AppPuppetRunner.maxRuntime))])
        // The launch blocks, so it's off the test's task; what it brings back
        // is recorded and judged here, where attachments reach the test.
        let status = try await Task.detached(priority: .userInitiated) { () throws -> Int32 in
            let process = launcher.process(arguments)
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }.value
        guard status == 0 else {
            throw Failure(description: "`\(launcher.command) launch` failed (exit \(status)) for \(gameSlug); its own output above says why")
        }
        let outcome = try read(out)
        let label = "launcher-" + (ExternalLauncher.capabilities.name ?? "external").replacingOccurrences(of: " ", with: "-")
        if let diagnostics = outcome.diagnostics {
            Attachment.record(diagnostics, named: "diagnostics-\(label)-\(gameSlug).tar")
        }
        if usesSteam, let note = saveSteamSignInBack(from: out.appendingPathComponent("steam-sign-in")) { console(note) }
        try AppPuppetRunner.judge(puppeteerLog: outcome.puppeteerLog, gameLog: outcome.gameLog, exitCode: outcome.exitCode,
                                  gameSlug: gameSlug, attemptLabel: label, requiredHelpers: requiredHelpers,
                                  requiredLines: requiredLines, onWarning: onWarning)
        return outcome.exitCode
    }

    /// The `--out` folder: `exit-code` must be there; the logs are
    /// `log show --style ndjson`, empty when missing.
    static func read(_ out: URL) throws -> Outcome {
        let text = (try? String(contentsOf: out.appendingPathComponent("exit-code"), encoding: .utf8)) ?? ""
        guard let exitCode = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw Failure(description: "The launcher finished without writing WrappPuppeteer's exit code to \(out.path)/exit-code")
        }
        func data(_ name: String) -> Data { (try? Data(contentsOf: out.appendingPathComponent(name))) ?? Data() }
        let diagnostics = data("diagnostics.tar")
        return Outcome(exitCode: exitCode,
                       puppeteerLog: Data(SystemLogReader.compactLines(fromNDJSON: data("puppeteer.ndjson")).utf8),
                       gameLog: Data(SystemLogReader.compactLines(fromNDJSON: data("game.ndjson")).utf8),
                       diagnostics: diagnostics.isEmpty ? nil : diagnostics)
    }

    // MARK: - Steam

    /// Steam can replace the token when it signs in. If the launch's Steam
    /// saved a newer session than this Mac's, bring it back through
    /// `SteamSessionStore.capture`, with its lock and newer-wins rule, so the
    /// copy here isn't left holding a token Steam has retired. `brought` is
    /// the sign-in store the launcher brought back (`<out>/steam-sign-in`).
    /// Returns what to tell the person running the tests, if anything.
    static func saveSteamSignInBack(from brought: URL) -> String? {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("sc-launch-steam-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            let launched = SteamSessionStore(root: brought)
            let local = SteamSessionStore()
            let token = SteamSessionStore.tokenFile
            guard launched.hasSession,
                  try Data(contentsOf: launched.sessionDir.appendingPathComponent(token))
                    != Data(contentsOf: local.sessionDir.appendingPathComponent(token)) else { return nil }
            // capture reads a prefix: the session's files where a prefix has
            // them, and AutoLoginUser in user.reg.
            let prefix = temp.appendingPathComponent("prefix")
            for file in SteamSessionStore.files {
                let target = prefix.appendingPathComponent(file)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: launched.sessionDir.appendingPathComponent(file), to: target)
            }
            let fragment = try String(contentsOf: launched.registryFragment, encoding: .utf8)
            guard let line = fragment.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("\"\(SteamSessionStore.registryValue)\"=") }) else {
                return "The launch's Steam saved a new sign-in, but it names no account, so it wasn't brought back"
            }
            try "\(SteamSessionStore.registrySection) 0\n\(line)\n".write(to: prefix.appendingPathComponent("user.reg"), atomically: true, encoding: .utf8)
            let result = try local.capture(from: prefix, signedIn: true)
            return "The launch's Steam replaced its token; brought the new sign-in back: \(result)"
        } catch {
            return "Couldn't check the launch's Steam sign-in against this Mac's: \(error.localizedDescription)"
        }
    }
}

private func console(_ message: String) {
    print("[launcher] \(message)")
    fflush(stdout)
}
