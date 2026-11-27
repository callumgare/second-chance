import Foundation

/// What went wrong, said for the person running run-in, with what they can do.
public struct RunInError: Error, CustomStringConvertible, LocalizedError {
    public let message: String
    public let hints: [String]

    public init(_ message: String, hints: [String] = []) {
        self.message = message
        self.hints = hints
    }

    public var description: String {
        ([message] + hints.map { "  → \($0)" }).joined(separator: "\n")
    }

    public var errorDescription: String? { description }
}

/// Running programs, and quoting for a shell.
enum Shell {
    struct Result {
        let status: Int32
        let output: String
        let error: String
    }

    /// Run `executable` and collect what it prints. `input`, if given, is
    /// written to its standard input; otherwise it reads nothing.
    static func collect(_ executable: String, _ arguments: [String], input: FileHandle? = nil) throws -> Result {
        let (status, output, error) = try collectData(executable, arguments, input: input)
        return Result(status: status, output: String(decoding: output, as: UTF8.self), error: String(decoding: error, as: UTF8.self))
    }

    static func collectData(_ executable: String, _ arguments: [String], input: FileHandle? = nil,
                            environment: [String: String]? = nil, directory: URL? = nil) throws -> (Int32, Data, Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let directory { process.currentDirectoryURL = directory }
        let output = Pipe(), error = Pipe()
        process.standardOutput = output
        process.standardError = error
        process.standardInput = input ?? FileHandle.nullDevice
        try process.run()
        // Both pipes drain at once: a full one would block the program, and
        // the wait with it.
        let errorData = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errorData.data = error.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        return (process.terminationStatus, outputData, errorData.data)
    }

    /// tart, wherever PATH finds it, or where Homebrew puts it: the tests
    /// run vm-launch with the test host's environment, whose PATH can be
    /// short.
    static func tart(_ arguments: [String]) throws -> Result {
        try collect(try tartPath(), arguments)
    }

    static func tartPath() throws -> String {
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let candidates = (path + ["/opt/homebrew/bin", "/usr/local/bin"]).map { $0 + "/tart" }
        guard let tart = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw RunInError("run-in vm needs tart, which isn't installed.", hints: ["brew install cirruslabs/cli/tart"])
        }
        return tart
    }

    /// Run a program in the foreground, its output going straight to ours,
    /// and return its exit status. ^C reaches it as it reaches us, as both
    /// are in the terminal's foreground group; run-in itself carries on so
    /// it can tidy up after it.
    static func runInForeground(_ arguments: [String], environment: [String: String]? = nil) throws -> Int32 {
        guard let program = arguments.first else { throw RunInError("Nothing to run.") }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGINT)
        sigaddset(&defaults, SIGTERM)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        // Nor blocked, should whatever started run-in have blocked them.
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        posix_spawnattr_setsigmask(&attributes, &unblocked)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let previousInt = signal(SIGINT, SIG_IGN)
        let previousTerm = signal(SIGTERM, SIG_IGN)
        defer {
            signal(SIGINT, previousInt)
            signal(SIGTERM, previousTerm)
        }
        let env = (environment ?? ProcessInfo.processInfo.environment).map { "\($0.key)=\($0.value)" }
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let spawned = posix_spawnp(&pid, program, nil, &attributes, &argv, &envp)
        guard spawned == 0 else { throw RunInError("Couldn't start \(program): \(String(cString: strerror(spawned))).") }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        // Exited: its code. Killed by a signal: 128 + the signal, as a shell says.
        let signalled = status & 0x7f
        return signalled == 0 ? (status >> 8) & 0xff : 128 + signalled
    }

    /// Run a program with its output, both streams, going to `log`, and
    /// return its exit status.
    static func runLogged(_ arguments: [String], log: URL, environment: [String: String]? = nil) throws -> Int32 {
        guard let program = arguments.first else { throw RunInError("Nothing to run.") }
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let file = try FileHandle(forWritingTo: log)
        defer { try? file.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = Array(arguments.dropFirst())
        if let environment { process.environment = environment }
        process.standardOutput = file
        process.standardError = file
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }

    /// `text` quoted for a POSIX shell.
    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A path quoted for a shell, leaving a leading `~/` for it to expand.
    static func quotePath(_ path: String) -> String {
        if path.hasPrefix("~/") { return "~/" + quote(String(path.dropFirst(2))) }
        return quote(path)
    }
}

/// Data a background read fills in before the group it's waited on through
/// says it's done.
private final class DataBox: @unchecked Sendable {
    var data = Data()
}
