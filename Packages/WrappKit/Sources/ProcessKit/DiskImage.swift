//
//  DiskImage.swift
//  ProcessKit
//
//  Attaching a disk image, and getting out of an attach that hangs.

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.DiskImage")

/// `hdiutil attach`, bounded in time.
///
/// An attach can hang for good: the image attaches but its volume never
/// mounts, and `hdiutil` waits on it. Seen on a macOS 26 Mac where even a
/// new 5 MB image hung; each stuck attach also wedged the Mac's disk service
/// (`diskutil list` hung) for every user, and later mounts there took
/// minutes or failed, until the `diskimages-helper` serving the stuck image
/// was killed (`hdiutil detach -force` hung too, and a SIGTERM to `hdiutil`
/// was ignored). So an attach that outlasts its time is killed, along with
/// this user's helper for that image, and reported as hung, which leaves
/// the Mac as it was rather than wedged. An attach `hdiutil` gives up on
/// itself ("attach failed - Operation timed out", a couple of minutes in on
/// a Mac whose disk service is slow) leaves its image attached with nothing
/// mounted, so it is released and reported in the same way.
///
/// Two things make every attach on a Mac slow until they're cleared, and
/// both are looked for before every attach and after any slow one
/// (`clearStuck()`): a mounted image whose helper was killed (5 s each)
/// and a disk the disk service lost on arrival (120 s each). Those this
/// account can't clear fail the attach (`StuckError`), naming the command
/// an administrator runs, rather than being waited out. Attaches take one
/// of two Mac-wide slots (`AttachSlots`), as three at once is what loses a
/// disk.
nonisolated public enum DiskImage {
    /// How long an attach may take. A disc image attaches in seconds, and
    /// under load in under a minute; nothing signals a hang, so it is timed.
    public static let attachTimeout: Duration = .seconds(180)
    /// An attach takes under a second on a healthy Mac; one this slow
    /// means something is stuck.
    static let slowAttach: Duration = .seconds(20)

    /// An attach that hung, and was cleared up after.
    public struct HungError: LocalizedError, Sendable {
        public let image: URL
        public let timeout: Duration
        /// hdiutil gave up itself, rather than outlasting `timeout`.
        public var timedOutItself = false
        public var errorDescription: String? {
            let what = timedOutItself
                ? "hdiutil attach of \(image.lastPathComponent) timed out by itself"
                : "hdiutil attach of \(image.lastPathComponent) hung (no answer in \(timeout))"
            return what + "; it was stopped, and its disk image released. "
                + "If attaches keep hanging, the Mac's disk service is stuck: the log names any stuck disk image it found, and restarting clears it."
        }
    }

    /// Run `hdiutil attach <image> <options>`, killing it and releasing the
    /// image if it takes longer than `timeout`. Its output, as
    /// `Process.output` gives it.
    public static func attach(_ image: URL, options: [String], timeout: Duration = attachTimeout) async throws -> ProcessOutput {
        try Task.checkCancellation()
        // Cleared if this account can; otherwise failing beats waiting them out.
        let stuck = await clearStuck()
        guard stuck.isEmpty else { throw StuckError(stuck: stuck) }
        let slot = try await AttachSlots().acquire(for: image)
        defer { slot?.release() }
        let started = ContinuousClock.now
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["attach", image.path] + options
        process.standardInput = FileHandle.nullDevice
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        let finished = OneTimeSignal()
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        // What attach says fits a pipe's buffer, so it's read once it's done.
        guard await finished.wait(timeout: timeout) else {
            kill(process.processIdentifier, SIGKILL)
            await release(image)
            await clearStuck()
            throw HungError(image: image, timeout: timeout)
        }
        let output = ProcessOutput(
            status: process.terminationStatus,
            output: String(decoding: outputPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
            errorOutput: String(decoding: errorPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        )
        if timedOutItself(output) {
            await release(image)
            await clearStuck()
            throw HungError(image: image, timeout: timeout, timedOutItself: true)
        }
        if ContinuousClock.now - started > slowAttach {
            logger.warning("Attaching \(image.lastPathComponent) took \(ContinuousClock.now - started); looking for stuck disk images")
            await clearStuck()
        }
        return output
    }

    /// Whether hdiutil gave up on the attach itself: it is attached, but
    /// its volume never mounted.
    static func timedOutItself(_ output: ProcessOutput) -> Bool {
        !output.succeeded && (output.output + output.errorOutput).localizedCaseInsensitiveContains("timed out")
    }

    /// Stop the helpers serving this user's attachments of `image` that have
    /// nothing mounted, which is what lets a stuck one go, while another
    /// build's mounted copy of the same image is left alone: their pids from
    /// `hdiutil info`, whose listing still answers when attaching doesn't.
    static func release(_ image: URL) async {
        guard let info = try? await Process.output(of: "/usr/bin/hdiutil", ["info", "-plist"]), info.succeeded else { return }
        for pid in helpers(of: image, infoPlist: Data(info.output.utf8), user: getuid()) {
            kill(pid, SIGKILL)
        }
    }

    /// The `diskimages-helper` pids `hdiutil info -plist` gives for `user`'s
    /// attachments of `image` with no volume mounted.
    static func helpers(of image: URL, infoPlist: Data, user: uid_t) -> [pid_t] {
        guard let info = try? PropertyListSerialization.propertyList(from: infoPlist, format: nil) as? [String: Any],
              let images = info["images"] as? [[String: Any]] else { return [] }
        let wanted = image.resolvingSymlinksInPath().path
        return images.compactMap { entry in
            guard let path = entry["image-path"] as? String,
                  URL(fileURLWithPath: path).resolvingSymlinksInPath().path == wanted,
                  (entry["owner-uid"] as? NSNumber)?.uint32Value == user,
                  let pid = (entry["hdid-pid"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
            let entities = entry["system-entities"] as? [[String: Any]] ?? []
            guard !entities.contains(where: { $0["mount-point"] != nil }) else { return nil }
            return pid
        }
    }
}
