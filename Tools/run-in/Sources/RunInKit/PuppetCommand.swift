import ArgumentParser
import Foundation

/// `./run-in puppet [--slot <slot>] <verb> …`: sc's puppet, driving a program
/// in a slot.
struct PuppetCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "puppet",
        abstract: "Drive a program in a slot with sc's puppet: start it there, then any verb, with its files brought here.",
        discussion: """
        `start` is a project run (the copy sent, the app built here first), and the puppet's server \
        carries on in the slot after it. Every other verb runs in the slot's copy as it is, sending \
        nothing. Pictures, recordings and logs it names are copied here, into .run/puppet/<slot>/, and \
        their paths here printed in place of the slot's. Uses the slot this session holds (or --slot), \
        else claims one (--purpose).

        Example: ./run-in puppet --purpose "Lure's menus" start lure-of-the-temptress, then \
        ./run-in puppet shot lure
        """
    )

    @OptionGroup var claim: ClaimOptions

    @Option(help: ArgumentHelp("The slot, as slot-1 or slot-1@other-mac.", valueName: "slot"))
    var slot: String?

    @Argument(parsing: .captureForPassthrough, help: ArgumentHelp("The puppet verb and its arguments, as for sc puppet.", valueName: "verb"))
    var verb: [String] = []

    func validate() throws {
        guard let first = verb.first, !first.hasPrefix("-") else { throw ValidationError("Name the puppet verb: start, shot, do, …") }
    }

    func run() throws {
        let slots = try ScreenSlots()
        var list = try slots.list()
        var held = try SlotChoice.held(named: slot, in: list, ancestors: Processes.ancestors())
        if held == nil {
            let found = try SlotRun.claimAndFind((slot.map { [$0] } ?? []) + claim.claimArguments(), slots: slots)
            (held, list) = (found.0, found.1)
        }
        guard let held else { throw RunInError("No slot to drive a program in.") }
        let arguments = ["puppet"] + verb
        if verb.first == "start" {
            let status = try SlotRun.run(slot: held, list: list, slots: slots, scArguments: arguments, ownScreen: false)
            if status != 0 { throw ExitCode(status) }
            return
        }
        let address = held.address(from: list.host)
        let (status, output, error) = try Shell.collectData(slots.executable, ["run", address, "--no-sync", "--", "./sc"] + arguments,
                                                            directory: RunIn.repoRoot)
        FileHandle.standardError.write(error)
        let text = String(decoding: output, as: UTF8.self)
        let local = RunIn.repoRoot.appendingPathComponent(".run/puppet/\(address)", isDirectory: true)
        let fetched = Self.fetch(PuppetFiles.paths(in: text, user: held.user), from: address, user: held.user, into: local,
                                 slots: slots)
        FileHandle.standardOutput.write(Data(PuppetFiles.replacing(fetched, in: text).utf8))
        if status != 0 { throw ExitCode(status) }
    }

    /// Copy each file here, keeping its place under the puppet folder; the
    /// slot's path to the local one, for those that came.
    static func fetch(_ paths: [String], from address: String, user: String, into local: URL, slots: ScreenSlots) -> [String: String] {
        var fetched: [String: String] = [:]
        for path in paths {
            let target = local.appendingPathComponent(PuppetFiles.relative(path, user: user))
            let folder = target.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let home = "/Users/\(user)/"
            let result = try? Shell.collect(slots.executable, ["get", address, String(path.dropFirst(home.count)), "--to", folder.path])
            if result?.status == 0, FileManager.default.fileExists(atPath: target.path) { fetched[path] = target.path }
        }
        return fetched
    }
}

/// The files a puppet verb names in the slot: under the slot user's puppet
/// folder (`~/Library/Caches/SecondChance/puppet`).
enum PuppetFiles {
    static func folder(_ user: String) -> String { "/Users/\(user)/Library/Caches/SecondChance/puppet/" }

    /// Each path under the puppet folder in `text`, once, in order.
    static func paths(in text: String, user: String) -> [String] {
        let pattern = NSRegularExpression.escapedPattern(for: folder(user)) + #"[^\s"',;()]+"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen: [String] = []
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            var path = String(text[range])
            while path.hasSuffix(".") || path.hasSuffix(":") { path.removeLast() }
            if !seen.contains(path) { seen.append(path) }
        }
        return seen
    }

    /// Where under the puppet folder a path is.
    static func relative(_ path: String, user: String) -> String { String(path.dropFirst(folder(user).count)) }

    static func replacing(_ fetched: [String: String], in text: String) -> String {
        // Longest first, so a path that begins another isn't put in its place.
        fetched.keys.sorted { $0.count > $1.count }.reduce(text) { text, path in
            text.replacingOccurrences(of: path, with: fetched[path] ?? path)
        }
    }
}
