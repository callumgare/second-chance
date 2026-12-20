import Testing
import Foundation
@testable import SecondChance
@testable import SecondChanceReporting

/// Every report carries the run's trail, basic ones included, so it must
/// hold fixed words and nothing else (docs/failure-reports.md#the-trail).
@Suite("Report trail")
struct ReportTrailTests {
    @Test("Fixed words are identifiers: never a sentence or a path")
    func fixedWords() {
        #expect(FailureReporter.isFixedWords("started:her-download"))
        #expect(FailureReporter.isFixedWords("failed:WrappBuildError.installIncomplete"))
        #expect(!FailureReporter.isFixedWords("Second Chance doesn't recognise this disc"))
        #expect(!FailureReporter.isFixedWords("/Volumes/ROYAL_TOWER"))
        #expect(!FailureReporter.isFixedWords("Nancy Drew"))
        #expect(!FailureReporter.isFixedWords("é"))
    }

    @Test("The scrubber keeps a trail step, and no other breadcrumb")
    func scrubber() {
        #expect(ReportScrubber.isTrailStep(category: "build", message: "started:disk", hasData: false))
        #expect(!ReportScrubber.isTrailStep(category: "build", message: "started:disk", hasData: true))
        #expect(!ReportScrubber.isTrailStep(category: "build", message: nil, hasData: false))
        #expect(!ReportScrubber.isTrailStep(category: "ui.click", message: "Choose Another Disc…", hasData: false))
        #expect(!ReportScrubber.isTrailStep(category: "log", message: "/Users/someone/Desktop/disc", hasData: false))
    }

    @Test("Each stage of a build has a name of its own, the same whatever its substep")
    func stages() {
        let stages: [WrappBuildState] = [.detectingGame(), .settingUpWrapp(), .copyingInstaller(),
                                         .installingGame(), .configuringWrapp(), .savingApp()]
        let names = stages.compactMap(\.trailStep)
        #expect(names.count == stages.count)
        #expect(Set(names).count == names.count)
        #expect(names.allSatisfy(FailureReporter.isFixedWords))
        #expect(WrappBuildState.installingGame(substep: "Copying files", elapsedSeconds: 12).trailStep == "installing")
        #expect(WrappBuildState.idle.trailStep == nil)
        #expect(WrappBuildState.error("Something went wrong").trailStep == nil)
    }

    @Test("How a build ended is fixed words, its error's type and case")
    func outcomes() {
        #expect(WrappBuildViewModel.trailOutcome(of: WrappBuildError.userCancelledBeforeStart, cancelling: false)
                == "cancelled-before-start")
        #expect(WrappBuildViewModel.trailOutcome(of: WrappBuildError.userCancelled, cancelling: false) == "cancelled")
        #expect(WrappBuildViewModel.trailOutcome(of: WrappBuildError.installerNotFound, cancelling: true) == "cancelled")
        let failed = WrappBuildViewModel.trailOutcome(of: WrappBuildError.installerNotFound, cancelling: false)
        #expect(failed == "failed:WrappBuildError.installerNotFound")
        let cocoa = WrappBuildViewModel.trailOutcome(of: NSError(domain: NSCocoaErrorDomain, code: 513), cancelling: false)
        #expect(cocoa.hasPrefix("failed:NSCocoaErrorDomain"))
        #expect(FailureReporter.isFixedWords(cocoa))
    }
}
