import Testing
import Foundation
@testable import SecondChance
import GameCatalog
import SecondChanceKit

/// A disc or download whose game isn't recognised can't be built, as there's
/// no bundle to build it by (SECOND-CHANCE-12): someone at the app is asked
/// to choose another, and a headless run fails, with nobody to ask.
@Suite("Unrecognised games")
struct UnrecognisedGameTests {
    @Test("A headless run fails on an unrecognised disc or download, saying so", arguments: [
        ["NON_INTERACTIVE": "true"],
        ["DISK_1_PATH": "/nonexistent"],
        ["HER_INSTALLER_PATH": "/nonexistent.exe"],
    ])
    @MainActor
    func headlessFails(environment: [String: String]) async throws {
        let input = WrappBuildInput(environment: environment, viewModel: nil)
        let root = URL(fileURLWithPath: "/nonexistent")
        await #expect(throws: WrappBuildError.programNotRecognised(source: .disk)) {
            try await input.askAboutUnrecognisedGame(.disk, at: root, detected: nil)
        }
        await #expect(throws: WrappBuildError.programNotRecognised(source: .herDownload)) {
            try await input.askAboutUnrecognisedGame(.herDownload, at: root, detected: nil)
        }
    }

    @Test("A near miss shows the person the game's title, not its bundle id")
    func nearMissTitle() {
        #expect(WrappBuildInput.nearTitle("nancy-drew/blue-moon") == GameInfoProvider.shared.gameInfo(for: "blue-moon").title)
        #expect(WrappBuildInput.nearTitle("nancy-drew/not-a-game") == nil)
        #expect(WrappBuildInput.nearTitle(nil) == nil)
    }

    @Test("Its message is plain, and doesn't read as Second Chance's own fault")
    func plainMessage() {
        for source in [WrappSource.disk, .herDownload] {
            let message = WrappBuildError.programNotRecognised(source: source).playerMessage
            #expect(message.contains("doesn't recognise"))
            #expect(!message.contains("instructions"))
        }
    }

    @Test("Detection that matches nothing gives the game the builders ask about")
    func unknownSlugIsUnknownGame() {
        #expect(GameInfoProvider.shared.gameInfo(for: "unknown").id == GameInfo.unknownGame.id)
    }

    @MainActor
    @Test("Sending a description is the card's button, the page's way on, only where it can be sent")
    func invitation() {
        let ask = WrappBuildInput.unrecognisedQuestion(.disk, canSend: true, sent: false)
        #expect(ask.invitation != nil)
        #expect(ask.actions.filter { $0.role == .invitation }.map(\.title) == ["Send Installer Info…"])
        #expect(ask.actions.contains { $0.role == .primary && $0.title == "Choose Another Disc…" })
        #expect(!ask.detail.contains("description"))

        let sent = WrappBuildInput.unrecognisedQuestion(.herDownload, canSend: false, sent: true)
        #expect(sent.invitation == nil)
        #expect(!sent.actions.contains { $0.role == .invitation })
        #expect(sent.actions.contains { $0.role == .primary && $0.title == "Choose Another Download…" })
    }
}
