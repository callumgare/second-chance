import Foundation
import Testing
@testable import SecondChanceKit

/// What SECOND_CHANCE_MUTE makes a wrapp set on itself for the engines it
/// starts (Wine's helper reads the switch itself).
struct WrappMuteTests {
    @Test("Muted, SDL plays to its dummy driver, in SDL 2's name and SDL 3's")
    func mutedSetsSDLsDummyDriver() {
        #expect(WrappMute.wrappVariables(environment: ["SECOND_CHANCE_MUTE": "1"])
            == ["SDL_AUDIODRIVER": "dummy", "SDL_AUDIO_DRIVER": "dummy"])
    }

    @Test("Unset, 0 or anything else isn't muted", arguments: [nil, "0", "", "yes"])
    func otherwiseSetsNothing(value: String?) {
        let environment = value.map { ["SECOND_CHANCE_MUTE": $0] } ?? [:]
        #expect(!WrappMute.isOn(in: environment))
        #expect(WrappMute.wrappVariables(environment: environment).isEmpty)
    }
}
