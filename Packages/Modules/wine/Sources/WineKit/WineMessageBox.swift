//
//  WineMessageBox.swift
//  WineKit
//
//  The text of a message box a program showed, from Wine's msgbox debug
//  channel. Wine traces every MessageBox's text as the box opens
//  (`dlls/user32/msgbox.c`, MSGBOX_OnInit): an old game's "DirectDraw Init
//  Failed" or "Please insert the disc" then reaches the log without anyone
//  seeing the box. `Wine.defaultWineDebug` turns the channel on
//  (docs/logging.md#wines-message-boxes).

import Foundation

nonisolated public enum WineMessageBox {
    /// What a traced line holds between the channel and the text:
    /// `0024:trace:msgbox:MSGBOX_OnInit L"…"`.
    static let marker = ":trace:msgbox:MSGBOX_OnInit "

    /// Whether `line` is Wine's trace of a message box opening.
    public static func isTrace(_ line: String) -> Bool {
        line.contains(marker)
    }

    /// The box's text from Wine's trace of it, or nil if `line` isn't one.
    /// The text comes as Wine's `debugstr_w` writes it, `L"…"`, with `\n`,
    /// `\r`, `\t`, `\"` and `\\` escaped and any other character outside
    /// printable ASCII as `\` and four hex digits; it may end `"...` where
    /// Wine cut a long one short.
    public static func text(fromTrace line: String) -> String? {
        guard let range = line.range(of: marker) else { return nil }
        var quoted = line[range.upperBound...].trimmingCharacters(in: .whitespaces)[...]
        guard quoted.hasPrefix("L\"") else { return nil }
        quoted = quoted.dropFirst(2)
        var text = ""
        var scalars = quoted.unicodeScalars[...]
        while let scalar = scalars.popFirst() {
            if scalar == "\"" {
                if String(scalars).hasPrefix("...") { text += "…" }
                return text
            }
            guard scalar == "\\" else {
                text.unicodeScalars.append(scalar)
                continue
            }
            guard let escaped = scalars.popFirst() else { break }
            switch escaped {
            case "n": text += "\n"
            case "r": text += "\r"
            case "t": text += "\t"
            case "\"", "\\": text.unicodeScalars.append(escaped)
            default:
                let digits = String(String.UnicodeScalarView([escaped] + scalars.prefix(3)))
                if digits.count == 4, let value = UInt32(digits, radix: 16) {
                    // Half of a surrogate pair (beyond U+FFFF) is no character
                    // alone; old programs' boxes have none, so it's not pieced together.
                    text.unicodeScalars.append(Unicode.Scalar(value) ?? "\u{FFFD}")
                    scalars = scalars.dropFirst(3)
                } else {
                    text.unicodeScalars.append(contentsOf: ["\\", escaped])
                }
            }
        }
        // No closing quote: the line was cut off. What there is still says something.
        return text.isEmpty ? nil : text
    }
}
