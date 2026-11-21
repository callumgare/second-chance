//
//  AppMenu.swift
//  WrappTemplate
//
//  The wrapp's menu bar: the app menu, Edit, and in debug mode a Debug menu;
//  Window, once the wrapp shows the program in windows of its own.

import AppKit
import SecondChanceKit

/// The menu bar, whose items `appDelegate` answers.
func makeMainMenu(appDelegate: AppDelegate, config: GameConfig, debugMode: Bool) -> NSMenu {
    let mainMenu = NSMenu()

    // App menu
    let appMenuItem = NSMenuItem()
    mainMenu.addItem(appMenuItem)
    let appMenu = NSMenu(title: "Nancy Drew")
    appMenuItem.submenu = appMenu

    let reportsItem = NSMenuItem(
        title: "Failure Reports…",
        action: #selector(AppDelegate.showFailureReportSettings),
        keyEquivalent: ""
    )
    reportsItem.target = appDelegate
    appMenu.addItem(reportsItem)
    appMenu.addItem(.separator())

    let quitItem = NSMenuItem(
        title: "Quit",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
    )
    appMenu.addItem(quitItem)

    mainMenu.addItem(makeEditMenuItem())

    // Debug menu (only in debug mode)
    if debugMode {
        let debugMenuItem = NSMenuItem()
        mainMenu.addItem(debugMenuItem)
        let debugMenu = NSMenu(title: "Debug")
        debugMenuItem.submenu = debugMenu

        // Create a menu handler to capture config
        let menuHandler = DebugMenuHandler(config: config)

        let openShellItem = NSMenuItem(
            title: "Open Debug Shell",
            action: #selector(DebugMenuHandler.openDebugShell),
            keyEquivalent: ""
        )
        openShellItem.target = menuHandler
        debugMenu.addItem(openShellItem)

        // A menu item's target is weak: the menu keeps the handler alive.
        objc_setAssociatedObject(debugMenu, "debugMenuHandler", menuHandler, .OBJC_ASSOCIATION_RETAIN)
    }

    return mainMenu
}

/// Window ▸ Minimize, Zoom and Enter Full Screen, as a Mac app has (and Wine's
/// own windows have): once the wrapp shows the program in windows of its own,
/// Basilisk II's Mac (`MacScreenWindow`) or a Wine game's (the window host).
/// The keys go to the menu, not the program. Once, whoever asks first.
func installWindowMenu() {
    guard let mainMenu = NSApp.mainMenu, NSApp.windowsMenu == nil else { return }
    let menu = NSMenu(title: String(localized: "Window"))
    menu.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    menu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
    menu.addItem(.separator())
    let fullScreen = menu.addItem(withTitle: String(localized: "Enter Full Screen"),
                                  action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
    fullScreen.keyEquivalentModifierMask = [.control, .command]
    let item = NSMenuItem()
    item.submenu = menu
    mainMenu.addItem(item)
    NSApp.windowsMenu = menu
}
