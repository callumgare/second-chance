import Foundation
@testable import PictureMatching
import Testing

/// A recognition that never returns mustn't hold the run: Vision once sat
/// in one for 45 minutes.
@Suite("Text recognition's deadline")
struct RecognitionDeadlineTests {
    @Test("Work that finishes in time says so; work that doesn't is let go at the deadline")
    func deadline() {
        #expect(TextRecognizer.withDeadline(5) {})
        let started = Date()
        #expect(!TextRecognizer.withDeadline(0.2) { Thread.sleep(forTimeInterval: 3) })
        #expect(Date().timeIntervalSince(started) < 2)
    }
}
