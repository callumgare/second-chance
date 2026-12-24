//
//  AlertHelper.swift
//  WrappTemplate
//
//  Standalone alert display utility.

import Foundation
import AppKit
import SecondChanceKit
import Logging

func showAlert(message: String, informativeText: String) {
    _ = NSApplication.shared
    installEditMenuIfNeeded()
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)

    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))

    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = informativeText
    alert.alertStyle = .critical
    alert.addButton(withTitle: String(localized: "OK"))
    alert.runModal()
}

/// Make sure this Mac can run Wine, which is x86_64: the wrapp is universal,
/// so macOS doesn't offer Rosetta when it's opened, and without it no Wine
/// program starts. Second Chance made sure where the wrapp was built, but it
/// may be opened on another Mac. False when it's still missing, the person
/// having been told, or having chosen not to install it.
func ensureRosetta() async -> Bool {
    guard await !Rosetta.isInstalled() else { return true }
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = String(localized: "This game needs Rosetta")
    alert.informativeText = String(localized: """
        The game was made for Windows, and what lets it run on this Mac needs Rosetta, a free part of macOS from Apple. \
        Installing it takes a minute or two, and means agreeing to Apple's licence for it. Your Mac will ask for your password.
        """)
    alert.addButton(withTitle: String(localized: "Install Rosetta"))
    alert.addButton(withTitle: String(localized: "Quit"))
    guard alert.runModal() == .alertFirstButtonReturn else {
        mainLogger.notice("Rosetta is missing, and the person chose not to install it")
        return false
    }
    switch await Rosetta.install(prompt: String(localized: "This game wants to install Rosetta, which it needs to run.")) {
    case .installed: return true
    case .cancelled: return false
    case .failed:
        showAlert(message: String(localized: "Rosetta couldn't be installed"),
                  informativeText: String(localized: "Check that your Mac is connected to the internet, then open the game again."))
        return false
    }
}
