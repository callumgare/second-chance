import AppKit
import Testing
import WineHostWire
@testable import WineHost

/// displays_get's answer, with and without the strip above a notch that a
/// wrapp hides from Wine.
struct WineHostDisplaysTests {
    @Test("A notched display is told of from below the notch, its top at y = 0")
    func belowNotch() {
        // A 14-inch MacBook Pro: 1512x982 points, 37 of them the strip.
        let entry = WineHostDisplays.display(frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
                                             workArea: NSRect(x: 0, y: 70, width: 1512, height: 875),
                                             scale: 2, strip: 37, protocolHeight: 945)
        #expect(WineHostGeometry.same(entry.frame, wmh_rect(x: 0, y: 0, width: 1512, height: 945)))
        #expect(WineHostGeometry.same(entry.work_area, wmh_rect(x: 0, y: 0, width: 1512, height: 875)))
        #expect(entry.pixels_wide == 3024 && entry.pixels_high == 1890)
    }

    @Test("A second display keeps its place relative to the main one's top below the notch")
    func secondDisplay() {
        // To the right of that MacBook, bottoms aligned: 98 points above its
        // true top, so 135 above the top Wine is shown.
        let entry = WineHostDisplays.display(frame: NSRect(x: 1512, y: 0, width: 1920, height: 1080),
                                             workArea: NSRect(x: 1512, y: 0, width: 1920, height: 1080),
                                             scale: 1, strip: 0, protocolHeight: 945)
        #expect(WineHostGeometry.same(entry.frame, wmh_rect(x: 1512, y: -135, width: 1920, height: 1080)))
        #expect(entry.pixels_wide == 1920 && entry.pixels_high == 1080)
    }

    @Test("Without a notch the display is told of whole")
    func noNotch() {
        let entry = WineHostDisplays.display(frame: NSRect(x: 0, y: 0, width: 2560, height: 1440),
                                             workArea: NSRect(x: 0, y: 0, width: 2560, height: 1415),
                                             scale: 2, strip: 0, protocolHeight: 1440)
        #expect(WineHostGeometry.same(entry.frame, wmh_rect(x: 0, y: 0, width: 2560, height: 1440)))
        #expect(WineHostGeometry.same(entry.work_area, wmh_rect(x: 0, y: 25, width: 2560, height: 1415)))
    }
}
