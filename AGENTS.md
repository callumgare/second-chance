# AGENTS.md

Guidance for AI coding agents working on the Second Chance codebase.

## What This Is

Second Chance is a native macOS app (Swift/SwiftUI) that wraps pre-Unity Nancy Drew PC games to run on modern Macs via [Wine](https://www.winehq.org/) and [ScummVM](https://www.scummvm.org/). The user points the app at a game installer (CD, Her Interactive download, or Steam) and it produces a standalone `.app` bundle containing the Wine/ScummVM engine plus the installed game.

**Where it's going: any old program, not only Nancy Drew, and not only
games.** Second Chance is becoming a way to run any program that no longer
runs on a Mac, mostly older ones (Windows, DOS and classic Mac OS
programs), as a wrapp. Games may stay the main kind, but they aren't the
only one, so code, names, docs and text people see avoid game-specific
words where a general one will do: "program" or "app" rather than "game",
"engine" rather than "game engine", "saves" or "app data" rather than "game
saves". Nancy Drew's own module, bundles and code keep their words. The
exception is `README.md` and the other docs written for the people who use
it, which still
present Second Chance as being for the Nancy Drew games while the
transition is under way: leave their framing alone until it's decided to
change it.

Read `README.md` (what the app does, for the people who use it) and
`CONTRIBUTING.md` (how it fits together and how to work on it, for people)
before making non-trivial changes.

## Build, Run, Test

All commands run from the repo root through `./sc`, the developer CLI (a Swift
package in `Tools/sc/` — [docs/dev-cli.md](docs/dev-cli.md)). The project uses
**fish shell** on macOS.

```bash
./sc app build                     # Build Second Chance.app
./sc app run                       # Build (incrementally) and launch it
./sc wrapp build <game-slug>       # Build a game's wrapp headlessly
./sc wrapp run <game-slug>         # Launch it (building it first if needed)
./sc clean layers                  # Clear the layer cache (the cached Wine prefix)

./sc test unit                     # Unit tests (~6s) — fast feedback loop
./sc test unit DocsTableTests      # Only the suites named (or Suite/test())
./sc lint                          # SwiftLint (strict), markdownlint and the Wrappfile format check, as CI runs them
./sc test integration <game-slug>  # Integration test for one game
./sc test integration <game-slug> --tier play  # ...and its play test, from saved games
./sc test scenario <game-slug> --test play     # One test on the wrapp already built, no suite
./sc test integration              # All games (hours, needs real installers)

./sc release                       # Version, changelog, notes and a Release build
./sc release --dry-run             # Show what a release would contain
./sc release --build-only          # Build the next version; commit, tag and change nothing
./sc release --pre beta            # A pre-release (2.1.0-beta.1), not offered to installed copies
```

Commands that need the app build it first; `--skip-app-build` reuses the build in
`DerivedData/`. Piped or redirected, `sc` prints the tools' raw output
(`--logs raw`); every step's full log is also kept in `DerivedData/sc-logs/`.

**Every build passes `ONLY_ACTIVE_ARCH=NO`**, so the app and the
WrappTemplate inside it are always universal, as the wrapps they make must be:
an active-arch-only build on Apple Silicon makes wrapps no Intel Mac can open.
The wrapp runs natively and only Wine runs under Rosetta
([docs/wrapp-build.md](docs/wrapp-build.md#before-any-build-rosetta) has why).
`sc` and CI both set the flag (`Tools/sc/Sources/SCKit/Support/Xcode.swift` is
sc's only xcodebuild call site), so neither needs a Rosetta wrapper. If you
invoke `xcodebuild` directly, pass it yourself. Do not reach for `arch -x86_64`
instead: the process architecture does not reliably decide what the build
system picks for the package products, which made it work on some machines and
fail on others.

**Never run `./sc test all`** (or an unfiltered `xcodebuild test`) by accident:
it runs the integration suite too, which with real disc images in the
installers store takes hours. A bare `./sc test` runs nothing: it shows its help and fails, so name
what to run — `./sc test unit`, or the game for an integration run,
`./sc test integration <game-slug>`.

Build output lands in `DerivedData/Build/Products/Debug/Second Chance.app`. Game
wrapps are built into `built-apps/`. See [docs/testing.md](docs/testing.md) for
the full test story.

A gitignored `.env` at the repo root (`.env.example` lists its keys) holds the
Sentry DSN, which a build phase writes into the app, the Sentry slugs
`sc release` uploads debug symbols to, `SECOND_CHANCE_HIDE_TEST_UI`, which
keeps the test host's windows hidden on a Mac someone is using
([docs/testing.md](docs/testing.md)), and the Big Fish test account
(`BIG_FISH_EMAIL`, `BIG_FISH_PASSWORD`) that `sc` signs headless Big Fish
builds and their integration suite in with
([docs/big-fish.md](docs/big-fish.md#testing)). It is per-Mac: no runtime copy carries
it (a copy gets what it needs in `.slot.env`). A clone without one builds fine and sends no failure reports
([docs/failure-reports.md](docs/failure-reports.md#the-dsn)).

## Documentation

`docs/` holds per-feature documentation. Read the one that covers what you are
touching — the rows say _when_ to read, not what is in them:

| Doc | Read it when |
| --- | --- |
| [docs/wrapp-build.md](docs/wrapp-build.md) | You are touching how a wrapp gets built — the builders, the shared helper, `WrappBuildInput`, the bus events, headless mode, or the template and what a wrapp holds (`WrappLayout`, `WrappSettings`, its drive letters) — or how a Wine program is run (`Packages/Modules/wine/`: `Wine`, `WineCommand`, the registry, server and winetricks), or the runner that carries out a plan (`PlanRunner`, its core instructions and mounts, Second Chance's side in `AppRunner` and `BuildEventTranslator`, the steps builders hand over through `ModuleSteps`) and the step events it publishes, or how a game is recognised (`WindowsExecutable`, `MSISummary`), or the layer cache (`LayerStore`, `LayerKey`) and the Wine prefix it keeps, or updating a wrapp from itself (`UpdateWrappBuilder`, `UpdatePlanner`, `WrappLock`), or the hidden download source (`DownloadWrappBuilder`, `Downloader`) |
| [docs/dev-cli.md](docs/dev-cli.md) | You are using or changing `./sc`, `./run-in` (running sc in a Screen Slots slot or on the person's own screen, `Tools/run-in/`) or `wrapp-builder` (`Packages/WrappBuilderCLI/`) — their commands, picturing the apps' screens for review or the README (`sc screenshot`, `UIStateCatalog`), `--logs` output modes, `--debug` values, why sc refuses to open windows over SSH or on a screen someone is using (`--here`), runtime copies (`sc runtime prepare`/`check`, `screen-slots.yaml`), running sc in a slot, sharded across slots or in a tart VM (`./run-in`, `run-in shards`, `run-in puppet`), driving a program by hand (`sc puppet`), recording a person's clicks and replaying them (`--debug record-input`, `sc puppet replay`), the progress stream it reads from the app, or worktrees (`sc worktree`, the post-checkout hook that links `.local` into a new one and clones its caches) |
| [docs/testing.md](docs/testing.md) | You are writing or running tests — the unit/integration split, the Rosetta requirement, which suites the unit run excludes, how WrappPuppeteer drives a game (and why it needs no permissions), how it clicks past each game's splash screens and how to record new ones, needles and scenarios (a bundle's `tests`), how the cursor and a fullscreen window's title bar affect what it captures, and its exit codes, launching games somewhere else (`--launcher`), in a tart VM with `./run-in vm`, and what a VM can't test, or reading a run's output |
| [docs/logging.md](docs/logging.md) | You are adding or changing log lines, reading a log to find why a build or launch failed, or touching `Packages/WrappKit/Sources/WrappLogging/` — levels, where each log lives, the env vars that control them, and how subprocess output is classified |
| [docs/releasing.md](docs/releasing.md) | You are cutting a release or changing `sc release` — what it writes, how `CHANGELOG.md` and the release notes are generated (Claude Code's rewrite for players, the pause to edit them) and why not to edit the changelog by hand, its rollback on failure, the commit, tag and publish prompt, and pre-releases (`--pre`), and the signing caveat |
| [docs/updates.md](docs/updates.md) | You are touching how the app updates itself — Sparkle, `AppUpdater`, `SecondChance/Info.plist`, the appcast `sc release` publishes, or the key updates are signed with — how it moves itself into Applications when macOS runs it translocated (`AppMover`), or a failed wrapp's suggestion to update Second Chance (`NewerRelease`) |
| [docs/program-bundles.md](docs/program-bundles.md) | You are adding or changing a game, or touching `Bundles/` — a program bundle's `manifest.yaml`, its JSON Schema, its `installed` signs and discs' layouts (`GameDetector.installedCopy`), how bundles are read (YAML 1.2) and checked (ajv in JavaScriptCore), `Packages/WrappBuilder/`, the generated table of games (`GameInfoProvider+Bundles.swift`), `sc bundle`, or using a bundle from outside `Bundles/` (`--bundle`, `ExtraBundles`) |
| [docs/wrappfile.md](docs/wrappfile.md) | You are writing or changing a bundle's `Wrappfile`, or touching how one is parsed, checked or formatted (`WrappfileParser`, `WrappfileChecker`, `WrappfileFormatter`), which files a build may read (`allow-paths`, `HostPaths`), the instructions a module declares, `EMIT` and the strings Second Chance reads (`emit-vocabulary.yaml`, `EmitVocabulary`), `WrappfileTodayTests`, or the VS Code highlighting (`Tools/vscode-wrappfile`) |
| [docs/modules.md](docs/modules.md) | You are touching `Modules/` — a module's `module.yaml` or its data, what it declares for a build (`build:`, `ModuleDeclarations`, `BuilderDeclarations`) (the wine module's prefix set-up, routine Wine errors), a module's executor and its package under `Packages/Modules/` (`ModuleExecutor`, `StepContext`, `WineExecutor`, `NancyDrewExecutor`, `ScummVMExecutor`), its releases and `sc module`, an engine's package and how it is prepared (`EnginePreparer`, the wine engine's `build-tools`, `sc engine prepare`), trying an engine build before it's published, or the Swift generated from modules' data (`sc generate`); or what the nancy-drew module holds: Her patches' list, the AutoIt scripts, the .ini settings, the clean-exit log, WrappPuppeteer's needles, the Rosetta fixes (`RosettaFixes`, the comdlg32 proxy that speeds up Waverly Academy's sound and snow) |
| [docs/module-programs.md](docs/module-programs.md) | You are writing or touching a program a module someone adds brings, the module protocol (`ModuleProtocol`, `RPCConnection`, `ModuleProgram.serve`, `ExternalExecutor`), where added modules live and how they're loaded (`AddedModules`, `ModuleLoader(root:added:)`), or `sc module import` |
| [docs/game-patches.md](docs/game-patches.md) | You are touching the official Her Interactive game patches — the manifest, which patches apply to which game and edition, how they are downloaded, or how they are applied during a wrapp build |
| [docs/steam.md](docs/steam.md) | You are touching anything Steam: `Packages/SecondChanceKit/Sources/SecondChanceKit/Steam/`, the shared sign-in and what it is made of, the one-wrapp-at-a-time lock, installing a game through Steam, Steam's file formats or logs, or the real-Steam smoke test |
| [docs/big-fish.md](docs/big-fish.md) | You are touching anything Big Fish Games: `Packages/SecondChanceKit/Sources/SecondChanceKit/BigFish/`, the build (`BigFishWrappBuilder`, its AutoIt scripts), driving the Game Manager, its SKUs, what a Big Fish game installs and how it launches (the launch clock that gives its game service's wait for the DRM, and the Game Manager's for its game service, more time, `Packages/Modules/big-fish/LaunchClock/`), or what lets Armadillo-wrapped programs run under Rosetta (the Wine our builds give, `rosetta-fs-addr32` and `rosetta-softice-probes`), or the Big Fish integration suites and their test account |
| [docs/her-download.md](docs/her-download.md) | You are touching the Her Download source — `HerDownloadWrappBuilder`, `CiderPackage`, unpacking an InstallShield launcher, the `her-download/` answer files, what a Windows or Mac download from Her Interactive contains, or how the game is told from one |
| [docs/wrapp-launch.md](docs/wrapp-launch.md) | You are touching what a wrapp does between being opened and the game's window appearing — its loading window's stages and when it says a launch is slow or may have failed, the signs of progress it watches, what starts behind the save warning, or the launch timings and load experiments behind those numbers; or what the wrapp's Dock icon does while the game runs, or its window while it quits; or Wine's desktop (`WineDesktop`) and ending a Wine session, how Wine behaves under load, a launch's diagnostics bundles, or scripting a launch past the save warning |
| [docs/wine.md](docs/wine.md) | You are moving a program, a module or the Nancy Drew games to another Wine version, adding one to the wine module, or chasing a fault that might be Wine's — which Wine each program runs on, how to move one, and the window host that shows a program's windows as the wrapp's own (`WineHost`, `WineHostService`, `WineHostWire`, `WineHostPuppet`), or running a 16-bit Windows program (otvdm inside Wine), or the faults met in Wine with the versions each affects and is fixed in (the WMI deadlock in Big Fish's trials, Big Fish's crashes on Wine 11, Iji on Wine 11) |
| [docs/wine-in-process-helpers.md](docs/wine-in-process-helpers.md) | You are touching what runs inside the game's Wine process — native fullscreen or the cnc-ddraw cursor lock in `Packages/Modules/wine/InProcessHelpers/`, how they are loaded and armed, or cnc-ddraw's `ddraw.ini` settings — or a game's first click seems to do nothing, or a wrapp says a game "quit unexpectedly", or the input recorder |
| [docs/failure-reports.md](docs/failure-reports.md) | You are touching failure or crash reporting — `Packages/SecondChanceKit/Sources/SecondChanceReporting/`, Sentry and its set-up, the report-level setting, what a basic or detailed report contains and how it is redacted, the error screens' report callout, adding a failure that should be reported, the description of an unrecognised disc a person can send (`ProgramSample`, `ProgramSampleReport`), or the success reports that count builds and launches |
| [docs/program-images.md](docs/program-images.md) | You are touching how images are found in a program, its installer, disc or wrapp — `ProgramImages` (`Packages/WrappKit/Sources/ProgramImages/`), `icon-extract` and its JSON lines (`records.jsonl`, the events), its handlers, filter table, ranking, or the sandboxed outside tools it runs — or the readers it added: PE/NE resources, icon groups, `.lnk`, `autorun.inf` and MSI streams in `WindowsFormats`, and `ClassicMacFormats` (resource forks, MacBinary, BinHex, AppleSingle, HFS volumes) |
| [docs/icon-lab.md](docs/icon-lab.md) | You are touching Icon Lab — Debug ▸ Icon Lab…, `Packages/IconLab` (`IconLabKit`, `IconLabAPI`), its page or dev server in `Tools/icon-lab/` (`sc icon-lab serve`, `build`, `WebBuildTests`), the window's scheme handler and events bridge (`SecondChance/IconLab/`), where its data, keys and models are, or trying a design on a built app and saving designs to a bundle |
| [docs/plans-for-consideration/](docs/plans-for-consideration/) | You are about to build something a program needs and want to know whether it was already thought through. Designs worked out but deliberately not built yet — never cite one as current behaviour |
| [docs/historical-plans/](docs/historical-plans/) | You want the reasoning behind a past design decision. Frozen records of what was intended at a moment — never cite one as current behaviour |
| [docs/historical-plans/2026-12-26-parallel-integration-reliability.md](docs/historical-plans/2026-12-26-parallel-integration-reliability.md) | You want to know why full integration runs across slots failed and how each failure was explained (Rosetta stopping every thread, the pipe store, Big Fish's 60 s limit, macOS clearing a full disk), why nothing is retried for the tests' sake, why the wrapp runs natively, or what is still unexplained |
| [docs/historical-plans/2026-12-06-porting-skill-improvements.md](docs/historical-plans/2026-12-06-porting-skill-improvements.md) | You want to know why the port-program skill has evals and what they showed, why its SKILL.md is short with the policy in reference files, where `wine-digest.py`, the attempt comparison, engine families and source ports came from (a review of Cellar, an agent that configures Wine for old games), or why every wrapp logs message boxes' text |
| [docs/historical-plans/2026-12-01-wine-changes-into-our-builds.md](docs/historical-plans/2026-12-01-wine-changes-into-our-builds.md) | You want to know why Second Chance's fixes to Wine moved into our own Wine builds and how each was sorted (a fix for anyone, an option, or ours), why a helper stands down by what its Wine `has:`, why every program moved to one Wine at once and the helpers and patches older Wines needed went, or what was left undone (per-program arming through the driver, the upstream list) |
| [docs/historical-plans/2026-11-29-hosted-windows-and-pointer-rounds-1-and-2.md](docs/historical-plans/2026-11-29-hosted-windows-and-pointer-rounds-1-and-2.md) | You want to know why a hosted game's pointer isn't held while a Space's menu bar shows or at the screen's top and bottom rows, why a drawing tablet's moves aren't warped and reach Wine as where the pointer is, why the game's warps are carried out only while the pointer is held, why a resize asks the program its size through a mailbox, why an untitled window is held while it's placed, or why the pointer checks measure frames at 60 fps and work at any display size |
| [docs/historical-plans/2026-11-27-sc-on-screen-slots.md](docs/historical-plans/2026-11-27-sc-on-screen-slots.md) | You want to know why `./sc` runs only where it's started and a separate tool, `./run-in`, runs it in a Screen Slots slot, on the person's own screen or in a tart VM; why test sessions, the screen lease and `--on` went; why a runtime copy is staged by sc but sent by Screen Slots; why games launch in a VM through a launcher command; or how sharded runs take slots by each Mac's free performance cores |
| [docs/historical-plans/2026-11-26-hosted-windows-fullscreen-and-cursor.md](docs/historical-plans/2026-11-26-hosted-windows-fullscreen-and-cursor.md) | You want to know why a hosted game's pointer is held only at the picture's sides in fullscreen and freed over the menu bar, title bar and bars, why cnc-ddraw's window is held until the game draws and closes in its Space when the game quits, why the close button asks before quitting and Iji's presses Command+F4 held, or what the end-to-end pointer checks can't see from a Screen Slots slot |
| [docs/historical-plans/2026-11-11-installed-copies-from-bundles.md](docs/historical-plans/2026-11-11-installed-copies-from-bundles.md) | You want to know why a folder holding a program already installed is turned down by its bundle's `installed` signs rather than by every game's program name, why every bundle states them, why the ScummVM games accept an installed copy, or why discs' layouts are kept in the bundles |
| [docs/historical-plans/2026-11-08-icon-lab-in-second-chance.md](docs/historical-plans/2026-11-08-icon-lab-in-second-chance.md) | You want to know why Icon Lab is a web page in a window with no server on a port, why its API is free of any web server and has two hosts, why its page is built into the package and checked in, or how its data, keys and Second Chance's programs reach it |
| [docs/historical-plans/2026-11-07-ingenious-port.md](docs/historical-plans/2026-11-07-ingenious-port.md) | You want to know why classic Mac programs run as they do — Basilisk II and System 7.5.3 fetched on the Mac, the ROM the person gives (a Debug build downloads one), the Mac's startup disk as the person's store, why a build drives the Mac from inside Basilisk II by a key script that waits on text, why a restart is told by the disk, or why the window isn't pictured continually |
| [docs/historical-plans/2026-11-06-puppet-toolkit.md](docs/historical-plans/2026-11-06-puppet-toolkit.md) | You want to know why `sc puppet` drives a program as it does — rich replies over pictures, Peekaboo for Mac windows and the in-process helper for games — why test sessions (several GUI logins on one Mac, kept drawing by a keep-alive) replaced rationing one screen, how integration runs shard across Macs, or how many game launches a Mac took at once before Wine slowed |
| [docs/historical-plans/2026-11-05-builders-into-modules.md](docs/historical-plans/2026-11-05-builders-into-modules.md) | You want to know why every source builds through one runner, why stages are trees, why each instruction is its module's executor's and a module someone adds can bring a program, how layers are keyed at every expensive step, why stores replaced volumes and caches, what signals are, or how an update is built from the old app's tree |
| [docs/historical-plans/2026-11-04-program-bundle-improvements.md](docs/historical-plans/2026-11-04-program-bundle-improvements.md) | You want to know why a Wrappfile says what its program needs — modules adding path types and options to core instructions, `LAUNCH`, `VOLUME` and `ICON`, values read through namespaces, module stages and functions as Wrappfiles (the wine prefix, Steam's client, Big Fish's Game Manager), every step a builder reads carried out or checked — or why variants, `drm` and `prefix.yaml` went |
| [docs/historical-plans/2026-11-03-engines-on-demand.md](docs/historical-plans/2026-11-03-engines-on-demand.md) | You want to know why Wine, ScummVM and DOSBox are fetched from their makers and prepared on the Mac that builds rather than shipped in Second Chance, why a prepared engine is hashed before it's signed, how `install_name_tool` was avoided, or why nothing is downloaded in the background |
| [docs/historical-plans/2026-11-03-generic-programs.md](docs/historical-plans/2026-11-03-generic-programs.md) | You want to know why each game is a program bundle built by a Wrappfile from modules, why builds cache layers, how a wrapp updates from itself, or what was weighed from other projects (Docker, Lutris, Bottles, Wineskin…) along the way |
| [docs/historical-plans/2026-11-02-wine-hangs-under-load.md](docs/historical-plans/2026-11-02-wine-hangs-under-load.md) | You want to know why a game launched on a maxed-out Mac hung for good — `wineserver -k9`'s leftovers, App Nap, Wine's 5 s for Cocoa to start — and how it was tested: load that computes, kept on throughout, nine games at once |
| [docs/historical-plans/2026-11-01-shared-wrapp-contract.md](docs/historical-plans/2026-11-01-shared-wrapp-contract.md) | You want to know why the game database is a package of its own, why a wrapp's settings, layout, drives, processes and Steam waits are shared types, and what the review behind them chose to leave alone |
| [docs/historical-plans/2026-11-01-concurrent-integration-builds.md](docs/historical-plans/2026-11-01-concurrent-integration-builds.md) | You want to know why the integration tests build games side by side but launch them one at a time, how each build keeps its own events and log, how many build at once by default and the sweep that chose it |
| [docs/historical-plans/2026-11-01-shared-package.md](docs/historical-plans/2026-11-01-shared-package.md) | You want to know why the shared code is a local Swift package split into `SecondChanceKit` and `SecondChanceReporting`, how the core learns that Sentry handles crashes without importing it, or why the package needs the Swift settings it has |
| [docs/historical-plans/2026-10-31-wine-library.md](docs/historical-plans/2026-10-31-wine-library.md) | You want to know why every Wine program starts through one launcher with `wine.registry`, `wine.server` and `Winetricks` beside it, why ExifTool gave way to native readers of Windows programs and MSIs, or why Wine's environment leaves out inherited `DYLD_*` variables |
| [docs/historical-plans/2026-10-26-polish-notes.md](docs/historical-plans/2026-10-26-polish-notes.md) | You want to know why the build moved its blocking work off the main thread and how the stalls were found, why a game that isn't recognised is asked about, or why the Developer menu is a setting |
| [docs/historical-plans/2026-10-26-sentry-exception-ports.md](docs/historical-plans/2026-10-26-sentry-exception-ports.md) | You want to know why a silent install hung only in Release builds, how it was tracked down to Wine inheriting Sentry's exception port, and why Wine is started with the ports cleared rather than Sentry's Mach handler turned off; and how a stalled install is noticed and what counts as progress |
| [docs/historical-plans/2026-10-22-success-reports.md](docs/historical-plans/2026-10-22-success-reports.md) | You want to know why success reports are Sentry metrics rather than an analytics service, why they are asked about after the first successful build, and why nothing before that answer is counted |
| [docs/historical-plans/2026-10-22-launch-timing.md](docs/historical-plans/2026-10-22-launch-timing.md) | You want to know why the loading window says a launch may have failed when it does — how launches were timed under load, why a slow launch is told from a stuck one by its signs of progress, and what the first experiments got wrong |
| [docs/historical-plans/2026-10-22-her-store-downloads.md](docs/historical-plans/2026-10-22-her-store-downloads.md) | You want to know why Her downloads work as they do — what the Windows and Mac downloads turned out to contain, why a download needs its own answer file, and why some of a Cider app's DLLs are kept |
| [docs/historical-plans/2026-10-21-failure-reporting.md](docs/historical-plans/2026-10-21-failure-reporting.md) | You want to know why failure reports work as they do — the levels the person picks between, why a basic report carries no message text, why Sentry is static in wrapps, and how a crash from the previous run is held back and asked about |
| [docs/historical-plans/2026-10-20-wrapppuppeteer-in-process-control.md](docs/historical-plans/2026-10-20-wrapppuppeteer-in-process-control.md) | You want to know why WrappPuppeteer needs no permissions — what the prototypes showed a process can do to its own windows, why captures stalled on a long-running test Mac (systemstatusd), and what each phase found |
| [docs/historical-plans/2026-10-20-steam-support.md](docs/historical-plans/2026-10-20-steam-support.md) | You want to know why Steam works as it does — what a Steam sign-in turned out to be made of, why each wrapp has its own Steam but shares one sign-in, and which plan decisions testing overturned |
| [docs/historical-plans/2026-10-16-logging-overhaul.md](docs/historical-plans/2026-10-16-logging-overhaul.md) | You want to know why the logs are structured as they are — how the failures that hid their causes were found, what was wrong, and which changes were chosen |
| [docs/historical-plans/2026-10-16-install-completion-check.md](docs/historical-plans/2026-10-16-install-completion-check.md) | You want to know why a build asks each installer whether it finished rather than measuring the install, and what each installer family leaves behind when it is killed partway |
| [docs/historical-plans/2026-10-16-dev-cli.md](docs/historical-plans/2026-10-16-dev-cli.md) | You want to know why the build/run/test/release shell scripts became one Swift CLI, how its API was designed, and which libraries were weighed for it |
| [docs/historical-plans/2026-09-03-wrapp-build-architecture-refactor.md](docs/historical-plans/2026-09-03-wrapp-build-architecture-refactor.md) | You want to know why the wrapp build is split into per-source builders over a shared helper, and what the `InstallationService` / `GameInstaller` / `WrapperBuilder` arrangement it replaced got wrong |

Adding a doc means adding its row here, and this table is the only place the
list lives. A test asserts the two match, so a doc without a row fails rather
than going unnoticed. The check is recursive, and a row naming a directory
covers every doc beneath it — with one exception: each historical plan gets its
own row as well, so a frozen plan stays findable from this table rather than
only by browsing the directory.

## Keeping the docs current

Documentation is part of a change, not a follow-up to it.

- A change that makes a statement in `docs/` wrong is not finished until that
  statement is fixed.
- A change that adds a concept someone would need explained — a new dialect, a
  new attribute namespace, a new output style — gets it documented in the
  relevant doc, not only in code comments.
- A new doc gets a row in the table above.
- `AGENTS.md` itself changes when a repo-wide convention or invariant does: a
  new lint rule, a new mocking boundary, a new directory with rules of its own.
- When finished implementing them plans should be added to `docs/historical-plans/`
- The filename for historical plans leads with the date of implementation, in
  the form `YYYY-MM-DD-`, so the directory sorts chronologically —
  `2026-09-03-wrapp-build-architecture-refactor.md`. `DocsTableTests`
  enforces this, including that the date is a real one.
- Frozen plans under `docs/historical-plans/` are exempt from all of the above.
  They are not updated as the code moves on. If one has to be edited because it
  is actively misleading someone, mark the edit inline as post-implementation,
  dated, with who changed it and why — never a silent rewrite.
- Plans under `docs/plans-for-consideration/` are designs worked out but put
  off until something needs them. Each says what would prompt building it and
  what it builds on. Like frozen plans they aren't kept current as the code
  moves on: whoever takes one up checks it against the code first, and once
  it's built it moves to `docs/historical-plans/` as any finished plan does.
- In any files that are commited (unlike files such as this in the .local dir) you should never refer to details specific
to the current user's setup such as file paths outside the source code repo or remote machines they may connect to for testing.
- What's learnt about one program (what its settings do, how it behaves
  when something changes under it, what was tried) goes in its bundle's
  `notes/` (`Bundles/<namespace>/<program>/notes/`), so everything about it
  is in one place; what a module's programs share, in the module's `notes/`
  (`Modules/<name>/notes/`). No build reads either: a module's isn't part
  of its release, and neither is in the app. What's true of an engine, a
  framework or Windows whichever program meets it goes in `docs/`, linking
  to the notes that found it.

Reach for a doc when the material is one feature deep; reach for `AGENTS.md`
when it applies across the repo. Link between them rather than repeating.

**The porting skill is in the repo**: `.claude/skills/port-program/` (making a
program run as a wrapp: its procedure, references and scripts), with its
subagents in `.claude/agents/porting-*.md`. It follows the rule above for
committed files: this setup's Macs and accounts are named in `.local/AGENTS.md`,
not in it. A port's workspace stays in `.local/porting/`. The rest of `.claude`
(Claude Code's worktrees, settings) is ignored.

## Tech Stack

- **Swift 6** language mode for every target, the tests and the packages.
  **SwiftUI**, deployment target **macOS 15.0** (some targets 15.6)
- Xcode project (`SecondChance.xcodeproj`), with the shared code in local Swift packages (`Packages/`)
- Uses Swift Testing framework (`@Test`, `#expect`) — not XCTest
- Unsandboxed app (required for Wine); entitlements enable dyld env vars, unsigned executable memory, and disable library validation

## Architecture

A **wrapp** is the `.app` this tool produces: one game, plus the engine to run
it. Building one is a _wrapp build_; the thing it is built from is a _source_
(disk, Her download, Steam).

```text
Views (SwiftUI)  →  WrappBuildViewModel (@MainActor)  ←  CLIBuilder (headless)
                                         │
                                 WrappBuildStrategy
                                         │
   Disk · HerDownload · Steam · BigFish · Download builders (UpdateWrappBuilder via Disk)
     identify the game, choose the edition, give the plan its inputs
                                         ↓
     BuildPlanner (the bundle's Wrappfile + modules) → BuildPlan
                                         ↓
     PlanRunner (Packages/WrappBuilder): stage trees, layers, stores, signals,
       each step by its module's executor (WineExecutor, InstallerExecutor, …)
                                         ↓
     WrappAssembler (template laid in) → WrappBuildHelper.completeBuild
                                         ↓
                  Models (GameInfo, WrappBuildState, WrappSource, AppEvent, …)
```

Progress and results flow the other way, as typed events on the build's bus
— `EventBus.app`, unless a test gave the ViewModel one of its own.

[docs/wrapp-build.md](docs/wrapp-build.md) walks the whole flow
step by step, including the resource-ownership rules and both injection seams.

### Shared code is a local package

Code more than one app uses lives in `Packages/`, in local Swift packages
the Xcode project depends on. `Packages/SecondChanceKit/` has two modules:

- **`SecondChanceKit`** (`Packages/SecondChanceKit/Sources/SecondChanceKit/`):
  Steam, the loading and log windows, crash markers and the rest of Second
  Chance's own, and it re-exports `WrappKit`'s modules (next paragraph), so
  an app imports `SecondChanceKit` alone. Second Chance, WrappTemplate and
  WrappPuppeteer all link it.
- **`SecondChanceReporting`** (`Packages/SecondChanceKit/Sources/SecondChanceReporting/`):
  failure and success reports, and the only code that imports Sentry.
  Second Chance and WrappTemplate link it; WrappPuppeteer doesn't.

`Packages/WrappKit/` holds what any program that builds or runs wrapps
needs, with nothing of Second Chance's own, one module each: `WrappLogging`
(the swift-log handlers, `LogStore`, `LogContext`, `RunContext`),
`ProcessKit` (`Blocking`, `ProcessList`, `ChildProcess`, `SystemLoad`,
running and logging subprocesses), `WindowsFormats` (`WindowsExecutable`,
`MSISummary`, `CopyProtection`, `GameGraphicsAPI`, `TextFile`),
`WrappFormat` (`WrappLayout`, `WrappSettings`, `WrappSource`),
`WrappModules` (`Composition`, path types), `KeyNotation` (`KeySequence`,
the key notation quit keys, `sc puppet` and scenarios share), `ProgramSample` (a description of a disc or download nothing recognises, to send: [docs/failure-reports.md](docs/failure-reports.md#samples-of-unrecognised-discs)) and `WrappModuleKit` (what a
module's executor is written against: `ModuleExecutor`, `StepContext`,
`BuildEvent`, `PlannedStep`, which `WrappBuilder` re-exports). It depends
only on swift-log and `GameCatalog`, so the
builder (`Packages/WrappBuilder/`, [docs/program-bundles.md](docs/program-bundles.md)),
and its command-line tool, `wrapp-builder` (`Packages/WrappBuilderCLI/`,
[docs/dev-cli.md](docs/dev-cli.md#wrapp-builder)), can use it without fetching
Sentry, as anything depending on the `SecondChanceKit` package does. Code
that names Second Chance, shows a window or knows Nancy Drew stays in
`SecondChanceKit`.

A module's Swift is a package of its own, `Packages/Modules/<name>/`, apart
from its data in `Modules/<name>/` so editing Swift doesn't change the
module's release: its **executor**, which carries out its instructions in a
build, and its **kit**, what other processes use of it. The wine module's
(`WineModule`) has `WineKit`, the Wine library, which `SecondChanceKit`
depends on and re-exports, and `WineExecutor`, with winetricks, the
in-process helpers' source and their build script, and `WineHostWire` and
`WineHost`, the window host that shows a program's windows as the wrapp's
own ([docs/wine.md](docs/wine.md#a-programs-windows-in-the-wrapps-own)); the nancy-drew module's
has `NancyDrewExecutor`, the scummvm module's `ScummVMExecutor` and
`ScummVMKit`, the dosbox and big-fish modules' `DOSBoxKit` and
`BigFishKit`, and the basilisk module's `BasiliskExecutor` and `BasiliskKit`
(which `SecondChanceKit` re-exports too, for the wrapp's window that shows the Mac). Each kit answers where its module's path types' paths are
(`ModulePaths`, [docs/wrappfile.md](docs/wrappfile.md#path-types)), which
`SecondChanceKit` gathers as `PathPlaces.shipped`. An executor needs nothing of Second Chance's: it
is written against `WrappKit`'s `WrappModuleKit` ([docs/modules.md](docs/modules.md#executors)).

`Packages/GameCatalog/` is a package of its own: `GameInfo`, the engine and
`GameInfoProvider`, with nothing but Foundation. Every app links it, and
`SecondChanceKit` depends on it, as does `sc` (`Tools/sc`), which a package
needing swift-log and Sentry would have made fetch both.

`Packages/IconLab/` is Icon Lab, the Debug menu's tool for designing the
icons bundles ship ([docs/icon-lab.md](docs/icon-lab.md)): its engine
(`IconLabKit`) and its API (`IconLabAPI`). Only the Second Chance app links
it, never the builder or WrappTemplate. Its page's source and dev server are
in `Tools/icon-lab/`, a package of its own so Hummingbird never reaches the
app.

The rules that keep it working:

- **`public` is the boundary.** A declaration an app (or the reporting
  module) uses must be `public`; everything else stays `internal`. Make a
  declaration public when the compiler asks, not ahead of time. A `public`
  function's default argument values must be public too. Tests reach the
  rest with `@testable import SecondChanceKit`, and `@testable import` of
  the package module that declares it (`ProcessKit`, `WineKit`, …).
- **`SecondChanceKit` never depends on reporting.** When it needs to know
  something only reporting knows, reporting tells it (as
  `FailureReporter.start` sets `CrashMarker.sentryHandlesCrashes`).
- **Each `Package.swift` mirrors the app targets' Swift settings** —
  Swift 6, `MainActor` default isolation, approachable concurrency,
  `MemberImportVisibility`. Change a target's Swift settings and the
  packages' together, or the same code means different things in each.
- **A new file is picked up by being in the folder**; nothing to tick in
  Xcode. A file in an app's folder can't be used by the package.
- **Products stay static.** Don't mark a library `.dynamic`: engines are
  installed into a wrapp's `Contents/Frameworks` beside the launcher's
  files, and a launcher framework there could collide with one
  (`check-static-linking.sh` checks).

### The builder stands on its own

Building wrapps from Wrappfiles is meant to be split out of Second Chance
one day, so other programs can build and run wrapps with it. That covers
the builder (`Packages/WrappBuilder/`), its command-line tool
(`Packages/WrappBuilderCLI/`), what both are written against
(`Packages/WrappKit/`), and the modules (their data in `Modules/`, their
Swift in `Packages/Modules/`). Keep them independent of Second Chance now,
so the split is a move rather than a rewrite:

- **Nothing in them depends on Second Chance.** They don't import
  `SecondChanceKit`, `SecondChanceReporting` or an app's code, and they
  don't read its settings. Where they keep things (layers, engines,
  downloads, stores) is the host's to choose. Today's defaults name Second
  Chance's folders: don't add more, and take a location as a parameter
  where you touch one.
- **Second Chance watches and steers them through generic means**: hooks,
  functions it calls, the events a build publishes (`BuildEvent`), and
  options. Add one when another program using the builder could use it
  too, such as an inventory of a cache, a progress event or a lock's
  state. Something only Second Chance could want (its screens, the words
  people read, its reports) goes in Second Chance, built on the generic
  one.
- **The words people read are the app's.** The builder's text is for logs and
  its command line. Second Chance turns ids and events into what a person
  reads.

### Key abstractions

- **`WrappBuildStrategy`** (`Builders/WrappBuildStrategy.swift`): one method,
  `build(input:) async throws -> URL`. **Adding a source means adding a builder
  that conforms to this**, not adding a branch to an existing one. The ViewModel
  dispatches through the protocol, and a headless run (`CLIBuilder`) builds
  through the ViewModel too, so a new source needs no changes at either. A
  builder only works out what to build (the game, the edition, the inputs);
  the plan is carried out by **`PlanRunner`**, and what a step does is its
  module's executor's ([docs/wrapp-build.md](docs/wrapp-build.md#the-runner)),
  so a new kind of step is a module's instruction, not a builder's code.
- **A builder owns its flow and its resources.** Whatever it creates — mounted
  ISOs, the temp wrapp — it tears down on the success _and_ error paths.
  `WrappBuildHelper` supplies cleanup _primitives_ (`removeTempWrapp`); it never
  decides when to call them. The helper never calls a builder: one direction only.
- **Source-specific work stays out of the helper.** Disk layout and CD-ROM
  mounting live in `DiskWrappBuilder` because no other source uses them.
- **`WrappBuildHelper`** (`Builders/WrappBuildHelper.swift`): the
  source-independent operations every builder shares — the template and
  engines the runner is given, engine cleanup, `Info.plist`/`AppSettings.plist`
  configuration, and the sign/save/launch tail.
- **`WrappBuildInput`** (`Services/WrappBuildInput.swift`): all I/O for a build
  in one type, resolved env-var-first — when the env var is set it replaces the
  `NSOpenPanel` that would otherwise prompt. This is what lets the same code
  path serve the GUI and headless runs.
- **`EventBus.app` / `AppEvent`** (`Models/AppEvent.swift`): the build publishes
  `WrappBuildEvent`s; the UI renders them and the integration tests assert on
  them. **The events are the contract** — when moving orchestration code, every
  `bus.publish` moves with it, or the flow silently stops reporting. Publish to
  the bus the build was given, never `EventBus.app` itself: the integration
  tests run builds side by side, each on its own bus (`BuildBusTests` checks).
- **Detect the game once.** `DiskWrappBuilder` runs `GameDetector` and threads
  `GameInfo` through; nothing downstream re-detects.
- **Services are singletons** (`XxxManager.shared`) but the build path takes them
  by constructor injection with `.shared` defaults. Keep that pattern for new
  services: injectable for tests, convenient in production.
- **`GameInfoProvider`** (`GameCatalog`): static database of all 30+ Nancy
  Drew games with metadata (engine, disk count, exe paths, Steam DRM),
  generated from the program bundles in `Bundles/`. A game is added or
  changed in its bundle, then `sc generate` regenerates the table;
  never edit `GameInfoProvider+Bundles.swift` by hand
  ([docs/program-bundles.md](docs/program-bundles.md)).
- **`PlanRunner`** (`Packages/WrappBuilder/Sources/WrappBuilder/Runner/`):
  carries out a plan, each module's step through its module's executor and
  the core's itself, each stage in a tree of its own, keyed and kept as
  layers at expensive steps, with stores mounted where steps say, so any
  plan that checks can be built by any source. Every source builds through
  it, updates too, from the old app's tree
  ([docs/wrapp-build.md](docs/wrapp-build.md#the-runner)).
- **`Composition`** (`WrappModules`, in `Packages/WrappKit`): the modules a
  wrapp runs — the one that starts the game (`launcher`: `wine`, `scummvm`,
  `dosbox`, `basilisk`, `steam` or `big-fish`; nil when the core starts a program the app
  carries) and the services started before it — read from a wrapp's
  settings or a game's `GameInfo.GameEngine`, which it replaces as the
  question every process asks: `composition.has(.wine)`, `launcher ==
  .steam`, never the engine's raw values. Each module does its own part in
  each process — `RuntimeModule`s in the wrapp (`WrappTemplate/Modules/`),
  `TestModule`s in WrappPuppeteer (`WrappPuppeteer/Modules/`),
  in the build, its `module.yaml`'s `build:` declarations
  ([docs/modules.md](docs/modules.md#what-a-module-declares)), its executor
  (`Packages/Modules/<name>/`) and a `BuildModule` that prepares its engine
  (`Packages/WrappBuilder`) — so the launch code
  asks the module that would know rather than branching on an engine.
  Reports and the build's events still carry today's engine name as
  `engine` (`Composition.engineTag`), so dashboards and recorded event
  streams read as before ([docs/wrapp-launch.md](docs/wrapp-launch.md#modules)).

### Wrapp build state machine

`WrappBuildState` (`Models/WrappBuildState.swift`) drives the UI and progress
reporting: `idle → detectingGame → settingUpWrapp → copyingInstaller →
installingGame → configuringWrapp → savingApp → completed` (or `error`). Each
in-flight state carries optional `substep` and `elapsedSeconds`; the ViewModel
hides both for the first 5 s so fast steps don't flash.

States reach the UI as `.progress(WrappBuildState)` events on the bus, not by
direct assignment.

## Code Conventions

- **Async/await** throughout — services use `async throws` methods. Run UI updates on `@MainActor`.
- **Blocking work goes off the main thread.** The app target's default actor
  isolation is `MainActor`, so the whole build runs there, and a subprocess
  waited for with `waitUntilExit()`, or a big copy, removal or walk over
  files, freezes the window until it's done. Run a program with
  `Process.output(of:_:)` and other blocking work in `Blocking.run`
  (`Packages/WrappKit/Sources/ProcessKit/Blocking.swift`); what such a closure calls must be `nonisolated`.
  Code on a plain thread — a GCD queue, a `Thread`, a signal handler — calls
  async code through `Blocking.wait`, never from inside an async function. Wine still starts through `runWithoutCrashHandler()`.
- **A build always says what it's doing.** Choosing a source and clicking
  Continue goes straight to the progress screen: a builder publishes its
  first `.progress` state before any work that can take time, and a step
  that can run for minutes has a substep, from an `EMIT`, the builder or
  `BuildEventTranslator.substepByInstruction`
  ([docs/wrapp-build.md](docs/wrapp-build.md#the-runner)). A screen left
  unchanged reads as frozen even when nothing blocks.
- **Main-actor code that runs off the main thread crashes.** Swift 6 checks
  at run time, closures included, and stops the process with SIGILL
  (`dispatch_assert_queue`) — a crash only a launch shows, as the compiler
  can't see every thread a callback is called on. So what a GCD queue, a
  `Thread`, a `Process` handler or a dispatch source calls is `nonisolated`,
  or hops to the main thread first (`DispatchQueue.main.async` with
  `MainActor.assumeIsolated`), and code that waits, as the wrapp's launch
  does, is `async` and awaits rather than holding a thread of its own.
  A Debug build logs `[Hang]` whenever the main thread stalls for more than
  0.25 s (`MainThreadWatchdog`), so a build's log shows any step that still
  blocks.
- - **Logging**: All logging goes through [swift-log](https://github.com/apple/swift-log) — `import Logging`, then
  `private nonisolated let logger = Logger(label: "<subsystem>.<Category>")`, with the subsystems
  `au.gare.callum.second-chance.SecondChance`, `.WrappTemplate` and `.WrappPuppeteer`. Levels mean something
  ([docs/logging.md](docs/logging.md#levels)): `.debug` for digging, `.notice` for the normal story, `.warning`
  for the unusual that's survived, `.error` for a failure, `.critical` for one that ends the build or game. No
  `privacy:`, no `os.Logger`, no `print()`. Every executable calls `AppLogging.bootstrap(subsystem:)` as its
  **first** statement, or its loggers are orphaned. Code that logs for a build from a queue or a detached task
  re-binds `LogContext.$build`. How the store, OSLog, the window and the files fit together is
  [docs/logging.md](docs/logging.md#how-the-log-is-plumbed).
- **Error handling**: The codebase has many `try?` that silently swallow errors. For new code, prefer explicit `do/catch` and log failures. Cleanup operations may use `try?` but should log.
- **No force unwraps (`!`)** in new code — use `guard let` / `compactMap`. Existing force unwraps are flagged for removal.
- **File paths**: Never hardcode absolute user paths (e.g. `/Users/...`). Use `Bundle.main.url(forResource:)`, `FileManager` search paths, or environment variables.
- **Text people see is plain and friendly.** Anything shown to the person
  using the app — window and alert text, open and save panels, progress
  steps, error messages, the wrapp's windows — is written for someone who
  isn't into computers. The build's error screen shows
  `WrappBuildError.playerMessage`, and every error becomes a `WrappBuildError`
  through `WrappBuildError(_:)`, which gives anything unexpected a plain
  "something went wrong" message; `errorDescription` may carry detail for the
  log and `sc`. Say what
  is happening and what they can do, in everyday words: "disc", not "disk";
  "the game's app", not "wrapp"; no "Wine", "prefix", "cnc-ddraw", "ISO",
  "executable", "headless" or bare exit codes. Disc images stay a hidden
  extra that is never offered in text. Internal names are fine in code and
  in logs, which are for us. Keep a step's progress text short; what the
  person must _do_ goes in an `.instructions` event, shown at once.
- **Text people see can be translated.** The app is English only, but write
  it so it needn't stay so: whole sentences for each case, never one built
  from fragments, a noun dropped in, `.capitalized` or a plural `s`
  (`SteamDownloadMeter.text`), and `String(localized:)` for text that isn't a
  SwiftUI literal; text only the logs or `sc` read stays plain. Each app has
  a string catalog — `SecondChance/Localizable.xcstrings` and
  `WrappTemplate/Resources/Localizable.xcstrings` — and the package's text
  (`SecondChanceKit` declares English for this) is looked up in the catalog
  of the app showing it, so it belongs in both. Xcode fills an app's catalog
  from its own code when it builds it, not the package's: after changing
  text, sync both with `xcrun xcstringstool sync <catalog> --stringsdata
  <file>…`, from the `.stringsdata` the build left for the app's target and
  for `SecondChanceKit` under `DerivedData/Build/Intermediates.noindex/`.
- **Lint passes.** `./sc lint` runs SwiftLint (`--strict`, `.swiftlint.yml`),
  markdownlint (`.markdownlint.jsonc`), `wrapp-builder fmt --check` over
  `Bundles/` and `Modules/` ([docs/wrappfile.md](docs/wrappfile.md#style)),
  and the bundle checker's warnings (`sc bundle check`'s) over every bundle;
  CI fails on any, and
  `sc release` asks before releasing with failures. Fix what they find
  rather than loosening a rule; where a line genuinely must break one, a
  `swiftlint:disable:next` with the reason. `.swiftlint.yml`'s custom rules
  enforce this file's logging conventions (no `print()`, `os.Logger` or
  `privacy:`), its Wine ones (`wine_without_crash_handler`,
  `wine_path_outside_library`) and `optional_closure_in_lock`: a closure
  kept in a `Mutex` as an optional gains a thunk each time it's read out
  and called, until calling it crawls and freeing it overflows the stack,
  so keep it in a struct or non-optional
  ([docs/dev-cli.md](docs/dev-cli.md#lint)). `sc_names_no_runner` keeps
  `Tools/sc` and `SecondChanceTests` from naming Screen Slots, tart or
  `./run-in`: sc runs where it's started, and what runs it elsewhere stays
  apart ([docs/dev-cli.md](docs/dev-cli.md#run-in)).
- **Every Wine program starts through the Wine library.** `Wine.run`,
  `output(of:)` and `start` (`Packages/Modules/wine/Sources/WineKit/WineProcess.swift`) take a
  `WineCommand`; `wine.registry`, `wine.server` and `Winetricks` cover the
  registry, the session and winetricks. Don't build a `Process` for Wine,
  `wineserver` or winetricks: the launcher is what clears Sentry's exception
  ports, nulls stdin, logs each line with its pid and never waits on a pipe
  for EOF ([docs/wrapp-build.md](docs/wrapp-build.md#running-wine)).
- **What is running comes from `ProcessList`** (`SecondChanceKit`), one
  `ps` listing with each process's parent, CPU and command (or, while the
  kernel holds `ps` up, this user's processes read one by one, `onlyMine`:
  [docs/wrapp-launch.md](docs/wrapp-launch.md#the-steps)); don't run and
  parse `ps` yourself. `ProcessList.isWine` is the one test for which
  processes are Wine's, so the build, the wrapp and WrappPuppeteer agree.
  Its lookups (`wine`, `named`, `isRunning`, WrappPuppeteer's
  `ProcessFinder`) see only this user's processes: a Mac can have several
  users logged in at once, another user's background login running a game of
  the same name. Only the load (`SystemLoad`) counts every user's.
- **Swift Testing**: Write tests with `@Test func`, `#expect`, `#require`. A test that can only run with something it may not have (real installers, a Steam sign-in) says so with a trait — `.enabled(if:)` / `.disabled(if:)` with a comment, as the integration suites do — rather than returning early; a fixture that is committed is `#require`d, so a missing one fails.

## Gotchas

- **Non-interactive mode**: `NON_INTERACTIVE=true` plus `INSTALLATION_SOURCE`
  (`disk` | `her-download` | `steam` | `big-fish` | `download`) and `OUTPUT_PATH`; `disk` also needs
  `DISK_1_PATH` (and optionally `DISK_2_PATH`), and `steam` needs
  `STEAM_GAME_SLUG` (`STEAM_LAUNCH_MODE=steam|direct` for a DRM-free game) and
  a saved Steam sign-in ([docs/steam.md](docs/steam.md)); `her-download` needs
  `HER_INSTALLER_PATH`, the `.exe` or `.dmg` ([docs/her-download.md](docs/her-download.md));
  `big-fish` needs `BIG_FISH_GAME_SLUG` and, as nobody can sign in, either
  `BIG_FISH_TRIAL=1` (the free trial) or the test harness's account
  (`BIG_FISH_TEST_SIGN_IN=1`, `BIG_FISH_EMAIL`, `BIG_FISH_PASSWORD`)
  ([docs/big-fish.md](docs/big-fish.md#the-build)); and `download` needs
  `DOWNLOAD_PROGRAM`, a bundle id with a download edition
  ([docs/wrapp-build.md](docs/wrapp-build.md#the-download-source)).
  `LAUNCH_GAME`, `LAUNCH_GAME_ARGS`, `PATCH_FAILURE_POLICY` and
  `EXPECTED_GAME_SLUG` (fail if the disc is another game) are read by
  `WrappBuildInput` when the corresponding prompt would appear. **`CLIBuilder`
  owns every `exit()`** — no code path in `WrappBuildViewModel` terminates the
  process, so the ViewModel is safe to instantiate in tests regardless of
  environment. The build itself runs on the app window's ViewModel, so
  `SECOND_CHANCE_SHOW_UI=1` (`--debug show-ui`) shows its screens as a person
  would see them; otherwise the window stays hidden.
- **Headless stderr is TTY-gated.** `LogStore` only mirrors to stderr when
  `isatty`, so piping or redirecting a headless run's output shows nothing —
  unless `SECOND_CHANCE_LOG_STDERR=1` forces it (`0` forces it off), which is
  what `sc wrapp build` does, since it reads the app's output through a pipe.
- **Over SSH, Wine needs a GUI session.** An SSH shell is in launchd's
  `Background` session with no WindowServer, so Wine's graphics driver can't
  load (`nodrv_CreateWindow … no driver could be loaded`), installers exit 1,
  and the build fails with `Wine execution failed with exit code 1`, which looks
  like a broken installer. `sc` runs only where it's started: its commands that
  open windows refuse outside an `Aqua` session, saying so, and never re-run
  themselves elsewhere. Run them in a GUI login instead: a Screen Slots slot
  through `./run-in` (`./run-in --purpose "…" -- <sc args>`, which is already
  in one), or at the Mac ([docs/dev-cli.md](docs/dev-cli.md#over-ssh)).
- - **Every step is a cached layer's key**, chained from the step before,
  with its text, the files it reads, its inputs and its executor's revision,
  so changing a stage makes what follows fresh by itself. The Swift that
  carries a step out isn't a file the key can read: raise its executor's
  `revision` (`ModuleExecutor.revision`, `CoreInstructions.revision`) when it
  changes what it makes
  ([docs/wrapp-build.md](docs/wrapp-build.md#the-layer-cache)).
- **`STRICT_INSTALL=true`** env var disables the silent→interactive installer
  retry fallback in `GameInstallerRunner`; headless builds (`NON_INTERACTIVE`)
  and builds under test (the integration tests) never take it either, since the
  interactive installer is a wizard nobody is there to click through. An unattended install times out after
  `SECOND_CHANCE_INSTALL_TIMEOUT` seconds (default 1800), but is stopped long
  before that once it shows no sign of progress for
  `SECOND_CHANCE_INSTALL_STALL_SECONDS` (`InstallStallWatch`,
  [docs/wrapp-build.md](docs/wrapp-build.md#a-stalled-install)). Programs any
  other Wine step leaves running get `SECOND_CHANCE_WINE_LEFTOVER_SECONDS`
  (default 300) before the session is ended and the build carries on
  ([docs/wrapp-build.md](docs/wrapp-build.md#programs-a-step-leaves-running)). The `--skip-installer` debug flag
  skips running the installer entirely (useful for testing wrapp construction).
  Through `sc` these are `--debug strict-install` and `--debug skip-installer`;
  the `SECOND_CHANCE_*` switches below are `--debug` values on `sc wrapp run`
  too ([docs/dev-cli.md](docs/dev-cli.md#debug-options) has the table).
- **`SECOND_CHANCE_WINEDEBUG`** sets Wine's `WINEDEBUG` for every Wine process
  Second Chance or a wrapp starts (`Wine`); unset, it is
  `-all,err+all,trace+msgbox` — only Wine's `err:` lines, which is where it
  names the cause of most failures, and the text of each message box a program
  opens ([docs/logging.md](docs/logging.md#wines-message-boxes)).
  Wrapp output lands in the wrapp's log, so `SECOND_CHANCE_WINEDEBUG=+seh,+d3d9
  open -n "<wrapp>.app"` traces a single launch — `open` passes the shell's
  environment through. Channels like `+d3d9` log per frame, so keep runs short.
  More debug switches read the same way:
  `SECOND_CHANCE_NATIVE_FULLSCREEN=0` leaves native fullscreen unarmed (and
  stops Wine seeing a notched display without its notch strip),
  `SECOND_CHANCE_CURSOR_LOCK=0` leaves cursor lock unarmed (next bullet), and
  `SECOND_CHANCE_MODE_SCALING=0` leaves the mode scaling helper unarmed,
  which keeps a game's picture right around a display mode Wine emulates,
  `SECOND_CHANCE_ROSETTA_FIXES=0` leaves a game's code unpatched by the
  nancy-drew module's Rosetta fixes
  ([docs/modules.md](docs/modules.md#rosetta-fixes)),
  `SECOND_CHANCE_LAUNCH_CLOCK=0` leaves Big Fish's game service's clock at
  its real rate while the game's DRM runs
  ([docs/big-fish.md](docs/big-fish.md#the-launch-clock)),
  `SECOND_CHANCE_BASILISK_DISPLAY=0` shows a classic Mac program in Basilisk
  II's own window rather than the wrapp's
  ([docs/modules.md](docs/modules.md#the-mac-in-the-wrapps-window)),
  `SECOND_CHANCE_HOST_WINDOWS=0` leaves a Wine game's windows Wine's own
  rather than the wrapp's, which they are whenever the game's Wine can
  ([docs/wine.md](docs/wine.md#a-programs-windows-in-the-wrapps-own)),
  `SECOND_CHANCE_VIEW_LAYERS=0` has the wrapp's window host turn down a
  Metal view's layer tree, so a hosted game drawing through DXMT or
  MoltenVK shows nothing, as before the host took them
  ([docs/wine.md](docs/wine.md#metal-views)), and
  `SECOND_CHANCE_WINE_SYNC=esync` or `none` turns off Wine's msync, or msync
  and esync both, so every wait goes through wineserver — for every Wine
  program, the build's too.
  `SECOND_CHANCE_SCUMMVM_DEBUG=<channels>` (`Scene`) writes a ScummVM
  game's debug channels to `scummvm-debug.log` beside its saves, which
  WrappPuppeteer turns on for every launch so a test can wait on a scene
  ([docs/testing.md](docs/testing.md#tests-and-tiers)).
  `SECOND_CHANCE_MUTE=1` silences whatever a wrapp or build runs, its
  sound still measured; every test run sets it unless told `--sound`
  ([docs/testing.md](docs/testing.md#muted)).
  `SECOND_CHANCE_UPDATES=1` turns on the update checks a Debug build leaves
  off — Second Chance's own, and a wrapp's look for a newer Second Chance
  when its launch fails ([docs/updates.md](docs/updates.md)) — and
  for both, `SECOND_CHANCE_REPORTING=1` the failure reports it leaves off
  ([docs/failure-reports.md](docs/failure-reports.md)).
- **cnc-ddraw swallows the first click unless the wrapp locks the cursor.**
  Wine games draw through cnc-ddraw in windowed mode, which only takes hold of
  the mouse on the first button release inside the window — eating it, while
  handing the game a stale cursor position — and lets go whenever the app is
  deactivated. A helper running inside the game process posts a middle click
  (which the games ignore, so the publisher logo isn't skipped) until Wine's
  cursor state shows the lock, and again on every return to the app.
  `Wine.inProcessHelperVariables` arms it alongside native fullscreen when the
  game's launch asks for it, `LAUNCH --wine.mouse=grab-early`, which every Nancy
  Drew DirectDraw game's does; `sc lint` insists a stage that sets cnc-ddraw up
  says one of `grab-early` or `free` (cnc-ddraw never takes the mouse, its
  `devmode` set for the exe, for a game played with the keyboard, as Icy
  Tower); a Direct3D game never uses cnc-ddraw, and the clicks close its menus. A
  launch recorded before the option keeps the old inference: armed unless the
  `.exe` imports Direct3D rather than `ddraw.dll` (`GameGraphicsAPI`, or the
  catalog's `GameInfo.graphics` when Armadillo hides a Big Fish `.exe`'s imports).
  `--wine.window=windowed` leaves native fullscreen unarmed. Both helpers live in
  `Packages/Modules/wine/InProcessHelpers/`. Read
  [docs/wine-in-process-helpers.md](docs/wine-in-process-helpers.md) before
  touching either, or cnc-ddraw's `ddraw.ini` settings in the wine module's
  `Modules/wine/functions/cnc-ddraw`, which a DirectDraw game's stage runs
  (`DO wine.cnc-ddraw`).
- **Wine fakes a game's display mode switch.** Old games switch the display
  to the mode they were made for and quit (exit 0, a few seconds in) when
  Wine says `NtUserChangeDisplaySettings … returned -2`, which it does for a
  mode the Mac display lacks — every 4:3 mode on a MacBook's built-in one.
  So the prefix has `EmulateModeset` on (`Modules/wine/stages/prefix`): Wine says yes, leaves
  the display alone, and scales the game's windows up, and what they draw
  with them; the wrapp's mode scaling helper makes up for what it still gets
  wrong ([docs/wine-in-process-helpers.md](docs/wine-in-process-helpers.md#mode-scaling)).
  A game that quits like that again, before it has drawn anything or just
  after a Wine error, with nothing asking it to, is reported as a failure
  rather than a clean quit (`GameQuitCheck`,
  [quit watch](docs/wine-in-process-helpers.md#quit-watch)); a new routine
  Wine error that trips it belongs in `Modules/wine/routine-errors.yaml`
  (then `sc generate`).
- - **Wrapps start Wine's desktop before the game**, and builds before each
  installer, waiting until it has registered the display devices
  (`WineDesktop`): left to Wine, a loaded Mac runs out its 10 s wait and the
  game starts with no display. Ending a session means releasing the desktop
  and, if it must be killed, killing its programs too (`wine.server.kill()`);
  never `wineserver -k9` by hand alone. Read
  [docs/wrapp-launch.md](docs/wrapp-launch.md#wines-desktop) first.
- - **Wine slows sharply once every core is busy** — a cliff, not a slope —
  and the build, the wrapp and the integration tests allow for it through
  `SystemLoad` and `SystemLoadMonitor`; the load average is useless here.
  Work that must run under load can't be `.utility`
  ([docs/wrapp-launch.md](docs/wrapp-launch.md#under-load)).
- - **A badly starting Wine game leaves a diagnostics bundle** in
  `~/Library/Logs/SecondChance/diagnostics/` (`StartupDiagnostics`): stacks,
  processes and logs, captured when the launch is slow, crashes, hangs or is
  sent SIGUSR1. No `winedbg` in a capture
  ([docs/wrapp-launch.md](docs/wrapp-launch.md#diagnostics-bundles)).
- - **A Wine wrapp waits on its save warning before it starts the game**, so
  a script that launches one waits for ever on an unattended Mac. How to skip
  it, and keep the player's saves out of an experiment, is in
  [docs/wrapp-launch.md](docs/wrapp-launch.md#the-save-warning-when-scripting-a-launch).
- **A worktree shares `.local` and `.env` with the main checkout through
  links**, and starts its caches as APFS
  clones of the main checkout's, once `sc setup` has installed the
  post-checkout hook that prepares every new one (Claude Code's too). Make
  them with `sc worktree add`, and remove them with `sc worktree remove`,
  which refuses to lose unmerged work and takes the build output with them
  ([docs/dev-cli.md](docs/dev-cli.md#worktrees)). A worktree made before the
  hook gets the same with `./sc worktree prepare` run there.
- **Disk path resolution**: installers land in
  `Contents/SharedSupport/prefix/drive_c/nancy-drew-installer/{disk-1,disk-combined}`,
  with multi-disk games merged into `disk-combined`. This lives in
  `DiskWrappBuilder` — it is deliberately not in the shared helper, because no
  other source has disks.
- **A new file in `WrappTemplate/` must be listed to be built.** Unlike
  `SecondChance/`, the WrappTemplate target takes only the files
  named in its `membershipExceptions` list in `project.pbxproj` (Xcode's
  synchronized-folder exception set, used here as an allow-list). A file left
  off it isn't compiled, and the build fails with `cannot find type … in
  scope` wherever it's used. Add it to the list (or tick the target in Xcode's
  File inspector).
- **The template is `WrappTemplate.app`**, embedded in
  `Second Chance.app/Contents/Resources/`. `WrappBuildHelper` copies it per game
  and rewrites `CFBundleIdentifier` from
  `au.gare.callum.SecondChance.WrappTemplate` to the program's,
  `au.gare.callum.second-chance.program.nancy-drew.<slug>` (`WrappLock.wrappBundleID`),
  which names where the wrapp keeps the person's files; a launch moves them in
  from the folder of the id wrapps had before
  ([docs/wrapp-launch.md](docs/wrapp-launch.md#user-files)). Because
  `PRODUCT_NAME = $(TARGET_NAME)`, the produced game's executable is
  `Contents/MacOS/WrappTemplate`. WrappPuppeteer doesn't depend on that name: it
  finds the wrapp by the PID it launched and the game by the socket its puppet
  control serves in that run's own directory, `game-<pid>.sock`, so a game of
  the same name started by anyone else is never taken for it.
- **Failures are reported to Sentry, and Sentry stays static in wrapps.**
  A failure someone sees goes through `FailureReporter.report` with a
  `FailureReport` whose `what` and `kind` are fixed words or identifiers,
  never a message, which can hold a path. Reporting is off in Debug,
  headless, test and WrappPuppeteer runs, and anything touching the SDK sits
  in the `SecondChanceReporting` module, which WrappPuppeteer doesn't link
  (next bullet but one). WrappTemplate must link the static `Sentry` product: a
  dynamic one would be deleted along with the rest of `Contents/Frameworks`.
  `FailureReporter.start` comes before `CrashMarker.arm()`, which stands
  aside when Sentry handles crashes, since Sentry would take every real
  crash before it ([docs/failure-reports.md](docs/failure-reports.md#crash-handlers)).
  **Start Wine with `runWithoutCrashHandler()`**, not `run()`: a child
  inherits Sentry's Mach exception port, and a Wine program then hangs at its
  third fault, which only shows with reporting on, so never in Debug,
  headless or test runs ([child processes](docs/failure-reports.md#child-processes)).
  Don't crash-test from a VS Code terminal: a process started there inherits
  VS Code's crash handler, and once that has crashed, every crash beneath VS
  Code hangs beyond `kill -9` until VS Code quits
  ([docs/failure-reports.md](docs/failure-reports.md#testing-a-crash-from-a-terminal-in-vs-code)).
- **Second Chance has an Info.plist file; the other targets don't.**
  `SecondChance/Info.plist` holds only the keys `INFOPLIST_KEY_` build
  settings can't express — Sparkle's, and `SourceCheckout`, the checkout a
  Debug build came from (`$(SECOND_CHANCE_SOURCE_CHECKOUT)`, set for Debug
  only; Icon Lab reads it) — and Xcode merges it with the generated keys.
  Other keys still go in build settings. The file is excluded from the
  target's synchronized folder, so it isn't copied in as a resource.
- **Bundled resources**: the `WrappTemplate.app` template (the launcher alone), `winetricks` (the wine module's package's resource, `WineModule_WineExecutor.bundle`) and AutoIt are bundled. Test
  that features work with bundled paths, not just system-installed equivalents.
- **Engines aren't bundled.** Wine and ScummVM are fetched from their makers and prepared the first time a build
  on that Mac needs one, then kept in the engine store (one per user, or one shared by every user on a Mac
  where `sc engine fetch --shared` has made it), and each wrapp holds its own copy
  ([docs/modules.md](docs/modules.md#engine-packages)). Nothing fetches one ahead of a build. `sc engine fetch` fills
  the store, so a test needn't wait for it.

## Terminology

The Nancy Drew games have a set of common abbrevations use for each game
(<https://nancydrew.fandom.com/wiki/User_blog:BanaBerry/Nancy_Drew_Game_Abbreviations>). For example
`Treasure in the Royal Tower` is `TRT` and `The Haunted Carousal` is `CAR`. These abbreviations are hard for me to
remember so Second Chance avoids these whenever possible and instead uses our shortenings. The full list can be found in
Bundles/nancy-drew/, where each game's folder name (and the part of its id after `nancy-drew/`) is the shortening we use for it. For us
`Treasure in the Royal Tower` is `royal-tower` and `The Haunted Carousal` is `haunted-carousel`. Not as short but much
more self-explanatory.

## Testing

**[docs/testing.md](docs/testing.md) is the detailed guide** — suites,
filtering, how WrappPuppeteer drives a game and its exit codes, reports. In short:

- **Unit tests** live in `SecondChanceTests/`, using Swift Testing, except
  those that need neither app, which live in the package beside the code
  (`Packages/WrappKit/Tests/WrappKitTests/`,
  `Packages/SecondChanceKit/Tests/SecondChanceKitTests/` and each module's
  package's, `Packages/Modules/<name>/Tests/`: parsers, process listings,
  line handling) and run with `swift test`, in seconds and with no
  Xcode build; `sc test unit` runs both. Put a new test there when it can.
  `GameDetectorTests` is the model to follow (35+ parameterized tests). A new
  suite runs in `sc test unit` automatically — the unit run excludes a short
  list (`TestRunner.unitExclusions` in `Tools/sc`) rather than listing what to
  include. A slow or environment-dependent suite needs adding to that list.
- **Integration tests** need real disc images in the Mac's installers store,
  `/Users/Shared/second-chance/installers/<bundle id>/<edition>/<input>.iso`
  (`nancy-drew/old-clock/cd/disc-1.iso`), where every checkout finds them
  ([docs/testing.md](docs/testing.md#the-installers-store)), and run the
  actual build flow; they disable themselves when the images are absent.
  Prefer unit tests for fast feedback. Games build side by side
  (`--build-concurrency`, as far as the disk has room) and launch one at a
  time; each source's suite goes through `IntegrationGameRun` and the gates in
  `IntegrationStages`, so a change to the per-game flow is made once there
  ([docs/testing.md](docs/testing.md#building-games-side-by-side)).
- **Only the integration test can catch a dropped bus event.** A build with a
  missing `bus.publish` still produces a correct `.app`, so it passes the build
  and the unit tests. Run it after touching orchestration.
- **A VM can't test Direct3D games.** `./run-in vm <name> -- test
  integration …` launches games in a tart VM (another macOS version, or to
  keep this Mac's screen free) through sc's `--launcher`, but a VM's GPU has
  no hardware OpenGL, so Wine's Direct3D can't render there: those launches
  are `skipped`, and DirectDraw games fall back to software rendering. Copy
  app bundles into a VM with `tar`, not rsync, so their code signatures
  survive ([docs/testing.md](docs/testing.md#testing-in-a-vm)).
- **WrappPuppeteer needs no permissions.** The wrapp and a helper inside the
  game process capture and click their own windows for it, over sockets in
  the directory it passes as `SECOND_CHANCE_PUPPET_DIR`
  ([docs/wine-in-process-helpers.md](docs/wine-in-process-helpers.md#puppet-control)).
  Don't give it Screen Recording or Accessibility to fix a failure: look for
  `[Helpers] Puppet control armed` in the wrapp's log instead.
- **WrappPuppeteer keeps its utilities generic.** Its core, the local package
  `Packages/PuppeteerCore` (so it can be tested, with `swift test`), must not
  know about Nancy Drew, wrapps or engines; what is specific to driving a game
  lives in `WrappPuppeteer/NancyDrew/` and configures it through parameters.
  [docs/testing.md](docs/testing.md#wrapppuppeteer) has the details.
- **Test fixtures** are in `TestFixtures/`, and real installers in the
  installers store. Make skips
  explicit rather than returning early, so a skipped test reads as skipped.
- **Priority test targets** (untested but high-value): `WineDesktop`,
  `HerDownloadWrappBuilder`, `AutoItService`, `AppUpdater`, the installer's
  silent→interactive retry and its AutoIt decision, the rest of
  `WrappBuildInput`'s env-var resolution (`INSTALLATION_SOURCE`,
  `DISK_2_PATH`, `LAUNCH_GAME`), WrappTemplate's launch logic, which lives in
  an executable target, and WrappPuppeteer's matching (`TemplateMatcher`,
  `SplashScreen`). A test that waits waits on a signal: poll for the
  condition with a deadline, or use a hook such as
  `LogWindow.waitUntilShownForTesting`, never a fixed sleep.

## Where to run what takes the screen

Some work takes a Mac's screen: anything that opens a window or moves the
mouse (an integration test, `sc wrapp run`, an engine or installer run by hand,
`sc app run`). A window of yours in the middle of someone's work, or of another
run, fails their tests and gets in the person's way. Other work loads a Mac
heavily (several builds at once, a VM). Run both where they bother nobody, in
this order of preference:

1. **A slot**: a Screen Slots login of your own, in the background, with a
   screen of its own ([docs/dev-cli.md](docs/dev-cli.md#run-in)). Run sc there
   with `./run-in --purpose "…" -- <sc args>` (`./run-in host <mac> …` for
   another Mac's, `./run-in host any …` for whichever has the most room): it
   claims a slot (or reuses the one this session holds), builds here and sends
   a [runtime copy](docs/dev-cli.md#runtime-copies), so nothing compiles in
   the slot. `./run-in puppet …` drives a program there by hand, `./run-in
   shards <n> -- test integration …` splits a run across slots, and Screen
   Slots' own MCP tools (`claim`, `screenshot`, `act`, `run`, …) operate
   anything else there. `./run-in release` gives it back when you're done.
   Prefer a Mac nobody is using to the one the person is at. If Screen Slots
   has no slot free or isn't set up, ask the person rather than taking a
   screen.
2. **The screen of a Mac nobody is sitting at**, after agreeing it with the
   other agents (next list).
3. **The screen of the Mac the person is using**, only when they've said so for
   this task: `./run-in here --purpose "…" -- <sc args>`, which claims their
   screen in Screen Slots and passes sc's `--here`. Keep its display awake
   meanwhile (`caffeinate -d -i -w <pid>`), as a locked screen fails launches,
   and stop it when you finish.

`.local/AGENTS.md`, where it exists, names this setup's Macs in that order.

`sc` refuses to open windows on a screen someone has used in the last 5
minutes unless given `--here` ([docs/dev-cli.md](docs/dev-cli.md#someone-using-the-screen)):
pass it only when the person has said to use their screen for this task.

Rules wherever it runs:

- **A claim says who has a screen.** Screen Slots records who holds each slot,
  and the person's own screen, and for what (`--purpose`): `./run-in status`
  shows what this session holds and what's free. Work without `./run-in` claims
  through Screen Slots' own `claim`, and releases when done. **Looking needs no
  claim**: a screenshot, a window list, logs. Looking at a screen someone else
  holds leaves it alone.
- **Agree a console screen with the other agents first**, every time: list them
  (`ListAgents`), message the ones working on Second Chance with the Mac, what
  you'll run and for how long, and wait for a yes. Tell them when you're done,
  with when your windows were up. A slot needs no agreeing, but a game or a
  build there still loads the Mac: while another agent has a timing-sensitive
  run (an integration run, a load experiment) anywhere on that Mac, on its
  console or in any slot, tell them before you run anything
  that could make a noticeable difference to the Mac's load (a game, a build,
  several of either), and work out the timing with them.
- **Keep the screen you hold clean.** Prompts, notifications and stray windows
  steal focus and end up in captures. While you hold it you may dismiss or answer
  them, hide windows, and change settings (Do Not Disturb), putting every change
  back when you finish. Never on a screen someone else holds.
- **Leave nothing running.** An engine started by hand outlives its shell and
  keeps a window up: stop it, and check, by pid, that it's gone.

## Releasing

**Commit messages are load-bearing.** `./sc release` derives the next
version from the [conventional commits](https://www.conventionalcommits.org)
since the last tag, using [cocogitto](https://docs.cocogitto.io) configured in
`cog.toml`, so a malformed message is a message that silently disappears from
the release notes and doesn't count toward the version.

Run `./sc setup` once per clone. It installs cog's
`commit-msg` hook (and checks the tools `sc` needs), which rejects a non-conventional message at commit time —
git hooks live in `.git/` and so can't be committed, which is why this isn't
automatic.

Only three things move the version: `feat` bumps the minor, `fix` bumps the
patch, and a breaking change (`feat!:` or a `BREAKING CHANGE:` footer) bumps
the minor while the project is pre-1.0 and the major after. **`refactor`,
`docs`, `test`, `ci`, `chore` and `style` bump nothing** — a batch containing
none of feat/fix/breaking produces no release at all, and `sc release` says so
rather than inventing a version. Pass `--version X.Y.Z` to force one.

What `sc release` writes, how it treats `CHANGELOG.md`, and how it commits,
tags and publishes is in [docs/releasing.md](docs/releasing.md).

**A release needs the Sparkle signing key in the login keychain** of the Mac
running it. `sc release` refuses to sign without it. The key can't be kept in
iCloud Keychain, because Sparkle's tools only read the login keychain. It is
backed up as a Passwords entry and imported once on each releasing Mac.
[docs/updates.md](docs/updates.md#the-signing-key) has why and how.

**It also needs the Developer ID certificate and notarytool's keychain
profile** (`notary`), as a release is signed with the Developer ID and
notarized; both are in the login keychain, so a release runs from the
person's own terminal
([docs/releasing.md](docs/releasing.md#signing-and-notarization)).

## Things Currently In Flux

- **Steam works.** Steam wrapps build and launch (`SteamWrappBuilder`,
  `WrappTemplate/WrappSteam.swift`), the Steam option is on the welcome
  screen, and `sc test integration --source steam` tests them. Steam
  touches the microphone and the local network at start-up and waits on any
  macOS prompt that raises: an app bundle gets none, a bare CLI like `sc`
  does, so `sc wrapp build` starts the app as its own responsible process
  ([docs/steam.md](docs/steam.md)).
- **Her downloads work** from both formats Her Interactive sells: a Windows
  installer is unpacked and installed as a disc is, and a Mac download's
  Cider app gives up the installed Windows game
  ([docs/her-download.md](docs/her-download.md)). Only Scarlet Hand's Windows
  download has an answer file so far (others install with their wizard), and
  Mac downloads that aren't Cider builds are refused until a sample shows
  what they are.
- **Free games download, hidden.** The download source
  (`DownloadWrappBuilder`) builds a program its makers give away from the URLs
  its bundle names, and appears on the welcome screen only after a double-click
  on the icon above the steps. Its programs are SkiFree, Lure of the
  Temptress and Tyrian 2000 (`Bundles/freeware/`), the first beyond Nancy
  Drew, one for each engine
  ([docs/program-bundles.md](docs/program-bundles.md#download-editions)).
- The produced game app's process is named `WrappTemplate` in Activity Monitor.
  Renaming the executable per-game during configuration would read better.

## Additional Info

If the file `.local/AGENTS.md` exists please read that and follow any instructions there too.
