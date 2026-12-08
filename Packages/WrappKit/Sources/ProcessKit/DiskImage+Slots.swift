//
//  DiskImage+Slots.swift
//  ProcessKit
//
//  How many attaches may be in flight on a Mac at once.

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.DiskImage")

/// A Mac-wide limit on attaches in flight, across processes and accounts.
///
/// Three attaches started in the same moment can make macOS's disk service
/// lose one disk's arrival: it creates the disk but never probes it. While
/// that disk is half-arrived the service never reports itself idle, and
/// every attach on the Mac, from every account, waits out hdiutil's 120 s
/// wait for idle. Two at once has never done it. So attaches take one of
/// `count` slots, each a file lock in `directory` that every account can
/// open. A lock goes with its process, so one that's killed frees its slot.
nonisolated struct AttachSlots {
    /// The folder every account on a Mac shares.
    var directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
    var count = 2
    /// How often a waiting attach looks for a free slot. An attach takes
    /// under half a second on a healthy Mac.
    var pollInterval: Duration = .milliseconds(100)

    /// A slot held until `release()` (or the process ends).
    final class Slot: Sendable {
        let descriptor: Int32
        let index: Int
        init(descriptor: Int32, index: Int) {
            self.descriptor = descriptor
            self.index = index
        }
        func release() {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
    }

    func path(_ index: Int) -> URL {
        directory.appendingPathComponent("disk-image-attach-\(index).lock")
    }

    /// A free slot, if there is one now.
    func tryAcquire() -> Slot? {
        for index in 0..<count {
            let path = path(index).path
            let descriptor = open(path, O_RDONLY | O_CREAT | O_CLOEXEC, 0o644)
            guard descriptor >= 0 else {
                logger.warning("Couldn't open the attach lock \(path): \(String(cString: strerror(errno)))")
                continue
            }
            // Made by this account: readable by every other, whatever the umask.
            fchmod(descriptor, 0o644)
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return Slot(descriptor: descriptor, index: index) }
            close(descriptor)
        }
        return nil
    }

    /// Wait for a slot. If no lock file can be opened at all (a Mac where
    /// `directory` isn't writable), the attach goes ahead without one
    /// rather than never.
    func acquire(for image: URL) async throws -> Slot? {
        let start = ContinuousClock.now
        var said = false
        while true {
            if let slot = tryAcquire() { return slot }
            guard (0..<count).contains(where: { FileManager.default.fileExists(atPath: path($0).path) }) else {
                logger.warning("No attach lock could be made in \(directory.path); attaching \(image.lastPathComponent) without one")
                return nil
            }
            if !said, ContinuousClock.now - start > .seconds(2) {
                logger.notice("Waiting for another disk image attach on this Mac to finish before attaching \(image.lastPathComponent)")
                said = true
            }
            try await Task.sleep(for: pollInterval)
        }
    }
}
