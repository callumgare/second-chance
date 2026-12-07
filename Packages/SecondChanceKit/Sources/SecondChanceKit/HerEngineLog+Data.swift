//
//  HerEngineLog+Data.swift
//  Shared
//
//  Generated from Modules/nancy-drew/clean-exit-log.yaml by `sc generate`.
//  Don't edit it: change the module's data and run that again. A test
//  fails when this file isn't what the data makes.

nonisolated extension HerEngineLog {
    /// The log's name, in the game's folder in Documents.
    static let fileName = "Debug.LOG"
    /// What its last line ends with once the game has finished its cleanup.
    static let cleanExitLine = "ExitInstance(), good exit..."
    /// The game's settings file beside it, loaded at every start.
    static let settingsFileName = "Attic.hia"
    /// The line the log starts loading the settings file on.
    static let settingsLoadingLine = "Attempting to load file 'Attic.hia'"
    /// How the line after it starts when the game couldn't read it.
    static let settingsFailedLine = "Failed to "
}
