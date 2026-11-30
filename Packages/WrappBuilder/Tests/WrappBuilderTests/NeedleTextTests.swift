import Testing
@testable import WrappBuilder

/// How a `text` needle's strings match a line read off the screen.
@Suite("Text needles")
struct NeedleTextTests {
    @Test("A string matches anywhere in a line, all of it with whole-line, as words of their own with whole-word")
    func matching() {
        let anywhere = Needle.Text(strings: ["Load"])
        let line = Needle.Text(strings: ["Load"], wholeLine: true)
        let word = Needle.Text(strings: ["No"], wholeWord: true)
        #expect(anywhere.line("Load Game", matches: "Load"))
        #expect(!line.line("Load Game", matches: "Load"))
        #expect(line.line(" load ", matches: "Load"))
        #expect(word.line("& NO & CANCELE", matches: "No"))
        #expect(!word.line("Nothing to CANNOT", matches: "No"))
    }
}
