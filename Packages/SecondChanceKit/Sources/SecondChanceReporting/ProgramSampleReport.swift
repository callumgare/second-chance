//
//  ProgramSampleReport.swift
//  Shared
//
//  A disc or download Second Chance doesn't recognise, described so it can
//  be added: a `ProgramSample` of its files, what recognising it found, and
//  the log, which the person looks over in the report preview window and
//  sends or not. Sent only when they choose to, at any report level, Off
//  included, since they have just seen exactly what goes; never in a run
//  that can't report at all (a Debug or headless build). One Sentry issue
//  holds every sample: docs/failure-reports.md#samples-of-unrecognised-discs.

import Foundation
import Logging
import ProgramSample
import SecondChanceKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Reporting")

/// What Second Chance knows of a disc or download it doesn't recognise.
nonisolated public struct UnrecognisedProgram: Sendable {
    /// The disc's top, the folder, or the one file chosen.
    public var root: URL
    /// `WrappSource`'s raw value: `disk`, `her-download`.
    public var source: String
    /// The names recognising it read, `kind: text` each.
    public var signals: [String]
    /// What nearly matched, in words for whoever adds it ("nancy-drew/blue-moon,
    /// by title-words"), or nil.
    public var nearMiss: String?
    /// The near miss's tags (`near_miss`, `near_bundle`, `near_series`).
    public var tags: [String: String]
    /// The near miss's title, for the person to read ("Last Train to Blue
    /// Moon Canyon"), or nil.
    public var nearTitle: String?
    /// The disc image `root` was mounted from, when one was chosen, whose
    /// own headers and tracks are read (`DiscInfo`).
    public var image: URL?

    public init(root: URL, source: String, signals: [String], nearMiss: String?, tags: [String: String] = [:],
                nearTitle: String? = nil, image: URL? = nil) {
        self.root = root
        self.image = image
        self.source = source
        self.signals = signals
        self.nearMiss = nearMiss
        self.tags = tags
        self.nearTitle = nearTitle
    }
}

nonisolated public enum ProgramSampleReport {

    static let what = "Recognising the game"
    static let kind = "sample"
    static let folderName = "program-sample"
    static let zipName = "program-sample.zip"
    /// The log's newest part: what recognising this disc logged is at its end.
    static let logLimit = 1024 * 1024

    /// Whether a sample can be sent in this run.
    @MainActor public static var canSend: Bool { FailureReporter.isEnabled }

    /// What came of offering a sample, in fixed words (the `last_question`
    /// tag's last part).
    public enum Offer: String, CaseIterable, Sendable {
        /// Reports can't be sent in this run, so nothing was shown.
        case unavailable
        /// The person saw what would go, and chose not to send it.
        case declined
        case sent
        /// They chose to send it, and it couldn't be.
        case failed
    }

    /// Show what a sample of `program` would send, and send it if the person
    /// says so, with what they wrote about it.
    @MainActor
    public static func offer(_ program: UnrecognisedProgram) async -> Offer {
        guard canSend else { return .unavailable }
        let tags = tags(of: program)
        // The preview's staged folder is what's zipped, so what goes is
        // what was seen.
        guard let answer = await ReportPreviewWindow.askToSend(making: { await preview(program, tags: tags) }) else {
            logger.notice("Unrecognised \(program.source): the person chose not to send a sample")
            return .declined
        }
        guard let staged = answer.preview.directory?.appendingPathComponent(folderName, isDirectory: true) else { return .failed }
        let outcome = await send(staged: staged, tags: tags)
        answer.preview.removeFiles()
        guard case .sent(let eventID, _) = outcome else { return .failed }
        FailureReporter.sendComment(answer.note, email: nil, about: eventID)
        return .sent
    }

    /// The sample put together, redacted, in a folder of its own, as it
    /// would be sent. Reads the disc: call it off the main actor.
    static func preview(_ program: UnrecognisedProgram, tags: [String: String]) async -> ReportPreview {
        let redactor = ReportRedactor.current
        var preview = ReportPreview.sample(tags: tags, nearTitle: program.nearTitle, redactor: redactor)
        preview.openFile = ProgramSample.summaryFileName
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("second-chance-sample-\(UUID().uuidString)", isDirectory: true)
        preview.directory = directory
        do {
            let staging = try stage(program, in: directory, redactor: redactor)
            preview.files = ReportPreview.files(in: staging)
        } catch {
            logger.error("Couldn't put together a sample of the \(program.source): \(ErrorChain.describe(error))")
        }
        return preview
    }

    /// `program-sample/` in `directory`: summary.txt, files.json, heads/,
    /// log.txt, every text redacted.
    nonisolated static func stage(_ program: UnrecognisedProgram, in directory: URL,
                                  redactor: ReportRedactor, limits: ProgramSample.Limits = .init()) throws -> URL {
        let staging = directory.appendingPathComponent(folderName, isDirectory: true)
        let sample = try ProgramSample.make(of: program.root, image: program.image, limits: limits)
        var notes: [(label: String, value: String)] = [("Installed from", program.source)]
        notes.append(("Nearly", program.nearMiss ?? "nothing"))
        for signal in program.signals { notes.append(("Read", signal)) }
        let written = try sample.write(to: staging, notes: notes)
        for file in written {
            try redactor.redactFile(at: file, to: file)
        }
        var log = LogExporter.render()
        if log.utf8.count > logLimit {
            log = "[earlier lines left out]\n" + String(decoding: log.utf8.suffix(logLimit), as: UTF8.self)
        }
        try Data(redactor.redact(log).utf8).write(to: staging.appendingPathComponent(ReportBundle.logFileName))
        logger.notice("Sample of the \(program.source): \(sample.entries.count) files listed, \(sample.heads.count) with their first bytes")
        return staging
    }

    nonisolated static func tags(of program: UnrecognisedProgram) -> [String: String] {
        var tags = program.tags
        tags["source"] = program.source
        tags["report_kind"] = kind
        return tags
    }

    /// Zip `staged` and send it as one event, grouped with every sample.
    static func send(staged: URL, tags: [String: String]) async -> ReportOutcome {
        let zip = staged.deletingLastPathComponent().appendingPathComponent(zipName)
        do {
            try await Blocking.run { try ReportBundle.compress(staged, to: zip) }
        } catch {
            logger.error("Couldn't zip the sample: \(ErrorChain.describe(error))")
            return .declined
        }
        return await FailureReporter.sendAttachment(
            what: what, kind: kind, tags: tags, zip: zip, filename: zipName)
    }
}
