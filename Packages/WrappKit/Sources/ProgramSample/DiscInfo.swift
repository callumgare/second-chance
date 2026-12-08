//
//  DiscInfo.swift
//  ProgramSample
//
//  What a disc says of itself, apart from its files: the ISO 9660 primary
//  volume descriptor and its Joliet twin (the volume's name, its set, its
//  publisher, who prepared it, the program that made it, and its dates),
//  a hybrid disc's Mac side (its HFS or HFS+ header's name and dates), its
//  tracks (data and audio, and how long each is), the files ISO 9660 marks
//  hidden or associated, and what macOS says of the media. Read from a disc
//  image when one was chosen, or from a mounted disc's device when macOS
//  lets it be read, which for a real disc it usually doesn't; then only the
//  table of contents macOS keeps for a CD, and its description of the media,
//  are there. Nothing here names where anything is on the Mac.

import Foundation

nonisolated public struct DiscInfo: Codable, Sendable, Equatable {
    /// An ISO 9660 volume descriptor's text and dates. Text is trimmed;
    /// dates are ISO 8601 with the disc's own time zone, nil when unset.
    public struct VolumeDescriptor: Codable, Sendable, Equatable {
        public var systemID: String?
        public var volumeID: String?
        public var volumeSetID: String?
        public var publisherID: String?
        public var dataPreparerID: String?
        public var applicationID: String?
        public var copyrightFile: String?
        public var abstractFile: String?
        public var bibliographicFile: String?
        public var created: String?
        public var modified: String?
        public var expires: String?
        public var effective: String?
        /// The volume's size in its blocks, and their size.
        public var volumeBlocks: Int?
        public var blockSize: Int?
    }

    /// A hybrid disc's Mac side, or a Mac disc's only one.
    public struct MacVolume: Codable, Sendable, Equatable {
        /// `hfs`, `hfs+` or `hfsx`; `hfs+ in hfs` for an HFS+ volume
        /// wrapped in an HFS one.
        public var kind: String
        /// HFS keeps it in its header; HFS+ only in its catalog, so nil.
        public var name: String?
        /// The Mac kept these in local time, so they're written without a zone.
        public var created: String?
        public var modified: String?
        public var backedUp: String?
        /// The partition it's in, by the Apple partition map's type
        /// (`Apple_HFS`), when the disc has a map.
        public var partition: String?
    }

    public struct Track: Codable, Sendable, Equatable {
        public var number: Int
        /// `audio`, or the data mode: `mode1`, `mode2`, `data`.
        public var kind: String
        /// From the start of its file (a cue sheet's) or of the disc.
        public var startSector: Int?
        public var sectors: Int?
        /// At 75 sectors a second.
        public var seconds: Double?
        /// The cue sheet's file it's in: its name only.
        public var file: String?
        public var session: Int?
    }

    /// Where it was read from: `image`, `device` (a mounted disc's
    /// device), or `volume` (macOS's description of it alone).
    public var from: String
    /// The image chosen, by name, and what kind it turned out to be:
    /// `iso` (2048-byte sectors), `raw-2352`, `raw-2448`, `cue`, `unknown`.
    public var imageName: String?
    public var imageFormat: String?
    /// The mounted volume's file system: `cd9660`, `hfs`, `udf`, `cddafs`…
    public var fileSystem: String?
    /// Why the disc's own sectors couldn't be read, in fixed words:
    /// `device-not-readable` (macOS keeps a real disc's device to itself),
    /// `no-device`, `image-not-readable`, `no-known-header`.
    public var unreadable: String?
    public var primary: VolumeDescriptor?
    public var joliet: VolumeDescriptor?
    /// An El Torito boot record: a disc a PC could start from.
    public var bootable: Bool?
    public var mac: MacVolume?
    /// The Apple partition map's partitions, as `name (type)`.
    public var applePartitions: [String]?
    public var tracks: [Track]?
    /// Where the tracks came from: `cue`, `image` (a lone image is one
    /// track), `toc` (the table of contents macOS read from the disc).
    public var trackSource: String?
    /// macOS's description of the media (DiskArbitration's): its kind,
    /// content, size and block size.
    public var media: [String: String]?
    /// Paths ISO 9660 marks hidden, or associated (a Mac file's resource
    /// fork, on a hybrid disc), which a Mac may not show. Capped.
    public var hiddenPaths: [String]?
    public var associatedPaths: [String]?
    /// The tree had more directory records than are read (`maxRecords`).
    public var recordsCapped: Bool?

    public init(from: String) {
        self.from = from
    }

    /// Hidden and associated paths kept, each.
    static let maxFlaggedPaths = 500
    /// Directory records read in all.
    static let maxRecords = 50_000
}
