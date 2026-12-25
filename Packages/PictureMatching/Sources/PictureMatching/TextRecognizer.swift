//
//  TextRecognizer.swift
//  WrappPuppeteer
//
//  OCR over a screenshot with Apple's Vision framework.

import Foundation
import AppKit
import CoreGraphics
import Vision
import Logging
import Synchronization

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappPuppeteer.TextRecognizer")

/// Texts to look for in a picture, as one process hands them to another.
nonisolated struct TextQuery: Codable, Equatable {
    var texts: [String]
    var wholeLines: Set<String>
    var wholeWords: Set<String>
    var imagePath: String
    /// Whether to log every line read.
    var logsLines: Bool
    /// Whether to save a copy of the picture with each text found boxed.
    var annotates = true
}

nonisolated public enum TextRecognizer {
    /// Find each of `searchTexts` (case-insensitive substring match) in the
    /// image. Returns the rect of the first line containing each text found, in
    /// image pixels with a top-left origin; texts not found are absent.
    ///
    /// Every recognised line is logged, unless `app` is given and isn't
    /// frontmost — that keeps the log quiet once the target has gone away.
    /// `wholeLines`: those of `searchTexts` a line must be all of, not only hold.
    /// `wholeWords`: those a line must hold as words of their own, not inside
    /// others, found where they are in it rather than the line's middle.
    /// `annotating`: whether to save a copy of the picture with what was found boxed.
    public static func findText(_ searchTexts: [String], wholeLines: Set<String> = [], wholeWords: Set<String> = [],
                                in imagePath: String, annotating: Bool = true,
                                loggingWhileFrontmost app: NSRunningApplication? = nil) -> [String: CGRect] {
        let shouldLogDetected = app.map { NSWorkspace.shared.frontmostApplication?.processIdentifier == $0.processIdentifier } ?? true
        let query = TextQuery(texts: searchTexts, wholeLines: wholeLines, wholeWords: wholeWords,
                              imagePath: imagePath, logsLines: shouldLogDetected, annotates: annotating)
        if !cannotReadHere.withLock({ $0 }) {
            switch find(query) {
            case .found(let texts): return texts
            case .noAnswer: return [:]
            case .failed: break
            }
            guard newProcessArguments.withLock({ $0 }) != nil else { return [:] }
            cannotReadHere.withLock { $0 = true }
            logger.warning("Vision can't read text in this process any more: reading in new ones from here on")
        }
        return findInNewProcess(query) ?? [:]
    }

    /// What `find` made of a picture.
    enum Outcome {
        case found([String: CGRect])
        /// The picture couldn't be loaded, or Vision ran out of time.
        case noAnswer
        /// Vision failed, as it goes on doing in this process (`cannotReadHere`).
        case failed
    }

    /// Look for a query's texts with this process's Vision.
    static func find(_ query: TextQuery) -> Outcome {
        guard let image = NSImage(contentsOfFile: query.imagePath),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            logger.error("⚠️  Failed to load image for OCR")
            return .noAnswer
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let observations: [VNRecognizedTextObservation]
        switch recognize(request, in: cgImage) {
        case nil: return .noAnswer
        case .failure?: return .failed
        case .success(let read)?: observations = read
        }

        if query.logsLines {
            logger.notice("  → Detected text on screen:")
            for (index, observation) in observations.enumerated() {
                guard let candidate = observation.topCandidates(1).first else { continue }
                logger.notice("     [\(index)] '\(candidate.string)' (confidence: \(String(format: "%.2f", candidate.confidence)))")
            }
        }

        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        var foundTexts: [String: CGRect] = [:]

        for searchText in query.texts {
            for observation in observations {
                guard let candidate = observation.topCandidates(1).first else { continue }
                var box = observation.boundingBox
                if query.wholeWords.contains(searchText) {
                    guard let range = wordRange(of: searchText, in: candidate.string) else { continue }
                    // The word's own box, so a click lands on it and not on
                    // the line's middle: "& NO & CANCEL" read as one line.
                    if let word = try? candidate.boundingBox(for: range)?.boundingBox { box = word }
                } else {
                    guard lineMatches(candidate.string, searchText, wholeLine: query.wholeLines.contains(searchText)) else { continue }
                }

                // Vision's bounding box is normalised with a bottom-left origin
                let rect = CGRect(
                    x: box.minX * imageSize.width,
                    y: (1 - box.maxY) * imageSize.height,
                    width: box.width * imageSize.width,
                    height: box.height * imageSize.height
                )

                logger.notice("  ✓ Found '\(searchText)' - matched text: '\(candidate.string)' at (\(Int(rect.midX)), \(Int(rect.midY)))")
                if query.annotates { saveAnnotatedScreenshot(imagePath: query.imagePath, rect: rect, label: searchText) }

                foundTexts[searchText] = rect
                break
            }
        }

        return .found(foundTexts)
    }

    /// How long one recognition may take. It takes a second or two, under
    /// load too, once Vision's models are compiled for the Neural Engine.
    /// Compiling them, which it does afresh whenever macOS has deleted them
    /// (`cannotReadHere`), took up to 64 s on a Mac with every core busy, so
    /// this is well over that. It's here at all for a read that hangs: on 2026-12-18 one never returned (Vision's request waiting
    /// on a semaphore its worker never signalled), and the run sat in it for
    /// 45 minutes until its overall limit ended it, though the game was up.
    static let recognitionTimeout: TimeInterval = 180
    /// Recognitions in a row that ran out of time, after which Vision is
    /// taken to be stuck in this process and no longer asked.
    static let timeoutsBeforeGivingUp = 2
    private static let timeouts = Mutex(0)

    /// Whether Vision has failed in this process, which it then does for the
    /// rest of its life. It looks its compiled models up once and loads them
    /// as it first needs each, but macOS may delete them at any time to free
    /// disk space, and one deleted in between fails that load and every later
    /// one (`e5rtError(…, 13)`; `aned` logs "cachedModelFilePath … does not
    /// exist"). A new process finds the model gone, and compiles it again. No
    /// choice of compute device keeps Vision off those models.
    private static let cannotReadHere = Mutex(false)

    /// The arguments that have this program read a picture's text for another
    /// process of it (`answerQuery`), before the query's and the answer's
    /// paths. Nil, as it is for a program with none, leaves a failure as one.
    public static let newProcessArguments = Mutex<[String]?>(nil)

    /// Look for a query's texts in a new process of this program, or nil if
    /// that couldn't read the picture either.
    private static func findInNewProcess(_ query: TextQuery) -> [String: CGRect]? {
        guard let arguments = newProcessArguments.withLock({ $0 }), let program = Bundle.main.executableURL else { return nil }
        return findInNewProcess(query, program: program, arguments: arguments, timeout: recognitionTimeout + 20)
    }

    static func findInNewProcess(_ query: TextQuery, program: URL, arguments: [String],
                                 timeout: TimeInterval) -> [String: CGRect]? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "read-text-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let queryFile = folder.appending(path: "query.json"), answerFile = folder.appending(path: "answer.json")
            try JSONEncoder().encode(query).write(to: queryFile)
            let process = Process()
            process.executableURL = program
            process.arguments = arguments + [queryFile.path, answerFile.path]
            process.standardInput = FileHandle.nullDevice
            let exited = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exited.signal() }
            try process.run()
            guard exited.wait(timeout: .now() + timeout) == .success else {
                process.terminate()
                logger.error("⚠️  OCR in a new process gave no answer in \(Int(timeout)) s")
                return nil
            }
            guard process.terminationStatus == 0 else {
                logger.error("⚠️  OCR failed in a new process too (exit code \(process.terminationStatus))")
                return nil
            }
            return try JSONDecoder().decode([String: CGRect].self, from: Data(contentsOf: answerFile))
        } catch {
            logger.error("⚠️  OCR in a new process couldn't be run or read: \(error)")
            return nil
        }
    }

    /// Answer a query another process of this program wrote
    /// (`newProcessArguments`), and whether the picture could be read.
    public static func answerQuery(at queryFile: URL, to answerFile: URL) -> Bool {
        do {
            let query = try JSONDecoder().decode(TextQuery.self, from: Data(contentsOf: queryFile))
            guard case .found(let texts) = find(query) else { return false }
            try JSONEncoder().encode(texts).write(to: answerFile)
            return true
        } catch {
            logger.error("⚠️  Couldn't answer a query for a picture's text: \(error)")
            return false
        }
    }

    /// What Vision reads in `image`, or how it failed; nil if it ran out of
    /// time (`recognitionTimeout`), or has run out of time too often to ask.
    private static func recognize(_ request: VNRecognizeTextRequest,
                                  in image: CGImage) -> Result<[VNRecognizedTextObservation], Error>? {
        guard timeouts.withLock({ $0 }) < timeoutsBeforeGivingUp else {
            logger.error("⚠️  OCR skipped: Vision has run out of time \(timeoutsBeforeGivingUp) times in a row in this run")
            return nil
        }
        // Vision's request and results aren't Sendable; the box goes to one
        // thread, and is read here only once that thread has finished.
        final class Recognition: @unchecked Sendable {
            let request: VNRecognizeTextRequest
            let image: CGImage
            var outcome: Result<[VNRecognizedTextObservation], Error>?
            init(_ request: VNRecognizeTextRequest, _ image: CGImage) {
                self.request = request
                self.image = image
            }
        }
        let recognition = Recognition(request, image)
        let finished = withDeadline(recognitionTimeout) {
            do {
                try VNImageRequestHandler(cgImage: recognition.image, options: [:]).perform([recognition.request])
                recognition.outcome = .success(recognition.request.results ?? [])
            } catch {
                recognition.outcome = .failure(error)
            }
        }
        let outcome = finished ? recognition.outcome : nil
        switch outcome {
        case nil:
            request.cancel()
            let count = timeouts.withLock { $0 += 1; return $0 }
            logger.error("⚠️  OCR ran out of time: Vision gave no answer in \(Int(recognitionTimeout)) s (\(count) in a row)")
            return nil
        case .failure(let error)?:
            timeouts.withLock { $0 = 0 }
            logger.error("⚠️  OCR failed: \(error)")
        case .success?:
            timeouts.withLock { $0 = 0 }
        }
        return outcome
    }

    /// Run `work` on a thread of its own, and whether it finished within
    /// `seconds`. If it didn't, it's left to finish (or not) by itself, as
    /// a call stuck inside a framework can't be stopped.
    static func withDeadline(_ seconds: TimeInterval, _ work: @escaping @Sendable () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            work()
            done.signal()
        }
        return done.wait(timeout: .now() + seconds) == .success
    }

    /// Whether a line read off the screen holds `searchText`, as a `text`
    /// needle's strings are looked for: anywhere in the line, ignoring case.
    public static func lineContains(_ line: String, _ searchText: String) -> Bool {
        line.lowercased().contains(searchText.lowercased())
    }

    /// Where a line holds `searchText` as words of their own (case aside):
    /// with no letter or digit just before or after it.
    public static func wordRange(of searchText: String, in line: String) -> Range<String.Index>? {
        var from = line.startIndex
        while let range = line.range(of: searchText, options: .caseInsensitive, range: from..<line.endIndex) {
            let before = range.lowerBound == line.startIndex ? nil : line[line.index(before: range.lowerBound)]
            let after = range.upperBound == line.endIndex ? nil : line[range.upperBound]
            if !(before?.isLetter ?? false || before?.isNumber ?? false), !(after?.isLetter ?? false || after?.isNumber ?? false) {
                return range
            }
            from = line.index(after: range.lowerBound)
        }
        return nil
    }

    /// Whether a line holds `searchText`, or with `wholeLine` is it, spaces
    /// at its ends and case aside.
    public static func lineMatches(_ line: String, _ searchText: String, wholeLine: Bool) -> Bool {
        guard wholeLine else { return lineContains(line, searchText) }
        return line.trimmingCharacters(in: .whitespaces).lowercased() == searchText.lowercased()
    }

    /// Box the found text on a copy of the screenshot (`<name>-annotated.png`).
    private static func saveAnnotatedScreenshot(imagePath: String, rect: CGRect, label: String) {
        DebugImage.annotate(imagePath, suffix: "annotated") { imageHeight in
            let flipped = DebugImage.flip(rect, imageHeight: imageHeight)
            DebugImage.box(flipped, stroke: .red, lineWidth: 4)
            NSColor.green.setFill()
            NSBezierPath(ovalIn: CGRect(x: flipped.midX - 5, y: flipped.midY - 5, width: 10, height: 10)).fill()
            DebugImage.label(label, at: CGPoint(x: flipped.minX, y: flipped.maxY + 5), size: 16, color: .yellow)
        }
    }
}
