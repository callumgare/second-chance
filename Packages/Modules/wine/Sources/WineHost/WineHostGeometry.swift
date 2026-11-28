//
//  WineHostGeometry.swift
//  WineHost
//
//  The protocol's space and Cocoa's, and a window's Cocoa style from the
//  program's window features.

import AppKit
import WineHostWire

/// The protocol's space is the Mac driver's own: points, origin at the top
/// left of the primary display, y down (Quartz's global space, but for the
/// strip above a notch Wine isn't shown, `WineHostDisplays`). Cocoa's is the
/// same flipped about the height `WineHostDisplays.protocolHeight` gives.
nonisolated enum WineHostGeometry {
    static func cocoaRect(_ rect: wmh_rect, primaryHeight: CGFloat) -> NSRect {
        NSRect(x: rect.x, y: primaryHeight - rect.y - rect.height, width: rect.width, height: rect.height)
    }

    static func protocolRect(_ rect: NSRect, primaryHeight: CGFloat) -> wmh_rect {
        wmh_rect(x: rect.origin.x, y: primaryHeight - rect.origin.y - rect.height, width: rect.width, height: rect.height)
    }

    static func protocolPoint(_ point: NSPoint, primaryHeight: CGFloat) -> (x: Double, y: Double) {
        (floor(point.x), floor(primaryHeight - point.y))
    }

    /// A point on the screen (Cocoa's) in Quartz's global space, which the
    /// pointer is warped in: the protocol's, not rounded.
    static func quartzPoint(_ point: NSPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// `point` kept inside `clip` (whole points), as the program sees the
    /// pointer while it has it confined.
    static func clamp(_ point: (x: Double, y: Double), to clip: wmh_rect) -> (x: Double, y: Double) {
        (min(max(point.x, clip.x), clip.x + max(clip.width - 1, 0)),
         min(max(point.y, clip.y), clip.y + max(clip.height - 1, 0)))
    }

    static func contains(_ clip: wmh_rect, _ point: (x: Double, y: Double)) -> Bool {
        point.x >= clip.x && point.x < clip.x + clip.width && point.y >= clip.y && point.y < clip.y + clip.height
    }

    /// A layer's frame in its superlayer (y up), from a rect in the window's
    /// content area (top-left origin, y down).
    static func layerFrame(_ rect: wmh_rect, contentHeight: CGFloat) -> CGRect {
        CGRect(x: rect.x, y: contentHeight - rect.y - rect.height, width: rect.width, height: rect.height)
    }

    /// The Cocoa style for a window's features (macdrv_window_features).
    /// A window with a title bar always has the traffic lights, as every
    /// Mac window does, the buttons the program lacks greyed: Wine's driver
    /// shows none for a caption without a system menu (Iji's). Close only
    /// asks the program, which decides, as Alt+F4 does for such a window.
    /// The edge a live resize drags, as WM_SIZING's WMSZ_* (WMH_WMSZ_*):
    /// from which sides move; 0 when neither does.
    static func sizingEdge(widthChanges: Bool, heightChanges: Bool, fromLeft: Bool, fromTop: Bool) -> UInt32 {
        let horizontal = widthChanges ? (fromLeft ? WMH_WMSZ_LEFT : WMH_WMSZ_RIGHT) : 0
        let vertical = heightChanges ? (fromTop ? WMH_WMSZ_TOP : WMH_WMSZ_BOTTOM) : 0
        // A corner is the sum of its two edges': top left 4, top right 5,
        // bottom left 7, bottom right 8.
        return horizontal + vertical
    }

    static func styleMask(features: UInt32) -> NSWindow.StyleMask {
        var style: NSWindow.StyleMask = features & WMH_WF_TITLE_BAR != 0 ? [.titled, .closable] : .borderless
        if features & WMH_WF_MINIMIZE_BUTTON != 0 { style.insert(.miniaturizable) }
        if features & WMH_WF_RESIZABLE != 0 { style.insert(.resizable) }
        return style
    }

    /// Whether two sizes are the same shape, to within a point's rounding.
    static func sameShape(_ a: NSSize, _ b: NSSize) -> Bool {
        guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return false }
        return abs(a.width / a.height - b.width / b.height) < 0.01
    }

    /// The flags (CGEventFlags, low 32 bits) a modifier key's being down
    /// adds to a key's event: its own and its side's, as a real event has
    /// them; 0 for a key that isn't a modifier.
    static func modifierFlags(forKeyCode code: UInt16) -> UInt32 {
        let shift: UInt32 = 0x20000, control: UInt32 = 0x40000, option: UInt32 = 0x80000, command: UInt32 = 0x100000
        return switch code {
        case 0x38: shift | 0x2      // left shift
        case 0x3C: shift | 0x4      // right shift
        case 0x3B: control | 0x1    // left control
        case 0x3E: control | 0x2000 // right control
        case 0x3A: option | 0x20    // left option (Alt)
        case 0x3D: option | 0x40    // right option
        case 0x37: command | 0x8    // left command
        case 0x36: command | 0x10   // right command
        default: 0
        }
    }

    static func same(_ a: wmh_rect, _ b: wmh_rect) -> Bool {
        a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height
    }
}
