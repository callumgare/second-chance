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
        didSet {
            updateFullScreenOffer()
            followOwnerScale()
        }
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
    /// The scale the person resized a window that `scalesFixedSize` to:
    /// its content is the program's frame times it.
    private var fixedScale: CGFloat = 1
    /// The owner's scale a dialog over a scaled window was last placed at
    /// (`scaledOwner`); 0 before it's placed.
    private var placedAtOwnerScale: CGFloat = 0
    /// The places a dialog over a scaled window was told it moved to, and
    /// where it was before, latest last. Dragging its owner carries it
    /// along, and the program's answer to each move comes a move behind
    /// (the first, where it was before): placed where an old answer said,
    /// The Way Things Work's Index was pulled back as the owner went on,
    /// told a place from there, and so on, until the host's idea of it was
    /// 160 points from the program's and clicks missed. A frame at any of
    /// these places is an answer, which changes only its size; one
    /// anywhere else, the program moving it itself.
    private var toldMoves: [(x: Double, y: Double)] = []
    /// Leaving the Space into `scaledWindow`, decided as the move starts.
    private var leavingToScaledWindow = false
    /// Set while the host itself minimises or restores the window, so the
    /// notification isn't taken for the person's doing.
    private var minimizingForProgram = false
    private var restoringForProgram = false
    /// Set while the program itself gives the window focus, which it may
    /// even when the window stays out of the foreground otherwise.
    private var focusingForProgram = false
    /// Key went to a sheet of its own, the program not told it lost focus.
    private var focusKeptForSheet = false
    /// Key went to another app, the program not told it lost focus
    /// (`--wine.focus=keep`).
    private var focusKeptForApp = false
    /// Key went to another app's panel while this app stayed active
    /// (Spotlight, Gatekeeper's "Verifying…"), the program not told it lost
    /// focus unless the app is left meanwhile (`decideLostFocus`).
    private var focusKeptForPanel = false
    /// Resigned key while the app stays active: where key went is decided
    /// a turn of the run loop later, once whichever window takes it has it.
    private var lostFocusPending = false
    /// Tells a minimise that answers a loss of focus already made good.
    private var focusReturn = FocusReturn()
    /// The frame to go back to when leaving fullscreen in a Space.
    private var frameBeforeFullScreen: wmh_rect?
    /// The display its fullscreen Space was on as it went in.
    private var spaceDisplay: CGDirectDisplayID?
    /// The display a game's scaled fullscreen was on went (unplugged).
    /// macOS moves the Space to another display, and Wine shrinks the
    /// game's window to a mode of its own, which the game never asked for:
    /// White Wolf's became 1024x768, its 800x600 picture in its corner.
    /// Taken for the game asking for a window, it left its Space and was
    /// asked into one again 30 ms later, ending up a 1024x768 box with no
    /// title bar, half off the screen. So it stays fullscreen, showing the
    /// part the program draws in (`WineWindowHost.picture(of:)`), until
    /// the program gives it a title bar or hides it, or the person takes it
    /// out of its Space.
    private(set) var keptThroughDisplayChange = false
    /// In a fullscreen Space, the move there finished.
    private(set) var settledInSpace = false
    /// Taking the driver's frame (`setDriverFrame`): not one to send back.
    private var applyingDriverFrame = false
    /// Moving into or out of a fullscreen Space, whose animation AppKit
    /// runs as a live resize that isn't the person's.
    private(set) var changingSpace = false
    /// A live resize the program was told of (WM_ENTERSIZEMOVE), so its end
    /// is told too.
    private var resizeTold = false
    /// Moving into or out of a Space, the program's frame its picture was
    /// last drawn for: shown fitted to the content and centred, as the
    /// content grows or shrinks, until the program draws at the new size
    /// (`pictureCaughtUp`). Old Clock's picture otherwise stayed small in a
    /// corner as its window grew into its Space, then stretched.
    private(set) var drawnFor: wmh_rect?
    /// The part of `drawnFor` the program's picture is in, fitted to the
    /// content in its place: out of its Space, Old Clock's whole 2560x1440
    /// frame fitted to the shrinking window showed its picture smaller
    /// than the window, black around it. Nil for all of it.
    private var drawnPart: wmh_rect?
    /// The smallest content the program puts back after a hand resize that
    /// went below it, kept as its minimum from then on: Old Clock's
    /// cnc-ddraw keeps its window at least its game's size only in
    /// WM_SIZING, which the driver doesn't send, so the window could be
    /// dragged smaller and snapped back once let go.
    private(set) var learnedMinimum = NSSize.zero
    /// The content a hand resize was let go at, and when, until the program
    /// answers it.
    private var letGo: (size: NSSize, at: Date)?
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
        // Black, not the window's grey, wherever nothing is drawn yet.
        backgroundColor = .black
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
    /// The key change it causes isn't told back to the program, as Wine's
    /// driver doesn't tell it (`causing_becomeKeyWindow`): told, Iji's
    /// runner focused its other window in answer, its 1×1 owner and its
    /// game window taking key from each other 130 times a second, the title
    /// bar and the cursor flickering.
    func focusForProgram(orderingFront: Bool = true) {
        focusReturn.programFocused()
        focusingForProgram = true
        host.causingKeyWindow = self
        if orderingFront { makeKeyAndOrderFront(nil) } else { makeKey() }
        host.causingKeyWindow = nil
        focusingForProgram = false
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// A window in a fullscreen Space covers its screen below any notch,
    /// whatever became of its frame: AppKit keeps nothing on a screen for
    /// the host (`constrainFrameRect`), and Iji's, its display unplugged,
    /// came to the MacBook's screen 421 points too high, placed for the
    /// taller display that went, its bottom half the desktop.
    func keepFullScreenOnScreen() {
        // Only one that's off its screen: AppKit's own frame for a Space is
        // left alone (on a notched display it ends below the notch's strip,
        // 945 points of 982, not the safe area's 950).
        guard styleMask.contains(.fullScreen), !changingSpace, let screen = screen ?? NSScreen.main,
              !screen.frame.contains(frame) else { return }
        let strip = screen.auxiliaryTopLeftArea?.height ?? 0
        let wanted = NSRect(x: screen.frame.minX, y: screen.frame.minY,
                            width: min(frame.width, screen.frame.width), height: min(frame.height, screen.frame.height - strip))
        logger.notice("[WineHost] \(connection.exeName) window \(id) in its Space at \(frame), not over its screen: moved to \(wanted)")
        setFrame(wanted, display: true)
        layoutPicture()
        if !scaledFullScreen {
            // The program's frame is its Space's, as on the way in.
            driverFrame = protocolContentFrame
            event(WMH_EV_WINDOW_FRAME_CHANGED, frame: driverFrame, flags: WMH_FRAME_FULLSCREEN)
        }
        host.windowLayoutChanged(self)
    }

    /// AppKit's overlay over a Space (`_NSFullScreenTileOverlayWindow`),
    /// left where its display had it when that display went: White Wolf's,
    /// Iji's and Bioscopia's Spaces, moved from a 1440-point display to a
    /// laptop's 982, kept it 458 points up, in front of the game's window,
    /// a blurred picture of the game over the screen's top 524 points.
    /// Ordering the game's window in front of it does nothing (AppKit keeps
    /// it above), so it's ordered out.
    func keepAboveStaleOverlay() {
        guard styleMask.contains(.fullScreen), let screen else { return }
        for other in NSApp.windows where other !== self && other.isVisible && other.screen == screen
            && NSStringFromClass(type(of: other)).contains("FullScreenTileOverlay") && other.frame != screen.frame {
            logger.notice("[WineHost] \(connection.exeName) window \(id): AppKit's overlay for its Space at \(other.frame), not over its screen: ordered out")
            other.orderOut(nil)
        }
    }

    /// A window given a title bar over its content (`titledForSpace`) has
    /// its whole frame as content, which AppKit's conversions don't count:
    /// they took the title bar off, Phantom of Venice was told it no longer
    /// covered the screen as it went into its Space, and it left it again.
    override func contentRect(forFrameRect frameRect: NSRect) -> NSRect {
        styleMask.contains(.fullSizeContentView) ? frameRect : super.contentRect(forFrameRect: frameRect)
    }

    override func frameRect(forContentRect contentRect: NSRect) -> NSRect {
        styleMask.contains(.fullSizeContentView) ? contentRect : super.frameRect(forContentRect: contentRect)
    }

    /// The person's ⌃⌘F (or the View menu's) acts on the key window: from
    /// one too small to show anything, on the window standing in for it.
    /// Iji's runner keeps its 1×1 owner window key much of the time, and
    /// the keys then took nothing in or out of its Space.
    override func toggleFullScreen(_ sender: Any?) {
        if let shown = host.shownWindow(standingInFor: self) {
            shown.toggleFullScreen(sender)
            return
        }
        if !styleMask.contains(.fullScreen) {
            titleForSpace()
            if scaledWindow { dropScaledWindowLimits() }
        }
        super.toggleFullScreen(sender)
    }

    /// Given a title bar for its Space (`titleForSpace`): a window without
    /// one of its own, a game's that covers the screen.
    private(set) var titledForSpace = false

    /// The style a window without a title bar takes into its Space: a title
    /// bar there, shown with the menu bar, whose close button asks before
    /// quitting, as a titled window's does. Over the content, before the
    /// move starts, so the content never changes size and the program is
    /// told nothing; taken off again as the window leaves.
    private static let spaceTitle: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]

    private func titleForSpace() {
        guard !styleMask.contains(.titled) else { return }
        // The host's own doing, not sent as a frame: the menu bar's options
        // changing moved the window down, and Phantom of Venice, told so,
        // stopped covering the screen as it went into its Space.
        let before = frame
        applyingDriverFrame = true
        styleMask.formUnion(Self.spaceTitle)
        titledForSpace = true
        // Nothing of it drawn over the picture until it's in its Space,
        // where it comes down with the menu bar: Iji showed its title and
        // buttons across the top as it moved there.
        showSpaceTitle(false)
        host.updatePresentation()
        setFrame(before, display: false)
        applyingDriverFrame = false
    }

    /// The title bar given for the Space shown, or kept invisible.
    private func showSpaceTitle(_ shown: Bool) {
        titlebarAppearsTransparent = !shown
        titleVisibility = shown ? .visible : .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = !shown
        }
    }

    /// Back to the program's own style, out of its Space.
    private func untitleAfterSpace() {
        guard titledForSpace else { return }
        titledForSpace = false
        showSpaceTitle(true)
        let before = frame
        applyingDriverFrame = true
        styleMask = WineHostGeometry.styleMask(features: features)
        setFrame(before, display: false)
        applyingDriverFrame = false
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
        learnMinimum(from: rect)
        frameChangedAt = Date()
        if scaledFullScreen {
            // The program's own size, scaled to its Space: the window keeps
            // the Space's frame, and the way out goes back to the program's
            // latest. Set as the window's frame, Wine's 1024x768 for White
            // Wolf, its display unplugged, made a box of the fullscreen
            // window, and the way out put back the frame from before the
            // Space, which covered the new screen and asked for it again.
            frameBeforeFullScreen = rect
            checkSpaceDisplay()
            layoutPicture()
            host.windowLayoutChanged(self)
            return
        }
        if scaledOwner != nil {
            if toldMoves.contains(where: { abs($0.x - rect.x) < 1 && abs($0.y - rect.y) < 1 }), let latest = toldMoves.last {
                driverFrame.x = latest.x
                driverFrame.y = latest.y
            } else {
                toldMoves.removeAll()   // the program moved it itself
            }
            placeWithOwner()
            return
        }
        if scalesFixedSize, !styleMask.contains(.fullScreen) {
            placeScaled()
            return
        }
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

    /// The program's frame just after a hand resize: bigger than the size
    /// let go at, it's the program's minimum.
    private func learnMinimum(from rect: wmh_rect) {
        guard let letGo, Date().timeIntervalSince(letGo.at) < 2 else { return }
        self.letGo = nil
        let grown = NSSize(width: rect.width > letGo.size.width + 1 ? rect.width : learnedMinimum.width,
                           height: rect.height > letGo.size.height + 1 ? rect.height : learnedMinimum.height)
        guard grown != learnedMinimum else { return }
        learnedMinimum = grown
        contentMinSize = NSSize(width: max(contentMinSize.width, grown.width), height: max(contentMinSize.height, grown.height))
        logger.debug("[WineHost] \(connection.exeName) window \(id) put back to \(Int(rect.width))x\(Int(rect.height)) after a resize: its minimum from now on")
    }

    /// Shows it (`show`) where the program placed it, nothing AppKit does
    /// to its frame meanwhile sent back: Iji's fullscreen window, held back
    /// while it was placed and shown once it covered the screen, was told
    /// of AppKit's relayout, stopped covering the screen and moved itself
    /// off it.
    func showAsPlaced(_ show: () -> Void) {
        applyingDriverFrame = true
        show()
        let wanted = frameRect(forContentRect: WineHostGeometry.cocoaRect(driverFrame, primaryHeight: host.primaryHeight))
        if frame != wanted, !styleMask.contains(.fullScreen) { setFrame(wanted, display: false) }
        applyingDriverFrame = false
        host.windowLayoutChanged(self)
    }

    /// A window with a title bar the program doesn't let resize, of a
    /// launch that has the person resize it all the same
    /// (`WineWindowHost.scalesFixedWindows`): its picture is scaled to the
    /// size they give it, and the program, never told, keeps its own
    /// (`driverFrame`), its top left where the window's is. Not a dialog
    /// (an owned window), which stays as the program makes it.
    var scalesFixedSize: Bool {
        host.scalesFixedWindows && features & WMH_WF_TITLE_BAR != 0 && features & WMH_WF_RESIZABLE == 0 && ownerID == 0
    }

    /// A dialog (an owned window) over a window that `scalesFixedSize`: shown
    /// at its owner's scale, where its place falls in the owner's scaled
    /// picture, so it keeps its size beside the program's picture. The
    /// program, never told, keeps its own size, and is told where the
    /// person moves it at its own scale. The Way Things Work's Index,
    /// sized for a 640x480 screen, was otherwise small over its picture.
    var scaledOwner: WineProgramWindow? {
        guard host.scalesFixedWindows, ownerID != 0, let owner = host.owner(of: self), owner !== self, owner.scalesFixedSize,
              owner.scaledSource != nil else { return nil }
        return owner
    }

    /// The program's top left of a window that `scalesFixedSize`, as it is
    /// now, even before a move is sent: macOS moves a dialog with its owner,
    /// and the dialog may hear of it first.
    var programTopLeftNow: (x: Double, y: Double) {
        guard scalesFixedSize, !styleMask.contains(.fullScreen), !scaledFullScreen else { return (driverFrame.x, driverFrame.y) }
        let content = protocolContentFrame
        return (content.x, content.y)
    }

    /// Places a dialog over a scaled window (`scaledOwner`) at its owner's
    /// scale, where the program put it.
    func placeWithOwner() {
        guard let owner = scaledOwner, driverFrame.width > 0, driverFrame.height > 0 else { return }
        let scale = max(owner.pictureLayer.affineTransform().a, 0.01)
        placedAtOwnerScale = scale
        let picture = owner.screenPoint(forProgramPoint: (owner.driverFrame.x, owner.driverFrame.y))
        let ownerAt = owner.programTopLeftNow
        let left = picture.x + (driverFrame.x - ownerAt.x) * scale
        let top = picture.y - (driverFrame.y - ownerAt.y) * scale
        let size = NSSize(width: driverFrame.width * scale, height: driverFrame.height * scale)
        let wanted = frameRect(forContentRect: NSRect(x: left, y: top - size.height, width: size.width, height: size.height))
        let placed = "for \(Int(driverFrame.x)),\(Int(driverFrame.y)) at \(Int(left)),\(Int(top)) ×\(String(format: "%.2f", scale))"
        logger.debug("[WineHost] \(connection.exeName) dialog \(id) placed \(placed) (owner at \(Int(ownerAt.x)),\(Int(ownerAt.y)))")
        applyingDriverFrame = true
        defer { applyingDriverFrame = false }
        if frame != wanted { setFrame(wanted, display: false) }
        layoutPicture()
        host.windowLayoutChanged(self)
    }

    /// A dialog over a scaled window placed again once its owner's scale
    /// changed (resized, or in or out of its Space), not as it only moves.
    func followOwnerScale() {
        guard let owner = scaledOwner else { return }
        guard abs(owner.pictureLayer.affineTransform().a - placedAtOwnerScale) > 0.001 else { return }
        placeWithOwner()
    }

    /// A dialog over a scaled window moved (by the person, or with its
    /// owner): the program told where it is now, at its own scale.
    private func movedWithOwner() {
        guard !applyingDriverFrame, let owner = scaledOwner, driverFrame.width > 0 else { return }
        let scale = max(owner.pictureLayer.affineTransform().a, 0.01)
        let picture = owner.screenPoint(forProgramPoint: (owner.driverFrame.x, owner.driverFrame.y))
        let ownerAt = owner.programTopLeftNow
        let content = contentRect(forFrameRect: frame)
        var moved = driverFrame
        moved.x = (ownerAt.x + (content.minX - picture.x) / scale).rounded()
        moved.y = (ownerAt.y + (picture.y - content.maxY) / scale).rounded()
        guard !WineHostGeometry.same(moved, driverFrame) else { return }
        logger.debug("[WineHost] \(connection.exeName) dialog \(id) moved: told \(Int(moved.x)),\(Int(moved.y)) (owner at \(Int(ownerAt.x)),\(Int(ownerAt.y)))")
        if toldMoves.isEmpty { toldMoves.append((driverFrame.x, driverFrame.y)) }
        driverFrame = moved
        toldMoves.append((moved.x, moved.y))
        if toldMoves.count > 64 { toldMoves.removeFirst(toldMoves.count - 64) }
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: moved)
        host.windowLayoutChanged(self)
    }

    /// A window that `scalesFixedSize` placed as the program says, at the
    /// person's scale, with the limits of that scale: the program's shape,
    /// from its own size to the screen's visible part.
    private func placeScaled() {
        guard driverFrame.width > 0, driverFrame.height > 0 else { return }
        let size = NSSize(width: driverFrame.width, height: driverFrame.height)
        let visible = (screen ?? NSScreen.main)?.visibleFrame.size ?? size
        let titleBar = frame.height - contentRect(forFrameRect: frame).height
        let largest = max(1, min(visible.width / size.width, (visible.height - titleBar) / size.height))
        fixedScale = min(max(fixedScale, 1), largest)
        let own = WineHostGeometry.cocoaRect(driverFrame, primaryHeight: host.primaryHeight)
        let content = NSRect(x: own.minX, y: own.maxY - size.height * fixedScale,
                             width: size.width * fixedScale, height: size.height * fixedScale)
        applyingDriverFrame = true
        defer { applyingDriverFrame = false }
        contentAspectRatio = size
        contentMinSize = size
        contentMaxSize = NSSize(width: size.width * largest, height: size.height * largest)
        setFrame(frameRect(forContentRect: content), display: false)
        layoutPicture()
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
        var style = WineHostGeometry.styleMask(features: flags)
        if scalesFixedSize { style.insert(.resizable) }
        // In its Space, a window given a title bar there keeps it.
        if titledForSpace, !style.contains(.titled) { style.formUnion(Self.spaceTitle) }
        guard styleMask.subtracting(.fullScreen) != style else { return }
        if titledForSpace, !style.contains(.fullSizeContentView) { titledForSpace = false }
        // A title bar comes and goes outside the content, which stays put.
        let content = contentRect(forFrameRect: frame)
        styleMask = styleMask.contains(.fullScreen) ? style.union(.fullScreen) : style
        setFrame(frameRect(forContentRect: content), display: false)
        keepPictureShape(again: true)
        updateFullScreenOffer()
        if scalesFixedSize, !styleMask.contains(.fullScreen) { placeScaled() }
    }

    // MARK: - Events to the driver

    func event(_ type: Int, frame: wmh_rect? = nil, flags: UInt32 = 0) {
        var event = wmh_event()
        event.type = UInt32(type)
        event.window = id
        event.time = host.eventTimeNow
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
        keepFullScreenOnScreen()
        // Nor a scaled fullscreen's way out: AppKit puts back the frame the
        // window had before, which, back from a scaled window, is that
        // window's, and Phantom of Venice, told it, drew in it.
        guard !styleMask.contains(.fullScreen), !scaledFullScreen, !scaledWindow, !leavingToScaledWindow else { return }
        if scaledOwner != nil {
            movedWithOwner()
            return
        }
        if scalesFixedSize {
            movedScaled()
            return
        }
        frameChanged()
    }

    /// A window that `scalesFixedSize` moved or resized by the person: the
    /// program told only where its top left is now, its size its own.
    private func movedScaled() {
        guard !applyingDriverFrame, driverFrame.width > 0 else { return }
        let content = protocolContentFrame
        var frame = driverFrame
        frame.x = content.x
        frame.y = content.y
        guard !WineHostGeometry.same(frame, driverFrame) else { return }
        driverFrame = frame
        event(WMH_EV_WINDOW_FRAME_CHANGED, frame: frame)
        host.windowLayoutChanged(self)
    }

    func windowDidResize(_ notification: Notification) {
        layoutPicture()
        if changingSpace {
            // For the pointer checks: the picture stays fitted and centred.
            let content = contentView?.bounds.size ?? .zero, shown = pictureShown
            // Nothing drawn yet (a window taken into a Space as it's first
            // shown) is a null rect, whose infinite sides Int() traps on.
            let at = shown.isNull || shown.isInfinite ? "nowhere, nothing drawn yet"
                : "\(Int(shown.minX)),\(Int(shown.minY)) \(Int(shown.width))x\(Int(shown.height))"
            let surface = surfaceLayer.frame, bounds = pictureLayer.bounds
            let layers = "surface \(Int(surface.minX)),\(Int(surface.minY)) \(Int(surface.width))x\(Int(surface.height))"
                + " in \(Int(bounds.width))x\(Int(bounds.height)) ×\(String(format: "%.3f", pictureLayer.affineTransform().a))"
            let size = "\(Int(content.width))x\(Int(content.height))"
            logger.debug("[WineHost] \(connection.exeName) window \(id) picture during a Space change: content \(size), shown at \(at) (\(layers))")
        }
        guard !scaledFullScreen, !scaledWindow, !leavingToScaledWindow else { return }
        if scaledOwner != nil {
            movedWithOwner()
            return
        }
        if scalesFixedSize, !styleMask.contains(.fullScreen) {
            if !applyingDriverFrame, !changingSpace, driverFrame.width > 0 {
                fixedScale = max(1, contentRect(forFrameRect: frame).width / driverFrame.width)
            }
            movedScaled()
            host.windowLayoutChanged(self)   // its dialogs follow its scale
            return
        }
        if styleMask.contains(.fullScreen) {
            // Its Space's frame changed, not on the way in or out: its
            // display went and AppKit fitted it to the screen it moved to.
            // The program's frame is its Space's, as on the way in: Old
            // Clock's cnc-ddraw, told nothing, made its window 1458x924 of
            // the laptop's 1512x945, the desktop showing beside it.
            guard !changingSpace, !WineHostGeometry.same(protocolContentFrame, driverFrame) else { return }
            frameChanged(flags: WMH_FRAME_FULLSCREEN)
            return
        }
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
        // On its way out to one too: the whole program's window fitted to
        // the shrinking content showed its picture smaller than the window,
        // until it jumped to fill it.
        if scaledWindow || leavingToScaledWindow { return host.picture(of: self) }
        if scalesFixedSize, !scaledFullScreen { return driverFrame }
        if scaledOwner != nil { return driverFrame }
        guard scaledFullScreen else { return nil }
        return keptThroughDisplayChange ? host.picture(of: self) ?? driverFrame : driverFrame
    }

    /// Whether the display its game's scaled fullscreen was on is gone, so
    /// it's kept fullscreen (`keptThroughDisplayChange`). Asked as the
    /// displays change and as the program's frame does, whichever comes
    /// first, since each reacts to the display going on its own.
    func checkSpaceDisplay() {
        guard !keptThroughDisplayChange, inSpaceForGame, scaledFullScreen, styleMask.contains(.fullScreen),
              let spaceDisplay, !Self.onlineDisplays().contains(spaceDisplay) else { return }
        keptThroughDisplayChange = true
        let frame = "\(Int(driverFrame.width))x\(Int(driverFrame.height))"
        logger.notice("[WineHost] \(connection.exeName) window \(id): its Space's display went; kept fullscreen, its \(frame) window shown as the program draws it")
    }

    /// The displays attached now. Asked of a display that's gone,
    /// `CGDisplayIsOnline` and `CGDisplayIsActive` say yes (-1), so a
    /// display unplugged is one missing from this list. Empty when it
    /// can't be had, so no display is taken for gone.
    private static func onlineDisplays() -> Set<CGDirectDisplayID> {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Set(ids.prefix(Int(count)))
    }

    /// The picture's place: the whole content, or, scaled, the part of the
    /// program's window shown (`scaledSource`) fitted to the content and
    /// centred.
    func layoutPicture() {
        guard let content = contentView?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if scaledSource == nil, let drawn = drawnFor, drawn.width > 0, drawn.height > 0 {
            let part = drawnPart ?? drawn
            let scale = min(content.bounds.width / part.width, content.bounds.height / part.height)
            // The part's bottom left in the layer (y up), placed so the part
            // is centred in the content.
            let partLeft = part.x - drawn.x
            let partBottom = drawn.height - (part.y - drawn.y) - part.height
            pictureLayer.setAffineTransform(.identity)
            pictureLayer.bounds = CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height)
            // Typed step by step: Xcode 26's compiler finds the division ambiguous in one.
            let marginX: CGFloat = content.bounds.width - part.width * scale
            let marginY: CGFloat = content.bounds.height - part.height * scale
            pictureLayer.position = CGPoint(x: marginX / 2 - partLeft * scale, y: marginY / 2 - partBottom * scale)
            pictureLayer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            pictureLayer.magnificationFilter = .linear
        } else if let source = scaledSource, source.width > 0, source.height > 0, driverFrame.width > 0, driverFrame.height > 0 {
            let scale = min(content.bounds.width / source.width, content.bounds.height / source.height)
            pictureLayer.setAffineTransform(.identity)
            pictureLayer.bounds = CGRect(x: 0, y: 0, width: driverFrame.width, height: driverFrame.height)
            // The source's bottom left in the layer (y up), placed so the
            // source is centred in the content.
            let sourceLeft = source.x - driverFrame.x
            let sourceBottom = driverFrame.height - (source.y - driverFrame.y) - source.height
            // Typed step by step: Xcode 26's compiler finds the division ambiguous in one.
            let marginX: CGFloat = content.bounds.width - source.width * scale
            let marginY: CGFloat = content.bounds.height - source.height * scale
            pictureLayer.position = CGPoint(x: marginX / 2 - sourceLeft * scale, y: marginY / 2 - sourceBottom * scale)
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

    /// Where the picture shows in the content (points, y up): the program's
    /// views shown that have a picture (a frame, or a layer tree), which
    /// are its picture where it has them, else its
    /// surface, kept to the part the picture is in where the program names
    /// one (`WineWindowHost.picturePart`): Webmaster's surface, its 640x480
    /// stage as Wine scales it, reaches past its picture with black.
    var pictureShown: CGRect {
        guard let content = contentView?.layer else { return .zero }
        let shown = (pictureLayer.sublayers ?? []).filter { layer in
            !layer.isHidden && (layer.contents != nil || layer.sublayers?.contains { $0.name == WineWindowHost.layerTreeName } == true)
        }
        let views = shown.filter { $0 !== surfaceLayer }
        var rect = (views.isEmpty ? shown : views).reduce(CGRect.null) { $0.union(content.convert($1.frame, from: pictureLayer)) }
        if let part = host.picturePart(of: self) {
            let frame = driverFrame
            let inLayer = CGRect(x: part.x - frame.x, y: frame.height - (part.y - frame.y) - part.height,
                                 width: part.width, height: part.height)
            rect = rect.intersection(content.convert(inLayer, from: pictureLayer))
        }
        return rect.intersection(content.bounds)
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

    /// Which sides a live resize moves, from where it started, as Wine's
    /// driver tells (`resizingFromLeft`, `resizingFromTop`).
    private var resizingFromLeft = false
    private var resizingFromTop = false

    /// Each step of the person's live resize, as the program wants it
    /// (WM_SIZING): Old Clock's cnc-ddraw keeps its window at least its
    /// game's size there, and let go below it, the window snapped back.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard resizeTold, inLiveResize, !changingSpace, !scaledWindow, !scaledFullScreen, !scalesFixedSize, scaledOwner == nil,
              state & WMH_WS_MAXIMIZED == 0 else { return frameSize }
        let current = contentRect(forFrameRect: frame)
        let size = contentRect(forFrameRect: NSRect(origin: frame.origin, size: frameSize)).size
        let widthChanges = size.width != current.width, heightChanges = size.height != current.height
        guard widthChanges || heightChanges else { return frameSize }
        // The proposed content, anchored at the sides that don't move.
        let proposed = NSRect(x: resizingFromLeft ? current.maxX - size.width : current.minX,
                              y: resizingFromTop ? current.minY : current.maxY - size.height,
                              width: size.width, height: size.height)
        let edge = WineHostGeometry.sizingEdge(widthChanges: widthChanges, heightChanges: heightChanges,
                                               fromLeft: resizingFromLeft, fromTop: resizingFromTop)
        let asked = WineHostGeometry.protocolRect(proposed, primaryHeight: host.primaryHeight)
        guard let answer = host.askResizeSize(self, proposed: asked, edge: edge) else { return frameSize }
        let content = WineHostGeometry.cocoaRect(answer, primaryHeight: host.primaryHeight)
        return frameRect(forContentRect: content).size
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        // Not the move into or out of a Space: Phantom of Venice, told it
        // was being resized as its window went into its Space, drew nothing
        // until the pointer moved. Nor a scaled window's: its size is the
        // host's, and Phantom of Venice, told the frame the person dragged
        // it to, stopped covering the screen and minimised itself.
        guard !changingSpace, !scaledWindow, !scaledFullScreen, !scalesFixedSize, scaledOwner == nil else { return }
        resizeTold = true
        let start = convertPoint(fromScreen: NSEvent.mouseLocation)
        let bounds = contentView?.bounds ?? .zero
        resizingFromLeft = start.x < bounds.midX
        resizingFromTop = start.y > bounds.midY
        // Resizing a maximised window restores it first, keeping the frame.
        if state & WMH_WS_MAXIMIZED != 0 {
            event(WMH_EV_WINDOW_RESTORE_REQUESTED, frame: protocolContentFrame, flags: 1)
        }
        // WM_ENTERSIZEMOVE; the driver answers with the limits (window_min_max).
        event(WMH_EV_QUERY_RESIZE_START)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if !changingSpace {
            let content = contentRect(forFrameRect: frame).size
            let sizes = "\(Int(content.width))x\(Int(content.height)) (frame \(Int(frame.width))x\(Int(frame.height)))"
            logger.debug("[WineHost] \(connection.exeName) window \(id) resized by hand to \(sizes)")
        }
        guard resizeTold else { return }
        resizeTold = false
        letGo = (contentRect(forFrameRect: frame).size, Date())
        frameChanged()
        event(WMH_EV_WINDOW_RESIZE_ENDED)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        logger.debug("[WineHost] \(connection.exeName) window \(id) key (\(Int(frame.width))x\(Int(frame.height)))")
        host.updatePresentation()
        // A program minimised while AppKit wouldn't minimise its window (in
        // a fullscreen Space; a fullscreen game minimises itself when it's
        // left) is still on screen: coming back to it restores it, as the
        // Dock would, or Wine turns its focus down and it takes no input.
        if state & WMH_WS_MINIMIZED != 0, !isMiniaturized { restoredByPerson() }
        // Not when the program gave it key, nor back from a sheet of its
        // own, whose taking key it wasn't told of (`windowDidResignKey`).
        let told = host.causingKeyWindow !== self && !focusKeptForSheet && !focusKeptForApp
            && !focusKeptForPanel && !lostFocusPending
        focusKeptForSheet = false
        focusKeptForApp = false
        focusKeptForPanel = false
        lostFocusPending = false
        if told { tellGotFocus() }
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
        // Not when the program is giving another of its windows key
        // (`focusForProgram`), nor to a sheet of its own, which the person
        // answers about the window: White Wolf, told it lost focus as the
        // close button's question came up, minimised itself.
        guard host.causingKeyWindow == nil else { return }
        if attachedSheet != nil {
            focusKeptForSheet = true
            return
        }
        (contentView as? WineProgramView)?.releaseHeld()
        // Nor, when the launch says, to another app: The Way Things Work,
        // told, stops its animations for good.
        if host.keepsFocus, host.appResigning || !NSApp.isActive {
            logger.debug("[WineHost] \(connection.exeName) window \(id): another app took key; the program isn't told, as the launch says")
            focusKeptForApp = true
            return
        }
        // Nor, until the app is left, to another app's panel that takes key
        // while this app stays active, which only a turn later tells apart
        // from a window of the app's own taking it. Not a window the program
        // hid, which resigns key as it goes: that's the program's own doing
        // (Iji hiding its loading window for its game's), told as ever.
        if NSApp.isActive, !host.appResigning, isVisible {
            lostFocusPending = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.decideLostFocus() }
            }
            return
        }
        tellLostFocus()
    }

    private func tellLostFocus() {
        focusReturn.told(lost: true)
        event(WMH_EV_WINDOW_LOST_FOCUS)
    }

    private func tellGotFocus() {
        focusReturn.told(lost: false)
        event(WMH_EV_WINDOW_GOT_FOCUS)
    }

    /// Whether the program is told it lost focus, once key has gone where it
    /// went. Not when another app's panel has it while this app stays
    /// active, as Spotlight's or Gatekeeper's "Verifying…" does: a Mac app
    /// stays active under one, and a fullscreen Direct3D game told it lost
    /// focus minimises and resets its device, which White Wolf did with its
    /// picture left 800x600 in the screen's corner (December 2026).
    private func decideLostFocus() {
        guard lostFocusPending else { return }
        lostFocusPending = false
        if isKeyWindow { return }
        if NSApp.isActive, !host.appResigning, !NSApp.windows.contains(where: \.isKeyWindow) {
            logger.debug("[WineHost] \(connection.exeName) window \(id): another app's panel took key while the app stays active; the program isn't told unless the app is left")
            focusKeptForPanel = true
            return
        }
        tellLostFocus()
    }

    /// The app has been left while another app's panel had the window's key:
    /// the program is told it lost focus now, as for any switch away, unless
    /// the launch keeps its focus (`--wine.focus=keep`).
    func appResigned() {
        if lostFocusPending { decideLostFocus() }
        guard focusKeptForPanel else { return }
        focusKeptForPanel = false
        if host.keepsFocus {
            focusKeptForApp = true
            return
        }
        tellLostFocus()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // A window of the program's own (not a dialog over one) is the
        // app's to ask about first, when it asks to (`onCloseRequested`).
        let own = host.isProgramsOwn(self)
        let owner = host.ownerDescription(of: self)
        let kind = own ? "the program's own" : "a dialog"
        logger.debug("[WineHost] \(connection.exeName) window \(id): close button, \(kind) (\(owner), \(Int(frame.width))x\(Int(frame.height)), scaled \(scaledWindow))")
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
        } else if scaledWindow {
            // A window of the person's: the program, which covers its
            // screen, has no minimise box and ignores the request
            // (Secrets Can Kill Remastered's). Minimised here, it loses
            // focus and minimises itself; coming back restores it
            // (`windowDidBecomeKey`).
            minimizingForProgram = true
            super.miniaturize(sender)
            minimizingForProgram = false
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
            // A fullscreen Direct3D game minimises itself as it loses focus
            // (wined3d_swapchain_activate), as Windows does. In its Space
            // AppKit won't, but in a window of the person's (`scaledWindow`)
            // it went to the Dock each time they switched to another app:
            // Secrets Can Kill Remastered's. Out of focus, it stays, and
            // coming back to it restores it (`windowDidBecomeKey`); the
            // person's minimise is the host's (`miniaturize`).
            if scaledWindow, !(isKeyWindow && NSApp.isActive) {
                logger.debug("[WineHost] \(connection.exeName) window \(id) minimised itself out of focus; kept on screen")
                return
            }
            // The same game told it lost focus and got it back before it
            // read either: it minimises with its window key again, and
            // `windowDidBecomeKey` has been and gone.
            if styleMask.contains(.fullScreen) || scaledWindow, isKeyWindow, NSApp.isActive, focusReturn.programMinimised() {
                logger.notice("[WineHost] \(connection.exeName) window \(id) minimised itself for a loss of focus since made good; restoring it")
                restoredByPerson()
                event(WMH_EV_WINDOW_GOT_FOCUS)
                return
            }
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
        } else if scaledWindow {
            // Minimised by the host (`miniaturize`): restored on taking key
            // if the program minimised itself meanwhile.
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
        let frame = scaledFullScreen || scaledWindow || scalesFixedSize || scaledOwner != nil ? driverFrame : protocolContentFrame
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
        frameBeforeFullScreen = scaledWindow || scalesFixedSize ? driverFrame : protocolContentFrame
        if scaledWindow || scalesFixedSize { dropScaledWindowLimits() }
        scaledWindow = false
        scaledFullScreen = features & WMH_WF_RESIZABLE == 0
        if !scaledFullScreen { holdPicture() }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        changingSpace = false
        if titledForSpace { showSpaceTitle(true) }
        settledInSpace = true
        spaceDisplay = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        defer { host.grabPointerIfWanted() }
        letPictureGoSoon()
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
        // Its title bar invisible again on the way out, as on the way in.
        if titledForSpace { showSpaceTitle(false) }
        settledInSpace = false
        // The person's way out (the program asking for a window takes
        // `inSpaceForGame` away first) of a covering window whose picture
        // the launch names: into a window of the picture's shape.
        leavingToScaledWindow = inSpaceForGame && host.picture(of: self) != nil && host.coversScreenAsPlaced(self)
        if !scaledFullScreen, !leavingToScaledWindow { holdPicture(part: host.picturePart(of: self)) }
        defer { if leavingToScaledWindow { layoutPicture() } }
        guard scaledFullScreen, let before = frameBeforeFullScreen else { return }
        // Back where the program put it, which it never stopped thinking.
        driverFrame = before
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        changingSpace = false
        spaceDisplay = nil
        // Into a scaled window it still shows the part the program draws in.
        if !leavingToScaledWindow { keptThroughDisplayChange = false }
        letPictureGoSoon()
        if !leavingToScaledWindow { untitleAfterSpace() }
        if leavingToScaledWindow {
            if titledForSpace { showSpaceTitle(true) }
            titledForSpace = false   // the scaled window's style is its own
            leavingToScaledWindow = false
            enterScaledWindow()
            return
        }
        defer { keepPictureShape(again: true) }
        if scaledFullScreen {
            scaledFullScreen = false
            frameBeforeFullScreen = nil
            if scalesFixedSize { placeScaled() }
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
        untitleAfterSpace()
        pictureCaughtUp()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        changingSpace = false
        if titledForSpace { showSpaceTitle(true) }
        pictureCaughtUp()
        leavingToScaledWindow = false
        layoutPicture()
    }

    /// The picture as it is now kept fitted to the content (`drawnFor`).
    private func holdPicture(part: wmh_rect? = nil) {
        drawnFor = driverFrame
        drawnPart = part
        layoutPicture()
        host.windowLayoutChanged(self)
    }

    /// The program drew at the content's size (or the host stopped
    /// waiting for it to): its picture fills the content again.
    func pictureCaughtUp() {
        guard drawnFor != nil else { return }
        drawnFor = nil
        drawnPart = nil
        layoutPicture()
        host.windowLayoutChanged(self)
    }

    /// Whether a picture drawn at `size` (points) is drawn for the content
    /// as it is now, ending `drawnFor` once the Space change is over.
    func pictureDrawn(size: (width: Double, height: Double)) {
        guard let drawn = drawnFor else { return }
        // While the Space changes, the frames still in flight are the held
        // size, which the content can match at the animation's start; one of
        // a new size is the program's answer to the new frame: Old Clock's
        // first 640x480 one came before AppKit ended its way out of the
        // Space, and waited out the 1 s fallback, small in the corner.
        let newSize = abs(size.width - drawn.width) >= 1 || abs(size.height - drawn.height) >= 1
        guard !changingSpace || newSize else { return }
        let content = protocolContentFrame
        guard abs(size.width - content.width) < 1, abs(size.height - content.height) < 1 else { return }
        pictureCaughtUp()
    }

    /// A program that never draws at the new size has its picture fill the
    /// content anyway, after a second.
    private func letPictureGoSoon() {
        guard drawnFor != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.changingSpace else { return }
                self.pictureCaughtUp()
            }
        }
    }

    /// Out of its Space, a covering window shows its picture in a titled,
    /// resizable window of the picture's shape: the picture's size times the
    /// largest whole number that leaves it inside 90% of the screen's
    /// visible area (at least once), centred there. The program isn't told:
    /// it still covers the screen, as the plain driver's windows do when
    /// the person leaves the Space of a game that made itself fullscreen.
    private func enterScaledWindow() {
        guard let source = host.picture(of: self), let picture = host.programPicture,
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
        // Its own limits, not the program's: down to the picture's own size
        // (or half the screen's height, for a picture taller than that), up
        // to the screen.
        let smallest = min(1, visible.height / 2 / picture.height)
        contentMinSize = NSSize(width: picture.width * smallest, height: picture.height * smallest)
        contentMaxSize = visible.size
        let shown = "\(Int(size.width))x\(Int(size.height))", drawn = "\(Int(source.width))x\(Int(source.height))"
        logger.notice("[WineHost] \(connection.exeName) window \(id) out of its Space into a window \(shown), its \(drawn) picture scaled into it")
        updateFullScreenOffer()
        layoutPicture()
        host.windowLayoutChanged(self)
    }

    /// The scaled window's limits gone, for its Space (whose content they'd
    /// keep to the screen's visible part) or the program's own, which it
    /// gives when next resized.
    private func dropScaledWindowLimits() {
        contentMinSize = .zero
        contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    }

    /// The program stopped covering the screen: its window is its own again.
    private func leaveScaledWindow() {
        scaledWindow = false
        keptThroughDisplayChange = false
        dropScaledWindowLimits()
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
        out.time = owner.host.eventTime(event.timestamp)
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
        // Not the stuck pointer of a background login, which AppKit reports
        // after each warp (`WineWindowHost.virtualPointer`).
        if let owner, !owner.host.passesRealMove(at: owner.convertPoint(toScreen: event.locationInWindow)) { return }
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
        out.time = owner.host.eventTime(event.timestamp)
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
            out.time = owner.host.eventTimeNow
            out.keycode = UInt32(code)
            owner.connection.event(out)
        }
        heldKeys.removeAll()
        for number in heldButtons {
            var out = wmh_event()
            out.type = UInt32(WMH_EV_MOUSE_BUTTON)
            out.window = owner.id
            out.time = owner.host.eventTimeNow
            out.button = Int32(number)
            let point = owner.host.reportedPoint(owner.programPoint(forScreenPoint: owner.host.pointerLocation))
            out.x = point.x
            out.y = point.y
            owner.connection.event(out)
        }
        heldButtons.removeAll()
    }
}
