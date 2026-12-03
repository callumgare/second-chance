//
//  DXMTVariablesTests.swift
//  WineKitTests
//
//  An app that carries DXMT points its Wine at it; one that doesn't, doesn't.
//

import Foundation
import Testing
@testable import WineKit

@Suite("DXMT's folder")
struct DXMTVariablesTests {
    @Test("Wine looks up DXMT's DLLs in the app's own copy, only when it carries one")
    func pointsWineAtDXMT() throws {
        let wrapp = FileManager.default.temporaryDirectory.appendingPathComponent("dxmt-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: wrapp) }
        #expect(Wine(wrapp: wrapp).variables["WINEDLLPATH_DXMT"] == nil)

        let dxmt = wrapp.appendingPathComponent("Contents/SharedSupport/dxmt")
        try FileManager.default.createDirectory(at: dxmt.appendingPathComponent("x86_64-windows"), withIntermediateDirectories: true)
        #expect(Wine(wrapp: wrapp).variables["WINEDLLPATH_DXMT"] == dxmt.path)
    }
}
