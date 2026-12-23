import Foundation
import GameCatalog
@testable import SecondChanceKit
import Testing

@Suite("Big Fish Game Manager")
struct BigFishGameManagerTests {
    /// White Wolf's bfgstate.xml as the Game Manager wrote it (paths as Wine sees them).
    static let whiteWolfState = """
    \u{FEFF}<?xml version="1.0" encoding="utf-8" ?><state>
    \t<installerVersion>1.3.0.8</installerVersion>
    \t<name>Nancy Drew: The White Wolf of Icicle Creek</name>
    \t<executablePath>C:\\Program Files (x86)\\Nancy Drew - The White Wolf of Icicle Creek\\wqxgxgg.exe</executablePath>
    \t<productID>F2435T1L1</productID>
    \t<trialLength>3600</trialLength>
    \t<trialLengthDays/>
    \t<state>5</state>
    </state>
    """

    @Test(arguments: [
        (5, BigFishGameStatus.Phase.ready),
        (0, .waiting), (3, .waiting), (10, .waiting),
        (7, .downloadFailed), (13, .downloadFailed),
        (9, .installFailed),
        (8, .activationFailed), (20, .activationFailed),
        (18, .activating),
        (17, .failed), (21, .failed),
    ])
    func readsTheGameManagersStates(state: Int, phase: BigFishGameStatus.Phase) {
        #expect(BigFishGameStatus(state: state).phase == phase)
    }

    @Test func anErrorThePageShowedFailsTheStepItWasOn() {
        // Activation's codes, whatever the state says.
        #expect(BigFishGameStatus(state: 4, installProgress: 40, pageError: "803").phase == .activationFailed)
        #expect(BigFishGameStatus(state: 1, pageError: "1402-500").phase == .activationFailed)
        // Any other, the step it was on.
        #expect(BigFishGameStatus(state: 1, pageError: "1400").phase == .downloadFailed)
        #expect(BigFishGameStatus(state: 4, installProgress: 40, pageError: "905").phase == .installFailed)
        #expect(BigFishGameStatus(state: 4, installProgress: 100, pageError: "unknown").phase == .activationFailed)
        #expect(BigFishGameStatus(state: 5, pageError: "900").phase == .activationFailed)
        #expect(BigFishGameStatus(state: 9, pageError: "900").phase == .installFailed)
    }

    /// A build took White Wolf for activated in state 5 with error 802 (timed
    /// out); its app then asked to be activated again (December 2026).
    @Test func aReadyGameWhoseActivationFailedIsNotReady() {
        #expect(BigFishGameStatus(state: 5, errorCode: 802).phase == .activationFailed)
        #expect(BigFishGameStatus(state: 5, errorCode: 1402).phase == .activationFailed)
        // Not activation's: a build that ended with 703 made an app that plays.
        #expect(BigFishGameStatus(state: 5, errorCode: 703).phase == .ready)
        // Still at work: only the ready state is final.
        #expect(BigFishGameStatus(state: 4, errorCode: 802, installProgress: 100).phase == .activating)
    }

    @Test func downloadAndInstallProgress() {
        #expect(BigFishGameStatus(state: 1, downloadProgress: 25, downloadSize: 100).phase == .downloading(0.25))
        #expect(BigFishGameStatus(state: 16, downloadProgress: 5, downloadSize: 0).phase == .downloading(nil))
        #expect(BigFishGameStatus(state: 4, installProgress: 50).phase == .installing(0.5))
        #expect(BigFishGameStatus(state: 6).phase == .installing(nil))
        // The Game Manager activates a game with the install at 100%, still saying it's installing.
        #expect(BigFishGameStatus(state: 4, installProgress: 100).phase == .activating)
    }

    @Test func decodesWhatThePageReturnsForAStatus() throws {
        let json = #"{"state":1,"errorCode":0,"downloadProgress":1048576,"downloadSize":4194304,"installProgress":0}"#
        let status = try JSONDecoder().decode(BigFishGameStatus.self, from: Data(json.utf8))
        #expect(status.phase == .downloading(0.25))
    }

    @Test func readsBfgstate() throws {
        let folder = URL(fileURLWithPath: "/prefix/drive_c/Program Files (x86)/Nancy Drew - The White Wolf of Icicle Creek")
        let game = try #require(BigFishInstalledGame(folder: folder, stateXML: Self.whiteWolfState))
        #expect(game.sku == "F2435T1L1")
        #expect(game.launcher == "wqxgxgg.exe")
        #expect(game.launchFile.lastPathComponent == "LaunchGame.bfg")
    }

    @Test func refusesAStateWithoutItsGame() {
        let folder = URL(fileURLWithPath: "/x")
        #expect(BigFishInstalledGame(folder: folder, stateXML: "<state><productID>F1T1L1</productID></state>") == nil)
        #expect(BigFishInstalledGame(folder: folder, stateXML: "<state><executablePath>C:\\a.exe</executablePath></state>") == nil)
    }

    @Test func findsTheGamesFolderByItsSKU() throws {
        let programFiles = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: programFiles) }
        let wolf = programFiles.appendingPathComponent("Nancy Drew - The White Wolf of Icicle Creek")
        try FileManager.default.createDirectory(at: wolf, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: programFiles.appendingPathComponent("bfgclient"), withIntermediateDirectories: true)
        try Self.whiteWolfState.write(to: wolf.appendingPathComponent("bfgstate.xml"), atomically: true, encoding: .utf8)

        let found = BigFishInstalledGame.find(sku: try #require(BigFishSKU("F2435T1L1")), in: programFiles)
        #expect(found?.folder.lastPathComponent == wolf.lastPathComponent)
        #expect(BigFishInstalledGame.find(sku: try #require(BigFishSKU("F7041T1L1")), in: programFiles) == nil)
    }

    @Test func picksTheGamesProgram() throws {
        let game = try #require(BigFishInstalledGame(folder: URL(fileURLWithPath: "/x"), stateXML: Self.whiteWolfState))
        let files = ["Game.exe", "wqxgxgg.exe", "Uninstall.exe", "Ndui.dll", "dxwebsetup.exe", "game.ini"]
        #expect(game.gameExecutable(among: files, knownNames: ["Game.exe"]) == "Game.exe")
        #expect(game.gameExecutable(among: files, knownNames: ["game.exe"]) == "Game.exe")
        // Not named in the catalog: the only program that isn't Big Fish's.
        #expect(game.gameExecutable(among: files, knownNames: ["Shadow.exe"]) == "Game.exe")
        // Two candidates and no known name: can't tell.
        #expect(game.gameExecutable(among: files + ["Setup.exe"], knownNames: []) == nil)
    }

    @Test func readsAnEvaluationsValue() throws {
        let reply: [String: Any] = ["id": 3, "result": ["result": ["type": "boolean", "value": true]]]
        #expect(try DevToolsPage.value(of: reply) == Data("true".utf8))
        let nothing: [String: Any] = ["id": 4, "result": ["result": ["type": "undefined"]]]
        #expect(try DevToolsPage.value(of: nothing) == Data("null".utf8))
    }

    @Test func reportsAScriptThatThrew() {
        let reply: [String: Any] = ["id": 5, "result": [
            "result": ["type": "object"],
            "exceptionDetails": ["text": "Uncaught", "exception": ["description": "TypeError: GM is not defined"]],
        ]]
        #expect(throws: DevToolsPage.DevToolsError.scriptFailed("TypeError: GM is not defined")) {
            try DevToolsPage.value(of: reply)
        }
    }

    @Test func quotesWhatGoesIntoAScript() {
        #expect(BigFishGameManager.Script.quoted("F2435T1L1") == #""F2435T1L1""#)
        #expect(BigFishGameManager.Script.quoted(#"a"b\c"#) == #""a\"b\\c""#)
        #expect(BigFishGameManager.Script.download(sku: "F2435T1L1", fullVersion: false)
            .contains(#"{wrappingID: "F2435T1L1", downloadFullVersion: false}"#))
    }

    @Test func fillsTheSignInFormWithQuotedValues() {
        let script = BigFishGameManager.Script.fillSignIn(email: "a@example.com", password: #"p"w\d"#)
        #expect(script.contains(#"set('#o_login_email', "a@example.com")"#))
        #expect(script.contains(#"set('#o_login_password', "p\"w\\d")"#))
        #expect(script.contains("#o_login_submit a.btn_login"))
    }

    @Test func findsAFreePort() throws {
        let port = try #require(DevToolsPage.freePort())
        #expect((1024...65534).contains(port))
    }

    /// Its samples keep their own newest few, and leave the wrapps' bundles
    /// and anything else in the diagnostics folder alone.
    @Test func keepsTheNewestSamplesOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bfg-samples-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for index in 0..<5 {
            let file = folder.appendingPathComponent("big-fish-game-manager-\(index).txt")
            try Data().write(to: file)
            let date = Date(timeIntervalSince1970: TimeInterval(1_000_000 + index))
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: file.path)
        }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("old-clock-launch-slow-start"),
                                                withIntermediateDirectories: true)
        BigFishGameManager.pruneSamples(in: folder, keep: 2)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == ["big-fish-game-manager-3.txt", "big-fish-game-manager-4.txt", "old-clock-launch-slow-start"])
    }

    /// The Game Manager's Chromium opens no DevTools on 65535, so its page
    /// never loads: the next port the system gives is taken instead.
    @Test func neverGivesTheGameManagerPort65535() {
        var ports = [65535, 65535, 51234].makeIterator()
        #expect(DevToolsPage.freePort(from: { ports.next() }) == 51234)
        #expect(DevToolsPage.freePort(from: { 65535 }) == nil)
        #expect(DevToolsPage.freePort(from: { 65534 }) == 65534)
    }

    @Test func keepsItsWindowsHiddenAndArmsTheGamesHelpersOnlyForAGame() {
        let app = URL(fileURLWithPath: "/Apps/Game.app")
        let building = BigFishGameManager(wrappPath: app)
        #expect(building.environment["HIDDEN_WINDOWS_EXE"] == "*", "What the Game Manager runs while building isn't hidden")
        #expect(building.environment["HIDDEN_WINDOWS_SHOW_FILE"] == building.showWindowFile.path)
        #expect(!building.showWindowFile.path.hasPrefix(app.path), "The show file would ship in the wrapp")
        #expect(building.environment["QUIT_WATCH_EXE"] == nil)

        let launching = BigFishGameManager(wrappPath: app, gameExe: URL(fileURLWithPath: "/x/Secrets.exe"))
        #expect(launching.environment["HIDDEN_WINDOWS_EXE"] == "bfgclient.exe")
        #expect(launching.environment["QUIT_WATCH_EXE"] == "Secrets.exe")
    }
}
