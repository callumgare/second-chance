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
/// an administrator runs, rather than being waited out.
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
        public var errorDescription: String? {
            "hdiutil attach of \(image.lastPathComponent) hung (no answer in \(timeout)); it was stopped, and its disk image released. "
                + "If attaches keep hanging, the Mac's disk service is stuck: the log names any stuck disk image it found, and restarting clears it."
        }
    }

    /// Run `hdiutil attach <image> <options>`, killing it and releasing the
    /// image if it takes longer than `timeout`. Its output, as
    /// `Process.output` gives it.
    ///
    /// A disk the disk service loses on arrival (`lostOnArrival`) is noticed
    /// while hdiutil waits, its attach stopped and its image released, and
    /// the attach fails (`LostDiskError`), its log naming what lost it
    /// (`logDiskService`). It isn't made again: until 2026-12 it was, for up
    /// to 15 minutes, which never helped, as every loss seen was a disk
    /// number a hung probe of the disk service kept busy, and an attach
    /// made again is given the same lowest free number.
    public static func attach(_ image: URL, options: [String], timeout: Duration = attachTimeout) async throws -> ProcessOutput {
        try await attachOnce(image, options: options, timeout: timeout)
    }

    public struct LostDiskError: LocalizedError, Sendable {
        public let image: URL
        public var errorDescription: String? {
            "The disk service lost the disk of \(image.lastPathComponent) as it arrived, so its attach was stopped and its disk image released"
        }
    }

    /// How long an attach waits before it looks for its disk having been
    /// lost on arrival, and how often it looks after that. A disk the
    /// service is merely slow to probe is known to it from its arrival.
    static let lostCheckAfter: Duration = .seconds(10)
    static let lostCheckInterval: Duration = .seconds(2)

    private static func attachOnce(_ image: URL, options: [String], timeout: Duration) async throws -> ProcessOutput {
        try Task.checkCancellation()
        // Cleared if this account can; otherwise failing beats waiting them out.
        let stuck = await clearStuck()
        guard stuck.isEmpty else { throw StuckError(stuck: stuck) }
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
        var done = await finished.wait(timeout: min(lostCheckAfter, timeout))
        while !done, ContinuousClock.now - started < timeout {
            if await lostOnArrival(image) {
                kill(process.processIdentifier, SIGKILL)
                await logDiskService(after: "lost the disk of \(image.lastPathComponent)", image: image)
                await release(image)
                await clearStuck()
                throw LostDiskError(image: image)
            }
            done = await finished.wait(timeout: min(lostCheckInterval, timeout - (ContinuousClock.now - started)))
        }
        guard done else {
            kill(process.processIdentifier, SIGKILL)
            await logDiskService(after: "hung attaching \(image.lastPathComponent)", image: image)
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
            await logDiskService(after: "timed out attaching \(image.lastPathComponent)", image: image)
            await release(image)
            await clearStuck()
            throw LostDiskError(image: image)
        }
        if ContinuousClock.now - started > slowAttach {
            logger.warning("Attaching \(image.lastPathComponent) took \(ContinuousClock.now - started); looking for stuck disk images")
            await clearStuck()
        }
        return output
    }

    /// How long a program the disk service started may run before it counts
    /// as hung: its probes of a new disk take a second or two.
    static let hungProbeAge: TimeInterval = 60

    /// Log, after an attach failed, the disks it was given and the programs
    /// the disk service (`diskarbitrationd`) has had running for over a
    /// minute. A probe of a disk (`cd9660.util -k` and the like) that never
    /// ends keeps its disk's number busy, and every disk given that number
    /// later is never probed, so its attach waits out hdiutil's own 120 s:
    /// in Dec 2026 four probes hung a week earlier lost every attach given
    /// disk15–18. The log then names the cause.
    static func logDiskService(after failure: String, image: URL) async {
        var devices: [String] = []
        if let info = try? await Process.output(of: "/usr/bin/hdiutil", ["info", "-plist"]), info.succeeded {
            let wanted = image.resolvingSymlinksInPath().path
            devices = attachments(infoPlist: Data(info.output.utf8))
                .filter { URL(fileURLWithPath: $0.image).resolvingSymlinksInPath().path == wanted && $0.owner == getuid() }
                .flatMap(\.devices)
        }
        let disks = devices.isEmpty ? "none" : devices.joined(separator: ", ")
        guard let processes = ProcessList.current() else {
            logger.warning("The disk service \(failure); its disks: \(disks); its programs couldn't be listed")
            return
        }
        let hung = hungProbes(processes).map { "\($0.command) (pid \($0.pid), \(Int($0.elapsedSeconds)) s)" }
        let programs = hung.isEmpty ? "none of its programs has run over a minute"
            : "its programs running over a minute: " + hung.joined(separator: "; ")
        logger.warning("The disk service \(failure); its disks: \(disks); \(programs)")
    }

    /// The programs `diskarbitrationd` started that have run longer than
    /// `hungProbeAge`.
    static func hungProbes(_ processes: ProcessList) -> [ProcessList.Entry] {
        let service = Set(processes.entries.filter { $0.name == "diskarbitrationd" }.map(\.pid))
        return processes.entries.filter { service.contains($0.parent) && $0.elapsedSeconds > hungProbeAge }
    }

    /// Whether this account's attachment of `image` has disks the disk
    /// service has no description of, and nothing mounted.
    static func lostOnArrival(_ image: URL) async -> Bool {
        guard let info = try? await Process.output(of: "/usr/bin/hdiutil", ["info", "-plist"]), info.succeeded else { return false }
        return lostOnArrival(image, attachments(infoPlist: Data(info.output.utf8)), user: getuid(), known: knownToDiskService)
    }

    static func lostOnArrival(_ image: URL, _ attachments: [Attachment], user: uid_t, known: (String) -> Bool) -> Bool {
        let wanted = image.resolvingSymlinksInPath().path
        return attachments.contains { attachment in
            URL(fileURLWithPath: attachment.image).resolvingSymlinksInPath().path == wanted
                && attachment.owner == user && attachment.mountPoints.isEmpty
                && !attachment.devices.isEmpty && !attachment.devices.contains(where: known)
        }
    }

    /// Where `image` is mounted now, whoever attached it: a disc image
    /// someone opened in Finder, which can't be attached a second time.
    /// Empty when it isn't, or when that can't be told.
    public static func mountPoints(of image: URL) async -> [URL] {
        guard let info = try? await Process.output(of: "/usr/bin/hdiutil", ["info", "-plist"]), info.succeeded else { return [] }
        return mountPoints(of: image, attachments(infoPlist: Data(info.output.utf8)))
    }

    static func mountPoints(of image: URL, _ attachments: [Attachment]) -> [URL] {
        let wanted = image.resolvingSymlinksInPath().path
        return attachments
            .filter { URL(fileURLWithPath: $0.image).resolvingSymlinksInPath().path == wanted }
            .flatMap(\.mountPoints)
            .map { URL(fileURLWithPath: $0) }
    }

    /// Run `hdiutil detach <target> <options>` (a device or a mount point).
    public static func detach(_ target: String, options: [String] = ["-quiet"]) async throws -> ProcessOutput {
        try await Process.output(of: "/usr/bin/hdiutil", ["detach", target] + options)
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
