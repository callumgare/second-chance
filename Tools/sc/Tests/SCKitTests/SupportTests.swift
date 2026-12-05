import ArgumentParser
import Foundation
import Synchronization
import Testing
@testable import SCKit
import WrappBuilder

@Suite("Swift Testing output parsing")
struct TestEventTests {
    @Test("Lines as xcodebuild prints them", arguments: [
        ("􀟈 Test \"Detect game\" started.", TestEvent.started(.test, name: "Detect game")),
        ("􀟈 Test subscribersReceiveEvents() started.", .started(.test, name: "subscribersReceiveEvents()")),
        ("􀟈 Suite \"LogStore\" started.", .started(.suite, name: "LogStore")),
        ("􁁛 Test \"Patch ids are unique\" passed after 0.016 seconds.", .finished(.test, name: "Patch ids are unique", outcome: .passed, seconds: 0.016)),
        ("􁁛 Test \"Detect game from fingerprint\" with 34 test cases passed after 0.016 seconds.",
         .finished(.test, name: "Detect game from fingerprint", outcome: .passed, seconds: 0.016)),
        ("􀢄 Test \"Quoted \"name\" here\" failed after 0.1 seconds with 1 issue.",
         .finished(.test, name: "Quoted \"name\" here", outcome: .failed, seconds: 0.1)),
        ("􀙟 Test \"Needs fixtures\" skipped: \"No fixture\"", .finished(.test, name: "Needs fixtures", outcome: .skipped, seconds: nil)),
        ("􀢄 Test \"Y\" recorded an issue at A.swift:3:5: Expectation failed: x == 1",
         .issue(name: "Y", detail: "at A.swift:3:5: Expectation failed: x == 1")),
        ("􁁛 Suite \"LogWindow streaming\" passed after 4.938 seconds.", .finished(.suite, name: "LogWindow streaming", outcome: .passed, seconds: 4.938)),
        ("􁁛 Test run with 73 tests in 13 suites passed after 4.938 seconds.", .runFinished(passed: true)),
        ("􀢄 Test run with 73 tests in 13 suites failed after 4.938 seconds with 2 issues.", .runFinished(passed: false)),
        ("XCTestOutputBar􁁛 Suite \"Docs table\" passed after 0.067 seconds.", .finished(.suite, name: "Docs table", outcome: .passed, seconds: 0.067)),
    ] as [(String, TestEvent)])
    func parses(line: String, expected: TestEvent) {
        #expect(TestEvent.parse(line) == expected)
    }

    @Test("Other output is ignored", arguments: [
        "** TEST EXECUTE SUCCEEDED **",
        "2026-10-16 13:36:07.214017+1100 Second Chance[45316:305701843] [test] ResumeLive",
        "􀄵 Testing Library Version: 1501",
        "",
    ])
    func ignores(line: String) {
        #expect(TestEvent.parse(line) == nil)
    }

    @Test("The board counts tests and keeps failures")
    func board() {
        let board = TestBoard(total: 3)
        board.apply(.started(.suite, name: "S"))
        board.apply(.started(.test, name: "a"))
        board.apply(.finished(.test, name: "a", outcome: .passed, seconds: 0.1))
        let kept = board.apply(.issue(name: "b", detail: "at X.swift:1:1: boom"))
        board.apply(.finished(.test, name: "b", outcome: .failed, seconds: 0.1))
        board.apply(.finished(.suite, name: "S", outcome: .failed, seconds: 0.2))
        #expect(kept?.contains("boom") == true)
        #expect(board.finishedCount == 2)
        #expect(abs(board.fraction - 2.0 / 3.0) < 0.001)
        #expect(board.snapshotFailures.map(\.test) == ["b"])
        #expect(board.suiteRows.map(\.name) == ["S"])
        #expect(board.suiteRows.first?.status == .failed)
        #expect(board.statusLine.hasPrefix("2/3 tests · 1 failed"))
    }

    @Test("Enumeration counts enabled tests only")
    func enumeration() {
        let json = """
        {"errors":[],"values":[{"kind":"plan","name":"P","children":[{"kind":"target","name":"T","children":[
          {"kind":"class","name":"A","disabled":true,"children":[{"kind":"test","name":"x()","disabled":true}]},
          {"kind":"class","name":"B","children":[{"kind":"test","name":"y()"},{"kind":"test","name":"z()"}]}
        ]}]}]}
        """
        #expect(TestEnumeration.countEnabledTests(json: Data(json.utf8)) == 2)
    }
}

@Suite("Project version")
struct ProjectVersionTests {
    func fixture() throws -> String {
        let url = try #require(Bundle.module.url(forResource: "project.pbxproj", withExtension: "fixture", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test("Only SecondChance and WrappTemplate are rewritten")
    func rewritesVersionedTargetsOnly() throws {
        let original = try fixture()
        let rewritten = try ProjectVersion.rewrite(original, version: "9.8.7", build: "1234")
        #expect(ProjectVersion.current(in: rewritten) == "9.8.7")
        #expect(rewritten.components(separatedBy: "MARKETING_VERSION = 9.8.7;").count - 1 == 4)
        #expect(rewritten.components(separatedBy: "CURRENT_PROJECT_VERSION = 1234;").count - 1 == 4)
        // WrappPuppeteer and SecondChanceTests stay at 1.0.
        #expect(original.components(separatedBy: "MARKETING_VERSION = 1.0;").count
            == rewritten.components(separatedBy: "MARKETING_VERSION = 1.0;").count)
        // Nothing else changes.
        let changed = zip(original.components(separatedBy: "\n"), rewritten.components(separatedBy: "\n")).filter { $0 != $1 }
        #expect(changed.count == 8)
    }

    @Test("A project of a different shape is refused")
    func refusesUnexpectedShape() throws {
        let broken = try fixture().replacingOccurrences(of: "Build configuration list for PBXNativeTarget \"WrappTemplate\"",
                                                        with: "Build configuration list for PBXNativeTarget \"Renamed\"")
        #expect(throws: SCError.self) { try ProjectVersion.rewrite(broken, version: "1.0.0", build: "1") }
    }

    @Test("Semantic versions", arguments: [
        ("1.2.3", true), ("10.0.0", true), ("1.2.3-beta.1", true), ("1.2.3-rc", true),
        ("1.2", false), ("v1.2.3", false), ("1.2.3-", false), ("1.2.3-beta..1", false), ("1.2.3 beta", false),
    ])
    func semver(value: String, valid: Bool) {
        #expect(ProjectVersion.isSemanticVersion(value) == valid)
    }

    @Test("Pre-releases are told from releases", arguments: [("1.2.3-beta.1", true), ("1.2.3", false), ("1.2-beta", false)])
    func prerelease(value: String, isPrerelease: Bool) {
        #expect(ProjectVersion.isPrerelease(value) == isPrerelease)
    }

    @Test("Pre-release labels", arguments: [("beta", true), ("rc", true), ("alpha2", true), ("Beta", false), ("beta.1", false), ("", false)])
    func prereleaseLabel(value: String, valid: Bool) {
        #expect(ProjectVersion.isPrereleaseLabel(value) == valid)
    }
}

@Suite("Changelog")
struct ChangelogTests {
    @Test("A new section goes above the newest release, header kept")
    func insertsAboveNewest() {
        let existing = "# Changelog\n\nIntro.\n\n## 0.3.0 — 2026-09-01\n\nOld notes.\n"
        let updated = Changelog.adding(version: "0.4.0", date: "2026-10-16", notes: "### Features\n\n- New", to: existing)
        #expect(updated == "# Changelog\n\nIntro.\n\n## 0.4.0 — 2026-10-16\n\n### Features\n\n- New\n\n## 0.3.0 — 2026-09-01\n\nOld notes.\n")
        #expect(Changelog.hasSection(for: "0.3.0", in: updated))
        #expect(!Changelog.hasSection(for: "0.3", in: updated))
    }

    @Test("No changelog yet gets the default header")
    func createsFile() {
        let created = Changelog.adding(version: "0.1.0", date: "2026-01-01", notes: "- First", to: nil)
        #expect(created.hasPrefix("# Changelog\n"))
        #expect(created.hasSuffix("## 0.1.0 — 2026-01-01\n\n- First\n\n"))
    }

    @Test("A replaced section keeps the releases around it")
    func replacesBetweenReleases() {
        let existing = "# Changelog\n\nIntro.\n\n## 0.4.0 — 2026-10-01\n\nStale.\n\n## 0.3.0 — 2026-09-01\n\nOld notes.\n"
        let updated = Changelog.replacing(version: "0.4.0", date: "2026-10-20", notes: "- Fresh", in: existing)
        #expect(updated == "# Changelog\n\nIntro.\n\n## 0.4.0 — 2026-10-20\n\n- Fresh\n\n## 0.3.0 — 2026-09-01\n\nOld notes.\n")
    }

    @Test("A section reads back as the notes it was written with")
    func readsSection() {
        let notes = "### New\n\n- Updates\n\n<details>\n<summary>Behind the scenes</summary>\n\n- Tooling\n\n</details>"
        let text = Changelog.adding(version: "0.4.0", date: "2026-10-20", notes: notes,
                                    to: "# Changelog\n\n## 0.3.0 — 2026-09-01\n\nOld notes.\n")
        #expect(Changelog.section(for: "0.4.0", in: text) == notes)
        #expect(Changelog.section(for: "0.3.0", in: text) == "Old notes.")
        #expect(Changelog.section(for: "0.5.0", in: text) == nil)
    }

    @Test("A release's section is apart from its pre-releases'")
    func prereleaseSections() {
        let text = Changelog.adding(version: "0.4.0-beta.2", date: "2026-10-20", notes: "- Second",
                                    to: "# Changelog\n\n## 0.4.0-beta.1 — 2026-10-10\n\n- First\n")
        #expect(!Changelog.hasSection(for: "0.4.0", in: text))
        #expect(Changelog.section(for: "0.4.0", in: text) == nil)
        #expect(Changelog.section(for: "0.4.0-beta.2", in: text) == "- Second")
        #expect(Changelog.section(for: "0.4.0-beta.1", in: text) == "- First")

        let released = Changelog.adding(version: "0.4.0", date: "2026-10-30", notes: "- All", to: text)
        #expect(Changelog.section(for: "0.4.0", in: released) == "- All")
        #expect(Changelog.section(for: "0.4.0-beta.2", in: released) == "- Second")
    }

    @Test("Replacing the oldest release runs to the end of the file")
    func replacesLast() {
        let existing = "# Changelog\n\n## 0.1.0 — 2026-01-01\n\nStale.\n"
        let updated = Changelog.replacing(version: "0.1.0", date: "2026-10-20", notes: "- Fresh", in: existing)
        #expect(updated == "# Changelog\n\n## 0.1.0 — 2026-10-20\n\n- Fresh\n\n")
    }

    @Test("Only leading empty lines are trimmed from cog's notes")
    func trimsLikeSed() {
        #expect(Changelog.trimLeadingBlankLines("\n\n  indented\n- item\n\n") == "  indented\n- item")
    }
}

@Suite("GUI session")
struct GUISessionTests {
    @Test("Only this user's session being locked counts, not another's left in the background")
    func screenLockIsThisUsers() throws {
        let sessions: [[String: Any]] = [
            ["kCGSSessionUserIDKey": 501, "kCGSSessionOnConsoleKey": true],
            ["kCGSSessionUserIDKey": 502, "kCGSSessionOnConsoleKey": false, "CGSSessionScreenIsLocked": true],
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: ["IOConsoleUsers": sessions], format: .xml, options: 0)
        #expect(!GUISession.isScreenLocked(ioregPlist: plist, uid: 501))
        #expect(GUISession.isScreenLocked(ioregPlist: plist, uid: 502))
        #expect(!GUISession.isScreenLocked(ioregPlist: Data(), uid: 501))
    }
}

@Suite("Live region")
struct LiveRegionTests {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        func write(_ value: String) { lock.withLock { text += value } }
        var output: String { lock.withLock { text } }
    }

    @Test("Slots draw in order, and redraws erase what was drawn")
    func drawsAndErases() {
        let recorder = Recorder()
        let region = LiveRegion(write: { recorder.write($0) }, size: { (80, 24) })
        let first = region.addSlot()
        let second = region.addSlot()
        first.render("one", standardPipeline: RegionAwarePipeline(region: nil))
        second.render("two\nthree", standardPipeline: RegionAwarePipeline(region: nil))
        region.printAbove("kept")
        let out = recorder.output
        #expect(out.contains("one\n"))
        // The second render came too soon after the first to draw (redraws
        // are throttled), so printing above erases the one line drawn, then
        // redraws both slots below the kept line.
        #expect(out.contains("\r\u{1B}[1A\u{1B}[J" + "kept\n" + "one\ntwo\nthree\n"))
        first.commit()
        second.remove()
        #expect(!region.isActive)
    }

    @Test("Tall regions trim the trimmable slot first, keeping its top rows")
    func trims() {
        let lines = LiveRegion.layout([(["step"], false), ((1...20).map { "row \($0)" }, true)], maxLines: 8)
        #expect(lines.count <= 8)
        #expect(lines.first == "step")
        #expect(lines[1] == "row 1")
        #expect(lines.last?.contains("more") == true)
    }

    @Test("Truncation counts visible characters, not escape codes")
    func truncates() {
        let colored = "\u{1B}[31m" + String(repeating: "x", count: 30) + "\u{1B}[0m"
        let cut = ANSI.truncate(colored, toWidth: 10)
        #expect(ANSI.strip(cut).count == 10)
        #expect(ANSI.truncate("short", toWidth: 10) == "short")
    }
}

@Suite("Build status line")
struct BuildStatusLineTests {
    @Test("A step's figures follow its stage, and go when the stage changes")
    func figures() {
        let status = BuildStatusLine(label: "Building X")
        #expect(status.line(after: ProgressRecord(event: "stage", text: "Downloading through Steam")) == "Building X — Downloading through Steam")
        #expect(status.line(after: ProgressRecord(event: "step-progress", text: "1.2 GB of 2.4 GB"))
            == "Building X — Downloading through Steam (1.2 GB of 2.4 GB)")
        #expect(status.line(after: ProgressRecord(event: "stage", text: "Checking the download")) == "Building X — Checking the download")
        #expect(status.line(after: ProgressRecord(event: "step-progress")) == "Building X — Checking the download")
        #expect(status.line(after: ProgressRecord(event: "completed")) == nil)
    }
}

/// This checkout, whose bundles the installers store is laid out by.
let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@Suite("Games and sources")
struct GameTests {
    @Test("Slugs resolve from the app's own catalog")
    func catalog() throws {
        let game = try #require(Catalog.game(slug: "stay-tuned"))
        #expect(game.wrappName == "Nancy Drew - Stay Tuned for Danger.app")
        #expect(Games.closest(to: "stay-tund")?.slug == "stay-tuned")
        #expect(Catalog.games.count > 30)
    }

    @Test("A program is named by its bundle id, or by what follows its slash when only one id ends so")
    func programByBundleID() throws {
        #expect(Games.matching("nancy-drew/blue-moon").map(\.programID) == ["nancy-drew/blue-moon"])
        #expect(Games.matching("blue-moon").map(\.programID) == ["nancy-drew/blue-moon"])
        #expect(Games.matching("freeware/laser-tank").map(\.programID) == ["freeware/laser-tank"])
        #expect(Games.matching("lue-moon").isEmpty)
        #expect(Games.matching("nancy-drew/nonexistent").isEmpty)
        #expect(Games.closest(to: "nancy-drew/blu-moon")?.programID == "nancy-drew/blue-moon")

        let games = try ["nancy-drew/blue-moon", "freeware/laser-tank"].map { try #require(Games.matching($0).first) }
        let twin = CatalogGame(slug: "blue-moon-2", title: "Twin", diskCount: 0, engine: "wine", isOnSteam: false,
                               offersSteamLaunchChoice: false, isOnBigFish: false, wrappName: "Twin.app", programID: "other/blue-moon")
        #expect(Games.matching("blue-moon", in: games + [twin]).count == 2)
        #expect(Games.matching("other/blue-moon", in: games + [twin]) == [twin])
    }

    @Test("With --bundle and no program named, the program is the bundle's, or one of theirs")
    func programFromExtraBundles() throws {
        let ui = UI(environment: TerminalEnvironment(isInteractive: false, isColored: false, canReadKeys: false),
                    mode: .raw, logsDir: FileManager.default.temporaryDirectory)
        let laserTank = try Games.resolve(nil, candidates: [], candidateKind: "a disc", command: "wrapp build", ui: ui,
                                          extras: ["freeware/laser-tank"])
        #expect(laserTank.programID == "freeware/laser-tank")
        // A program named wins over --bundle's.
        let blueMoon = try Games.resolve("blue-moon", candidates: [], candidateKind: "a disc", command: "wrapp build", ui: ui,
                                         extras: ["freeware/laser-tank"])
        #expect(blueMoon.programID == "nancy-drew/blue-moon")
        // Several, with nobody to ask, says to name one.
        #expect(throws: SCError.self) {
            try Games.resolve(nil, candidates: [], candidateKind: "a disc", command: "wrapp build", ui: ui,
                              extras: ["freeware/laser-tank", "nancy-drew/blue-moon"])
        }
    }

    @Test("--bundle names a folder holding a manifest, from the working directory unless absolute, or a shipped bundle's id")
    func extraBundleFolders() throws {
        let shipped = repoRoot.appendingPathComponent("Bundles")
        #expect(try ExtraBundleOptions.resolve("Bundles/freeware/skifree", cwd: repoRoot, shipped: shipped)
            == .folder(repoRoot.appendingPathComponent("Bundles/freeware/skifree").standardizedFileURL))
        #expect(try ExtraBundleOptions.resolve("freeware/skifree", cwd: repoRoot, shipped: shipped) == .shipped("freeware/skifree"))
        #expect(throws: SCError.self) { try ExtraBundleOptions.resolve("Bundles/freeware", cwd: repoRoot, shipped: shipped) }
        #expect(throws: SCError.self) { try ExtraBundleOptions.resolve("freeware/nonexistent", cwd: repoRoot, shipped: shipped) }
    }

    @Test("Disk sources find images in the store and refuse missing second disks")
    func diskSource() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-installers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let oneDisk = try #require(Catalog.game(slug: "old-clock"))
        let twoDisk = try #require(Catalog.game(slug: "secrets-can-kill"))
        #expect(oneDisk.diskCount == 1 && twoDisk.diskCount == 2)
        for game in [oneDisk, twoDisk] {
            let edition = dir.appendingPathComponent("\(game.programID)/cd")
            try FileManager.default.createDirectory(at: edition, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: edition.appendingPathComponent("disc-1.iso").path, contents: Data())
        }
        let repo = Repo(root: repoRoot, installers: InstallersStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("sc-none")))
        var source = try DiskSourceOptions.parse(["--installers-dir", dir.path])
        let env = try source.environment(for: oneDisk, repo: repo)
        #expect(env["INSTALLATION_SOURCE"] == "disk")
        #expect(env["DISK_1_PATH"]?.hasSuffix("\(oneDisk.programID)/cd/disc-1.iso") == true)
        #expect(env["DISK_2_PATH"] == nil)
        #expect(throws: SCError.self) { try source.environment(for: twoDisk, repo: repo) }
        #expect(source.availableGames(repo: repo).map(\.slug) == [oneDisk.slug])
        FileManager.default.createFile(atPath: dir.appendingPathComponent("\(twoDisk.programID)/cd/disc-2.iso").path, contents: Data())
        #expect(try source.environment(for: twoDisk, repo: repo)["DISK_2_PATH"]?.hasSuffix("/cd/disc-2.iso") == true)
        source = try DiskSourceOptions.parse(["--disk", "/nonexistent.iso"])
        #expect(throws: SCError.self) { try source.environment(for: oneDisk, repo: repo) }
    }

    @Test("Without --from, a game builds from the first source it has, preferring one whose installer is in the store")
    func defaultSource() throws {
        let laserTank = try #require(Catalog.game(slug: "laser-tank"))
        let whiteWolf = try #require(Catalog.game(slug: "white-wolf"))
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("sc-default-source-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: store) }
        let repo = Repo(root: repoRoot, installers: InstallersStore(root: store))
        let options = try WrappSourceOptions.parse([])
        #expect(options.kind(for: laserTank, repo: repo) == .download)
        #expect(options.kind(for: whiteWolf, repo: repo) == .disk)

        let her = store.appendingPathComponent("\(whiteWolf.programID)/her-windows")
        try FileManager.default.createDirectory(at: her, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: her.appendingPathComponent("installer.exe").path, contents: Data())
        #expect(options.kind(for: whiteWolf, repo: repo) == .herDownload)

        #expect(try WrappSourceOptions.parse(["--from", "steam"]).kind(for: whiteWolf, repo: repo) == .steam)
        #expect(try WrappSourceOptions.parse(["--big-fish-trial"]).kind(for: whiteWolf, repo: repo) == .bigFish)
        #expect(try WrappSourceOptions.parse(["--disk", "/x.iso"]).kind(for: laserTank, repo: repo) == .disk)
    }

    @Test("The Steam source names the game, and the launch choice only where there is one")
    func steamSource() throws {
        let repo = Repo(root: FileManager.default.temporaryDirectory)
        let choice = try #require(Catalog.game(slug: "shadow-ranch"))  // DRM-free
        let drm = try #require(Catalog.game(slug: "thornton-hall"))
        let notOnSteam = try #require(Catalog.game(slug: "stay-tuned"))

        let plain = try SteamSourceOptions.parse([])
        #expect(try plain.environment(for: drm, repo: repo) == ["INSTALLATION_SOURCE": "steam", "STEAM_GAME_SLUG": "thornton-hall"])
        #expect(throws: SCError.self) { try plain.environment(for: notOnSteam, repo: repo) }
        #expect(!plain.availableGames(repo: repo).contains(notOnSteam))

        let viaSteam = try SteamSourceOptions.parse(["--steam-launch", "steam"])
        #expect(try viaSteam.environment(for: choice, repo: repo)["STEAM_LAUNCH_MODE"] == "steam")
        #expect(throws: SCError.self) { try viaSteam.environment(for: drm, repo: repo) }
    }

    @Test("The Her download source finds the game's download, and asks which when there are two")
    func herDownloadSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sc-her-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = Repo(root: repoRoot, installers: InstallersStore(root: root))
        let windows = try #require(Catalog.game(slug: "scarlet-hand"))
        let both = try #require(Catalog.game(slug: "trail-of-the-twister"))
        let none = try #require(Catalog.game(slug: "stay-tuned"))
        for path in ["nancy-drew/scarlet-hand/her-windows/installer.exe", "nancy-drew/scarlet-hand/cd/disc-1.iso",
                     "nancy-drew/trail-of-the-twister/her-mac/installer.dmg", "nancy-drew/trail-of-the-twister/her-windows/installer.exe"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }

        let source = try HerDownloadSourceOptions.parse([])
        let env = try source.environment(for: windows, repo: repo)
        #expect(env["INSTALLATION_SOURCE"] == "her-download")
        #expect(env["HER_INSTALLER_PATH"]?.hasSuffix("scarlet-hand/her-windows/installer.exe") == true)
        #expect(throws: SCError.self) { try source.environment(for: both, repo: repo) }
        #expect(throws: SCError.self) { try source.environment(for: none, repo: repo) }
        #expect(Games.herDownloads(for: both, repo: repo).map(\.format) == ["windows", "mac"])
        #expect(Set(source.availableGames(repo: repo).map(\.slug)) == [windows.slug, both.slug])
    }

    @Test("The Big Fish source names the game, and signs in with .env's test account unless it's a trial")
    func bigFishSource() throws {
        let repo = Repo(root: FileManager.default.temporaryDirectory.appendingPathComponent("sc-big-fish-\(UUID().uuidString)"))
        let onBigFish = try #require(Catalog.game(slug: "white-wolf"))
        let notOnBigFish = try #require(Catalog.game(slug: "stay-tuned"))
        let account = ["BIG_FISH_EMAIL": "player@example.com", "BIG_FISH_PASSWORD": "secret", "SENTRY_DSN": "x"]

        let owned = try BigFishSourceOptions.parse([])
        #expect(try owned.environment(for: onBigFish, dotEnv: account) == [
            "INSTALLATION_SOURCE": "big-fish", "BIG_FISH_GAME_SLUG": "white-wolf",
            "BIG_FISH_TEST_SIGN_IN": "1", "BIG_FISH_EMAIL": "player@example.com", "BIG_FISH_PASSWORD": "secret",
        ])
        // No account in .env: a headless build couldn't sign in.
        #expect(throws: SCError.self) { try owned.environment(for: onBigFish, dotEnv: ["BIG_FISH_EMAIL": "player@example.com"]) }
        #expect(throws: SCError.self) { try owned.environment(for: onBigFish, repo: repo) }
        #expect(throws: SCError.self) { try owned.environment(for: notOnBigFish, dotEnv: account) }
        #expect(owned.availableGames(repo: repo).contains(onBigFish))
        #expect(!owned.availableGames(repo: repo).contains(notOnBigFish))

        let trial = try BigFishSourceOptions.parse(["--big-fish-trial"])
        #expect(try trial.environment(for: onBigFish, repo: repo) == [
            "INSTALLATION_SOURCE": "big-fish", "BIG_FISH_GAME_SLUG": "white-wolf", "BIG_FISH_TRIAL": "1",
        ])
        #expect(try trial.environment(for: onBigFish, dotEnv: account)["BIG_FISH_PASSWORD"] == nil)

        let options = try WrappSourceOptions.parse(["--from", "big-fish", "--big-fish-trial"])
        #expect(options.input(for: onBigFish, repo: repo) is BigFishSourceOptions)
        #expect(try options.input(for: onBigFish, repo: repo).environment(for: onBigFish, repo: repo)["BIG_FISH_TRIAL"] == "1")
    }

    @Test("The Big Fish suites test the games Big Fish sells, and only the owned one gets the account")
    func bigFishIntegration() throws {
        let onBigFish = try #require(Catalog.game(slug: "white-wolf"))
        let notOnBigFish = try #require(Catalog.game(slug: "stay-tuned"))
        for source in [IntegrationSource.bigFish, .bigFishTrial] {
            #expect(source.tests(onBigFish, discs: [], herDownloads: [], downloads: []))
            #expect(!source.tests(notOnBigFish, discs: [], herDownloads: [], downloads: []))
        }
        #expect(Catalog.games.filter { IntegrationSource.bigFishTrial.tests($0, discs: [], herDownloads: [], downloads: []) }.count == 30)

        #expect(try IntegrationOptions.parseSources("big-fish-trial") == [.bigFishTrial])
        #expect(try IntegrationOptions.parseSources("big-fish,disk,big-fish-trial") == [.disk, .bigFish, .bigFishTrial])
        #expect(TestRunner.integrationSelection([.bigFish, .bigFishTrial]).filter { $0.hasPrefix("-only-testing:") } == [
            "-only-testing:SecondChanceTests/BigFishOwnedInstallIntegrationTests",
            "-only-testing:SecondChanceTests/BigFishTrialInstallIntegrationTests",
        ])
        for source in [IntegrationSource.bigFish, .bigFishTrial] {
            #expect(TestRunner.unitExclusions.contains(TestRunner.integrationSuite(source)))
        }

        let dotEnv = ["BIG_FISH_EMAIL": "player@example.com", "BIG_FISH_PASSWORD": "secret", "SENTRY_DSN": "x"]
        #expect(TestRunner.bigFishEnvironment(dotEnv: dotEnv, sources: [.bigFish]) == [
            "TEST_RUNNER_BIG_FISH_EMAIL": "player@example.com", "TEST_RUNNER_BIG_FISH_PASSWORD": "secret",
        ])
        #expect(TestRunner.bigFishEnvironment(dotEnv: dotEnv, sources: [.disk, .bigFishTrial]).isEmpty)
        #expect(TestRunner.bigFishEnvironment(dotEnv: [:], sources: [.bigFish]).isEmpty)
    }

    @Test("--keep-recordings keeps every launch's recording, for longer")
    func keepRecordings() throws {
        #expect(try IntegrationOptions.parse(["--keep-recordings"]).keepRecordings)
        #expect(try !IntegrationOptions.parse([]).keepRecordings)
        #expect(TestRunner.recordingEnvironment(keepRecordings: true) == [
            "TEST_RUNNER_KEEP_RECORDINGS": "1", "TEST_RUNNER_RECORDING_LIMIT": "300",
        ])
        #expect(TestRunner.recordingEnvironment(keepRecordings: false).isEmpty)
    }

    @Test("--build-concurrency defaults to one build per four performance cores, never none")
    func defaultBuildConcurrency() throws {
        #expect(IntegrationOptions.defaultBuildConcurrency(fastCores: 8) == 2)
        #expect(IntegrationOptions.defaultBuildConcurrency(fastCores: 6) == 1)
        #expect(IntegrationOptions.defaultBuildConcurrency(fastCores: 12) == 3)
        #expect(IntegrationOptions.defaultBuildConcurrency(fastCores: 2) == 1)
        #expect(try IntegrationOptions.parse(["--build-concurrency", "3"]).resolvedBuildConcurrency == 3)
    }

    @Test("--source takes a list, all, and suggests a fix for a typo")
    func integrationSources() throws {
        #expect(try IntegrationOptions.parseSources("her-download,disk") == [.disk, .herDownload])
        #expect(try IntegrationOptions.parseSources("disk") == [.disk])
        #expect(try IntegrationOptions.parseSources("steam,disk") == [.disk, .steam])
        #expect(try IntegrationOptions.parseSources("all") == IntegrationSource.allCases)
        #expect(throws: ValidationError.self) { try IntegrationOptions.parseSources("") }
        do {
            _ = try IntegrationOptions.parseSources("stam")
            Issue.record("a typo should be refused")
        } catch let error as ValidationError {
            #expect(error.message.contains("Did you mean 'steam'?"))
        }
        #expect(TestRunner.integrationSelection([.disk, .steam]).filter { $0.hasPrefix("-only-testing:") } == [
            "-only-testing:SecondChanceTests/DiskInstallIntegrationTests",
            "-only-testing:SecondChanceTests/SteamInstallIntegrationTests",
        ])
        #expect(TestRunner.unitExclusions.contains("SteamInstallIntegrationTests"))
    }

    @Test("A game tested from disk and from Steam is two rows")
    func boardBySource() throws {
        let game = try #require(Catalog.game(slug: "thornton-hall"))
        let board = GameBoard(entries: [(source: "disk", game: game), (source: "steam", game: game)])
        board.apply(ProgressRecord(event: "game", source: "steam", slug: "thornton-hall", phase: "started"))
        board.apply(ProgressRecord(event: "game", source: "steam", slug: "thornton-hall", phase: "finished", result: "passed", seconds: 9))
        #expect(board.rows.map(\.status) == ["pending", "passed"])
        // A record with no source is the disk suite's, as before.
        board.apply(ProgressRecord(event: "game", slug: "thornton-hall", phase: "finished", result: "failed"))
        #expect(board.rows.map(\.status) == ["failed", "passed"])
        // A row the suite adds itself (a second launch mode) appears as it arrives.
        board.apply(ProgressRecord(event: "game", source: "steam", slug: "haunted-mansion (via Steam)", phase: "started"))
        #expect(board.rows.map(\.slug).last == "haunted-mansion (via Steam)")
        #expect(board.statusLine.contains("haunted-mansion (via Steam) (steam)"))
    }

    @Test("Progress records decode, and junk is skipped")
    func progressRecords() {
        let record = ProgressRecord.decode(#"{"event":"game","slug":"stay-tuned","phase":"finished","result":"failed","seconds":3.5,"puppeteerExit":1}"#)
        #expect(record?.result == "failed")
        #expect(record?.puppeteerExit == 1)
        #expect(ProgressRecord.decode("not json") == nil)

        let board = GameBoard(games: [Catalog.game(slug: "stay-tuned"), Catalog.game(slug: "blue-moon")].compactMap { $0 })
        board.apply(ProgressRecord(event: "game", slug: "stay-tuned", phase: "started"))
        board.apply(ProgressRecord(event: "stage", text: "Game installing"))
        #expect(board.statusLine == "0/2 games · stay-tuned: Game installing")
        if let record { board.apply(record) }
        #expect(board.rows.first?.status == "failed")
        // Rows stay in catalogue order whatever their status.
        #expect(board.rows.map(\.slug) == ["stay-tuned", "blue-moon"])
        #expect(board.fraction == 0.5)
    }
}

@Suite("Build activity")
struct XcodeActivityTests {
    @Test("xcodebuild's task lines say what the build is doing", arguments: [
        // swiftlint:disable:next line_length
        (#"PhaseScriptExecution Download\ And\ Copy\ Wine\ Files /r/DerivedData/Build/Intermediates.noindex/SecondChance.build/Debug/WrappTemplate.build/Script-E2A1.sh (in target 'WrappTemplate' from project 'SecondChance')"#,
         "WrappTemplate: running “Download And Copy Wine Files”"),
        (#"SwiftCompile normal x86_64 Compiling\ LogStore.swift /r/Shared/Logging/LogStore.swift (in target 'WrappTemplate' from project 'SecondChance')"#,
         "WrappTemplate: compiling LogStore.swift"),
        (#"SwiftCompile normal arm64 /r/My\ Dir/Thing.swift (in target 'SecondChance' from project 'SecondChance')"#,
         "SecondChance: compiling Thing.swift"),
        (#"Ld /r/Second\ Chance.app/Contents/MacOS/Second\ Chance normal (in target 'SecondChance' from project 'SecondChance')"#,
         "SecondChance: linking"),
        (#"CodeSign /r/Second\ Chance.app (in target 'SecondChance' from project 'SecondChance')"#, "SecondChance: signing"),
        ("Resolve Package Graph", "Resolving packages"),
    ] as [(String, String)])
    func describes(line: String, expected: String) {
        #expect(XcodeActivity.describe(line) == expected)
    }

    @Test("Other output isn't activity", arguments: [
        "    export ARCHS=x86_64",
        "    cd /Users/x/repo",
        "🔍 Setting up Wine for SecondChance...",
        "** BUILD SUCCEEDED **",
    ])
    func ignores(line: String) {
        #expect(XcodeActivity.describe(line) == nil)
    }

    @Test("Durations read naturally")
    func durations() {
        #expect(ActivityLine.duration(41) == "41s")
        #expect(ActivityLine.duration(125) == "2m 05s")
        #expect(DurationText.text(0) == "0s")
        #expect(DurationText.text(60) == "1m 00s")
        #expect(DurationText.text(2798.4) == "46m 38s")
        #expect(DurationText.text(3600) == "1h 00m 00s")
        #expect(DurationText.text(3998.6) == "1h 06m 39s")
    }
}

@Suite("Taking a run's writes back out")
struct FileRollbackTests {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc rollback \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func file(_ name: String, _ contents: String?) throws -> URL {
        let url = dir.appendingPathComponent(name)
        if let contents { try contents.write(to: url, atomically: true, encoding: .utf8) }
        return url
    }

    func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    static let original = (1...12).map { "line \($0);" }.joined(separator: "\n") + "\n"

    @Test("A file left as it was written goes back to the original")
    func untouched() async throws {
        let url = try file("project.pbxproj", Self.original)
        let rollback = FileRollback([url])
        try await rollback.write(Self.original.replacingOccurrences(of: "line 2;", with: "VERSION;"), to: url)
        let outcome = await rollback.restore()
        #expect(read(url) == Self.original)
        #expect(outcome.undone == [url])
        #expect(outcome.failed.isEmpty)
    }

    @Test("Other changes made after the write are kept")
    func keepsOtherChanges() async throws {
        let url = try file("project.pbxproj", Self.original)
        let rollback = FileRollback([url])
        try await rollback.write(Self.original.replacingOccurrences(of: "line 2;", with: "VERSION;"), to: url)
        // Someone edits elsewhere in the file while the build runs.
        let edited = try #require(read(url)).replacingOccurrences(of: "line 10;", with: "added file;")
        try edited.write(to: url, atomically: true, encoding: .utf8)
        let outcome = await rollback.restore()
        #expect(read(url) == Self.original.replacingOccurrences(of: "line 10;", with: "added file;"))
        #expect(outcome.failed.isEmpty)
    }

    @Test("A change to the same lines leaves the file alone and says so")
    func conflict() async throws {
        let url = try file("project.pbxproj", Self.original)
        let rollback = FileRollback([url])
        try await rollback.write(Self.original.replacingOccurrences(of: "line 2;", with: "VERSION;"), to: url)
        let edited = Self.original.replacingOccurrences(of: "line 2;", with: "OTHER;")
        try edited.write(to: url, atomically: true, encoding: .utf8)
        let outcome = await rollback.restore()
        #expect(read(url) == edited)
        #expect(outcome.failed.map(\.url) == [url])
    }

    @Test("A file the run created is removed, unless changed since")
    func created() async throws {
        let plain = try file("RELEASE_NOTES.md", nil)
        let edited = try file("CHANGELOG.md", nil)
        let rollback = FileRollback([plain, edited])
        try await rollback.write("notes\n", to: plain)
        try await rollback.write("notes\n", to: edited)
        try "notes\nmore\n".write(to: edited, atomically: true, encoding: .utf8)
        let outcome = await rollback.restore()
        #expect(!FileManager.default.fileExists(atPath: plain.path))
        #expect(read(edited) == "notes\nmore\n")
        #expect(outcome.failed.map(\.url) == [edited])
    }

    @Test("A file the run never wrote isn't touched")
    func neverWritten() async throws {
        let url = try file("CHANGELOG.md", Self.original)
        let rollback = FileRollback([url])
        try "changed by someone else\n".write(to: url, atomically: true, encoding: .utf8)
        let outcome = await rollback.restore()
        #expect(read(url) == "changed by someone else\n")
        #expect(outcome.undone.isEmpty && outcome.failed.isEmpty)
    }
}

@Suite("Release notes")
struct ReleaseNotesTests {
    @Test("Sections come out in a fixed order, internal changes collapsed")
    func layout() {
        let rewrite = ReleaseNotes.Rewrite(
            sections: [
                .init(heading: "Fixed", items: ["- Games no longer freeze"]),
                .init(heading: "New", items: ["Steam games", " "]),
                .init(heading: "Fixed", items: ["Sound works again"]),
            ],
            internalChanges: ["sc release signs updates"]
        )
        #expect(ReleaseNotes.markdown(rewrite) == """
        ### New

        - Steam games

        ### Fixed

        - Games no longer freeze
        - Sound works again

        <details>
        <summary>Behind the scenes</summary>

        - sc release signs updates

        </details>
        """)
    }

    @Test("No internal changes means no details block")
    func noInternal() {
        let notes = ReleaseNotes.markdown(.init(sections: [.init(heading: "Improved", items: ["Faster"])], internalChanges: []))
        #expect(notes == "### Improved\n\n- Faster")
    }

    @Test("The update window gets everything but the details")
    func updateWindow() {
        let notes = "### Fixed\n\n- A fix\n\n<details>\n<summary>Behind the scenes</summary>\n\n- Tooling\n\n</details>\n"
        #expect(ReleaseNotes.forUpdateWindow(notes) == "### Fixed\n\n- A fix")
        #expect(ReleaseNotes.forUpdateWindow("<details>\n\n- Only tooling\n\n</details>").hasPrefix("Behind-the-scenes"))
        #expect(ReleaseNotes.forUpdateWindow("### Features\n\n- Plain cog notes") == "### Features\n\n- Plain cog notes")
    }

    @Test("Claude Code's stream says what it's doing", arguments: [
        (#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git show 1a2b3c"}}]}}"#, "Running git show 1a2b3c"),
        (#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/repo/docs/steam.md"}}]}}"#, "Reading steam.md"),
        (#"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"…"},{"type":"tool_use","name":"Grep","input":{"pattern":"Steam"}}]}}"#, "Searching for Steam"),
        (#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"StructuredOutput","input":{}}]}}"#, "Writing the notes"),
        (#"{"type":"assistant","message":{"content":[{"type":"text","text":"Let me look."}]}}"#, "Thinking"),
    ])
    func streamActivity(line: String, expected: String) {
        guard case .activity(let text) = ReleaseNotes.StreamEvent(line: line) else {
            Issue.record("No activity in \(line)")
            return
        }
        #expect(text == expected)
    }

    @Test("The stream's result carries the notes; other lines are ignored")
    func streamResult() throws {
        let line = #"{"type":"result","is_error":false,"structured_output":{"sections":[{"heading":"Fixed","items":["Sound works"]}],"internalChanges":[]}}"#
        guard case .result(let reply) = ReleaseNotes.StreamEvent(line: line) else {
            Issue.record("No result")
            return
        }
        #expect(reply.structured_output == .init(sections: [.init(heading: "Fixed", items: ["Sound works"])], internalChanges: []))
        #expect(ReleaseNotes.StreamEvent(line: #"{"type":"system","subtype":"init"}"#) == nil)
        #expect(ReleaseNotes.StreamEvent(line: #"{"type":"user","message":{"content":[]}}"#) == nil)
        #expect(ReleaseNotes.StreamEvent(line: "Error: not logged in") == nil)
    }
}

@Suite("Local settings (.env)")
struct DotEnvTests {
    @Test("Lines read as a shell would: comments, export, quotes, last one wins")
    func parses() {
        let values = DotEnv.parse("""
            # The DSN
            SENTRY_DSN="https://key@o1.ingest.sentry.io/2"
            export SENTRY_ORG = 'nancy'
            SENTRY_PROJECT=first
            SENTRY_PROJECT=second-chance

            EMPTY=
            not a setting
            """)
        #expect(values["SENTRY_DSN"] == "https://key@o1.ingest.sentry.io/2")
        #expect(values["SENTRY_ORG"] == "nancy")
        #expect(values["SENTRY_PROJECT"] == "second-chance")
        #expect(values["EMPTY"] == "")
        #expect(values.count == 4)
    }

    @Test("Hiding the test host's windows reaches it only when set")
    func hideTestUI() {
        #expect(TestRunner.hostEnvironment(dotEnv: ["SECOND_CHANCE_HIDE_TEST_UI": "1", "SENTRY_DSN": "x"])
            == ["TEST_RUNNER_SECOND_CHANCE_HIDE_TEST_UI": "1"])
        #expect(TestRunner.hostEnvironment(dotEnv: ["SECOND_CHANCE_HIDE_TEST_UI": ""]).isEmpty)
        #expect(TestRunner.hostEnvironment(dotEnv: [:]).isEmpty)
    }
}

@Suite("Integration progress board")
struct GameBoardTests {
    @Test("Games building side by side each keep their own stage, and the launching one leads the status line")
    func boardWithGamesSideBySide() {
        let board = GameBoard(games: ["stay-tuned", "blue-moon", "old-clock"].compactMap { Catalog.game(slug: $0) })
        board.apply(ProgressRecord(event: "game", slug: "stay-tuned", phase: "started"))
        board.apply(ProgressRecord(event: "game", slug: "blue-moon", phase: "started"))
        board.apply(ProgressRecord(event: "stage", text: "Game installing", source: "disk", slug: "stay-tuned"))
        board.apply(ProgressRecord(event: "stage", text: "Copying the disc", source: "disk", slug: "blue-moon"))
        #expect(board.rows.map(\.stage) == ["Game installing", "Copying the disc", nil])
        #expect(board.statusLine == "0/3 games · blue-moon: Copying the disc · also running: stay-tuned")

        board.apply(ProgressRecord(event: "game", slug: "stay-tuned", phase: "launching"))
        #expect(board.statusLine == "0/3 games · stay-tuned: launching · also running: blue-moon")

        // A finished game's late stage line doesn't bring it back.
        board.apply(ProgressRecord(event: "game", slug: "blue-moon", phase: "finished", result: "passed", seconds: 9))
        board.apply(ProgressRecord(event: "stage", text: "Saving", source: "disk", slug: "blue-moon"))
        #expect(board.rows[1].stage == nil)
        #expect(board.statusLine == "1/3 games · stay-tuned: launching")
    }

    @Test("The table charges a game for its own build and launch, and shows waiting apart")
    func tableSplitsTheTime() throws {
        let board = GameBoard(games: ["stay-tuned", "blue-moon"].compactMap { Catalog.game(slug: $0) })
        let record = try #require(ProgressRecord.decode(
            #"{"event":"game","slug":"stay-tuned","phase":"finished","result":"passed","seconds":200,"#
            + #""buildSeconds":120,"launchSeconds":30,"queuedSeconds":50,"peakBytes":3500000000}"#
        ))
        board.apply(record)
        #expect(board.peakBytes == ["disk/stay-tuned": 3_500_000_000])
        let table = TestRunner.gameTable(board, showSource: false)
        #expect(table.headers == ["Game", "Engine", "Result", "Build", "Launch", "Waited", "Disk"])
        #expect(table.rows[0].count == 7)

        let unwaited = GameBoard(games: ["blue-moon"].compactMap { Catalog.game(slug: $0) })
        unwaited.apply(ProgressRecord(event: "game", slug: "blue-moon", phase: "finished", result: "passed", seconds: 9))
        #expect(TestRunner.gameTable(unwaited, showSource: false).headers == ["Game", "Engine", "Result", "Build", "Launch"])
    }

    @Test("A finished game's warnings are kept on its row")
    func gameWarnings() throws {
        let board = GameBoard(games: ["stay-tuned"].compactMap { Catalog.game(slug: $0) })
        board.apply(try #require(ProgressRecord.decode(
            #"{"event":"game","slug":"stay-tuned","phase":"finished","result":"passed","seconds":20,"warnings":["No splash screen was recognised"]}"#
        )))
        #expect(board.rows[0].warnings == ["No splash screen was recognised"])
        #expect(board.rows[0].status == "passed")
    }

    @Test("Each game's largest build size is kept between runs")
    func integrationSizesKeepTheLargest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-sizes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let sizes = IntegrationSizes(testResults: dir)
        #expect(sizes.load().isEmpty)
        try sizes.record(["disk/stay-tuned": 300, "disk/blue-moon": 100])
        try sizes.record(["disk/stay-tuned": 200, "steam/blue-moon": 50])
        #expect(sizes.load() == ["disk/stay-tuned": 300, "disk/blue-moon": 100, "steam/blue-moon": 50])
    }
}

@Suite("Leaked Safari helpers")
struct LeakedHelpersTests {
    static let path = "/System/Library/PrivateFrameworks/SafariPlatformSupport.framework/Versions/A/XPCServices/"
        + "com.apple.SafariPlatformSupport.Helper.xpc/Contents/MacOS/com.apple.SafariPlatformSupport.Helper"

    @Test("Helpers are found in a process listing, by pid")
    func findsHelpers() {
        let listing = ["    1 /sbin/launchd", "  999 /Applications/Safari.app/Contents/MacOS/Safari",
                       "  120 \(Self.path)", "  100 \(Self.path)"].joined(separator: "\n")
        #expect(LeakedHelpers.pids(listing: listing) == [100, 120])
    }

    @Test("Before a run, all but the newest few are ended once there are more than a Mac in use has")
    func endsAllButNewest() {
        #expect(LeakedHelpers.toEnd(Array(100..<125)) == Array(100..<120))
    }

    @Test("Before a run, a few are left alone")
    func leavesAFew() {
        #expect(LeakedHelpers.toEnd(Array(100..<110)).isEmpty)
    }
}

@Suite("Signing builds")
struct SigningTests {
    @Test("A release's Developer ID is found by its own name, not the development one's")
    func developerIdentity() {
        let both = """
          1) 492DD13E7DA496C0DC71AA23997DB5BD3A22114E "Developer ID Application: Someone (ABCDE12345)"
          2) 35E94C0D29115DD25A212BCD3F7039311005129F "Apple Development: someone@example.com (ABCDE12345)"
             2 valid identities found
        """
        #expect(Signing.identity(Signing.developerIDPrefix, findIdentityOutput: both) == "492DD13E7DA496C0DC71AA23997DB5BD3A22114E")
        #expect(Signing.developmentIdentity(findIdentityOutput: both) == "35E94C0D29115DD25A212BCD3F7039311005129F")
    }

    @Test("Only an Apple Development identity is one the project can sign with, named by its hash")
    func developmentIdentity() {
        let mine = """
          1) 35E94C0D29115DD25A212BCD3F7039311005129F "Apple Development: someone@example.com (ABCDE12345)"
             1 valid identities found
        """
        #expect(Signing.developmentIdentity(findIdentityOutput: mine) == "35E94C0D29115DD25A212BCD3F7039311005129F")
        #expect(Signing.developmentIdentity(findIdentityOutput: "     0 valid identities found\n") == nil)
        #expect(Signing.developmentIdentity(findIdentityOutput: "  1) 00AA \"Developer ID Application: Someone (ABCDE12345)\"\n") == nil)
    }

    @Test("An identity that can't be used signs ad hoc and says why; one that can signs with it")
    func choiceByProbe() {
        #expect(Signing.choice(for: .usable) == .identity)
        let none = Signing.choice(for: .none)
        #expect(none.overrides == Signing.adHocOverrides)
        #expect(none.note?.contains("no Apple Development certificate") == true)
        let locked = Signing.choice(for: .unusable(Signing.reason(fromCodesignOutput: "x: errSecInternalComponent")))
        #expect(locked.overrides == Signing.adHocOverrides)
        #expect(locked.note?.contains("login keychain") == true)
    }

    @Test("adhoc asks nothing of the keychain, CI is ad hoc without a word, and SC_SIGN is checked")
    func requested() async throws {
        #expect(try await Signing.choose(.adhoc, environment: [:]) == .adHoc(nil))
        #expect(try await Signing.choose(nil, environment: ["SC_SIGN": "adhoc"]) == .adHoc(nil))
        #expect(try await Signing.choose(nil, environment: ["CI": "true"]) == .adHoc(nil))
        await #expect(throws: SCError.self) { try await Signing.choose(nil, environment: ["SC_SIGN": "maybe"]) }
    }

    @Test("codesign's keychain complaint becomes a few plain words")
    func reasons() {
        // What tryIdentity looks for before trying again in the GUI session.
        #expect(Signing.reason(fromCodesignOutput: "/tmp/x: errSecInternalComponent\n") == Signing.lockedReason)
        #expect(Signing.reason(fromCodesignOutput: "User interaction is not allowed.") == Signing.lockedReason)
        #expect(Signing.reason(fromCodesignOutput: "error: The specified item could not be found in the keychain.\n")
            == "error: The specified item could not be found in the keychain.")
        #expect(Signing.reason(fromCodesignOutput: "") == "codesign failed")
    }
}

@Suite("Which games a test run takes")
struct TestGameSelectionTests {
    private let ui = UI(environment: TerminalEnvironment(isInteractive: false, isColored: false, canReadKeys: false),
                        mode: .raw, logsDir: FileManager.default.temporaryDirectory)

    @Test("Games named are the games run")
    func named() throws {
        #expect(try TestCommandSupport.resolve(["old-clock", "skifree"], ui: ui).map(\.slug) == ["old-clock", "skifree"])
    }

    @Test("Only !<game>s: every game but those")
    func allBut() throws {
        let games = try TestCommandSupport.resolve(["!white-wolf", "!skifree"], ui: ui).map(\.slug)
        #expect(games.count == Catalog.games.count - 2)
        #expect(!games.contains("white-wolf") && !games.contains("skifree"))
        #expect(games.contains("old-clock"))
    }

    @Test("!<game> beside games named leaves it out of them")
    func namedBut() throws {
        #expect(try TestCommandSupport.resolve(["old-clock", "skifree", "!skifree"], ui: ui).map(\.slug) == ["old-clock"])
    }

    @Test("An unknown game, a bare !, or leaving out every game named is an error")
    func errors() {
        #expect(throws: SCError.self) { try TestCommandSupport.resolve(["!not-a-game"], ui: ui) }
        #expect(throws: SCError.self) { try TestCommandSupport.resolve(["!"], ui: ui) }
        #expect(throws: SCError.self) { try TestCommandSupport.resolve(["skifree", "!skifree"], ui: ui) }
    }
}

@Suite("Host names")
struct HostNameTests {
    @Test("A screen is named for the Mac when its user is at the console, else user@mac")
    func screen() {
        #expect(HostName.screen(of: "me", host: "mac", consoleUser: "me") == "mac")
        #expect(HostName.screen(of: "slot-1", host: "mac", consoleUser: "me") == "slot-1@mac")
        #expect(HostName.screen(of: "me", host: "mac", consoleUser: nil) == "me@mac")
        #expect(HostName.short("mac.local") == "mac")
    }
}

@Suite("Signing for distribution and notarizing")
struct DistributionSigningTests {
    /// An app laid out as a release's is: a framework holding a helper tool,
    /// an app and an XPC service, an app holding a loose dylib, a resource
    /// bundle with no code, and links to all of it.
    private func makeApp() throws -> (root: URL, app: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sc-distribution-\(UUID().uuidString)")
        let app = root.appendingPathComponent("Main.app")
        let manager = FileManager.default
        func folder(_ path: String) throws -> URL {
            let url = app.appendingPathComponent(path)
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func machO(_ path: String) throws {
            // A 64-bit Mach-O's magic, as it's stored on disk.
            try Data([0xcf, 0xfa, 0xed, 0xfe, 0, 0, 0, 0]).write(to: app.appendingPathComponent(path))
        }
        func info(_ path: String, executable: String) throws {
            let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": executable], format: .xml, options: 0)
            try plist.write(to: app.appendingPathComponent(path))
        }
        _ = try folder("Contents/MacOS")
        try info("Contents/Info.plist", executable: "Main")
        try machO("Contents/MacOS/Main")

        let version = "Contents/Frameworks/Kit.framework/Versions/B"
        _ = try folder("\(version)/Resources")
        try info("\(version)/Resources/Info.plist", executable: "Kit")
        try machO("\(version)/Kit")
        try machO("\(version)/Helper")
        _ = try folder("\(version)/Updater.app/Contents/MacOS")
        try info("\(version)/Updater.app/Contents/Info.plist", executable: "Updater")
        try machO("\(version)/Updater.app/Contents/MacOS/Updater")
        _ = try folder("\(version)/XPCServices/Installer.xpc/Contents/MacOS")
        try info("\(version)/XPCServices/Installer.xpc/Contents/Info.plist", executable: "Installer")
        try machO("\(version)/XPCServices/Installer.xpc/Contents/MacOS/Installer")
        let framework = app.appendingPathComponent("Contents/Frameworks/Kit.framework")
        try manager.createSymbolicLink(atPath: framework.appendingPathComponent("Versions/Current").path, withDestinationPath: "B")
        for name in ["Kit", "Helper", "Resources"] {
            try manager.createSymbolicLink(atPath: framework.appendingPathComponent(name).path, withDestinationPath: "Versions/Current/\(name)")
        }

        _ = try folder("Contents/Resources/Template.app/Contents/MacOS")
        _ = try folder("Contents/Resources/Template.app/Contents/Frameworks")
        try info("Contents/Resources/Template.app/Contents/Info.plist", executable: "Template")
        try machO("Contents/Resources/Template.app/Contents/MacOS/Template")
        try machO("Contents/Resources/Template.app/Contents/Frameworks/helpers.dylib")

        _ = try folder("Contents/Resources/Data.bundle")
        try Data("not code".utf8).write(to: app.appendingPathComponent("Contents/Resources/Data.bundle/words.txt"))
        try Data("#!/bin/sh\n".utf8).write(to: app.appendingPathComponent("Contents/Resources/script"))
        return (root, app)
    }

    @Test("Every piece of code in an app is found once, innermost first, and nothing that isn't code")
    func nestedCode() throws {
        let (root, app) = try makeApp()
        defer { try? FileManager.default.removeItem(at: root) }
        let found = try DistributionSigning.nestedCode(in: app).map { $0.path.components(separatedBy: "/Main.app/").last ?? "" }
        let version = "Contents/Frameworks/Kit.framework/Versions/B"
        #expect(Set(found) == [
            "Contents/Frameworks/Kit.framework",
            "\(version)/Helper",
            "\(version)/Updater.app",
            "\(version)/XPCServices/Installer.xpc",
            "Contents/Resources/Template.app",
            "Contents/Resources/Template.app/Contents/Frameworks/helpers.dylib",
        ])
        #expect(found.count == 6)
        // What a bundle holds is signed before it.
        for (index, path) in found.enumerated() {
            #expect(!found[(index + 1)...].contains { $0.hasPrefix(path + "/") }, "\(path) comes before something inside it")
        }
    }

    @Test("A development signature's get-task-allow is dropped, and other entitlements kept")
    func entitlements() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>com.apple.security.cs.disable-library-validation</key><true/>
        <key>com.apple.security.get-task-allow</key><true/>
        </dict></plist>
        """
        let kept = try #require(try DistributionSigning.entitlements(fromCodesignXML: Data(xml.utf8)))
        let plist = try #require(try PropertyListSerialization.propertyList(from: kept, format: nil) as? [String: Bool])
        #expect(plist == ["com.apple.security.cs.disable-library-validation": true])

        let onlyDevelopment = xml.replacingOccurrences(of: "<key>com.apple.security.cs.disable-library-validation</key><true/>", with: "")
        #expect(try DistributionSigning.entitlements(fromCodesignXML: Data(onlyDevelopment.utf8)) == nil)
        #expect(try DistributionSigning.entitlements(fromCodesignXML: Data()) == nil)
    }

    @Test("notarytool's answers are read: the submission's status, and the log's issues")
    func notarytoolOutput() {
        let accepted = #"{"id":"2efe2717-52ef-43a5-96dc-0797e4ca1041","status":"Accepted","message":"Processing complete"}"#
        #expect(Notarization.submission(fromJSON: accepted)
            == .init(id: "2efe2717-52ef-43a5-96dc-0797e4ca1041", status: "Accepted", message: "Processing complete"))
        #expect(Notarization.submission(fromJSON: "Error: keychainLocked") == nil)

        let log = #"""
        {"status":"Invalid","issues":[
          {"severity":"error","path":"SecondChance.zip/Second Chance.app/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate",
           "message":"The signature does not include a secure timestamp."}
        ]}
        """#
        #expect(Notarization.issues(fromLogJSON: log)
            == ["SecondChance.zip/Second Chance.app/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate: The signature does not include a secure timestamp."])
        #expect(Notarization.issues(fromLogJSON: "{}").isEmpty)
    }

    @Test("The keychain profile is notary unless .env names another")
    func profile() {
        #expect(Notarization.profile(settings: [:]) == "notary")
        #expect(Notarization.profile(settings: ["NOTARY_KEYCHAIN_PROFILE": ""]) == "notary")
        #expect(Notarization.profile(settings: ["NOTARY_KEYCHAIN_PROFILE": "other"]) == "other")
    }
}

@Suite("Reaching the login keychain through the GUI session")
struct LoginKeychainTests {
    /// Whether this user is logged in at the Mac, so a job can be started in
    /// their GUI session.
    static let guiSessionExists: Bool = {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print", "gui/\(getuid())"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }()

    @Test("a file's added lines come whole, the last unfinished one only once it's done")
    func lines() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sc-lines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        var reader = LineReader(file: file)
        #expect(reader.read(finished: false).isEmpty)
        try Data("one\ntw".utf8).write(to: file)
        #expect(reader.read(finished: false) == ["one"])
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("o\nthree".utf8))
        try handle.close()
        #expect(reader.read(finished: false) == ["two"])
        #expect(reader.read(finished: true) == ["three"])
        #expect(reader.read(finished: true).isEmpty)
    }

    @Test("the job runs the program with its arguments, its environment and folder, writing the status last")
    func job() throws {
        let job = GUISessionJob("codesign", ["--sign", "a b"], env: ["SC_TEST": "1", "HOME": nil], cwd: URL(fileURLWithPath: "/tmp"),
                                mergeOutput: false)
        let plist = job.propertyList
        let arguments = try #require(plist["ProgramArguments"] as? [String])
        #expect(Array(arguments.suffix(4)) == ["sc-job", "codesign", "--sign", "a b"])
        let environment = try #require(plist["EnvironmentVariables"] as? [String: String])
        #expect(environment["SC_TEST"] == "1")
        #expect(environment["HOME"] == nil)
        #expect(environment["SC_JOB_DIR"] == job.folder.path)
        #expect(plist["WorkingDirectory"] as? String == "/tmp")
        #expect(job.script.hasSuffix("mv \"$SC_JOB_DIR/status.part\" \"$SC_JOB_DIR/status\""))
        #expect(job.script.contains("2>\"$SC_JOB_DIR/err\""))
        #expect(GUISessionJob("x", [], env: [:], cwd: nil, mergeOutput: true).script.contains("2>&1"))
    }

    @Test("a job in the GUI session hands back its output, errors and status",
          // Needs this user logged in at the Mac: there's no GUI session to start a job in otherwise.
          .enabled(if: guiSessionExists))
    func roundTrip() async throws {
        let collected = try await GUISessionJob("/bin/sh", ["-c", "launchctl managername; echo \"$SC_TEST\" >&2; exit 3"],
                                                env: ["SC_TEST": "said"], cwd: nil, mergeOutput: false).collect()
        #expect(collected.status == 3)
        #expect(collected.output == "Aqua\n")
        #expect(collected.error == "said\n")

        let lines = Mutex<[String]>([])
        let status = try await GUISessionJob("/bin/sh", ["-c", "echo one; echo two >&2; printf three"], env: [:], cwd: nil, mergeOutput: true)
            .stream { line in lines.withLock { $0.append(line) } }
        #expect(status == 0)
        #expect(lines.withLock { $0 } == ["one", "two", "three"])
    }
}
