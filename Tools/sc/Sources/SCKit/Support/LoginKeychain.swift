import Foundation
import Synchronization

/// Running the tools that need the login keychain (codesign with an
/// identity, xcodebuild signing what it builds, notarytool, Sparkle's tools,
/// `security`) where they can open it.
///
/// The login keychain opens only to the person's own GUI session. A process
/// elsewhere (an SSH shell, an agent's) sees the identities listed, but
/// signing fails with `errSecInternalComponent`. A job launchd starts in that
/// session (the `gui/<uid>` domain) can open it, so when sc runs outside the
/// session while the person is logged in at the Mac, these tools run as such
/// jobs (`GUISessionJob`), while sc stays in the terminal to ask its
/// questions. Any command switches over this way: `Signing.tryIdentity` does
/// when an identity it tries is locked to this session, so every build that
/// signs, and `sc release`, which needs the keychain whatever it builds,
/// calls `reachThroughGUISessionIfNeeded` up front. Until then, and where
/// the keychain opens here, they run here.
enum LoginKeychain {
    private struct State {
        var throughGUISession = false
        var announced = false
    }

    private static let state = Mutex(State())

    static var reachedThroughGUISession: Bool { state.withLock { $0.throughGUISession } }

    /// Run the keychain's tools in the GUI session from now on, when this
    /// process isn't in it but the person is logged in at the Mac. Returns
    /// whether they will be.
    static func reachThroughGUISessionIfNeeded() async -> Bool {
        if reachedThroughGUISession { return true }
        guard await GUISession.managerName() != "Aqua", await GUISessionJob.domainExists() else { return false }
        state.withLock { $0.throughGUISession = true }
        return true
    }

    /// True the first time it's asked once the tools run in the GUI session,
    /// so that whoever asks first says so, and only once a run.
    static func announce() -> Bool {
        state.withLock { state in
            guard state.throughGUISession, !state.announced else { return false }
            state.announced = true
            return true
        }
    }

    /// `Proc.collect`, in the GUI session when it's to be reached through it.
    static func collect(
        _ exe: String,
        _ args: [String],
        env: [String: String?] = [:],
        cwd: URL? = nil
    ) async throws -> Proc.Collected {
        guard reachedThroughGUISession else { return try await Proc.collect(exe, args, env: env, cwd: cwd) }
        return try await GUISessionJob(exe, args, env: env, cwd: cwd, mergeOutput: false).collect()
    }

    /// `Proc.stream`, in the GUI session when it's to be reached through it.
    static func stream(
        _ exe: String,
        _ args: [String],
        env: [String: String?] = [:],
        cwd: URL? = nil,
        onLine: @escaping @Sendable (String) async -> Void
    ) async throws -> Int32 {
        guard reachedThroughGUISession else { return try await Proc.stream(exe, args, env: env, cwd: cwd, onLine: onLine) }
        return try await GUISessionJob(exe, args, env: env, cwd: cwd, mergeOutput: true).stream(onLine: onLine)
    }
}

/// One program run as a launchd job in this user's GUI session, its output
/// and exit status handed back through files in a folder of its own.
///
/// The job is a shell that writes its pid, runs the program with stdin from
/// /dev/null and its output into the folder, then writes the status last, so
/// a status file means the program has finished. Ctrl-C (the task cancelled)
/// boots the job out, which ends it, and the job is booted out once done.
struct GUISessionJob {
    let label = "au.gare.callum.second-chance.sc-job.\(UUID().uuidString.lowercased())"
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sc-gui-job-\(UUID().uuidString)")
    let arguments: [String]
    let environment: [String: String]
    let workingDirectory: String
    let mergeOutput: Bool

    init(_ exe: String, _ args: [String], env: [String: String?], cwd: URL?, mergeOutput: Bool) {
        arguments = [exe] + args
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in env { environment[key] = value }
        self.environment = environment
        workingDirectory = (cwd ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).path
        self.mergeOutput = mergeOutput
    }

    static var domain: String { "gui/\(getuid())" }

    /// Whether this user is logged in at the Mac, so that their GUI session
    /// has a launchd domain to start a job in.
    static func domainExists() async -> Bool {
        (try? await Proc.collect("/bin/launchctl", ["print", domain]).succeeded) ?? false
    }

    var output: URL { folder.appendingPathComponent("out") }
    var errors: URL { folder.appendingPathComponent("err") }
    var status: URL { folder.appendingPathComponent("status") }
    var pid: URL { folder.appendingPathComponent("pid") }

    /// The shell the job runs, the program and its arguments after it.
    var script: String {
        let errors = mergeOutput ? "2>&1" : "2>\"$SC_JOB_DIR/err\""
        return """
        echo $$ > "$SC_JOB_DIR/pid"
        "$@" </dev/null >"$SC_JOB_DIR/out" \(errors)
        echo $? > "$SC_JOB_DIR/status.part" && mv "$SC_JOB_DIR/status.part" "$SC_JOB_DIR/status"
        """
    }

    /// The job's launchd property list.
    var propertyList: [String: Any] {
        var environment = self.environment
        environment["SC_JOB_DIR"] = folder.path
        return [
            "Label": label,
            "ProgramArguments": ["/bin/sh", "-c", script, "sc-job"] + arguments,
            "EnvironmentVariables": environment,
            "WorkingDirectory": workingDirectory,
            "RunAtLoad": true,
            // Not throttled as a background job would be: xcodebuild runs this way.
            "ProcessType": "Interactive",
            "StandardInPath": "/dev/null",
            "StandardOutPath": folder.appendingPathComponent("launchd.log").path,
            "StandardErrorPath": folder.appendingPathComponent("launchd.log").path,
        ]
    }

    func collect() async throws -> Proc.Collected {
        // Read before the folder is removed, once the job has finished.
        var said = (output: "", error: "")
        let code = try await run { finished in
            if finished { said = (Self.text(output), Self.text(errors)) }
        }
        return Proc.Collected(status: code, output: said.output, error: said.error)
    }

    func stream(onLine: @escaping @Sendable (String) async -> Void) async throws -> Int32 {
        var reader = LineReader(file: output)
        let code = try await run { finished in
            for line in reader.read(finished: finished) { await onLine(line) }
        }
        return code
    }

    /// Start the job, call `poll` as it runs (with true once, after it has
    /// finished), and return its exit status.
    private func run(poll: (Bool) async throws -> Void) async throws -> Int32 {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plist = folder.appendingPathComponent("job.plist")
        try PropertyListSerialization.data(fromPropertyList: propertyList, format: .xml, options: 0).write(to: plist)
        let started = try await Proc.collect("/bin/launchctl", ["bootstrap", Self.domain, plist.path])
        guard started.succeeded else {
            throw SCError("Couldn't start \(arguments[0]) in your GUI session.",
                          hints: [(started.error + started.output).trimmingCharacters(in: .whitespacesAndNewlines), Signing.unusableHint])
        }
        do {
            let code = try await wait(poll: poll)
            await bootOut()
            return code
        } catch {
            await bootOut()
            throw error
        }
    }

    private func wait(poll: (Bool) async throws -> Void) async throws -> Int32 {
        // launchd starts a job at once; one that hasn't written its pid by
        // now never will.
        let startBy = ContinuousClock.now + .seconds(30)
        var jobPID: pid_t?
        while true {
            try Task.checkCancellation()
            if let code = finishedStatus() {
                try await poll(true)
                return code
            }
            try await poll(false)
            if jobPID == nil { jobPID = pid_t(Self.text(pid).trimmingCharacters(in: .whitespacesAndNewlines)) }
            if let jobPID {
                // Gone without a status: killed. Its status may have landed since the last look.
                if kill(jobPID, 0) != 0 && errno == ESRCH {
                    if let code = finishedStatus() { try await poll(true); return code }
                    throw SCError("\(arguments[0]) stopped in your GUI session without finishing.", hints: [Self.text(errors)])
                }
            } else if ContinuousClock.now > startBy {
                throw SCError("\(arguments[0]) didn't start in your GUI session.",
                              hints: [Self.text(folder.appendingPathComponent("launchd.log"))])
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func finishedStatus() -> Int32? {
        Int32(Self.text(status).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func bootOut() async {
        _ = try? await Proc.collect("/bin/launchctl", ["bootout", "\(Self.domain)/\(label)"])
    }

    private static func text(_ file: URL) -> String {
        (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// The whole lines added to a file since the last read.
struct LineReader {
    let file: URL
    private var offset: UInt64 = 0
    private var partial = Data()

    init(file: URL) { self.file = file }

    /// What's been added since the last call, line by line; once `finished`,
    /// the last line too, even with no newline after it.
    mutating func read(finished: Bool) -> [String] {
        if let handle = try? FileHandle(forReadingFrom: file) {
            defer { try? handle.close() }
            if (try? handle.seek(toOffset: offset)) != nil, let added = try? handle.readToEnd() {
                offset += UInt64(added.count)
                partial.append(added)
            }
        }
        var lines: [String] = []
        while let newline = partial.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: partial[partial.startIndex..<newline], as: UTF8.self))
            partial = Data(partial[partial.index(after: newline)...])
        }
        if finished, !partial.isEmpty {
            lines.append(String(decoding: partial, as: UTF8.self))
            partial = Data()
        }
        return lines
    }
}
