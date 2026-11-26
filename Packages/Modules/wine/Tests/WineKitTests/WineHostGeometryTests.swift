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

    @Test("A screen's top band, where the menu bar and a Space's title bar show, frees the pointer")
    func revealBand() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(WineHostGeometry.inRevealBand(NSPoint(x: 10, y: 981), screen: screen, band: 60))
        #expect(WineHostGeometry.inRevealBand(NSPoint(x: 10, y: 923), screen: screen, band: 60))
        #expect(!WineHostGeometry.inRevealBand(NSPoint(x: 10, y: 921), screen: screen, band: 60))
        #expect(!WineHostGeometry.inRevealBand(NSPoint(x: 1600, y: 981), screen: screen, band: 60))
    }

    @Test("A size's shape, and whether another is the same shape")
    func shapes() {
        #expect(WineHostGeometry.sameShape(NSSize(width: 640, height: 480), NSSize(width: 1024, height: 768)))
        #expect(WineHostGeometry.sameShape(NSSize(width: 640, height: 480), NSSize(width: 641, height: 480)))
        #expect(!WineHostGeometry.sameShape(NSSize(width: 640, height: 480), NSSize(width: 800, height: 480)))
        #expect(!WineHostGeometry.sameShape(NSSize(width: 640, height: 480), .zero))
    }
}
