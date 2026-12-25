import Foundation
@testable import PuppeteerCore
import Testing

@Suite("A stage's clock")
struct StageClockTests {
    private let start = Date(timeIntervalSince1970: 0)

    @Test("An ordinary look is the stage's time")
    func ordinary() {
        var clock = StageClock(started: start)
        #expect(clock.looked(for: 3) == 0)
        #expect(clock.elapsed(at: start + 50) == 50)
    }

    @Test("A look that takes minutes leaves the program its time")
    func slow() {
        var clock = StageClock(started: start)
        #expect(clock.looked(for: 141) == 131)
        #expect(clock.elapsed(at: start + 150) == 19)
    }

    @Test("Looks that are always slow still run the stage out")
    func alwaysSlow() {
        var clock = StageClock(started: start)
        for _ in 1...5 { clock.looked(for: 180) }
        #expect(clock.elapsed(at: start + 900) == 900 - StageClock.mostSetAside)
        #expect(clock.looked(for: 180) == 0)
    }
}
