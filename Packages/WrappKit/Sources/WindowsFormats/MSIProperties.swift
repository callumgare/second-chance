//
//  MSIProperties.swift
//  WindowsFormats
//
//  An MSI's Property table: ProductName, ProductVersion, Manufacturer,
//  ProductCode, UpgradeCode, ProductLanguage and the rest, which say what
//  the installer installs more surely than its summary's subject. A table
//  is a stream of its own (`!Property`), stored a column at a time, each
//  string cell a number into the string pool: `!_StringPool` gives each
//  string's length (and the code page, and whether those numbers are three
//  bytes rather than two), `!_StringData` the strings one after another.
//  Wine's msi/string.c reads them the same way.

import CoreFoundation
import Foundation

nonisolated public enum MSIProperties {

    /// The Property table, or nil if `data` isn't an MSI with one. Up to
    /// `limit` rows.
    public static func read(data: Data, limit: Int = 5000) -> [String: String]? {
        guard let file = CompoundFile(data) else { return nil }
        var named: [String: String] = [:]
        for raw in file.streamNames { named[MSIStreams.decode(raw)] = raw }
        guard let poolName = named["!_StringPool"], let dataName = named["!_StringData"],
              let tableName = named["!Property"],
              let pool = file.stream(named: poolName), let stringData = file.stream(named: dataName),
              let table = file.stream(named: tableName),
              let strings = Self.strings(pool: pool, data: stringData) else { return nil }
        let width = strings.longReferences ? 3 : 2
        let rows = min(table.count / (2 * width), limit)
        func reference(_ offset: Int) -> Int? {
            guard let low = table.u16(at: offset) else { return nil }
            guard width == 3 else { return low }
            return table.u8(at: offset + 2).map { low | $0 << 16 }
        }
        var properties: [String: String] = [:]
        for row in 0..<rows {
            guard let key = reference(row * width).flatMap({ strings.value($0) }),
                  let value = reference((table.count / (2 * width) + row) * width).flatMap({ strings.value($0) })
            else { continue }
            properties[key] = value
        }
        return properties
    }

    struct StringPool {
        var values: [String?]
        var longReferences: Bool

        /// String `id`; 0 is no string.
        func value(_ id: Int) -> String? {
            id > 0 && id < values.count ? values[id] : nil
        }
    }

    /// The pool: a header (the code page, its top bit saying references
    /// are three bytes), then each string's length and reference count.
    /// A string over 64 KB takes two entries: an empty one, then its length.
    static func strings(pool: Data, data: Data, limit: Int = 200_000) -> StringPool? {
        guard let low = pool.u16(at: 0), let high = pool.u16(at: 2) else { return nil }
        let codePage = low | (high & 0x7FFF) << 16
        let encoding = Self.encoding(codePage: codePage)
        var values: [String?] = [nil]
        var entry = 1
        var offset = 0
        let count = pool.count / 4
        while entry < count, values.count < limit {
            guard let length = pool.u16(at: entry * 4), let references = pool.u16(at: entry * 4 + 2) else { break }
            if length == 0, references == 0 {
                values.append(nil)
                entry += 1
                continue
            }
            var size = length
            if length == 0 {
                guard let lowWord = pool.u16(at: entry * 4 + 4), let highWord = pool.u16(at: entry * 4 + 6) else { break }
                size = highWord << 16 | lowWord
                entry += 2
            } else {
                entry += 1
            }
            guard offset + size <= data.count else { break }
            let bytes = data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + size))
            values.append(String(data: bytes, encoding: encoding) ?? String(data: bytes, encoding: .isoLatin1))
            offset += size
        }
        return StringPool(values: values, longReferences: high & 0x8000 != 0)
    }

    /// A Windows code page's encoding; Windows-1252 for none (0, the
    /// system's), or one macOS doesn't know.
    static func encoding(codePage: Int) -> String.Encoding {
        switch codePage {
        case 0, 1252: return .windowsCP1252
        case 65001: return .utf8
        default:
            let encoding = CFStringConvertWindowsCodepageToEncoding(UInt32(codePage))
            guard encoding != kCFStringEncodingInvalidId else { return .windowsCP1252 }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
        }
    }
}
