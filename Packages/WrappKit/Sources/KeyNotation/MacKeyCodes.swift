//
//  MacKeyCodes.swift
//  KeyNotation
//
//  The Mac virtual keycodes (US layout) the notation's keys are, for a
//  presser that sends keycodes rather than characters: the wrapp pressing a
//  launch's quit keys into a game whose windows it shows itself. The wine
//  module's InProcessHelpers/key_names.m (helperKeyCode) is the in-process
//  helpers' copy of this table; keep the two alike.

nonisolated public extension KeySequence {
    /// A key's virtual keycode, and whether shift types it (`A`, `?`); nil
    /// for a key the notation doesn't name.
    static func macKeyCode(for key: String) -> (code: UInt16, shift: Bool)? {
        if let code = namedKeyCodes[key.lowercased()] { return (code, false) }
        guard key.count == 1 else { return nil }
        if let code = plainKeyCodes[key] { return (code, false) }
        if let code = plainKeyCodes[key.lowercased()] { return (code, true) }
        if let index = shiftedKeyCharacters.firstIndex(of: Character(key)) {
            return plainKeyCodes[String(unshiftedKeyCharacters[index])].map { ($0, true) }
        }
        return nil
    }

    private static let namedKeyCodes: [String: UInt16] = [
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
        "escape": 53, "esc": 53, "forwarddelete": 117, "home": 115, "end": 119,
        "pageup": 116, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98,
        "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    private static let plainKeyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8,
        "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33,
        "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50, " ": 49,
    ]

    /// Each shifted character and the key's own, in step.
    private static let shiftedKeyCharacters = Array("~!@#$%^&*()_+{}|:\"<>?")
    private static let unshiftedKeyCharacters = Array("`1234567890-=[]\\;',./")
}

nonisolated public extension KeySequence.Modifier {
    /// The left one of its keys.
    var macKeyCode: UInt16 {
        switch self {
        case .ctrl: 59
        case .alt: 58
        case .shift: 56
        case .cmd: 55
        }
    }
}
