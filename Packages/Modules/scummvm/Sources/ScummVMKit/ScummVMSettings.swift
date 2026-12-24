//
//  ScummVMSettings.swift
//  ScummVMKit
//
//  What the wrapp needs to know of ScummVM's own settings file.

import Foundation

public nonisolated enum ScummVMSettings {
    /// Whether the player has turned any of ScummVM's text-to-speech on, for
    /// its menus (`tts_narrator`) or a game (`tts_enabled`,
    /// `tts_enabled_speech`, …): off until they do. `settings` is the text of
    /// its settings file (`scummvm.ini`). `tts_voice` is which voice, by
    /// number, and says nothing of whether it's used.
    public static func speechIsOn(in settings: String) -> Bool {
        settings.split(whereSeparator: \.isNewline).contains { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            // ScummVM's own words for on (Common::parseBool).
            return parts.count == 2 && parts[0].hasPrefix("tts_") && parts[0] != "tts_voice"
                && ["true", "yes", "1"].contains(parts[1])
        }
    }
}
