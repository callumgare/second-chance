//
//  ProgramSample.swift
//  ProgramSample
//
//  What a disc, folder or download nobody recognises holds, put together so
//  its program can be identified and added without the files themselves:
//  every folder's path, empty ones too, and every file's path from the top, its size, the md5 of its first 5000
//  bytes (bundles' `file-hash` matcher, as ScummVM's detection tables have
//  it), its SHA-256 while a byte budget lasts, its kind by its first bytes
//  and what WrappKit's readers make of it; and the first bytes themselves
//  of the files most likely to say what the program is. Paths are relative
//  to the top, never where it is on the Mac. Capped (`Limits`) so a folder
//  that turns out to be someone's whole Downloads stays small, and every
//  cap that was reached is said.

import CryptoKit
import Foundation

nonisolated public struct ProgramSample: Sendable {

    /// How much a sample may hold.
    public struct Limits: Sendable {
        /// Files listed; past it, only counted.
        public var maxFiles = 5000
        /// Bytes read to SHA-256 files whole, likeliest files first.
        public var hashBudget = 2 * 1024 * 1024 * 1024
        /// The first bytes kept, and hashed with md5, of each file.
        public var headBytes = 5000
        /// Files whose first bytes go in the sample, and their bytes in all.
        public var maxHeads = 300
        public var headBudget = 1024 * 1024

        public init() {}
    }

    /// What was chosen.
    public enum RootKind: String, Codable, Sendable {
        /// A folder of files: a copied disc, a download's folder.
        case folder
        /// The top of a mounted disc or disc image.
        case volume
        /// One file: a downloaded installer.
        case file
    }

    public struct Entry: Codable, Sendable, Equatable {
        /// From the top, with forward slashes. For a one-file sample, its name.
        public var path: String
        public var size: Int
        /// The md5 of the first `Limits.headBytes` bytes (all of a smaller file).
        public var md5Head: String?
        /// Nil when the budget ran out first, or the file couldn't be read.
        public var sha256: String?
        /// By its first bytes: `pe`, `ne`, `mz`, `ole`, `cab`, `zip`, `text`… (`FileKind`).
        public var kind: String
        /// For a link: where it points, if inside the top; "outside" if not.
        public var linkTarget: String?
        public var analysis: FileAnalysis?
        /// The first bytes are in the sample (`heads/<path>.hex`).
        public var headIncluded = false
        /// Why it couldn't be read, in fixed words.
        public var unreadable: String?
        /// When it was last changed, and made where the file system keeps
        /// that apart (ISO 8601, UTC). A disc's are when it was mastered.
        public var modified: String?
        public var created: String?
        /// Flagged hidden from the Finder (`UF_HIDDEN`): on a disc, often
        /// the ISO 9660 hidden flag, a copy protection's trick.
        public var hidden: Bool?
    }

    public var rootName: String
    public var rootKind: RootKind
    /// The volume's name, for a mounted disc.
    public var volumeName: String?
    public var entries: [Entry]
    /// The first bytes kept, by path.
    public var heads: [String: Data]
    /// Files past `maxFiles`, counted not listed.
    public var filesNotListed = 0
    /// Bytes in every file found, listed or not.
    public var totalBytes = 0
    /// Files whose SHA-256 the budget left out.
    public var filesNotHashed = 0
    /// Files whose first bytes were left out for the heads' caps.
    public var headsLeftOut = 0
    /// Folders and files skipped as the Mac's own (`.DS_Store`, `.Spotlight-V100`…).
    public var skippedSystemItems = 0
    /// Every folder under the top, sorted by path, so the whole layout is
    /// there, folders with nothing in them included; past
    /// `Limits.maxFiles`, counted (`foldersNotListed`).
    public var folders: [Folder] = []
    public var foldersNotListed = 0
    /// What the disc says of itself (`DiscInfo`): for a mounted disc or a
    /// disc image, nil for a folder or a file.
    public var disc: DiscInfo?
    /// Files and folders a copy protection leaves by name (`ProtectionTrace`).
    public var protectionTraces: [ProtectionTrace] = []
    public var limits: Limits

    public struct Folder: Codable, Sendable, Equatable {
        /// From the top, with forward slashes.
        public var path: String
        /// Nothing in it but the Mac's own files (`.DS_Store`), if those.
        public var empty: Bool
        public var modified: String?
        public var created: String?
        public var hidden: Bool?
    }

    /// Look over `root`, a folder, a mounted volume or one file, and
    /// `image`, the disc image it was mounted from if it was. Reads every
    /// file's start and up to the hash budget of whole files, so call it off
    /// the main thread.
    public static func make(of root: URL, image: URL? = nil, limits: Limits = Limits()) throws -> ProgramSample {
        let root = root.standardizedFileURL
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isVolumeKey, .volumeNameKey])
        let isFolder = values.isDirectory ?? false
        let kind: RootKind = !isFolder ? .file : (values.isVolume ?? false) ? .volume : .folder
        var sample = ProgramSample(rootName: root.lastPathComponent, rootKind: kind,
                                   volumeName: kind == .volume ? values.volumeName : nil,
                                   entries: [], heads: [:], limits: limits)
        let found = isFolder ? sample.walk(root) : [(path: root.lastPathComponent, url: root)]
        sample.read(found, root: root)
        sample.protectionTraces = ProtectionTrace.found(in: (sample.folders.map(\.path) + sample.entries.map(\.path))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        if let image {
            sample.disc = DiscInfo.ofImage(image)
            if kind == .volume { sample.disc?.fileSystem = DiscInfo.mount(of: root)?.fileSystem }
        } else if kind == .volume {
            sample.disc = DiscInfo.ofVolume(root)
        }
        return sample
    }

    // MARK: - Finding the files

    /// Names the Mac puts on a disc or in a folder, which say nothing of the program.
    static let systemNames: Set<String> = [
        ".DS_Store", ".Spotlight-V100", ".fseventsd", ".Trashes", ".TemporaryItems", ".DocumentRevisions-V100",
        ".VolumeIcon.icns", "Icon\r",
    ]

    static func isSystemItem(_ name: String) -> Bool {
        systemNames.contains(name) || name.hasPrefix("._")
    }

    /// Every file under `root`, sorted by path, links not followed.
    private mutating func walk(_ root: URL) -> [(path: String, url: URL)] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                                          errorHandler: { _, _ in true }) else { return [] }
        let rootPath = root.resolvingSymlinksInPath().path
        var found: [(path: String, url: URL)] = []
        var folderPaths: [String] = []
        var folderURLs: [String: URL] = [:]
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if Self.isSystemItem(url.lastPathComponent) {
                skippedSystemItems += 1
                // Only for a folder: after a file it skips the last folder entered.
                if values?.isDirectory == true, values?.isSymbolicLink != true { walker.skipDescendants() }
                continue
            }
            let path = Self.relativePath(of: url, under: rootPath)
            if values?.isDirectory == true, values?.isSymbolicLink != true {
                folderPaths.append(path)
                folderURLs[path] = url
                continue
            }
            found.append((path, url))
        }
        folders = Self.folders(folderPaths, files: found.map(\.path))
        if folders.count > limits.maxFiles {
            foldersNotListed = folders.count - limits.maxFiles
            folders = Array(folders.prefix(limits.maxFiles))
        }
        for index in folders.indices {
            guard let url = folderURLs[folders[index].path], let stamp = Stamp(url) else { continue }
            folders[index].modified = stamp.modified
            folders[index].created = stamp.created
            folders[index].hidden = stamp.hidden
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// `paths`, sorted, each saying whether anything (a file, a link or
    /// another folder) is in it.
    static func folders(_ paths: [String], files: [String]) -> [Folder] {
        var holding: Set<String> = []
        for path in paths + files {
            let parts = path.split(separator: "/")
            if parts.count > 1 { holding.insert(parts.dropLast().joined(separator: "/")) }
        }
        return paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { Folder(path: $0, empty: !holding.contains($0)) }
    }

    static func relativePath(of url: URL, under rootPath: String) -> String {
        // The parent resolved, not the file, so a link is named as itself.
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        let name = url.lastPathComponent
        guard parent.hasPrefix(rootPath) else { return name }
        let inner = parent.dropFirst(rootPath.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return inner.isEmpty ? name : "\(inner)/\(name)"
    }

    // MARK: - Reading them

    private mutating func read(_ found: [(path: String, url: URL)], root: URL) {
        let rootPath = root.resolvingSymlinksInPath().path
        var listed = found
        if listed.count > limits.maxFiles {
            filesNotListed = listed.count - limits.maxFiles
            for extra in listed[limits.maxFiles...] {
                totalBytes += (try? extra.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
            listed = Array(listed.prefix(limits.maxFiles))
        }

        var entries: [Entry] = []
        var urls: [String: URL] = [:]
        for (path, url) in listed {
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
            let stamp = Stamp(url)
            if values?.isSymbolicLink == true {
                entries.append(Entry(path: path, size: 0, kind: "link", linkTarget: Self.linkTarget(url, rootPath: rootPath),
                                     modified: stamp?.modified, hidden: stamp?.hidden))
                continue
            }
            let size = values?.fileSize ?? 0
            totalBytes += size
            var entry = Entry(path: path, size: size, kind: "unknown", modified: stamp?.modified, created: stamp?.created,
                              hidden: stamp?.hidden)
            do {
                let head = try Self.head(of: url, count: limits.headBytes)
                entry.md5Head = Insecure.MD5.hash(data: head).map { String(format: "%02x", $0) }.joined()
                entry.kind = FileKind.of(fileAt: url, head: head, size: size).rawValue
                entry.analysis = FileAnalysis.of(url, head: head, kind: FileKind(rawValue: entry.kind) ?? .unknown)
                if Self.wantsHead(path: path, kind: entry.kind) {
                    heads[path] = head
                }
            } catch {
                entry.unreadable = "unreadable"
            }
            urls[path] = url
            entries.append(entry)
        }

        // Whole-file hashes, likeliest to name the program first, then the
        // smallest, until the budget runs out.
        var budget = limits.hashBudget
        let order = entries.indices.filter { entries[$0].unreadable == nil && entries[$0].kind != "link" }
            .sorted { lhs, rhs in
                let (left, right) = (Self.priority(entries[lhs]), Self.priority(entries[rhs]))
                return left != right ? left < right : entries[lhs].size < entries[rhs].size
            }
        for index in order {
            guard entries[index].size <= budget, let url = urls[entries[index].path] else {
                filesNotHashed += 1
                continue
            }
            if let hash = try? Self.sha256(of: url) {
                entries[index].sha256 = hash
                budget -= entries[index].size
            } else {
                entries[index].unreadable = "unreadable"
            }
        }

        // The heads' caps, likeliest first.
        var kept = 0, bytes = 0
        for index in order where heads[entries[index].path] != nil {
            let path = entries[index].path
            guard let head = heads[path] else { continue }
            if kept < limits.maxHeads, bytes + head.count <= limits.headBudget {
                kept += 1
                bytes += head.count
                entries[index].headIncluded = true
            } else {
                heads[path] = nil
                headsLeftOut += 1
            }
        }
        self.entries = entries
    }

    /// A file's or folder's dates and hidden flag, from one `lstat`.
    struct Stamp {
        var modified: String?
        var created: String?
        var hidden: Bool?

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            func date(_ time: timespec) -> String? {
                guard time.tv_sec > 0 else { return nil }
                return Date(timeIntervalSince1970: TimeInterval(time.tv_sec)).formatted(.iso8601)
            }
            modified = date(info.st_mtimespec)
            // Only where it says something the modification date doesn't.
            if info.st_birthtimespec.tv_sec != info.st_mtimespec.tv_sec { created = date(info.st_birthtimespec) }
            hidden = info.st_flags & UInt32(UF_HIDDEN) != 0 ? true : nil
        }
    }

    /// Lower first: programs and installers, their data, text, the rest.
    static func priority(_ entry: Entry) -> Int {
        switch FileKind(rawValue: entry.kind) ?? .unknown {
        case .pe, .ne, .mz, .ole: return 0
        case .cab, .installShieldCab, .msCompress, .zip, .rar, .sevenZip, .lnk: return 1
        case .text, .macBinary, .appleSingle, .binHex: return 2
        default: return entry.path.lowercased().hasSuffix(".hdr") ? 1 : 3
        }
    }

    /// Whether a file's first bytes are worth sending: programs, installers'
    /// own files and the text beside them, never a document of the person's
    /// that strayed into the folder (a picture, a PDF, a song).
    static func wantsHead(path: String, kind: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        if ["inf", "ini", "inx", "ins", "hdr", "id", "lst", "bin", "dat", "cfg", "lng", "url"].contains(ext) { return true }
        switch FileKind(rawValue: kind) ?? .unknown {
        case .pe, .ne, .mz, .ole, .cab, .installShieldCab, .msCompress, .lnk, .macBinary, .appleSingle, .binHex, .director:
            return true
        case .text:
            return ["", "txt", "inf", "ini", "1st", "nfo"].contains(ext)
        default:
            return false
        }
    }

    static func head(of url: URL, count: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: count) ?? Data()
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// A link's target relative to the top, or "outside" for one that
    /// leaves it, whose target could name the person's folders.
    static func linkTarget(_ url: URL, rootPath: String) -> String {
        let target = url.resolvingSymlinksInPath().path
        guard target.hasPrefix(rootPath + "/") else { return "outside" }
        return String(target.dropFirst(rootPath.count + 1))
    }
}
