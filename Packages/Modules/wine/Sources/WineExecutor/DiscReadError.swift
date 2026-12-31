//
//  DiscReadError.swift
//  WineExecutor
//
//  A disc that stopped being readable partway: scratched, or its drive lost
//  its connection or power. An error of its own, as the system's reads like
//  any other missing file or failed copy.

import Darwin
import Foundation
import WrappLogging

public nonisolated struct DiscReadError: Error, Equatable, Sendable, LocalizedError, ReportTaggedError {
    /// What couldn't be read.
    public let path: String
    public let code: Int32
    /// It isn't there any more, as when the drive disconnected or the disc
    /// was ejected, rather than there and unreadable.
    public let gone: Bool

    public init(path: String, code: Int32, gone: Bool) {
        self.path = path
        self.code = code
        self.gone = gone
    }

    public var errorDescription: String? {
        "Couldn't read \(path) (\(String(cString: strerror(code)))): the disc \(gone ? "has gone" : "is still there")"
    }

    public var reportTags: [String: String] {
        ["disc_state": gone ? "gone" : "mounted", "errno": String(code)]
    }

    /// Whether `code` is the Mac not allowing a read (permissions, privacy)
    /// rather than the disc failing one.
    static func isRefusal(_ code: Int32) -> Bool {
        code == EACCES || code == EPERM
    }

    /// The failure to read `path`, a file read through or a folder listed;
    /// nil when it reads, so what failed was writing the copy, or when the
    /// Mac refused it, which cleaning the disc wouldn't fix.
    static func reading(_ path: String) -> DiscReadError? {
        func failure() -> DiscReadError? {
            let code = errno
            if isRefusal(code) { return nil }
            return DiscReadError(path: path, code: code, gone: access(path, F_OK) != 0)
        }
        let file = open(path, O_RDONLY)
        guard file >= 0 else { return failure() }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0 else { return failure() }
        if info.st_mode & S_IFMT == S_IFDIR {
            guard let folder = opendir(path) else { return failure() }
            defer { closedir(folder) }
            errno = 0
            while readdir(folder) != nil {}
            return errno == 0 ? nil : failure()
        }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            let count = read(file, buffer.baseAddress, buffer.count)
            if count == 0 { return nil }
            if count < 0, errno != EINTR { return failure() }
        }
    }
}
