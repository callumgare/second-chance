//
//  ProtectionTrace.swift
//  ProgramSample
//
//  Files and folders a disc copy protection leaves by name: SafeDisc's
//  loader DLLs and driver, SecuROM's, LaserLock's folder, and the like. A
//  protected disc may also hide files, or have ones that can't be read
//  (deliberately bad sectors), which the sample records apart (`hidden`,
//  `unreadable`); and a protected program has its wrapper's sections
//  (`FileAnalysis.copyProtection`). Each is named in fixed words, never a
//  file's text. Only names that belong to a protection alone are listed.

import Foundation

nonisolated public struct ProtectionTrace: Codable, Sendable, Equatable {
    /// From the top.
    public var path: String
    /// `safedisc`, `securom`, `laserlock`, `cd-cops`, `tages`, `discguard`.
    public var protection: String
}

nonisolated extension ProtectionTrace {
    /// Names, lower-cased, and the protection each belongs to.
    static let names: [String: String] = [
        "00000001.tmp": "safedisc", "00000002.tmp": "safedisc", "clcd16.dll": "safedisc", "clcd32.dll": "safedisc",
        "clokspl.exe": "safedisc", "dplayerx.dll": "safedisc", "secdrv.sys": "safedisc", "drvmgt.dll": "safedisc",
        "cms16.dll": "securom", "cms_95.dll": "securom", "cms_nt.dll": "securom", "cms32_95.dll": "securom",
        "cms32_nt.dll": "securom", "sintf16.dll": "securom", "sintf32.dll": "securom", "sintfnt.dll": "securom",
        "laserlok": "laserlock", "laserlok.in": "laserlock", "laserlok.o10": "laserlock", "laserlok.o11": "laserlock",
        "cdcops.dll": "cd-cops",
        "tages.dll": "tages", "tagesclient.exe": "tages", "tagessetup.exe": "tages",
        "ioslink.vxd": "discguard", "ioslink.sys": "discguard",
    ]

    /// Extensions only a protection uses: SafeDisc's encrypted `.icd` program.
    static let extensions: [String: String] = ["icd": "safedisc"]

    /// The traces among `paths`, files and folders, in order. Capped.
    static func found(in paths: [String]) -> [ProtectionTrace] {
        var traces: [ProtectionTrace] = []
        for path in paths where traces.count < 200 {
            let name = (path as NSString).lastPathComponent.lowercased()
            if let protection = names[name] ?? extensions[(name as NSString).pathExtension] {
                traces.append(ProtectionTrace(path: path, protection: protection))
            }
        }
        return traces
    }
}
