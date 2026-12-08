//
//  InstallShieldHeader.swift
//  WindowsFormats
//
//  What an InstallShield cabinet's header (`data1.hdr`, or `data1.cab`
//  when it carries its own) says the installer is made of: its file groups
//  (`Program Files`, `Movies`…) and its components, by name. The header
//  starts "ISc(", then its version and where its cabinet descriptor is; the
//  descriptor lists up to 71 file groups and 71 components, each a chain of
//  (name, descriptor, next) entries. unshield's libunshield reads it the
//  same way. Names are C strings, UTF-16 from InstallShield 17 on.

import Foundation

nonisolated public struct InstallShieldHeader: Sendable, Equatable {
    /// The header's version word, as it is, and the InstallShield version
    /// it says (5 to 2000s'), as unshield works it out; 0 if it can't.
    public let version: Int
    public let majorVersion: Int
    public let fileGroups: [String]
    public let components: [String]

    static let signature = 0x2863_5349  // "ISc("
    static let maxGroups = 71
    static let maxNames = 500

    /// Nil unless `data` starts with an InstallShield cabinet header whose
    /// cabinet descriptor is in it.
    public init?(data: Data) {
        guard data.u32(at: 0) == Self.signature, let version = data.u32(at: 4),
              let descriptor = data.u32(at: 12), let size = data.u32(at: 16),
              descriptor > 0, size > 0, descriptor + 0x15A + Self.maxGroups * 4 <= data.count else { return nil }
        self.version = version
        switch version >> 24 {
        case 1: majorVersion = (version >> 12) & 0xF
        case 2, 4: majorVersion = (version & 0xFFFF) / 100
        default: majorVersion = 0
        }
        // Names are UTF-16 from InstallShield 17 on.
        let wide = majorVersion >= 17
        fileGroups = Self.names(data, descriptor: descriptor, table: descriptor + 0x3E, wide: wide)
        components = Self.names(data, descriptor: descriptor, table: descriptor + 0x15A, wide: wide)
    }

    /// The names in one of the descriptor's tables: each slot starts a
    /// chain of entries, every offset counted from the descriptor.
    private static func names(_ data: Data, descriptor: Int, table: Int, wide: Bool) -> [String] {
        var names: [String] = []
        var seen: Set<Int> = []
        for slot in 0..<maxGroups {
            var offset = data.u32(at: table + slot * 4) ?? 0
            while offset != 0, names.count < maxNames, seen.insert(offset).inserted,
                  let nameOffset = data.u32(at: descriptor + offset),
                  let next = data.u32(at: descriptor + offset + 8) {
                if let name = string(data, at: descriptor + nameOffset, wide: wide), !names.contains(name) {
                    names.append(name)
                }
                offset = next
            }
        }
        return names
    }

    /// A NUL-ended name, in UTF-16 or Windows-1252.
    private static func string(_ data: Data, at offset: Int, wide: Bool) -> String? {
        guard offset >= 0, offset < data.count else { return nil }
        let rest = [UInt8](data[(data.startIndex + offset)...].prefix(512))
        let name: String
        if wide {
            let units = stride(from: 0, to: rest.count - 1, by: 2).lazy
                .map { UInt16(rest[$0]) | UInt16(rest[$0 + 1]) << 8 }.prefix { $0 != 0 }
            name = String(decoding: Array(units), as: UTF16.self)
        } else {
            name = String(data: Data(rest.prefix { $0 != 0 }), encoding: .windowsCP1252) ?? ""
        }
        return name.isEmpty ? nil : name
    }
}
