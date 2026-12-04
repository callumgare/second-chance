import AppKit
import Foundation
import QuartzCore
import Testing
import WineHostWire
@testable import WineHost
@testable import WineKit

/// A Metal view's picture as its layer tree (view_layer): the feature
/// taken only where it can be shown, and a view's CALayerHost made, placed,
/// replaced and ended as the driver says. No window is shown.
@Suite(.serialized)
struct WineHostViewLayerTests {
    @Test("View layers are taken where CALayerHost is, and not once the host says no")
    func takesTheFeature() async throws {
        #expect(WineWindowHost.canShowLayerTrees, "macOS's Core Animation has CALayerHost")
        let service = WineHostService(name: Self.name()) { _, _ in true }
        let host = WineWindowHost(service: service)
        try service.start()
        defer { service.stop() }
        let offered = WMH_FEATURE_GDI_SURFACES | WMH_FEATURE_VIEW_LAYERS

        let driver = try FakeDriver(service: service.name)
        defer { driver.close() }
        #expect(try #require(await driver.hello(exe: "Game.exe", features: offered)).features == offered)

        host.takesViewLayers = false
        let refused = try FakeDriver(service: service.name)
        defer { refused.close() }
        #expect(try #require(await refused.hello(exe: "Game.exe", features: offered)).features == WMH_FEATURE_GDI_SURFACES)
    }

    @Test("A layer host shows the context it's given")
    func layerHost() throws {
        let layer = try #require(WineWindowHost.layerHost(for: 0x1234))
        #expect(NSStringFromClass(type(of: layer)) == "CALayerHost")
        #expect((layer.value(forKey: "contextId") as? NSNumber)?.uint32Value == 0x1234)
    }

    @Test("A view's layer tree fills it, counts as its picture, is replaced, and ends with context 0 or the view")
    func showsAndEnds() async throws {
        let service = WineHostService(name: Self.name()) { _, _ in true }
        let host = WineWindowHost(service: service)
        try service.start()
        defer { service.stop() }
        let driver = try FakeDriver(service: service.name)
        defer { driver.close() }
        _ = try #require(await driver.hello(exe: "Game.exe", features: WMH_FEATURE_GL_VIEWS | WMH_FEATURE_VIEW_LAYERS))
        let pid = getpid()

        var create = wmh_window_create()
        create.window = 1
        create.frame = wmh_rect(x: 100, y: 100, width: 640, height: 480)
        driver.send(UInt32(WMH_KIND_WINDOW_CREATE), create)
        driver.send(UInt32(WMH_KIND_VIEW_CREATE), wmh_view_ref(view: 5, reserved: 0))
        driver.send(UInt32(WMH_KIND_VIEW_FRAME), wmh_view_frame(view: 5, window: 1, frame: wmh_rect(x: 0, y: 0, width: 640, height: 480)))
        driver.send(UInt32(WMH_KIND_VIEW_HIDDEN), wmh_view_hidden(view: 5, hidden: 0))
        driver.send(UInt32(WMH_KIND_VIEW_LAYER), Self.layer(view: 5, context: 77))
        try await Self.waitUntil { host.layerTree(ofView: 5, ofProcess: pid) != nil }

        let window = try #require(host.programWindow(1, ofProcess: pid))
        let tree = try #require(host.layerTree(ofView: 5, ofProcess: pid))
        #expect((tree.value(forKey: "contextId") as? NSNumber)?.uint32Value == 77)
        #expect(tree.bounds.size == CGSize(width: 640, height: 480))
        #expect(tree.isGeometryFlipped)
        // The view's layer, in the window's picture, with no contents of its own.
        #expect(tree.superlayer?.superlayer === window.pictureLayer)
        #expect(window.pictureShown.size == CGSize(width: 640, height: 480))

        // A new swap chain: the context replaced, the old host gone.
        driver.send(UInt32(WMH_KIND_VIEW_LAYER), Self.layer(view: 5, context: 78))
        try await Self.waitUntil { (host.layerTree(ofView: 5, ofProcess: pid)?.value(forKey: "contextId") as? NSNumber)?.uint32Value == 78 }
        #expect(tree.superlayer == nil)
        #expect(host.layerTree(ofView: 5, ofProcess: pid)?.superlayer?.sublayers?.count == 1)

        // Resized: the host follows the view's frame.
        driver.send(UInt32(WMH_KIND_VIEW_FRAME), wmh_view_frame(view: 5, window: 1, frame: wmh_rect(x: 0, y: 0, width: 320, height: 240)))
        try await Self.waitUntil { host.layerTree(ofView: 5, ofProcess: pid)?.bounds.width == 320 }

        // Context 0: no picture any more.
        driver.send(UInt32(WMH_KIND_VIEW_LAYER), Self.layer(view: 5, context: 0))
        try await Self.waitUntil { host.layerTree(ofView: 5, ofProcess: pid) == nil }
        #expect(window.pictureShown.isEmpty)

        // view_destroy ends one too.
        driver.send(UInt32(WMH_KIND_VIEW_LAYER), Self.layer(view: 5, context: 79))
        try await Self.waitUntil { host.layerTree(ofView: 5, ofProcess: pid) != nil }
        let last = try #require(host.layerTree(ofView: 5, ofProcess: pid))
        driver.send(UInt32(WMH_KIND_VIEW_DESTROY), wmh_view_ref(view: 5, reserved: 0))
        try await Self.waitUntil { host.layerTree(ofView: 5, ofProcess: pid) == nil }
        #expect(last.superlayer == nil)
    }

    private static func layer(view: UInt32, context: UInt32) -> wmh_view_layer {
        wmh_view_layer(view: view, context: context, contents_scale: 1, reserved: (0, 0))
    }

    private static func name() -> String { "au.gare.callum.second-chance.test.wine-host-layers.\(getpid()).\(UUID().uuidString)" }

    private static func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { throw WaitTimedOut() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private struct WaitTimedOut: Error {}
}
