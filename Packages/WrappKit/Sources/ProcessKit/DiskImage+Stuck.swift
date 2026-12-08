//
//  DiskImage+Stuck.swift
//  ProcessKit
//
//  Finding, and where this account can, clearing the disk images that
//  slow every attach on a Mac.

import DiskArbitration
import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.DiskImage")

nonisolated extension DiskImage {
    /// One attachment, as `hdiutil info -plist` gives it.
    struct Attachment: Equatable, Sendable {
        var image: String
        var owner: uid_t?
        /// The `diskimages-helper` (or `diskimagesiod`) serving it; nil for
        /// one the kernel serves itself.
        var helper: pid_t?
        var devices: [String]
        var mountPoints: [String]
    }

    /// A disk image that holds up every attach on the Mac.
    enum Stuck: Equatable, Sendable {
        /// Mounted, but its helper is gone (killed while the volume was
        /// mounted). The kernel can't finish removing the disk, the Mac's
        /// device tree is never quiet, and every attach waits out a 5 s
        /// timeout for it. Unmounting the volume lets the removal finish.
        case orphanedMount(Attachment)
        /// Attached a while ago with nothing mounted, its disks unknown to
        /// the disk service: their arrival was lost (three attaches at
        /// once). The service never goes idle, and every attach waits 120 s
        /// for it. Killing the helper removes the disks.
        case lostDisk(Attachment)

        var attachment: Attachment {
            switch self {
            case .orphanedMount(let attachment), .lostDisk(let attachment): attachment
            }
        }

        /// The command an administrator runs to clear it.
        var command: String {
            switch self {
            case .orphanedMount(let attachment): "sudo umount -f '\(attachment.mountPoints.first ?? attachment.devices.first ?? "")'"
            case .lostDisk(let attachment): "sudo kill -9 \(attachment.helper.map(String.init) ?? "")"
            }
        }
    }

    /// What's known of a helper process.
    struct Helper: Sendable {
        var owner: uid_t
        var age: Duration
    }

    /// How long a disk can be on its way before its arrival counts as lost:
    /// an attach takes under a second on a healthy Mac, and hdiutil gives
    /// up on its own after 120 s.
    static let lostAfter: Duration = .seconds(60)

    static func attachments(infoPlist: Data) -> [Attachment] {
        guard let info = try? PropertyListSerialization.propertyList(from: infoPlist, format: nil) as? [String: Any],
              let images = info["images"] as? [[String: Any]] else { return [] }
        return images.compactMap { entry in
            guard let path = entry["image-path"] as? String else { return nil }
            let entities = entry["system-entities"] as? [[String: Any]] ?? []
            let pid = (entry["hdid-pid"] as? NSNumber)?.int32Value
            return Attachment(
                image: path,
                owner: (entry["owner-uid"] as? NSNumber)?.uint32Value,
                helper: pid.flatMap { $0 > 0 ? $0 : nil },
                devices: entities.compactMap { $0["dev-entry"] as? String },
                mountPoints: entities.compactMap { $0["mount-point"] as? String }
            )
        }
    }

    /// The stuck ones among `attachments`. `helper` says what's running as
    /// a pid (nil: no such process); `known` whether the disk service knows
    /// a device.
    static func stuck(_ attachments: [Attachment], helper: (pid_t) -> Helper?,
                      known: (String) -> Bool) -> [Stuck] {
        attachments.compactMap { attachment in
            guard let pid = attachment.helper else { return nil }
            let running = helper(pid)
            if running == nil, !attachment.mountPoints.isEmpty { return .orphanedMount(attachment) }
            if let running, running.age > lostAfter, attachment.mountPoints.isEmpty,
               !attachment.devices.isEmpty, !attachment.devices.contains(where: known) {
                return .lostDisk(attachment)
            }
            return nil
        }
    }

    /// Stuck disk images this account can't clear, which make every attach
    /// on the Mac slow until an administrator does. An attach fails with this
    /// rather than waiting them out, so they're noticed and fixed.
    public struct StuckError: LocalizedError, Sendable {
        let stuck: [Stuck]
        public var errorDescription: String? {
            "Disk images on this Mac are stuck, which makes every attach slow, and only an administrator can clear them: "
                + stuck.map { "\(URL(fileURLWithPath: $0.attachment.image).lastPathComponent) (\($0.command))" }.joined(separator: "; ")
        }
    }

    /// Find the stuck disk images on this Mac and clear those this account
    /// can: unmount an orphaned mount it owns, kill a lost disk's helper it
    /// runs. Returns the rest, which need an administrator, each logged
    /// with the command that clears it.
    @discardableResult
    static func clearStuck() async -> [Stuck] {
        guard let info = try? await Process.output(of: "/usr/bin/hdiutil", ["info", "-plist"]), info.succeeded else { return [] }
        let found = stuck(attachments(infoPlist: Data(info.output.utf8)), helper: runningHelper, known: knownToDiskService)
        var remaining: [Stuck] = []
        for problem in found where !(await clear(problem)) { remaining.append(problem) }
        return remaining
    }

    /// Whether it was cleared.
    private static func clear(_ problem: Stuck) async -> Bool {
        let attachment = problem.attachment
        let name = URL(fileURLWithPath: attachment.image).lastPathComponent
        switch problem {
        case .orphanedMount:
            let mounted = attachment.mountPoints.first ?? attachment.devices.first ?? ""
            guard attachment.owner == getuid() else {
                logger.warning("""
                    \(name) is still mounted at \(mounted) though its helper is gone, which slows every disk image \
                    attach on this Mac by 5 s; it is another account's, so clearing it needs an administrator: \
                    \(problem.command)
                    """)
                return false
            }
            let unmount = try? await Process.output(of: "/usr/sbin/diskutil", ["unmount", "force", mounted])
            if unmount?.succeeded == true {
                logger.warning("Unmounted \(name) at \(mounted): its helper was gone, which slowed every disk image attach by 5 s")
                return true
            }
            logger.error("Couldn't unmount \(name) at \(mounted), whose helper is gone: \(unmount?.errorOutput ?? "diskutil didn't run")")
            return false
        case .lostDisk:
            guard let pid = attachment.helper else { return false }
            guard runningHelper(pid)?.owner == getuid() else {
                logger.warning("""
                    \(name) (\(attachment.devices.joined(separator: ", "))) was never taken in by the disk service, which \
                    makes every disk image attach on this Mac wait 120 s; its helper is another account's or the \
                    system's, so clearing it needs an administrator: \(problem.command)
                    """)
                return false
            }
            kill(pid, SIGKILL)
            logger.warning("""
                Stopped the helper of \(name) (\(attachment.devices.joined(separator: ", "))), whose disks the disk \
                service never took in, which made every disk image attach on this Mac wait 120 s
                """)
            return true
        }
    }

    /// A process's owner and age, or nil if there's no such process.
    static func runningHelper(_ pid: pid_t) -> Helper? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            // Another account's process may not be readable; it still runs.
            return kill(pid, 0) == 0 || errno == EPERM ? Helper(owner: uid_t.max, age: .zero) : nil
        }
        let started = Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
        return Helper(owner: info.pbi_uid, age: .seconds(Date().timeIntervalSince(started)))
    }

    /// Whether the disk service knows a device (`/dev/disk16s2`): it has
    /// no description of a disk whose arrival it lost.
    static func knownToDiskService(_ device: String) -> Bool {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return true }
        let name = device.hasPrefix("/dev/") ? String(device.dropFirst("/dev/".count)) : device
        guard let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, name) else { return false }
        return DADiskCopyDescription(disk) != nil
    }
}
