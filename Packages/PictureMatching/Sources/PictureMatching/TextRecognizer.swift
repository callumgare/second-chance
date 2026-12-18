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
    public static func findText(_ searchTexts: [String], wholeLines: Set<String> = [], wholeWords: Set<String> = [],
                                in imagePath: String,
                                loggingWhileFrontmost app: NSRunningApplication? = nil) -> [String: CGRect] {
        guard let image = NSImage(contentsOfFile: imagePath),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            logger.error("⚠️  Failed to load image for OCR")
            return [:]
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        guard let observations = recognize(request, in: cgImage) else { return [:] }

        let shouldLogDetected = app.map { NSWorkspace.shared.frontmostApplication?.processIdentifier == $0.processIdentifier } ?? true
        if shouldLogDetected {
            logger.notice("  → Detected text on screen:")
            for (index, observation) in observations.enumerated() {
                guard let candidate = observation.topCandidates(1).first else { continue }
                logger.notice("     [\(index)] '\(candidate.string)' (confidence: \(String(format: "%.2f", candidate.confidence)))")
            }
        }

        let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
        var foundTexts: [String: CGRect] = [:]

        for searchText in searchTexts {
            for observation in observations {
                guard let candidate = observation.topCandidates(1).first else { continue }
                var box = observation.boundingBox
                if wholeWords.contains(searchText) {
                    guard let range = wordRange(of: searchText, in: candidate.string) else { continue }
                    // The word's own box, so a click lands on it and not on
                    // the line's middle: "& NO & CANCEL" read as one line.
                    if let word = try? candidate.boundingBox(for: range)?.boundingBox { box = word }
                } else {
                    guard lineMatches(candidate.string, searchText, wholeLine: wholeLines.contains(searchText)) else { continue }
                }

                // Vision's bounding box is normalised with a bottom-left origin
                let rect = CGRect(
                    x: box.minX * imageSize.width,
                    y: (1 - box.maxY) * imageSize.height,
                    width: box.width * imageSize.width,
                    height: box.height * imageSize.height
                )

                logger.notice("  ✓ Found '\(searchText)' - matched text: '\(candidate.string)' at (\(Int(rect.midX)), \(Int(rect.midY)))")
                saveAnnotatedScreenshot(imagePath: imagePath, rect: rect, label: searchText)

                foundTexts[searchText] = rect
                break
            }
        }

        return foundTexts
    }

    /// How long one recognition may take. It takes a second or two, under
    /// load too; on 2026-12-18 one never returned (Vision's request waiting
    /// on a semaphore its worker never signalled), and the run sat in it for
    /// 45 minutes until its overall limit ended it, though the game was up.
    static let recognitionTimeout: TimeInterval = 60
    /// Recognitions in a row that ran out of time, after which Vision is
    /// taken to be stuck in this process and no longer asked.
    static let timeoutsBeforeGivingUp = 2
    private static let timeouts = Mutex(0)

    /// The text Vision reads in `image`, or nil if it failed, ran out of
    /// time (`recognitionTimeout`), or has run out of time too often to ask.
    private static func recognize(_ request: VNRecognizeTextRequest, in image: CGImage) -> [VNRecognizedTextObservation]? {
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
            return nil
        case .success(let observations)?:
            timeouts.withLock { $0 = 0 }
            return observations
        }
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
