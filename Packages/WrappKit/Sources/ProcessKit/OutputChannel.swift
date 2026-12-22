//
//  OutputChannel.swift
//  ProcessKit
//
//  Where a long-running program's output is read from: a Unix socket pair
//  in place of a pipe, written and read as one is.
//
//  Every pipe on the Mac draws its buffer from one pool, 16 MB in all
//  (xnu's PIPE_KVAMAX). A pipe starts at 512 bytes, grows as far as 64 KB
//  whenever its reader falls behind, and never shrinks, so one read slowly
//  on a busy Mac holds 64 KB for as long as it's open. A Wine program's
//  output stays open until the last of the children that inherited it has
//  gone, usually the end of its Wine session, and four Second Chance builds
//  at once in an integration run held hundreds of them. Once the pool is
//  spent, every new pipe on the Mac stays at 512 bytes: the disk service's
//  check of each disc image then can't write its 555-byte message before it
//  exits, the disk service waits for it to exit before reading it, and that
//  disk's number is lost to every later attach (December 2026). A socket's
//  buffers come from the Mac's network memory instead, a far larger store,
//  and are freed with the socket.

import Darwin
import Foundation

nonisolated public final class OutputChannel: @unchecked Sendable {
    /// The end it's read from.
    public let fileHandleForReading: FileHandle
    /// The end a program writes to: its standard output or error.
    public let fileHandleForWriting: FileHandle

    /// How much it buffers each way, as much as a grown pipe: a program
    /// writing faster than it's read waits only once this much is unread.
    static let bufferBytes: Int32 = 64 * 1024

    /// Why a channel couldn't be made.
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    public init() throws(Failure) {
        var fds: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else {
            throw Failure(description: "socketpair failed: \(String(cString: strerror(errno)))")
        }
        for fd in fds {
            var size = Self.bufferBytes
            setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
            // Not inherited by anything else this process starts.
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        fileHandleForReading = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true)
        fileHandleForWriting = FileHandle(fileDescriptor: fds[1], closeOnDealloc: true)
    }

    /// Once the program has started with the writing end: this process's
    /// copy of it closed, so the reader sees the end of the output when the
    /// program and whatever inherited it from it have closed theirs.
    /// Foundation does this itself for a `Pipe` given to a `Process`, but
    /// not for a file handle.
    public func closeWritingEnd() {
        do {
            try fileHandleForWriting.close()
        } catch {
            // Closed already: nothing to do.
        }
    }
}
