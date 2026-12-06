import ArgumentParser
import Foundation
import WrappBuilderTool
import Noora

struct ReleaseCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "release",
        abstract: "Prepare a release: version, changelog, notes, tests and a Release build.",
        discussion: """
        Works out the next version from the conventional commits since the last \
        tag (cocogitto, configured in cog.toml), writes it into the SecondChance \
        and WrappTemplate targets, regenerates CHANGELOG.md and the release notes, \
        runs the unit tests, then builds a Release app, signs it with the Developer \
        ID, has Apple notarize it, zips it, commits and tags it. Pushing and creating the GitHub release are asked first — at the \
        start, if you'd rather it publish once built than wait for you to check \
        the build — so publishing stays a decision you make. With --pre beta \
        it makes a pre-release (2.1.0-beta.1), which installed copies aren't \
        offered.
        """
    )

    @OptionGroup var global: GlobalOptions

    @Option(help: ArgumentHelp("Use this version instead of the one cog computes.", valueName: "X.Y.Z[-label.N]"))
    var version: String?

    @Option(name: .customLong("pre"), help: ArgumentHelp(
        "Release a pre-release with this label, such as beta or rc.",
        discussion: "The version is the next one's, numbered after the last pre-release of it: 2.1.0-beta.1, then 2.1.0-beta.2. "
            + "It's published as a GitHub pre-release, so installed copies aren't offered it.",
        valueName: "label"
    ))
    var pre: String?

    @Flag(name: [.customLong("dry-run"), .customShort("n")], help: "Show what the release would contain; write nothing.")
    var dryRun = false

    @Flag(help: "Version, changelog and notes only; no tests or build.")
    var notesOnly = false

    @Flag(help: ArgumentHelp(
        "Build and package the next version without changing the repo.",
        discussion: "No changelog, notes, commit or tag, and no tests: the version is written into the project for the build and put back afterwards."
    ))
    var buildOnly = false

    @Flag(help: "Don't run the unit tests before building.")
    var skipTests = false

    @Flag(help: ArgumentHelp(
        "Sign with the Developer ID, but don't send the app to Apple to notarize (--build-only).",
        discussion: "For a quick build to try out, or one made offline. A release is always notarized."
    ))
    var skipNotarization = false

    @Flag(help: ArgumentHelp(
        "Use the notes generated from the commit messages as they are.",
        discussion: "Otherwise Claude Code, when it's installed, rewrites them for players."
    ))
    var plainNotes = false

    @Option(help: ArgumentHelp(
        "The model Claude Code rewrites the notes with.",
        discussion: "An alias such as sonnet or opus, or a full model name. Pass default for Claude Code's own default.",
        valueName: "model"
    ))
    var notesModel = "sonnet"

    @Option(help: ArgumentHelp(
        "How hard Claude Code thinks over the notes: low, medium, high, xhigh or max.",
        discussion: "Most of the rewrite's time is thinking, so this sets how long it takes. Pass default for Claude Code's own.",
        valueName: "level"
    ))
    var notesEffort = "low"

    func validate() throws {
        if dryRun && notesOnly { throw ValidationError("--dry-run and --notes-only can't be combined.") }
        if buildOnly && (dryRun || notesOnly) { throw ValidationError("--build-only can't be combined with --dry-run or --notes-only.") }
        if skipNotarization && !buildOnly { throw ValidationError("--skip-notarization is for --build-only: a release is always notarized.") }
        if !["default", "low", "medium", "high", "xhigh", "max"].contains(notesEffort) {
            throw ValidationError("--notes-effort is low, medium, high, xhigh, max or default.")
        }
        if let version, !ProjectVersion.isSemanticVersion(version.hasPrefix("v") ? String(version.dropFirst()) : version) {
            throw ValidationError("'\(version)' isn't a three-part semantic version (X.Y.Z, or X.Y.Z-beta.1 for a pre-release).")
        }
        if let pre {
            if version != nil { throw ValidationError("--version names the whole version: give a pre-release as --version X.Y.Z-\(pre).N, without --pre.") }
            if !ProjectVersion.isPrereleaseLabel(pre) { throw ValidationError("--pre is a lowercase word such as beta or rc.") }
        }
    }

    func run() async throws {
        var session = try Session.start(global)
        // The person runs a release, at their own screen: its README pictures may open windows there.
        session.here = true
        let release = Release(session: session, dryRun: dryRun, buildOnly: buildOnly, notarize: !skipNotarization,
                              prereleaseLabel: pre, plainNotes: plainNotes,
                              notesModel: notesModel == "default" ? nil : notesModel,
                              notesEffort: notesEffort == "default" ? nil : notesEffort)
        try await release.run(versionOverride: version.map { $0.hasPrefix("v") ? String($0.dropFirst()) : $0 },
                              build: !dryRun && !notesOnly, test: !dryRun && !notesOnly && !buildOnly && !skipTests)
    }
}

private struct Release {
    let session: Session
    let dryRun: Bool
    /// Build the next version and leave the repo as it was: no changelog,
    /// notes, commit or tag, and the project file put back afterwards.
    let buildOnly: Bool
    /// Send the app to Apple to notarize; off with `--skip-notarization`.
    let notarize: Bool
    /// `--pre`: the label of the pre-release cog numbers (`beta` → `X.Y.Z-beta.N`).
    let prereleaseLabel: String?
    /// Skip Claude Code's rewrite of the notes.
    let plainNotes: Bool
    /// `--model` for the rewrite, or nil for Claude Code's default.
    let notesModel: String?
    /// `--effort` for the rewrite, or nil for Claude Code's default.
    let notesEffort: String?
    var repo: Repo { session.repo }
    var ui: UI { session.ui }

    func git(_ args: [String]) async throws -> Proc.Collected {
        try await Proc.collect("git", ["-C", repo.root.path] + args)
    }

    var notesFile: URL { repo.releaseDir.appendingPathComponent("RELEASE_NOTES.md") }
    var zip: URL { repo.releaseDir.appendingPathComponent("SecondChance.zip") }
    /// Sparkle's update feed, published with the zip (docs/updates.md).
    var appcast: URL { repo.releaseDir.appendingPathComponent("appcast.xml") }
    /// The zip sent to Apple, made before the ticket is stapled to the app.
    var notarizationZip: URL { repo.releaseDir.appendingPathComponent("SecondChance-notarization.zip") }

    func run(versionOverride: String?, build: Bool, test: Bool) async throws {
        // A release that stops partway — a failed test or build, or Ctrl-C —
        // would leave the version bump and changelog behind, and the next
        // attempt then refuses to start on the dirty tree. So everything it
        // writes is taken back out before the error is reported — only what
        // it wrote: anything else changed in those files, before or during
        // the run, stays. The zip and appcast are only removed: packaging
        // deletes the previous ones before writing.
        // What an earlier release left in build/release goes first, so
        // nothing there can be taken for this one's; a dry run writes nothing.
        if !dryRun { try clearReleaseDir() }
        let rollback = FileRollback([repo.pbxproj, repo.changelog, notesFile] + readmeScreenshots)
        let created = [zip, appcast].filter { !FileManager.default.fileExists(atPath: $0.path) }
        let committed: (version: String, branch: String, publishWhenBuilt: Bool)?
        do {
            committed = try await perform(versionOverride: versionOverride, build: build, test: test, rollback: rollback)
        } catch {
            await restore(rollback, removing: created, reason: "Release stopped")
            throw error
        }
        if buildOnly {
            // The build has the version baked in; the repo goes back as it was.
            await restore(rollback, removing: [], reason: "Build only")
            if let committed {
                ui.success("Built v\(committed.version) — not committed or tagged.", takeaways: [TerminalText(stringLiteral: repo.display(zip))])
            }
            return
        }
        // Outside the rollback: once committed, the files are the commit's,
        // and a failed push mustn't put the old ones back over it.
        if let committed {
            try await publish(version: committed.version, branch: committed.branch, ask: !committed.publishWhenBuilt)
        }
    }

    /// Refuse to release while an engine's download has gone from where its
    /// module says: Second Chance carries no engine, so nobody who hasn't
    /// prepared it already could build a game that needs it.
    private func checkEngineSources() async throws {
        let problems = try await ui.progressStep("Engine downloads", success: "Engine downloads are where their modules say") { _ in
            try await EngineSources.check(modules: repo.modules)
        }
        guard problems.isEmpty else {
            throw SCError("Release stopped: \(EngineSources.summary(problems))",
                          hints: problems.map(\.description) + EngineSources.advice(problems))
        }
    }

    /// Run the linters. On a failure, ask whether to release anyway, defaulting
    /// to no; a dry run only reports it, and a run that can't ask stops.
    private func checkLint() async throws {
        let failed = await Lint.run(session: session)
        guard !failed.isEmpty else { return }
        ui.warning("Lint failed: \(failed.joined(separator: ", ")).", next: "Fix it and run ./sc lint, or release anyway.")
        if dryRun { return }
        guard try ui.confirm("Continue the release with lint failures?", default: false) == true else {
            throw SCError("Release stopped: lint failed (\(failed.joined(separator: ", "))).",
                          hints: ["./sc lint shows the problems; swiftlint --fix fixes many Swift ones."])
        }
    }

    /// Empty build/release of whatever an earlier release left there,
    /// keeping the folder itself (a Finder window may have it open).
    private func clearReleaseDir() throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: repo.releaseDir.path) else { return }
        let contents = try manager.contentsOfDirectory(at: repo.releaseDir, includingPropertiesForKeys: nil)
        guard !contents.isEmpty else { return }
        for item in contents {
            do {
                try manager.removeItem(at: item)
            } catch {
                throw SCError("Couldn't clear \(repo.display(item)) out of \(repo.display(repo.releaseDir)): \(error.localizedDescription)",
                              hints: ["Remove it by hand, then run the release again."])
            }
        }
        ui.line(ui.format("\(.success("✔︎ Cleared \(repo.display(repo.releaseDir)) (\(contents.count) left from before)"))"))
    }

    /// Remove the app an earlier release built, before building over it.
    /// That one is signed with the Developer ID and notarized, so macOS's
    /// App Management protection refuses a terminal without that permission
    /// the writes Xcode makes into it (re-copying `Bundles` and `Modules`),
    /// and the build fails with "You don't have permission to save the file".
    private func removePreviousRelease(_ app: URL) throws {
        guard FileManager.default.fileExists(atPath: app.path) else { return }
        do {
            try FileManager.default.removeItem(at: app)
        } catch {
            throw SCError("Couldn't remove the previous release's \(repo.display(app)): \(error.localizedDescription)",
                          hints: ["Move it to the Bin in Finder, or allow your terminal under System Settings → Privacy & Security → App Management, then run the release again."])
        }
        ui.line(ui.format("\(.success("✔︎ Removed the previous release's \(repo.display(app))"))"))
    }

    /// Take the release's writes back out of the files, and remove the
    /// packaged files in `removing` — the ones it created.
    private func restore(_ rollback: FileRollback, removing: [URL], reason: String) async {
        let outcome = await rollback.restore()
        var undone = outcome.undone.map(repo.display)
        var failed = outcome.failed.map { "\(repo.display($0.url)): \($0.reason)" }
        for file in removing where FileManager.default.fileExists(atPath: file.path) {
            do {
                try FileManager.default.removeItem(at: file)
                undone.append(repo.display(file))
            } catch {
                failed.append("\(repo.display(file)): \(error.localizedDescription)")
            }
        }
        if !undone.isEmpty {
            ui.line(ui.format("\(.accent("↩︎ \(reason) — put back \(undone.joined(separator: ", "))."))"))
        }
        if !failed.isEmpty {
            ui.warning("Couldn't undo every change the release made — check `git status`.",
                       next: TerminalText(stringLiteral: failed.joined(separator: "\n")))
        }
    }

    /// Returns the release's version and branch, and whether to publish
    /// without asking again, once it's committed and tagged (for
    /// --build-only, once it's packaged), or nil when it stopped short of
    /// that (a dry run, --notes-only).
    private func perform(
        versionOverride: String?, build: Bool, test: Bool, rollback: FileRollback
    ) async throws -> (version: String, branch: String, publishWhenBuilt: Bool)? {
        try Proc.require("cog", brew: "cocogitto")
        if build { try Proc.require("xcbeautify", brew: "xcbeautify") }

        // 1. Preflight
        let branch = try await ui.progressStep("Preflight", success: "Preflight checked") { _ in
            try await preflight()
        }

        // Over SSH (or from an agent's shell) the login keychain is shut, so
        // what needs it runs in the person's GUI session when they're logged
        // in at the Mac (`LoginKeychain`), and the questions stay here.
        if build && !dryRun, await LoginKeychain.reachThroughGUISessionIfNeeded(), LoginKeychain.announce() {
            ui.detail("This shell isn't in your GUI session (as over SSH), so the builds and what needs the login keychain "
                + "(signing, notarizing, the Sparkle key) run there, as launchd jobs.")
        }

        // Lint, before anything is generated: a release can go out with lint
        // failures, but only when someone says so.
        try await checkLint()
        try await checkEngineSources()
        // Found out now rather than after the tests and the build.
        let developerID = build && !dryRun ? try await retrying { try await checkDistribution() } : nil
        let sentry = build && !dryRun && !buildOnly ? try await checkSentryUpload() : nil
        if build && !dryRun && !buildOnly { try await checkSparkleKey() }

        // Asked now, while someone is here to answer: the tests, build and
        // symbols upload take long enough that they may have walked away,
        // and a release left waiting at the publish prompt is half done.
        let publishWhenBuilt = try build && !dryRun && !buildOnly
            && ui.confirm("Once it's built, push it and create the GitHub release straight away, without waiting for you to check the build?") == true

        // 2. Version
        let lastTag = try await git(["describe", "--tags", "--abbrev=0", "--match", "v*"])
        let previous = lastTag.succeeded ? lastTag.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let version = try await resolveVersion(override: versionOverride, previous: previous)
        let isPrerelease = ProjectVersion.isPrerelease(version)
        // CFBundleVersion, kept monotonic off the commit count.
        let buildNumber = try await git(["rev-list", "--count", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = versionOverride != nil ? "from --version" : "up from \(previous ?? "no tag")"
        let kind = isPrerelease ? ", a pre-release" : ""
        ui.line(ui.format("\(.primary("🏷  v\(version)"))") + ui.format("\(.muted("  build \(buildNumber), \(origin)\(kind)"))"))

        var notes: String
        if buildOnly {
            notes = ""
        } else {
            // A pre-release's notes say what's new since the one before it; a
            // release's say everything since the last release, as its readers
            // may never have had a pre-release.
            let notesFrom = isPrerelease ? previous : try await lastReleaseTag()
            let range = notesFrom.map { "\($0)..HEAD" } ?? "HEAD"
            let notesResult = try await Proc.collect("cog", ["changelog", range, "--template", repo.notesTemplate.path], cwd: repo.root)
            notes = Changelog.trimLeadingBlankLines(notesResult.output)
            guard !notes.isEmpty else {
                throw SCError("cog produced empty release notes for \(range).")
            }
            notes = await readableNotes(notes, range: range)
        }

        // 3. Project version
        let pbxproj = try String(contentsOf: repo.pbxproj, encoding: .utf8)
        let rewritten = try ProjectVersion.rewrite(pbxproj, version: version, build: buildNumber)
        let oldVersion = ProjectVersion.current(in: pbxproj) ?? "?"
        if dryRun {
            ui.line(ui.format("\(.accent("🔎 Dry run — would set MARKETING_VERSION \(oldVersion) → \(version) in \(ProjectVersion.versionedTargets.joined(separator: ", ")):"))"))
            ui.line(try await diff(pbxproj, rewritten).split(separator: "\n").map { "   " + $0 }.joined(separator: "\n"))
            ui.line(ui.format("\(.accent("🔎 Dry run — release notes would read:"))"))
            ui.line(notes.split(separator: "\n", omittingEmptySubsequences: false).map { "   " + $0 }.joined(separator: "\n"))
            ui.line(ui.format("\(.accent("Skipped the build — a release would also upload its debug symbols to Sentry."))"))
            return nil
        }
        try await rollback.write(rewritten, to: repo.pbxproj)
        ui.line(ui.format("\(.success("✔︎ MARKETING_VERSION \(oldVersion) → \(version), CURRENT_PROJECT_VERSION → \(buildNumber)"))"))

        // 4. Changelog and notes
        try FileManager.default.createDirectory(at: repo.releaseDir, withIntermediateDirectories: true)
        if !buildOnly {
            let existing = try? String(contentsOf: repo.changelog, encoding: .utf8)
            let date = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }()
            if let existing, Changelog.hasSection(for: version, in: existing) {
                // Usually left over from an earlier attempt at this release, so
                // missing whatever has been committed since. Without a terminal
                // to ask, keep it: replacing it would drop any hand edits.
                if try ui.confirm("CHANGELOG.md already has a \(version) section. Replace it with the notes generated now?") == true {
                    try await rollback.write(Changelog.replacing(version: version, date: date, notes: notes, in: existing),
                                             to: repo.changelog)
                    ui.line(ui.format("\(.success("✔︎ CHANGELOG.md (replaced the \(version) section)"))"))
                } else {
                    ui.warning("CHANGELOG.md already has a \(version) section — leaving it alone.")
                }
            } else {
                try await rollback.write(Changelog.adding(version: version, date: date, notes: notes, to: existing),
                                         to: repo.changelog)
                ui.line(ui.format("\(.success("✔︎ CHANGELOG.md"))"))
            }
            // CHANGELOG.md is where the notes are edited, as it's the copy
            // that's committed; everything else is made from its section.
            notes = try reviewNotes(version: version)
            try await rollback.write(notes + "\n", to: notesFile)
            ui.line(ui.format("\(.success("✔︎ \(repo.display(notesFile))"))"))
        }

        guard build else {
            ui.line(ui.format("\(.accent("Skipped the tests and build (--notes-only)."))"))
            return nil
        }

        // 5. Tests
        if test {
            let runner = TestRunner(session: session)
            // Not ensureTestBuild(AppBuildOptions()): an option group built
            // with init() rather than parsed has no values, and reading one traps.
            try await runner.xcode.buildForTesting()
            let unit = try await runner.unit(stamp: UI.timestamp())
            guard unit.status == 0 else {
                throw SCError("Unit tests failed — not building a release from this.", exitCode: unit.status)
            }
        }

        // 6. Build and package
        let app = repo.releaseProducts.appendingPathComponent("Second Chance.app")
        try removePreviousRelease(app)
        // Never ad hoc: a release signed ad hoc would lose its users' permissions at every update.
        try await Xcode(session: session, sign: .identity).buildApp(configuration: "Release")
        guard FileManager.default.fileExists(atPath: app.path) else {
            throw SCError("The build reported success but \(repo.display(app)) is missing.")
        }
        try checkSentryDSN(in: app)
        guard let developerID else { throw SCError("Building a release without having found the Developer ID to sign it with.") }
        try await retrying { try await signForDistribution(app, identity: developerID) }
        // A bundle whose signature doesn't hold up (a file changed after
        // signing, a nested one unsigned) installs, then won't open.
        let verified = try await Proc.collect("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard verified.succeeded else {
            throw SCError("\(repo.display(app))'s code signature doesn't verify.", hints: [verified.error])
        }
        if notarize {
            try await retrying { try await notarizeAndStaple(app) }
        } else {
            ui.warning("Not notarized (--skip-notarization): a copy downloaded from elsewhere won't open without approval in System Settings → Privacy & Security.")
        }
        try await ui.progressStep("Package", success: "Packaged \(repo.display(zip))") { _ in
            try? FileManager.default.removeItem(at: zip)
            // ditto, not zip: an app is full of symlinks and extended
            // attributes (code signatures) that `zip` would flatten.
            let result = try await Proc.collect("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
            guard result.succeeded else { throw SCError("ditto failed: \(result.error)") }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int).map {
            ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
        } ?? "?"
        let archs = (try? await Proc.collect("/usr/bin/lipo", ["-archs", app.appendingPathComponent("Contents/MacOS/Second Chance").path]))?
            .output.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
        let sha = (try? await Proc.collect("/usr/bin/shasum", ["-a", "256", zip.path]))?
            .output.split(separator: " ").first.map(String.init) ?? "?"
        await ui.table(headers: ["", ""], rows: [
            ["Version", "v\(version)"], ["Build", buildNumber], ["Zip", repo.display(zip)],
            ["Size", size], ["Architectures", archs], ["sha256", sha],
        ])

        if buildOnly { return (version, branch, false) }

        // The README's pictures of the app, retaken from this build. Not from
        // a pre-release's: the README shows what people download, the latest
        // release.
        let screenshots = isPrerelease ? [] : try await retakeReadmeScreenshots(app: app, rollback: rollback)

        // 7. Debug symbols, so crash reports from this version can be read.
        if let sentry { try await retrying { try await uploadDebugSymbols(to: sentry) } }

        // 8. The update feed. Sparkle in the installed apps reads it from the
        // latest GitHub release and only installs what this key signed.
        try await retrying { try await writeAppcast(app: app, version: version, notes: ReleaseNotes.forUpdateWindow(notes)) }

        // 9. Commit and tag locally — still undoable, so the rollback covers
        // them too. Pushing is what other people see, so `run` asks first.
        try await retrying { try await commitAndTag(version: version, also: screenshots) }
        return (version, branch, publishWhenBuilt)
    }

    /// The notes rewritten by Claude Code for players, or cog's notes as they
    /// are with `--plain-notes`, without Claude Code, or when the rewrite
    /// fails — a release never stops for want of nicer notes.
    private func readableNotes(_ notes: String, range: String) async -> String {
        if plainNotes { return notes }
        guard Proc.which("claude") != nil else {
            ui.detail("Claude Code isn't installed, so the notes are the commit messages as they are.")
            return notes
        }
        let title = "Rewrite the notes with Claude Code"
        let logFile = try? ui.makeLogFile("release-notes")
        let handle = logFile.flatMap { try? FileHandle(forWritingTo: $0) }
        defer { try? handle?.close() }
        let rewritten: String? = try? await ui.progressStep(title, success: "Rewrote the notes for players") { update in
            let prompt = try String(contentsOf: repo.notesPrompt, encoding: .utf8)
            // Whole messages: the bodies say what each change was for, which
            // the summaries in the notes leave out.
            let log = try await git(["log", "--no-merges", "--format=commit %h%n%B", range])
            guard log.succeeded else { throw SCError("git log failed: \(log.error)") }
            // The spinner says what Claude Code is doing and for how long,
            // redrawn each second so the time moves between its steps.
            let status = StepStatus(title: title, update: update)
            let ticking = Task {
                while !Task.isCancelled {
                    status.redraw()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            defer { ticking.cancel() }
            let rewrite = try await ReleaseNotes.rewrite(
                notes: notes, commits: log.output, prompt: prompt, model: notesModel, effort: notesEffort, cwd: repo.root,
                log: LogSink(file: handle), activity: { status.set($0) }
            )
            return ReleaseNotes.markdown(rewrite)
        }
        if let logFile { ui.detail("Claude Code's session: \(repo.display(logFile))") }
        guard let rewritten else {
            ui.warning("Using the notes from the commit messages as they are.",
                       next: "Check Claude Code works with `claude -p hello`, or pass --plain-notes.")
            return notes
        }
        return rewritten
    }

    /// Pause so the version's CHANGELOG.md section can be edited before
    /// anything else uses it, then read back whatever it now says. With no
    /// terminal to ask, the notes are used as written.
    private func reviewNotes(version: String) throws -> String {
        let section = { () throws -> String in
            let text = try String(contentsOf: repo.changelog, encoding: .utf8)
            guard let notes = Changelog.section(for: version, in: text), !notes.isEmpty else {
                throw SCError("CHANGELOG.md has no notes under its \(version) heading.")
            }
            return notes
        }
        let editHint = "📝 The release notes are the \(version) section of CHANGELOG.md. Edit them there now if you want to"
            + " — the GitHub release and the update window use that section once you continue."
        ui.line(ui.format("\(.accent(editHint))"))
        ui.line(try section().split(separator: "\n", omittingEmptySubsequences: false).map { "   " + $0 }.joined(separator: "\n"))
        if try ui.confirm("Done with the notes? Continue the release with CHANGELOG.md's \(version) section as it is now?", default: true) == false {
            throw SCError("Stopped at the release notes.", hints: ["Run sc release again when you're ready."])
        }
        return try section()
    }

    /// The Developer ID to sign the release with, once it has signed a test
    /// file here, and, unless notarizing is skipped, notarytool's keychain
    /// profile checked with Apple: both need the login keychain, which only
    /// the person's own GUI session can open, and the build takes a while.
    private func checkDistribution() async throws -> String {
        let profile = Notarization.profile(settings: DotEnv.load(repo))
        return try await ui.progressStep("Developer ID", success: notarize
            ? "The Developer ID and the notarytool profile \(profile) can be used here"
            : "The Developer ID can be used here") { _ in
            let identity = try await Signing.developerID()
            if notarize { try await Notarization.check(profile: profile) }
            return identity
        }
    }

    /// Sign the whole app again with the Developer ID (`DistributionSigning`),
    /// and check that every piece of it is signed as notarization needs.
    private func signForDistribution(_ app: URL, identity: String) async throws {
        try await ui.progressStep("Sign with the Developer ID", success: "Signed with the Developer ID") { update in
            try await DistributionSigning.sign(app, identity: identity) { update("Sign with the Developer ID — \($0)") }
            let problems = try await DistributionSigning.problems(in: app)
            guard problems.isEmpty else {
                throw SCError("Some of the app isn't signed as notarization needs.", hints: problems)
            }
        }
    }

    /// Send the app to Apple, wait for it to be notarized (usually a few
    /// minutes), and staple the ticket to it, so the zip made after holds it.
    private func notarizeAndStaple(_ app: URL) async throws {
        let profile = Notarization.profile(settings: DotEnv.load(repo))
        try await ui.progressStep("Notarize", success: "Notarized and stapled") { update in
            try? FileManager.default.removeItem(at: notarizationZip)
            defer { try? FileManager.default.removeItem(at: notarizationZip) }
            let zipped = try await Proc.collect("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, notarizationZip.path])
            guard zipped.succeeded else { throw SCError("ditto failed: \(zipped.error)") }
            update("Notarize — waiting for Apple")
            _ = try await Notarization.submit(notarizationZip, profile: profile)
            update("Notarize — stapling the ticket")
            try await Notarization.staple(app)
        }
    }

    /// A release built without `SENTRY_DSN` in `.env` would send no failure
    /// reports, and nothing would say so. Stops the release; a `--build-only`
    /// build, for trying out, only warns.
    private func checkSentryDSN(in app: URL) throws {
        let plists = [
            app.appendingPathComponent("Contents/Info.plist"),
            app.appendingPathComponent("Contents/Resources/WrappTemplate.app/Contents/Info.plist"),
        ]
        let missing = plists.filter { plist in
            let dsn = NSDictionary(contentsOf: plist)?["SentryDSN"] as? String ?? ""
            return dsn.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !missing.isEmpty else { return }
        let message = "The build has no Sentry DSN, so it would send no failure reports."
        let hint = "Set SENTRY_DSN in .env (see .env.example) and build again."
        if buildOnly {
            ui.warning("\(message) \(hint)")
        } else {
            throw SCError(message, hints: [hint] + missing.map { "No SentryDSN in \(repo.display($0))" })
        }
    }

    /// Where the debug symbols go, and the sign-in that lets them.
    struct SentryUpload {
        let cli: String
        let org: String
        let project: String
        /// The token from the login keychain; nil when sentry-cli's own
        /// sign-in (`sentry-cli login`, kept in `~/.sentryclirc`) is used.
        let token: String?
    }

    /// Everything the debug symbols' upload needs, checked before the tests
    /// and the build rather than after them. A missing sign-in is asked
    /// about (`retrying`): sign in, then try again, or stop.
    private func checkSentryUpload() async throws -> SentryUpload {
        guard let sentryCLI = Proc.which("sentry-cli") else {
            throw SCError("sentry-cli isn't installed, and the release's debug symbols need uploading.",
                          hints: ["brew install getsentry/tools/sentry-cli"])
        }
        let settings = DotEnv.load(repo)
        guard let org = settings["SENTRY_ORG"], !org.isEmpty,
              let project = settings["SENTRY_PROJECT"], !project.isEmpty else {
            throw SCError(".env doesn't name the Sentry organisation and project to upload debug symbols to.",
                          hints: ["Set SENTRY_ORG and SENTRY_PROJECT in .env (see .env.example)."])
        }
        return try await retrying {
            let lookup = try await LoginKeychain.collect("/usr/bin/security", ["find-generic-password", "-s", "sentry-auth-token", "-w"])
            let token = lookup.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if lookup.succeeded, !token.isEmpty {
                return SentryUpload(cli: sentryCLI, org: org, project: project, token: token)
            }
            if try await sentryCLISignedIn(sentryCLI) {
                return SentryUpload(cli: sentryCLI, org: org, project: project, token: nil)
            }
            throw SCError("sentry-cli isn't signed in to Sentry, and there's no Sentry auth token in the login keychain.",
                          hints: ["Sign in in another terminal: sentry-cli login",
                                  "or: security add-generic-password -s sentry-auth-token -a \"$USER\" -w <token> (docs/releasing.md)"])
        }
    }

    /// Whether sentry-cli's own configuration signs it in, as
    /// `sentry-cli login` leaves it.
    private func sentryCLISignedIn(_ sentryCLI: String) async throws -> Bool {
        let info = try await Proc.collect(sentryCLI, ["info", "--config-status-json"], env: ["SENTRY_LOAD_DOTENV": "0"], cwd: repo.root)
        struct Status: Decodable {
            struct Auth: Decodable { let successful: Bool? }
            let auth: Auth?
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: Data(info.output.utf8)) else { return false }
        return status.auth?.successful == true
    }

    /// Upload the Release build's debug symbols to Sentry, and keep a zip of
    /// them beside the release. A crash report from this version is
    /// unreadable without them, and the next build overwrites them, so a
    /// failure stops the release here, before anything is published.
    private func uploadDebugSymbols(to sentry: SentryUpload) async throws {
        let symbols = ["Second Chance.app.dSYM", "WrappTemplate.app.dSYM"].map { repo.releaseProducts.appendingPathComponent($0) }
        for dSYM in symbols where !FileManager.default.fileExists(atPath: dSYM.path) {
            throw SCError("The Release build left no \(repo.display(dSYM)).")
        }

        let archive = repo.releaseDir.appendingPathComponent("dSYMs.zip")
        try await ui.progressStep("Debug symbols", success: "Uploaded the debug symbols to Sentry, and kept \(repo.display(archive))") { _ in
            try? FileManager.default.removeItem(at: archive)
            let staging = repo.releaseDir.appendingPathComponent("dSYMs")
            try? FileManager.default.removeItem(at: staging)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            for dSYM in symbols {
                try FileManager.default.copyItem(at: dSYM, to: staging.appendingPathComponent(dSYM.lastPathComponent))
            }
            let zipped = try await Proc.collect("/usr/bin/ditto", ["-c", "-k", "--keepParent", staging.path, archive.path])
            guard zipped.succeeded else { throw SCError("ditto failed: \(zipped.error)") }

            // The organisation and project are passed in, and it reads no
            // .env of its own. The keychain's token, when there is one,
            // overrides the sign-in in ~/.sentryclirc.
            var env: [String: String?] = ["SENTRY_ORG": sentry.org, "SENTRY_PROJECT": sentry.project, "SENTRY_LOAD_DOTENV": "0"]
            if let token = sentry.token { env["SENTRY_AUTH_TOKEN"] = token }
            let upload = try await Proc.collect(sentry.cli, ["debug-files", "upload", "--wait", staging.path], env: env, cwd: repo.root)
            guard upload.succeeded else {
                throw SCError("sentry-cli couldn't upload the debug symbols.", hints: [upload.output + upload.error])
            }
        }
    }

    /// The Sparkle key, checked before the tests and the build, as the
    /// feed is written after them. Its tools come with the Sparkle package,
    /// which the build fetches: until a build has, it's checked only when
    /// the feed is written.
    private func checkSparkleKey() async throws {
        let generateKeys = repo.sparkleTools.appendingPathComponent("generate_keys")
        let infoPlist = repo.root.appendingPathComponent("SecondChance/Info.plist")
        guard FileManager.default.isExecutableFile(atPath: generateKeys.path),
              let appKey = NSDictionary(contentsOf: infoPlist)?["SUPublicEDKey"] as? String else { return }
        try await retrying {
            try await ui.progressStep("Sparkle key", success: "The Sparkle signing key is in the login keychain") { _ in
                try await checkSparkleKey(generateKeys: generateKeys, appKey: appKey)
            }
        }
    }

    /// Fail unless the login keychain holds the Sparkle key whose public
    /// half is `appKey`, the one installed copies check updates against.
    private func checkSparkleKey(generateKeys: URL, appKey: String) async throws {
        let lookup = try await LoginKeychain.collect(generateKeys.path, ["-p"])
        let keychainKey = lookup.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard lookup.succeeded, !keychainKey.isEmpty else {
            throw SCError("There's no Sparkle signing key in the login keychain.",
                          hints: ["Import it in another terminal with `\(repo.display(generateKeys)) -f <exported key file>` (docs/updates.md)."])
        }
        guard keychainKey == appKey else {
            throw SCError("The keychain's Sparkle key isn't the one in SecondChance/Info.plist.",
                          hints: ["Keychain: \(keychainKey)", "Info.plist: \(appKey)",
                                  "Installed copies would reject an update signed with it (docs/updates.md)."])
        }
    }

    /// Run a step that can fail for a reason the person can put right while
    /// the release waits: a key or sign-in missing from the keychain, the
    /// network, Apple's or Sentry's service. Stopping would mean the tests,
    /// the build and notarization again, so on a failure it shows why and
    /// asks whether to try again. No, or no one to ask, stops the release
    /// as before. Ctrl-C isn't asked about.
    private func retrying<T>(_ step: () async throws -> T) async throws -> T {
        while true {
            do {
                return try await step()
            } catch {
                if error is CancellationError || Task.isCancelled || !ui.canPrompt { throw error }
                let shown = error as? SCError ?? SCError(error.localizedDescription)
                if shown.alreadyReported { throw error }
                ui.error(shown)
                guard try ui.confirm("Try that step again? Put it right first; no stops the release.", default: true) == true else {
                    throw SCError.reported(exitCode: shown.exitCode)
                }
            }
        }
    }

    /// Sign the zip with the Sparkle key in the login keychain and write
    /// `appcast.xml` for it, with the release notes embedded. Stops if the
    /// key isn't the one the app checks updates against: the release would
    /// publish, and every installed copy would then refuse it.
    private func writeAppcast(app: URL, version: String, notes: String) async throws {
        let generateKeys = repo.sparkleTools.appendingPathComponent("generate_keys")
        let generateAppcast = repo.sparkleTools.appendingPathComponent("generate_appcast")
        guard FileManager.default.isExecutableFile(atPath: generateAppcast.path) else {
            throw SCError("Can't find Sparkle's tools in \(repo.display(repo.sparkleTools)).",
                          hints: ["The build downloads them with the Sparkle package — check it resolved."])
        }
        let infoPlist = app.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: infoPlist),
              let appKey = info["SUPublicEDKey"] as? String,
              let feed = info["SUFeedURL"] as? String,
              let feedRange = feed.range(of: "/releases/latest/download/") else {
            throw SCError("\(repo.display(infoPlist)) has no SUPublicEDKey, or no SUFeedURL pointing at a GitHub release.")
        }
        let repoURL = String(feed[..<feedRange.lowerBound])

        try await ui.progressStep("Update feed", success: "Signed the update and wrote \(repo.display(appcast))") { _ in
            try await checkSparkleKey(generateKeys: generateKeys, appKey: appKey)

            // generate_appcast reads every archive in a directory, finds the
            // notes by the archive's name and moves things it considers old
            // aside — so it gets a directory of its own each time.
            let staging = repo.releaseDir.appendingPathComponent("appcast-staging")
            try? FileManager.default.removeItem(at: staging)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.linkItem(at: zip, to: staging.appendingPathComponent(zip.lastPathComponent))
            try (notes + "\n").write(to: staging.appendingPathComponent("SecondChance.md"), atomically: true, encoding: .utf8)

            try? FileManager.default.removeItem(at: appcast)
            let result = try await LoginKeychain.collect(generateAppcast.path, [
                "--embed-release-notes",
                "--download-url-prefix", "\(repoURL)/releases/download/v\(version)/",
                "--full-release-notes-url", "\(repoURL)/releases",
                "--link", repoURL,
                "-o", appcast.path,
                staging.path,
            ])
            guard result.succeeded, FileManager.default.fileExists(atPath: appcast.path) else {
                throw SCError("generate_appcast failed.", hints: [result.output + result.error])
            }
        }
    }

    /// The README's pictures of the app (`sc screenshot app --on-screen
    /// --state welcome --out docs/`).
    private var readmeScreenshots: [URL] {
        ["light", "dark"].map { repo.root.appendingPathComponent("docs/app-welcome-\($0).png") }
    }

    /// Retake the README's pictures from the release's `app`, keeping each
    /// only where it looks different from the committed one
    /// (`ImageComparison`): the files changed, for the release commit. A
    /// failure is only warned about: a release doesn't stop for a picture.
    /// A picture that came out at a lower resolution than the committed one
    /// (a 1× display) is asked about: try again, once a Retina display is
    /// connected, or go on without it. With no one to ask, it's warned about.
    private func retakeReadmeScreenshots(app: URL, rollback: FileRollback) async throws -> [URL] {
        while true {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sc-release-screenshots-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            var changed: [(file: URL, picture: Data)] = []
            var lowerResolution: [URL] = []
            do {
                let pictures = try await takeReadmeScreenshots(Screenshots(session: session, app: app), into: folder)
                for picture in pictures {
                    let committed = repo.root.appendingPathComponent("docs").appendingPathComponent(picture.lastPathComponent)
                    guard readmeScreenshots.contains(committed) else { continue }
                    let new = try Data(contentsOf: picture)
                    switch (try? Data(contentsOf: committed)).map({ ImageComparison.compare($0, new) }) ?? .different {
                    case .same: continue
                    case .lowerResolution: lowerResolution.append(committed)
                    case .different: changed.append((committed, new))
                    }
                }
            } catch {
                ui.warning("Couldn't retake the README's screenshots, so they're left as they are: \(error.localizedDescription)")
                return []
            }
            if !lowerResolution.isEmpty {
                let names = lowerResolution.map(repo.display).joined(separator: " and ")
                let question = "\(names) came out at a lower resolution than the committed ones, as this Mac's display isn't Retina."
                switch try ui.choose(question, from: LowResolutionAnswer.allCases) {
                case .retry?:
                    continue
                case .keep?:
                    ui.line(ui.format("\(.muted("Keeping the committed \(names)."))"))
                case nil:
                    ui.warning("\(names) came out at a lower resolution on this Mac's display — keeping the committed ones.")
                }
            }
            // Only once it's settled, so a retry doesn't leave a 1× picture written.
            for (file, picture) in changed {
                try await rollback.write(picture, to: file)
            }
            let files = changed.map(\.file)
            ui.line(ui.format("\(.success(files.isEmpty ? "✔︎ README screenshots unchanged" : "✔︎ README screenshots updated: \(files.map(repo.display).joined(separator: ", "))"))"))
            return files
        }
    }

    /// What to do about README pictures that came out at a lower resolution.
    private enum LowResolutionAnswer: CaseIterable, CustomStringConvertible {
        case retry, keep

        var description: String {
            switch self {
            case .retry: "Try again (connect a Retina display first)"
            case .keep: "Go on with the release, keeping the committed pictures"
            }
        }
    }

    /// The README's pictures, on this Mac's own screen: the person runs a
    /// release there.
    private func takeReadmeScreenshots(_ screenshots: Screenshots, into folder: URL) async throws -> [URL] {
        try await screenshots.take(targets: [.app], states: ["welcome"], onScreen: true, into: folder)
    }

    /// The release commit and its tag. If either fails, whatever was done is
    /// taken back out of git, leaving the files for `run`'s rollback.
    private func commitAndTag(version: String, also extra: [URL] = []) async throws {
        let tag = "v\(version)"
        let files = [repo.pbxproj.path, repo.changelog.path] + extra.map(\.path)
        try await ui.progressStep("Commit and tag", success: "Committed and tagged \(tag)") { _ in
            let add = try await git(["add", "--"] + files)
            guard add.succeeded else { throw SCError("git add failed: \(add.error)") }
            let commit = try await git(["commit", "-m", "chore(release): \(tag)", "--"] + files)
            guard commit.succeeded else {
                _ = try? await git(["reset", "-q", "--"] + files)
                throw SCError("git commit failed.", hints: [commit.output + commit.error])
            }
            let tagged = try await git(["tag", "-a", tag, "-m", tag])
            guard tagged.succeeded else {
                // Mixed reset: the commit goes, its changes stay in the tree
                // for the rollback to put back.
                _ = try? await git(["reset", "-q", "HEAD~1"])
                throw SCError("git tag failed: \(tagged.error)")
            }
        }
    }

    /// Push the branch and tag and create the GitHub release, if the user said
    /// so at the start or says so now (`ask`). Otherwise — or with no
    /// terminal to ask — print the commands. A
    /// failure here leaves the commit and tag alone: they're correct, and
    /// whatever didn't happen can be run by hand.
    private func publish(version: String, branch: String, ask: Bool) async throws {
        let tag = "v\(version)"
        let isPrerelease = ProjectVersion.isPrerelease(version)
        let what = isPrerelease ? "pre-release" : "release"
        let push = ["git", "push", "origin", branch, tag]
        // As a draft, published only once both files are seen on it: the
        // apps' update feed is releases/latest/download/appcast.xml, so a
        // published release missing its appcast breaks every update check.
        // A pre-release is marked as one, which GitHub never makes the
        // latest, so the feed stays the last release's and installed copies
        // aren't offered it.
        let release = ["gh", "release", "create", tag, repo.display(zip), repo.display(appcast), "--title", tag,
                       "--notes-file", repo.display(notesFile), "--draft"] + (isPrerelease ? ["--prerelease"] : [])
        let undraft = ["gh", "release", "edit", tag, "--draft=false"]
        let pushLine = push.map(Self.shellQuoted).joined(separator: " ")
        let releaseLine = (release + ["&&"] + undraft).map(Self.shellQuoted).joined(separator: " ")

        guard try !ask || ui.confirm("Push \(branch) and \(tag) to origin, and create the GitHub \(what)?") == true else {
            ui.success("\(tag) is committed and tagged locally. To publish:", takeaways: [TerminalText(stringLiteral: pushLine), TerminalText(stringLiteral: releaseLine)])
            return
        }
        // Each step throws its failure from inside, so it ends on a ✖ rather
        // than its success message.
        try await retrying {
            try await ui.progressStep("Push", success: "Pushed \(branch) and \(tag)") { _ in
                let pushed = try await git(["push", "origin", branch, tag])
                guard pushed.succeeded else {
                    throw SCError("git push failed — \(tag) is still committed and tagged locally.",
                                  hints: [pushed.error, "Then run: \(pushLine) && \(releaseLine)"])
                }
            }
        }
        let created = try await ui.progressStep("GitHub \(what)", success: "Created the \(tag) \(what)") { _ in
            let created = try await gh(Array(release.dropFirst()))
            guard created.succeeded else {
                throw SCError("gh release create failed — \(tag) is pushed.", hints: [created.error, "Then run: \(releaseLine)"])
            }
            let assets = try await gh(["release", "view", tag, "--json", "assets", "--jq", ".assets[].name"])
            let names = Set(assets.output.split(separator: "\n").map(String.init))
            let expected = [zip.lastPathComponent, appcast.lastPathComponent]
            guard assets.succeeded, expected.allSatisfy(names.contains) else {
                throw SCError("The \(tag) draft release is missing \(expected.filter { !names.contains($0) }.joined(separator: " and ")), so it wasn't published.",
                              hints: ["Upload what's missing to the draft (gh release upload \(tag) <file>), then: \(undraft.joined(separator: " "))"])
            }
            let published = try await gh(Array(undraft.dropFirst()))
            guard published.succeeded else {
                throw SCError("The \(tag) release was created as a draft, but publishing it failed.",
                              hints: [published.error, "Then run: \(undraft.joined(separator: " "))"])
            }
            // Its address now, published: the one `gh release create` printed
            // is the draft's (…/releases/tag/untagged-…), which stops working.
            let view = try await gh(["release", "view", tag, "--json", "url", "--jq", ".url"])
            let url = view.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return view.succeeded && !url.isEmpty ? url : "gh release view \(tag) --web"
        }
        let link = TerminalText(stringLiteral: created)
        ui.success(isPrerelease ? "\(tag) is out as a pre-release." : "\(tag) is released.", takeaways: [link])
    }

    private static func shellQuoted(_ word: String) -> String {
        word.allSatisfy { $0.isLetter || $0.isNumber || "-_./:=@".contains($0) } ? word : "\"\(word)\""
    }

    /// Returns the current branch.
    private func preflight() async throws -> String {
        guard FileManager.default.fileExists(atPath: repo.pbxproj.path) else { throw SCError("Can't find \(repo.display(repo.pbxproj)).") }
        guard FileManager.default.fileExists(atPath: repo.notesTemplate.path) else { throw SCError("Can't find \(repo.display(repo.notesTemplate)).") }

        // A dirty tree would get swept into the release commit, and the
        // version bump needs to be the only change in it. A build-only run
        // commits nothing and puts the project file back byte for byte, so
        // uncommitted work is safe — and gets built.
        if !dryRun && !buildOnly {
            let status = try await git(["status", "--porcelain"])
            if !status.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw SCError("The working tree isn't clean.", hints: ["Commit or stash first (or use --dry-run).", status.output])
            }
        }

        if !dryRun && !buildOnly { try await checkGitHubAccess() }

        var warnings: [(message: TerminalText, next: TerminalText?)] = []
        defer { ui.warnings(warnings) }

        let branch = try await git(["rev-parse", "--abbrev-ref", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        if branch != "main" { warnings.append(("On branch '\(branch)', not main.", nil)) }

        // The push comes last, after the tests, the build, the symbols and
        // the commit and tag: find out now if it would be refused.
        if !dryRun && !buildOnly {
            try await checkInStepWithOrigin(branch: branch)
        }

        let hookPath = try await git(["rev-parse", "--git-path", "hooks/commit-msg"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let hook = hookPath.hasPrefix("/") ? hookPath : repo.root.appendingPathComponent(hookPath).path
        if !FileManager.default.isExecutableFile(atPath: hook) {
            warnings.append(("cog's commit-msg hook isn't installed here.", "Run `sc setup` to lint messages as you commit."))
        }

        // A message cog can't parse silently vanishes from the changelog —
        // worth knowing, but pushed history can't always be rewritten, so
        // it's a warning rather than a stop.
        let lint = try await Proc.collect("cog", ["check"], cwd: repo.root)
        if !lint.succeeded {
            let bad = (lint.output + lint.error).split(separator: "\n").filter { $0.contains("Commit message:") }
            warnings.append(("Some commits since the last tag aren't valid conventional commits; they'll be missing from the release notes.",
                             TerminalText(stringLiteral: bad.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n"))))
        }
        return branch
    }

    /// Fail unless `branch` can be pushed as it is: not behind origin's, nor
    /// gone its own way. Ahead is fine, and what a release usually is.
    private func checkInStepWithOrigin(branch: String) async throws {
        let fetched = try await git(["fetch", "origin", branch])
        guard fetched.succeeded else {
            throw SCError("Couldn't fetch \(branch) from origin to check the release can be pushed.", hints: [fetched.error])
        }
        let counts = try await git(["rev-list", "--left-right", "--count", "HEAD...origin/\(branch)"])
        let parts = counts.output.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard counts.succeeded, parts.count == 2 else {
            throw SCError("Couldn't compare \(branch) with origin's.", hints: [counts.error])
        }
        if parts[1] > 0 {
            throw SCError("\(branch) is \(parts[1]) commit\(parts[1] == 1 ? "" : "s") behind origin's, so the release couldn't be pushed.",
                          hints: ["Pull (or rebase onto origin/\(branch)) first, then release."])
        }
    }

    /// Publishing ends with `gh release create`, after the tag is pushed, so
    /// an account that can't write to the repo would fail there with the
    /// release half done — and GitHub answers it with a 404, which gh puts
    /// down to a missing "workflow" scope. Find out before anything is written.
    private func checkGitHubAccess() async throws {
        try Proc.require("gh", brew: "gh")
        let account = try await gh(["api", "user", "--jq", ".login"])
        guard account.succeeded else {
            throw SCError("gh isn't signed in to GitHub, so it can't create the release.",
                          hints: [account.error, "Run: gh auth login"])
        }
        let login = account.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let view = try await gh(["repo", "view", "--json", "nameWithOwner,viewerPermission",
                                 "--jq", ".nameWithOwner + \" \" + .viewerPermission"])
        guard view.succeeded else {
            throw SCError("gh can't see this repo as \(login).", hints: [view.error])
        }
        let fields = view.output.split(separator: " ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let repoName = fields.first ?? "this repo"
        let permission = fields.last ?? ""
        guard ["WRITE", "MAINTAIN", "ADMIN"].contains(permission) else {
            throw SCError(
                "gh is signed in as \(login), who can't publish releases to \(repoName) (permission: \(permission.lowercased())).",
                hints: ["Sign gh in to the repo owner's account (gh auth login) and sc uses it here by itself,"
                        + " or switch to one that can publish: gh auth switch, or set GH_TOKEN for this run."]
            )
        }
    }

    /// Run gh as the account named after the repo's GitHub owner when gh is
    /// signed in to one, as gh has no per-repo account and its active one may
    /// be another (a work account, say) that can't publish here. Otherwise,
    /// or when GH_TOKEN already says which account, gh picks as usual.
    func gh(_ args: [String]) async throws -> Proc.Collected {
        var env: [String: String?] = [:]
        if ProcessInfo.processInfo.environment["GH_TOKEN"] == nil, let owner = try await gitHubOwner() {
            let token = try await Proc.collect("gh", ["auth", "token", "--user", owner])
            let value = token.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.succeeded, !value.isEmpty { env["GH_TOKEN"] = value }
        }
        return try await Proc.collect("gh", args, env: env, cwd: repo.root)
    }

    /// The owner in origin's GitHub URL — git@github.com:owner/repo.git,
    /// https://github.com/owner/repo — or nil for anything else.
    private func gitHubOwner() async throws -> String? {
        let url = try await git(["config", "--get", "remote.origin.url"]).output
        return url.firstMatch(of: #/github\.com[:\/]([^\/]+)\//#).map { String($0.1) }
    }

    private func resolveVersion(override: String?, previous: String?) async throws -> String {
        let version: String
        if let override {
            version = override
        } else {
            // cog prints the version on stdout and nothing else when it has
            // one to give. When no commit warrants a bump it prints an
            // explanation instead and still exits 0, so the output is checked
            // rather than the status.
            // With --pre, cog numbers it after the last pre-release of the
            // same version (beta.1, beta.2…); without, the version after
            // pre-releases is theirs without the label.
            let pre = prereleaseLabel.map { ["--pre", "\($0).*"] } ?? []
            let bumped = try await Proc.collect("cog", ["bump", "--auto", "--dry-run", "--skip-untracked"] + pre, cwd: repo.root)
            let last = bumped.output.split(separator: "\n").last.map(String.init) ?? ""
            let candidate = last.hasPrefix("v") ? String(last.dropFirst()) : last
            guard ProjectVersion.isSemanticVersion(candidate) else {
                throw SCError(
                    "No releasable commits since \(previous ?? "the start").",
                    hints: ["Only feat, fix and breaking changes bump the version — use --version to force a release anyway."]
                )
            }
            version = candidate
        }
        guard ProjectVersion.isSemanticVersion(version) else { throw SCError("'\(version)' isn't a three-part semantic version.") }
        if prereleaseLabel != nil, !ProjectVersion.isPrerelease(version) {
            throw SCError("cog gave \(version) for a pre-release, with no pre-release label.", hints: ["Give the version with --version X.Y.Z-label.N."])
        }
        if try await git(["rev-parse", "-q", "--verify", "refs/tags/v\(version)"]).succeeded {
            try await clearLocalTag("v\(version)")
        }
        return version
    }

    /// The newest release's tag reachable from HEAD, leaving out
    /// pre-releases (`v2.1.0-beta.1`), or nil when there's none.
    private func lastReleaseTag() async throws -> String? {
        let tag = try await git(["describe", "--tags", "--abbrev=0", "--match", "v*", "--exclude", "v*-*"])
        return tag.succeeded ? tag.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// A tag for this version is here already. On origin, that version is
    /// released, so the release stops. Only here, it's usually left by an
    /// earlier attempt that was taken back, so ask whether to delete it.
    private func clearLocalTag(_ tag: String) async throws {
        // --exit-code: 2 when origin has no such tag.
        let remote = try await git(["ls-remote", "--tags", "--exit-code", "origin", "refs/tags/\(tag)"])
        if remote.status == 0 {
            throw SCError("Tag \(tag) already exists, on origin too: that version has been released.",
                          hints: ["Use --version to release another version."])
        }
        guard remote.status == 2 else {
            throw SCError("Tag \(tag) already exists here, and checking whether origin has it failed.",
                          hints: [remote.error.trimmingCharacters(in: .whitespacesAndNewlines), "If it's only here: git tag -d \(tag)"])
        }
        let commit = try await git(["log", "-1", "--format=%h %s", "\(tag)^{commit}"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let onBranch = try await git(["merge-base", "--is-ancestor", "\(tag)^{commit}", "HEAD"]).succeeded
        let place = "\(commit)\(onBranch ? "" : ", which isn't on this branch")"
        if dryRun {
            ui.warning("Tag \(tag) exists only here (on \(place)). A release would ask whether to delete it.")
            return
        }
        guard try ui.confirm("Tag \(tag) exists here but not on origin (on \(place)), likely left by an earlier attempt. Delete it and carry on?") == true else {
            throw SCError("Tag \(tag) already exists here (not on origin).", hints: ["Delete it with git tag -d \(tag), or use --version to release another version."])
        }
        let deleted = try await git(["tag", "-d", tag])
        guard deleted.succeeded else { throw SCError("Couldn't delete tag \(tag).", hints: [deleted.error]) }
        ui.line(ui.format("\(.success("✔︎ Deleted the local tag \(tag)"))"))
    }

    private func diff(_ old: String, _ new: String) async throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a"), b = dir.appendingPathComponent("b")
        try old.write(to: a, atomically: true, encoding: .utf8)
        try new.write(to: b, atomically: true, encoding: .utf8)
        let result = try await Proc.collect("/usr/bin/diff", ["-u", a.path, b.path])
        // Drop the two file-name header lines.
        return result.output.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(2).joined(separator: "\n")
    }
}

/// A progress step's message while Claude Code works: the step, what it's
/// doing now, and how long the step has taken.
private final class StepStatus: @unchecked Sendable {
    private let lock = NSLock()
    private let title: String
    private let update: @Sendable (String) -> Void
    private let started = Date()
    private var doing = "Starting"

    init(title: String, update: @escaping @Sendable (String) -> Void) {
        self.title = title
        self.update = update
    }

    func set(_ activity: String) {
        lock.withLock { doing = activity }
        redraw()
    }

    func redraw() {
        let elapsed = DurationText.text(Int(Date().timeIntervalSince(started)))
        update("\(title) — \(lock.withLock { doing }) (\(elapsed))")
    }
}
