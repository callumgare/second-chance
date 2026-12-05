//
//  SteamSignInWindow.swift
//  Shared
//
//  Brings Steam's sign-in window to the front once Steam asks for a sign-in.
//  Getting there can take many minutes (Steam installs and updates itself
//  first), and the player has usually gone to another app by then, so the
//  window would otherwise open behind it. See docs/steam.md.

import AppKit
import CoreGraphics
import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Steam")

nonisolated public enum SteamSignInWindow {
    /// The programs whose windows are Steam's: the client, and the web
    /// helper that draws its UI.
    public static let processNames: Set<String> = ["steam.exe", "steamwebhelper.exe"]

    /// Wait up to `timeout` for a window of Steam's to be on screen, then
    /// bring it to the front. Only one wrapp or build runs Steam at a time
    /// (`SteamActiveLock`), so any Steam window on screen is this one's.
    /// Returns whether it found one to bring forward. `window` names it in
    /// the log. Big Fish's Game Manager uses it too, with its own `programs`
    /// and `store` name.
    @discardableResult
    public static func bringForward(timeout: TimeInterval = 60, window: String = "sign-in window",
                                    programs: Set<String> = processNames, store: String = "Steam") async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let pid = steamWindowOwner(programs: programs) {
                let activated = await activate(pid: pid)
                if activated {
                    logger.notice("Brought \(store)'s \(window) to the front")
                } else {
                    logger.warning("Couldn't bring \(store)'s \(window) to the front (pid \(pid)); macOS refused the activation")
                }
                return activated
            }
            guard Date() < deadline else {
                logger.warning("None of \(store)'s windows appeared within \(Int(timeout))s to bring its \(window) forward")
                return false
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The process owning Steam's largest on-screen window, if any.
    static func steamWindowOwner(programs: Set<String> = processNames) -> pid_t? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var best: (pid: pid_t, area: CGFloat)?
        for window in windows {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let area = (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
            // Skips the tiny helper windows Wine and CEF keep about.
            guard area > 200 * 200, area > (best?.area ?? 0),
                  let name = ProcessName.executable(ofPID: pid),
                  programs.contains(name.lowercased()) else { continue }
            best = (pid, area)
        }
        return best?.pid
    }

    /// Activate `pid`'s app with all its windows. Since macOS 14 activation
    /// is cooperative: only the active app can pass it on, by yielding. By
    /// the time Steam asks for a sign-in the player has usually gone to
    /// another app, and then macOS refuses outright. So when it does, this
    /// app first activates itself through Launch Services — the way `open`
    /// brings an app forward, which macOS allows — and then yields to Steam.
    private static func activate(pid: pid_t) async -> Bool {
        if await MainActor.run(body: { handOver(to: pid) }) { return true }
        logger.notice("Steam's sign-in window couldn't be brought forward directly; activating this app first")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        } catch {
            logger.warning("Couldn't activate this app to hand over to Steam: \(error.localizedDescription)")
            return false
        }
        // Activation lands a moment after Launch Services returns.
        for _ in 0..<20 where !(await MainActor.run { NSApp?.isActive ?? false }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await MainActor.run { handOver(to: pid) }
    }

    /// Yield to `pid`'s app and activate it; true when it's then active or on
    /// its way (macOS returns false when it refuses).
    @MainActor
    fileprivate static func handOver(to pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        NSApp?.yieldActivation(to: app)
        return app.activate(options: [.activateAllWindows])
    }
}

/// While a store's window waits on the person (Steam's or the Game
/// Manager's sign-in), coming back to this app hands the front to that
/// window again. The person may have gone to another app to find their
/// password, and coming back to the app is how they'd look for the window,
/// which would otherwise stay behind whatever they were in. A click on one
/// of this app's own windows is left alone, so its buttons (Cancel) still
/// work. Call `stop()` once the wait is over.
@MainActor
public final class SignInWindowFollow {
    private let programs: Set<String>
    private let window: String
    private let store: String
    private var observer: NSObjectProtocol?

    public init(window: String = "sign-in window", programs: Set<String> = SteamSignInWindow.processNames,
                store: String = "Steam") {
        self.programs = programs
        self.window = window
        self.store = store
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.appBecameActive() }
        }
    }

    public func stop() {
        guard let observer else { return }
        NotificationCenter.default.removeObserver(observer)
        self.observer = nil
    }

    private func appBecameActive() {
        guard observer != nil, !Self.clickedOwnWindow(),
              let pid = SteamSignInWindow.steamWindowOwner(programs: programs) else { return }
        if SteamSignInWindow.handOver(to: pid) {
            logger.notice("Second Chance came to the front while \(store)'s \(window) waited; brought it forward")
        } else {
            logger.warning("Couldn't bring \(store)'s \(window) forward when Second Chance came to the front (pid \(pid))")
        }
    }

    /// Whether the app came to the front from a click on one of its own
    /// windows, rather than the Dock or Command-Tab: a click just now, with
    /// the pointer over a window of the app's.
    private static func clickedOwnWindow() -> Bool {
        let sinceClick = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        guard sinceClick < 1 else { return false }
        let pointer = NSEvent.mouseLocation
        return NSApp.windows.contains { $0.isVisible && $0.frame.contains(pointer) }
    }
}
