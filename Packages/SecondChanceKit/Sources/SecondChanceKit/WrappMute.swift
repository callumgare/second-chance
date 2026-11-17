//
//  WrappMute.swift
//  Shared
//
//  SECOND_CHANCE_MUTE=1 silences whatever a wrapp runs, for tests: a Wine
//  program through the audio levels helper, which zeroes its sound once it
//  has measured it, and a program that plays through SDL (ScummVM, DOSBox,
//  Basilisk II) through SDL's dummy audio driver. Never set for players.
//  See docs/testing.md#muted.

import Foundation

public nonisolated enum WrappMute {
    /// The switch: `1` mutes, anything else (or nothing) doesn't.
    public static let variable = "SECOND_CHANCE_MUTE"

    public static func isOn(in environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[variable] == "1"
    }

    /// Variables a wrapp sets on itself at start-up when muted, so every
    /// engine it starts inherits them. Wine's are read by the helper from the
    /// switch itself; SDL 2 reads `SDL_AUDIODRIVER` and SDL 3
    /// `SDL_AUDIO_DRIVER`. The dummy driver takes the sound at the pace a
    /// real one would, so the program runs as it would heard.
    public static func wrappVariables(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        guard isOn(in: environment) else { return [:] }
        return ["SDL_AUDIODRIVER": "dummy", "SDL_AUDIO_DRIVER": "dummy"]
    }
}
