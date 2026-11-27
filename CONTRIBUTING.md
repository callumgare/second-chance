# Contributing to Second Chance

Good luck (and also thank you very much for considering helping out).

This is the guide to working on Second Chance's code. If you only want to play the games, the [README](README.md) is
all you need.

Second Chance started with the Nancy Drew games, and the [README](README.md) still presents it that way, but the aim is
to run any program that no longer runs on a Mac, mostly older ones and not only games. So the code, its names and these
docs avoid game-specific words where a general one fits ("program" rather than "game"); [AGENTS.md](AGENTS.md) has
more on this.

## How it fits together

There are two main parts:

- **Second Chance** is the app people open. It takes a game's installer (from a CD, Steam, or a Her Interactive
  download), installs the game, and saves the result as a new app.
- **The game wrapper app** (`WrappTemplate`, a _wrapp_ for short) is the app Second Chance makes. It holds everything
  needed to run one game — Wine or ScummVM, their settings, and the installed game itself.

Second Chance copies the wrapper from inside itself for each game and installs the game into the copy. Code both apps
use is in local Swift packages: what any program that builds or runs wrapps needs (logging, running processes and Wine,
reading Windows programs) in `Packages/WrappKit/`, and Second Chance's own (driving Steam, its windows, failure reports)
in `Packages/SecondChanceKit/`, which has two modules: `SecondChanceKit`, and `SecondChanceReporting`, which holds
everything that uses Sentry. WrappPuppeteer, the tool the
integration tests drive games with, uses `SecondChanceKit` too. Each game Second Chance knows is described by a program bundle in `Bundles/`
([docs/program-bundles.md](docs/program-bundles.md)), and the list made from them is a package of its own,
`Packages/GameCatalog/`, which the developer CLI uses as well. The code that builds wrapps from those bundles
(`Packages/WrappBuilder/`, `Packages/WrappKit/`, and the modules in `Modules/` and `Packages/Modules/`) is kept
independent of Second Chance so it can be split out one day; [AGENTS.md](AGENTS.md#the-builder-stands-on-its-own) has
the rules.
[docs/wrapp-build.md](docs/wrapp-build.md) walks through a build step by step, and [AGENTS.md](AGENTS.md) has the
architecture, code conventions, and the gotchas that have caught people out. Read it before making a non-trivial
change — it's written for AI coding agents, but it's just as useful for people.

### A bit of history

Second Chance started as a simple bash script to automate making a Wine wrapper for some of the games. Its scope grew
until it was far bigger than a shell script should be, and quite brittle, so it was ported to a Swift app. I'd never
written Swift before, so the port leaned heavily on Claude, and the focus was on getting it working first. Some of the
code shows that, and I hope to keep cleaning it up over time.

## Getting set up

You'll need:

- **Xcode 26** or later, which provides `xcodebuild`, Swift and the macOS SDK. The packages need Swift 6.2's tools
  (`swift-tools-version: 6.2`, default actor isolation), which Xcode 26 is the first to have.
- **Homebrew** packages:

  ```bash
  brew install xcbeautify xctesthtmlreport cocogitto swiftlint node
  ```

  `xcbeautify` tidies build and test output, `xctesthtmlreport` makes HTML test reports, `cocogitto` checks
  commit messages and works out release versions, and `swiftlint` and `node` (for markdownlint, through `npx`) run
  `./sc lint`. `./sc setup` checks for each of them and says what's missing.

Then, once per clone:

```bash
./sc setup
```

`./sc` is the developer CLI for building, running, testing and releasing. `sc setup` checks for the tools above,
installs the commit-message hook (see [Commit messages](#commit-messages)) and, if you use VS Code, links in
Wrappfile highlighting ([docs/wrappfile.md](docs/wrappfile.md#highlighting-in-vs-code)). `./sc --help` lists every command, and
[docs/dev-cli.md](docs/dev-cli.md) explains them. The first run also builds `sc` itself (a Swift package in
`Tools/sc/`), which takes half a minute.

Everything else — Wine, ScummVM, AutoIt and the game patches — is downloaded and cached in
`~/Library/Caches/SecondChance/` during the build, so you don't need to install it yourself. Each download is pinned
to a version and checked against its SHA-256 (`WrappTemplate/download-verified.sh`), so updating one means changing
its hash in the setup script (or the patch manifest) too. winetricks is committed, in `SecondChance/Resources/`.

## Building and running

```bash
./sc app build                 # Build Second Chance.app
./sc app run                   # Build it and launch it, with its log in this terminal
./sc wrapp build <game-slug>   # Build a game's wrapp without the GUI, from its disc in the installers store
./sc wrapp run <game-slug>     # Launch that wrapp
```

The app lands in `DerivedData/Build/Products/Debug/Second Chance.app` and wrapps in `built-apps/`. Game slugs are the
folder names in [Bundles/nancy-drew/](Bundles/nancy-drew/), such as `scarlet-hand`.

### Building without `sc`

`sc` passes `ONLY_ACTIVE_ARCH=NO` to every build, and the build fails without it. The wrapper app is built for Intel
only (`ARCHS = x86_64`, because Wine is 32-bit), while everything else is universal. A build of only the active
architecture on Apple silicon gives the swift-log package an arm64 slice alone, and the wrapper then fails with
`unable to resolve module dependency: 'Logging'`. Running the build under `arch -x86_64` instead doesn't reliably fix
it. [AGENTS.md](AGENTS.md#build-run-test) has the details.

So if you call `xcodebuild` yourself, pass the flag:

```bash
rm -rf DerivedData    # clear any arm64-only Logging module left behind
xcodebuild -project SecondChance.xcodeproj \
    -scheme SecondChance \
    -configuration Debug \
    -derivedDataPath DerivedData \
    ONLY_ACTIVE_ARCH=NO \
    build
```

In Xcode, set **Build Settings → Build Active Architecture Only → Debug → No**.

## Testing

```bash
./sc test unit                        # Unit tests (seconds) — run these often
./sc test integration scarlet-hand    # Install, launch and quit one game for real
./sc lint                             # SwiftLint and markdownlint, as CI runs them
```

Integration tests need the game's disc images in this Mac's installers store, `/Users/Shared/second-chance/installers`,
where its manifest says they go: `nancy-drew/old-clock/cd/disc-1.iso` for Old Clock's disc, `disc-2.iso` beside it for a
second, and a Her download as `<bundle id>/her-windows/installer.exe`. Anything kept with a game that no build reads goes
in `<bundle id>/extras/`. `./sc installers list` shows what's there. Running the tests for every game takes hours and
keeps bringing a full-screen game to the front, so name the games rather than running them all.
[docs/testing.md](docs/testing.md) covers it all.

### Running integration tests without losing your Mac

An integration test plays each game full-screen, so a long run takes over your screen, and anything you click can fail
it. Run long tests in a **slot** instead: a background login on the Mac with a screen of its own, which the Screen
Slots app keeps logged in, unlocked and drawing. The games play there at full quality while you keep using yours. It
can be the Mac you're on, or another Mac Screen Slots reaches. Set Screen Slots up once per Mac from its own setup
window; it puts its command line in `/Users/Shared/ScreenSlots/bin`.

**Running tests there** goes through `./run-in`, which claims a slot, builds here, sends what the run needs and runs
`./sc` in it:

```bash
./run-in --purpose "scarlet-hand integration" -- test integration scarlet-hand   # in a free slot on this Mac
./run-in host <mac> --purpose "…" -- test integration scarlet-hand               # in one on another Mac
./run-in status                                                                  # what you hold, what's free
./run-in release                                                                 # give the slot back
./run-in shards 3 --purpose "Full run" -- test integration                       # split a run across slots
```

Everything is built in your own account and sent as a runtime copy, so nothing compiles in the slot, and a build
there is signed ad hoc. `.env` stays here: the copy gets the settings a run needs in `.slot.env`, the Big Fish test
account included when the run asks for it. A game in a slot still uses the Mac's processor, so a run there slows down
anything heavy on the same Mac. [docs/dev-cli.md](docs/dev-cli.md#run-in) has how it all works.

## Writing for players

Second Chance is for people who aren't into computers, so anything it shows
them — windows, alerts, progress steps, error messages — is in plain,
friendly language: "disc" not "disk", "the game's app" not "wrapp", and no
"Wine" or other jargon. [AGENTS.md](AGENTS.md#code-conventions) has the
details. Developer words are fine in code and logs.

## Documentation

`docs/` holds a document for each feature, and the table in [AGENTS.md](AGENTS.md#documentation) says when to read
each. A change that makes a doc wrong includes fixing the doc.

## Commit messages

Commits use [conventional commits](https://www.conventionalcommits.org) — `feat: …`, `fix: …`, `docs: …` and so on.
`./sc release` works out the next version and the changelog from them, so a message that doesn't follow the format
silently drops out of the release notes. The hook `./sc setup` installs rejects one at commit time.
[AGENTS.md](AGENTS.md#releasing) explains which types bump the version.
