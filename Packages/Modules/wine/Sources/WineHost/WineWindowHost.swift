//
//  WineWindowHost.swift
//  WineHost
//
//  The windows of the Wine programs that connect to a WineHostService:
//  one WineProgramWindow per program window, the GDI surfaces, OpenGL
//  views and Metal views' layer trees they draw, the cursor and where the program confines it, and
//  quitting. Generic: nothing here knows Second Chance (docs/wine.md).

import AppKit
import IOSurface
import Logging
import QuartzCore
import WineHostWire
import WineKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WineHost.Windows")

public final class WineWindowHost {
    public let service: WineHostService
    /// A program window was first shown.
    public var onWindowShown: (NSWindow) -> Void = { _ in }
    /// Every connected process answered a quit request: whether all agreed.
    public var onQuitAnswered: (Bool) -> Void = { _ in }
    /// The person pressed a program window's close button (a window of its
    /// own, not a dialog over one): the app asks them first, then closes it
    /// (`close(_:)`) or does what it chooses. Nil: closed at once.
    public var onCloseRequested: ((NSWindow) -> Void)?
    /// A window the person can resize keeps the shape the program gave it,
    /// for a program that fits its picture to its window, black around it
    /// (cnc-ddraw's `maintas`): any other shape only adds black.
    public var keepsPictureShape = false
    /// Whether the host takes a Metal view's picture as Core Animation's
    /// own layer tree (`WMH_FEATURE_VIEW_LAYERS`), shown with a
    /// `CALayerHost` (`showLayerTree`): a game drawing through DXMT or
    /// MoltenVK (DXVK, vkd3d) shows in the window then; without it, such a
    /// view shows nothing. Taken by default where the private class is
    /// there (`canShowLayerTrees`), and never where it isn't. Set before
    /// the program connects: each connection keeps what it was answered.
    public var takesViewLayers = WineWindowHost.canShowLayerTrees {
        didSet { takeViewLayers() }
    }
    /// Whether this Mac's Core Animation has `CALayerHost`, the private
    /// class that shows another process's layer tree.
    public nonisolated static var canShowLayerTrees: Bool { layerHostClass != nil }
    nonisolated static var layerHostClass: CALayer.Type? { NSClassFromString("CALayerHost") as? CALayer.Type }
    /// A window without a title bar that covers its screen is held back
    /// until it stops covering it or the game asks for fullscreen:
    /// cnc-ddraw's window starts so for a second or more, blank, before it
    /// takes its size and title bar, and shown, it flashed over the menu bar
    /// and the Dock. A view shown in it doesn't count: cnc-ddraw attaches
    /// its view before it's sized.
    public var holdsCoveringWindows = false
    /// The program takes hold of the mouse only on a button's release in its
    /// window, and drops the first click until then (cnc-ddraw in a window):
    /// the host gives it a middle click, which the game doesn't read, as
    /// cursor lock does for Wine's own windows (`grabPointer`).
    /// A program that makes itself fullscreen, a window without a title bar
    /// over its screen (a Direct3D game's fullscreen, a GDI program in a
    /// display mode Wine emulates), asks for a fullscreen Space by it, as the
    /// native fullscreen helper takes it for Wine's own windows. Off, such a
    /// window stays over the screen with the menu bar and Dock hidden.
    public var takesCoveringWindowsToSpaces = false
    /// The size of the picture the program draws, centred in a window that
    /// covers the screen (Wine's emulated display mode, or a game that
    /// scales itself), as its launch names it (`--wine.picture`). With it,
    /// such a window's pointer is held to the picture's sides in fullscreen
    /// though the program confines it nowhere, and the person taking the
    /// window out of its Space gets a window of the picture's shape
    /// (`WineProgramWindow.scaledWindow`). Nil: neither.
    public var programPicture: CGSize?
    /// The program's first window with a title bar that's offered a
    /// fullscreen Space goes into one as it's first shown, whatever the
    /// program asks for (`--wine.window=fullscreen`). Once only: the person
    /// can take it out, and it isn't put back.
    public var startsFullScreen = false
    private var startedFullScreen = false
    /// A window with a title bar the program won't let resize can be
    /// resized by the person, its picture scaled to fit and the program
    /// never told (`--wine.resize=scale`, `WineProgramWindow.scalesFixedSize`).
    public var scalesFixedWindows = false
    /// The program isn't told it lost focus when the person switches to
    /// another app (`--wine.focus=keep`, `WineProgramWindow.windowDidResignKey`):
    /// The Way Things Work stops and rewinds its animations when it's left,
    /// and nothing starts them again when it's back.
    public var keepsFocus = false
    /// Between the app's being told it will stop being active and its having
    /// stopped: a window resigning key then is resigning to another app.
    private(set) var appResigning = false
    /// Whether a covering window is asking now (`followCoveringWindows`).
    private var coveringAsks = false
    public var grabsPointerEarly = false {
        didSet { grabPointerIfWanted() }
    }
    /// How getting the program to hold the pointer went, for puppet control.
    public private(set) var pointerGrab: PointerGrab = .off
    public enum PointerGrab: String { case off, waiting, locked, notLocked = "not-locked" }
    /// The middle clicks sent so far, and the check after the last.
    private var grabClicks = 0
    private var grabTimer: Timer?
    nonisolated static let grabClickLimit = 15
    nonisolated static let grabCheckSeconds: TimeInterval = 2
    nonisolated static let grabSettleSeconds: TimeInterval = 1

    private var programs: [mach_port_t: Program] = [:]
    /// Surfaces replaced on screen, released once the compositor is done.
    private var pendingRelease: [(Program, wmh_surface_id, IOSurfaceRef)] = []
    private var releaseTimer: Timer?
    private var cursor: NSCursor?
    private var clip: wmh_rect?
    /// The connection of the program that set `clip`, which goes with it.
    private var clipOwner: mach_port_t?
    /// The rules for the pointer, what they last decided and were given,
    /// and the window holding the pointer by its mouse confinement.
    private var pointerPolicy = PointerPolicy()
    private var pointerHold: CGRect?
    private var shownCursor: PointerPolicy.Cursor?
    private var lastPointerInput: PointerPolicy.Input?
    /// Why the pointer was last decided for as inactive, logged when it changes.
    private var lastInactiveReason = ""
    private weak var heldWindow: WineProgramWindow?
    private var moveMonitor: Any?
    /// Whether the game asks for fullscreen (a display mode it set through
    /// cnc-ddraw, as the wrapp hears from its helpers): its main window is
    /// then in a fullscreen Space, scaled if it's a fixed size.
    private var gameWantsFullScreen = false
    /// The window the game asked to take out of its Space, left there
    /// until the game draws in it again (`leaveSpaceAfterPicture`).
    private weak var leavingSpace: WineProgramWindow?
    /// Where the program shows an input method's composition (ime_rect).
    var imeRect: wmh_rect?
    /// Whether the driver takes an event's time for Wine's ticks as it is
    /// (a Wine without `host-event-time`): those count on while the Mac
    /// sleeps, and `-[NSEvent timestamp]`'s clock doesn't, so the host's
    /// times, sent on it, were as many hours old as the Mac had slept since
    /// it started. A game took its input after switching back as from before
    /// it lost focus, and ignored it: every click on a Nancy Drew game's Exit,
    /// on a laptop that had slept 3 hours (2026-12-01).
    public var timesOnTickClock = true

    /// An event's time, from `-[NSEvent timestamp]`'s clock, as the driver
    /// reads it.
    func eventTime(_ timestamp: TimeInterval) -> TimeInterval {
        guard timesOnTickClock else { return timestamp }
        return timestamp + Self.continuousSeconds() - ProcessInfo.processInfo.systemUptime
    }

    /// Now, as the driver reads an event's time.
    var eventTimeNow: TimeInterval { eventTime(ProcessInfo.processInfo.systemUptime) }

    /// Seconds since the Mac started, sleep included: the clock of Wine's ticks.
    nonisolated static func continuousSeconds() -> TimeInterval {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return Double(mach_continuous_time()) * Double(base.numer) / Double(base.denom) / 1e9
    }

    /// Where puppet control last put the program's pointer, in the protocol's space.
    private var postedPointer: (x: Double, y: Double)?
    /// Puppet control drives the program (a test): set by the wrapp's
    /// puppet control, never for players.
    public var drivenByPuppet = false
    /// Under puppet control, where the pointer is, in Cocoa's screen
    /// points, as puppet control's moves and the program's warps put it:
    /// its clicks never move the Mac's pointer, which in a background login
    /// can't be moved at all. As the virtual pointer helper does for Wine's
    /// own windows (docs/wine-in-process-helpers.md#virtual-pointer):
    /// without it, the host told the program of the Mac's pointer, stuck at
    /// the screen's corner, as the window got key back, and a cnc-ddraw game
    /// took puppet control's clicks at its picture's corner. Nil for players.
    private(set) var virtualPointer: NSPoint?
    /// Where the Mac's pointer was last seen, once puppet control moved the
    /// program's: AppKit reports it there though nothing moved it.
    private var stuckPointer: NSPoint?
    /// The pointer: the Mac's, or the virtual one standing in for it.
    var pointerLocation: NSPoint { virtualPointer ?? NSEvent.mouseLocation }

    /// Whether a move AppKit reports, at `location` in screen points, is
    /// passed on: not where the Mac's pointer was last seen, which AppKit
    /// reports again though nothing moved it. Anywhere else, someone moved
    /// it (a viewer of the slot), and the virtual pointer follows.
    func passesRealMove(at location: NSPoint) -> Bool {
        guard let stuck = stuckPointer else { return true }
        guard abs(location.x - stuck.x) > 1 || abs(location.y - stuck.y) > 1 else { return false }
        stuckPointer = location
        virtualPointer = location
        return true
    }
    /// Drags passed on, and the driver's answers by the drag's serial.
    private var dragSerial: UInt32 = 0
    private var dragAnswers: [UInt32: wmh_drag_done] = [:]
    /// The live resize step asked about (`askResizeSize`).
    private var resizeSizeSerial: UInt32 = 0
    /// Programs whose driver let a resize question go unanswered: one that
    /// doesn't know it, not asked again.
    private var resizeSizeUnanswered: Set<mach_port_t> = []
    /// While a quit request is out: the processes yet to answer, and whether any refused.
    private var quitAnswers: (waiting: Set<mach_port_t>, refused: Bool)?

    /// One connected process's state.
    final class Program {
        let connection: WineHostConnection
        var windows: [wmh_window_id: WineProgramWindow] = [:]
        var surfaces: [wmh_surface_id: (surface: IOSurfaceRef, width: UInt32, height: UInt32)] = [:]
        var views: [UInt32: View] = [:]
        /// Windows the program showed that are held back
        /// (`holdsCoveringWindows`), with the order that would have shown them.
        var held: [wmh_window_id: wmh_window_order] = [:]
        /// Windows drawn in (a GDI frame) since they last changed size.
        var drawnSinceSized: Set<wmh_window_id> = []
        /// When a held window that only waits for the game's picture is
        /// shown regardless (`pictureWaitSeconds` after it began waiting).
        var pictureDeadlines: [wmh_window_id: Date] = [:]
        /// Windows held back while the program places them, with the order
        /// that would have shown them (`placing`).
        var placing: [wmh_window_id: wmh_window_order] = [:]
        /// Of those, the ones the program focused meanwhile.
        var focusWhenPlaced: Set<wmh_window_id> = []
        /// Whether it has asked for the displays, so is told when they change.
        var askedForDisplays = false
        init(connection: WineHostConnection) { self.connection = connection }
    }

    /// A GL/D3D view: a layer over its window's picture, hidden until shown.
    /// Opaque, as Wine's driver makes its GL views: what a game leaves
    /// part transparent in its back buffer (White Wolf's clock box and
    /// buttons, drawn with alpha blending) shows as drawn, over black,
    /// rather than washed out by the white GDI surface beneath. A layer's
    /// `isOpaque` doesn't drop its contents' alpha; a black background
    /// does, as the contents are taken as premultiplied.
    final class View {
        let layer = CALayer()
        var window: wmh_window_id = 0
        var frame = wmh_rect()
        var shownSurface: wmh_surface_id = 0
        /// The Core Animation context its picture is (view_layer: a Metal
        /// view's), and the `CALayerHost` showing it in `layer`; 0 and nil
        /// while it has none.
        var context: UInt32 = 0
        var layerTree: CALayer?
        /// Whether it has a picture: a frame, or a layer tree the program
        /// draws in without telling the host of each frame.
        var hasPicture: Bool { shownSurface != 0 || context != 0 }
        /// Its frame changed size since its last frame: what it shows was
        /// drawn for the old size.
        var awaitingFrame = false
        /// Where its layer shows it: its frame, or, while it awaits a frame
        /// and the window's picture is held (`drawnFor`), the frame its
        /// picture was drawn for.
        var placedFrame: wmh_rect?
        /// The program hid it (VIEW_HIDDEN); not yet told either way, it's
        /// on its way to being shown.
        var hiddenByProgram = false
        /// When the program last hid it, once it had a picture.
        var hiddenAt: Date?
        init() {
            layer.isHidden = true
            layer.backgroundColor = CGColor(gray: 0, alpha: 1)
            layer.contentsGravity = .resize
            layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "transform": NSNull()]
        }
    }

    public init(service: WineHostService) {
        self.service = service
        defer { watchPointer() }
        takeViewLayers()
        if !Self.canShowLayerTrees {
            logger.notice("[WineHost] Core Animation has no CALayerHost here: a Metal view's picture can't be shown")
        }
        service.onConnect = { [weak self] connection in
            self?.programs[connection.port] = Program(connection: connection)
            self?.keyboardChanged(connection)
            if connection.features & WMH_FEATURE_VIEW_LAYERS != 0 {
                logger.debug("[WineHost] \(connection.exeName) gives its Metal views' pictures as layer trees")
            }
        }
        service.onDisconnect = { [weak self] connection in self?.disconnected(connection) }
        service.onMessage = { [weak self] connection, message in self?.handle(message, from: connection) ?? false }
        // A layout or input source chosen: Wine rereads it, as the plain
        // driver does from its own text input context.
        let inputSourceChanged = NSNotification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged")
        DistributedNotificationCenter.default().addObserver(forName: inputSourceChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.programs.values.forEach { self?.keyboardChanged($0.connection) } }
        }
        // Displays added, removed or rearranged: the programs that asked for
        // them ask again.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A game's Space whose display went stays fullscreen, over
                // the screen it's moved to.
                for program in self.programs.values {
                    for window in program.windows.values {
                        window.checkSpaceDisplay()
                        window.keepFullScreenOnScreen()
                        window.keepAboveStaleOverlay()
                    }
                }
                for program in self.programs.values where program.askedForDisplays {
                    var event = wmh_event()
                    event.type = UInt32(WMH_EV_DISPLAYS_CHANGED)
                    event.time = self.eventTimeNow
                    program.connection.event(event)
                }
            }
        }
        // Every window's key changes, the program's or not, for the pointer
        // checks: a program focusing its windows again and again shows here.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            let became = name == NSWindow.didBecomeKeyNotification
            Task { @MainActor in
                for await note in NotificationCenter.default.notifications(named: name) {
                    guard let window = note.object as? NSWindow else { continue }
                    let size = "\(Int(window.frame.width))x\(Int(window.frame.height))"
                    logger.debug("[WineHost] key \(became ? "to" : "from") \(type(of: window)) #\(window.windowNumber) \(size) '\(window.title)'")
                }
            }
        }
        // The title bar's window sliding back above the screen as a Space's
        // bars hide, which holds the pointer again; and the Space's overlay
        // placed as AppKit moves a Space whose display went.
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            let kind = NSStringFromClass(type(of: window))
            guard kind.contains("FullScreen") else { return }
            MainActor.assumeIsolated {
                if kind.contains("FullScreenTileOverlay") {
                    self?.programs.values.forEach { $0.windows.values.forEach { $0.keepAboveStaleOverlay() } }
                }
                self?.decidePointer()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appResigning = true }
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            let resigned = name == NSApplication.didResignActiveNotification
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.appResigning = false
                    if resigned {
                        self?.programs.values.forEach { $0.windows.values.forEach { $0.appResigned() } }
                        let front = NSWorkspace.shared.frontmostApplication
                        logger.debug("[WineHost] The app is no longer active; in front: \(front?.localizedName ?? "?") (\(front?.processIdentifier ?? 0))")
                    }
                    self?.updatePresentation()
                    // Coming back, the program takes the pointer again; it let it go.
                    if resigned { self?.stopGrab() } else { self?.grabPointerIfWanted() }
                    self?.decidePointer()
                }
            }
        }
    }

    /// The program windows on screen.
    public var windows: [NSWindow] { programs.values.flatMap { $0.windows.values }.filter(\.isVisible) }

    /// The height the protocol's space is flipped about: the main display's,
    /// less the strip above a notch Wine isn't shown (`WineHostDisplays`).
    var primaryHeight: CGFloat { WineHostDisplays.protocolHeight }

    // MARK: - Driving a program, as a person would (puppet control)

    /// The window a process's requests act on: its biggest visible one.
    public func mainWindow(ofProcess pid: pid_t) -> NSWindow? {
        programs.values.first { $0.connection.pid == pid }?.windows.values
            .filter { $0.isVisible && !$0.isMiniaturized }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// The pointer to `point` in `window`'s content (points, top-left
    /// origin), as the program is told; the Mac's own pointer stays put.
    public func postMouse(to point: CGPoint, in window: NSWindow, dragging: Bool = false) {
        guard let window = window as? WineProgramWindow else { return }
        let program = window.programPoint(forContentPoint: point)
        var event = wmh_event()
        event.type = UInt32(WMH_EV_MOUSE_MOVED_ABSOLUTE)
        event.window = window.id
        event.time = eventTimeNow
        event.x = program.x
        event.y = program.y
        event.pressed = dragging ? 1 : 0
        window.connection.event(event)
        postedPointer = (event.x, event.y)
        if drivenByPuppet {
            if stuckPointer == nil {
                let mac = NSEvent.mouseLocation
                stuckPointer = mac
                logger.notice("[WineHost] Puppet control moves the program's pointer: a pointer of the host's stands in for the Mac's, at \(Int(mac.x)),\(Int(mac.y))")
            }
            virtualPointer = window.screenPoint(forProgramPoint: (event.x, event.y))
        }
    }

    /// A mouse button (0 the main one) down or up where the last posted
    /// move left the pointer.
    public func postButton(_ button: Int, down: Bool, in window: NSWindow) {
        guard let window = window as? WineProgramWindow else { return }
        var event = wmh_event()
        event.type = UInt32(WMH_EV_MOUSE_BUTTON)
        event.window = window.id
        event.time = eventTimeNow
        event.button = Int32(button)
        event.pressed = down ? 1 : 0
        let point = postedPointer ?? reportedPoint(window.programPoint(forScreenPoint: pointerLocation))
        event.x = point.x
        event.y = point.y
        window.connection.event(event)
    }

    /// A key, by its Mac virtual keycode, down or up. A modifier posted down
    /// stays in the flags of every key posted after it, until it's posted
    /// up, as a real key's event carries them: Wine reads Alt from the flags,
    /// so Alt+F4 with none is F4.
    public func postKey(_ code: UInt16, down: Bool, in window: NSWindow) {
        guard let window = window as? WineProgramWindow else { return }
        if WineHostGeometry.modifierFlags(forKeyCode: code) != 0 {
            if down { postedModifiers.insert(code) } else { postedModifiers.remove(code) }
        }
        var event = wmh_event()
        event.type = UInt32(down ? WMH_EV_KEY_PRESS : WMH_EV_KEY_RELEASE)
        event.window = window.id
        event.time = eventTimeNow
        event.keycode = UInt32(code)
        event.modifiers = postedModifiers.reduce(0) { $0 | WineHostGeometry.modifierFlags(forKeyCode: $1) }
        window.connection.event(event)
    }

    /// The modifier keys `postKey` has down.
    private var postedModifiers: Set<UInt16> = []

    /// The close button's close, as the program is told it (WM_CLOSE).
    public func close(_ window: NSWindow) {
        (window as? WineProgramWindow)?.closeForPerson()
    }

    /// Whether a window is one of the program's own rather than a dialog
    /// over one: a dialog is owned by a shown window bigger than it. So a
    /// window owned by none is the program's, as is GameMaker's game window,
    /// owned by a 1×1 window that's shown but can't be seen.
    func isProgramsOwn(_ window: WineProgramWindow) -> Bool {
        guard window.ownerID != 0, let owner = programs[window.connection.port]?.windows[window.ownerID], owner.isVisible
        else { return true }
        return owner.frame.width * owner.frame.height <= window.frame.width * window.frame.height
    }

    /// The window that owns `window`, if it's one the host shows.
    func owner(of window: WineProgramWindow) -> WineProgramWindow? {
        window.ownerID == 0 ? nil : programs[window.connection.port]?.windows[window.ownerID]
    }

    /// The owner `isProgramsOwn` weighs, for the log.
    func ownerDescription(of window: WineProgramWindow) -> String {
        guard window.ownerID != 0 else { return "no owner" }
        guard let owner = programs[window.connection.port]?.windows[window.ownerID] else { return "owner \(window.ownerID) unknown" }
        return "owner \(owner.id) \(Int(owner.frame.width))x\(Int(owner.frame.height)) shown \(owner.isVisible)"
    }

    /// Asks every connected process to quit, as the plain driver does for
    /// the app's Quit; `onQuitAnswered` says how they answered. False when
    /// none is connected.
    @discardableResult
    public func requestQuit(reason: UInt32 = WMH_QUIT_REASON_NONE) -> Bool {
        guard !programs.isEmpty else { return false }
        quitAnswers = (Set(programs.keys), false)
        for program in programs.values {
            var event = wmh_event()
            event.type = UInt32(WMH_EV_APP_QUIT_REQUESTED)
            event.reason = reason
            program.connection.event(event)
        }
        return true
    }

    // MARK: - Messages

    private func handle(_ message: WineHostMessage, from connection: WineHostConnection) -> Bool {
        guard let program = programs[connection.port] else {
            message.ports.forEach(WineHostService.release)
            return false
        }
        let kind = Int(message.kind)
        switch kind {
        case WMH_KIND_SURFACE_ADD: surfaceAdded(message, program)
        case WMH_KIND_SURFACE_REMOVE:
            if let ref = message.read(wmh_surface_ref.self) { program.surfaces[ref.surface] = nil }
        case WMH_KIND_WINDOW_CREATE: windowCreated(message, program)
        case WMH_KIND_VIEW_CREATE...WMH_KIND_VIEW_LAYER: view(kind, message, program)
        case WMH_KIND_CURSOR_SET...WMH_KIND_CURSOR_CLIP: cursor(kind, message, connection)
        case WMH_KIND_IME_KEY: imeKey(message, connection)
        case WMH_KIND_IME_RECT:
            if let rect = message.read(wmh_ime_rect.self) {
                imeRect = rect.rect
                logger.debug("[WineHost] ime_rect \(rect.rect.x),\(rect.rect.y) \(rect.rect.width)x\(rect.rect.height)")
            }
        case WMH_KIND_IME_CLEAR:
            (NSApp.keyWindow?.contentView as? WineProgramView)?.discardComposition()
        case WMH_KIND_QUIT_REPLY: quitReply(message, program)
        case WMH_KIND_DRAG_DONE:
            if let done = message.read(wmh_drag_done.self) { dragAnswers[done.serial] = done }
        case WMH_KIND_RESIZE_SIZE_REPLY:
            // Taken by the wait as it arrives (`WineHostAnswers`); nothing more to do.
            break
        case WMH_KIND_WINDOW_GET_FRAME:
            let window = message.read(wmh_window_get_frame.self).flatMap { program.windows[$0.window] }
            if let window {
                connection.reply(to: message.serial, wmh_reply_rect(rect: window.driverFrame))
            } else {
                connection.reply(to: message.serial, status: WMH_STATUS_FAILED)
            }
        case WMH_KIND_DISPLAYS_GET:
            program.askedForDisplays = true
            connection.reply(to: message.serial, WineHostDisplays.reply())
        case WMH_KIND_WINDOW_DESTROY...WMH_KIND_WINDOW_MIN_MAX: return window(kind, message, program)
        default:
            message.ports.forEach(WineHostService.release)
            return false
        }
        return true
    }

    private func disconnected(_ connection: WineHostConnection) {
        guard let program = programs.removeValue(forKey: connection.port) else { return }
        program.windows.values.forEach { $0.orderOut(nil) }
        // Its layer trees went with the process; nothing is left showing them.
        program.views.values.forEach { endLayerTree(of: $0) }
        pendingRelease.removeAll { $0.0 === program }
        updatePresentation()
        if programs.isEmpty || clipOwner == connection.port {
            clipOwner = nil
            setClip(nil)
        }
        // A process that went without answering has quit all the same.
        answered(connection.port, refused: false)
    }

    // MARK: - Windows

    private func windowCreated(_ message: WineHostMessage, _ program: Program) {
        guard let create = message.read(wmh_window_create.self), create.window != 0 else { return }
        let window = WineProgramWindow(id: create.window, create: create, host: self, connection: program.connection)
        program.windows[create.window] = window
        window.ownerID = create.owner
        let frame = create.frame
        logger.debug("""
            [WineHost] \(program.connection.exeName) window \(create.window) created: \(frame.x),\(frame.y) \(frame.width)x\(frame.height), \
            features \(String(create.features, radix: 16)), state \(String(create.state, radix: 16)), owner \(create.owner)
            """)
        // The driver works out a window's limits only when asked, as Cocoa asks.
        window.event(WMH_EV_QUERY_MIN_MAX_INFO)
    }

    /// The messages that name a window first. False for one of a kind not
    /// handled, so a call is answered unsupported.
    private func window(_ kind: Int, _ message: WineHostMessage, _ program: Program) -> Bool {
        guard let ref = message.read(wmh_window_ref.self) else { return true }
        guard let window = program.windows[ref.window] else { return kind != WMH_KIND_WINDOW_GET_FRAME }
        switch kind {
        case WMH_KIND_WINDOW_DESTROY:
            logger.debug("[WineHost] \(program.connection.exeName) window \(ref.window) destroyed")
            window.childWindows?.forEach { window.removeChildWindow($0) }
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
            program.windows[ref.window] = nil
            program.held[ref.window] = nil
            program.pictureDeadlines[ref.window] = nil
            program.placing[ref.window] = nil
            program.focusWhenPlaced.remove(ref.window)
            closesInSpace(window)
            if window.shownSurface != 0 { release(window.shownSurface, of: program) }
            for view in program.views.values where view.window == ref.window { endLayerTree(of: view) }
            updatePresentation()
            followCoveringWindows()
        case WMH_KIND_WINDOW_FEATURES:
            if let flags = message.read(wmh_window_flags.self) { window.setFeatures(flags.flags) }
            releaseIfHeld(window, program)
            followCoveringWindows()
        case WMH_KIND_WINDOW_STATE:
            if let flags = message.read(wmh_window_flags.self) {
                logger.debug("[WineHost] \(program.connection.exeName) window \(ref.window) state \(String(flags.flags, radix: 16))")
                window.setState(flags.flags)
            }
        case WMH_KIND_WINDOW_TITLE:
            if let title = message.read(wmh_window_title.self) { window.title = WineHostService.text(title.title) }
        case WMH_KIND_WINDOW_ORDER:
            if let order = message.read(wmh_window_order.self) { self.order(window, order, program) }
        case WMH_KIND_WINDOW_HIDE:
            logger.debug("[WineHost] \(program.connection.exeName) window \(ref.window) hidden")
            program.held[ref.window] = nil
            program.placing[ref.window] = nil
            program.focusWhenPlaced.remove(ref.window)
            closesInSpace(window)
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
            updatePresentation()
            followCoveringWindows()
        case WMH_KIND_WINDOW_FRAME:
            if let frame = message.read(wmh_window_frame.self) {
                let rect = frame.frame
                logger.debug("[WineHost] \(program.connection.exeName) window \(ref.window) frame \(rect.x),\(rect.y) \(rect.width)x\(rect.height)")
                if frame.frame.width != window.driverFrame.width || frame.frame.height != window.driverFrame.height {
                    program.drawnSinceSized.remove(ref.window)
                }
                window.setDriverFrame(frame.frame)
                if program.placing[ref.window] != nil, beingPlaced(window) == nil { showPlaced(window, program) }
            }
            releaseIfHeld(window, program)
        case WMH_KIND_WINDOW_FOCUS:
            // The app comes forward only when the plain driver would bring it
            // (WMH_FOCUS_ACTIVATE); otherwise the window just takes key.
            // A window held back takes focus when it's shown.
            guard program.held[ref.window] == nil else { break }
            // Being placed: focused once it's shown.
            if program.placing[ref.window] != nil {
                program.focusWhenPlaced.insert(ref.window)
                break
            }
            let size = "\(Int(window.frame.width))x\(Int(window.frame.height))"
            logger.debug("[WineHost] \(program.connection.exeName) focuses window \(ref.window) (\(size)\(window.isKeyWindow ? ", key already" : ""))")
            if ref.reserved & WMH_FOCUS_ACTIVATE != 0 { NSApp.activate() }
            window.focusForProgram()
        case WMH_KIND_WINDOW_FRAME_READY:
            if let ready = message.read(wmh_window_frame_ready.self) { frameReady(window, ready, program) }
        case WMH_KIND_WINDOW_MIN_MAX:
            // A scaled window keeps the host's own (`enterScaledWindow`).
            // So does one scaled to the person's size (`scalesFixedSize`).
            if let limits = message.read(wmh_window_min_max.self), !window.scaledWindow, !window.scalesFixedSize, window.scaledOwner == nil {
                let range = "min \(limits.min_width)x\(limits.min_height), max \(limits.max_width)x\(limits.max_height)"
                logger.debug("[WineHost] \(program.connection.exeName) window \(ref.window) limits: \(range)")
                window.contentMinSize = NSSize(width: max(limits.min_width, window.learnedMinimum.width),
                                               height: max(limits.min_height, window.learnedMinimum.height))
                window.contentMaxSize = NSSize(width: limits.max_width > 0 ? limits.max_width : .greatestFiniteMagnitude,
                                               height: limits.max_height > 0 ? limits.max_height : .greatestFiniteMagnitude)
            }
        case WMH_KIND_WINDOW_PARENT:
            if let parent = message.read(wmh_window_parent.self) {
                window.ownerID = parent.parent
                followOwner(window, program)
            }
        case WMH_KIND_FOCUS_REJECTED:
            break   // nothing the host does with it yet
        default:
            return false
        }
        return true
    }

    private func order(_ window: WineProgramWindow, _ order: wmh_window_order, _ program: Program, placed: Bool = false) {
        let position = order.position == WMH_ORDER_BELOW ? "below" : "above"
        let activating = order.activate != 0 ? ", activating" : ""
        logger.debug("[WineHost] \(program.connection.exeName) window \(window.id) ordered \(position) \(order.relative)\(activating); app active \(NSApp.isActive)")
        // A window without a title bar the program hasn't placed yet waits
        // a moment for it to (`beingPlaced`).
        if !placed, !window.isVisible, let wait = beingPlaced(window) {
            if program.placing.updateValue(order, forKey: window.id) == nil {
                logger.debug("[WineHost] \(program.connection.exeName) window \(window.id) not placed yet: held back till it's moved")
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self, weak window] in
                    MainActor.assumeIsolated {
                        guard let self, let window, let program = self.programs[window.connection.port] else { return }
                        self.showPlaced(window, program)
                    }
                }
            }
            return
        }
        program.placing[window.id] = nil
        if !window.isVisible, holdsBack(window, program) {
            if program.held.updateValue(order, forKey: window.id) == nil {
                logger.notice("[WineHost] \(program.connection.exeName) window \(window.id) covers the screen without a title bar: held back until it's sized and drawn in")
            }
            return
        }
        // Held already: the newest order kept, and shown only once let go.
        if !window.isVisible, program.held[window.id] != nil {
            program.held[window.id] = order
            releaseIfHeld(window, program)   // shows it, through here, if it's time
            return
        }
        program.held[window.id] = nil
        let wasVisible = window.isVisible
        let relative = order.relative != 0 ? program.windows[order.relative] : nil
        // Relative to a hidden window means nothing to AppKit: then in front.
        if let relative, relative.isVisible {
            window.order(order.position == WMH_ORDER_BELOW ? .below : .above, relativeTo: relative.windowNumber)
        } else if order.position == WMH_ORDER_BELOW {
            window.orderBack(nil)
        } else {
            window.orderFront(nil)
        }
        if order.activate != 0 {
            logger.debug("[WineHost] \(program.connection.exeName) brings window \(window.id) forward, activating it")
            NSApp.activate()
            window.focusForProgram(orderingFront: false)
        }
        followOwner(window, program)
        if !wasVisible, window.isVisible {
            let frame = window.frame
            let covers = NSScreen.screens.contains { frame.contains($0.frame) }
            let place = "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
            let titled = window.styleMask.contains(.titled)
            logger.debug("[WineHost] \(program.connection.exeName) window \(window.id) shown at \(place), covering the screen \(covers), title bar \(titled)")
            onWindowShown(window)
            if gameWantsFullScreen { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.followGameFullScreen() } } }
            startFullScreenIfWanted(window)
        }
        if window.state & WMH_WS_FLOATING == 0 { keepTopmostInFront() }
        updatePresentation()
        followCoveringWindows()
    }

    /// How long a view the program hid still counts as its picture.
    static let viewHiddenGrace: TimeInterval = 0.25

    /// How long a window placed mostly off the screen waits to be moved,
    /// and one at the picture's size waits to be made to cover the screen.
    static let placingSeconds: TimeInterval = 0.25
    static let growingSeconds: TimeInterval = 1.5

    /// How long a window without a title bar about to be shown waits for
    /// the program to place it, or nil for one shown as it is:
    /// - mostly off the screen: Iji makes its fullscreen window at the
    ///   screen's bottom right and moves it to cover the screen 25 ms
    ///   later, which showed as a black rectangle in the corner first;
    /// - at the program's picture size (`programPicture`) in the screen's
    ///   corner, not covering it: White Wolf shows its window at the
    ///   emulated mode's 800x600 before Wine grows it to cover the screen
    ///   0.65 s later, a black rectangle in the corner.
    private func beingPlaced(_ window: WineProgramWindow) -> TimeInterval? {
        guard window.features & WMH_WF_TITLE_BAR == 0 else { return nil }
        if mostlyOffScreen(window) { return Self.placingSeconds }
        let frame = window.driverFrame
        if let picture = programPicture, frame.x == 0, frame.y == 0,
           frame.width == picture.width, frame.height == picture.height,
           !NSScreen.screens.contains(where: { window.frame.contains($0.frame) }) {
            return Self.growingSeconds
        }
        return nil
    }

    /// Whether less than half of a window's frame is on any screen.
    private func mostlyOffScreen(_ window: WineProgramWindow) -> Bool {
        let frame = window.frame
        guard frame.width > 0, frame.height > 0 else { return false }
        let onScreen = NSScreen.screens.map { frame.intersection($0.frame) }.filter { !$0.isNull }
            .map { $0.width * $0.height }.max() ?? 0
        return onScreen < frame.width * frame.height / 2
    }

    /// A window held back while the program placed it, shown as it asked.
    private func showPlaced(_ window: WineProgramWindow, _ program: Program) {
        guard let order = program.placing.removeValue(forKey: window.id) else { return }
        window.showAsPlaced { self.order(window, order, program, placed: true) }
        if program.focusWhenPlaced.remove(window.id) != nil, window.isVisible { window.focusForProgram() }
    }

    /// Whether a window about to be shown is held back: one without a title
    /// bar covering a screen, while the host holds such windows and the game
    /// hasn't asked for fullscreen. Not let go for a view shown in it:
    /// cnc-ddraw attaches its view while the window still covers the screen,
    /// and Old Clock's then showed over the menu bar and Dock for a moment.
    private func holdsBack(_ window: WineProgramWindow, _ program: Program) -> Bool {
        guard holdsCoveringWindows, !gameWantsFullScreen, !window.styleMask.contains(.titled) else { return false }
        return NSScreen.screens.contains { window.frame.contains($0.frame) }
    }

    /// A held-back window shown, as the program asked, once it no longer
    /// covers the screen (or the game asked for fullscreen) and the game has
    /// drawn its picture in it: so what shows, and what grows into a Space,
    /// is the game's, not the blank window cnc-ddraw shrinks it to first.
    private func releaseIfHeld(_ window: WineProgramWindow, _ program: Program) {
        guard let order = program.held[window.id], !holdsBack(window, program) else { return }
        if !hasPicture(window, program) {
            let now = Date()
            guard let deadline = program.pictureDeadlines[window.id] else {
                program.pictureDeadlines[window.id] = now.addingTimeInterval(Self.pictureWaitSeconds)
                logger.notice("[WineHost] \(program.connection.exeName) window \(window.id) held back until the game draws in it")
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.pictureWaitSeconds + 0.05) { [weak self, weak window] in
                    MainActor.assumeIsolated {
                        guard let self, let window, let program = self.programs[window.connection.port] else { return }
                        self.releaseIfHeld(window, program)
                    }
                }
                return
            }
            guard now >= deadline else { return }
            logger.warning("[WineHost] \(program.connection.exeName) window \(window.id) shown though the game hasn't drawn in it after \(Int(Self.pictureWaitSeconds)) s")
        }
        program.held[window.id] = nil
        program.pictureDeadlines[window.id] = nil
        logger.notice("[WineHost] \(program.connection.exeName) window \(window.id) shown, no longer held back")
        self.order(window, order, program)
    }

    /// How long a held window waits for the game's picture before it's
    /// shown anyway: a fallback for a picture that never comes, as the game
    /// draws within a second of setting its mode (Old Clock: 0.3 s).
    static let pictureWaitSeconds: TimeInterval = 5

    /// Whether the game has drawn in a window at its size: a frame of a view
    /// in it (cnc-ddraw's OpenGL picture) or a view's layer tree (a Metal
    /// game's), or, in a window with no view, a frame since it last changed
    /// size.
    private func hasPicture(_ window: WineProgramWindow, _ program: Program) -> Bool {
        let views = program.views.values.filter { $0.window == window.id }
        guard views.isEmpty else { return views.contains(where: \.hasPicture) }
        return program.drawnSinceSized.contains(window.id)
    }

    /// An owned window (a dialog, a tool window) kept above its owner and
    /// moved with it, as AppKit's child, as Wine's own windows are: while
    /// both are shown, the owner's saved till then. In a fullscreen Space
    /// it shows there, over the game.
    ///
    /// Not while one is topmost and the other isn't, as Wine's driver
    /// leaves them: AppKit keeps a child at its parent's level, and a game's
    /// hidden topmost owner (GameMaker's 1×1 window) made its game window a
    /// child WindowServer wouldn't capture.
    private func followOwner(_ window: WineProgramWindow, _ program: Program) {
        let owner = window.ownerID != 0 ? program.windows[window.ownerID] : nil
        let wanted = owner.flatMap {
            $0.isVisible && window.isVisible && $0 !== window
                && ($0.state & WMH_WS_FLOATING) == (window.state & WMH_WS_FLOATING) ? $0 : nil
        }
        guard window.parent !== wanted else { return }
        window.parent?.removeChildWindow(window)
        wanted?.addChildWindow(window, ordered: .above)
    }

    /// The window's picture: the surface at frame_ready's rect origin at its
    /// own scale, clipped to the window, over black.
    private func frameReady(_ window: WineProgramWindow, _ ready: wmh_window_frame_ready, _ program: Program) {
        guard let entry = program.surfaces[ready.surface], entry.width == ready.width, entry.height == ready.height else {
            // Stale (a resize raced it) or unknown: hand it back.
            sendRelease(ready.surface, to: program)
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.surfaceLayer.frame = WineHostGeometry.layerFrame(ready.rect, contentHeight: window.pictureLayer.bounds.height)
        window.surfaceLayer.contents = entry.surface
        CATransaction.commit()
        if window.shownSurface == 0 { updateSurfaceShown(window, program) }
        let previous = window.shownSurface
        window.shownSurface = ready.surface
        program.drawnSinceSized.insert(window.id)
        window.pictureDrawn(size: (ready.rect.width, ready.rect.height))
        releaseIfHeld(window, program)
        if leavingSpace === window { leaveSpaceIfWaiting(window) }
        if previous == 0 {
            let place = "\(ready.width)x\(ready.height) at \(ready.rect.x),\(ready.rect.y)"
            logger.debug("[WineHost] \(program.connection.exeName) window \(window.id) first frame, \(place), shown \(window.isVisible)")
            followCoveringWindows()
        }
        if previous != 0, previous != ready.surface { release(previous, of: program) }
    }

    /// Called when a window's frame or views change: a fullscreen window
    /// showing a view shows black outside it, as the plain driver does
    /// (a GDI surface under an emulated mode is opaque white there).
    func windowLayoutChanged(_ window: WineProgramWindow) {
        // Kept fullscreen as its display went, what's shown follows its views.
        if window.keptThroughDisplayChange { window.layoutPicture() }
        updatePresentation()
        followCoveringWindows()
        decidePointer()
        guard let program = programs[window.connection.port] else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateSurfaceShown(window, program)
        for view in program.views.values where view.window == window.id { place(view, program) }
        CATransaction.commit()
        // Dialogs over a scaled window keep its scale (`WineProgramWindow.scaledOwner`).
        if window.scalesFixedSize {
            for owned in program.windows.values where owned.ownerID == window.id { owned.followOwnerScale() }
        }
    }

    /// A fullscreen window showing a view shows nothing of its GDI surface
    /// (white under an emulated mode) outside it, as the plain driver
    /// doesn't; nor does a window a view covers. Decided again at every
    /// frame and view change, not only the window's: Iji's covering window
    /// showed a white stripe beside its view, not yet at its new size, as
    /// it went into its Space. Covering as the program placed it counts, so
    /// a notched display's window, below the notch, counts too.
    private func updateSurfaceShown(_ window: WineProgramWindow, _ program: Program) {
        // A view not yet shown counts, unless the program hid it: Iji's
        // surface showed white beside its new view before Wine showed it.
        // Nor does one the program hid a moment ago: Wine hides Iji's view
        // for 80 ms as it resizes it on the way into its Space, and the
        // surface, shown meanwhile, flashed white where Iji never drew.
        let now = Date()
        let shownViews = program.views.values.filter { view in
            view.window == window.id && view.frame.width > 0
                && (!view.hiddenByProgram || view.hiddenAt.map { now.timeIntervalSince($0) < Self.viewHiddenGrace } == true)
        }
        guard !shownViews.isEmpty else {
            window.surfaceLayer.isHidden = false
            return
        }
        let fillsScreen = !window.scaledFullScreen && window.screen.map { window.contentRect(forFrameRect: window.frame) == $0.frame } ?? false
        let drawn = window.drawnFor ?? window.driverFrame
        let viewCoversWindow = shownViews.contains {
            let frame = $0.placedFrame ?? $0.frame
            return frame.width >= drawn.width && frame.height >= drawn.height
        }
        let hidden = fillsScreen || viewCoversWindow || coversScreen(window, program)
        guard window.surfaceLayer.isHidden != hidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.surfaceLayer.isHidden = hidden
        CATransaction.commit()
    }

    /// The game asks for fullscreen, or for a window again: its main window
    /// (the biggest shown) goes into a fullscreen Space or out of it, now or
    /// when it's shown, as the plain driver's native fullscreen helper does.
    public func gameAsksForFullScreen(_ wanted: Bool) {
        // The same request heard twice (a game Big Fish starts reports down
        // two ways) isn't a second toggle while the first is under way.
        guard wanted != gameWantsFullScreen else { return }
        gameWantsFullScreen = wanted
        if wanted {
            for program in programs.values {
                for id in program.held.keys { if let window = program.windows[id] { releaseIfHeld(window, program) } }
            }
        }
        followGameFullScreen()
    }

    /// The launch's fullscreen (`startsFullScreen`), for the first window
    /// shown that can have it.
    private func startFullScreenIfWanted(_ window: WineProgramWindow) {
        guard startsFullScreen, !startedFullScreen, window.styleMask.contains(.titled),
              window.collectionBehavior.contains(.fullScreenPrimary), !window.styleMask.contains(.fullScreen) else { return }
        startedFullScreen = true
        logger.notice("[WineHost] \(window.connection.exeName) window \(window.id) into a fullscreen Space, as the launch says")
        DispatchQueue.main.async { [weak window] in
            MainActor.assumeIsolated {
                guard let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
        }
    }

    private func followGameFullScreen() {
        let shown = programs.values.flatMap { $0.windows.values }.filter { $0.isVisible && !$0.isMiniaturized }
        guard let window = shown.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return }
        let inSpace = window.styleMask.contains(.fullScreen)
        // Asked for again while it's still there (a request for a window
        // that came as it went in): it's the game's Space again, which its
        // way out (the scaled window) goes by.
        if gameWantsFullScreen, inSpace { window.inSpaceForGame = true }
        guard gameWantsFullScreen != inSpace else { return }
        if !gameWantsFullScreen {
            leaveSpaceAfterPicture(window)
            return
        }
        leavingSpace = nil
        let asked = gameWantsFullScreen ? "fullscreen: window \(window.id) into" : "a window: window \(window.id) out of"
        logger.notice("[WineHost] The game asks for \(asked) a fullscreen Space")
        // Offered a Space outright: a window that also says it has none
        // (Webmaster's maximised, borderless stage did) is refused one.
        window.inSpaceForGame = gameWantsFullScreen
        window.toggleFullScreen(nil)
    }

    /// A game asks for a window again both to carry on in one and as it
    /// quits (it puts the display mode back, then hides its window): its
    /// window leaves its Space once the game draws in it again, or after
    /// `leaveSpaceSeconds` with nothing drawn, and not at all if it's hidden
    /// first. AppKit's way out of a Space, started for a window that goes
    /// 60 ms later (Old Clock's Exit Game), showed half its picture over grey.
    private func leaveSpaceAfterPicture(_ window: WineProgramWindow) {
        guard leavingSpace !== window else { return }
        leavingSpace = window
        logger.debug("[WineHost] Window \(window.id) leaves its Space once the game draws in it again")
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.leaveSpaceSeconds) { [weak self, weak window] in
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.leaveSpaceIfWaiting(window)
            }
        }
    }

    /// A window waiting to leave its Space leaves it, unless the game has
    /// asked for fullscreen again or hidden it.
    private func leaveSpaceIfWaiting(_ window: WineProgramWindow) {
        guard leavingSpace === window else { return }
        leavingSpace = nil
        guard !gameWantsFullScreen, window.isVisible, window.styleMask.contains(.fullScreen) else { return }
        logger.notice("[WineHost] The game asks for a window: window \(window.id) out of a fullscreen Space")
        window.inSpaceForGame = false
        window.toggleFullScreen(nil)
    }

    /// A window waiting to leave its Space hidden or destroyed: the game is
    /// quitting, and it goes from its Space as it is.
    private func closesInSpace(_ window: WineProgramWindow) {
        guard leavingSpace === window else { return }
        leavingSpace = nil
        logger.notice("[WineHost] Window \(window.id) closes in its Space: the game hid it rather than carry on in a window")
    }

    /// How long a window the game asked to take out of its Space waits for
    /// the game to draw in it, or to hide it: a game quitting hid Old
    /// Clock's within 60 ms.
    static let leaveSpaceSeconds: TimeInterval = 0.5

    /// Where the program's picture (`programPicture`) is in a window it
    /// placed at `frame`: its shape fitted to the frame and centred, in the
    /// protocol's space. Nil without a picture.
    func pictureRect(in frame: wmh_rect) -> wmh_rect? {
        guard let picture = programPicture, picture.width > 0, picture.height > 0, frame.width > 0, frame.height > 0 else { return nil }
        let scale = min(frame.width / picture.width, frame.height / picture.height)
        let width = picture.width * scale, height = picture.height * scale
        return wmh_rect(x: frame.x + (frame.width - width) / 2, y: frame.y + (frame.height - height) / 2, width: width, height: height)
    }

    /// Where a window's picture is, in the protocol's space: the part the
    /// program's views take up in one kept fullscreen as its display went
    /// (White Wolf's 800x600 view in the corner of the 1024x768 window Wine
    /// left it), else its named picture fitted to its frame (`pictureRect`).
    func picture(of window: WineProgramWindow) -> wmh_rect? {
        let frame = window.driverFrame
        if window.keptThroughDisplayChange, let program = programs[window.connection.port] {
            let drawn = program.views.values.filter { $0.window == window.id && !$0.hiddenByProgram }
                .map { CGRect(x: frame.x + $0.frame.x, y: frame.y + $0.frame.y, width: $0.frame.width, height: $0.frame.height) }
                .reduce(CGRect.null) { $0.union($1) }
                .intersection(CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height))
            if !drawn.isNull, !drawn.isEmpty { return wmh_rect(x: drawn.minX, y: drawn.minY, width: drawn.width, height: drawn.height) }
        }
        return pictureRect(in: frame)
    }

    /// Whether the program placed the window covering the screen, made
    /// itself fullscreen (`coversScreen`), whatever the window shows as.
    func coversScreenAsPlaced(_ window: WineProgramWindow) -> Bool {
        programs[window.connection.port].map { coversScreen(window, $0) } ?? false
    }

    /// Whether a program's window covers the main screen as the program
    /// placed it (below a notch's strip, the protocol's whole height) with no
    /// title bar, the program's own (not a dialog: Iji's fullscreen window
    /// is owned by GameMaker's 1×1 one) and drawn in: a program that made
    /// itself fullscreen. Its own frame, so a scaled one in a Space still counts.
    /// One kept fullscreen as its Space's display went still does, whatever
    /// Wine made of its frame (`keptThroughDisplayChange`).
    private func coversScreen(_ window: WineProgramWindow, _ program: Program) -> Bool {
        let frame = window.driverFrame
        guard window.isVisible, !window.isMiniaturized, isProgramsOwn(window), window.features & WMH_WF_TITLE_BAR == 0
        else { return false }
        if window.keptThroughDisplayChange { return true }
        guard let main = NSScreen.screens.first,
              frame.x <= 0, frame.y <= 0, frame.x + frame.width >= main.frame.width, frame.y + frame.height >= primaryHeight
        else { return false }
        return window.shownSurface != 0 || program.views.values.contains { $0.window == window.id && !$0.layer.isHidden }
    }

    /// A covering window asks for a Space while there is one, and for a
    /// window again once there's none (`takesCoveringWindowsToSpaces`).
    /// Later on the main queue: it's judged as windows change, mid-change.
    func followCoveringWindows() {
        guard takesCoveringWindowsToSpaces else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let asks = self.programs.values.contains { program in program.windows.values.contains { self.coversScreen($0, program) } }
                guard asks != self.coveringAsks else { return }
                self.coveringAsks = asks
                logger.notice("[WineHost] \(asks ? "A window covers the screen: the game asks for fullscreen" : "No window covers the screen now: the game asks for a window")")
                self.gameAsksForFullScreen(asks)
            }
        }
    }

    /// A window became topmost or stopped being: whether it follows its
    /// owner, and its own windows follow it, is judged again.
    func topmostChanged(_ window: WineProgramWindow) {
        guard let program = programs[window.connection.port] else { return }
        followOwner(window, program)
        for owned in program.windows.values where owned.ownerID == window.id { followOwner(owned, program) }
    }

    /// A program's topmost windows (WS_EX_TOPMOST: FLOATING) ordered back
    /// above its others, as Windows keeps them; all at the normal level.
    func keepTopmostInFront() {
        for program in programs.values {
            for window in program.windows.values where window.isVisible && window.state & WMH_WS_FLOATING != 0 {
                window.orderFront(nil)
            }
        }
    }

    /// While the app is active and one of its program windows covers its
    /// screen without a title bar, as a program that makes itself fullscreen
    /// does, the menu bar and the Dock are hidden, as the plain driver hides
    /// them; they come back when none does (a window in a Space hides them
    /// itself). One on its way into a Space (`titledForSpace`) has them
    /// hidden till the pointer comes for them instead: AppKit carries the
    /// app's options into the Space, and hidden there, no menu bar or title
    /// bar ever came down over Phantom of Venice.
    func updatePresentation() {
        let covering = NSApp.isActive ? programs.values.flatMap { $0.windows.values }.filter { window in
            window.isVisible && !window.isMiniaturized && (!window.styleMask.contains(.titled) || window.titledForSpace)
                && !window.styleMask.contains(.fullScreen) && window.screen.map { window.frame.contains($0.frame) } == true
        } : []
        let wanted: NSApplication.PresentationOptions = covering.isEmpty ? []
            : covering.contains { $0.titledForSpace } ? [.autoHideDock, .autoHideMenuBar] : [.hideDock, .hideMenuBar]
        let current = NSApp.presentationOptions.intersection([.hideDock, .hideMenuBar, .autoHideDock, .autoHideMenuBar])
        guard current != wanted, !NSApp.presentationOptions.contains(.fullScreen) else { return }
        logger.debug("[WineHost] menu bar and Dock \(wanted.isEmpty ? "shown" : "hidden: a window covers the screen")")
        NSApp.presentationOptions = NSApp.presentationOptions.subtracting([.hideDock, .hideMenuBar, .autoHideDock, .autoHideMenuBar])
            .union(wanted)
    }

    // MARK: - Surfaces

    private func surfaceAdded(_ message: WineHostMessage, _ program: Program) {
        defer { message.ports.forEach(WineHostService.release) }
        guard let add = message.read(wmh_surface_add.self), let port = message.ports.first,
              let surface = IOSurfaceLookupFromMachPort(port) else {
            logger.warning("[WineHost] A surface from pid \(program.connection.pid) couldn't be found")
            return
        }
        program.surfaces[add.surface] = (surface, add.width, add.height)
    }

    /// Releases a surface the screen no longer shows, once the compositor
    /// has let it go.
    private func release(_ id: wmh_surface_id, of program: Program) {
        guard let entry = program.surfaces[id] else {
            sendRelease(id, to: program)
            return
        }
        pendingRelease.append((program, id, entry.surface))
        if releaseTimer == nil {
            releaseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sweepReleases() }
            }
        }
    }

    private func sweepReleases() {
        pendingRelease.removeAll { program, id, surface in
            guard !IOSurfaceIsInUse(surface) else { return false }
            sendRelease(id, to: program)
            return true
        }
        if pendingRelease.isEmpty {
            releaseTimer?.invalidate()
            releaseTimer = nil
        }
    }

    private func sendRelease(_ id: wmh_surface_id, to program: Program) {
        program.connection.send(UInt32(WMH_KIND_SURFACE_RELEASE), wmh_surface_ref(surface: id, reserved: 0))
    }

    // MARK: - Views

    private func view(_ kind: Int, _ message: WineHostMessage, _ program: Program) {
        guard let ref = message.read(wmh_view_ref.self) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if kind == WMH_KIND_VIEW_CREATE {
            program.views[ref.view] = View()
            return
        }
        guard let view = program.views[ref.view] else {
            if kind == WMH_KIND_VIEW_FRAME_READY, let ready = message.read(wmh_view_frame_ready.self) { sendRelease(ready.surface, to: program) }
            return
        }
        let window = program.windows[view.window]
        switch kind {
        case WMH_KIND_VIEW_DESTROY:
            endLayerTree(of: view)
            view.layer.removeFromSuperlayer()
            if view.shownSurface != 0 { release(view.shownSurface, of: program) }
            program.views[ref.view] = nil
            if let window { windowLayoutChanged(window) }
        case WMH_KIND_VIEW_FRAME:
            guard let frame = message.read(wmh_view_frame.self) else { return }
            // A layer tree is drawn at the view's size by the program, with
            // no frame to wait for.
            if frame.frame.width != view.frame.width || frame.frame.height != view.frame.height, view.context == 0 { view.awaitingFrame = true }
            view.window = frame.window
            view.frame = frame.frame
            let rect = frame.frame
            logger.debug("[WineHost] \(program.connection.exeName) view \(ref.view) in window \(frame.window): \(rect.x),\(rect.y) \(rect.width)x\(rect.height)")
            // Its picture drawn already, if it's the size it was.
            if !view.awaitingFrame, let window = program.windows[frame.window] {
                window.pictureDrawn(size: (frame.frame.width, frame.frame.height))
            }
            place(view, program)
            if let window = program.windows[frame.window] { windowLayoutChanged(window) }
        case WMH_KIND_VIEW_HIDDEN:
            guard let hidden = message.read(wmh_view_hidden.self) else { return }
            view.layer.isHidden = hidden.hidden != 0
            view.hiddenByProgram = hidden.hidden != 0
            view.hiddenAt = hidden.hidden != 0 && view.hasPicture ? Date() : nil
            if let window {
                windowLayoutChanged(window)
                // Still hidden after a moment: the surface is decided again.
                if view.hiddenAt != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.viewHiddenGrace + 0.02) { [weak self, weak window] in
                        MainActor.assumeIsolated {
                            guard let self, let window else { return }
                            self.windowLayoutChanged(window)
                        }
                    }
                }
            }
        case WMH_KIND_VIEW_FRAME_READY:
            guard let ready = message.read(wmh_view_frame_ready.self) else { return }
            guard let entry = program.surfaces[ready.surface], entry.width == ready.width, entry.height == ready.height else {
                sendRelease(ready.surface, to: program)
                return
            }
            // OpenGL's rows run bottom-up: flip the picture, not the layer's place.
            view.layer.setAffineTransform(ready.flags & WMH_SURFACE_BOTTOM_UP != 0 ? CGAffineTransform(scaleX: 1, y: -1) : .identity)
            view.layer.contents = entry.surface
            let previous = view.shownSurface
            view.shownSurface = ready.surface
            if previous != 0, previous != ready.surface { release(previous, of: program) }
            if previous == 0, let window {
                logger.debug("[WineHost] \(program.connection.exeName) window \(window.id) view's first frame, shown \(window.isVisible)")
                releaseIfHeld(window, program)
            }
            if let window, leavingSpace === window { leaveSpaceIfWaiting(window) }
            if previous == 0, let window { updateSurfaceShown(window, program) }
            if view.awaitingFrame {
                view.awaitingFrame = false
                view.layer.contentsGravity = .resize
                if let window { window.pictureDrawn(size: (view.frame.width, view.frame.height)) }
                place(view, program)
                if let window { updateSurfaceShown(window, program) }
            }
        case WMH_KIND_VIEW_LAYER:
            guard let tree = message.read(wmh_view_layer.self) else { return }
            showLayerTree(tree, in: view, program)
        default:
            break
        }
    }

    /// A process's window, and the layer tree a view of it shows: for tests.
    func programWindow(_ id: wmh_window_id, ofProcess pid: pid_t) -> WineProgramWindow? {
        programs.values.first { $0.connection.pid == pid }?.windows[id]
    }
    func layerTree(ofView id: UInt32, ofProcess pid: pid_t) -> CALayer? {
        programs.values.first { $0.connection.pid == pid }?.views[id]?.layerTree
    }

    /// The name of the `CALayerHost` in a view's layer (`pictureShown` looks for it).
    static let layerTreeName = "wine.view-layer-tree"

    /// The connections answered from now on take view layers, or don't.
    private func takeViewLayers() {
        if takesViewLayers, Self.canShowLayerTrees {
            service.features |= WMH_FEATURE_VIEW_LAYERS
        } else {
            service.features &= ~WMH_FEATURE_VIEW_LAYERS
        }
    }

    /// A layer showing Core Animation context `context` (another process's
    /// layer tree): a `CALayerHost`, Core Animation's private class, as the
    /// plain driver uses it for its own remote layers. Nil where it's missing.
    nonisolated static func layerHost(for context: UInt32) -> CALayer? {
        guard let host = layerHostClass?.init() else { return nil }
        host.setValue(NSNumber(value: context), forKey: "contextId")
        return host
    }

    /// view_layer: the view's picture is from now on the layer tree of a
    /// Core Animation context (a Metal view's, DXMT's or MoltenVK's), shown
    /// by a `CALayerHost` filling the view's layer, so it's placed, hidden,
    /// clipped and scaled as the view is. The program draws in it without
    /// a message per frame. Context 0 ends it; a new one replaces it, as the
    /// program sends at each new swap chain (a resize, fullscreen).
    private func showLayerTree(_ tree: wmh_view_layer, in view: View, _ program: Program) {
        let window = program.windows[view.window]
        let had = view.context != 0
        endLayerTree(of: view)
        guard tree.context != 0 else {
            logger.debug("[WineHost] \(program.connection.exeName) view \(tree.view): its layer tree ended")
            if let window { windowLayoutChanged(window) }
            return
        }
        guard let host = Self.layerHost(for: tree.context) else {
            logger.warning("[WineHost] \(program.connection.exeName) view \(tree.view): no CALayerHost to show layer tree \(tree.context)")
            return
        }
        host.name = Self.layerTreeName
        // The remote layer's origin is at the top left, its bounds the
        // view's size in points.
        host.anchorPoint = .zero
        host.isGeometryFlipped = true
        host.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        view.context = tree.context
        view.layerTree = host
        // Nothing of a surface beneath it: it's the view's picture now.
        view.layer.contents = nil
        view.layer.setAffineTransform(.identity)
        if view.shownSurface != 0 {
            release(view.shownSurface, of: program)
            view.shownSurface = 0
        }
        view.awaitingFrame = false
        view.layer.addSublayer(host)
        place(view, program)
        let scale = String(format: "%g", tree.contents_scale)
        logger.debug("[WineHost] \(program.connection.exeName) view \(tree.view): layer tree \(tree.context), scale \(scale)\(had ? ", replacing its last" : "")")
        guard let window else { return }
        if !had {
            logger.debug("[WineHost] \(program.connection.exeName) window \(window.id) view's first layer tree, shown \(window.isVisible)")
            window.pictureDrawn(size: (view.frame.width, view.frame.height))
            releaseIfHeld(window, program)
            if leavingSpace === window { leaveSpaceIfWaiting(window) }
        }
        windowLayoutChanged(window)
    }

    /// The view shows no layer tree any more.
    private func endLayerTree(of view: View) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.layerTree?.removeFromSuperlayer()
        CATransaction.commit()
        view.layerTree = nil
        view.context = 0
    }

    private func place(_ view: View, _ program: Program) {
        guard let window = program.windows[view.window] else {
            view.layer.removeFromSuperlayer()
            return
        }
        let content = window.pictureLayer
        if view.layer.superlayer !== content { content.addSublayer(view.layer) }
        // While the window's picture is held as it was (`drawnFor`), a view
        // resized for the window's new size stays where its picture was
        // drawn for till a frame of its new size comes: out of its Space,
        // Old Clock's view, moved to 640x480 with its 2560x1440 frame still
        // in it, showed it small in the corner over the grey surface.
        let frame: wmh_rect
        if view.awaitingFrame, window.drawnFor != nil, let placed = view.placedFrame {
            frame = placed
            view.layer.contentsGravity = .resize
        } else {
            frame = view.frame
            // A picture drawn for the view's old size fitted to its new one,
            // until a frame of its new size comes: not stretched over it.
            view.layer.contentsGravity = view.awaitingFrame ? .resizeAspect : .resize
        }
        view.placedFrame = frame
        let transform = view.layer.affineTransform()
        view.layer.setAffineTransform(.identity)
        view.layer.frame = WineHostGeometry.layerFrame(frame, contentHeight: content.bounds.height)
        view.layer.setAffineTransform(transform)
        view.layerTree?.frame = view.layer.bounds
    }

    // MARK: - The cursor

    private func cursor(_ kind: Int, _ message: WineHostMessage, _ connection: WineHostConnection) {
        defer { message.ports.forEach(WineHostService.release) }
        switch kind {
        case WMH_KIND_CURSOR_SET:
            guard let set = message.read(wmh_cursor_set.self) else { return }
            switch set.type {
            case WMH_CURSOR_HIDDEN:
                cursor = Self.hiddenCursor
            case WMH_CURSOR_SYSTEM:
                cursor = Self.systemCursor(named: WineHostService.text(set.name)) ?? .arrow
            case WMH_CURSOR_IMAGE:
                if let port = message.ports.first, let surface = IOSurfaceLookupFromMachPort(port) {
                    cursor = Self.imageCursor(surface, width: Int(set.width), height: Int(set.height),
                                              hotSpot: NSPoint(x: set.hot_x, y: set.hot_y)) ?? cursor
                }
            default:
                break
            }
            let shape = set.type == WMH_CURSOR_HIDDEN ? "hidden"
                : set.type == WMH_CURSOR_SYSTEM ? WineHostService.text(set.name) : "image \(set.width)x\(set.height)"
            logger.debug("[WineHost] cursor \(shape)")
            showCursor()
            pointerHoldChanged()
        case WMH_KIND_CURSOR_WARP:
            guard let warp = message.read(wmh_cursor_warp.self) else { return }
            // Only while the program has the person (the protocol's space is
            // Quartz's global one, as the warp takes), and only where the
            // pointer is the program's (`warpsCarriedOut`).
            guard NSApp.isActive else { return }
            decidePointer()   // where the pointer is now, after the move that caused it
            let (pointerWindow, _) = windowForPointer()
            guard warpsCarriedOut, let window = pointerWindow else {
                if !ignoringWarps { logger.debug("[WineHost] program's warps not carried out: the pointer is free") }
                ignoringWarps = true
                return
            }
            ignoringWarps = false
            // Through the scaling, for a scaled fullscreen.
            let wanted = window.screenPoint(forProgramPoint: (warp.x, warp.y))
            if stuckPointer != nil {
                virtualPointer = wanted
                return
            }
            let target = WineHostGeometry.quartzPoint(wanted, primaryHeight: WineHostDisplays.quartzHeight)
            let from = NSEvent.mouseLocation
            let held = pointerHold == nil ? "free" : "held"
            logger.debug("[WineHost] program warps the pointer to \(Int(target.x)),\(Int(target.y)) (Quartz) from \(Int(from.x)),\(Int(from.y)) (Cocoa), \(held)")
            CGWarpMouseCursorPosition(target)
            CGAssociateMouseAndMouseCursorPosition(1)
        case WMH_KIND_CURSOR_CLIP:
            guard let clip = message.read(wmh_cursor_clip.self) else { return }
            clipOwner = clip.clipped != 0 ? connection.port : nil
            logger.debug("[WineHost] clip \(clip.clipped != 0 ? "\(clip.rect.x),\(clip.rect.y) \(clip.rect.width)x\(clip.rect.height)" : "none")")
            setClip(clip.clipped != 0 ? clip.rect : nil)
            pointerHoldChanged()
        default:
            break
        }
    }

    // MARK: - Getting the program to hold the pointer (cnc-ddraw's first click)

    /// Whether the program holds the pointer: it confines it and has hidden
    /// the cursor, as cnc-ddraw's lock does.
    public var programHoldsPointer: Bool { clip != nil && cursor === Self.hiddenCursor }

    /// Starts giving the key program window middle clicks until it holds the
    /// pointer, once it's settled: in its Space, if the game asks for one.
    /// Again whenever the app comes back or the window gets key back.
    func grabPointerIfWanted() {
        guard grabsPointerEarly, grabTimer == nil, NSApp.isActive,
              let window = NSApp.keyWindow as? WineProgramWindow, window.isVisible else { return }
        guard !gameWantsFullScreen || window.settledInSpace else { return }
        // Out of a Space, once its frame has held still for a second, as
        // cursor lock waits: a game going fullscreen asks just after its
        // window shows, and a hold taken before would be on the old frame.
        if !window.settledInSpace {
            guard !window.styleMask.contains(.fullScreen) else { return }   // on its way: entering calls again
            let still = Date().timeIntervalSince(window.frameChangedAt)
            if still < Self.grabSettleSeconds {
                grabTimer = Timer.scheduledTimer(withTimeInterval: Self.grabSettleSeconds - still, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.grabTimer = nil
                        self?.grabPointerIfWanted()
                    }
                }
                return
            }
        }
        guard !programHoldsPointer else {
            pointerGrab = .locked
            return
        }
        grabClicks = 0
        pointerGrab = .waiting
        grabClick(window)
    }

    private func grabClick(_ window: WineProgramWindow) {
        grabTimer = nil
        guard grabsPointerEarly, NSApp.isActive, window.isKeyWindow else { return }
        if programHoldsPointer {
            pointerGrab = .locked
            logger.notice("[WineHost] The game holds the pointer, after \(grabClicks) middle click(s)")
            return
        }
        guard grabClicks < Self.grabClickLimit else {
            pointerGrab = .notLocked
            logger.warning("[WineHost] The game didn't take the pointer after \(grabClicks) middle clicks")
            return
        }
        grabClicks += 1
        // In the window, where the release has to be: the pointer if it's
        // there, else the middle.
        let frame = window.driverFrame
        let pointer = reportedPoint(window.programPoint(forScreenPoint: pointerLocation))
        let inside = WineHostGeometry.contains(frame, pointer)
        let point: (x: Double, y: Double) = inside ? pointer : (frame.x + floor(frame.width / 2), frame.y + floor(frame.height / 2))
        for pressed in [true, false] {
            var event = wmh_event()
            event.type = UInt32(WMH_EV_MOUSE_BUTTON)
            event.window = window.id
            event.time = eventTimeNow
            event.button = 2
            event.pressed = pressed ? 1 : 0
            event.x = point.x
            event.y = point.y
            window.connection.event(event)
        }
        logger.notice("[WineHost] Middle click \(grabClicks) so the game takes the pointer")
        grabTimer = Timer.scheduledTimer(withTimeInterval: Self.grabCheckSeconds, repeats: false) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.grabClick(window)
            }
        }
    }

    /// The program let the pointer go (the app went inactive): stop clicking.
    private func stopGrab() {
        grabTimer?.invalidate()
        grabTimer = nil
        if pointerGrab != .off { pointerGrab = .waiting }
    }

    /// The program's clip or cursor changed: a grab under way may be done.
    private func pointerHoldChanged() {
        guard pointerGrab == .waiting, grabClicks > 0, grabTimer != nil, programHoldsPointer,
              let window = NSApp.keyWindow as? WineProgramWindow else { return }
        grabTimer?.invalidate()
        grabClick(window)
    }

    /// Where the program is told the pointer is: inside the rect it confined
    /// it to.
    func reportedPoint(_ screen: NSPoint) -> (x: Double, y: Double) {
        reportedPoint(WineHostGeometry.protocolPoint(screen, primaryHeight: primaryHeight))
    }

    /// The same for a point already in the protocol's space.
    func reportedPoint(_ point: (x: Double, y: Double)) -> (x: Double, y: Double) {
        clip.map { WineHostGeometry.clamp(point, to: $0) } ?? point
    }

    /// Tells the window's program where the pointer is now.
    func sendPointer(to window: WineProgramWindow) {
        let point = reportedPoint(window.programPoint(forScreenPoint: pointerLocation))
        var event = wmh_event()
        event.type = UInt32(WMH_EV_MOUSE_MOVED_ABSOLUTE)
        event.window = window.id
        event.time = eventTimeNow
        event.x = point.x
        event.y = point.y
        window.connection.event(event)
    }

    // MARK: - The pointer: where it's held and which cursor shows (PointerPolicy)

    private func setClip(_ rect: wmh_rect?) {
        clip = rect
        decidePointer()
    }

    /// Mouse moves, which decide again. The app's own: it gets them over the
    /// menu bar and the Dock too while it's active.
    private func watchPointer() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        moveMonitor = NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] event in
            let tablet = event.subtype == .tabletPoint
            MainActor.assumeIsolated {
                self?.tabletMoves = tablet
                self?.decidePointer()
            }
            return event
        }
    }

    /// The pointer's place and what's under it, given to the rules, and
    /// what they decide carried out. Called on every move and every change
    /// that could alter the answer.
    func decidePointer(cursorAgain: Bool = false) {
        let (pointerWindow, keyStandIn) = windowForPointer()
        guard let window = pointerWindow, let screen = window.screen else {
            apply(PointerPolicy.Decision(hold: nil, cursor: .leave), in: nil, cursorAgain: cursorAgain)
            return
        }
        let location = pointerLocation
        // The program's clip, kept to its picture where the launch names
        // one: Phantom of Venice, back from being switched away from, clips
        // the pointer to the whole screen, bars and all.
        let clip = clipOnScreen(of: window), named = pictureOnScreen(of: window)
        var held = clip ?? named
        if let clip, let named, clip.intersects(named) { held = clip.intersection(named) }
        let picture = held ?? window.contentRect(forFrameRect: window.frame)
        let fullScreen = isFullScreen(window, on: screen)
        var under: PointerPolicy.Under
        if fullScreen, location.y >= window.frame.maxY - 1 {
            // The window's top edge, fullscreen, is the way to the menu bar:
            // on a notched display a Space's window ends below the notch,
            // where the menu bar is, and the window's confinement can't
            // reach past its own frame, so the pointer goes free here.
            under = .edge
        } else if fullScreen, location.y <= window.frame.minY + 1 {
            // And its bottom edge the way to the Dock, which shows only for
            // a pointer pushed against the screen's bottom; the Dock keeps a
            // window there to show itself from, shown or not.
            under = .edge
        } else if NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) != window.windowNumber {
            under = .other
        } else if !fullScreen, !window.contentRect(forFrameRect: window.frame).contains(location) {
            // A window's title bar is the window's, not the program's: the
            // arrow. Back down onto it from above, Iji's hid the cursor.
            under = .other
        } else {
            under = picture.contains(location) ? .picture : .window
        }
        // The menu bar and title bar shown in a Space stay a while after the
        // pointer leaves them, below them: it's held again once they've gone.
        if fullScreen, under != .other, barsShown(over: window, on: screen) { under = .other }
        let input = PointerPolicy.Input(
            active: NSApp.isActive && (window.isKeyWindow || keyStandIn), mode: fullScreen ? .fullScreen : .window,
            clip: held, screen: screen.frame, under: under)
        let decision = pointerPolicy.decide(input)
        lastPointerInput = input
        var reason = ""
        if !input.active {
            let key = NSApp.keyWindow.map { "\(type(of: $0)) \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "none"
            reason = "app active \(NSApp.isActive), key window \(key), decided for \(Int(window.frame.width))x\(Int(window.frame.height))"
        }
        if reason != lastInactiveReason {
            lastInactiveReason = reason
            if !reason.isEmpty { logger.debug("[WineHost] pointer decided as inactive: \(reason)") }
        }
        apply(decision, in: window, cursorAgain: cursorAgain)
    }

    /// Whether a Space's menu bar and title bar are showing over `window`:
    /// AppKit's window holding the title bar in a Space, which slides down
    /// onto the screen below the menu bar as both show and back above it as
    /// both hide. The pointer is left free while they show, as they stay a
    /// while after it leaves them.
    private func barsShown(over window: NSWindow, on screen: NSScreen) -> Bool {
        let bar = NSApp.windows.first { other in
            other !== window && other.isVisible && other.screen == screen && other.frame.height < screen.frame.height / 4 &&
                NSStringFromClass(type(of: other)).contains("FullScreen")
        }
        let shown = bar.map { $0.frame.maxY <= screen.frame.maxY + 0.5 && $0.frame.minY < screen.frame.maxY } ?? false
        if shown != lastBarsShown {
            lastBarsShown = shown
            let frame = bar.map { "\(NSStringFromClass(type(of: $0))) at \(Int($0.frame.minY))–\(Int($0.frame.maxY))" } ?? "none"
            logger.debug("[WineHost] menu bar and title bar \(shown ? "shown" : "hidden") (\(frame))")
        }
        return shown
    }

    private var lastBarsShown = false

    /// The window the program is giving key just now
    /// (`WineProgramWindow.focusForProgram`), as Wine's driver's
    /// `causing_becomeKeyWindow`: the key changes it causes aren't told back.
    var causingKeyWindow: WineProgramWindow?

    /// Warps are being turned down (`warpsCarriedOut`), logged once a run.
    private var ignoringWarps = false

    /// Whether the last move came from a drawing tablet, which puts the
    /// pointer under its pen: a warp can't hold it, the next move undoing
    /// it, and nor can the window's confinement.
    private var tabletMoves = false

    /// Whether a program's warp of the pointer is carried out, as last
    /// decided: while the pointer is held to the picture, or, from a program
    /// that confines it nowhere, while it's over the program's window. Not
    /// while it's free: cnc-ddraw warps the pointer to its game's cursor
    /// on nearly every move, which stops short of the picture's right and
    /// bottom edges, so the pointer was put back into Old Clock's window
    /// whenever it left by those edges, and back onto its picture from the
    /// menu bar. Nor while a drawing tablet moves it (`tabletMoves`): the
    /// pointer flickered between the warp and the pen.
    private var warpsCarriedOut: Bool {
        guard let input = lastPointerInput, input.active, !tabletMoves else { return false }
        if pointerHold != nil { return true }
        return input.mode == .window && clip == nil && input.under != .other
    }

    /// The window the pointer is decided for: the key window, unless it's
    /// one too small to show anything, when the window standing in for it
    /// (`shownWindow(standingInFor:)`) is decided for as if it were key
    /// (`keyStandIn`). GameMaker's hidden 1×1 owner window, which Iji's
    /// runner focuses again and again, was key most of the time Iji was
    /// fullscreen: the pointer was let go and held ten times a second, the
    /// arrow flickering over the picture.
    private func windowForPointer() -> (window: WineProgramWindow?, keyStandIn: Bool) {
        guard let key = NSApp.keyWindow as? WineProgramWindow else { return (heldWindow, false) }
        return shownWindow(standingInFor: key).map { ($0, true) } ?? (key, false)
    }

    /// For a key window too small to show anything, the window the person
    /// sees, which stands in for it: the program's biggest one shown. Nil
    /// for any other window.
    func shownWindow(standingInFor window: WineProgramWindow) -> WineProgramWindow? {
        guard window.frame.width < 8, window.frame.height < 8 else { return nil }
        // In steps with their types, which Xcode 26's compiler can't infer in time as one expression.
        let windows: [WineProgramWindow] = programs.values.flatMap { $0.windows.values }
        let shown = windows.filter { (other: WineProgramWindow) -> Bool in
            other !== window && other.isVisible && !other.isMiniaturized && other.frame.width >= 8 && other.frame.height >= 8
        }
        func area(_ shownWindow: WineProgramWindow) -> CGFloat { shownWindow.frame.width * shownWindow.frame.height }
        return shown.max { area($0) < area($1) }
    }

    /// The program's picture in screen points (Cocoa's), for a window that
    /// covers the screen as the program placed it and is shown fullscreen,
    /// whose launch names the picture: held to as the program's clip would
    /// be, for a game that confines the pointer nowhere itself.
    private func pictureOnScreen(of window: WineProgramWindow) -> CGRect? {
        guard !window.scaledWindow, coversScreenAsPlaced(window), let rect = picture(of: window) else { return nil }
        let topLeft = window.screenPoint(forProgramPoint: (rect.x, rect.y))
        let bottomRight = window.screenPoint(forProgramPoint: (rect.x + rect.width, rect.y + rect.height))
        return CGRect(x: topLeft.x, y: bottomRight.y, width: bottomRight.x - topLeft.x, height: topLeft.y - bottomRight.y)
    }

    /// The part of a window the program draws its picture in, in the
    /// protocol's space: its clip where it's inside the window (cnc-ddraw
    /// clips to the picture it centres in its fullscreen window), kept to
    /// the picture the launch names; nil for the whole window.
    func picturePart(of window: WineProgramWindow) -> wmh_rect? {
        let frame = window.driverFrame
        var part = coversScreenAsPlaced(window) ? picture(of: window) : nil
        if let clip, clipOwner == window.connection.port,
           clip.x >= frame.x, clip.y >= frame.y, clip.x + clip.width <= frame.x + frame.width, clip.y + clip.height <= frame.y + frame.height {
            let rect = CGRect(x: clip.x, y: clip.y, width: clip.width, height: clip.height)
            let kept = part.map { rect.intersection(CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)) } ?? rect
            if !kept.isEmpty { part = wmh_rect(x: kept.minX, y: kept.minY, width: kept.width, height: kept.height) }
        }
        guard let part, part.width < frame.width || part.height < frame.height else { return nil }
        return part
    }

    /// The program's clip in screen points (Cocoa's), through the scaling in
    /// a scaled fullscreen.
    private func clipOnScreen(of window: WineProgramWindow) -> CGRect? {
        guard let clip else { return nil }
        let topLeft = window.screenPoint(forProgramPoint: (clip.x, clip.y))
        let bottomRight = window.screenPoint(forProgramPoint: (clip.x + clip.width, clip.y + clip.height))
        return CGRect(x: topLeft.x, y: bottomRight.y, width: bottomRight.x - topLeft.x, height: topLeft.y - bottomRight.y)
    }

    /// Holds the pointer where `decision` says, by the window's mouse
    /// confinement, as Wine's driver holds it (macOS keeps it inside; a
    /// move back inwards moves at once); and shows its cursor.
    /// `cursorAgain`: set the cursor even if it's the one shown already,
    /// as AppKit may have set its own meanwhile.
    private func apply(_ decision: PointerPolicy.Decision, in window: WineProgramWindow?, cursorAgain: Bool = false) {
        if decision.hold != pointerHold || (decision.hold != nil && window !== heldWindow) {
            if let heldWindow { Self.setMouseConfinement(.zero, of: heldWindow) }
            heldWindow = nil
            if let hold = decision.hold, let window {
                let inWindow = window.convertFromScreen(hold.intersection(window.frame))
                if Self.setMouseConfinement(inWindow, of: window) { heldWindow = window }
                // For the pointer checks: set against the window's final frame.
                let f = window.frame
                let rect = "\(Int(inWindow.minX)),\(Int(inWindow.minY)) \(Int(inWindow.width))x\(Int(inWindow.height))"
                let at = "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
                let state = "in Space \(window.styleMask.contains(.fullScreen)), changing \(window.changingSpace)"
                logger.debug("[WineHost] confinement set: \(rect) in window \(window.id) at \(at), \(state)")
            }
            pointerHold = decision.hold
            logger.debug("[WineHost] pointer \(decision.hold.map { "held to x \(Int($0.minX))–\(Int($0.maxX))" } ?? "free")")
        }
        let changed = decision.cursor != shownCursor
        guard changed || cursorAgain else { return }
        shownCursor = decision.cursor
        switch decision.cursor {
        case .program: (cursor ?? .arrow).set()
        case .arrow: NSCursor.arrow.set()
        case .leave: break
        }
        if changed { logger.debug("[WineHost] cursor shown: \(decision.cursor)") }
    }

    /// `-[NSWindow setMouseConfinementRect:]`, which AppKit has but doesn't
    /// declare (Wine's WineConfinementClipCursorHandler uses it): the pointer
    /// kept inside the rect, in the window's coordinates, while the app is
    /// active and the window key; `.zero` lets it go. False if it's missing.
    @discardableResult
    private static func setMouseConfinement(_ rect: NSRect, of window: NSWindow) -> Bool {
        let selector = NSSelectorFromString("setMouseConfinementRect:")
        guard window.responds(to: selector) else {
            logger.warning("[WineHost] This macOS has no window mouse confinement: the pointer isn't held")
            return false
        }
        typealias Setter = @convention(c) (AnyObject, Selector, NSRect) -> Void
        unsafeBitCast(window.method(for: selector), to: Setter.self)(window, selector, rect)
        return true
    }

    /// The program's cursor, shown now if it's the one the rules show.
    func showCursor() {
        if shownCursor == .program { (cursor ?? .arrow).set() }
    }

    /// The view's cursor update (the pointer came over the window): the
    /// rules say which cursor, which AppKit's own choice mustn't undo.
    func pointerEnteredProgramView() {
        decidePointer(cursorAgain: true)
    }

    /// The pointer's state as the rules last saw it, for puppet control
    /// and the tests: `held=1 hold=x,y,w,h under=picture mode=fullScreen
    /// cursor=program system=hidden`.
    public func pointerReport() -> String {
        let hold = pointerHold.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width)),\(Int($0.height))" } ?? "none"
        let input = lastPointerInput
        let system: String = {
            guard let current = NSCursor.currentSystem else { return "unknown" }
            if current.image.size.width <= 1 { return "hidden" }
            return current.image.tiffRepresentation == NSCursor.arrow.image.tiffRepresentation ? "arrow" : "other"
        }()
        let location = pointerLocation
        return "held=\(pointerPolicy.held ? 1 : 0) hold=\(hold) under=\(input.map { "\($0.under)" } ?? "none")"
            + " mode=\(input.map { "\($0.mode)" } ?? "none") active=\(input?.active == true ? 1 : 0)"
            + " cursor=\(shownCursor.map { "\($0)" } ?? "none") system=\(system) at=\(Int(location.x)),\(Int(location.y))"
    }

    /// In a Space, or covering its screen without a title bar.
    private func isFullScreen(_ window: WineProgramWindow, on screen: NSScreen) -> Bool {
        window.styleMask.contains(.fullScreen)
            || ((!window.styleMask.contains(.titled) || window.titledForSpace) && window.frame.contains(screen.frame))
    }

    private static let hiddenCursor = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)

    /// A system cursor by NSCursor's class method's name ("IBeamCursor").
    private static func systemCursor(named name: String) -> NSCursor? {
        let selector = NSSelectorFromString(name)
        guard NSCursor.responds(to: selector), let cursor = NSCursor.perform(selector)?.takeUnretainedValue() as? NSCursor else {
            logger.notice("[WineHost] No system cursor \(name): the arrow instead")
            return nil
        }
        return cursor
    }

    /// A cursor from a BGRA premultiplied IOSurface, top row first, one
    /// point per pixel.
    private static func imageCursor(_ surface: IOSurfaceRef, width: Int, height: Int, hotSpot: NSPoint) -> NSCursor? {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: IOSurfaceGetBaseAddress(surface), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: IOSurfaceGetBytesPerRow(surface), space: space, bitmapInfo: info.rawValue),
              let image = context.makeImage() else { return nil }
        return NSCursor(image: NSImage(cgImage: image, size: NSSize(width: width, height: height)), hotSpot: hotSpot)
    }

    // MARK: - Drag and drop onto a window

    /// One step of a drag over `window`, passed to its program, and its
    /// answer, waited for up to `wait` seconds as the plain driver waits
    /// (nil: none came, taken as refused). The driver reads what's dragged
    /// itself, from the drag pasteboard named on entering.
    func drag(_ type: UInt32, over window: WineProgramWindow, at point: NSPoint?, operations: NSDragOperation,
              pasteboard: String?, wait: TimeInterval) -> wmh_drag_done? {
        dragSerial &+= 1
        if dragSerial == 0 { dragSerial = 1 }
        let serial = dragSerial
        var drag = wmh_drag()
        drag.type = type
        drag.window = window.id
        if let point, let height = window.contentView?.bounds.height {
            drag.x = point.x
            drag.y = height - point.y
        }
        drag.ops = UInt32(truncatingIfNeeded: operations.rawValue)
        if let pasteboard {
            withUnsafeMutableBytes(of: &drag.pasteboard) { raw in
                for (index, byte) in pasteboard.utf8.prefix(raw.count - 1).enumerated() { raw[index] = byte }
            }
        }
        guard window.connection.send(UInt32(WMH_KIND_DRAG), serial: serial, drag) else { return nil }
        // The answer comes through the main queue, which a drag holds up:
        // run the loop until it's here.
        let deadline = Date().addingTimeInterval(wait)
        while dragAnswers[serial] == nil, Date() < deadline {
            RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.01)))
        }
        let answer = dragAnswers.removeValue(forKey: serial)
        logger.debug("[WineHost] Drag \(type) over window \(window.id): \(answer.map { $0.accepted != 0 ? "accepted, ops \($0.ops)" : "refused" } ?? "no answer")")
        return answer
    }

    // MARK: - Live resize

    /// How long a live resize step waits for the program's answer, as the
    /// plain driver waits for its own query.
    static let resizeSizeWait: TimeInterval = 0.1

    /// The content frame the program wants for one step of the person's
    /// live resize of `window` (WM_SIZING, through the driver's
    /// QUERY_RESIZE_SIZE), dragged by `edge` (WMSZ_*), in the protocol's
    /// space; nil when it doesn't answer in time, or its driver never does.
    /// cnc-ddraw keeps its window at least its game's size only there.
        func askResizeSize(_ window: WineProgramWindow, proposed: wmh_rect, edge: UInt32) -> wmh_rect? {
        let port = window.connection.port
        guard !resizeSizeUnanswered.contains(port) else { return nil }
        resizeSizeSerial &+= 1
        if resizeSizeSerial == 0 { resizeSizeSerial = 1 }
        var event = wmh_event()
        event.type = UInt32(WMH_EV_QUERY_RESIZE_SIZE)
        event.window = window.id
        event.time = eventTimeNow
        event.frame = proposed
        event.flags = edge
        let kind = UInt32(WMH_KIND_RESIZE_SIZE_REPLY), pid = window.connection.pid
        WineHostAnswers.forget(kind: kind, from: pid)
        guard window.connection.send(UInt32(WMH_KIND_EVENT), serial: resizeSizeSerial, event) else { return nil }
        // The answer can't come through the main queue: AppKit calls
        // windowWillResize inside it, and it delivers nothing till that
        // returns. Taken as the receive thread keeps it.
        let deadline = Date().addingTimeInterval(Self.resizeSizeWait)
        var answer: wmh_rect?
        while answer == nil, Date() < deadline {
            if let reply = WineHostAnswers.take(kind: kind, from: pid)?.read(wmh_resize_size_reply.self), reply.serial == resizeSizeSerial {
                answer = reply.frame
            } else {
                usleep(1000)
            }
        }
        guard let answer else {
            resizeSizeUnanswered.insert(port)
            logger.debug("[WineHost] \(window.connection.exeName) didn't answer a live resize's size: not asked again")
            return nil
        }
        return answer
    }

    // MARK: - Input methods

    private func keyboardChanged(_ connection: WineHostConnection) {
        var event = wmh_event()
        event.type = UInt32(WMH_EV_KEYBOARD_CHANGED)
        event.time = eventTimeNow
        connection.event(event)
    }

    /// A key press the driver hands to the input method: given to the key
    /// window's text input context as a key-down made from a CGEvent (input
    /// methods ignore made-up NSEvents), and what the input method did with
    /// it sent back.
    private func imeKey(_ message: WineHostMessage, _ connection: WineHostConnection) {
        guard let key = message.read(wmh_ime_key.self), let window = NSApp.keyWindow as? WineProgramWindow,
              let view = window.contentView as? WineProgramView, let context = view.inputContext,
              let cgEvent = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key.keycode), keyDown: true) else {
            logger.debug("[WineHost] ime_key with no program window's input context to take it (key window \(String(describing: NSApp.keyWindow)))")
            connection.reply(to: message.serial, wmh_reply_ime_key())
            return
        }
        cgEvent.flags = CGEventFlags(rawValue: UInt64(key.modifiers))
        cgEvent.setIntegerValueField(.keyboardEventAutorepeat, value: key.repeat != 0 ? 1 : 0)
        guard let event = NSEvent(cgEvent: cgEvent) else {
            connection.reply(to: message.serial, wmh_reply_ime_key())
            return
        }
        view.imeTexts = []
        view.imeCommanded = false
        let handled = context.handleEvent(event)
        let described = view.imeTexts.map { "\($0.complete ? "commit" : "mark") \($0.text)" }
        logger.debug("[WineHost] ime_key \(key.keycode) (\(event.characters ?? "")): handled \(handled), commanded \(view.imeCommanded), texts \(described)")
        var reply = wmh_reply_ime_key()
        reply.handled = handled && !view.imeCommanded ? 1 : 0
        reply.window = window.id
        let texts = view.imeTexts.prefix(Int(WMH_IME_TEXTS_MAX))
        reply.count = UInt32(texts.count)
        withUnsafeMutableBytes(of: &reply.texts) { raw in
            let slots = raw.bindMemory(to: wmh_ime_text.self)
            for (index, text) in texts.enumerated() {
                var slot = wmh_ime_text()
                slot.complete = text.complete ? 1 : 0
                slot.cursor_begin = UInt32(text.selection.location)
                slot.cursor_end = UInt32(text.selection.location + text.selection.length)
                let units = Array(text.text.utf16.prefix(Int(WMH_IME_TEXT_MAX)))
                slot.length = UInt32(units.count)
                _ = withUnsafeMutableBytes(of: &slot.text) { $0.bindMemory(to: UInt16.self).update(fromContentsOf: units) }
                slots[index] = slot
            }
        }
        connection.reply(to: message.serial, reply)
    }

    // MARK: - Quitting

    private func quitReply(_ message: WineHostMessage, _ program: Program) {
        guard let reply = message.read(wmh_quit_reply.self) else { return }
        answered(program.connection.port, refused: reply.quitting == 0)
    }

    private func answered(_ port: mach_port_t, refused: Bool) {
        guard var answers = quitAnswers, answers.waiting.remove(port) != nil else { return }
        answers.refused = answers.refused || refused
        quitAnswers = answers
        guard answers.waiting.isEmpty else { return }
        quitAnswers = nil
        onQuitAnswered(!answers.refused)
    }
}
