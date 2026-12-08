//
//  DiscInfo+Device.swift
//  ProgramSample
//
//  What a mounted disc says of itself when no image was chosen: the device
//  its volume is mounted from (statfs), read raw if macOS allows it, which
//  it does for a disc image someone mounted but not for a real disc, whose
//  device only root may read; the table of contents macOS read from a CD
//  (IOCDMedia's `TOC`), which anyone may, and is where an audio track shows;
//  and DiskArbitration's description of the media. `drutil` isn't used: it
//  knows only drives Apple supports, and says no more than the TOC.

import ClassicMacFormats
import Darwin
import DiskArbitration
import Foundation
import IOKit

nonisolated extension DiscInfo {

    /// What the disc mounted at `root` says of itself.
    public static func ofVolume(_ root: URL) -> DiscInfo {
        var info = DiscInfo(from: "volume")
        let mount = Self.mount(of: root)
        info.fileSystem = mount?.fileSystem
        guard let device = mount?.device, device.hasPrefix("/dev/disk") else {
            info.unreadable = "no-device"
            return info
        }
        let bsdName = String(device.dropFirst("/dev/".count))
        let media = Self.mediaDescription(bsdName)
        info.media = media.description.isEmpty ? nil : media.description
        if let tracks = Self.toc(ofDevice: bsdName) {
            info.tracks = tracks.nilIfEmpty
            info.trackSource = "toc"
        }
        let descriptor = open("/dev/r" + bsdName, O_RDONLY)
        guard descriptor >= 0 else {
            info.unreadable = "device-not-readable"
            return info
        }
        info.from = "device"
        let source = DeviceSource(descriptor: descriptor, count: media.size ?? 1 << 40)
        if !info.read(source) { info.unreadable = "no-known-header" }
        return info
    }

    /// The file system `root` is on (`cd9660`, `hfs`, `apfs`…), and the
    /// device it's mounted from.
    static func mount(of root: URL) -> (fileSystem: String, device: String)? {
        var fs = statfs()
        guard statfs(root.path, &fs) == 0 else { return nil }
        return (Self.string(fs.f_fstypename), Self.string(fs.f_mntfromname))
    }

    /// A fixed-size C string in a struct (`statfs`'s names).
    static func string<Tuple>(_ tuple: Tuple) -> String {
        withUnsafeBytes(of: tuple) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    // MARK: - DiskArbitration

    /// The media's kind, type, content, size and block size, as
    /// DiskArbitration describes them; and its size, to read it by.
    static func mediaDescription(_ bsdName: String) -> (description: [String: String], size: Int?) {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, bsdName),
              let description = DADiskCopyDescription(disk) as? [String: Any] else { return ([:], nil) }
        let keys: [(CFString, String)] = [
            (kDADiskDescriptionMediaKindKey, "kind"),
            (kDADiskDescriptionMediaTypeKey, "type"),
            (kDADiskDescriptionMediaContentKey, "content"),
            (kDADiskDescriptionMediaSizeKey, "size"),
            (kDADiskDescriptionMediaBlockSizeKey, "blockSize"),
            (kDADiskDescriptionVolumeKindKey, "volumeKind"),
        ]
        var values: [String: String] = [:]
        for (key, name) in keys {
            switch description[key as String] {
            case let text as String: values[name] = text
            case let number as NSNumber: values[name] = number.stringValue
            default: continue
            }
        }
        return (values, (description[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.intValue)
    }

    // MARK: - The table of contents

    /// The tracks in the TOC of the CD `bsdName` (a whole disc or a
    /// partition of one) is on; nil when it isn't on a CD.
    static func toc(ofDevice bsdName: String) -> [Track]? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        var depth = 0
        while entry != 0, depth < 16 {
            if IOObjectConformsTo(entry, "IOCDMedia") != 0 {
                let property = IORegistryEntryCreateCFProperty(entry, "TOC" as CFString, kCFAllocatorDefault, 0)
                IOObjectRelease(entry)
                return (property?.takeRetainedValue() as? Data).map(Self.tracks(fromTOC:))
            }
            var parent: io_registry_entry_t = 0
            let result = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            guard result == KERN_SUCCESS else { return nil }
            entry = parent
            depth += 1
        }
        if entry != 0 { IOObjectRelease(entry) }
        return nil
    }

    /// A CDTOC (IOKit's `IOCDTypes.h`): a big-endian length, the first and
    /// last sessions, then 11-byte descriptors, the full TOC's Q
    /// subchannel entries. Points 1–99 are tracks, each starting at its
    /// PMSF; point 0xA2 is a session's lead-out. Control bit 2 marks data.
    static func tracks(fromTOC toc: Data) -> [Track] {
        guard let length = toc.be16(at: 0) else { return [] }
        let end = min(toc.count, length + 2)
        var starts: [(point: Int, session: Int, isData: Bool, sector: Int)] = []
        var leadOuts: [Int: Int] = [:]
        var offset = 4
        while offset + 11 <= end {
            if let session = toc.be8(at: offset), let control = toc.be8(at: offset + 1).map({ $0 & 0x0F }),
               let point = toc.be8(at: offset + 3), let minute = toc.be8(at: offset + 8),
               let second = toc.be8(at: offset + 9), let frame = toc.be8(at: offset + 10) {
                let sector = (minute * 60 + second) * 75 + frame - 150
                if (1...99).contains(point) {
                    starts.append((point, session, control & 0x04 != 0, sector))
                } else if point == 0xA2 {
                    leadOuts[session] = sector
                }
            }
            offset += 11
        }
        starts.sort { $0.point < $1.point }
        return starts.enumerated().map { index, start in
            let next = starts.dropFirst(index + 1).first { $0.session == start.session }?.sector
                ?? leadOuts[start.session]
            let sectors = next.map { max(0, $0 - start.sector) }
            return Track(number: start.point, kind: start.isData ? "data" : "audio", startSector: start.sector,
                         sectors: sectors, seconds: sectors.map { Double($0) / 75 }, file: nil, session: start.session)
        }
    }
}

/// A device read by `pread`, in whole 2048-byte blocks as a raw device
/// wants them.
nonisolated final class DeviceSource: ByteSource {
    let descriptor: Int32
    let count: Int

    init(descriptor: Int32, count: Int) {
        self.descriptor = descriptor
        self.count = count
    }

    deinit { close(descriptor) }

    func read(_ range: Range<Int>) -> Data? {
        guard range.lowerBound >= 0, range.upperBound <= count, range.count <= 64 << 20 else { return nil }
        let block = 2048
        let start = range.lowerBound / block * block
        let end = (range.upperBound + block - 1) / block * block
        var buffer = Data(count: end - start)
        let read = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, end - start, off_t(start)) }
        guard read >= range.upperBound - start else { return nil }
        return buffer.subdata(in: (range.lowerBound - start)..<(range.upperBound - start))
    }
}
