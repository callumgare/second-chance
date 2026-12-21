//
//  ProcessName.swift
//  ProcessKit
//
//  The executable name in a `ps` listing's command column.

import Foundation
import WrappLogging

nonisolated public enum ProcessName {
    /// The executable's file name from a `ps` `comm`/`command` value.
    ///
    /// Wine 9 reported a game as `Alibi.exe`, but Wine 10 reports its whole
    /// Windows path, backslashes and all, with a trailing space:
    /// `C:\Program Files (x86)\…\Alibi.exe `. `lastPathComponent` only splits
    /// on `/`, so on its own it hands back that entire path and nothing
    /// matching the exe by name ever finds the game.
    public static func executable(fromPSCommand command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        let name = trimmed.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? trimmed
        let bare = name.trimmingCharacters(in: .whitespaces)
        // `ps` puts the name in brackets when it can't read the arguments: a
        // process of another user's, or one exiting. It's the same program.
        if bare.count > 2, bare.hasPrefix("("), bare.hasSuffix(")") {
            return String(bare.dropFirst().dropLast())
        }
        return bare
    }

    /// The executable name of process `pid` as `ps` shows it: from its
    /// argv[0], which Wine 10 rewrites to the Windows path of the program it
    /// runs (every Wine process's actual executable is `bin/wine`). Nil when
    /// the process has gone or isn't readable.
    public static func executable(ofPID pid: pid_t) -> String? {
        arguments(ofPID: pid)?.first.map { executable(fromPSCommand: $0) }
    }

    /// Process `pid`'s arguments, argv[0] first, as it has them now (Wine
    /// rewrites them to the Windows program's). Nil when the process has
    /// gone or isn't readable.
    public static func arguments(ofPID pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        // argc, the exec path, NUL padding, then argv.
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < argc, index < size, let end = buffer[index..<size].firstIndex(of: 0) {
            arguments.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return arguments.isEmpty ? nil : arguments
    }
}
