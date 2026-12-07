//
//  FileAnalysis.swift
//  ProgramSample
//
//  What WrappKit's readers make of one file in a sample: a Windows
//  program's version strings, imports, sections and the installer it was
//  made with; a 16-bit one's module name; an MSI's subject; a shortcut's
//  target; autorun.inf's keys; a Mac file's type and creator. Every reader
//  bounds-checks what it reads, so a damaged file gives less, never a crash.

import ClassicMacFormats
import Darwin
import Foundation
import WindowsFormats

nonisolated public struct FileAnalysis: Codable, Sendable, Equatable {
    public struct Shortcut: Codable, Sendable, Equatable {
        public var target: String?
        public var arguments: String?
        public var workingDirectory: String?
    }

    public struct MacInfo: Codable, Sendable, Equatable {
        public var type: String?
        public var creator: String?
        /// The name inside a MacBinary, AppleSingle or BinHex file.
        public var name: String?
        public var resourceForkSize: Int?
    }

    // Windows programs (PE)
    public var versionStrings: [String: String]?
    public var importedDLLs: [String]?
    public var sections: [String]?
    public var isDLL: Bool?
    /// 2 a Windows program, 3 a console one.
    public var subsystem: Int?
    public var upxPacked: Bool?
    /// `securom`, `safedisc`, `starforce`.
    public var copyProtection: String?
    /// Bytes after the image's sections: an installer's payload.
    public var overlaySize: Int?
    /// The installer maker's marks found in it (`InstallerFamily`).
    public var installerFamilies: [String]?
    // 16-bit Windows programs (NE)
    public var neModuleName: String?
    public var neTargetOS: Int?
    // MSIs
    public var msiSubject: String?
    // Shortcuts
    public var shortcut: Shortcut?
    // autorun.inf
    public var autorun: [String: String]?
    // Mac files
    public var mac: MacInfo?

    var isEmpty: Bool { self == FileAnalysis() }

    public init() {}

    /// Nil when nothing was learned.
    public static func of(_ url: URL, head: Data, kind: FileKind) -> FileAnalysis? {
        var analysis = FileAnalysis()
        switch kind {
        case .pe:
            analysis.readPE(url)
        case .ne:
            if let data = try? Data(contentsOf: url, options: .alwaysMapped), let ne = NEExecutable(data: data) {
                analysis.neModuleName = ne.moduleName
                analysis.neTargetOS = ne.targetOS
            }
            analysis.installerFamilies = InstallerFamily.found(in: url, overlay: nil).nilIfEmpty
        case .mz:
            analysis.installerFamilies = InstallerFamily.found(in: url, overlay: nil).nilIfEmpty
        case .ole:
            analysis.msiSubject = MSISummary(contentsOf: url)?.subject
        case .lnk:
            if let data = try? Data(contentsOf: url), let link = ShellLink(data: data) {
                analysis.shortcut = Shortcut(target: link.target ?? link.relativePath, arguments: link.arguments,
                                             workingDirectory: link.workingDirectory)
            }
        case .macBinary:
            if let data = try? Data(contentsOf: url, options: .alwaysMapped), let file = MacBinary.decode(data) {
                analysis.mac = MacInfo(file)
            }
        case .appleSingle:
            if let data = try? Data(contentsOf: url, options: .alwaysMapped),
               let file = AppleSingle.decode(data, name: url.lastPathComponent) {
                analysis.mac = MacInfo(file)
            }
        case .binHex:
            if let data = try? Data(contentsOf: url, options: .alwaysMapped), let file = BinHex.decode(data) {
                analysis.mac = MacInfo(file)
            }
        case .text where url.lastPathComponent.lowercased() == "autorun.inf":
            analysis.autorun = TextFile.text(of: url).flatMap(Self.autorunKeys)
        default:
            break
        }
        if analysis.mac == nil {
            analysis.mac = MacInfo(finderInfoOf: url)
        }
        return analysis.isEmpty ? nil : analysis
    }

    private mutating func readPE(_ url: URL) {
        guard let exe = WindowsExecutable(contentsOf: url) else { return }
        let strings = exe.versionStrings
        versionStrings = strings.isEmpty ? nil : strings
        importedDLLs = exe.importedDLLs.map { $0.lowercased() }.sorted().nilIfEmpty
        sections = exe.sectionNames.nilIfEmpty
        isDLL = exe.isDLL
        subsystem = exe.subsystem
        upxPacked = exe.isUPXPacked ? true : nil
        copyProtection = CopyProtection(sectionNames: exe.sectionNames)?.rawValue
        if let overlay = exe.overlay, !overlay.isEmpty { overlaySize = overlay.count }
        installerFamilies = InstallerFamily.found(in: url, overlay: exe.overlay).nilIfEmpty
    }

    /// `[autorun]`'s keys, lower-cased: `open`, `icon`, `label`, `shellexecute`…
    static func autorunKeys(_ text: String) -> [String: String]? {
        var keys: [String: String] = [:]
        var inAutorun = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inAutorun = line.lowercased().hasPrefix("[autorun")
                continue
            }
            guard inAutorun, !line.hasPrefix(";"), let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { keys[key] = value }
        }
        return keys.isEmpty ? nil : keys
    }
}

nonisolated extension FileAnalysis.MacInfo {
    init(_ file: MacFile) {
        self.init(type: file.type, creator: file.creator, name: file.name, resourceForkSize: file.resourceFork?.count)
    }

    /// The type and creator a Mac volume keeps for the file, and its
    /// resource fork's size; nil when it has neither, as on a Windows disc.
    init?(finderInfoOf url: URL) {
        var info = [UInt8](repeating: 0, count: 32)
        let infoLength = getxattr(url.path, "com.apple.FinderInfo", &info, info.count, 0, XATTR_NOFOLLOW)
        let forkLength = getxattr(url.path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW)
        var type: String?, creator: String?
        if infoLength >= 8 {
            let code = { (range: Range<Int>) -> String? in
                let bytes = Array(info[range])
                guard bytes.contains(where: { $0 != 0 }) else { return nil }
                return String(bytes: bytes, encoding: .macOSRoman)
            }
            type = code(0..<4)
            creator = code(4..<8)
        }
        let forkSize = forkLength > 0 ? forkLength : nil
        guard type != nil || creator != nil || forkSize != nil else { return nil }
        self.init(type: type, creator: creator, name: nil, resourceForkSize: forkSize)
    }
}

/// The installer makers whose marks old setup programs carry, found in a
/// program's first megabyte and its overlay's start, where each puts its own.
nonisolated public enum InstallerFamily {
    static let markers: [(family: String, text: String)] = [
        ("installshield", "InstallShield"),
        ("inno-setup", "Inno Setup"),
        ("nsis", "Nullsoft"),
        ("wise", "Wise Installation"),
        ("wise", "WiseMain"),
        ("setup-factory", "Setup Factory"),
        ("installaware", "InstallAware"),
        ("ghost-installer", "Ghost Installer"),
        ("smart-install-maker", "Smart Install Maker"),
        ("createinstall", "CreateInstall"),
        ("7zip-sfx", "7-Zip"),
        ("winzip-sfx", "WinZip Self-Extractor"),
        ("winrar-sfx", "WinRAR SFX"),
        ("msi-bootstrapper", "msiexec"),
        ("clickteam-install", "Clickteam"),
    ]

    static let scanBytes = 1 << 20
    static let overlayBytes = 256 << 10

    /// Each family once, in `markers`' order.
    public static func found(in url: URL, overlay: Range<Int>?) -> [String] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return [] }
        var regions = [data.prefix(scanBytes)]
        if let overlay, overlay.lowerBound < data.count {
            let end = min(overlay.lowerBound + overlayBytes, data.count)
            regions.append(data[overlay.lowerBound..<end])
        }
        var families: [String] = []
        for (family, text) in markers where !families.contains(family) {
            let ascii = Data(text.utf8)
            let wide = Data(text.utf8.flatMap { [$0, 0] })
            if regions.contains(where: { $0.range(of: ascii) != nil || $0.range(of: wide) != nil }) {
                families.append(family)
            }
        }
        return families
    }
}

nonisolated extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
