//
//  ReportBundle.swift
//  Shared
//
//  The zip a detailed failure report carries: the run's log; for a wrapp's
//  failed start, its diagnostics bundle; for a crash, macOS's crash report;
//  screenshots of the process's windows; and the listing of the game's
//  start-up files, with the files themselves when its start failed
//  (`StartupFilesInReport`). Every text file is redacted,
//  and the whole kept under `sizeCap`, Sentry's per-request limit being
//  40 MB compressed. Over the cap, the thread samples go first (the biggest
//  and least often needed), then the screenshots, then the log loses its
//  oldest lines.

import Foundation
import Logging
import SecondChanceKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Reporting")

/// The game's start-up files, as a detailed report carries them: their
/// listing always, and the files themselves, up to
/// `ReportBundle.startupFilesCap`, newest first, when `contents` (a start
/// that failed before the game drew anything).
nonisolated struct StartupFilesInReport: Sendable, Equatable {
    var entries: [StartupFiles.Entry]
    var contents: Bool
}

nonisolated enum ReportBundle {

    static let defaultSizeCap = 15 * 1024 * 1024

    enum Failure: Error {
        case zipFailed(status: Int32)
    }

    /// Build the zip in `directory` and return it.
    ///
    /// - Parameters:
    ///   - log: The run's log, unredacted.
    ///   - diagnostics: A diagnostics bundle to include, if there is one.
    ///   - crashReport: macOS's `.ips` for a crash, unredacted.
    ///   - screenshots: PNGs of the windows, which go in as they are.
    ///   - startupFiles: The game's start-up files, and whether their contents go too.
    static func make(log: String, diagnostics: URL?, crashReport: URL? = nil, screenshots: [URL] = [],
                     startupFiles: StartupFilesInReport? = nil,
                     redactor: ReportRedactor, in directory: URL, sizeCap: Int = defaultSizeCap) throws -> URL {
        let staging = try stage(log: log, diagnostics: diagnostics, crashReport: crashReport, screenshots: screenshots,
                                startupFiles: startupFiles, redactor: redactor, in: directory)
        let logFile = staging.appendingPathComponent(logFileName)
        var logText = try String(contentsOf: logFile, encoding: .utf8)
        let pictures = staging.appendingPathComponent("screenshots", isDirectory: true)

        let zip = directory.appendingPathComponent("failure-report.zip")
        try compress(staging, to: zip)
        if size(of: zip) > sizeCap {
            for sample in samples(in: staging) {
                try? FileManager.default.removeItem(at: sample)
            }
            try compress(staging, to: zip)
        }
        if size(of: zip) > sizeCap, FileManager.default.fileExists(atPath: pictures.path) {
            try? FileManager.default.removeItem(at: pictures)
            try compress(staging, to: zip)
        }
        // Then the log's oldest half, until it fits or there's little left.
        while size(of: zip) > sizeCap, logText.utf8.count > 64 * 1024 {
            logText = "[earlier lines left out to fit the report]\n" + String(logText.suffix(logText.count / 2))
            try Data(logText.utf8).write(to: logFile)
            try compress(staging, to: zip)
        }
        logger.debug("Failure report bundle is \(size(of: zip)) bytes")
        return zip
    }

    static let logFileName = "log.txt"

    /// The files the zip is made of, redacted, in a `failure-report` folder
    /// in `directory`, which is returned. What `ReportPreview` shows.
    static func stage(log: String, diagnostics: URL?, crashReport: URL? = nil, screenshots: [URL] = [],
                      startupFiles: StartupFilesInReport? = nil,
                      redactor: ReportRedactor, in directory: URL) throws -> URL {
        let staging = directory.appendingPathComponent("failure-report", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data(redactor.redact(log).utf8).write(to: staging.appendingPathComponent(logFileName))

        if let diagnostics {
            let copy = staging.appendingPathComponent("diagnostics", isDirectory: true)
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            let files = (try? FileManager.default.contentsOfDirectory(at: diagnostics, includingPropertiesForKeys: nil)) ?? []
            for file in files {
                do {
                    let destination = copy.appendingPathComponent(file.lastPathComponent)
                    try redactor.redactFile(at: file, to: destination)
                    if file.lastPathComponent == "processes.txt" {
                        try onlyRelevantProcesses(in: destination)
                    }
                } catch {
                    logger.warning("Left \(file.lastPathComponent) out of the failure report: \(error.localizedDescription)")
                }
            }
        }

        if let crashReport {
            do {
                try redactor.redactCrashReport(at: crashReport, to: staging.appendingPathComponent(crashReport.lastPathComponent))
            } catch {
                logger.warning("Left the crash report out of the failure report: \(error.localizedDescription)")
            }
        }

        let pictures = staging.appendingPathComponent("screenshots", isDirectory: true)
        if !screenshots.isEmpty {
            try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
            for screenshot in screenshots {
                do {
                    try FileManager.default.copyItem(at: screenshot, to: pictures.appendingPathComponent(screenshot.lastPathComponent))
                } catch {
                    logger.warning("Left \(screenshot.lastPathComponent) out of the failure report: \(error.localizedDescription)")
                }
            }
        }

        if let startupFiles {
            do {
                try stage(startupFiles, in: staging.appendingPathComponent(startupFilesFolder, isDirectory: true),
                          redactor: redactor)
            } catch {
                logger.warning("Left the game's start-up files out of the failure report: \(error.localizedDescription)")
            }
        }

        return staging
    }

    /// Where the start-up files go in the zip, their listing at its top.
    static let startupFilesFolder = "startup-files"
    static let startupFilesListing = "listing.txt"
    /// How much of the start-up files' contents a report carries at most.
    static let startupFilesCap = 1024 * 1024

    /// The listing, and the files `carried` picks, text redacted, each at
    /// its path (`<volume>/<path in it>`) in `folder`.
    static func stage(_ startupFiles: StartupFilesInReport, in folder: URL, redactor: ReportRedactor,
                      cap: Int = startupFilesCap) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var included: Set<String> = []
        for entry in startupFiles.contents ? carried(startupFiles.entries, cap: cap) : [] {
            let destination = folder.appendingPathComponent(entry.path)
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let data = try Data(contentsOf: entry.url)
                if !data.contains(0), let text = String(data: data, encoding: .utf8) {
                    try Data(redactor.redact(text).utf8).write(to: destination)
                } else {
                    // Binary (Attic.hia): the game's own names and numbers,
                    // nothing a redactor could find.
                    try data.write(to: destination)
                }
                included.insert(entry.path)
            } catch {
                logger.warning("Left the start-up file \(entry.path) out of the failure report: \(error.localizedDescription)")
            }
        }
        let listing = StartupFiles.listing(startupFiles.entries, included: included)
        try Data(redactor.redact(listing).utf8).write(to: folder.appendingPathComponent(startupFilesListing))
    }

    /// The start-up files whose contents go, newest first, as many as fit
    /// in `cap`; one that couldn't be read never does.
    static func carried(_ entries: [StartupFiles.Entry], cap: Int = startupFilesCap) -> [StartupFiles.Entry] {
        var left = cap
        var chosen: [StartupFiles.Entry] = []
        let newestFirst = entries.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        for entry in newestFirst where entry.check != .unreadable && entry.size <= left {
            chosen.append(entry)
            left -= entry.size
        }
        return chosen
    }

    /// The diagnostics bundle's `ps -A` names every program running on the
    /// Mac, which a report has no business sending: keep the header, Wine's
    /// processes and ours, and count the rest.
    static func onlyRelevantProcesses(in file: URL) throws {
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        guard let header = lines.first else { return }
        let rows = lines.dropFirst().filter { !$0.isEmpty }
        let kept = rows.filter(isRelevantProcess)
        let text = ([String(header)] + kept.map(String.init)
                    + ["[\(rows.count - kept.count) other processes left out]"]).joined(separator: "\n") + "\n"
        try Data(text.utf8).write(to: file, options: .atomic)
    }

    static func isRelevantProcess(_ line: Substring) -> Bool {
        let lowered = line.lowercased()
        return ["wine", ".exe", "wrapptemplate", "second chance", "scummvm", "steam"].contains { lowered.contains($0) }
    }

    /// The thread samples in a diagnostics bundle copy.
    static func samples(in staging: URL) -> [URL] {
        let copy = staging.appendingPathComponent("diagnostics", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: copy, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("sample") }
    }

    static func size(of file: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    static func compress(_ directory: URL, to zip: URL) throws {
        try? FileManager.default.removeItem(at: zip)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", directory.path, zip.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.zipFailed(status: process.terminationStatus) }
    }
}
