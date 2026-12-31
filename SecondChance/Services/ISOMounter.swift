//
//  ISOMounter.swift
//  SecondChance
//
//  Mounts and unmounts disk images (game ISOs, Her Interactive's Mac
//  downloads), tracking what it mounted so it can clean up later.
//

import Foundation
import SecondChanceKit
import DiskArbitration
import Logging

/// Thread-safe tracker for mounted ISOs
actor MountedISOTracker {
    struct Mount {
        /// The image it's a mount of.
        let image: URL
        /// A hybrid disc's ISO 9660 side mounted by hand: the device hdiutil
        /// attached it as, which must be unmounted first.
        let device: String?
        /// The shadow file that made it a copy of its own (`ISOMounter.mount`).
        let shadow: URL
        /// The ISO a raw CD image was converted to, which is what's attached.
        let converted: URL?
    }

    private var mounts: [URL: Mount] = [:]

    func insert(_ mountPoint: URL, image: URL, device: String? = nil, shadow: URL, converted: URL? = nil) {
        mounts[mountPoint] = Mount(image: image, device: device, shadow: shadow, converted: converted)
    }

    func getAll() -> [URL: Mount] {
        mounts
    }

    /// Where this mounter already mounted `image`, if it has.
    func mountPoint(of image: URL) -> URL? {
        mount(of: image)?.key
    }

    /// The mount of `image`, if this mounter made one.
    func mount(of image: URL) -> (key: URL, value: Mount)? {
        let wanted = image.resolvingSymlinksInPath().path
        return mounts.first { $0.value.image.resolvingSymlinksInPath().path == wanted }
    }

    func removeAll() {
        mounts.removeAll()
    }
}

/// Why a disc image or a Mac download wouldn't mount. Each case is its own
/// kind in a failure report; `incomplete`, `notADiscImage` and `wontOpen`
/// add what was found in fixed words (`reportTags`), and why hdiutil turned
/// it down is in the log.
nonisolated enum DiscImageError: LocalizedError, Equatable, ReportTaggedError {
    /// Shorter than its own header says: a download or copy that didn't finish.
    case incomplete(Found)
    /// A raw copy of a CD in a layout that isn't converted (mode 2 without
    /// its sync and header, CD+G, a cue sheet that can't be read). Raw
    /// images of mode 1 and mode 2 form 1 data, the usual BIN, are
    /// converted and mounted (`RawCDImage`).
    case rawCDImage
    /// A cue sheet whose first track is music, not the game's files.
    case startsWithMusic
    /// A cue sheet whose track file isn't beside it.
    case missingTrackFile
    /// No ISO 9660 header: not a copy of a CD at all.
    case notADiscImage(Found)
    /// Another app has it open, or is still writing it, and it isn't
    /// mounted (`ISOMounter.alreadyOpen`).
    case inUse(Found)
    /// It looks whole, but hdiutil turned it down anyway.
    case wontOpen(Refusal)

    /// What the file chosen as a disc is, in fixed words a basic report can
    /// carry: told apart, a program or a Mac disk image chosen by mistake
    /// from a copy cut short, and where it is.
    struct Found: Equatable, Sendable {
        /// What the file looks like inside (`ISOMounter.imageKind`).
        var image = "unknown"
        /// Where the file is (`ISOMounter.imageLocation`).
        var location = "unknown"
    }

    /// What was found about an image hdiutil turned down, in fixed words
    /// a basic report can carry.
    struct Refusal: Equatable, Sendable {
        /// What hdiutil said (`ISOMounter.hdiutilReason`).
        var hdiutil = "unknown"
        /// What the file looks like inside (`ISOMounter.imageKind`).
        var image = "unknown"
        /// Mounting its ISO 9660 side by hand: `not-tried`, `attach-failed`
        /// or `mount-failed`.
        var isoSide = "not-tried"
        /// Where the file is (`ISOMounter.imageLocation`).
        var location = "unknown"
    }

    var reportTags: [String: String] {
        switch self {
        case .incomplete(let found), .notADiscImage(let found), .inUse(let found):
            return ["image_kind": found.image, "image_location": found.location]
        case .wontOpen(let refusal):
            return ["hdiutil": refusal.hdiutil, "image_kind": refusal.image,
                    "iso_side": refusal.isoSide, "image_location": refusal.location]
        case .rawCDImage, .startsWithMusic, .missingTrackFile:
            return [:]
        }
    }

    var errorDescription: String? {
        switch self {
        case .incomplete:
            return String(localized: "That file is only part of a game disc: it may not have finished downloading or copying. Copy it again, then try again.")
        case .rawCDImage:
            return String(localized: "That file is a copy of a game disc in a form a Mac can't open. Choose the game's disc instead.")
        case .startsWithMusic:
            return String(localized: "That copy of the disc starts with music rather than the game's files, so Second Chance can't open it. Choose the game's disc instead.")
        case .missingTrackFile:
            return String(localized: "The file that goes with that .cue file isn't in the same folder. Put the two together, then try again.")
        case .notADiscImage:
            return String(localized: "That file isn't a copy of a game disc. Choose the game's disc instead.")
        case .inUse:
            return String(localized: """
                Another app is using that file. If it's still downloading or being copied, wait for that to finish. \
                Otherwise quit the app that has it open, then try again.
                """)
        case .wontOpen:
            return String(localized: "Your Mac couldn't open that file. If you downloaded it, try downloading it again.")
        }
    }
}

/// Mounts game ISOs via hdiutil and unmounts everything it mounted.
///
/// Owns the mounted-ISO tracking. The caller decides when mounting and
/// unmounting happen — typically mount up front, `unmountAll()` on both the
/// success and error paths of the enclosing build flow.
///
/// Every mount is this mounter's own, never one already there (but for an
/// image macOS won't attach twice: `alreadyOpen`): a plain
/// `hdiutil attach` of an image that's attached hands back that attachment,
/// so two builds of one disc at once (in two users' logins) shared it,
/// and the first to finish detached it from under the other. With a shadow
/// file the same image attaches again as a device of its own (writes, of
/// which a read-only mount makes none, would go to the shadow), mounted in
/// a folder of this mounter's own under the volume's name, which detection
/// reads.
class ISOMounter {
    private let tracker = MountedISOTracker()
    private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.SecondChance.ISOMounter")
    /// Where this mounter's volumes are mounted, and their shadow files kept.
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("second-chance-discs-\(UUID().uuidString.prefix(8))")

    init() {}

    /// What `hdiutil attach` is given to attach `image` as a copy of its own,
    /// its shadow file in `root`, mounted (unless `mount` is false) in `root`
    /// under the volume's name.
    nonisolated static func attachOptions(dmg: Bool, root: URL, shadow: URL, mount: Bool = true) -> [String] {
        var options = ["-readonly", "-shadow", shadow.path]
        options += mount ? ["-nobrowse", "-mountroot", root.path] : ["-nomount"]
        if dmg || !mount { options.append("-noverify") }
        return options
    }

    private func newShadow() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("\(UUID().uuidString.prefix(8)).shadow")
    }

    /// Whether `url` is a Mac disk image, mounted without hdiutil's checksum
    /// pass and never taken for a CD image: a `.dmg`, or a sparse bundle
    /// or image, whose bundle is a folder of bands (and may be named
    /// `.dmg` too).
    nonisolated static func isMacDiskImage(_ url: URL) -> Bool {
        ["dmg", "sparsebundle", "sparseimage"].contains(url.pathExtension.lowercased())
    }

    /// Whether `url` is a folder that is a disk image: a sparse bundle,
    /// whatever its name, by the `Info.plist` hdiutil keeps in it.
    nonisolated static func isDiskImageBundle(_ url: URL) -> Bool {
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any]
        return (info?["diskimage-bundle-type"] as? String) != nil
    }

    /// Whether the volume at `url` is a mounted disk image (an ISO or DMG)
    /// rather than a real disc: Disk Arbitration names a disk image's device
    /// model "Disk Image".
    static func isDiskImageVolume(_ url: URL) -> Bool {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let description = DADiskCopyDescription(disk) as? [CFString: Any] else { return false }
        return (description[kDADiskDescriptionDeviceModelKey] as? String)?
            .trimmingCharacters(in: .whitespaces) == "Disk Image"
    }

    /// Mount an ISO or DMG as a copy of this mounter's own (or return the
    /// one it already made of that image), returning the mount point.
    ///
    /// A DMG is mounted without hdiutil's checksum pass, which takes more
    /// than half a minute for a 1 GB download; what is then read from it
    /// (a gzipped archive, for the Her Interactive Mac downloads) is checked
    /// as it is read.
    ///
    /// Anything other than a `.dmg` is taken to be a CD image, whatever its
    /// name: one that won't mount throws a `DiscImageError` saying why. A
    /// raw CD image, or a cue sheet, is converted to an ISO first
    /// (`RawCDImage`), kept with the mount and removed with it.
    ///
    /// - Parameter isoPath: the disc image, cue sheet or `.dmg` file to mount.
    /// - Returns: the mounted volume's URL.
    func mount(_ isoPath: URL) async throws -> URL {
        if let mounted = await tracker.mountPoint(of: isoPath) {
            logger.notice("ISO already mounted by this build: \(mounted.path)")
            return mounted
        }

        logger.notice("Mounting ISO: \(isoPath.lastPathComponent)")
        let isDMG = Self.isMacDiskImage(isoPath)
        let (image, converted) = isDMG ? (isoPath, nil) : try await mountable(isoPath)
        let shadow: URL
        let attach: ProcessOutput
        do {
            shadow = try newShadow()
            // stdin is empty: a DMG with a licence agreement asks for it there,
            // and is answered no rather than waited on. Her Interactive's have none.
            // Bounded: an attach that hangs is stopped and the image released
            // (`DiskImage`), rather than holding the build and the Mac's disk service.
            attach = try await DiskImage.attach(image, options: Self.attachOptions(dmg: isDMG, root: root, shadow: shadow))
        } catch {
            removeConverted(converted)
            throw error
        }

        guard attach.succeeded else {
            let errorOutput = (attach.output + attach.errorOutput).trimmingCharacters(in: .whitespacesAndNewlines)
            // hdiutil says "image not recognised" for a truncated ISO and for a
            // file that was never one; the image itself can tell them apart.
            var diagnosis = isDMG ? (problem: DiscImageError.wontOpen(.init()), description: Self.describeSize(of: image))
                : Self.diagnoseImage(at: image)
            try? FileManager.default.removeItem(at: shadow)
            if Self.hdiutilReason(errorOutput) == "busy" {
                removeConverted(converted)
                return try await alreadyOpen(image, chosen: isoPath, errorOutput: errorOutput)
            }
            if case .wontOpen(var refusal) = diagnosis.problem {
                // A Mac download can be a hybrid disc's image too, named .dmg.
                switch await mountISOSide(of: image, original: isoPath, converted: converted) {
                case .mounted(let hybrid):
                    logger.notice("hdiutil couldn't mount \(isoPath.lastPathComponent) (\(errorOutput)); mounted its ISO 9660 side instead")
                    return hybrid
                case .failed(let step):
                    refusal.isoSide = step
                }
                refusal.hdiutil = Self.hdiutilReason(errorOutput)
                refusal.image = Self.imageKind(at: image) + (converted == nil ? "" : "-converted")
                refusal.location = Self.imageLocation(isoPath)
                diagnosis.problem = .wontOpen(refusal)
            }
            switch diagnosis.problem {
            case .incomplete:
                diagnosis.problem = .incomplete(Self.found(image: image, original: isoPath, converted: converted))
            case .notADiscImage:
                diagnosis.problem = .notADiscImage(Self.found(image: image, original: isoPath, converted: converted))
            default:
                break
            }
            removeConverted(converted)
            logger.error("hdiutil couldn't attach \(isoPath.path): \(errorOutput) — \(diagnosis.description)")
            throw diagnosis.problem
        }
        let output = attach.output

        // Find the mount point in the output (last column, usually /Volumes/...)
        let lines = output.components(separatedBy: "\n")
        for line in lines {
            let parts = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            if let mountPoint = parts.last, mountPoint.hasPrefix("/") {
                let mountURL = URL(fileURLWithPath: mountPoint)

                // Track that we mounted this
                await tracker.insert(mountURL, image: isoPath, shadow: shadow, converted: converted)
                // The drive the image is on, for a report's redaction.
                VolumeKinds.note(isoPath)
                logger.notice("Mounted: \(mountURL.path)")
                return mountURL
            }
        }

        removeConverted(converted)
        throw NSError(domain: "ISOMount", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Failed to find mount point in hdiutil output"
        ])
    }

    /// An image macOS won't attach again as something has it open. Usually
    /// that's its own mount, made by opening it in Finder, which macOS 27
    /// was seen to allow no second of: it's read from there, as a disc in
    /// the drive is. It isn't this mounter's, so it's never kept track of,
    /// nor unmounted. With none, another app has hold of the file.
    /// `chosen` is what the person chose, a cue sheet whose image it is.
    private func alreadyOpen(_ image: URL, chosen: URL, errorOutput: String) async throws -> URL {
        for mountPoint in await DiskImage.mountPoints(of: image)
            where (try? FileManager.default.contentsOfDirectory(atPath: mountPoint.path)) != nil {
            logger.notice("\(image.lastPathComponent) is open already (\(errorOutput)): using it where it's mounted, \(mountPoint.path)")
            VolumeKinds.note(chosen)
            return mountPoint
        }
        logger.error("hdiutil couldn't attach \(image.path): \(errorOutput) — something else has it open, and it isn't mounted")
        throw DiscImageError.inUse(Self.found(image: image, original: chosen, converted: nil))
    }

    /// The image file attached for `image`, once mounted: the ISO a raw
    /// CD image was converted to, or the image itself. For an emulator
    /// whose CD has to be an image (`disc-1.image`).
    func imageFile(for image: URL) async -> URL {
        await tracker.mount(of: image)?.value.converted ?? image
    }

    /// Whether `url` is converted before it's mounted: a raw CD image or a
    /// cue sheet. For the builder to say so while it takes a while.
    nonisolated static func needsConverting(_ url: URL) -> Bool {
        !isMacDiskImage(url) && (isCueSheet(url) || RawCDImage.track(ofRawImage: url) != nil)
    }

    nonisolated static func isCueSheet(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "cue"
    }

    /// What hdiutil can mount for `image`: the image itself, or for a raw
    /// CD image or a cue sheet, an ISO of its data track converted into
    /// this mounter's folder (returned as `converted` too, for the caller to
    /// remove with the mount). Throws `DiscImageError` for a layout that
    /// isn't converted, or `notEnoughSpace` when the copy won't fit.
    private func mountable(_ image: URL) async throws -> (file: URL, converted: URL?) {
        let track: RawCDImage.Track
        if Self.isCueSheet(image) {
            switch try await Blocking.run({ try RawCDImage.dataTrack(ofCue: image) }) {
            case .cooked(let file):
                logger.notice("\(image.lastPathComponent) names an ISO's sectors: mounting \(file.lastPathComponent)")
                return (file, nil)
            case .raw(let raw):
                track = raw
            }
        } else if let raw = await Blocking.run({ RawCDImage.track(ofRawImage: image) }) {
            track = raw
        } else {
            return (image, nil)
        }
        let size = await Blocking.run { FreeSpace.size(of: track.file) } ?? 0
        try FreeSpace.ensure(size, at: FileManager.default.temporaryDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let converted = root.appendingPathComponent("\(UUID().uuidString.prefix(8)).iso")
        logger.notice("\(track.file.lastPathComponent) is a raw CD image (\(track.sectorSize)-byte sectors): converting it to an ISO")
        let started = Date()
        do {
            let result = try await Blocking.run { try RawCDImage.convert(track, to: converted) }
            let seconds = Int(Date().timeIntervalSince(started))
            let stop = result.stoppedAtNonData ? ", stopping at the first sector that isn't data (music after the game's files)" : ""
            logger.notice("Converted \(result.sectors) sectors (\(result.mode1Sectors) mode 1, \(result.mode2Sectors) mode 2) in \(seconds) s\(stop)")
        } catch {
            removeConverted(converted)
            logger.error("Couldn't convert \(track.file.lastPathComponent) to an ISO: \(error)")
            throw error is RawCDImage.Failure ? DiscImageError.rawCDImage : error
        }
        return (converted, converted)
    }

    private func removeConverted(_ converted: URL?) {
        guard let converted else { return }
        do {
            try FileManager.default.removeItem(at: converted)
        } catch {
            logger.warning("Couldn't remove the converted image \(converted.path): \(error)")
        }
    }

    /// A hybrid Mac and PC disc's ISO 9660 side. Its Apple partition map
    /// leads hdiutil to look only at its HFS partition, which macOS can no
    /// longer mount, and refuse the image ("no mountable file systems"),
    /// though the ISO 9660 side, the one Windows reads, is whole. So the
    /// image is attached without mounting, and its whole device mounted as
    /// ISO 9660 in a folder of its own. Nil, with everything undone, when
    /// that fails too, saying which step failed in fixed words for a report.
    private func mountISOSide(of isoPath: URL, original: URL, converted: URL?) async -> ISOSide {
        do {
            let shadow = try newShadow()
            let attach = try await DiskImage.attach(isoPath, options: Self.attachOptions(dmg: false, root: root, shadow: shadow, mount: false))
            guard attach.succeeded,
                  let device = attach.output.split(separator: "\n").first?
                      .split(whereSeparator: \.isWhitespace).first.map(String.init),
                  device.hasPrefix("/dev/disk") else {
                logger.error("Couldn't attach \(isoPath.lastPathComponent) without mounting it: \(attach.errorOutput)")
                try? FileManager.default.removeItem(at: shadow)
                return .failed("attach-failed")
            }
            let mountPoint = root.appendingPathComponent("disc-\(UUID().uuidString.prefix(8))")
            try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            let mount = try await Process.output(
                of: "/sbin/mount", ["-t", "cd9660", "-o", "rdonly,nobrowse", device, mountPoint.path])
            guard mount.succeeded else {
                logger.error("Couldn't mount \(device) as ISO 9660: \(mount.errorOutput)")
                _ = try? await DiskImage.detach(device)
                try? FileManager.default.removeItem(at: mountPoint)
                try? FileManager.default.removeItem(at: shadow)
                return .failed("mount-failed")
            }
            await tracker.insert(mountPoint, image: original, device: device, shadow: shadow, converted: converted)
            VolumeKinds.note(original)
            logger.notice("Mounted: \(mountPoint.path) (\(device), ISO 9660)")
            return .mounted(mountPoint)
        } catch {
            logger.error("Couldn't mount \(isoPath.lastPathComponent)'s ISO 9660 side: \(error)")
            return .failed("attach-failed")
        }
    }

    private enum ISOSide {
        case mounted(URL)
        /// `attach-failed` or `mount-failed`.
        case failed(String)
    }

    /// A DMG has no header to check its size against, so only its size.
    nonisolated static func describeSize(of url: URL) -> String {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return "it is \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
    }

    /// What an ISO 9660 image's own header says about why it wouldn't
    /// mount: its size against the size its primary volume descriptor
    /// declares, or that it has none — the problem for the person, and a
    /// description for the log.
    nonisolated static func diagnoseImage(at url: URL) -> (problem: DiscImageError, description: String) {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return (.wontOpen(.init()), "the file can't be read (\(sizeText))")
        }
        defer { try? handle.close() }
        // A raw image (a BIN, often renamed .iso) keeps every sector's 2352
        // bytes, starting with the CD sync pattern, which hdiutil can't read.
        let sync: [UInt8] = [0x00] + Array(repeating: 0xFF, count: 10) + [0x00]
        if let start = try? handle.read(upToCount: sync.count), start.elementsEqual(sync) {
            return (.rawCDImage, "it is \(sizeText) and a raw CD image (2352-byte sectors, a BIN), which hdiutil can't mount")
        }
        // The primary volume descriptor is sector 16 of 2048-byte sectors.
        let descriptorOffset: UInt64 = 16 * 2048
        guard (try? handle.seek(toOffset: descriptorOffset)) != nil,
              let descriptor = try? handle.read(upToCount: 2048), descriptor.count == 2048,
              descriptor[1...5].elementsEqual("CD001".utf8) else {
            return (.notADiscImage(.init()),
                    "it is \(sizeText) and has no ISO 9660 header, so it isn't a CD image (or is cut off before its first 34 KB)")
        }
        func uint32LE(_ offset: Int) -> Int64 {
            descriptor[offset..<(offset + 4)].reversed().reduce(Int64(0)) { $0 << 8 | Int64($1) }
        }
        func uint16LE(_ offset: Int) -> Int64 {
            Int64(descriptor[offset]) | Int64(descriptor[offset + 1]) << 8
        }
        let declared = uint32LE(80) * uint16LE(128)
        let declaredText = ByteCountFormatter.string(fromByteCount: declared, countStyle: .file)
        if declared > 0 && size < declared {
            return (.incomplete(.init()),
                    "it is truncated: \(sizeText) of the \(declaredText) its header declares (an incomplete download or copy)")
        }
        return (.wontOpen(.init()), "it is a \(sizeText) ISO 9660 image whose header declares \(declaredText)")
    }

    /// The device mounted at `mountPoint` (`/dev/disk12s1`), as the kernel
    /// has it; nil when nothing is mounted there.
    nonisolated static func device(mountedAt mountPoint: URL) -> String? {
        var info = statfs()
        guard statfs(mountPoint.path, &info) == 0 else { return nil }
        let device = withUnsafeBytes(of: &info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let onPoint = withUnsafeBytes(of: &info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard device.hasPrefix("/dev/disk"), onPoint == URL(fileURLWithPath: mountPoint.path).resolvingSymlinksInPath().path
            || onPoint == mountPoint.path else { return nil }
        return device
    }

    /// Unmount everything this mounter mounted, and remove its shadow files
    /// and folder. Safe to call when nothing is mounted.
    func unmountAll() async {
        let mounted = await tracker.getAll()
        guard !mounted.isEmpty else { return }

        logger.notice("Unmounting \(mounted.count) ISO(s)...")

        for (mountPoint, mount) in mounted {
            do {
                // Unmounted first, then its device detached: a detach that
                // unmounts asks every login's disk service clients to
                // approve the unmount, and under load one takes 4-10 s to
                // answer; an unmount of our own asks none of them (detaching
                // took 0.4 s rather than 8-16 s on a busy Mac). A hybrid
                // disc's ISO side, mounted by hand, needs it anyway: its
                // device stays busy until that mount goes. If it can't be
                // unmounted (a file still open), the detach unmounts it.
                let device = mount.device ?? Self.device(mountedAt: mountPoint)
                let unmount = try await Process.output(of: "/sbin/umount", [mountPoint.path])
                if !unmount.succeeded {
                    logger.warning("Couldn't unmount \(mountPoint.path) (\(unmount.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))): detaching it as it is")
                }
                let detach = try await DiskImage.detach(device ?? mountPoint.path)
                // The folder it was mounted in, once nothing is: rmdir
                // removes only an empty one.
                if FileManager.default.fileExists(atPath: mountPoint.path), Self.device(mountedAt: mountPoint) == nil,
                   rmdir(mountPoint.path) != 0 {
                    logger.warning("Couldn't remove the mount point \(mountPoint.path): \(String(cString: strerror(errno)))")
                }
                if detach.succeeded {
                    logger.notice("Unmounted: \(mountPoint.path)")
                    removeConverted(mount.converted)
                    // Kept while attached: the copy reads through it.
                    do {
                        try FileManager.default.removeItem(at: mount.shadow)
                    } catch {
                        logger.warning("Couldn't remove the shadow file \(mount.shadow.path): \(error)")
                    }
                } else {
                    logger.error("Failed to unmount \(mountPoint.path) (exit code: \(detach.status))")
                }
            } catch {
                logger.error("Error unmounting \(mountPoint.path): \(error)")
            }
        }

        await tracker.removeAll()
        // Only once it's empty: a folder still holding a mount is never removed.
        if (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
