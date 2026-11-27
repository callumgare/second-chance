import ArgumentParser
import Foundation

/// Options every command takes.
struct GlobalOptions: ParsableArguments {
    @Option(help: ArgumentHelp(
        "How streamed tool output is shown: collapsed, full or raw.",
        discussion: "Default: collapsed in an interactive terminal, raw when output is piped or redirected."
    ))
    var logs: LogMode?

    @Option(name: .customLong("bundle"), help: ArgumentHelp(
        "A program bundle's folder to use beside Bundles/, such as a port's draft. Repeat it for more.",
        discussion: """
        The folder holding its manifest.yaml, named anything; its id is the manifest's, and it is used in place of \
        a shipped bundle with that id. A command that takes a program uses it when none is named \
        (docs/program-bundles.md#extra-bundles).
        """,
        valueName: "folder"
    ))
    var bundles: [String] = []

    @Flag(help: ArgumentHelp(
        "Open windows on this screen even though someone is using it (SC_HERE=1 does the same).",
        discussion: "Without it, a command that opens windows refuses when sc runs as the user at the Mac's console "
            + "and that console has had input in the last 5 minutes (docs/dev-cli.md#someone-using-the-screen)."
    ))
    var here = false
}

/// `--skip-app-build`, on every command that would otherwise build the app first.
struct AppBuildOptions: ParsableArguments {
    @Flag(help: "Use the app build already in DerivedData instead of building it first.")
    var skipAppBuild = false
}

/// `--wrapps-dir`, on every command that reads or writes wrapps.
struct WrappsDirOptions: ParsableArguments {
    @Option(help: ArgumentHelp("Where wrapps are kept. Default: built-apps/ in the repo.", valueName: "dir"))
    var wrappsDir: String?

    func resolve(_ repo: Repo) -> URL {
        guard let wrappsDir else { return repo.defaultWrappsDir }
        return URL(fileURLWithPath: (wrappsDir as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
}

/// What one run of sc is working with.
struct Session: Sendable {
    let repo: Repo
    let ui: UI
    let terminal: TerminalEnvironment
    let mode: LogMode
    /// `--here`: open windows on this screen even when someone is using it (`ConsoleState`).
    var here = false

    /// The session the running command started, for the entry point's error reporting.
    nonisolated(unsafe) static var active: Session?

    static func start(_ global: GlobalOptions) throws -> Session {
        let terminal = TerminalEnvironment.detect()
        let mode = global.logs ?? terminal.defaultLogMode
        let repo = try Repo.locate()
        try ExtraBundleOptions.use(global.bundles, repo: repo)
        let session = Session(
            repo: repo,
            ui: UI(environment: terminal, mode: mode, logsDir: repo.scLogs),
            terminal: terminal,
            mode: mode,
            here: global.here
        )
        active = session
        return session
    }
}
