//
//  SecurityPrograms.swift
//  ProcessKit
//
//  Which security programs are running: what may have refused to let a file
//  be opened.

import Foundation

/// The antivirus and other security programs running, for a failure that
/// one may have caused: macOS says only "Operation not permitted" when a
/// security program refuses to let a file be opened, never which did.
nonisolated public enum SecurityPrograms {
    /// What a known program's processes have in their path, lowercased, and
    /// the fixed word for it.
    static let known: [(mark: String, name: String)] = [
        ("avast", "avast"), ("avg", "avg"), ("avira", "avira"), ("bitdefender", "bitdefender"),
        ("clamxav", "clamxav"), ("crowdstrike", "crowdstrike"), ("eset", "eset"),
        ("f-secure", "f-secure"), ("intego", "intego"), ("virusbarrier", "intego"), ("jamfprotect", "jamf-protect"),
        ("kaspersky", "kaspersky"), ("mackeeper", "mackeeper"), ("malwarebytes", "malwarebytes"),
        ("mcafee", "mcafee"), ("microsoft defender", "microsoft-defender"), ("wdavdaemon", "microsoft-defender"),
        ("norton", "norton"), ("symantec", "norton"), ("northpolesec.santa", "santa"), ("google.santa", "santa"),
        ("sentinelone", "sentinelone"), ("sentineld", "sentinelone"), ("sophos", "sophos"),
        ("surfshark", "surfshark"), ("totalav", "totalav"), ("trendmicro", "trend-micro"), ("trend micro", "trend-micro"),
        ("webroot", "webroot"),
    ]

    /// The known ones with a process in `list`, as fixed words, sorted: safe
    /// in any report. One running needn't be what refused.
    public static func running(in list: ProcessList) -> [String] {
        let found = list.entries.compactMap { entry -> String? in
            // Not the name of the user whose folder it's in, and only from the
            // start of a word, so "eset" isn't found in "reset".
            let folders = entry.command.split(separator: "/")
            let command = folders.first == "Users" ? folders.dropFirst(2).joined(separator: "/") : entry.command
            let words = " " + command.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : " " }.joined() + " "
            return known.first { program in
                let mark = program.mark.replacingOccurrences(of: ".", with: " ")
                return words.contains(" " + mark)
            }?.name
        }
        return Set(found).sorted()
    }

    /// The system extensions running, by file name, sorted: how a security
    /// program watches files being opened, so a program `known` lacks shows
    /// here. For the log, as the names are whatever is on the Mac.
    public static func systemExtensions(in list: ProcessList) -> [String] {
        let names = list.entries.compactMap { entry -> String? in
            guard entry.command.hasPrefix("/Library/SystemExtensions/") else { return nil }
            return entry.command.split(separator: "/").first { $0.hasSuffix(".systemextension") }
                .map { String($0.dropLast(".systemextension".count)) }
        }
        return Set(names).sorted()
    }
}
