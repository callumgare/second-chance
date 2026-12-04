import Foundation

/// Signing a Release build with the Developer ID, for people to download
/// (docs/releasing.md#signing-and-notarization).
///
/// xcodebuild signs what it builds with the Apple Development identity, and
/// leaves code it only copies in as it came: Sparkle's package ships its
/// helpers (Autoupdate, Updater.app, its XPC services) signed ad hoc, and the
/// in-process helpers' script signs their dylib ad hoc. Apple notarizes only
/// an app whose every piece of code is signed with a Developer ID, with the
/// hardened runtime and a secure timestamp. So the whole app is signed again,
/// innermost code first (a bundle's signature seals what's inside it), each
/// piece keeping its identifier and entitlements.
enum DistributionSigning {
    /// Bundles that can hold code of their own.
    static let codeBundleExtensions: Set<String> = ["app", "xpc", "framework", "appex", "bundle", "plugin"]

    /// An entitlement a development signature carries, which notarization refuses.
    static let developmentOnlyEntitlements = ["com.apple.security.get-task-allow"]

    /// Every piece of code inside `app`, not the app itself, innermost first:
    /// bundles with an executable, and Mach-O files that aren't a bundle's own
    /// executable (a dylib, a helper tool). Links are left out, as what they
    /// point to is listed where it is.
    static func nestedCode(in app: URL) throws -> [URL] {
        let root = app
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            throw SCError("Couldn't look through \(app.path) for the code in it.")
        }
        var bundles: [URL] = []
        var executables: Set<String> = []
        var loose: [URL] = []
        for case let url as URL in walk {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                guard codeBundleExtensions.contains(url.pathExtension.lowercased()),
                      let executable = Bundle(url: url)?.executableURL.flatMap(realPath) else { continue }
                bundles.append(url)
                executables.insert(executable)
            } else if values.isRegularFile == true, isMachO(url) {
                loose.append(url)
            }
        }
        if let own = Bundle(url: root)?.executableURL.flatMap(realPath) { executables.insert(own) }
        let code = bundles + loose.filter { realPath($0).map { !executables.contains($0) } ?? true }
        // Deepest first, so what a bundle holds is signed before the bundle.
        return code.enumerated().sorted { a, b in
            let (da, db) = (a.element.pathComponents.count, b.element.pathComponents.count)
            return da != db ? da > db : a.offset < b.offset
        }.map(\.element)
    }

    /// `url`'s path with every link resolved, or nil when nothing is there.
    /// Not `resolvingSymlinksInPath()`, which takes `/private` off some paths
    /// and not others, so the same file can come out two ways.
    static func realPath(_ url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path, let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    /// Whether `file` starts as a Mach-O file or a universal one does.
    static func isMachO(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
        let magic = head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        // Thin 32- and 64-bit, either byte order, and fat (universal).
        return [0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe, 0xcafebabe, 0xbebafeca].contains(magic)
    }

    /// Sign every piece of code in `app`, then `app`, with `identity` (a SHA-1).
    /// `progress` hears each one's name as it's signed.
    static func sign(_ app: URL, identity: String, progress: @Sendable (String) -> Void = { _ in }) async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("sc-entitlements-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        for code in try nestedCode(in: app) + [app] {
            progress(code.lastPathComponent)
            var arguments = ["--force", "--sign", identity, "--timestamp", "--options", "runtime", "--preserve-metadata=identifier"]
            if let entitlements = try await entitlements(of: code) {
                let file = scratch.appendingPathComponent("\(UUID().uuidString).plist")
                try entitlements.write(to: file)
                arguments += ["--entitlements", file.path]
            }
            let signed = try await LoginKeychain.collect("/usr/bin/codesign", arguments + [code.path])
            guard signed.succeeded else {
                throw SCError("Couldn't sign \(code.path) with the Developer ID.",
                              hints: [Signing.reason(fromCodesignOutput: signed.output + signed.error)])
            }
        }
    }

    /// What `code` is entitled to now, as a plist to sign it with, less what
    /// only a development signature may have. Nil when it has none.
    static func entitlements(of code: URL) async throws -> Data? {
        let shown = try await Proc.collect("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", code.path])
        guard shown.succeeded else {
            throw SCError("Couldn't read the entitlements of \(code.path).", hints: [shown.error])
        }
        return try entitlements(fromCodesignXML: Data(shown.output.utf8))
    }

    /// `codesign -d --entitlements - --xml`'s plist with the development-only
    /// entitlements taken out; nil for none.
    static func entitlements(fromCodesignXML xml: Data) throws -> Data? {
        guard !xml.isEmpty,
              var entitlements = try PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any] else { return nil }
        for key in developmentOnlyEntitlements { entitlements.removeValue(forKey: key) }
        guard !entitlements.isEmpty else { return nil }
        return try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
    }

    /// What in `app` isn't signed as notarization needs, each with why.
    static func problems(in app: URL) async throws -> [String] {
        var problems: [String] = []
        for code in try nestedCode(in: app) + [app] {
            let shown = try await Proc.collect("/usr/bin/codesign", ["-dv", "--verbose=2", code.path])
            let details = shown.output + shown.error
            var missing: [String] = []
            if !details.contains("Authority=Developer ID Application:") { missing.append("not signed with the Developer ID") }
            if !details.contains("Timestamp=") { missing.append("no secure timestamp") }
            if details.firstMatch(of: #/flags=0x[0-9a-f]+\([^)]*runtime/#) == nil { missing.append("no hardened runtime") }
            if !missing.isEmpty { problems.append("\(code.path): \(missing.joined(separator: ", "))") }
        }
        return problems
    }
}

/// Having Apple notarize a release, with `notarytool` and the credentials
/// saved in the login keychain under a profile name (`xcrun notarytool
/// store-credentials <profile> … --keychain <login keychain>`).
///
/// The login keychain is named in every call: without `--keychain`,
/// notarytool keeps and looks for the profile in the data-protection
/// keychain, which macOS closes while the screen is locked ("No Keychain
/// password item found for profile"), where the login keychain stays open.
enum Notarization {
    /// The login keychain, where the profile is saved.
    static var loginKeychain: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains/login.keychain-db").path
    }

    /// notarytool's arguments for the credentials saved as `profile`.
    static func credentials(_ profile: String) -> [String] {
        ["--keychain-profile", profile, "--keychain", loginKeychain]
    }

    /// The profile's name unless `.env` names another (`NOTARY_KEYCHAIN_PROFILE`).
    static let defaultProfile = "notary"

    static func profile(settings: [String: String]) -> String {
        settings["NOTARY_KEYCHAIN_PROFILE"].flatMap { $0.isEmpty ? nil : $0 } ?? defaultProfile
    }

    /// Fail unless notarytool can use `profile` here: it's saved, the
    /// keychain holding it can be opened, and Apple accepts the credentials.
    static func check(profile: String) async throws {
        let history = try await LoginKeychain.collect("/usr/bin/xcrun", ["notarytool", "history"] + credentials(profile) + ["--output-format", "json"])
        guard history.succeeded else {
            let said = (history.error + history.output).trimmingCharacters(in: .whitespacesAndNewlines)
            var hints = [said]
            if said.contains("keychainLocked") || said.contains("User interaction is not allowed") {
                hints.append(Signing.unusableHint)
            } else {
                hints.append("Save the credentials with: xcrun notarytool store-credentials \(profile) … --keychain \(loginKeychain)"
                    + " (docs/releasing.md#signing-and-notarization)")
            }
            throw SCError("notarytool can't use the keychain profile \(profile).", hints: hints)
        }
    }

    /// What `notarytool submit --output-format json` says.
    struct Submission: Decodable, Equatable {
        let id: String
        let status: String
        let message: String?
    }

    static func submission(fromJSON output: String) -> Submission? {
        try? JSONDecoder().decode(Submission.self, from: Data(output.utf8))
    }

    /// The issues in `notarytool log`'s JSON, one line each.
    static func issues(fromLogJSON output: String) -> [String] {
        struct Log: Decodable {
            struct Issue: Decodable { let path: String?; let message: String? }
            let issues: [Issue]?
        }
        guard let log = try? JSONDecoder().decode(Log.self, from: Data(output.utf8)) else { return [] }
        return (log.issues ?? []).map { [$0.path, $0.message].compactMap(\.self).joined(separator: ": ") }
    }

    /// Send `zip` (of the app) to Apple and wait for its answer. Throws with
    /// Apple's reasons when it isn't accepted.
    static func submit(_ zip: URL, profile: String) async throws -> Submission {
        let submitted = try await LoginKeychain.collect("/usr/bin/xcrun", [
            "notarytool", "submit", zip.path,
        ] + credentials(profile) + ["--wait", "--output-format", "json"])
        guard let submission = submission(fromJSON: submitted.output) else {
            throw SCError("notarytool couldn't submit the app.", hints: [submitted.error + submitted.output])
        }
        guard submission.status == "Accepted" else {
            let log = try await LoginKeychain.collect("/usr/bin/xcrun", ["notarytool", "log", submission.id] + credentials(profile))
            let issues = issues(fromLogJSON: log.output)
            throw SCError("Apple didn't notarize the app: \(submission.status)\(submission.message.map { " (\($0))" } ?? "").",
                          hints: issues.isEmpty ? ["xcrun notarytool log \(submission.id) " + credentials(profile).joined(separator: " ")] : issues)
        }
        return submission
    }

    /// Attach Apple's ticket to `app`, so it opens without asking Apple
    /// first, and check that Gatekeeper now takes it as notarized.
    static func staple(_ app: URL) async throws {
        let stapled = try await Proc.collect("/usr/bin/xcrun", ["stapler", "staple", app.path])
        guard stapled.succeeded else {
            throw SCError("Couldn't staple the notarization ticket to the app.", hints: [stapled.output + stapled.error])
        }
        let assessed = try await Proc.collect("/usr/sbin/spctl", ["--assess", "--type", "execute", "--verbose=2", app.path])
        let said = assessed.output + assessed.error
        guard assessed.succeeded, said.contains("source=Notarized Developer ID") else {
            throw SCError("Gatekeeper doesn't take the stapled app as notarized.", hints: [said])
        }
    }
}
