//
//  WineMessageBoxTests.swift
//  WineKitTests
//
//  A message box's text from Wine's msgbox trace
//  (docs/logging.md#wines-message-boxes).

import Testing
@testable import WineKit

@Suite("Wine's message box traces")
struct WineMessageBoxTests {
    @Test("A box's text is read from its trace")
    func plain() {
        let line = #"0024:trace:msgbox:MSGBOX_OnInit L"DirectDraw Init Failed""#
        #expect(WineMessageBox.isTrace(line))
        #expect(WineMessageBox.text(fromTrace: line) == "DirectDraw Init Failed")
    }

    @Test("Wine's escapes are undone")
    func escapes() {
        let line = #"0130:trace:msgbox:MSGBOX_OnInit L"Couldn't open \"C:\\Game\\data.dat\".\n\tInsert disc 2.""#
        #expect(WineMessageBox.text(fromTrace: line) == "Couldn't open \"C:\\Game\\data.dat\".\n\tInsert disc 2.")
    }

    @Test("A character outside printable ASCII is four hex digits")
    func hexEscapes() {
        let line = #"0024:trace:msgbox:MSGBOX_OnInit L"Caf\00e9 \2014 \00a9 1997""#
        #expect(WineMessageBox.text(fromTrace: line) == "Café — © 1997")
    }

    @Test("A text Wine cut short ends with an ellipsis")
    func truncated() {
        let line = #"0024:trace:msgbox:MSGBOX_OnInit L"A very long message"..."#
        #expect(WineMessageBox.text(fromTrace: line) == "A very long message…")
    }

    @Test("The line as Wine 11.23 writes it for msiexec's usage box, cut short")
    func realLine() throws {
        // From `wine msiexec /?` with WINEDEBUG=-all,err+all,trace+msgbox (2026-12-06).
        // swiftlint:disable:next line_length - the line as Wine wrote it, kept whole
        let line = #"0158:trace:msgbox:MSGBOX_OnInit L"Windows Installer 4.5.6001.22308\n\nUsage:\nmsiexec command {required parameter} [optional parameter]\n\nInstall a product:\n\t/i {package|product_code} [property]\n\t/package {package|product_code} [property]\n\t/a package [property]\nRepair an installation:\n\t/f[p|o|e|d|c|a|u|m|s|v] {p"..."#
        let text = try #require(WineMessageBox.text(fromTrace: line))
        #expect(text.hasPrefix("Windows Installer 4.5.6001.22308\n\nUsage:\nmsiexec command"))
        #expect(text.contains("\t/i {package|product_code} [property]"))
        #expect(text.hasSuffix("{p…"))
    }

    @Test("Other lines aren't a box's trace")
    func otherLines() {
        #expect(WineMessageBox.text(fromTrace: "0024:err:vulkan:vulkan_init_once Failed to load libvulkan.1.dylib") == nil)
        #expect(!WineMessageBox.isTrace("0024:trace:dialog:DIALOG_CreateIndirect L\"About\""))
    }
}
