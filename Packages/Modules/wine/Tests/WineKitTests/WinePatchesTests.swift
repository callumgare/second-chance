//
//  WinePatchesTests.swift
//  WineKitTests
//
//  WINE.PATCH's patches, by name.

import Foundation
import Testing
@testable import WineExecutor
import WrappModuleKit

@Suite("Wine patches")
struct WinePatchesTests {
    @Test func eachPatchIsNamedAsItsFunctionIs() {
        #expect(WinePatch.all.keys.sorted() == ["keep-thread-handles"])
        #expect(WinePatch.all["keep-thread-handles"]?.revision == KeepThreadHandles.revision)
    }

    @Test func aNamedPatchIsFound() throws {
        let patches = try WinePatch.named(["keep-thread-handles"], origin: "Wrappfile:3")
        #expect(patches.map(\.name) == ["keep-thread-handles"])
    }

    @Test func anUnknownPatchOrNoneIsARecipeFailure() {
        for names in [["no-such-patch"], []] {
            #expect {
                try WinePatch.named(names, origin: "Wrappfile:3")
            } throws: { error in
                guard case .recipe(let message) = error as? StepFailure else { return false }
                return message.hasPrefix("Wrappfile:3:")
            }
        }
    }

    @Test func applyingInATreeSaysWhetherItWasAlreadyMade() throws {
        let tree = try KeepThreadHandlesTests.tree(prefixCopy: nil)
        defer { try? FileManager.default.removeItem(at: tree) }
        let patch = try #require(WinePatch.all["keep-thread-handles"])
        #expect(try patch.apply(tree) == false)
        #expect(try patch.apply(tree) == true)
    }
}
