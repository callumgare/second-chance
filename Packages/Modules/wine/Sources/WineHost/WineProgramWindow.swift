//
//  WineProgramWindow.swift
//  WineHost
//
//  One of a Wine program's windows, owned by the host: what the program
//  drew, as layers, and the person's input and the window's own changes
//  sent back as the driver's events.

import AppKit
import QuartzCore
import WineHostWire
import Logging
import WineKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WineHost.Windows")

/// A program's window. The program places it, so AppKit never does
/// (`constrainFrameRect`), and a frame the driver set is never sent back.
final class WineProgramWindow: NSWindow, NSWindowDelegate {
    let id: wmh_window_id
    unowned let host: WineWindowHost
    let connection: WineHostConnection
    /// The content frame the driver last set, in the protocol's space.
    var driverFrame: wmh_rect
    var features: UInt32
    /// The window that owns it (0: none), the driver's; followed while both
    /// are shown (`WineWindowHost.followOwner`).
    var ownerID: wmh_window_id = 0 {
        didSet { updateFullScreenOffer() }
    }
    /// `WMH_WS_*`, as the driver last said.
    var state: UInt32 = 0 {
        didSet { updateFullScreenOffer() }
    }
    /// The GDI surface shown, and its layer below any views.
    var shownSurface: wmh_surface_id = 0
    let surfaceLayer = CALayer()
    /// What the program drew (its surface and views), as the program sees
    /// its window: the window's content, or, in a scaled fullscreen, the
    /// program's window scaled to fit the screen, black around it.
    let pictureLayer = CALayer()
    /// The player put a window the program doesn't let resize into a
    /// fullscreen Space: the program keeps its size (`driverFrame`), and the
    /// host scales its picture and its pointer.
    private(set) var scaledFullScreen = false
    /// The person took a window that covers the screen, of a program whose
    /// picture the launch names (`WineWindowHost.programPicture`), out of
    /// its Space: it's shown as a titled window of the picture's shape, its
    /// picture scaled into it, while the program still covers the screen
    /// (`driverFrame`), never told otherwise.
    private(set) var scaledWindow = false
    /// Leaving the Space into `scaledWindow`, decided as the move starts.
    private var leavingToScaledWindow = false
    /// Set while the host itself minimises or restores the window, so the
    /// notification isn't taken for the person's doing.
    private var minimizingForProgram = false
    private var restoringForProgram = false
    /// Set while the program itself gives the window focus, which it may
    /// even when the window stays out of the foreground otherwise.
    private var focusingForProgram = false
    /// The frame to go back to when leaving fullscreen in a Space.
    private var frameBeforeFullScreen: wmh_rect?
    /// In a fullscreen Space, the move there finished.
    private(set) var settledInSpace = false
    /// Taking the driver's frame (`setDriverFrame`): not one to send back.
    private var applyingDriverFrame = false
    /// Moving into or out of a fullscreen Space, whose animation AppKit
    /// runs as a live resize that isn't the person's.
    private var changingSpace = false
    /// A live resize the program was told of (WM_ENTERSIZEMOVE), so its end
    /// is told too.
    private var resizeTold = false
    /// When the driver last moved or resized it.
    private(set) var frameChangedAt = Date()
    /// The game asked for fullscreen and this is the window it went into a
    /// Space with: offered one whatever its style or state (a Director
    /// projector's maximised stage, a Direct3D game's borderless window).
    var inSpaceForGame = false {
        didSet { updateFullScreenOffer() }
    }

    init(id: wmh_window_id, create: wmh_window_create, host: WineWindowHost, connection: WineHostConnection) {
        self.id = id
        self.host = host
        self.connection = connection
        driverFrame = create.frame
        features = create.features
        let content = WineHostGeometry.cocoaRect(create.frame, primaryHeight: host.primaryHeight)
        super.init(contentRect: content, styleMask: WineHostGeometry.styleMask(features: create.features), backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        delegate = self
        acceptsMouseMovedEvents = true
        let view = WineProgramView(frame: NSRect(origin: .zero, size: content.size))
        view.owner = self
        contentView = view
        // The first responder, as Wine's own content view is: keys reach it,
        // and it's the current text input context, which an input method
        // that commits after a key (from its candidate list) delivers to.
        initialFirstResponder = view
        makeFirstResponder(view)
        let layer = view.layer ?? CALayer()
        layer.masksToBounds = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        surfaceLayer.contentsGravity = .resize
        surfaceLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        pictureLayer.masksToBounds = true
        pictureLayer.anchorPoint = .zero
        pictureLayer.actions = ["bounds": NSNull(), "position": NSNull(), "transform": NSNull()]
        pictureLayer.frame = layer.bounds
        layer.addSublayer(pictureLayer)
        pictureLayer.insertSublayer(surfaceLayer, at: 0)
        state = create.state
        keepPictureShape()
    }

    /// As Wine's own windows: a disabled one, or one the program keeps out
    /// of the foreground (a menu, a tooltip, a game's hidden owner window),
    /// takes neither key nor main unless the program itself focuses it,
    /// which would tell the program its window lost focus. Main as well as
    /// key: an owner left free to become main is brought in front of the
    /// window it owns, which then takes focus back, without end.
    override var canBecomeKey: Bool {
        focusingForProgram || state & (WMH_WS_DISABLED | WMH_WS_NO_FOREGROUND) == 0
    }
    override var canBecomeMain: Bool { canBecomeKey }

    /// Key (and in front, unless the program placed it) as the program asks, which a window out of the
    /// foreground may be, as Wine's driver lets it.
    func focusForProgram(orderingFront: Bool = true) {
        focusingForProgram = true
        if orderingFront { makeKeyAndOrderFront(nil) } else { makeKey() }
        focusingForProgram = false
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The person's ⌃⌘F (or the View menu's) acts on the key window: from
    /// one too small to show anything, on the window standing in for it.
    /// Iji's runner keeps its 1×1 owner window key much of the time, and
    /// the keys then took nothing in or out of its Space.
    override func toggleFullScreen(_ sender: Any?) {
        if let shown = host.shownWindow(standingInFor: self) {
            shown.toggleFullScreen(sender)
            return
        }
        super.toggleFullScreen(sender)
    }

    /// And its menu item is enabled there, which AppKit turns down for a
    /// window it offers no Space.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(toggleFullScreen(_:)), let shown = host.shownWindow(standingInFor: self) {
            return shown.validateUserInterfaceItem(item)
        }
        return super.validateUserInterfaceItem(item)
    }

    /// The content area in the protocol's space.
    var protocolContentFrame: wmh_rect {
        WineHostGeometry.protocolRect(contentRect(forFrameRect: frame), primaryHeight: host.primaryHeight)
    }

    /// Moves the window where the driver says, remembering it so the move
    /// isn't sent back. Nothing that happens to the frame meanwhile is sent
    /// back either: hiding the menu bar and the Dock for a window that has
    /// just grown to cover the screen (`updatePresentation`) put it back at
    /// its old origin. White Wolf from Big Fish, whose window grows from
    /// 800x600 as its mode is emulated, was sent back 840 points up, so it
    /// covered nothing and never went into its Space. So the frame is set
    /// again if it didn't stay.
    func setDriverFrame(_ rect: wmh_rect) {
        driverFrame = rect
        frameChangedAt = Date()
        if scaledWindow {
            // Shown in a window of the person's, the program's own frame is
            // only the picture's source, until it stops covering the screen.
            guard !host.coversScreenAsPlaced(self) else {
                layoutPicture()
                host.windowLayoutChanged(self)
                return
            }
            leaveScaledWindow()
        }
        let wanted = frameRect(forContentRect: WineHostGeometry.cocoaRect(rect, primaryHeight: host.primaryHeight))
        applyingDriverFrame = true
        defer { applyingDriverFrame = false }
        setFrame(wanted, display: false)
        keepPictureShape()
        host.windowLayoutChanged(self)
        guard frame != wanted, !styleMask.contains(.fullScreen) else { return }
        logger.debug("[WineHost] \(connection.exeName) window \(id) moved to \(frame) as it was laid out: put back where the driver says")
        setFrame(wanted, display: false)
        host.windowLayoutChanged(self)
    }

    /// While the host keeps pictures' shape (`WineWindowHost.keepsPictureShape`),
    /// a window the person can resize keeps the shape the program last gave
    /// it. `again` after a change of style, which forgets it.
    func keepPictureShape(again: Bool = false) {
        guard host.keepsPictureShape, styleMask.contains(.resizable), !styleMask.contains(.fullScreen),
              driverFrame.width > 0, driverFrame.height > 0 else { return }
        let size = NSSize(width: driverFrame.width, height: driverFrame.height)
        guard again || !WineHostGeometry.sameShape(contentAspectRatio, size) else { return }
        contentAspectRatio = size
        logger.debug("[WineHost] \(connection.exeName) window \(id) keeps the shape \(Int(size.width))x\(Int(size.height))")
    }

    func setFeatures(_ flags: UInt32) {
        features = flags
        guard !scaledWindow else { return }   // its style is the host's until it leaves
        let style = WineHostGeometry.styleMask(features: flags)
        guard styleMask.subtracting(.fullScreen) != style else { return }
        // A title bar comes and goes outside the content, which stays put.
        let content = contentRect(forFrameRect: frame)
        styleMask = styleMask.contains(.fullScreen) ? style.union(.fullScreen) : style
        setFrame(frameRect(forContentRect: content), display: false)
        keepPictureShape(again: true)
        updateFullScreenOffer()
    }

    // MARK: - Events to the driver

    func event(_ type: Int, frame: wmh_rect? = nil, flags: UInt32 = 0) {
        var event = wmh_event()
        event.type = UInt32(type)
        event.window = id
        event.time = ProcessInfo.processInfo.systemUptime
        if let frame { event.frame = frame }
        event.flags = flags
        connection.event(event)
    }

    /// The window's frame, when the person or the host moved it (never an
    /// echo of the driver's own).
    private func frameChanged(flags: UInt32 = 0) {
        guard !applyingDriverFrame else { return }
        let frame = protocolContentFrame
        guard !WineHostGeometry.same(frame, driverFrame) || flags != 0 else { return }
        driverFrame = frame
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame, flags: flags)
        host.windowLayoutChanged(self)
    }

    func windowDidMove(_ notification: Notification) {
        // Nor a scaled fullscreen's way out: AppKit puts back the frame the
        // window had before, which, back from a scaled window, is that
        // window's, and Phantom of Venice, told it, drew in it.
        guard !styleMask.contains(.fullScreen), !scaledFullScreen, !scaledWindow, !leavingToScaledWindow else { return }
        frameChanged()
    }

    func windowDidResize(_ notification: Notification) {
        layoutPicture()
        guard !styleMask.contains(.fullScreen), !scaledFullScreen, !scaledWindow, !leavingToScaledWindow else { return }
        // In a resize only when the program was told of one: the way out
        // of a Space is a live resize too, and Old Clock's cnc-ddraw, given
        // its window's size back only as part of a resize that never ended,
        // went on drawing for the whole screen in a small window.
        frameChanged(flags: inLiveResize && resizeTold ? WMH_FRAME_IN_RESIZE : 0)
    }

    /// The part of the program's window shown scaled into the content: all
    /// of it in a scaled fullscreen, its picture in a scaled window; nil
    /// when the content is the program's window as it is.
    var scaledSource: wmh_rect? {
        if scaledWindow { return host.pictureRect(in: driverFrame) }
        return scaledFullScreen ? driverFrame : nil
    }

    /// The picture's place: the whole content, or, scaled, the part of the
    /// program's window shown (`scaledSource`) fitted to the content and
    /// centred.
    func layoutPicture() {
        guard let content = contentView?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let source = scaledSource, source.width > 0, source.height > 0, driverFrame.width > 0, driverFrame.height > 0 {
            let scale = min(content.bounds.width / source.width, content.bounds.height / source.height)
            pictureLayer.setAffineTransform(.identity)
            pictureLayer.bounds = CGRect(x: 0, y: 0, width: driverFrame.width, height: driverFrame.height)
            // The source's bottom left in the layer (y up), placed so the
            // source is centred in the content.
            let sourceLeft = source.x - driverFrame.x
            let sourceBottom = driverFrame.height - (source.y - driverFrame.y) - source.height
            pictureLayer.position = CGPoint(x: (content.bounds.width - source.width * scale) / 2 - sourceLeft * scale,
                                            y: (content.bounds.height - source.height * scale) / 2 - sourceBottom * scale)
            pictureLayer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            // As Basilisk II's Mac in the wrapp's window (MacScreenWindow):
            // sharp at a whole multiple of the screen's pixels, smoothed between.
            let pixels = scale * backingScaleFactor
            pictureLayer.magnificationFilter = abs(pixels - pixels.rounded()) < 0.01 ? .nearest : .linear
        } else {
            pictureLayer.setAffineTransform(.identity)
            pictureLayer.frame = content.bounds
        }
        CATransaction.commit()
    }

    /// The point in the protocol's space the program is told of for a point
    /// in the window (Cocoa's, from an event): through the scaling, in a
    /// scaled fullscreen.
    func programPoint(forWindowPoint point: NSPoint) -> (x: Double, y: Double) {
        guard scaledSource != nil, let content = contentView else {
            return WineHostGeometry.protocolPoint(convertPoint(toScreen: point), primaryHeight: host.primaryHeight)
        }
        let inView = content.convert(point, from: nil)
        let scale = pictureLayer.affineTransform().a
        let origin = pictureLayer.position
        let x = (inView.x - origin.x) / max(scale, 0.01)
        let y = driverFrame.height - (inView.y - origin.y) / max(scale, 0.01)
        return (floor(driverFrame.x + min(max(x, 0), driverFrame.width - 1)), floor(driverFrame.y + min(max(y, 0), driverFrame.height - 1)))
    }

    /// The same for a point on the screen (Cocoa's).
    func programPoint(forScreenPoint point: NSPoint) -> (x: Double, y: Double) {
        programPoint(forWindowPoint: convertPoint(fromScreen: point))
    }

    /// The same for a point in the content (points, top-left origin), as
    /// puppet control gives it.
    func programPoint(forContentPoint point: CGPoint) -> (x: Double, y: Double) {
        guard scaledSource != nil, let content = contentView else {
            return ((driverFrame.x + Double(point.x)).rounded(.down), (driverFrame.y + Double(point.y)).rounded(.down))
        }
        return programPoint(forWindowPoint: content.convert(NSPoint(x: point.x, y: content.bounds.height - point.y), to: nil))
    }

    /// Where on the screen (Cocoa's) a point in the protocol's space shows:
    /// through the scaling, in a scaled fullscreen.
    func screenPoint(forProgramPoint point: (x: Double, y: Double)) -> NSPoint {
        guard scaledSource != nil, let content = contentView else {
            return NSPoint(x: point.x, y: host.primaryHeight - point.y)
        }
        let scale = pictureLayer.affineTransform().a
        let origin = pictureLayer.position
        let inView = NSPoint(x: origin.x + (point.x - driverFrame.x) * scale,
                             y: origin.y + (driverFrame.height - (point.y - driverFrame.y)) * scale)
        return convertPoint(toScreen: content.convert(inView, to: nil))
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        // Not the move into or out of a Space: Phantom of Venice, told it
        // was being resized as its window went into its Space, drew nothing
        // until the pointer moved.
        guard !changingSpace else { return }
        resizeTold = true
        // Resizing a maximised window restores it first, keeping the frame.
        if state & WMH_WS_MAXIMIZED != 0 {
            event(WMH_EV_WINDOW_RESTORE_REQUESTED, frame: protocolContentFrame, flags: 1)
        }
        // WM_ENTERSIZEMOVE; the driver answers with the limits (window_min_max).
        event(WMH_EV_QUERY_RESIZE_START)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard resizeTold else { return }
        resizeTold = false
        frameChanged()
        event(WMH_EV_WINDOW_RESIZE_ENDED)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        host.updatePresentation()
        // A program minimised while AppKit wouldn't minimise its window (in
        // a fullscreen Space; a fullscreen game minimises itself when it's
        // left) is still on screen: coming back to it restores it, as the
        // Dock would, or Wine turns its focus down and it takes no input.
        if state & WMH_WS_MINIMIZED != 0, !isMiniaturized { restoredByPerson() }
        event(WMH_EV_WINDOW_GOT_FOCUS)
        // The driver's GetCursorPos is the last point sent: tell it where the
        // pointer is before the program reads it or a first move's delta.
        host.sendPointer(to: self)
        host.grabPointerIfWanted()
        host.decidePointer()
    }

    func windowDidResignKey(_ notification: Notification) {
        host.updatePresentation()
        // Once whichever window takes key has it: decided now, the window
        // is still the app's key window but no longer key, so the pointer
        // went free each time Iji's runner focused its 1×1 owner window
        // and back, many times a second.
        DispatchQueue.main.async { [weak host] in
            MainActor.assumeIsolated { host?.decidePointer() }
        }
        (contentView as? WineProgramView)?.releaseHeld()
        event(WMH_EV_WINDOW_LOST_FOCUS)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // A window of the program's own (not a dialog over one) is the
        // app's to ask about first, when it asks to (`onCloseRequested`).
        let own = host.isProgramsOwn(self)
        logger.debug("[WineHost] \(connection.exeName) window \(id): close button, \(own ? "the program's own" : "a dialog")")
        if let ask = host.onCloseRequested, own {
            ask(self)
        } else {
            closeForPerson()
        }
        return false   // the program decides
    }

    /// The person's close, as the program is told it: WM_CLOSE.
    func closeForPerson() {
        event(WMH_EV_WINDOW_CLOSE_REQUESTED)
    }

    // MARK: - Minimise, maximise, fullscreen (the protocol's WMH_WS_* sequences)

    /// The person's minimise (button, Dock, ⌘M): asked of the program, which
    /// minimises it by its window_state.
    override func miniaturize(_ sender: Any?) {
        if minimizingForProgram {
            super.miniaturize(sender)
        } else {
            event(WMH_EV_WINDOW_MINIMIZE_REQUESTED)
        }
    }

    /// The person's zoom: asked of the program when it has a maximise
    /// button; restoring a maximised window likewise.
    override func zoom(_ sender: Any?) {
        guard features & WMH_WF_MAXIMIZE_BUTTON != 0 else { return }
        if state & WMH_WS_MAXIMIZED != 0 {
            event(WMH_EV_WINDOW_RESTORE_REQUESTED, frame: protocolContentFrame)
        } else {
            event(WMH_EV_WINDOW_MAXIMIZE_REQUESTED)
        }
    }

    /// The driver's window_state: minimise or restore as it says. A state
    /// without MINIMIZED_VALID says nothing about minimising.
    func setState(_ flags: UInt32) {
        let becameTopmost = flags & WMH_WS_FLOATING != 0 && state & WMH_WS_FLOATING == 0
        let topmostChanged = (flags ^ state) & WMH_WS_FLOATING != 0
        state = flags
        if topmostChanged { host.topmostChanged(self) }
        // Topmost (FLOATING) is among the program's own windows, which the
        // host keeps above its others (`keepTopmostInFront`): at the normal
        // level, so it never floats over every other app's windows. Only
        // when it becomes so: the same state again moves nothing.
        if becameTopmost { host.keepTopmostInFront() }
        guard flags & WMH_WS_MINIMIZED_VALID != 0 else { return }
        if flags & WMH_WS_MINIMIZED != 0, !isMiniaturized {
            minimizingForProgram = true
            super.miniaturize(nil)
            minimizingForProgram = false
        } else if flags & WMH_WS_MINIMIZED == 0, isMiniaturized {
            restoringForProgram = true
            deminiaturize(nil)
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        if restoringForProgram {
            restoringForProgram = false
        } else {
            restoredByPerson()   // from the Dock
        }
    }

    /// Tells the program the person restored its window.
    private func restoredByPerson() {
        event(WMH_EV_WINDOW_DID_UNMINIMIZE)
        // And the frame, even unchanged, as the plain driver sends it:
        // Wine restores the window's rect from the minimised one's,
        // which has no title bar or borders, and this puts it right. Scaled
        // to the screen, its frame is still the program's own.
        let frame = scaledFullScreen || scaledWindow ? driverFrame : protocolContentFrame
        driverFrame = frame
        let fullScreen = styleMask.contains(.fullScreen) && !scaledFullScreen
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame, flags: fullScreen ? WMH_FRAME_FULLSCREEN : 0)
    }

    /// Fullscreen in a Space is offered to a window with a title bar or one
    /// the program lets resize, that isn't maximised or disabled and has no
    /// owner: resizable, the program is given the screen's frame; not, its
    /// picture is scaled to it. A program that covers the screen itself just
    /// gets that frame. An owned window stays out, as Wine's driver keeps
    /// it: Iji's game window, owned by GameMaker's hidden 1×1 window, went
    /// into a Space that its owner, ordered front on the desktop again and
    /// again, kept switching away from.
    private func updateFullScreenOffer() {
        let offered = inSpaceForGame || scaledWindow || features & (WMH_WF_RESIZABLE | WMH_WF_TITLE_BAR) != 0
            && state & (WMH_WS_MAXIMIZED | WMH_WS_DISABLED) == 0 && ownerID == 0
        collectionBehavior = offered || styleMask.contains(.fullScreen) ? [.fullScreenPrimary] : [.fullScreenNone]
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        changingSpace = true
        // Back from a scaled window, the program still covers the screen.
        frameBeforeFullScreen = scaledWindow ? driverFrame : protocolContentFrame
        scaledWindow = false
        scaledFullScreen = features & WMH_WF_RESIZABLE == 0
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        changingSpace = false
        settledInSpace = true
        defer { host.grabPointerIfWanted() }
        layoutPicture()
        host.windowLayoutChanged(self)
        guard !scaledFullScreen else { return }
        let frame = protocolContentFrame
        driverFrame = frame
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame, flags: WMH_FRAME_FULLSCREEN)
        host.windowLayoutChanged(self)
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        changingSpace = true
        settledInSpace = false
        // The person's way out (the program asking for a window takes
        // `inSpaceForGame` away first) of a covering window whose picture
        // the launch names: into a window of the picture's shape.
        leavingToScaledWindow = inSpaceForGame && host.pictureRect(in: driverFrame) != nil && host.coversScreenAsPlaced(self)
        guard scaledFullScreen, let before = frameBeforeFullScreen else { return }
        // Back where the program put it, which it never stopped thinking.
        driverFrame = before
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        changingSpace = false
        if leavingToScaledWindow {
            leavingToScaledWindow = false
            enterScaledWindow()
            return
        }
        defer { keepPictureShape(again: true) }
        if scaledFullScreen {
            scaledFullScreen = false
            frameBeforeFullScreen = nil
            layoutPicture()
            host.windowLayoutChanged(self)
            return
        }
        let frame = frameBeforeFullScreen ?? protocolContentFrame
        frameBeforeFullScreen = nil
        driverFrame = protocolContentFrame
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame)
        host.windowLayoutChanged(self)
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        changingSpace = false
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        changingSpace = false
        leavingToScaledWindow = false
    }

    /// Out of its Space, a covering window shows its picture in a titled,
    /// resizable window of the picture's shape: the picture's size times the
    /// largest whole number that leaves it inside 90% of the screen's
    /// visible area (at least once), centred there. The program isn't told:
    /// it still covers the screen, as the plain driver's windows do when
    /// the person leaves the Space of a game that made itself fullscreen.
    private func enterScaledWindow() {
        guard let source = host.pictureRect(in: driverFrame), let picture = host.programPicture,
              let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        // The program told it isn't fullscreen any more, its frame kept.
        if !scaledFullScreen { event(WMH_EV_WINDOW_FRAME_CHANGED, frame: driverFrame) }
        scaledFullScreen = false
        frameBeforeFullScreen = nil
        scaledWindow = true
        styleMask = [.titled, .closable, .miniaturizable, .resizable]
        let times = max(1, min(floor(visible.width * 0.9 / picture.width), floor((visible.height * 0.9 - 28) / picture.height)))
        let size = NSSize(width: picture.width * times, height: picture.height * times)
        let content = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        setFrame(frameRect(forContentRect: content), display: false)
        contentAspectRatio = picture
        let shown = "\(Int(size.width))x\(Int(size.height))", drawn = "\(Int(source.width))x\(Int(source.height))"
        logger.notice("[WineHost] \(connection.exeName) window \(id) out of its Space into a window \(shown), its \(drawn) picture scaled into it")
        updateFullScreenOffer()
        layoutPicture()
        host.windowLayoutChanged(self)
    }

    /// The program stopped covering the screen: its window is its own again.
    private func leaveScaledWindow() {
        scaledWindow = false
        styleMask = WineHostGeometry.styleMask(features: features)
        logger.debug("[WineHost] \(connection.exeName) window \(id) no longer covers the screen: its own window again")
        updateFullScreenOffer()
        setFrame(frameRect(forContentRect: WineHostGeometry.cocoaRect(driverFrame, primaryHeight: host.primaryHeight)), display: false)
        layoutPicture()
    }
}

/// The window's content: the program's picture as layers, and its input.
/// Its text input client is only for an input method the driver drives
/// (`WineWindowHost.imeKey`): it keeps the marked text and edits nothing.
final class WineProgramView: NSView, NSTextInputClient {
    weak var owner: WineProgramWindow?
    private var heldKeys: Set<UInt16> = []
    private var heldButtons: Set<Int> = []
    /// The input method's composition, and its selection.
    private var marked = NSMutableAttributedString()
    private var markedSelection = NSRange(location: 0, length: 0)
    /// What the input method did with the key being handled, in order.
    var imeTexts: [(complete: Bool, text: String, selection: NSRange)] = []
    /// Whether it asked for a command instead (the key isn't its).
    var imeCommanded = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
        super.updateTrackingAreas()
    }

    override func cursorUpdate(with event: NSEvent) { owner?.host.pointerEnteredProgramView() }

    // MARK: - The mouse

    private func mouse(_ type: Int, _ event: NSEvent) -> wmh_event? {
        guard let owner else { return nil }
        let point = owner.host.reportedPoint(owner.programPoint(forWindowPoint: event.locationInWindow))
        var out = wmh_event()
        out.type = UInt32(type)
        out.window = owner.id
        out.time = event.timestamp
        out.modifiers = UInt32(truncatingIfNeeded: event.modifierFlags.rawValue)
        out.x = point.x
        out.y = point.y
        return out
    }

    private func button(_ event: NSEvent, pressed: Bool) {
        let number = event.buttonNumber
        if pressed { heldButtons.insert(number) } else { guard heldButtons.remove(number) != nil else { return } }
        guard var out = mouse(WMH_EV_MOUSE_BUTTON, event) else { return }
        out.button = Int32(number)
        out.pressed = pressed ? 1 : 0
        owner?.connection.event(out)
    }

    private func moved(_ event: NSEvent, dragging: Bool) {
        guard var out = mouse(WMH_EV_MOUSE_MOVED_ABSOLUTE, event) else { return }
        out.pressed = dragging ? 1 : 0
        owner?.connection.event(out)
    }

    override func mouseDown(with event: NSEvent) { button(event, pressed: true) }
    override func mouseUp(with event: NSEvent) { button(event, pressed: false) }
    override func rightMouseDown(with event: NSEvent) { button(event, pressed: true) }
    override func rightMouseUp(with event: NSEvent) { button(event, pressed: false) }
    override func otherMouseDown(with event: NSEvent) { button(event, pressed: true) }
    override func otherMouseUp(with event: NSEvent) { button(event, pressed: false) }
    override func mouseMoved(with event: NSEvent) { moved(event, dragging: false) }
    override func mouseDragged(with event: NSEvent) { moved(event, dragging: true) }
    override func rightMouseDragged(with event: NSEvent) { moved(event, dragging: true) }
    override func otherMouseDragged(with event: NSEvent) { moved(event, dragging: true) }

    override func scrollWheel(with event: NSEvent) {
        guard var out = mouse(WMH_EV_MOUSE_SCROLL, event) else { return }
        // WHEEL_DELTA (120) a line, as the plain driver sends.
        let perLine: CGFloat = event.hasPreciseScrollingDeltas ? 12 : 120
        out.scroll_x = Double(event.scrollingDeltaX * perLine)
        out.scroll_y = Double(event.scrollingDeltaY * perLine)
        owner?.connection.event(out)
    }

    // MARK: - Text input through an input method (the plain driver's WineContentView, as a client)

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        imeTexts.append((true, text, NSRange(location: (text as NSString).length, length: 0)))
        marked = NSMutableAttributedString()
        markedSelection = NSRange(location: 0, length: 0)
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = (string as? NSAttributedString) ?? NSAttributedString(string: (string as? String) ?? "")
        marked = NSMutableAttributedString(attributedString: text)
        markedSelection = selectedRange
        imeTexts.append((false, text.string, selectedRange))
    }

    func unmarkText() {
        imeTexts.append((true, "", NSRange(location: 0, length: 0)))
        marked = NSMutableAttributedString()
        markedSelection = NSRange(location: 0, length: 0)
    }

    /// The program closed its IME: the composition goes, with nothing sent.
    func discardComposition() {
        inputContext?.discardMarkedText()
        marked = NSMutableAttributedString()
        markedSelection = NSRange(location: 0, length: 0)
    }

    func selectedRange() -> NSRange { marked.length > 0 ? markedSelection : NSRange(location: 0, length: 0) }
    func markedRange() -> NSRange { marked.length > 0 ? NSRange(location: 0, length: marked.length) : NSRange(location: NSNotFound, length: 0) }
    func hasMarkedText() -> Bool { marked.length > 0 }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { 0 }
    override func doCommand(by selector: Selector) { imeCommanded = true }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        let whole = NSRange(location: 0, length: marked.length)
        let part = NSIntersectionRange(range, whole)
        actualRange?.pointee = part
        return marked.length > 0 ? marked.attributedSubstring(from: part) : nil
    }

    /// Where the program shows its composition, for the candidate window.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        actualRange?.pointee = range
        guard let owner else { return .zero }
        defer { logger.debug("[WineHost] firstRect for \(range): \(owner.host.imeRect.map { "\($0.x),\($0.y)" } ?? "none")") }
        guard let rect = owner.host.imeRect else { return owner.convertToScreen(convert(bounds, to: nil)) }
        // The rect is in the protocol's space, as a window's frame is: the
        // screen's own, unless the picture is scaled to fill the screen.
        let topLeft = owner.screenPoint(forProgramPoint: (rect.x, rect.y))
        let bottomRight = owner.screenPoint(forProgramPoint: (rect.x + rect.width, rect.y + rect.height))
        return NSRect(x: topLeft.x, y: bottomRight.y,
                      width: bottomRight.x - topLeft.x, height: topLeft.y - bottomRight.y)
    }

    // MARK: - Drag and drop (the plain driver's NSDraggingDestination, step for step)

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let owner else { return [] }
        _ = owner.host.drag(WMH_DRAG_ENTER, over: owner, at: nil, operations: sender.draggingSourceOperationMask,
                            pasteboard: sender.draggingPasteboard.name.rawValue, wait: 0.1)
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let owner else { return [] }
        let done = owner.host.drag(WMH_DRAG_UPDATE, over: owner, at: convert(sender.draggingLocation, from: nil),
                                   operations: sender.draggingSourceOperationMask, pasteboard: nil, wait: 3)
        guard let done, done.accepted != 0 else { return [] }
        return NSDragOperation(rawValue: UInt(done.ops))
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        guard let owner else { return }
        _ = owner.host.drag(WMH_DRAG_LEAVE, over: owner, at: nil, operations: [], pasteboard: nil, wait: 0.1)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let owner else { return false }
        let done = owner.host.drag(WMH_DRAG_DROP, over: owner, at: convert(sender.draggingLocation, from: nil),
                                   operations: sender.draggingSourceOperationMask, pasteboard: nil, wait: 180)
        return (done?.accepted ?? 0) != 0
    }

    // MARK: - The keyboard

    private func key(_ code: UInt16, pressed: Bool, event: NSEvent) {
        if pressed { heldKeys.insert(code) } else { guard heldKeys.remove(code) != nil else { return } }
        guard let owner else { return }
        var out = wmh_event()
        out.type = UInt32(pressed ? WMH_EV_KEY_PRESS : WMH_EV_KEY_RELEASE)
        out.window = owner.id
        out.time = event.timestamp
        out.keycode = UInt32(code)
        out.modifiers = UInt32(truncatingIfNeeded: event.modifierFlags.rawValue)
        owner.connection.event(out)
    }

    /// Windows programs repeat a held key themselves from its press, as the
    /// plain driver leaves them to.
    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat else { return }
        key(event.keyCode, pressed: true, event: event)
    }

    override func keyUp(with event: NSEvent) { key(event.keyCode, pressed: false, event: event) }

    override func flagsChanged(with event: NSEvent) {
        let flag: NSEvent.ModifierFlags? = switch event.keyCode {
        case 0x38, 0x3C: .shift
        case 0x3B, 0x3E: .control
        case 0x3A, 0x3D: .option
        case 0x37, 0x36: .command
        case 0x39: .capsLock
        default: nil
        }
        guard let flag else { return }
        key(event.keyCode, pressed: event.modifierFlags.contains(flag), event: event)
    }

    /// Everything held let go: the window lost the keyboard and mouse, and
    /// their releases go elsewhere.
    func releaseHeld() {
        guard let owner else { return }
        for code in heldKeys {
            var out = wmh_event()
            out.type = UInt32(WMH_EV_KEY_RELEASE)
            out.window = owner.id
            out.time = ProcessInfo.processInfo.systemUptime
            out.keycode = UInt32(code)
            owner.connection.event(out)
        }
        heldKeys.removeAll()
        for number in heldButtons {
            var out = wmh_event()
            out.type = UInt32(WMH_EV_MOUSE_BUTTON)
            out.window = owner.id
            out.time = ProcessInfo.processInfo.systemUptime
            out.button = Int32(number)
            let point = owner.host.reportedPoint(owner.programPoint(forScreenPoint: NSEvent.mouseLocation))
            out.x = point.x
            out.y = point.y
            owner.connection.event(out)
        }
        heldButtons.removeAll()
    }
}
