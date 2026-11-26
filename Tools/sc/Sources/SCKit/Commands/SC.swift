import ArgumentParser

/// The root command. Nouns first, then verbs: the two things you build and
/// run (`app`, `wrapp`), then single-purpose commands.
public struct SC: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "sc",
        abstract: "Build, run, test and release Second Chance.",
        discussion: """
        Commands that need the app build it first (incrementally); --skip-app-build \
        uses the existing build instead. Over SSH, commands that open windows re-run \
        themselves in the logged-in user's GUI session. See docs/dev-cli.md.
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
            InGUISessionCommand.self,
            AttachCommand.self,
            LeaseCommand.self,
            SessionCommand.self,
            PuppetCommand.self,
            IconLabCommand.self,
        ]
    )

    public init() {}
}
