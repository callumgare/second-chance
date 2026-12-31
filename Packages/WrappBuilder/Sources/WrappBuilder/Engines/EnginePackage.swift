//
//  EnginePackage.swift
//  WrappBuilder
//
//  What an engine version is made from: its makers' downloads, and the
//  hash of the tree preparing them gives.

import Foundation

/// An engine version's package (`versions[].package` in its `module.yaml`):
/// the downloads it is made from, each checked by its SHA-256, and the hash
/// of the tree that preparing them must give (`EngineTree`), so every Mac
/// runs what was tested (docs/modules.md#engine-packages).
public nonisolated struct EnginePackage: Decodable, Hashable, Sendable {
    /// `EngineTree.hash` of the prepared tree; nil while a version is being
    /// made, before its hash is known.
    public let prepared: String?
    public let sources: [Source]

    /// One download, by the id the module's preparing knows it as.
    public struct Source: Decodable, Hashable, Sendable {
        public let id: String
        public let sha256: String
        public let size: Int64?
        public let urls: [String]
        /// Headers its URLs need: a registry's anonymous sign-in.
        public let headers: [String: String]?

        public var request: DownloadRequest {
            DownloadRequest(urls: urls.compactMap(URL.init(string:)), sha256: sha256, size: size, headers: headers ?? [:])
        }
    }

    public func source(_ id: String) throws -> Source {
        guard let source = sources.first(where: { $0.id == id }) else {
            throw EngineError("the package has no source \(id)")
        }
        return source
    }
}

public nonisolated struct EngineError: LocalizedError, CustomStringConvertible, Equatable {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }

    public var errorDescription: String? { description }
}

/// A file of an engine's own that couldn't be read, though it was unpacked
/// moments before. Foundation's error for it is no help: a file whose
/// opening was refused is "You don't have permission to save the file".
public nonisolated struct EngineFileError: LocalizedError, CustomStringConvertible, Equatable {
    /// The file's path in the engine's tree.
    public let path: String
    /// Why, as `errno` has it; nil when the error didn't say.
    public let code: Int32?

    public init(path: String, code: Int32?) {
        self.path = path
        self.code = code
    }

    /// `error`, thrown reading the file at `path`.
    init(path: String, error: any Error) {
        var next: NSError? = error as NSError
        while let error = next, error.domain != NSPOSIXErrorDomain {
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self.init(path: path, code: next.map { Int32($0.code) })
    }

    /// Whether macOS refused to let it be opened. This user has just made
    /// the file, so that's a security program's doing, as a rule: one that
    /// takes some of Wine's own Windows programs for malware.
    public var isRefused: Bool { code == EPERM || code == EACCES }

    public var description: String {
        "couldn't read the engine's \(path): \(code.map { "\(String(cString: strerror($0))) (errno \($0))" } ?? "unknown error")"
    }

    public var errorDescription: String? { description }
}

nonisolated extension ModuleManifest {
    /// What `version` has (`Version.has`), empty when it says nothing.
    public func has(version: String) -> Set<String> {
        Set(versions.first { $0.version == version }?.has ?? [])
    }

    /// The package of `version`, or of the newest version with one when
    /// nil; nil when the module has no engine to prepare.
    public func package(version: String? = nil) -> (version: String, package: EnginePackage)? {
        let candidates = versions.filter { $0.withdrawn != true && $0.package != nil }
        let released = candidates.contains { $0.preview != true } ? candidates.filter { $0.preview != true } : candidates
        let chosen = if let version {
            candidates.first { $0.version == version }
        } else {
            // As an unconstrained FROM picks: previews only when there's nothing else.
            released
                .max { WrappfileChecker.compare($0.version, $1.version) == .orderedAscending }
        }
        guard let chosen, let package = chosen.package else { return nil }
        return (chosen.version, package)
    }
}
