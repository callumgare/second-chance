//
//  WineHostDisplays.swift
//  The displays as the driver is told of them, and the height the protocol's
//  space is flipped about.
//
//  A wrapp shows Wine a notched built-in display without the strip the notch
//  sits in (display_below_notch.m, armed by NATIVE_FULLSCREEN_BELOW_NOTCH in
//  every Wine process of a wrapp). The driver then puts y = 0 at the top of
//  the part below the notch, so the host does too: otherwise every window and
//  pointer position would be off by the strip. The strip is found as the
//  helper finds it, so the two always agree.
//

import AppKit
import CoreGraphics
import WineHostWire

enum WineHostDisplays {
    /// A notched built-in main display: its height with the strip, in
    /// points, and the strip's height. Found once, as the helper does.
    private static let notch: (display: CGDirectDisplayID, fullHeight: CGFloat, strip: CGFloat)? = {
        guard ProcessInfo.processInfo.environment["NATIVE_FULLSCREEN_BELOW_NOTCH"] == "1" else { return nil }
        let display = CGMainDisplayID()
        guard CGDisplayIsBuiltin(display) != 0, let current = CGDisplayCopyDisplayMode(display) else { return nil }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        let best = modes.filter {
            $0.width == current.width && $0.pixelWidth == current.pixelWidth
                && $0.height < current.height
                && Double($0.height) >= Double(current.height) * 0.94 && Double($0.height) <= Double(current.height) * 0.98
        }.max { $0.height < $1.height }
        guard let best else { return nil }
        return (display, CGFloat(current.height), CGFloat(current.height - best.height))
    }()

    /// The strip left out of the main display now: none once its mode has
    /// changed, as the helper stops shifting then.
    static var strip: CGFloat {
        guard let notch, CGDisplayBounds(notch.display).height == notch.fullHeight else { return 0 }
        return notch.strip
    }

    /// The height the protocol's space is flipped about (Cocoa's to the
    /// driver's): the main display's, less the strip.
    static var protocolHeight: CGFloat { quartzHeight - strip }

    /// The main display's whole height, which Quartz's global space (the
    /// pointer, warps) is flipped about.
    static var quartzHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// displays_get's answer: each screen's frame and work area in the
    /// protocol's space, the main one first and without the strip.
    static func reply() -> wmh_reply_displays {
        var reply = wmh_reply_displays()
        let screens = Array(NSScreen.screens.prefix(Int(WMH_DISPLAYS_MAX)))
        let height = protocolHeight, strip = strip
        reply.count = UInt32(screens.count)
        withUnsafeMutableBytes(of: &reply.displays) { raw in
            let displays = raw.bindMemory(to: wmh_display.self)
            for (index, screen) in screens.enumerated() {
                displays[index] = display(frame: screen.frame, workArea: screen.visibleFrame, scale: screen.backingScaleFactor,
                                          strip: index == 0 ? strip : 0, protocolHeight: height)
            }
        }
        return reply
    }

    /// One screen's entry: its frame (Cocoa's) less the strip at its top,
    /// and its work area within that, in the protocol's space.
    nonisolated static func display(frame: NSRect, workArea: NSRect, scale: CGFloat, strip: CGFloat, protocolHeight: CGFloat) -> wmh_display {
        var frame = frame
        frame.size.height -= strip   // AppKit's origin is the bottom, so this cuts the top
        return wmh_display(
            frame: WineHostGeometry.protocolRect(frame, primaryHeight: protocolHeight),
            work_area: WineHostGeometry.protocolRect(workArea.intersection(frame), primaryHeight: protocolHeight),
            pixels_wide: UInt32((frame.width * scale).rounded()),
            pixels_high: UInt32((frame.height * scale).rounded()))
    }
}
