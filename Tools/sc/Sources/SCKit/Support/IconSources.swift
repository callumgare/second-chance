import CryptoKit
import Foundation
import ProcessKit

/// What each checked-in `.icns` was compiled from: a hash of its `.icon`
/// folder, kept in `Tools/sc/icon-sources.json` by `sc generate`.
///
/// actool's output isn't the same on every Mac: the same `.icon` renders
/// with pixels a little apart (up to 17 of 255 in a channel) on another Mac
/// or Xcode, so comparing bytes rewrote every `.icns` made elsewhere. An
/// `.icns` whose `.icon` hashes as recorded is left be, without running
/// actool; only a changed (or new) icon is compiled again.
nonisolated struct IconSources: Equatable {
    /// Where the record is kept, from the repo's root. Outside `Modules/`,
    /// where a file added to a module's folder would need a new release.
    static let path = "Tools/sc/icon-sources.json"

    /// Each `.icns` (its path from the repo's root) and its `.icon`'s hash.
    var hashes: [String: String] = [:]

    /// The hash of an `.icon` folder and how it's compiled: each file's path
    /// within it and its bytes, in order of path. Finder's `.DS_Store` isn't
    /// part of the icon.
    static func hash(of icon: URL, name: String) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data("actool \(IconCompile.settings) --app-icon \(name)\n".utf8))
        guard let walk = FileManager.default.enumerator(atPath: icon.path) else {
            throw SCError("Couldn't read \(icon.path).")
        }
        var files: [String] = []
        for case let path as String in walk where (path as NSString).lastPathComponent != ".DS_Store" {
            if walk.fileAttributes?[.type] as? FileAttributeType == .typeRegular { files.append(path) }
        }
        for path in files.sorted() {
            let bytes = try Data(contentsOf: icon.appendingPathComponent(path))
            hasher.update(data: Data("\(path)\0\(bytes.count)\0".utf8))
            hasher.update(data: bytes)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The record in `file`, or an empty one when there's none yet.
    static func load(_ file: URL) throws -> IconSources {
        guard FileManager.default.fileExists(atPath: file.path) else { return IconSources() }
        return IconSources(hashes: try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file)))
    }

    /// The record as it's written: sorted, one icon a line, so a change
    /// diffs as the lines of the icons it touched.
    var encoded: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(hashes) + Data("\n".utf8)
        }
    }
}
