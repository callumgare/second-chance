//
//  WineRegistry.swift
//  WineKit
//
//  Reading and writing a prefix's registry through Wine's `reg`.

import Foundation
import WrappLogging
import ProcessKit

nonisolated extension Wine {
    public var registry: WineRegistry { WineRegistry(wine: self) }
}

nonisolated public struct WineRegistry: Sendable {
    /// A registry key, as `reg` takes it.
    public struct Key: RawRepresentable, ExpressibleByStringLiteral, Sendable, Equatable {
        public let rawValue: String

        public init(rawValue: String) { self.rawValue = rawValue }
        public init(stringLiteral value: String) { rawValue = value }

        /// Wine's display settings, `EmulateModeset` among them. Wine 10
        /// reads them from here whatever the driver.
        public static let x11Driver: Key = #"HKEY_CURRENT_USER\Software\Wine\X11 Driver"#
        /// The Mac driver's options, `HostWindows` among them.
        public static let macDriver: Key = #"HKEY_CURRENT_USER\Software\Wine\Mac Driver"#
        /// What kind of drive each drive letter is.
        public static let wineDrives: Key = #"HKEY_LOCAL_MACHINE\Software\Wine\Drives"#
        /// Volatile: filled in by the desktop once it has registered the
        /// display devices (`WineDesktop`).
        public static let videoDeviceMap: Key = #"HKLM\HARDWARE\DEVICEMAP\VIDEO"#
    }

    public enum Value: Sendable, Equatable {
        case string(String)
        case dword(UInt32)
    }

    let wine: Wine

    /// Set `name` in `key` to `value`, creating the key if need be.
    ///
    /// A write takes seconds on an idle machine but over a minute with every
    /// core busy, starting the Wine session being most of it; one that runs
    /// for the default ten means the prefix is broken.
    public func set(_ value: Value, for name: String, in key: Key, timeout: TimeInterval = 600) async throws {
        let (type, data) = switch value {
        case .string(let string): ("REG_SZ", string)
        case .dword(let number): ("REG_DWORD", String(number))
        }
        try await wine.run(.wine(["reg", "add", key.rawValue, "/v", name, "/t", type, "/d", data, "/f"]), timeout: timeout)
    }

    /// A string value of `key`, one of the current user's (`HKEY_CURRENT_USER\…`),
    /// as the prefix's `user.reg` keeps it: read from the file, with no
    /// Wine run, so no session is started. Nil when it isn't there. A
    /// session writes the file as it ends, so what a running one has set
    /// may not be in it yet.
    public func savedUserString(_ name: String, in key: Key) -> String? {
        let prefix = #"HKEY_CURRENT_USER\"#
        guard key.rawValue.uppercased().hasPrefix(prefix),
              let text = try? String(contentsOf: wine.prefix.appendingPathComponent("user.reg"), encoding: .utf8)
        else { return nil }
        return Self.savedString(name, in: String(key.rawValue.dropFirst(prefix.count)), of: text)
    }

    /// `name`'s string in `path`'s section of a `.reg` file Wine saved
    /// (sections `[Software\\Wine\\…] <time>`, values `"name"="value"`),
    /// both matched as Windows does, ignoring case.
    static func savedString(_ name: String, in path: String, of text: String) -> String? {
        let header = "[" + path.replacingOccurrences(of: #"\"#, with: #"\\"#).lowercased() + "]"
        let wanted = Self.quoted(name).lowercased() + "="
        var inSection = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                inSection = line.lowercased().hasPrefix(header)
            } else if inSection, line.lowercased().hasPrefix(wanted) {
                let value = line.dropFirst(wanted.count)
                guard value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 else { return nil }
                return String(value.dropFirst().dropLast())
            }
        }
        return nil
    }

    /// Set several values in `key` with one Wine run, through a `.reg` file
    /// `reg import` reads: `set` starts the session again for each.
    public func set(_ values: [(name: String, value: Value)], in key: Key, timeout: TimeInterval = 600) async throws {
        let lines = values.map { "\(Self.quoted($0.name))=\(Self.regData($0.value))" }
        let text = "REGEDIT4\r\n\r\n[\(key.rawValue)]\r\n" + lines.joined(separator: "\r\n") + "\r\n"
        let name = "second-chance-\(UUID().uuidString).reg"
        let file = wine.prefix.appendingPathComponent("drive_c/windows/temp").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try await importFile(atWindowsPath: #"C:\windows\temp\"# + name, timeout: timeout)
    }

    /// `name` as a `.reg` file writes a name or a string.
    static func quoted(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `value` as a `.reg` file writes it.
    static func regData(_ value: Value) -> String {
        switch value {
        case .string(let string): quoted(string)
        case .dword(let number): "dword:" + String(format: "%08x", number)
        }
    }

    /// Delete `name` from `key`. Deleting what isn't there isn't an error.
    public func deleteValue(_ name: String, in key: Key, timeout: TimeInterval = 600) async throws {
        do {
            try await wine.run(.wine(["reg", "delete", key.rawValue, "/v", name, "/f"]), timeout: timeout)
        } catch WineError.executionFailed {
            // reg exits 1 when the key or value doesn't exist.
        }
    }

    /// Import the `.reg` file at `path`, a path as Windows programs see it.
    public func importFile(atWindowsPath path: String, timeout: TimeInterval) async throws {
        try await wine.run(.wine(["reg", "import", path]), timeout: timeout)
    }

    /// `reg query`'s listing of `key`. A timeout stops only `reg`, not the
    /// session, so a check can't end what it's checking on.
    public func values(in key: Key, timeout: TimeInterval) async throws -> String {
        try await wine.output(of: .wine(["reg", "query", key.rawValue]), timeout: timeout, onTimeout: .stopProgram)
    }
}
