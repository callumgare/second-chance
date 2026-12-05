import ArgumentParser
import Foundation
import Synchronization

/// How xcodebuild signs: with this user's Apple Development identity when it
/// can be used, else ad hoc. A release is then signed again with the
/// Developer ID (`developerID()`, `DistributionSigning`).
///
/// An identity can be listed and still unusable. A process outside the
/// user's own GUI session (an agent's shell, SSH, a background login) sees
/// the identity, but its key is in the login keychain, which only that
/// session can open, so codesign fails with `errSecInternalComponent` ("User
/// interaction is not allowed") part way through the build. So the identity
/// is tried on a scratch file first, once per run of sc, and when it's
/// locked to this session but the person is logged in at the Mac, tried
/// again in their GUI session, where the build then runs (`LoginKeychain`).
enum Signing {
    /// What `--sign` (or `SC_SIGN`) asks for.
    enum Mode: String, CaseIterable, ExpressibleByArgument {
        /// The Apple Development identity, or fail.
        case identity
        /// Ad hoc, whatever identities there are.
        case adhoc
    }

    /// What signing a build will use, and why when it isn't the identity.
    struct Choice: Equatable {
        /// Build settings that override the project's signing: none to sign
        /// with the identity.
        let overrides: [String]
        /// Why it's ad hoc, for a note before the build. Nil when it says
        /// nothing (the identity, or CI).
        let note: String?

        static let identity = Choice(overrides: [], note: nil)
        static func adHoc(_ note: String?) -> Choice { Choice(overrides: Signing.adHocOverrides, note: note) }
    }

    static let adHocOverrides = ["CODE_SIGN_IDENTITY=-", "CODE_SIGN_STYLE=Manual", "DEVELOPMENT_TEAM="]

    /// What the project's `CODE_SIGN_IDENTITY = "Apple Development"` picks among.
    static let identityPrefix = "Apple Development:"

    /// What `requested` (else `SC_SIGN`) comes to here. Tries the identity at
    /// most once per run.
    static func choose(_ requested: Mode?, environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> Choice {
        let mode = try requested ?? environment["SC_SIGN"].flatMap { value -> Mode? in
            guard !value.isEmpty else { return nil }
            guard let mode = Mode(rawValue: value) else {
                throw SCError("SC_SIGN is \(value), which isn't identity or adhoc.")
            }
            return mode
        }
        switch mode {
        case .adhoc:
            return .adHoc(nil)
        case .identity:
            switch await probed() {
            case .usable: return usableChoice()
            case .none: throw SCError("--sign identity: you have no Apple Development certificate to sign with.")
            case .unusable(let why):
                throw SCError("--sign identity: your Apple Development certificate can't be used here (\(why)).",
                              hints: [unusableHint])
            }
        case nil:
            // GitHub Actions sets CI: it has no identity, and says nothing about it.
            if environment["CI"] == "true" { return .adHoc(nil) }
            return choice(for: await probed())
        }
    }

    /// The choice when nothing was asked for.
    static func choice(for probe: Probe) -> Choice {
        switch probe {
        case .usable: return usableChoice()
        case .none: return .adHoc("You have no Apple Development certificate, so this build is signed ad hoc.")
        case .unusable(let why):
            return .adHoc("Your Apple Development certificate can't be used here (\(why)), so this build is signed ad hoc. \(unusableHint)")
        }
    }

    /// The identity, saying so the first time it's reached through the GUI session.
    private static func usableChoice() -> Choice {
        guard LoginKeychain.announce() else { return .identity }
        return Choice(overrides: [], note: "This shell can't open your login keychain (as over SSH), so the builds that sign "
            + "with your Apple Development certificate run in your GUI session, as launchd jobs.")
    }

    static var unusableHint: String {
        if LoginKeychain.reachedThroughGUISession {
            return "sc tried it in your GUI session, where codesign fails like this when the key doesn't let it sign without asking: "
                + "add codesign to the key's partition list (docs/releasing.md#signing-and-notarization)."
        }
        return "Its key is in your login keychain, which only your own GUI session can open, and nobody is logged in "
            + "at this Mac: log in there, and sc runs what needs the keychain in that session."
    }

    /// What trying the identity found.
    enum Probe: Equatable {
        case usable
        /// No Apple Development identity is listed.
        case none
        /// One is listed, but signing with it failed; why, in a few words.
        case unusable(String)
    }

    private static let cache = Mutex<Probe?>(nil)

    /// Try the identity, once per run of sc.
    static func probed() async -> Probe {
        if let known = cache.withLock({ $0 }) { return known }
        let found = await probe()
        cache.withLock { $0 = found }
        return found
    }

    /// List the identities, then sign a scratch file with the first.
    static func probe() async -> Probe { await tryIdentity(identityPrefix).probe }

    /// What `security find-identity` lists for a Developer ID: the one a
    /// release is signed with for people to download (`DistributionSigning`).
    static let developerIDPrefix = "Developer ID Application:"

    /// The Developer ID identity's SHA-1, once it has signed a scratch file
    /// here. Throws when there's none, or its key can't be used from here.
    static func developerID() async throws -> String {
        let tried = await tryIdentity(developerIDPrefix)
        switch tried.probe {
        case .usable:
            if let hash = tried.hash { return hash }
            throw SCError("Your Developer ID certificate signed a test file, but sc lost track of which it was.")
        case .none:
            throw SCError("You have no Developer ID Application certificate to sign the release with.",
                          hints: ["Create one in Xcode → Settings → Accounts → Manage Certificates (docs/releasing.md#signing-and-notarization)."])
        case .unusable(let why):
            throw SCError("Your Developer ID certificate can't be used here (\(why)).", hints: [unusableHint])
        }
    }

    /// Find the first identity whose name starts with `prefix`, and sign a
    /// scratch file with it, where the login keychain is reached
    /// (`LoginKeychain`). When its key is locked to this session, reach it
    /// through the GUI session from now on, if there is one, and try again.
    static func tryIdentity(_ prefix: String) async -> (probe: Probe, hash: String?) {
        let tried = await tryIdentityOnce(prefix)
        guard tried.probe == .unusable(lockedReason), !LoginKeychain.reachedThroughGUISession,
              await LoginKeychain.reachThroughGUISessionIfNeeded() else { return tried }
        return await tryIdentityOnce(prefix)
    }

    private static func tryIdentityOnce(_ prefix: String) async -> (probe: Probe, hash: String?) {
        guard let listing = await run("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"]), listing.status == 0,
              let hash = identity(prefix, findIdentityOutput: listing.output) else { return (.none, nil) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("sc-signing-probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        do {
            try Data("sc checks it can sign\n".utf8).write(to: scratch)
        } catch {
            return (.unusable("couldn't write a file to try it on: \(error.localizedDescription)"), hash)
        }
        guard let signed = await run("/usr/bin/codesign", ["--force", "--sign", hash, scratch.path]) else {
            return (.unusable("codesign couldn't be run"), hash)
        }
        return (signed.status == 0 ? .usable : .unusable(reason(fromCodesignOutput: signed.output)), hash)
    }

    /// The first Apple Development identity's SHA-1 in `security
    /// find-identity`'s listing (`  1) 0123ABCD… "Apple Development: …"`).
    static func developmentIdentity(findIdentityOutput: String) -> String? {
        identity(identityPrefix, findIdentityOutput: findIdentityOutput)
    }

    /// The SHA-1 of the first identity in the listing whose name starts with `prefix`.
    static func identity(_ prefix: String, findIdentityOutput: String) -> String? {
        for line in findIdentityOutput.split(whereSeparator: \.isNewline) where line.contains("\"\(prefix)") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            if fields.count >= 3, fields[0].hasSuffix(")"), fields[1].allSatisfy(\.isHexDigit) { return String(fields[1]) }
        }
        return nil
    }

    /// The reason codesign gives when the key is in a keychain this session can't open.
    static let lockedReason = "errSecInternalComponent: the login keychain is locked to this session"

    /// A few words from codesign's complaint.
    static func reason(fromCodesignOutput output: String) -> String {
        if output.contains("errSecInternalComponent") || output.contains("User interaction is not allowed") {
            return lockedReason
        }
        let line = output.split(whereSeparator: \.isNewline).last.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return line.isEmpty ? "codesign failed" : line
    }

    /// Run a tool, keeping stdout and stderr together. Nil when it couldn't be started.
    private static func run(_ path: String, _ arguments: [String]) async -> (status: Int32, output: String)? {
        guard let result = try? await LoginKeychain.collect(path, arguments) else { return nil }
        return (result.status, result.output + result.error)
    }
}
