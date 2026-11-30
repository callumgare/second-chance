import Testing
@testable import PictureMatching

/// A `text` needle's `whole-word` strings, as a line read off the screen
/// holds them: words of their own, wherever they are in the line.
@Suite("Text needles' whole words")
struct TextWordTests {
    @Test("A word beside ornaments and another button is found where it is",
          arguments: [("& NO & CANCELE", "NO"), ("No", "No"), ("  no thanks", "no"), ("(No)", "No")])
    func found(line: String, word: String) throws {
        let range = try #require(TextRecognizer.wordRange(of: "No", in: line))
        #expect(line[range].lowercased() == word.lowercased())
    }

    @Test("Inside another word it isn't there", arguments: ["Nothing", "CANNOT", "Snow", "No2", "Load & Save Game"])
    func notFound(line: String) {
        #expect(TextRecognizer.wordRange(of: "No", in: line) == nil)
    }

    @Test("A later one is found after one inside a word")
    func later() throws {
        let line = "Nothing & NO"
        let range = try #require(TextRecognizer.wordRange(of: "No", in: line))
        #expect(line.distance(from: line.startIndex, to: range.lowerBound) == 10)
    }
}
