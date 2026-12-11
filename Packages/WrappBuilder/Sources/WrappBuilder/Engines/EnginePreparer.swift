//
//  EnginePreparer.swift
//  WrappBuilder
//
//  Turning an engine version's downloads into the tree a wrapp gets, on
//  any Mac, with the tools every macOS has.

import Foundation
import Logging
import ProcessKit

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.WrappBuilder.EnginePreparer")

/// Prepares an engine version (docs/modules.md#engine-packages): fetches its
/// package's sources, has its module's Swift lay them out as a wrapp's
/// `Contents/` (`BuildModule.prepare`), lists the files, and hashes the
/// tree, which must be the package's `prepared` when it has one, then signs
/// what the module said needs it. Uses only what every macOS has (`tar`,
/// `ditto`, `hdiutil`, `codesign`), so it runs on the person's Mac as it
/// does on ours.
///
/// The hash is taken before signing: `codesign` writes a different ad hoc
/// signature for the same file on another macOS (15.6 and 26.2 do), so a
/// signed tree's hash would only hold on the macOS it was made on.
public nonisolated struct EnginePreparer: Sendable {
    let downloader: Downloader

    public init(downloader: Downloader) {
        self.downloader = downloader
    }

    /// A prepared engine: its tree and that tree's hash, before signing.
    public struct Prepared: Sendable {
        public let module: String
        public let version: String
        public let tree: URL
        public let hash: String
    }

    /// Prepare `version` of `module` (its newest with a package when nil)
    /// into `tree`, which must not exist yet. `checked` false leaves a hash
    /// that isn't the package's to the caller, for making a new version.
    public func prepare(_ module: ModuleFolder, version: String? = nil, into tree: URL, checked: Bool = true,
                        progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Prepared {
        let id = module.manifest.id
        guard let (version, package) = module.manifest.package(version: version) else {
            throw EngineError("\(id) has no engine package\(version.map { " for version \($0)" } ?? "")")
        }
        guard let native = module.manifest.native.flatMap(BuildModules.native) else {
            throw EngineError("\(id) has no Swift to prepare its engine")
        }
        var sources: [String: URL] = [:]
        for source in package.sources {
            progress("Downloading \(source.id)")
            sources[source.id] = try await downloader.fetch(source.request).file
        }
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        progress("Preparing \(id) \(version)")
        let job = EngineJob(sources: sources, package: package, has: module.manifest.has(version: version), tree: tree, scratch: scratch)
        let toSign = try await native.prepare(job)
        try await Blocking.run { try EngineTree.writeList(module: id, in: tree) }
        let hash = try await Blocking.run { try EngineTree.hash(of: tree) }
        logger.notice("[Engine] Prepared \(id) \(version): \(hash)")
        if checked, let expected = package.prepared, expected != hash {
            throw EngineError("\(id) \(version) prepared as \(hash), not the \(expected) its package says")
        }
        progress("Signing \(id) \(version)")
        try await job.sign(toSign)
        logger.notice("[Engine] Signed \(toSign.count) of \(id)'s files")
        return Prepared(module: id, version: version, tree: tree, hash: hash)
    }
}

/// What a module's `prepare` works with: its package's downloaded sources
/// by id, the tree to lay them out in, and a folder of its own to unpack
/// into, removed afterwards.
public nonisolated struct EngineJob: Sendable {
    public let sources: [String: URL]
    public let package: EnginePackage
    /// What the version being prepared has (`ModuleManifest.Version.has`):
    /// a fix it has needs no patch of ours.
    public let has: Set<String>
    public let tree: URL
    public let scratch: URL

    public func source(_ id: String) throws -> URL {
        guard let url = sources[id] else { throw EngineError("no source \(id) was downloaded") }
        return url
    }

    /// Run one of the system's tools, failing with what it said.
    func run(_ tool: String, _ arguments: [String]) async throws {
        let result = try await Process.output(of: tool, arguments)
        guard result.succeeded else {
            let said = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw EngineError("\((tool as NSString).lastPathComponent) \(arguments.first ?? "") failed (\(result.status)): \(said)")
        }
    }

    /// Attach a disk image read-only at `mount`, giving up (and releasing
    /// it) if the attach hangs (`DiskImage.attach`).
    func attach(_ image: URL, at mount: URL) async throws {
        let result = try await DiskImage.attach(image, options: ["-mountpoint", mount.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet"])
        guard result.succeeded else {
            let said = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw EngineError("hdiutil attach failed (\(result.status)): \(said)")
        }
    }

    /// Ad hoc sign `files`, one at a time, deepest first. Signing a
    /// framework's binary seals the framework: the hashes of every file in
    /// it go into its `_CodeSignature`, so its files must be signed before
    /// it ("a sealed resource is missing or invalid"), and not at the same
    /// time as it, which trips over the seal being written.
    func sign(_ files: [URL]) async throws {
        let deepestFirst = files.sorted {
            let (left, right) = ($0.pathComponents.count, $1.pathComponents.count)
            return left != right ? left > right : $0.path < $1.path
        }
        for file in deepestFirst {
            try await run("/usr/bin/codesign", ["--force", "--sign", "-", file.path])
        }
    }

    /// Which of `files` have no signature, asked a few at once.
    func unsigned(_ files: [URL]) async throws -> [URL] {
        var unsigned: Set<URL> = []
        var next = files.makeIterator()
        try await withThrowingTaskGroup(of: URL?.self) { group in
            func add() -> Bool {
                guard let file = next.next() else { return false }
                group.addTask {
                    let check = try await Process.output(of: "/usr/bin/codesign", ["-dvv", file.path])
                    return check.succeeded ? nil : file
                }
                return true
            }
            for _ in 0..<8 where add() {}
            while let result = try await group.next() {
                if let result { unsigned.insert(result) }
                _ = add()
            }
        }
        return files.filter(unsigned.contains)
    }
}

nonisolated extension WineBuild {
    /// What a version must have (`has:`) for its Mac driver to load the
    /// in-process helpers, from `WINEMAC_PLUGINS`.
    static let pluginHook = "plugin-hook"

    /// A build from wine-mac-builds (`wine-mac-builds`: Wine with every
    /// library it needs, GStreamer and MoltenVK among them, found through
    /// its own run paths, its tree, licences and all, at the archive's top)
    /// in `SharedSupport/wine`, and `Frameworks` left empty for the
    /// launcher's. cabextract (`cabextract`, wine-mac-builds' build of it,
    /// `bin/cabextract` under its archive's top folder) is kept in
    /// `build-tools/`, for winetricks; it comes signed and stays so.
    public static func prepare(_ job: EngineJob) async throws -> [URL] {
        let wine = job.tree.appendingPathComponent("SharedSupport/wine")
        try FileManager.default.createDirectory(at: wine, withIntermediateDirectories: true)
        try await job.run("/usr/bin/tar", ["-xf", try job.source("wine-mac-builds").path, "-C", wine.path,
                                           "--strip-components=1"])
        guard FileManager.default.fileExists(atPath: wine.appendingPathComponent("bin/wine").path) else {
            throw EngineError("the Wine download has no bin/wine where it was expected")
        }
        try FileManager.default.createDirectory(at: job.tree.appendingPathComponent("Frameworks"), withIntermediateDirectories: true)

        // cabextract, which winetricks needs for any verb that unpacks a
        // Microsoft redistributable (directmusic, d3dx9, vcrun): kept for
        // builds, and never installed into a wrapp.
        let cabextract = job.tree.appendingPathComponent("\(EngineTree.buildTools)/cabextract")
        try FileManager.default.createDirectory(at: cabextract.deletingLastPathComponent(), withIntermediateDirectories: true)
        let unpacked = job.scratch.appendingPathComponent("cabextract")
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try await job.run("/usr/bin/tar", ["-xf", try job.source("cabextract").path, "-C", unpacked.path, "--strip-components=1"])
        try FileManager.default.copyItem(at: unpacked.appendingPathComponent("bin/cabextract"), to: cabextract)

        // The Mac driver loads the in-process helpers itself, from
        // `WINEMAC_PLUGINS` (`Wine`), and is left as it came, signature and
        // all. A Wine without the hook runs with no helpers.
        if !job.has.contains(pluginHook) {
            logger.notice("[Engine] This Wine's Mac driver can't load plugins: its programs run without the in-process helpers")
        }
        return try await job.unsigned([cabextract])
    }
}

nonisolated extension ScummVMBuild {
    /// What of ScummVM's app's Resources isn't for running it: its docs, and
    /// its app's icon, as a wrapp has its own.
    static let notForRunning: Set = ["AUTHORS.rtf", "CONTRIBUTING.md", "NEWS.md", "README.md", "scummvm.icns"]

    /// ScummVM's program from its disk image (`scummvm`) in `MacOS`, where
    /// it runs as the wrapp itself, with its frameworks and every data file
    /// its Resources have: each engine's (a game whose engine's file is
    /// missing stops at "Unable to locate the '<engine>.dat' engine data
    /// file"), and what several engines share (`classicmacfonts.dat`,
    /// `macgui.dat`, `fonts.dat`). A Wrappfile keeps only what its game
    /// needs with `SCUMMVM.KEEP-DATA` (docs/modules.md#the-scummvm-modules-data).
    public static func prepare(_ job: EngineJob) async throws -> [URL] {
        let mount = job.scratch.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try await job.attach(try job.source("scummvm"), at: mount)
        do {
            let app = mount.appendingPathComponent("ScummVM.app/Contents")
            let resources = job.tree.appendingPathComponent("Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: job.tree.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try await job.run("/usr/bin/ditto", ["--rsrc", app.appendingPathComponent("MacOS/scummvm").path,
                                                 job.tree.appendingPathComponent("MacOS/scummvm").path])
            let names = try FileManager.default.contentsOfDirectory(atPath: app.appendingPathComponent("Resources").path)
            for name in names.sorted() where !notForRunning.contains(name) {
                try await job.run("/usr/bin/ditto", ["--rsrc", app.appendingPathComponent("Resources/\(name)").path,
                                                     resources.appendingPathComponent(name).path])
            }
            try await job.run("/usr/bin/ditto", ["--rsrc", app.appendingPathComponent("Frameworks").path,
                                                 job.tree.appendingPathComponent("Frameworks").path])
        } catch {
            _ = try? await DiskImage.exclusively(detaching: mount.path) {
                try await job.run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"])
            }
            throw error
        }
        try await DiskImage.exclusively(detaching: mount.path) {
            try await job.run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"])
        }
        return [job.tree.appendingPathComponent("MacOS/scummvm")]
    }
}
