import Foundation
import Testing
@testable import SecondChance

/// The integration tests' side of the external launcher's protocol
/// (docs/testing.md#launching-somewhere-else). A launch itself needs a
/// launcher (one that launches in a VM); these check what's asked and what's read back.
@Suite("External launcher")
struct ExternalLauncherTests {
    @Test("What a launcher lacks is read from its JSON, and a VM's lack of OpenGL is seen")
    func capabilities() throws {
        let vm = try #require(ExternalLauncher.parseCapabilities(Data(#"{"name":"VM sc-sequoia","lacks":["hardware-opengl"]}"#.utf8)))
        #expect(vm.lacks(ExternalLauncher.Capabilities.hardwareOpenGL))
        #expect(vm.label == "VM sc-sequoia")
        let bare = try #require(ExternalLauncher.parseCapabilities(Data("{}".utf8)))
        #expect(!bare.lacks(ExternalLauncher.Capabilities.hardwareOpenGL))
        #expect(bare.label == "the launcher's machine")
        #expect(ExternalLauncher.parseCapabilities(Data("not json".utf8)) == nil)
    }

    @Test("A launch is asked for with the wrapp, WrappPuppeteer, the game and where to put the results, its arguments after --")
    func launchArguments() {
        let arguments = ExternalLauncher.launchArguments(
            wrapp: URL(fileURLWithPath: "/w/Old Clock.app"), puppeteer: URL(fileURLWithPath: "/p/WrappPuppeteer.app"), gameSlug: "old-clock",
            out: URL(fileURLWithPath: "/o"), steamSignIn: nil, puppeteerArguments: ["--max-runtime", "2700"])
        #expect(arguments == ["launch", "--wrapp", "/w/Old Clock.app", "--puppeteer", "/p/WrappPuppeteer.app", "--game", "old-clock",
                              "--out", "/o", "--", "--max-runtime", "2700"])
        let steam = ExternalLauncher.launchArguments(
            wrapp: URL(fileURLWithPath: "/w.app"), puppeteer: URL(fileURLWithPath: "/p.app"), gameSlug: "g",
            out: URL(fileURLWithPath: "/o"), steamSignIn: URL(fileURLWithPath: "/s"), puppeteerArguments: [])
        #expect(steam.contains("--steam-sign-in") && steam.last == "--")
    }

    @Test("The command is split into words by a shell, the request's words passed whole")
    func shellWords() throws {
        let process = ExternalLauncher(command: "printf '%s|'").process(["launch", "a b", "it's"])
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(output == "launch|a b|it's|")
    }

    @Test("A launch's results are read from its folder, and one without an exit code fails")
    func readOutcome() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("launcher-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(throws: ExternalLaunch.Failure.self) { try ExternalLaunch.read(out) }
        try "3\n".write(to: out.appendingPathComponent("exit-code"), atomically: true, encoding: .utf8)
        let outcome = try ExternalLaunch.read(out)
        #expect(outcome.exitCode == 3)
        #expect(outcome.diagnostics == nil)
        #expect(outcome.puppeteerLog.isEmpty)
    }
}
