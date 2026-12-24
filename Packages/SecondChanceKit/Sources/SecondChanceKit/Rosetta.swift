//
//  Rosetta.swift
//  SecondChanceKit
//
//  Wine is x86_64, so on Apple silicon every Wine program runs under Rosetta,
//  which macOS doesn't install until something asks for it. Opening an
//  Intel-only app from the Finder makes macOS offer it, but Second Chance and
//  the wrapps it makes are universal, and Wine started from a shell just fails: `sh` reports "Bad CPU
//  type in executable" and exits 126, so a build stops at its first Wine
//  program with `WineError.executionFailed`. So a build checks first and
//  offers to install it (`WrappBuildInput.ensureRosetta`), and so does a wrapp
//  that runs Wine, as it may be opened on another Mac (`ensureRosetta` in
//  WrappTemplate).
//

import Foundation
import Logging

private nonisolated let logger = Logger(label: "au.gare.callum.second-chance.Shared.Rosetta")

nonisolated public enum Rosetta {

    public enum InstallOutcome: Equatable {
        case installed
        /// The person cancelled macOS's password prompt.
        case cancelled
        /// `softwareupdate` failed, or Rosetta still doesn't run afterwards.
        case failed(reason: String)
    }

    /// Whether this Mac can run x86_64 programs: by running one, the way
    /// Wine would be run, rather than by looking for Rosetta's files.
    public static func isInstalled() async -> Bool {
        #if arch(x86_64)
        // An Intel Mac, or this process is already running under Rosetta.
        return true
        #else
        do {
            let result = try await Process.output(of: "/usr/bin/arch", ["-x86_64", "/usr/bin/true"])
            if !result.succeeded {
                let detail = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                logger.warning("Rosetta isn't installed: arch -x86_64 exited \(result.status): \(detail)")
            }
            return result.succeeded
        } catch {
            // Couldn't even ask: let the build find out for itself.
            logger.error("Couldn't check for Rosetta: \(ErrorChain.describe(error))")
            return true
        }
        #endif
    }

    /// Install Rosetta with `softwareupdate`, which needs an administrator:
    /// macOS asks for a password through `osascript`, showing `prompt`.
    public static func install(prompt: String) async -> InstallOutcome {
        logger.notice("Installing Rosetta")
        let command = "/usr/sbin/softwareupdate --install-rosetta --agree-to-license"
        // In an AppleScript string, so a translation's quotes are escaped.
        let prompt = prompt
            .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(command)\" with administrator privileges with prompt \"\(prompt)\""
        let result: ProcessOutput
        do {
            result = try await Process.output(of: "/usr/bin/osascript", ["-e", script])
        } catch {
            logger.error("Couldn't run osascript to install Rosetta: \(ErrorChain.describe(error))")
            return .failed(reason: error.localizedDescription)
        }
        let output = (result.output + result.errorOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        // AppleScript's userCanceledErr.
        if result.errorOutput.contains("(-128)") {
            logger.notice("The person cancelled installing Rosetta")
            return .cancelled
        }
        guard result.succeeded else {
            logger.error("Installing Rosetta failed (osascript exited \(result.status)): \(output)")
            return .failed(reason: output)
        }
        guard await isInstalled() else {
            logger.error("softwareupdate said it installed Rosetta, but it still doesn't run: \(output)")
            return .failed(reason: output)
        }
        logger.notice("Installed Rosetta")
        return .installed
    }
}
