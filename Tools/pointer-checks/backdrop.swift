// backdrop: a plain green window over the desktop and under every other
// window on each screen, so the frame checks (pointer-checks.sh) can tell a
// window, and black bars in it, from the slot's black desktop.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
var windows: [NSWindow] = []
for screen in NSScreen.screens {
    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    window.backgroundColor = NSColor(calibratedRed: 0.55, green: 0.85, blue: 0.55, alpha: 1)
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    window.ignoresMouseEvents = true
    window.orderFrontRegardless()
    windows.append(window)
}
app.run()
