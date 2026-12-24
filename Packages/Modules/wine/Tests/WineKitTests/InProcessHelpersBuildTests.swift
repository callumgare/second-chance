//
//  InProcessHelpersBuildTests.swift
//  WineKitTests
//
//  The order build-in-process-helpers.sh links the helpers in, which is the
//  order their constructors run in.

import Foundation
import Testing

@Suite("In-process helpers' build")
struct InProcessHelpersBuildTests {
    /// The files the script links, in order.
    private static func linked() throws -> [String] {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: package.appendingPathComponent("build-in-process-helpers.sh"), encoding: .utf8)
        return script.matches(of: /"\$\{HELPERS_DIR\}\/(\w+\.m)"/).map { String($0.output.1) }
    }

    /// Its socket answers as soon as its constructor has run. Linked before
    /// wine_host_screen.m, a `hello` asked at once was answered without
    /// `shownby`, and WrappPuppeteer never found the game's window.
    @Test("Puppet control is linked last, so it answers once every other helper is set up")
    func puppetControlIsLast() throws {
        #expect(try Self.linked().last == "puppet_control.m")
    }

    @Test("The pointer's wrappers go around the notch's, so they're linked after them")
    func virtualPointerFollowsNotch() throws {
        let files = try Self.linked()
        let notch = try #require(files.firstIndex(of: "display_below_notch.m"))
        let pointer = try #require(files.firstIndex(of: "virtual_pointer.m"))
        #expect(notch < pointer)
    }

    /// dyld lists an inserted library before the program but in an old enough
    /// Intel one, so image 0 was the helpers' own dylib in a native ScummVM,
    /// and its pointer was never redirected.
    @Test("No helper takes the first loaded image for the program: mainImage finds it")
    func programIsNotTakenToBeFirst() throws {
        let helpers = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("InProcessHelpers")
        for file in try Self.linked() {
            let source = try String(contentsOf: helpers.appendingPathComponent(file), encoding: .utf8)
            #expect(!source.contains(/_dyld_get_image_\w+\(0\)/), "\(file)")
        }
    }
}
