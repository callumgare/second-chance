//
//  ReportPreview.swift
//  Shared
//
//  What a failure report would send, for the person to look over before
//  choosing: the details both levels carry, and the files only a detailed
//  one adds, redacted exactly as they would be sent (`ReportBundle.stage`).
//  Shown by `ReportPreviewWindow`.

import Foundation
import Logging
import ProgramSample
import SecondChanceKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Reporting")

nonisolated struct ReportPreview: Sendable {

    struct Field: Sendable, Hashable {
        let label: String
        let value: String
    }

    struct File: Sendable, Identifiable, Hashable {
        enum Content: Sendable, Hashable {
            case text(String)
            case image(URL)
        }
        /// The file's path inside the report's zip.
        let id: String
        let content: Content
    }

    /// In every report, basic or detailed.
    var fields: [Field]
    /// Only in a detailed report.
    var detailedFields: [Field] = []
    var files: [File] = []
    /// Where the files were put together; removed when the preview closes.
    var directory: URL?
    /// The file shown first, in place of the details: a sample's summary,
    /// which is what it says of the disc.
    var openFile: String?

    func removeFiles() {
        guard let directory else { return }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            logger.warning("Couldn't remove the report preview's files: \(error.localizedDescription)")
        }
    }

    // MARK: Making one

    /// A failure's report, as `FailureReporter.sendNow` would put it together
    /// now. Slow (screenshots, the diagnostics bundle, redacting the log):
    /// call it off the main actor.
    static func failure(_ report: FailureReport, process: FailureReporter.Process) async -> ReportPreview {
        let redactor = ReportRedactor.current
        var tags = report.tags
        if let game = report.game { tags["game"] = game }
        if let source = report.source { tags["source"] = source }
        if let engine = report.engine { tags["engine"] = engine }
        let startupFiles = FailureReporter.startupFiles(for: report)
        if let startupFiles { tags["startup_files"] = startupFiles.tag }
        var fields = common(process: process)
        fields.append(Field(label: String(localized: "What failed"), value: report.what))
        fields.append(Field(label: String(localized: "How it failed"), value: report.kind))
        if let stage = report.stage { fields.append(Field(label: String(localized: "Step"), value: stage)) }
        fields += tagFields(tags, redactor: redactor)

        var preview = ReportPreview(fields: fields)
        if let summary = report.summary {
            preview.detailedFields = [Field(label: String(localized: "Summary of the failure"), value: redactor.redact(summary))]
        }
        let directory = workDirectory()
        preview.directory = directory
        let diagnostics = await report.diagnostics?()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let screenshots: [URL] = if let taken = report.screenshots {
                taken.files
            } else if report.earlierRunLog != nil {
                []
            } else {
                await WindowScreenshots.capture(into: directory)
            }
            let staging = try ReportBundle.stage(log: report.logText(), diagnostics: diagnostics,
                                                 screenshots: screenshots, startupFiles: startupFiles?.inReport,
                                                 redactor: redactor, in: directory)
            preview.files = files(in: staging)
        } catch {
            logger.error("Couldn't put together the files for the report preview: \(ErrorChain.describe(error))")
        }
        return preview
    }

    /// A failure of an earlier run, found at this one's start (a run that
    /// was killed), as `FailureReporter.reportEarlierRun` would send it,
    /// with `diagnostics`, its bundle. Quick enough to make on the main
    /// thread, as the alert asking about it has to: no screenshots, which
    /// this run's windows couldn't give, and no zip.
    static func earlierRun(_ report: FailureReport, diagnostics: URL?, process: FailureReporter.Process) -> ReportPreview {
        let redactor = ReportRedactor.current
        var tags = report.tags
        if let game = report.game { tags["game"] = game }
        if let source = report.source { tags["source"] = source }
        if let engine = report.engine { tags["engine"] = engine }
        let startupFiles = FailureReporter.startupFiles(for: report)
        if let startupFiles { tags["startup_files"] = startupFiles.tag }
        var fields = common(process: process)
        fields.append(Field(label: String(localized: "What failed"), value: report.what))
        fields.append(Field(label: String(localized: "How it failed"), value: report.kind))
        if let stage = report.stage { fields.append(Field(label: String(localized: "Step"), value: stage)) }
        fields += tagFields(tags, redactor: redactor)

        var preview = ReportPreview(fields: fields)
        if let summary = report.summary {
            preview.detailedFields = [Field(label: String(localized: "Summary of the failure"), value: redactor.redact(summary))]
        }
        let directory = workDirectory()
        preview.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let staging = try ReportBundle.stage(log: report.logText(), diagnostics: diagnostics,
                                                 startupFiles: startupFiles?.inReport, redactor: redactor, in: directory)
            preview.files = files(in: staging)
        } catch {
            logger.error("Couldn't put together the files for the report preview: \(ErrorChain.describe(error))")
        }
        return preview
    }

    /// A crash from the previous run, as `FailureReporter.resend` would send
    /// it. Quick enough to make on the main thread, as the alert asking about
    /// the crash has to: no screenshots, and no zip.
    static func previousRunCrash(exception: String, tags: [String: String], log: URL?, crashReport: URL?,
                                 process: FailureReporter.Process) -> ReportPreview {
        let redactor = ReportRedactor.current
        var fields = common(process: process)
        fields.append(Field(label: String(localized: "What happened"), value: redactor.redact(exception)))
        fields.append(Field(label: String(localized: "Where"),
                            value: String(localized: "Which part of the code each thread was running when it crashed")))
        fields += tagFields(tags, redactor: redactor)

        var preview = ReportPreview(fields: fields)
        let directory = workDirectory()
        preview.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let text = try log.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
            let staging = try ReportBundle.stage(log: text ?? "[no log was kept for the run that crashed]\n",
                                                 diagnostics: nil, crashReport: crashReport, redactor: redactor, in: directory)
            preview.files = files(in: staging)
        } catch {
            logger.error("Couldn't put together the files for the crash report preview: \(ErrorChain.describe(error))")
        }
        return preview
    }

    /// A sample of a disc or download nothing recognised
    /// (`ProgramSampleReport`): what every report says of the Mac, what it
    /// is, its tags; the files are added once they are put together.
    static func sample(tags: [String: String], nearTitle: String?, redactor: ReportRedactor) -> ReportPreview {
        var fields = common(process: .app)
        fields.append(Field(label: String(localized: "What it is"),
                            value: String(localized: "A description of a disc or download Second Chance doesn't recognise")))
        // The near miss in words: its title, and why, rather than the ids
        // and reasons the tags carry for us.
        var shown = tags.filter { !["report_kind", "near_bundle", "near_series", "near_miss"].contains($0.key) }
        if let source = shown.removeValue(forKey: "source") {
            fields.append(Field(label: String(localized: "Chosen"), value: sourceWords(source)))
        }
        if let nearTitle {
            fields.append(Field(label: String(localized: "Looks a little like"), value: nearTitle))
        } else if let series = tags["near_series"] {
            fields.append(Field(label: String(localized: "Looks like a game in"), value: redactor.redact(series)))
        }
        if let reason = tags["near_miss"] {
            fields.append(Field(label: String(localized: "Why it looks like it"), value: nearMissWords(reason)))
        }
        fields += tagFields(shown, redactor: redactor)
        return ReportPreview(fields: fields)
    }

    /// `WrappSource`'s raw values, in words.
    static func sourceWords(_ source: String) -> String {
        switch source {
        case "disk": String(localized: "A disc")
        case "her-download": String(localized: "A download from Her Interactive")
        default: source
        }
    }

    /// `StartupFiles.Status`'s raw values, in words.
    static func startupFilesWords(_ status: String) -> String {
        switch status {
        case StartupFiles.Status.ok.rawValue: String(localized: "There, and none of them damaged")
        case StartupFiles.Status.missing.rawValue: String(localized: "Not there")
        case StartupFiles.Status.unreadable.rawValue: String(localized: "One of them is damaged or couldn't be read")
        default: status
        }
    }

    /// Whether a file in the report is one of the game's start-up files.
    static func isStartupFile(_ id: String) -> Bool {
        id.hasPrefix(ReportBundle.startupFilesFolder + "/")
    }

    /// `NearMiss.Reason`'s raw values, in words.
    static func nearMissWords(_ reason: String) -> String {
        switch reason {
        case "title-words": String(localized: "Its name shares words with that game's title")
        case "series": String(localized: "Its name mentions the series, but no game in it")
        case "file-hash": String(localized: "One of its files has that game's name, but different contents")
        default: reason
        }
    }

    private static func workDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("second-chance-report-preview-\(UUID().uuidString)", isDirectory: true)
    }

    /// What every report says about the Mac and this copy of Second Chance.
    private static func common(process: FailureReporter.Process) -> [Field] {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let place = switch process {
        case .app: String(localized: "Second Chance")
        case .wrapp: String(localized: "The game's app")
        }
        return [
            Field(label: String(localized: "Second Chance version"), value: String(localized: "\(version) (build \(build))")),
            Field(label: String(localized: "macOS version"), value: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"),
            Field(label: String(localized: "Mac"), value: "\(RunContext.machineModel()), \(RunContext.processArchitecture)"),
            Field(label: String(localized: "Memory"), value: "\(ProcessInfo.processInfo.physicalMemory >> 30) GB"),
            Field(label: String(localized: "Memory running short"), value: FailureReporter.worstMemoryPressure),
            Field(label: String(localized: "Opened from a temporary copy"),
                  value: AppTranslocation.isTranslocated() ? String(localized: "Yes") : String(localized: "No")),
            Field(label: String(localized: "Where it happened"), value: place),
            Field(label: String(localized: "Installation ID"),
                  value: String(localized: "A random number for this copy of Second Chance, not linked to you")),
        ]
    }

    /// Tags worth showing, by name, in a fixed order; any others after them.
    private static let tagLabels: [(key: String, label: String)] = [
        ("game", String(localized: "Game")),
        ("source", String(localized: "Installed from")),
        ("engine", String(localized: "Engine")),
        ("caused_by", String(localized: "Caused by")),
        ("exit_code", String(localized: "Exit code")),
        ("signal", String(localized: "Signal")),
        ("copy_protection", String(localized: "Copy protection")),
        ("startup_files", String(localized: "The game's settings files")),
        ("near_bundle", String(localized: "Looks a little like")),
        ("near_series", String(localized: "Looks like a game in")),
        ("near_miss", String(localized: "Why it looks like it")),
    ]

    /// Tags the preview's own fields already cover, or `FailureReporter`
    /// sets as it sends.
    private static let coveredTags: Set<String> = [
        "process", "translocated", "memory", "memory_pressure", "report_detail", "crash", "stage",
    ]

    private static func tagFields(_ tags: [String: String], redactor: ReportRedactor) -> [Field] {
        var remaining = tags.filter { !coveredTags.contains($0.key) }
        var fields: [Field] = []
        for (key, label) in tagLabels {
            guard let value = remaining.removeValue(forKey: key) else { continue }
            let shown = key == "startup_files" ? startupFilesWords(value) : redactor.redact(value)
            fields.append(Field(label: label, value: shown))
        }
        fields += remaining.sorted { $0.key < $1.key }.map { Field(label: $0.key, value: redactor.redact($0.value)) }
        return fields
    }

    /// The staged files, the log first, then by path.
    static func files(in staging: URL) -> [File] {
        guard let walker = FileManager.default.enumerator(at: staging, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        // Resolved, as the walker may name the folder by another path
        // (/private/var for /var).
        let root = staging.resolvingSymlinksInPath().path
        var files: [File] = []
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(root.count + 1))
            if url.pathExtension.lowercased() == "png" {
                files.append(File(id: path, content: .image(url)))
            } else if let data = try? Data(contentsOf: url) {
                if !data.contains(0), let text = String(data: data, encoding: .utf8) {
                    files.append(File(id: path, content: .text(text)))
                } else {
                    // Sent as it is (a game's binary settings file): shown
                    // byte by byte.
                    files.append(File(id: path, content: .text(ProgramSample.hexDump(data))))
                }
            }
        }
        return files.sorted { lhs, rhs in
            if lhs.id == ReportBundle.logFileName { return true }
            if rhs.id == ReportBundle.logFileName { return false }
            return lhs.id < rhs.id
        }
    }
}
