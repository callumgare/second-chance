//
//  FailureReporter.swift
//  Shared
//
//  Sends failures and crashes to Sentry, at the detail the person chose
//  (`ReportingPreferences`). Second Chance and every wrapp start it straight
//  after logging. Everything that touches the SDK is in this module, which
//  WrappPuppeteer doesn't link. docs/failure-reports.md has the whole story.

import Foundation
import Logging
import os
// Sentry's Objective-C types (`Event`, …) aren't annotated for concurrency;
// they are handed between queues only where the SDK itself allows it.
@preconcurrency import Sentry
import SecondChanceKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Reporting")

nonisolated public enum FailureReporter {

    public enum Process: String, Sendable {
        case app
        case wrapp
    }

    /// Where reports go: `SentryDSN` in the Info.plist, written at build
    /// time from `SENTRY_DSN` in the repo's `.env` (stamp-sentry-dsn.sh). A
    /// build without one — a fork's, a contributor's — sends nothing. Not a
    /// secret: a DSN can only send events, and every copy carries it.
    static var bundledDSN: String {
        (Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }

    private struct State {
        var process: Process?
        var started = false
        /// Where this process keeps a log per run, for a detailed report of
        /// the previous run's crash.
        var runLogs: (directory: URL, prefix: String)?
        /// The SDK's own events already held back for `previousRunCrashed`.
        /// Each is held back once: should one come round again untagged,
        /// it is dropped rather than sent round for ever.
        var heldBack: Set<String> = []
        /// A first failure whose screen is asking how detailed to send it.
        /// Sent basic if the process leaves before it is answered, unless
        /// Settings has since said otherwise (`unansweredDetail`).
        var unanswered: FailureReport?
        /// The redactor each event being sent was put together with, by
        /// event id, so `scrub` numbers its placeholders as the event's zip
        /// did: `<folder-1>` is one folder throughout a report.
        var redactors: [String: ReportRedactor] = [:]
        /// The files the game this process runs reads as it starts, which
        /// every report lists (`setStartupFiles`).
        var startupFiles: StartupFiles?
    }
    private static let state = OSAllocatedUnfairLock(initialState: State())
    /// Entered while a report is being put together and handed to the SDK,
    /// so a process on its way out can wait for it.
    private static let sending = DispatchGroup()

    public static var isEnabled: Bool { state.withLock { $0.started } }

    /// Whether Sentry's crash handler is installed in this run, in which
    /// case `CrashMarker` installs none (see `CrashMarker.arm`).
    static var handlesCrashes: Bool { isEnabled }

    // MARK: Start

    /// Why reporting must stay off in this run, or nil when it may start.
    /// A Debug build reports nothing (we'd be reporting our own work in
    /// progress), nor does a headless build or a test — `NON_INTERACTIVE`
    /// covers the integration tests, and WrappPuppeteer marks the wrapps it
    /// drives with `SECOND_CHANCE_PUPPET_DIR`. `SECOND_CHANCE_REPORTING=1`
    /// or `0` overrides all of these.
    public static func disabledReason(environment env: [String: String], isDebugBuild: Bool, dsn: String) -> String? {
        if dsn.isEmpty { return "built without a Sentry DSN" }
        if let forced = env["SECOND_CHANCE_REPORTING"] {
            return forced == "1" ? nil : "SECOND_CHANCE_REPORTING=\(forced)"
        }
        if env["NON_INTERACTIVE"] == "true" { return "headless build" }
        if env["SECOND_CHANCE_PUPPET_DIR"] != nil { return "driven by WrappPuppeteer" }
        if env["XCTestConfigurationFilePath"] != nil { return "running tests" }
        if isDebugBuild { return "Debug build" }
        return nil
    }

    /// `SECOND_CHANCE_SENTRY_DSN` overrides the built-in one, to try a
    /// build against another project.
    public static var dsn: String {
        let override = ProcessInfo.processInfo.environment["SECOND_CHANCE_SENTRY_DSN"] ?? ""
        return override.isEmpty ? bundledDSN : override
    }

    public static var isDebugBuild: Bool { RunContext.isDebugBuild }

    /// Start the SDK, unless this run mustn't report. Call straight after
    /// `AppLogging.bootstrap`, and before `CrashMarker.arm()`, which leaves
    /// crashes to Sentry when it is on.
    public static func start(process: Process, game: String? = nil, engine: String? = nil) {
        state.withLock { $0.process = process }
        if let reason = disabledReason(environment: ProcessInfo.processInfo.environment,
                                       isDebugBuild: isDebugBuild, dsn: dsn) {
            logger.debug("Failure reports are off: \(reason)")
            return
        }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"

        SentrySDK.start { options in
            options.dsn = dsn
            options.releaseName = "second-chance@\(version)+\(build)"
            options.dist = build
            options.environment = isDebugBuild ? "development" : "production"
            options.sendDefaultPii = false

            // Failures and crashes, nothing else: no sessions, no tracing,
            // no automatic breadcrumbs or network capture. The only
            // breadcrumbs are the trail's (`addToTrail`), fixed words.
            options.enableCrashHandler = true
            options.enableUncaughtNSExceptionReporting = true
            options.enableAutoSessionTracking = false
            options.enableAutoPerformanceTracing = false
            options.tracesSampleRate = nil
            options.enableAppHangTracking = false
            options.enableMetricKit = false
            options.enableAutoBreadcrumbTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableNetworkTracking = false
            options.enableCaptureFailedRequests = false
            options.enableFileIOTracing = false
            options.enableSwizzling = false
            options.sendClientReports = false
            options.attachStacktrace = false
            options.maxBreadcrumbs = trailLength
            // ReportBundle keeps its zip well under this.
            options.maxAttachmentSize = 20 * 1024 * 1024

            options.beforeSend = { event in scrub(event) }
            // Metrics are success reports only, sent when the person said yes.
            options.beforeSendMetric = { metric in SuccessReporter.scrub(metric) }
        }
        SentrySDK.configureScope { scope in
            scope.setTag(value: process.rawValue, key: "process")
            if let game { scope.setTag(value: game, key: "game") }
            if let engine { scope.setTag(value: engine, key: "engine") }
            // What a crash nobody can explain yet might turn out to follow:
            // running from a translocated copy, or a Mac short of memory.
            scope.setTag(value: AppTranslocation.isTranslocated() ? "yes" : "no", key: "translocated")
            scope.setTag(value: "\(ProcessInfo.processInfo.physicalMemory >> 30) GB", key: "memory")
            scope.setTag(value: "normal", key: "memory_pressure")
        }
        watchMemoryPressure()
        state.withLock { $0.started = true }
        CrashMarker.sentryHandlesCrashes = true
        logger.notice("Failure reports are on (\(ReportingPreferences.load().level.rawValue))")
    }

    /// The source, kept for the life of the process, and the worst level it
    /// has seen: `normal`, `warning` or `critical`, as the tag says.
    private static let memoryPressure = OSAllocatedUnfairLock<(source: DispatchSourceMemoryPressure?, worst: String)>(
        uncheckedState: (nil, "normal")
    )

    /// What the `memory_pressure` tag says now.
    static var worstMemoryPressure: String { memoryPressure.withLockUnchecked { $0.worst } }

    /// This process: the app or a wrapp.
    static var process: Process? { state.withLock { $0.process } }

    /// Keep the `memory_pressure` tag at the worst the Mac has been under
    /// in this run, so a crash's report (the SDK stores the scope with it)
    /// says whether memory ran short before it.
    private static func watchMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler {
            let critical = source.data.contains(.critical)
            let level = critical ? "critical" : "warning"
            logger.warning("The Mac is short of memory (pressure: \(level))")
            let worse = memoryPressure.withLockUnchecked { state -> Bool in
                guard state.worst != "critical", state.worst != level else { return false }
                state.worst = level
                return true
            }
            if worse { SentrySDK.configureScope { $0.setTag(value: level, key: "memory_pressure") } }
        }
        source.resume()
        memoryPressure.withLockUnchecked { $0.source = source }
    }

    /// Where this process keeps a log per run (`RotatingLogFile`), so a
    /// detailed report of a crash can carry the log of the run that crashed.
    public static func setRunLogs(in directory: URL, prefix: String) {
        state.withLock { $0.runLogs = (directory, prefix) }
    }

    /// What a crash from the previous run is sent as without asking: the
    /// setting's detail, or nil when the setting is to ask or is off.
    static func defaultCrashDetail(for level: ReportLevel) -> ReportDetail? {
        switch level {
        case .detailed: return .detailed
        case .basic: return .basic
        case .manual, .off: return nil
        }
    }

    /// Whether anyone is there to answer an alert. Not in a headless build, a
    /// wrapp WrappPuppeteer drives, or a test: reporting is on in those only
    /// when `SECOND_CHANCE_REPORTING=1` forces it, and an alert there waits
    /// for ever.
    static func canAsk(environment env: [String: String]) -> Bool {
        env["NON_INTERACTIVE"] != "true" && env["SECOND_CHANCE_PUPPET_DIR"] == nil
            && env["XCTestConfigurationFilePath"] == nil
    }

    /// The files the game a wrapp runs reads by itself as it starts, as its
    /// bundle names them: every report says whether they're there and whole
    /// (`startup_files`), a detailed one lists them, and carries them when
    /// the start failed (`FailureReport.carriesStartupFileContents`).
    public static func setStartupFiles(_ files: StartupFiles) {
        state.withLock { $0.startupFiles = files.isEmpty ? nil : files }
    }

    /// The start-up files as they are now, for `report`: the basic tag, and
    /// what a detailed report carries; nil when the game has none named.
    static func startupFiles(for report: FailureReport) -> (tag: String, inReport: StartupFilesInReport)? {
        guard let files = state.withLock({ $0.startupFiles }) else { return nil }
        let entries = files.list()
        return (StartupFiles.status(of: entries).rawValue,
                StartupFilesInReport(entries: entries, contents: report.carriesStartupFileContents))
    }

    /// Name the game a build is working on, or a wrapp runs, so every report
    /// says which: with where it came from, and for a wrapp, the edition its
    /// bundle built and that bundle's version (`WrappLock`), which tell apart
    /// the ways one source can build a game (a Her download's Windows
    /// installer, Mac app or disc image).
    public static func setGame(_ game: String?, source: String? = nil, engine: String? = nil,
                               edition: String? = nil, bundleVersion: Int? = nil) {
        guard isEnabled else { return }
        SentrySDK.configureScope { scope in
            if let game { scope.setTag(value: game, key: "game") } else { scope.removeTag(key: "game") }
            if let source { scope.setTag(value: source, key: "source") } else { scope.removeTag(key: "source") }
            if let engine { scope.setTag(value: engine, key: "engine") } else { scope.removeTag(key: "engine") }
            if let edition { scope.setTag(value: edition, key: "edition") } else { scope.removeTag(key: "edition") }
            if let bundleVersion {
                scope.setTag(value: String(bundleVersion), key: "bundle_version")
            } else {
                scope.removeTag(key: "bundle_version")
            }
        }
    }

    /// How many steps of the trail a report carries, the newest: a build
    /// adds about ten, so this reaches a few builds back.
    static let trailLength: UInt = 50

    /// Add a step to the run's trail, which every report after it carries,
    /// basic ones included, as Sentry breadcrumbs with their times: what
    /// happened in this run, in order, in fixed words and nothing else, so a
    /// basic report says what led up to it without any text of the
    /// person's. `category` says what the step is about (`build`,
    /// `question`, `report`), `step` what happened (`started:disk`,
    /// `unrecognised-disc:choose-another`). Anything but fixed words
    /// (`isFixedWords`) is logged and left out.
    public static func addToTrail(_ category: String, _ step: String) {
        guard isFixedWords(category), isFixedWords(step) else {
            logger.error("Not fixed words, so not added to the trail: \(category) \(step)")
            return
        }
        guard isEnabled else { return }
        let crumb = Breadcrumb(level: .info, category: category)
        crumb.message = step
        SentrySDK.addBreadcrumb(crumb)
    }

    /// The latest question a build asked and how it went, as the
    /// `last_question` tag every report after it carries, basic ones
    /// included: `unrecognised-disc:choose-another`. Fixed words only
    /// (`isFixedWords`): anything else is logged and left out, as a basic
    /// report carries no text that could hold a name or a path.
    public static func setLastQuestion(_ tag: String) {
        guard isFixedWords(tag) else {
            logger.error("Not fixed words, so not tagged as the last question: \(tag)")
            return
        }
        guard isEnabled else { return }
        SentrySDK.configureScope { $0.setTag(value: tag, key: "last_question") }
    }

    /// Whether `text` is made of fixed words: letters, digits, hyphens,
    /// dots and colons, no more than Sentry keeps of a tag's value. No
    /// spaces, so never a sentence, and no slashes, so never a path:
    /// identifiers, as `unrecognised-disc:choose-another` or an error's
    /// `WrappBuildError.installIncomplete`.
    public static func isFixedWords(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 200 && text.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
                || $0 == "-" || $0 == ":" || $0 == "."
        }
    }

    // MARK: Report

    /// Report a failure at the detail the setting asks for. Nothing is sent
    /// for the first failure (the error screen asks how detailed to send it)
    /// or with the setting at Manual (it asks whether to): the screen calls
    /// `send` with the answer. With it Off, nothing is sent or asked.
    public static func report(_ report: FailureReport) async -> ReportOutcome {
        guard isEnabled else { return .disabled }
        let preferences = ReportingPreferences.load()
        if preferences.level == .off {
            logger.notice("Not sending a failure report: they are turned off in Settings")
            return .declined
        }
        if !preferences.promptShown {
            state.withLock { $0.unanswered = report }
            return .askingHowDetailed
        }
        switch preferences.level {
        case .manual: return .awaitingChoice
        case .off: return .declined
        case .basic: return await send(report, detail: .basic)
        case .detailed: return await send(report, detail: .detailed)
        }
    }

    /// Send `report` now, without holding up the caller, if the setting sends
    /// reports without asking (`ReportingPreferences.detailWithoutAsking`);
    /// nil, sending nothing, if it would ask. For a failure no one is looking
    /// at, with no screen to ask on: a launch stuck for minutes.
    public static func sendWithoutAsking(_ report: FailureReport) -> Task<ReportOutcome, Never>? {
        guard isEnabled, let detail = ReportingPreferences.load().detailWithoutAsking else { return nil }
        return sendInBackground(report, detail: detail)
    }

    /// Send `report` at `detail`, whatever the setting.
    static func send(_ report: FailureReport, detail: ReportDetail) async -> ReportOutcome {
        guard isEnabled else { return .disabled }
        answered(report)
        sending.enter()
        defer { sending.leave() }
        return await sendNow(report, detail: detail)
    }

    /// `send`, started before this returns: the report counts as answered
    /// and as being sent at once, so a quit straight after neither sends it
    /// a second time nor leaves before it has gone.
    static func sendInBackground(_ report: FailureReport, detail: ReportDetail) -> Task<ReportOutcome, Never> {
        guard isEnabled else { return Task { .disabled } }
        answered(report)
        sending.enter()
        return Task.detached {
            defer { sending.leave() }
            return await sendNow(report, detail: detail)
        }
    }

    private static func sendNow(_ report: FailureReport, detail: ReportDetail) async -> ReportOutcome {
        guard let process = state.withLock({ $0.process }) else { return .disabled }
        let redactor = ReportRedactor.current

        let event = Event(level: .error)
        let eventID = event.eventId.sentryIdString
        state.withLock { $0.redactors[eventID] = redactor }
        defer { state.withLock { _ = $0.redactors.removeValue(forKey: eventID) } }
        event.message = SentryMessage(formatted: report.title)
        event.fingerprint = report.fingerprint(process: process.rawValue)

        var failure: [String: Any] = ["what": report.what, "kind": report.kind]
        if let stage = report.stage { failure["stage"] = stage }
        if let causedBy = report.tags["caused_by"] { failure["caused_by"] = causedBy }

        // A detailed report carries the log and any diagnostics bundle,
        // redacted and zipped in a folder of its own, removed once the SDK
        // has stored the event (it reads the file as it does).
        var attachment: Attachment?
        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("second-chance-report-\(report.id.uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workDirectory) }
        let startupFiles = startupFiles(for: report)
        if detail == .detailed {
            let diagnostics = await report.diagnostics?()
            do {
                try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
                let screenshots: [URL] = if let taken = report.screenshots {
                    taken.files
                } else if report.earlierRunLog != nil {
                    []
                } else {
                    await WindowScreenshots.capture(into: workDirectory)
                }
                let zip = try ReportBundle.make(log: report.logText(), diagnostics: diagnostics,
                                                screenshots: screenshots, startupFiles: startupFiles?.inReport,
                                                redactor: redactor, in: workDirectory)
                attachment = Attachment(path: zip.path, filename: "failure-report.zip", contentType: "application/zip")
            } catch {
                logger.error("Couldn't attach the logs to the failure report: \(ErrorChain.describe(error))")
            }
        }

        let id = SentrySDK.capture(event: event) { scope in
            scope.setTag(value: detail.rawValue, key: "report_detail")
            if let game = report.game { scope.setTag(value: game, key: "game") }
            if let source = report.source { scope.setTag(value: source, key: "source") }
            if let engine = report.engine { scope.setTag(value: engine, key: "engine") }
            if let stage = report.stage { scope.setTag(value: stage, key: "stage") }
            if let startupFiles { scope.setTag(value: startupFiles.tag, key: "startup_files") }
            for (key, value) in report.tags { scope.setTag(value: value, key: key) }
            scope.setContext(value: failure, key: "failure")
            if detail == .detailed, let summary = report.summary {
                scope.setExtra(value: redactor.redact(summary), key: "summary")
            }
            if let attachment { scope.addAttachment(attachment) }
        }
        logger.notice("Sent a \(detail.rawValue) failure report: \(id.sentryIdString)")
        // A later report's trail then points to this one.
        addToTrail("report", "\(detail.rawValue):\(id.sentryIdString)")
        return .sent(eventID: id.sentryIdString, detail: detail)
    }

    /// Send an event carrying `zip`, which the person has looked over and
    /// chosen to send (a sample of an unrecognised disc), at any report
    /// level: whatever the setting, it goes only because they said so.
    /// Grouped by `what` and `kind` alone, so every one is one issue.
    static func sendAttachment(what: String, kind: String, tags: [String: String], zip: URL,
                               filename: String) async -> ReportOutcome {
        guard isEnabled, let process = state.withLock({ $0.process }) else { return .disabled }
        sending.enter()
        defer { sending.leave() }
        let redactor = ReportRedactor.current
        let event = Event(level: .info)
        let eventID = event.eventId.sentryIdString
        state.withLock { $0.redactors[eventID] = redactor }
        defer { state.withLock { _ = $0.redactors.removeValue(forKey: eventID) } }
        event.message = SentryMessage(formatted: "\(what): \(kind)")
        event.fingerprint = [process.rawValue, what, kind]
        let attachment = Attachment(path: zip.path, filename: filename, contentType: "application/zip")
        let id = SentrySDK.capture(event: event) { scope in
            // Detailed: it carries files, and is scrubbed as a detailed report is.
            scope.setTag(value: ReportDetail.detailed.rawValue, key: "report_detail")
            for (key, value) in tags { scope.setTag(value: value, key: key) }
            scope.setContext(value: ["what": what, "kind": kind], key: "failure")
            scope.addAttachment(attachment)
        }
        logger.notice("Sent \(what): \(kind), \(id.sentryIdString)")
        return .sent(eventID: id.sentryIdString, detail: .detailed)
    }

    /// The person chose to send nothing.
    static func decline(_ report: FailureReport) {
        answered(report)
    }

    private static func answered(_ report: FailureReport) {
        state.withLock { if $0.unanswered?.id == report.id { $0.unanswered = nil } }
    }

    /// Posted, on the main queue, when a report is sent because the person
    /// quit without answering how detailed to send it; the object is the
    /// report's `id`, for its error screen to show it being sent.
    static let sendingUnansweredOnQuit = Notification.Name("FailureReporterSendingUnansweredOnQuit")

    /// What an unanswered first failure is sent as on the way out: basic,
    /// unless the setting was chosen in Settings while the question was up,
    /// in which case the setting decides — nothing, if it is now Off or
    /// Manual.
    static func unansweredDetail(_ preferences: ReportingPreferences) -> ReportDetail? {
        preferences.promptShown ? preferences.detailWithoutAsking : .basic
    }

    /// Leaving with the first-failure question unanswered: send it basic,
    /// or as Settings now says.
    @discardableResult
    private static func sendUnanswered() -> Task<ReportOutcome, Never>? {
        guard let report = state.withLock({ $0.unanswered }) else { return nil }
        guard let detail = unansweredDetail(ReportingPreferences.load()) else {
            logger.notice("Leaving before choosing how detailed a report to send, with reports since set not to send: sending nothing")
            decline(report)
            return nil
        }
        logger.notice("Leaving before choosing how detailed a report to send: sending it \(detail.rawValue)")
        let task = sendInBackground(report, detail: detail)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: sendingUnansweredOnQuit, object: report.id)
        }
        return task
    }

    /// For `applicationShouldTerminate`: when the first-failure question
    /// is unanswered, send the report basic with the error screen saying
    /// so, then quit again — `then` runs once it has gone. Returns whether
    /// it did, in which case the quit should be cancelled for now.
    ///
    /// `then` runs inside a main-queue job, so it must schedule the quit
    /// (`NSApp.perform(_:with:afterDelay:)`), not call `terminate` itself:
    /// a quit that waits for cleanup (`.terminateLater`) is answered from
    /// the main queue, which this job would be holding, and would wait for
    /// itself for ever.
    @MainActor
    public static func sendUnansweredBeforeQuitting(then quitAgain: @escaping @MainActor () -> Void) -> Bool {
        guard let task = sendUnanswered() else { return false }
        let started = Date()
        Task.detached {
            _ = await task.value
            flush()
            // Not a wait for anything: a basic report usually goes in a
            // fraction of a second, and the screen saying it is being sent
            // should stay up long enough to read rather than flash.
            let shown = Date().timeIntervalSince(started)
            if shown < 1 { try? await Task.sleep(for: .seconds(1 - shown)) }
            await MainActor.run { quitAgain() }
        }
        return true
    }

    /// Send what the person wrote about a failure, tied to its report.
    static func sendComment(_ message: String, email: String?, about eventID: String) {
        guard isEnabled, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let email = email?.trimmingCharacters(in: .whitespacesAndNewlines)
        let feedback = SentryFeedback(
            message: message,
            name: nil,
            email: (email?.isEmpty ?? true) ? nil : email,
            source: .custom,
            associatedEventId: SentryId(uuidString: eventID)
        )
        SentrySDK.capture(feedback: feedback)
        logger.notice("Sent a comment on failure report \(eventID)")
    }

    /// Crash on purpose, to check that a crash reaches the crash marker,
    /// macOS's crash report and Sentry (Debug → Crash Now…).
    public static func crashForTesting() -> Never {
        logger.critical("Crashing on purpose to test crash reporting")
        LogStore.shared.flush()
        fatalError("Crash requested to test crash reporting")
    }

    /// Report, and wait for it to be queued and sent, for a process about to
    /// exit. Detached, so it can't wait on the thread that's blocked here.
    public static func reportAndWait(_ report: FailureReport, timeout: TimeInterval = 15) {
        guard isEnabled else { return }
        wait(for: Task.detached { await FailureReporter.report(report) }, timeout: timeout)
    }

    /// Wait for a report already under way, and any other being sent, then
    /// for them to go — sending a first failure nobody answered the question
    /// for as basic. Not on the main thread if the task needs it.
    public static func wait(for task: Task<ReportOutcome, Never>? = nil, timeout: TimeInterval = 15) {
        guard isEnabled else { return }
        let deadline = DispatchTime.now() + timeout
        if let task {
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                _ = await task.value
                done.signal()
            }
            if done.wait(timeout: deadline) == .timedOut {
                logger.warning("Gave up waiting \(Int(timeout))s for a failure report to be ready")
            }
        }
        sendUnanswered()
        if sending.wait(timeout: deadline) == .timedOut {
            logger.warning("Gave up waiting \(Int(timeout))s for a failure report to be ready")
        }
        flush()
    }

    /// Wait for queued reports to go, before a process exits on purpose.
    static func flush(timeout: TimeInterval = 3) {
        guard isEnabled else { return }
        SentrySDK.flush(timeout: timeout)
    }

    // MARK: An earlier run

    /// A failure of the previous run, found at this one's start, with no
    /// error screen to ask on: a run that was killed (`RunMarker`). Sent as
    /// a crash from the previous run is, after asking if the setting says
    /// to, or if this is the first failure: `title` heads the alert.
    /// `diagnostics` is the bundle the report carries, for Show What's Sent….
    @MainActor
    public static func reportEarlierRun(_ report: FailureReport, title: String, diagnostics: URL?) {
        guard isEnabled else { return }
        let process = state.withLock { $0.process } ?? .wrapp
        let preview: @MainActor () -> ReportPreview = {
            ReportPreview.earlierRun(report, diagnostics: diagnostics, process: process)
        }
        guard let detail = earlierRunDetail(process: process, title: title, preview: preview) else {
            logger.notice("Not sending the report of the previous run, as asked")
            return
        }
        _ = sendInBackground(report, detail: detail)
    }

    /// How detailed a report of something the previous run left should be:
    /// the setting's, or the person's answer when it says to ask (or this
    /// is the first failure). Nil to send nothing. On the main queue, where
    /// the alert runs.
    @MainActor
    private static func earlierRunDetail(process: Process, title: String?,
                                         preview: @escaping @MainActor () -> ReportPreview) -> ReportDetail? {
        let preferences = ReportingPreferences.load()
        if preferences.level == .off {
            return nil
        } else if !canAsk(environment: ProcessInfo.processInfo.environment) {
            logger.notice("Nobody to ask about the previous run: going by the setting (\(preferences.level))")
            return defaultCrashDetail(for: preferences.level)
        } else if !preferences.promptShown {
            let answer = CrashReportPrompt.askHowDetailed(process: process, title: title, preview: preview)
            ReportingPreferences.update { $0.answerFirstQuestion(answer) }
            return answer
        } else if let fixed = defaultCrashDetail(for: preferences.level) {
            return fixed
        } else {
            return CrashReportPrompt.askWhatToSend(process: process, title: title, preview: preview)
        }
    }

    // MARK: The previous run's crash

    /// A crash the SDK found from the previous run (or an uncaught
    /// exception it saved): held back from `beforeSend`, then — on the main
    /// queue, once the process can show an alert and knows where its logs
    /// are — sent again at the detail the setting says, after asking if it
    /// says to ask, or if this is the first failure.
    @MainActor
    private static func previousRunCrashed(_ event: Event) {
        let process = state.withLock { $0.process } ?? .app
        // What CrashMarker logs when it, not Sentry, caught the crash.
        let exception = event.exceptions?.first.map { "\($0.type ?? ""): \($0.value ?? "")" } ?? "a crash"
        var line = "The previous run crashed (\(exception))"
        let crashReport = CrashMarker.crashReport(after: event.timestamp?.addingTimeInterval(-60))
        if let crashReport {
            line += "\n  Crash report: \(crashReport.path)"
        }
        logger.error("\(line)")
        // What Show What's Sent… shows, put together only if asked for.
        let tags = event.tags ?? [:]
        let crashedRunLog = previousRunLog(crashedAt: event.timestamp)
        let preview: @MainActor () -> ReportPreview = {
            ReportPreview.previousRunCrash(exception: exception, tags: tags, log: crashedRunLog,
                                           crashReport: crashReport, process: process)
        }
        guard let detail = earlierRunDetail(process: process, title: nil, preview: preview) else {
            logger.notice("Not sending the report of the previous run's crash, as asked")
            return
        }
        let log = detail == .detailed ? crashedRunLog : nil
        let ips = detail == .detailed ? crashReport : nil
        sending.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { sending.leave() }
            resend(event, detail: detail, log: log, crashReport: ips)
        }
    }

    /// `log` and `crashReport` (macOS's, which has the stack of every thread
    /// when the SDK's own capture of the crash comes out short) go only in a
    /// detailed report.
    private static func resend(_ event: Event, detail: ReportDetail, log: URL?, crashReport: URL?) {
        let redactor = ReportRedactor.current
        let eventID = event.eventId.sentryIdString
        state.withLock { $0.redactors[eventID] = redactor }
        defer { state.withLock { _ = $0.redactors.removeValue(forKey: eventID) } }
        var attachment: Attachment?
        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("second-chance-crash-\(event.eventId.sentryIdString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workDirectory) }
        if log != nil || crashReport != nil {
            do {
                try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
                let text = try log.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
                let zip = try ReportBundle.make(log: text ?? "[no log was kept for the run that crashed]\n",
                                                diagnostics: nil, crashReport: crashReport, redactor: redactor, in: workDirectory)
                attachment = Attachment(path: zip.path, filename: "failure-report.zip", contentType: "application/zip")
            } catch {
                logger.error("Couldn't attach the crashed run's log: \(ErrorChain.describe(error))")
            }
        }
        // On the event itself, not the scope: the SDK applies no scope to
        // an event it read back from a crash (`isFatalEvent`), so a tag set
        // there would never arrive. Scope attachments still go.
        event.tags = (event.tags ?? [:]).merging(["report_detail": detail.rawValue, "crash": "previous-run"]) { $1 }
        SentrySDK.capture(event: event) { scope in
            if let attachment { scope.addAttachment(attachment) }
        }
        logger.notice("Sent a \(detail.rawValue) report of the previous run's crash: \(event.eventId.sentryIdString)")
    }

    /// The log of the run that crashed: the newest run log begun before the
    /// crash (this run's began after it).
    private static func previousRunLog(crashedAt: Date?) -> URL? {
        guard let (directory, prefix) = state.withLock({ $0.runLogs }) else { return nil }
        let keys: [URLResourceKey] = [.creationDateKey]
        let logs = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix + "-") && $0.pathExtension == "log" }
            .compactMap { url -> (URL, Date)? in
                guard let created = (try? url.resourceValues(forKeys: Set(keys)))?.creationDate else { return nil }
                return (url, created)
            }
        let crash = crashedAt ?? Date()
        return logs.filter { $0.1 < crash }.max { $0.1 < $1.1 }?.0
    }

    // MARK: Scrubbing

    /// The last word on what leaves the Mac. Our own reports say their
    /// detail in `report_detail`. Anything without it the SDK made itself —
    /// a crash from the previous run, an uncaught exception — and is held
    /// back for `previousRunCrashed` to send again, tagged.
    private static func scrub(_ event: Event) -> Event? {
        guard let detail = event.tags?["report_detail"].flatMap(ReportDetail.init(rawValue:)) else {
            let id = event.eventId.sentryIdString
            if state.withLock({ $0.heldBack.insert(id).inserted }) {
                DispatchQueue.main.async { previousRunCrashed(event) }
            } else {
                logger.error("Dropped event \(id): it came back to be sent without its report_detail tag")
            }
            return nil
        }
        let redactor = state.withLock { $0.redactors[event.eventId.sentryIdString] } ?? ReportRedactor.current

        event.serverName = nil
        event.request = nil
        event.modules = nil
        event.user = event.user?.userId.map { User(userId: $0) }
        event.context = ReportScrubber.contexts(event.context ?? [:], detail: detail, redactor: redactor)
        event.tags = event.tags?.mapValues { redactor.redact($0) }
        if let message = event.message?.formatted {
            event.message = SentryMessage(formatted: redactor.redact(message))
        }
        for exception in event.exceptions ?? [] {
            // The crash's own message ("Unexpectedly found nil…", the
            // fatalError text) is often all that says why, so both levels
            // keep it, redacted like everything else.
            exception.value = exception.value.map { redactor.redact($0) }
            redact(exception.stacktrace, with: redactor)
        }
        for thread in event.threads ?? [] {
            thread.name = thread.name.map { redactor.redact($0) }
            redact(thread.stacktrace, with: redactor)
        }
        redact(event.stacktrace, with: redactor)
        for image in event.debugMeta ?? [] {
            image.codeFile = image.codeFile.map { redactor.redact($0) }
        }

        // Only the trail's steps, whatever the SDK might add of its own.
        event.breadcrumbs = event.breadcrumbs?.filter {
            ReportScrubber.isTrailStep(category: $0.category, message: $0.message, hasData: !($0.data ?? [:]).isEmpty)
        }
        switch detail {
        case .basic:
            event.extra = nil
        case .detailed:
            event.extra = event.extra.map { redactor.redact(value: $0) as? [String: Any] ?? [:] }
            for crumb in event.breadcrumbs ?? [] {
                crumb.message = crumb.message.map { redactor.redact($0) }
                for (key, value) in crumb.data ?? [:] {
                    crumb.setData(value: redactor.redact(value: value), key: key)
                }
            }
        }
        return event
    }

    private static func redact(_ stacktrace: SentryStacktrace?, with redactor: ReportRedactor) {
        for frame in stacktrace?.frames ?? [] {
            frame.package = frame.package.map { redactor.redact($0) }
            frame.fileName = frame.fileName.map { redactor.redact($0) }
        }
    }
}
