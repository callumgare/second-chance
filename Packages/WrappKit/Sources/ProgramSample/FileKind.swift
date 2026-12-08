//
//  FileKind.swift
//  ProgramSample
//
//  What a file is by its first bytes, as far as identifying a program goes:
//  the kinds of program, archive and installer file old discs carry, a few
//  of their media, and text.

import ClassicMacFormats
import Foundation

nonisolated public enum FileKind: String, Codable, Sendable, CaseIterable {
    /// A Windows program or DLL (PE).
    case pe
    /// A 16-bit Windows program (NE).
    case ne
    /// A DOS program, or an MZ stub nothing more was read of.
    case mz
    /// An OLE compound file: an MSI, an old Office document.
    case ole
    /// A Microsoft cabinet.
    case cab
    /// An InstallShield cabinet (`data1.cab` from InstallShield 6 on).
    case installShieldCab = "installshield-cab"
    /// A file `compress.exe` squeezed (`SETUP.EX_`).
    case msCompress = "ms-compress"
    case zip
    case rar
    case sevenZip = "7z"
    /// A Windows shortcut (`.lnk`).
    case lnk
    case macBinary = "macbinary"
    case appleSingle = "applesingle"
    case binHex = "binhex"
    /// An ISO 9660 image inside the folder.
    case iso
    case pdf
    case png
    case jpeg
    case gif
    case bmp
    /// RIFF: WAV, AVI.
    case riff
    case bink
    case smacker
    /// A Director movie, cast or projector's data (RIFX, or XFIR little-endian).
    case director
    /// A Flash movie (SWF).
    case flash
    case midi
    case ogg
    /// A Creative Voice file, DOS games' sound.
    case voc
    /// An IFF file: AIFF, a Mac or Amiga game's sound or pictures.
    case iff
    case quickTime = "quicktime"
    case mp3
    case text
    case empty
    case unknown

    /// What the file at `url` is, by `head`, its first bytes, reading it
    /// whole only to tell MacBinary, whose header has no magic and whose
    /// forks must be seen to fit.
    public static func of(fileAt url: URL, head: Data, size: Int) -> FileKind {
        let kind = of(head: head, name: url.lastPathComponent, size: size)
        guard kind == .unknown || kind == .text, size > head.count, size <= 64 << 20,
              head.count >= 128, head[0] == 0, head[74] == 0, (1...63).contains(Int(head[1])),
              let whole = try? Data(contentsOf: url, options: .alwaysMapped),
              MacBinary.decode(whole) != nil else { return kind }
        return .macBinary
    }

    public static func of(head: Data, name: String, size: Int) -> FileKind {
        let bytes = [UInt8](head.prefix(16))
        func starts(_ prefix: [UInt8]) -> Bool { bytes.starts(with: prefix) }
        func starts(_ text: String) -> Bool { starts(Array(text.utf8)) }
        if head.isEmpty { return size == 0 ? .empty : .unknown }
        if starts("MZ") || starts("ZM") { return executableKind(head) }
        if starts([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) { return .ole }
        if starts("MSCF") { return .cab }
        if starts("ISc(") { return .installShieldCab }
        if starts("SZDD") || starts("KWAJ") { return .msCompress }
        if starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06]) { return .zip }
        if starts("Rar!") { return .rar }
        if starts([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .sevenZip }
        if starts([0x4C, 0x00, 0x00, 0x00, 0x01, 0x14, 0x02, 0x00]) { return .lnk }
        if starts([0x00, 0x05, 0x16, 0x00]) || starts([0x00, 0x05, 0x16, 0x07]) { return .appleSingle }
        if starts("%PDF") { return .pdf }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts("GIF8") { return .gif }
        if starts("BM"), size > 26 { return .bmp }
        if starts("RIFF") { return .riff }
        if starts("BIK") || starts("KB2") { return .bink }
        if starts("SMK2") || starts("SMK4") { return .smacker }
        if starts("RIFX") || starts("XFIR") { return .director }
        if starts("FWS") || starts("CWS") || starts("ZWS") { return .flash }
        if starts("MThd") { return .midi }
        if starts("OggS") { return .ogg }
        if starts("Creative Voice") { return .voc }
        if starts("FORM") { return .iff }
        if bytes.count >= 8, Array(bytes[4..<8]) == Array("moov".utf8) || Array(bytes[4..<8]) == Array("ftyp".utf8)
            || Array(bytes[4..<8]) == Array("mdat".utf8) { return .quickTime }
        if starts("ID3") || (bytes.count > 1 && bytes[0] == 0xFF && bytes[1] & 0xE0 == 0xE0 && name.lowercased().hasSuffix(".mp3")) {
            return .mp3
        }
        if head.count > 0x8006, head[0x8001..<0x8006] == Data("CD001".utf8) { return .iso }
        if BinHex.looksLike(head) { return .binHex }
        if MacBinary.decode(head) != nil { return .macBinary }
        if looksLikeText(head) { return .text }
        return .unknown
    }

    /// PE or NE by the header `e_lfanew` points at, when it's in the head.
    static func executableKind(_ head: Data) -> FileKind {
        guard head.count >= 0x40 else { return .mz }
        let offset = Int(head[0x3C]) | Int(head[0x3D]) << 8 | Int(head[0x3E]) << 16 | Int(head[0x3F]) << 24
        guard offset > 0, offset + 2 <= head.count else { return .mz }
        let signature = head[offset..<offset + 2]
        if signature == Data("PE".utf8) { return .pe }
        if signature == Data("NE".utf8) { return .ne }
        return .mz
    }

    /// Mostly printable, in an encoding a text file of the time would use.
    static func looksLikeText(_ head: Data) -> Bool {
        let sample = head.prefix(2048)
        if sample.starts(with: [0xFF, 0xFE]) || sample.starts(with: [0xFE, 0xFF]) { return true }
        var printable = 0
        for byte in sample {
            if byte == 0 { return false }
            if byte >= 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte >= 0x80 { printable += 1 }
        }
        return printable * 100 >= sample.count * 95
    }
}
