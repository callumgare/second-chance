//
//  GoalWatch.swift
//  WrappPuppeteer
//
//  Whether a stage's goal that doesn't need the program's window has been
//  reached: a handler having acted, a line added to a log in one of its
//  stores, a file written there.

import Foundation
import Logging
import WrappBuilder

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.GoalWatch")

final class GoalWatch {
    let goal: Scenario.Goal
    private let session: Session
    private let started = Date()
    /// How much of the log there was when the stage started: only lines
    /// added since count.
    private var logOffset: UInt64 = 0
    /// A line not yet ended when last read.
    private var partialLine = ""

    init(goal: Scenario.Goal, session: Session) {
        self.goal = goal
        self.session = session
        if case .log(let store, let path, _) = goal {
            let file = session.storeFolder(store).appendingPathComponent(path)
            logOffset = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0
        }
    }

    /// Whether the goal has been reached, given what each handler has done.
    /// A goal the window decides (`seen`, `program-ends`) never is here.
    func reached(memory: [String: ScenarioRunner.Memory]) -> Bool {
        switch goal {
        case .programEnds, .seen:
            return false
        case .after(let handler):
            return memory[handler]?.acted == true
        case .log(let store, let path, let matches):
            return logged(file: session.storeFolder(store).appendingPathComponent(path), matching: matches)
        case .file(let store, let path):
            return written(in: session.storeFolder(store), matching: path)
        }
    }

    /// Whether a line added to `file` since the stage started matches;
    /// its first group, if it has one, is the scene the program says it
    /// loaded. The log may be in any encoding a game writes: its bytes are
    /// read as Latin-1, which takes any.
    private func logged(file: URL, matching pattern: String) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        // A log written afresh is shorter than it was: read it from the start.
        if size < logOffset { logOffset = 0 }
        guard size > logOffset else { return false }
        do {
            try handle.seek(toOffset: logOffset)
        } catch {
            return false
        }
        let data = handle.readData(ofLength: Int(size - logOffset))
        logOffset = size
        let text = partialLine + (String(data: data, encoding: .isoLatin1) ?? "")
        var lines = text.components(separatedBy: .newlines)
        partialLine = lines.removeLast()
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = regex.firstMatch(in: line, range: range) else { continue }
            if match.numberOfRanges > 1, let group = Range(match.range(at: 1), in: line) {
                session.journal.sawScene(String(line[group]))
            }
            logger.notice("  📜 \(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            return true
        }
        return false
    }

    /// Whether a file under `folder` matching the glob `pattern` (relative
    /// to it) was made or changed since the stage started.
    private func written(in folder: URL, matching pattern: String) -> Bool {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else {
            return false
        }
        let base = folder.standardizedFileURL.path + "/"
        for case let file as URL in walker {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true, let modified = values.contentModificationDate,
                  modified >= started.addingTimeInterval(-1) else { continue }
            let relative = String(file.standardizedFileURL.path.dropFirst(base.count))
            if fnmatch(pattern, relative, 0) == 0 {
                logger.notice("  💾 Written: \(relative)")
                return true
            }
        }
        return false
    }
}
