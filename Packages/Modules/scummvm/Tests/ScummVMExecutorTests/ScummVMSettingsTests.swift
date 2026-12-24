import ScummVMKit
import Testing

/// Whether the player's ScummVM settings have speech on, which decides
/// whether ScummVM asks macOS for its voices as it starts.
struct ScummVMSettingsTests {
    @Test("Speech is off until the player turns some of it on", arguments: [
        ("", false),
        ("[scummvm]\nupdates_check=0\n", false),
        ("[scummvm]\ntts_narrator=false\n[nancy2]\ntts_enabled=false\n", false),
        ("[scummvm]\ntts_enabled=false\ntts_voice=1\n", false),
        ("[scummvm]\ntts_narrator=true\n", true),
        ("[scummvm]\r\n[nancy2]\r\ntts_enabled_speech = true\r\n", true),
        ("[scummvm]\n# tts_enabled=true\nsubtitles=true\n", false),
    ])
    func speechIsOn(settings: String, expected: Bool) {
        #expect(ScummVMSettings.speechIsOn(in: settings) == expected)
    }
}
