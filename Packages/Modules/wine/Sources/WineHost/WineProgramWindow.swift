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
import WineKit

/// A program's window. The program places it, so AppKit never does
/// (`constrainFrameRect`), and a frame the driver set is never sent back.
final class WineProgramWindow: NSWindow, NSWindowDelegate {
    let id: wmh_window_id
    unowned let host: WineWindowHost
    let connection: WineHostConnection
    /// The content frame the driver last set, in the protocol's space.
    var driverFrame: wmh_rect
    var features: UInt32
    /// `WMH_WS_*`, as the driver last said.
    var state: UInt32 = 0 {
        didSet { updateFullScreenOffer() }
    }
    /// The GDI surface shown, and its layer below any views.
    var shownSurface: wmh_surface_id = 0
    let surfaceLayer = CALayer()
    /// Set while the host itself minimises or restores the window, so the
    /// notification isn't taken for the person's doing.
    private var minimizingForProgram = false
    private var restoringForProgram = false
    /// The frame to go back to when leaving fullscreen in a Space.
    private var frameBeforeFullScreen: wmh_rect?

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
        let layer = view.layer ?? CALayer()
        layer.masksToBounds = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        surfaceLayer.contentsGravity = .resize
        surfaceLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer.insertSublayer(surfaceLayer, at: 0)
        state = create.state
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The content area in the protocol's space.
    var protocolContentFrame: wmh_rect {
        WineHostGeometry.protocolRect(contentRect(forFrameRect: frame), primaryHeight: host.primaryHeight)
    }

    /// Moves the window where the driver says, remembering it so the move
    /// isn't sent back.
    func setDriverFrame(_ rect: wmh_rect) {
        driverFrame = rect
        let content = WineHostGeometry.cocoaRect(rect, primaryHeight: host.primaryHeight)
        setFrame(frameRect(forContentRect: content), display: false)
        host.windowLayoutChanged(self)
    }

    func setFeatures(_ flags: UInt32) {
        features = flags
        let style = WineHostGeometry.styleMask(features: flags)
        guard styleMask.subtracting(.fullScreen) != style else { return }
        // A title bar comes and goes outside the content, which stays put.
        let content = contentRect(forFrameRect: frame)
        styleMask = styleMask.contains(.fullScreen) ? style.union(.fullScreen) : style
        setFrame(frameRect(forContentRect: content), display: false)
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
        let frame = protocolContentFrame
        guard !WineHostGeometry.same(frame, driverFrame) || flags != 0 else { return }
        driverFrame = frame
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame, flags: flags)
        host.windowLayoutChanged(self)
    }

    func windowDidMove(_ notification: Notification) {
        guard !styleMask.contains(.fullScreen) else { return }
        frameChanged()
    }

    func windowDidResize(_ notification: Notification) {
        guard !styleMask.contains(.fullScreen) else { return }
        frameChanged(flags: inLiveResize ? WMH_FRAME_IN_RESIZE : 0)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        // Resizing a maximised window restores it first, keeping the frame.
        if state & WMH_WS_MAXIMIZED != 0 {
            event(WMH_EV_WINDOW_RESTORE_REQUESTED, frame: protocolContentFrame, flags: 1)
        }
        // WM_ENTERSIZEMOVE; the driver answers with the limits (window_min_max).
        event(WMH_EV_QUERY_RESIZE_START)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        frameChanged()
        event(WMH_EV_WINDOW_RESIZE_ENDED)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        host.updatePresentation()
        event(WMH_EV_WINDOW_GOT_FOCUS)
        // The driver's GetCursorPos is the last point sent: tell it where the
        // pointer is before the program reads it or a first move's delta.
        host.sendPointer(to: self)
    }

    func windowDidResignKey(_ notification: Notification) {
        host.updatePresentation()
        (contentView as? WineProgramView)?.releaseHeld()
        event(WMH_EV_WINDOW_LOST_FOCUS)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        event(WMH_EV_WINDOW_CLOSE_REQUESTED)
        return false   // the program decides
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
        state = flags
        level = flags & WMH_WS_FLOATING != 0 ? .floating : .normal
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
            event(WMH_EV_WINDOW_DID_UNMINIMIZE)   // from the Dock
            // And the frame, even unchanged, as the plain driver sends it:
            // Wine restores the window's rect from the minimised one's,
            // which has no title bar or borders, and this puts it right.
            let frame = protocolContentFrame
            driverFrame = frame
            event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame)
        }
    }

    /// Fullscreen in a Space is offered to a resizable window that isn't
    /// maximised or disabled. A program that covers the screen itself just
    /// gets that frame.
    private func updateFullScreenOffer() {
        let offered = features & WMH_WF_RESIZABLE != 0 && state & (WMH_WS_MAXIMIZED | WMH_WS_DISABLED) == 0
        collectionBehavior = offered || styleMask.contains(.fullScreen) ? [.fullScreenPrimary] : [.fullScreenNone]
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        frameBeforeFullScreen = protocolContentFrame
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        let frame = protocolContentFrame
        driverFrame = frame
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame, flags: WMH_FRAME_FULLSCREEN)
        host.windowLayoutChanged(self)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        let frame = frameBeforeFullScreen ?? protocolContentFrame
        frameBeforeFullScreen = nil
        driverFrame = protocolContentFrame
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame)
        host.windowLayoutChanged(self)
    }
}

/// The window's content: the program's picture as layers, and its input.
final class WineProgramView: NSView {
    weak var owner: WineProgramWindow?
    private var heldKeys: Set<UInt16> = []
    private var heldButtons: Set<Int> = []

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

    override func cursorUpdate(with event: NSEvent) { owner?.host.showCursor() }

    // MARK: - The mouse

    private func mouse(_ type: Int, _ event: NSEvent) -> wmh_event? {
        guard let owner else { return nil }
        let screen = owner.convertPoint(toScreen: event.locationInWindow)
        let point = owner.host.reportedPoint(screen)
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
            let point = owner.host.reportedPoint(NSEvent.mouseLocation)
            out.x = point.x
            out.y = point.y
            owner.connection.event(out)
        }
        heldButtons.removeAll()
    }
}
