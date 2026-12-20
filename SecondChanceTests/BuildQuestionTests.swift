import Testing
import Foundation
@testable import SecondChance
import SecondChanceKit
import SecondChanceReporting
import GameCatalog

/// Every question a build asks is logged in one place, and the latest, with
/// how it went, is a failure report tag in fixed words (SECOND-CHANCE-1B:
/// basic reports couldn't say what was done about a disc nothing recognised).
@Suite("Build questions")
@MainActor
struct BuildQuestionTests {
    typealias Question = WrappBuildViewModel.BuildQuestion

    /// Wait until `viewModel` shows a question, as `ask` does at once.
    private func waitForQuestion(_ viewModel: WrappBuildViewModel) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while viewModel.question == nil, ContinuousClock.now < deadline { await Task.yield() }
        try #require(viewModel.question != nil)
    }

    @Test("Question kinds, button ids and outcomes are fixed words")
    func fixedWords() {
        let words = Question.Kind.allCases.map(\.rawValue) + Question.Action.ID.allCases.map(\.rawValue)
            + Question.Outcome.allCases.map(\.rawValue) + ProgramSampleReport.Offer.allCases.map(\.rawValue)
        for word in words {
            #expect(FailureReporter.isFixedWords(word), "\(word)")
            #expect(!word.contains(":"), "\(word)")
        }
        #expect(Set(Question.Kind.allCases.map(\.rawValue)).count == Question.Kind.allCases.count)
        #expect(Set(Question.Action.ID.allCases.map(\.rawValue)).count == Question.Action.ID.allCases.count)
    }

    @Test("Only fixed words are taken as the last question")
    func onlyFixedWordsTagged() {
        #expect(FailureReporter.isFixedWords("unrecognised-disc:send-info:sent"))
        #expect(!FailureReporter.isFixedWords(""))
        #expect(!FailureReporter.isFixedWords("Unrecognised disc"))
        #expect(!FailureReporter.isFixedWords("/Users/someone/Disc"))
        #expect(!FailureReporter.isFixedWords(String(repeating: "a", count: 201)))
    }

    @Test("Each question's buttons have ids of their own")
    func buttonsDistinct() {
        let questions: [Question] = [
            WrappBuildInput.unrecognisedQuestion(.disk, canSend: true, sent: false),
            WrappBuildInput.unrecognisedQuestion(.herDownload, canSend: false, sent: true),
            WrappBuildInput.disc2Question(for: .unknownGame, ejectFailed: true).0,
            WrappBuildInput.steamGameQuestion([]),
            WrappBuildInput.launchModeQuestion(for: .unknownGame),
        ]
        for question in questions {
            #expect(Set(question.actions.map(\.id)).count == question.actions.count, "\(question.kind)")
        }
        #expect(questions[0].kind == .unrecognisedDisc)
        #expect(questions[1].kind == .unrecognisedDownload)
        #expect(WrappBuildInput.actionID(of: .quitHolder) == .quitOtherGame)
    }

    @Test("A question answered with a button gives the build its answer, and notes the button")
    func answered() async throws {
        let viewModel = WrappBuildViewModel()
        let question = WrappBuildInput.launchModeQuestion(for: .unknownGame)
        let asking = Task { await viewModel.ask(question) }
        try await waitForQuestion(viewModel)
        #expect(viewModel.lastQuestion == "steam-launch-mode:asked")
        viewModel.answerQuestion(.init(action: 1, choice: 0))
        let answer = await asking.value
        #expect(answer?.action == 1)
        #expect(answer?.choice == 0)
        #expect(viewModel.question == nil)
        #expect(viewModel.lastQuestion == "steam-launch-mode:continue")
    }

    @Test("A question withdrawn, cancelled or replaced says so")
    func unanswered() async throws {
        let viewModel = WrappBuildViewModel()
        let disc2 = WrappBuildInput.disc2Question(for: .unknownGame, ejectFailed: false).0

        let withdrawn = Task { await viewModel.ask(disc2) }
        try await waitForQuestion(viewModel)
        viewModel.withdrawQuestion()
        #expect(await withdrawn.value == nil)
        #expect(viewModel.lastQuestion == "disc-2:withdrawn")

        let cancelled = Task { await viewModel.ask(disc2) }
        try await waitForQuestion(viewModel)
        viewModel.answerQuestion(nil)
        #expect(await cancelled.value == nil)
        #expect(viewModel.lastQuestion == "disc-2:cancelled")

        let replaced = Task { await viewModel.ask(disc2) }
        try await waitForQuestion(viewModel)
        let next = Task { await viewModel.ask(WrappBuildInput.steamGameQuestion([])) }
        #expect(await replaced.value == nil)
        viewModel.answerQuestion(.init(action: 0, choice: nil))
        #expect(await next.value?.action == 0)
        #expect(viewModel.lastQuestion == "steam-game:cancel")
    }

    @Test("Choosing another disc for one nothing recognises is noted as such")
    func unrecognisedChooseAnother() async throws {
        let viewModel = WrappBuildViewModel()
        let input = WrappBuildInput(environment: [:], viewModel: viewModel)
        let asking = Task {
            try await input.askAboutUnrecognisedGame(.disk, at: URL(fileURLWithPath: "/nonexistent"), detected: nil)
        }
        try await waitForQuestion(viewModel)
        let question = try #require(viewModel.question)
        let choose = try #require(question.actions.firstIndex { $0.id == .chooseAnother })
        viewModel.answerQuestion(.init(action: choose, choice: nil))
        try await asking.value
        #expect(viewModel.lastQuestion == "unrecognised-disc:choose-another")
    }

    @Test("A follow-up is noted after the button it follows")
    func followUp() {
        let viewModel = WrappBuildViewModel()
        viewModel.noteQuestionFollowUp(.unrecognisedDisc, .sendInfo, ProgramSampleReport.Offer.declined.rawValue)
        #expect(viewModel.lastQuestion == "unrecognised-disc:send-info:declined")
    }
}
