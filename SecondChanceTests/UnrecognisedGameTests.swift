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
}
