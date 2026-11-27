import ArgumentParser

/// The root command. Nouns first, then verbs: the two things you build and
/// run (`app`, `wrapp`), then single-purpose commands.
public struct SC: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "sc",
        abstract: "Build, run, test and release Second Chance.",
        discussion: """
        Commands that need the app build it first (incrementally); --skip-app-build \
        uses the existing build instead. sc runs where it's started: commands that open \
        windows need a GUI session, and refuse on a screen someone is using unless given \
        --here. See docs/dev-cli.md.
        """,
        subcommands: [
            AppCommand.self,
            WrappCommand.self,
            WineSessionsCommand.self,
            SteamCommand.self,
            BundleCommand.self,
            ModuleCommand.self,
            StoreCommand.self,
            InstallersCommand.self,
            EngineCommand.self,
            GenerateCommand.self,
            ScreenshotCommand.self,
            TestCommand.self,
            LintCommand.self,
            ReleaseCommand.self,
            SetupCommand.self,
            WorktreeCommand.self,
            CleanCommand.self,
            RuntimeCommand.self,
            PuppetCommand.self,
            IconLabCommand.self,
        ]
    )

    public init() {}
}
