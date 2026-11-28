import AppKit
import Testing
import WineHostWire
@testable import WineHost

/// The protocol's space (top left of the primary display, y down) against
/// Cocoa's, a confined pointer, and a window's style from its features.
struct WineHostGeometryTests {
    @Test("A rect goes to Cocoa's space and back unchanged")
    func roundTrip() {
        let rect = wmh_rect(x: 320, y: 0, width: 1920, height: 1440)
        let cocoa = WineHostGeometry.cocoaRect(rect, primaryHeight: 1440)
        #expect(cocoa == NSRect(x: 320, y: 0, width: 1920, height: 1440))
        #expect(WineHostGeometry.same(WineHostGeometry.protocolRect(cocoa, primaryHeight: 1440), rect))
        // A window at the top of the screen is at the top of Cocoa's.
        #expect(WineHostGeometry.cocoaRect(wmh_rect(x: 0, y: 0, width: 800, height: 600), primaryHeight: 1440).origin.y == 840)
    }

    @Test("A live resize's edge is WM_SIZING's, from the sides that move")
    func sizingEdge() {
        func edge(_ width: Bool, _ height: Bool, left: Bool, top: Bool) -> UInt32 {
            WineHostGeometry.sizingEdge(widthChanges: width, heightChanges: height, fromLeft: left, fromTop: top)
        }
        #expect(edge(true, false, left: true, top: false) == WMH_WMSZ_LEFT)
        #expect(edge(true, false, left: false, top: true) == WMH_WMSZ_RIGHT)
        #expect(edge(false, true, left: true, top: true) == WMH_WMSZ_TOP)
        #expect(edge(false, true, left: false, top: false) == WMH_WMSZ_BOTTOM)
        #expect(edge(true, true, left: true, top: true) == WMH_WMSZ_TOPLEFT)
        #expect(edge(true, true, left: false, top: true) == WMH_WMSZ_TOPRIGHT)
        #expect(edge(true, true, left: true, top: false) == WMH_WMSZ_BOTTOMLEFT)
        #expect(edge(true, true, left: false, top: false) == WMH_WMSZ_BOTTOMRIGHT)
        #expect(edge(false, false, left: false, top: false) == 0)
    }

    @Test("A point is whole points, flipped; a confined one stays inside the rect")
    func points() {
        let point = WineHostGeometry.protocolPoint(NSPoint(x: 1280.6, y: 720.2), primaryHeight: 1440)
        #expect(point.x == 1280 && point.y == 719)
        #expect(WineHostGeometry.quartzPoint(NSPoint(x: 1280.5, y: 720.25), primaryHeight: 1440) == CGPoint(x: 1280.5, y: 719.75))
        let clip = wmh_rect(x: 320, y: 0, width: 1920, height: 1440)
        let left = WineHostGeometry.clamp((100, 700), to: clip)
        #expect(left.x == 320 && left.y == 700)
        let corner = WineHostGeometry.clamp((3000, 2000), to: clip)
        #expect(corner.x == 2239 && corner.y == 1439)
        #expect(WineHostGeometry.contains(clip, (320, 0)))
        #expect(!WineHostGeometry.contains(clip, (2240, 0)))
    }

    @Test("A layer's frame in a content area of a given height, y up")
    func layerFrames() {
        let frame = WineHostGeometry.layerFrame(wmh_rect(x: 320, y: 42, width: 800, height: 600), contentHeight: 1440)
        #expect(frame == CGRect(x: 320, y: 798, width: 800, height: 600))
    }

    @Test("A window's features choose its Cocoa style")
    func styles() {
        #expect(WineHostGeometry.styleMask(features: 0) == .borderless)
        let all = WMH_WF_TITLE_BAR | WMH_WF_CLOSE_BUTTON | WMH_WF_MINIMIZE_BUTTON | WMH_WF_RESIZABLE
        #expect(WineHostGeometry.styleMask(features: all) == [.titled, .closable, .miniaturizable, .resizable])
        // A caption with no system menu (Iji's) still has the traffic lights.
        #expect(WineHostGeometry.styleMask(features: WMH_WF_TITLE_BAR) == [.titled, .closable])
    }

    @Test("A modifier key adds its flags, as a real key's event has them; another key none")
    func modifierFlags() {
        // Left option: Alt (NSEvent's .option), and the left side's bit.
        #expect(WineHostGeometry.modifierFlags(forKeyCode: 0x3A) == UInt32(NSEvent.ModifierFlags.option.rawValue) | 0x20)
        #expect(WineHostGeometry.modifierFlags(forKeyCode: 0x38) & UInt32(NSEvent.ModifierFlags.shift.rawValue) != 0)
        #expect(WineHostGeometry.modifierFlags(forKeyCode: 0x76) == 0)   // F4
    }

    @Test("A size's shape, and whether another is the same shape")
    func shapes() {
        #expect(WineHostGeometry.sameShape(NSSize(width: 640, height: 480), NSSize(width: 1024, height: 768)))
        #expect(WineHostGeometry.sameShape(NSSize(width: 640, height: 480), NSSize(width: 641, height: 480)))
        #expect(!WineHostGeometry.sameShape(NSSize(width: 640, height: 480), NSSize(width: 800, height: 480)))
        #expect(!WineHostGeometry.sameShape(NSSize(width: 640, height: 480), .zero))
    }
}
