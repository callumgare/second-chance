import ArgumentParser
import CoreGraphics
import Foundation
import ImageIO
import Testing
import WrappBuilder
@testable import SCKit

/// Naming a puppet session's screens with needles, cutting needles from a
/// frame, and the locators `do` takes, on frames drawn here.
@Suite("Puppet screens and locators")
struct PuppetScreensTests {
    /// A frame of a window `width`x`height` points at 1 pixel a point: dark
    /// grey, with `rectangles` drawn (top-left origin) in their colours.
    private static func frame(width: Int = 320, height: Int = 240,
                              _ rectangles: [(CGRect, (Double, Double, Double))]) throws -> PuppetFrame {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.15, green: 0.15, blue: 0.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (rect, (red, green, blue)) in rectangles {
            context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
            context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
        }
        let image = try #require(context.makeImage())
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString).png")
        try PuppetFrame.write(image, to: path)
        return PuppetFrame(path: path, image: image, width: Double(width), height: Double(height))
    }

    /// A red button with a white mark, its top-left corner at (x, y).
    private static func button(_ x: Double, _ y: Double) -> [(CGRect, (Double, Double, Double))] {
        [(CGRect(x: x, y: y, width: 30, height: 16), (0.9, 0.1, 0.1)), (CGRect(x: x + 10, y: y + 5, width: 10, height: 6), (1, 1, 1))]
    }

    private static let title: [(CGRect, (Double, Double, Double))] = [
        (CGRect(x: 20, y: 20, width: 280, height: 60), (0.9, 0.7, 0.1)),
        (CGRect(x: 60, y: 120, width: 200, height: 80), (0.1, 0.4, 0.8)),
    ]

    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("needles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func write(_ cut: NeedleCut, as name: String, in folder: URL) throws -> Needle {
        let yaml = folder.appendingPathComponent(name + ".yaml")
        try cut.yaml.write(to: yaml, atomically: true, encoding: .utf8)
        if let image = cut.image { try PuppetFrame.write(image, to: folder.appendingPathComponent(name + ".png")) }
        return try NeedleLibrary.needle(at: yaml)
    }

    @Test("The commands parse; a locator is one of --text or --needle, and --nth counts from 1")
    func parsing() throws {
        let screen = try #require(try SC.parseAsRoot(["puppet", "screen", "lure", "--bundle", "freeware/skifree"]) as? PuppetScreenCommand)
        #expect(screen.global.bundles == ["freeware/skifree"])
        let name = try #require(try SC.parseAsRoot(["puppet", "name", "lure", "title", "--region", "10,20,30,40", "--text"]) as? PuppetNameCommand)
        #expect(name.tag == "title" && name.text && name.region == "10,20,30,40")
        #expect(throws: (any Error).self) { try SC.parseAsRoot(["puppet", "name", "lure", "title", "--region", "10,20"]) }
        #expect(throws: (any Error).self) { try SC.parseAsRoot(["puppet", "expect", "lure"]) }
        #expect(throws: (any Error).self) { try SC.parseAsRoot(["puppet", "expect", "lure", "--screen", "a", "--text", "b"]) }
        let action = try #require(try SC.parseAsRoot(["puppet", "do", "lure", "click", "--text", "Save game", "--nth", "2"]) as? PuppetActionCommand)
        #expect(action.action == ["click"])
        #expect(action.locator.locateText == "Save game" && action.locator.nth == 2)
        #expect(throws: (any Error).self) { try SC.parseAsRoot(["puppet", "do", "lure", "click", "--text", "a", "--needle", "b.yaml"]) }
        #expect(throws: (any Error).self) { try SC.parseAsRoot(["puppet", "do", "lure", "click", "--text", "a", "--nth", "0"]) }
        #expect(throws: (any Error).self) { try SC.parseAsRoot(["puppet", "do", "lure", "click", "1", "2", "--nth", "1"]) }
    }

    @Test("A screen needle cut from a frame names that frame, and not another")
    func screenNeedle() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let titleFrame = try Self.frame(Self.title)
        let cut = try NeedleCut.make(tag: "title", from: titleFrame, region: nil, text: false, origin: "a test")
        #expect(cut.kind == "screen")
        let needle = try Self.write(cut, as: "title", in: folder)
        #expect(needle.spec.kind == .screen && needle.spec.tags == ["title"])

        let same = PuppetScreens.identify(titleFrame, needles: [needle])
        #expect(same.name == "title")
        let other = PuppetScreens.identify(try Self.frame([(CGRect(x: 0, y: 0, width: 160, height: 240), (0.2, 0.8, 0.3))]), needles: [needle])
        #expect(other.name == nil)
        #expect(other.nearest("title")?.detail.contains("distance") == true)
        #expect(other.report(max: 5) == ["  title: no, nearest title: \(other.results[0].detail)"])
    }

    @Test("A region needle is searched for around where it was cut, and found on a frame with it")
    func regionNeedle() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let withButton = try Self.frame(Self.title + Self.button(250, 200))
        let cut = try NeedleCut.make(tag: "quit", from: withButton, region: CGRect(x: 250, y: 200, width: 30, height: 16), text: false, origin: "a test")
        #expect(cut.kind == "region")
        #expect(cut.yaml.contains("height-fraction: 0.0667"))
        // Its own size again on each side, within the window.
        #expect(cut.yaml.contains("search: { x: 0.6875, y: 0.7667, width: 0.28"))
        #expect(cut.yaml.contains("height: 0.2 }"))
        let needle = try Self.write(cut, as: "quit", in: folder)

        let found = try #require(PuppetScreens.identify(withButton, needles: [needle]).found("quit"))
        let rect = try #require(found.rect)
        #expect(abs(rect.minX - 250) <= 1 && abs(rect.minY - 200) <= 1)
        let target = try #require(PuppetScreens.locations(of: needle, in: withButton, limit: 2).first)
        #expect(abs(target.point.x - 265) <= 1 && abs(target.point.y - 208) <= 1)
    }

    @Test("A big region's search reaches no more than a tenth of the window past it")
    func bigRegionSearch() throws {
        let frame = try Self.frame(Self.title + Self.button(250, 200))
        let cut = try NeedleCut.make(tag: "logo", from: frame, region: CGRect(x: 60, y: 40, width: 200, height: 150), text: false, origin: "a test")
        // 32 and 24 points (a tenth of 320x240) on each side, not 200 and 150.
        #expect(cut.yaml.contains("search: { x: 0.0875, y: 0.0667, width: 0.825, height: 0.825 }"))
    }

    @Test("A needle cut from outside the window, or from a blank screen, is refused")
    func refusedCuts() throws {
        let frame = try Self.frame(Self.title)
        #expect(throws: SCError.self) { try NeedleCut.make(tag: "x", from: frame, region: CGRect(x: 400, y: 10, width: 20, height: 20), text: false, origin: "") }
        let blank = try Self.frame([(CGRect(x: 0, y: 0, width: 320, height: 240), (0, 0, 0))])
        #expect(throws: SCError.self) { try NeedleCut.make(tag: "x", from: blank, region: nil, text: false, origin: "") }
    }

    @Test("Strict locating: one match is it, two is an error listing both (exit 5), --nth picks in reading order")
    func strictness() throws {
        func target(_ x: Double, _ y: Double, _ name: String) -> PuppetTarget {
            PuppetTarget(rect: CGRect(x: x, y: y, width: 40, height: 10), point: CGPoint(x: x + 20, y: y + 5), description: name)
        }
        let below = target(10, 100, "below"), above = target(200, 20, "above")
        #expect(try PuppetLocator.pick([], nth: nil, what: "it") == nil)
        #expect(try PuppetLocator.pick([below], nth: nil, what: "it")?.description == "below")
        do {
            _ = try PuppetLocator.pick([below, above], nth: nil, what: "\"Load\"")
            Issue.record("two matches should be an error")
        } catch let error as SCError {
            #expect(error.exitCode == 5)
            #expect(error.message.contains("1. above") && error.message.contains("2. below"))
        }
        #expect(try PuppetLocator.pick([below, above], nth: 2, what: "it")?.description == "below")
        #expect(try PuppetLocator.pick([below], nth: 2, what: "it") == nil)
    }

    @Test("Stillness is measured from where it began, so a slow fade isn't taken for still")
    func stillness() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        func frame(_ level: Int) -> [UInt8] { [UInt8](repeating: UInt8(level), count: 64 * 36) }
        // A fade a little at a time: each step is under the 24-level noise
        // floor from the one before, so consecutive samples never differ, but
        // a few steps in it has moved well away from where it began.
        var fade = Stillness(threshold: 2, first: frame(0), at: start)
        var longest: TimeInterval = 0
        for step in 1...20 {
            longest = max(longest, fade.observe(frame(step * 10), at: start.addingTimeInterval(Double(step) * 0.25)))
        }
        #expect(longest < 1)
        // A picture that doesn't change is still from the first sample.
        var still = Stillness(threshold: 2, first: frame(100), at: start)
        #expect(still.observe(frame(100), at: start.addingTimeInterval(0.5)) == 0.5)
        #expect(still.observe(frame(105), at: start.addingTimeInterval(1.25)) == 1.25)
        // A missing sample starts it again.
        #expect(still.observe(nil, at: start.addingTimeInterval(1.5)) == 0)
    }

    @Test("Similarity ranks the nearest line to text that wasn't found")
    func similarity() {
        #expect(Similarity.of("Save game", "save game") == 1)
        #expect(Similarity.of("Save gane", "Save game") > Similarity.of("Load game", "Save game"))
        #expect(Similarity.of("", "Save") == 0)
        // A long line holding the text with a letter misread beats a short
        // line nothing like it: the text is matched against the stretch it
        // best fits.
        let long = "Load & Save Gane, or start a new one from the beginning"
        #expect(Similarity.of(long, "Save game") > Similarity.of("Help", "Save game"))
        #expect(Similarity.of(long, "Save game") > 0.85)
    }

    @Test("A needle's YAML quotes what OCR read, and rounds fractions as the bundles write them")
    func yamlText() {
        #expect(NeedleCut.quoted(#"Say "hi" \ bye"#) == #""Say \"hi\" \\ bye""#)
        #expect(NeedleCut.fraction(0.123456) == "0.1235")
        #expect(NeedleCut.fraction(1) == "1")
        #expect(NeedleCut.fraction(0) == "0")
    }

    @Test("A region needle cut from a flat patch warns that it would match any patch like it; one with an edge doesn't")
    func flatRegionWarns() throws {
        let frame = try Self.frame([(CGRect(x: 250, y: 200, width: 30, height: 16), (0.9, 0.8, 0.2))])
        let flat = try NeedleCut.make(tag: "sky", from: frame, region: CGRect(x: 20, y: 20, width: 40, height: 30), text: false, origin: "a test")
        #expect(flat.warning?.contains("nearly one colour") == true)
        let edged = try NeedleCut.make(tag: "quit", from: frame, region: CGRect(x: 240, y: 190, width: 50, height: 36), text: false, origin: "a test")
        #expect(edged.warning == nil)
        let image = try #require(edged.image)
        #expect(try #require(NeedleCut.brightnessSpread(of: image)) > NeedleCut.flatSpread)
    }

    @Test("The bundle a command names is kept in the session, and the server's saves keep it")
    func bundleSurvivesServerSaves() throws {
        let name = "test-\(UUID().uuidString.prefix(8).lowercased())"
        let server = PuppetSession(name: name, app: "/Applications/Example.app", started: Date(), idleMinutes: 10, maxMinutes: 120)
        try FileManager.default.createDirectory(at: server.folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: server.folder) }
        try server.save()
        // A client names the bundle, as `screen --bundle` does…
        var client = try PuppetSession.load(name)
        client.bundle = "freeware/skifree"
        try client.save()
        // …then the server, holding the copy it started with, saves its own fields.
        var serving = server
        serving.wrappPID = 4242
        serving.stopReason = "asked to stop"
        try serving.saveServerState()
        let after = try PuppetSession.load(name)
        #expect(after.bundle == "freeware/skifree")
        #expect(after.wrappPID == 4242)
        #expect(after.stopReason == "asked to stop")
        #expect(PuppetNeedles.bundleID(of: after) == "freeware/skifree")
    }
}
