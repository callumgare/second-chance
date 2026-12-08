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

    public struct InstallShieldInfo: Codable, Sendable, Equatable {
        public var version: Int
        public var fileGroups: [String]?
        public var components: [String]?
    }

    public struct MacInfo: Codable, Sendable, Equatable {
        public var type: String?
        public var creator: String?
        /// The name inside a MacBinary, AppleSingle or BinHex file.
        public var name: String?
        public var resourceForkSize: Int?
        /// The resource fork's resource types (`CODE`, `vers`, `ICN#`…).
        public var resourceTypes: [String]?
        /// Its 'vers' resources: the short version, then the long one
        /// (`1.0.2 — 1.0.2, © 1996 Test Interactive`).
        public var versions: [String]?

        /// Read what the resource fork holds into `resourceTypes` and `versions`.
        mutating func read(fork data: Data) {
            guard let fork = ResourceFork(data: data) else { return }
            resourceTypes = Array(fork.types.prefix(100)).nilIfEmpty
            versions = fork.resources(ofType: "vers").prefix(8).compactMap { Self.version($0.data) }.nilIfEmpty
        }

        /// A 'vers' resource: the version in BCD, its stage, its region,
        /// then two Pascal strings, the short version and the long one.
        static func version(_ data: Data) -> String? {
            guard let major = data.be8(at: 0), let minor = data.be8(at: 1), let stage = data.be8(at: 2),
                  let release = data.be8(at: 3) else { return nil }
            let short = data.pascalString(at: 6)
            let long = data.be8(at: 6).flatMap { data.pascalString(at: 6 + 1 + $0) }
            let stages = [0x20: "d", 0x40: "a", 0x60: "b"]
            var number = "\(String(major, radix: 16)).\(minor >> 4)"
            if minor & 0x0F != 0 { number += ".\(minor & 0x0F)" }
            if let letter = stages[stage] { number += "\(letter)\(release)" }
            let text = [short, long].compactMap { $0?.isEmpty == false ? $0 : nil }
            return text.isEmpty ? number : text.joined(separator: " — ")
        }
    }

    // Windows programs (PE)
    /// The US English version strings, or the first table's.
    public var versionStrings: [String: String]?
    /// Every version string table's key (`040904b0`: language, then code
    /// page), and when there's more than one, every table's strings.
    public var versionLanguages: [String]?
    public var versionTables: [String: [String: String]]?
    /// The languages and code pages VarFileInfo's Translation names, as
    /// the tables' keys are written.
    public var translations: [String]?
    /// The languages the program's resources (dialogs, menus, strings) are
    /// in, as hex language codes (`0409`); neutral ones left out.
    public var resourceLanguages: [String]?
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
    /// The engines and libraries it shows signs of (`EngineSign`): for a
    /// program, `smacker`, `bink`, `director-projector`, `ags`…; for a
    /// data file, what it is to its engine (`director-movie`).
    public var engineSigns: [String]?
    // 16-bit Windows programs (NE)
    public var neModuleName: String?
    public var neTargetOS: Int?
    // MSIs
    public var msiSubject: String?
    /// The Property table's rows that say what's installed (`msiPropertyKeys`).
    public var msiProperties: [String: String]?
    // InstallShield cabinets' headers (`data1.hdr`)
    public var installShield: InstallShieldInfo?
    /// An installer's own text: `setup.ini`, an `.iss` answer file, a `.reg`
    /// file, up to `textLimit` characters.
    public var text: String?
    public var textTruncated: Bool?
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
            let regions = MarkerScan.regions(of: url, overlay: nil)
            analysis.installerFamilies = InstallerFamily.found(in: regions).nilIfEmpty
            analysis.engineSigns = EngineSign.found(in: regions, imports: []).nilIfEmpty
        case .mz:
            analysis.installerFamilies = InstallerFamily.found(in: MarkerScan.regions(of: url, overlay: nil)).nilIfEmpty
        case .director, .riff:
            analysis.engineSigns = EngineSign.ofData(head).map { [$0] }
        case .ole:
            analysis.msiSubject = MSISummary(contentsOf: url)?.subject
            if let data = try? Data(contentsOf: url, options: .alwaysMapped),
               let properties = MSIProperties.read(data: data)?.filter({ msiPropertyKeys.contains($0.key) }), !properties.isEmpty {
                analysis.msiProperties = properties
            }
        case .installShieldCab:
            if let data = try? Data(contentsOf: url, options: .alwaysMapped), let header = InstallShieldHeader(data: data) {
                analysis.installShield = InstallShieldInfo(version: header.majorVersion, fileGroups: header.fileGroups.nilIfEmpty,
                                                           components: header.components.nilIfEmpty)
            }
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
        if Self.wantsText(url.lastPathComponent), let text = TextFile.text(of: url) {
            analysis.text = String(text.prefix(textLimit))
            analysis.textTruncated = text.count > textLimit ? true : nil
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
        let tables = exe.versionTables
        versionLanguages = tables.map { $0.key.lowercased() }.nilIfEmpty
        if tables.count > 1 {
            versionTables = Dictionary(tables.map { ($0.key.lowercased(), $0.strings) }, uniquingKeysWith: { first, _ in first })
        }
        translations = exe.versionTranslations.map { String(format: "%04x%04x", $0.language, $0.codePage) }.nilIfEmpty
        resourceLanguages = Set(exe.resources.prefix(5000).map(\.language)).filter { $0 != 0 }.sorted()
            .prefix(64).map { String(format: "%04x", $0) }.nilIfEmpty
        importedDLLs = exe.importedDLLs.map { $0.lowercased() }.sorted().nilIfEmpty
        sections = exe.sectionNames.nilIfEmpty
        isDLL = exe.isDLL
        subsystem = exe.subsystem
        upxPacked = exe.isUPXPacked ? true : nil
        copyProtection = CopyProtection(sectionNames: exe.sectionNames)?.rawValue
        if let overlay = exe.overlay, !overlay.isEmpty { overlaySize = overlay.count }
        let regions = MarkerScan.regions(of: url, overlay: exe.overlay)
        installerFamilies = InstallerFamily.found(in: regions).nilIfEmpty
        engineSigns = EngineSign.found(in: regions, imports: importedDLLs ?? []).nilIfEmpty
    }

    /// The MSI properties kept: what the installer installs, by whom, and
    /// the codes Windows knows it by.
    static let msiPropertyKeys: Set<String> = [
        "ProductName", "ProductVersion", "Manufacturer", "ProductCode", "UpgradeCode", "ProductLanguage",
    ]

    static let textLimit = 16 * 1024

    /// An installer's own text worth sending whole: InstallShield's
    /// `setup.ini`, answer files (`.iss`) and registry files (`.reg`).
    static func wantsText(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "setup.ini" || lower.hasSuffix(".iss") || lower.hasSuffix(".reg")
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
        if let fork = file.resourceFork { read(fork: fork) }
    }

    /// The most of a resource fork read for its types and versions.
    static let maxForkBytes = 32 << 20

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
        if let forkSize, forkSize <= Self.maxForkBytes {
            var fork = Data(count: forkSize)
            let read = fork.withUnsafeMutableBytes {
                getxattr(url.path, "com.apple.ResourceFork", $0.baseAddress, forkSize, 0, XATTR_NOFOLLOW)
            }
            if read == forkSize { self.read(fork: fork) }
        }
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

    /// Each family once, in `markers`' order.
    public static func found(in url: URL, overlay: Range<Int>?) -> [String] {
        found(in: MarkerScan.regions(of: url, overlay: overlay))
    }

    static func found(in regions: [Data]) -> [String] {
        MarkerScan.found(markers, in: regions)
    }
}

/// The engines and libraries a program was made with, by the DLLs it
/// imports and the marks they leave in it; and a data file's place in its
/// engine, by its header. Only marks that belong to one engine are used.
nonisolated public enum EngineSign {
    static let imports: [String: String] = [
        "smackw32.dll": "smacker", "smackw16.dll": "smacker", "binkw32.dll": "bink", "mss32.dll": "miles",
        "mss16.dll": "miles", "qtmlclient.dll": "quicktime", "qtim32.dll": "quicktime", "fmod.dll": "fmod",
        "bass.dll": "bass", "alleg40.dll": "allegro", "alleg42.dll": "allegro", "sdl.dll": "sdl", "glide2x.dll": "glide",
        "glide3x.dll": "glide", "msvbvm60.dll": "visual-basic", "msvbvm50.dll": "visual-basic", "vb40032.dll": "visual-basic",
        "ir50_32.dll": "indeo", "dxmedia.dll": "directx-media", "d3drm.dll": "direct3d-retained",
    ]

    static let markers: [(family: String, text: String)] = [
        ("director-projector", "XFIR"),
        ("director-projector", "RIFX"),
        ("director", "Macromedia Director"),
        ("authorware", "Authorware"),
        ("mtropolis", "mTropolis"),
        ("ags", "Adventure Game Studio"),
        ("wintermute", "Wintermute Engine"),
        ("game-maker", "Game Maker"),
        ("flash-projector", "Shockwave Flash"),
        ("multimedia-fusion", "Multimedia Fusion"),
        ("click-and-create", "Click & Create"),
        ("smacker", "RAD Game Tools"),
        ("quicktime", "QuickTime"),
    ]

    /// Each sign once: imports' first, then marks', in their lists' order.
    static func found(in regions: [Data], imports dlls: [String]) -> [String] {
        var signs: [String] = []
        for dll in dlls {
            if let sign = imports[dll.lowercased()], !signs.contains(sign) { signs.append(sign) }
        }
        for sign in MarkerScan.found(markers, in: regions) where !signs.contains(sign) {
            signs.append(sign)
        }
        return signs
    }

    /// A data file's sign by its header: a Director file by its codec
    /// (movie, cast, projector, Shockwave), Director 3's RIFF movie.
    static func ofData(_ head: Data) -> String? {
        guard let magic = head.subdata(checked: 0..<4), let codec = head.subdata(checked: 8..<12) else { return nil }
        let text = String(decoding: magic, as: UTF8.self)
        // XFIR is RIFX little-endian: its codec is backwards too.
        let type = String(decoding: text == "XFIR" ? Data(codec.reversed()) : codec, as: UTF8.self)
        switch (text, type) {
        case ("RIFF", "RMMP"): return "director-movie"
        case ("RIFF", _): return nil
        case (_, "MV93"), (_, "MV85"), (_, "MMMF"): return "director-movie"
        case (_, "MC95"), (_, "MCxx"): return "director-cast"
        case (_, "APPL"): return "director-projector"
        case (_, "FGDM"): return "shockwave-movie"
        case (_, "FGDC"): return "shockwave-cast"
        default: return "director"
        }
    }
}

/// Finding makers' and engines' marks in a program: its first megabyte
/// and its overlay's start, where each puts its own, in ASCII or UTF-16.
nonisolated enum MarkerScan {
    static let scanBytes = 1 << 20
    static let overlayBytes = 256 << 10

    static func regions(of url: URL, overlay: Range<Int>?) -> [Data] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return [] }
        var regions = [data.prefix(scanBytes)]
        if let overlay, overlay.lowerBound < data.count {
            let end = min(overlay.lowerBound + overlayBytes, data.count)
            regions.append(data[overlay.lowerBound..<end])
        }
        return regions
    }

    /// Each family once, in `markers`' order.
    static func found(_ markers: [(family: String, text: String)], in regions: [Data]) -> [String] {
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

nonisolated extension FileAnalysis {
    /// Every language the program says it's in, by name where macOS knows
    /// the code (`en_US`), else in hex: its tables', its translations' and
    /// its resources', each once.
    public var languageNames: [String] {
        let tables = (versionLanguages ?? []) + (translations ?? [])
        let codes = tables.compactMap { Int($0.prefix(4), radix: 16) }
            + (resourceLanguages ?? []).compactMap { Int($0, radix: 16) }
        var names: [String] = []
        for code in codes {
            let name = code == 0 ? "neutral"
                : Locale.identifier(fromWindowsLocaleCode: code) ?? String(format: "%04x", code)
            if !names.contains(name) { names.append(name) }
        }
        return names
    }
}
