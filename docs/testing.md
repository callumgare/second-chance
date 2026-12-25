# Testing

How the test suite is run, what each layer covers, and the handful of things
about this setup that will waste an afternoon if you don't know them.

Tests are Swift Testing (`@Test` / `#expect`), driven by `./sc test`
([dev-cli.md](dev-cli.md)). The app has no `Package.swift`, so `swift test`
does not work for it — everything goes through `xcodebuild` against the
`SecondChance` scheme. (`Tools/sc`, the CLI itself, is a Swift package with its
own tests; `sc test unit` runs those too.)

The tests run inside `Second Chance.app`, their test host. Under test it keeps
no run log, leaves the welcome screen's first-launch greeting alone and opens
no main window (`TestHost`). Each integration-test build has a window of its
own instead (`BuildWindow`), showing that build's screens as a person building
the game would see them. It opens without making the test host the active
app (so a game being tested keeps the keyboard), and one level beneath every
app's ordinary windows, so a build that starts while another test's game is
up never covers it (WrappPuppeteer takes the front window as what has focus,
and would fail that game for losing it, unless the game is back in front by
itself within a moment, `focusBlink`, 1.5 s); with nothing else up it shows over
the desktop. It closes when
the build is done unless the build failed: that one stays on the screen saying
why. Where the repo's `.env` sets `SECOND_CHANCE_HIDE_TEST_UI=1`,
`sc test unit` and `sc test integration` pass it on and the host also opens no
build windows and stays out of the Dock and the foreground — a log window a
test opens is built but never put on screen — so a run doesn't take over a Mac
someone is using. Leave it unset on a test Mac: there the windows show, which
helps explain a failure. `.env` stays with its checkout, so each Mac (and each
user) keeps its own; a [runtime copy](dev-cli.md#runtime-copies) gets
`SECOND_CHANCE_HIDE_TEST_UI=1` in its `.slot.env`. A game an integration test
launches still comes to the front either way, so a long run belongs in a
background login with a screen of its own, a Screen Slots slot, through
`./run-in`
([CONTRIBUTING](../CONTRIBUTING.md#running-integration-tests-without-losing-your-mac),
[dev-cli.md](dev-cli.md#run-in)).

For the repo-wide conventions see `AGENTS.md`; for the build flow these tests
exercise, see [wrapp-build.md](wrapp-build.md).

## Quick Start

These run natively, with no Rosetta wrapper. `sc` passes
`ONLY_ACTIVE_ARCH=NO`, so what they test is universal, as a release is.

```bash
# Unit tests only (fast, ~6s, no installers needed)
./sc test unit

# Integration tests — one game, or several
./sc test integration stay-tuned
./sc test integration stay-tuned blackmoor-manor

# Integration tests — all games (hours)
./sc test integration

# Play each game from its saved games too, not only reach its menu
./sc test integration white-wolf --tier play

# One program's test on the wrapp already built, no build or test suite
./sc test scenario white-wolf --test play

# Build three games at a time (they still launch one at a time)
./sc test integration --build-concurrency 3

# Everything: unit, then integration (hours)
./sc test all

# Skip the rebuild and reuse the existing build
./sc test integration stay-tuned --skip-app-build

# Launch-test the wrapps already in built-apps/ instead of installing
# (template: put the latest WrappTemplate into them first)
./sc test integration stay-tuned --refresh-wrapp skip
./sc test integration stay-tuned --refresh-wrapp template

# Build from Steam instead (or as well: --source disk,steam, or all)
./sc test integration thornton-hall --source steam

# Build from each Her Interactive download in the installers store
./sc test integration scarlet-hand --source her-download

# Build from Big Fish Games: the games the test account in .env owns, or
# every game's free trial, signed out
./sc test integration white-wolf --source big-fish
./sc test integration --source big-fish-trial

# Build here, launch in a tart VM (another macOS version, say)
./run-in vm sc-sequoia -- test integration ghost-dogs

# Split the run between background logins (slots), on this Mac and another
./run-in shards 3 --host <host> --host <host2> --purpose "Full run" -- test integration
```

Other options: `--logs collapsed|full|raw` for how output is shown,
`--wrapps-dir` for where prebuilt wrapps are, and `--open-report
failures|always|never`. In a terminal the run is shown live — a progress bar,
what's running now, and a table of suites (or games) — with the full xcodebuild
output kept in `DerivedData/sc-logs/`.

A bare `./sc test` runs nothing but its help: name `unit`, `integration` or
`all`. `./sc test all` and an unfiltered
`xcodebuild test` run the integration suite too, which with disc images in
the [installers store](#the-installers-store) doesn't skip, and takes hours.

## Test structure

### Package tests (`Packages/WrappKit/Tests/`, `Packages/SecondChanceKit/Tests/`, `Packages/Modules/<name>/Tests/`)

What needs neither app. `WrappKitTests`: the Windows-program and MSI readers,
process listings and names, the subprocess line reader, load measurement and
shell quoting. The wine module's package's `WineKitTests`
(`Packages/Modules/wine/Tests/`): the subprocess watch, the registry and the
wrapp's settings; the nancy-drew module's `NancyDrewExecutorTests`: its
`.ini` settings ([modules.md](modules.md#executors)). `SecondChanceKitTests`:
the VDF reader, the quit check, the in-process helpers' variables and loading
stages. Icon Lab's `IconLabKitTests` (`Packages/IconLab/Tests/`): its catalogue
parsers, documents, imaging and API routes; its live model tests run only with
`ICONLAB_MODELS_LIVE=1`. They run with
`swift test --package-path Packages/<package>`, which needs no Xcode build, in well under a second; `sc test unit` runs them as a
step of its own, and CI with it.

`Packages/WrappBuilder/Tests/` are the same kind: every program bundle checked
against the manifest schema, the YAML 1.2 cases, and a check that GameCatalog's
generated table is what the bundles make
([program-bundles.md](program-bundles.md)), and the runner carrying out a
plan with stand-in executors (`PlanRunnerTests`,
[wrapp-build.md](wrapp-build.md#the-runner)). `sc test unit` runs them too.

### Unit tests (`SecondChanceTests/*.swift`)

Fast, no installer ISOs required:

- **EventBusTests** — typed event bus ordering and delivery
- **LogStoreTests** — the in-memory log ring and its drain queue
- **LogWindowTests** — log window streaming, filtering, export/import
- **GameDetectorTests** — fingerprint-to-slug matching for all 33 games
- **GameInstallerTests** — installer argument building (MSI, InstallShield, Inno)
- **ErrorViewTests** — the error screen's log actions
- **WrappBuildCancellationTests** — cancel routing (initial dialog → welcome
  screen; later prompts → error screen)
- **DocsTableTests** — keeps AGENTS.md's Documentation table and `docs/` in
  step, in both directions
- **GamePatchCatalogTests** — the game-patch manifest and the catalog that
  reads it: slugs resolve to real games, editions select one patch per source,
  puzzle solvers stay opt-in

plus `GameDetectorIntegrationTests` and `InstallerIntegrationTests` (which use
the mock disk in `TestFixtures/`, not real ISOs) and `ProgressFileWriterTests`
(the progress stream `sc` reads).

**`sc test unit` runs every suite except a denylist**, `TestRunner.unitExclusions`
in `Tools/sc/Sources/SCKit/Support/TestRunner.swift`: `DiskInstallIntegrationTests`,
`SteamInstallIntegrationTests`, `HerDownloadInstallIntegrationTests`,
`BigFishOwnedInstallIntegrationTests` and `BigFishTrialInstallIntegrationTests`
(real installs). A new suite therefore runs by default;
one that is slow or needs the environment set up has to be added to that list.
To check one thing, name the suites: `sc test unit DocsTableTests` runs that
suite alone, wherever it is declared ([dev-cli.md](dev-cli.md#tests)).

The exception is a suite that switches itself off unless told where its
setup is. `SteamClientSmokeTests` drives a real Steam and is `.enabled(if:)`
the `TEST_RUNNER_STEAM_SMOKE_*` variables are set, so a normal `sc test unit`
reports it as skipped in no time. [steam.md](steam.md#testing) has how to
run it.

### Integration tests (`SecondChanceTests/Integration/`)

Slow (~1.5 min for a cached ScummVM game, minutes for a Wine install), and they
need the games' real disc images in the [installers store](#the-installers-store)
(`nancy-drew/old-clock/cd/disc-1.iso`). With none there, the suite disables
itself via `.disabled(if: !InstallersPresent.shouldRun())` — so a plain
`xcodebuild test` on a machine without them skips rather than fails.

`./sc test integration` is different: asking for the suite by name sets
`TEST_RUNNER_REQUIRE_INSTALLERS=1`, the suite always runs, and a game whose
images are missing fails its `#require` with the folder it looked in. A
skipped suite there would report a pass having tested nothing.

**Each build source has its own suite**, picked with `--source`:
`DiskInstallIntegrationTests` (`disk`, the default),
`SteamInstallIntegrationTests` (`steam`),
`HerDownloadInstallIntegrationTests` (`her-download`),
`BigFishOwnedInstallIntegrationTests` (`big-fish`) and
`BigFishTrialInstallIntegrationTests` (`big-fish-trial`). A game tested more than
one way is a row per source in the table, with a Source column. All of them go
through one per-game flow, `IntegrationGameRun`, which waits for its turn to
build and then to launch ([below](#building-games-side-by-side)).

#### Building games side by side

Swift Testing runs every game's test at once, across the suites, and
`IntegrationStages` (`SecondChanceTests/Integration/`) decides when each may
go on:

- **Builds** go through `BuildGate`, first come, first served. It lets in as
  many at once as `--build-concurrency` says (`TEST_RUNNER_BUILD_CONCURRENCY`;
  by default one per four performance cores, [below](#how-many-to-build-at-once)),
  and only as many as the disk has room for. Each build reserves
  a quarter more than its game's build took last time
  (`test-results/integration-sizes.json`), or before it has been measured,
  the engine and four times its installers' size (8 GB for a Steam or Big
  Fish game). It
  keeps the reservation until its output is deleted after its launch, so built
  wrapps waiting for their turn on screen hold back new builds. Builds
  reserve no more between them than was free when the first asked, less
  `--disk-margin` (10 GB), and none is let in unless what's free now also
  covers it and what the running builds have still to write. A build is
  always let in when nothing else is under way, so a run never does worse
  than one game at a time; one the disk can't hold even then fails at once.
- **Launches** take `IntegrationStages.launch`, one at a time: a game runs
  full screen and must be in front.
- **Steam** games go one at a time, build and launch together
  (`IntegrationStages.steam`): a wrapp holds Steam's one-wrapp-at-a-time lock
  while it runs, and a build signing in to Steam meanwhile would fail with
  `steamInUse`. Other sources' games build alongside. A build the test gives
  up on (50 minutes with neither `.completed` nor `.failed`, a backstop behind
  the build's own timeouts) is cancelled through its view model, as a person
  would, and the test waits for it to end: the builder stops its Wine and
  Steam and lets go of the lock as it unwinds, so a download stuck in one
  game doesn't fail every Steam game after it with `steamInUse` from a build
  still running in the test host.
- **Owned Big Fish** games go one at a time too, build and launch together
  (`IntegrationStages.bigFish`): each build signs the one test account in and
  out. Big Fish trials sign in to nothing and build alongside the rest.

Each build reports on a bus of its own and tags its log entries with its own
id ([logging.md](logging.md#which-build-an-entry-is-from)), so its events
and its log attachment are its own. The table's **Waited** column is the time
a game spent waiting for either turn ([Filtering games](#filtering-games)).

#### How many to build at once

The default comes from the same eight disc games run at each setting, one
run after another, on an M1 Max (8 performance and 2 efficiency cores):
Ghost Dogs and Stay Tuned (ScummVM), Haunted Carousel, Old Clock, White Wolf,
Captive Curse, Thornton Hall and Secrets Can Kill Remastered (Wine). Seconds:

| Builds at once | 1 | 2 | 3 | 4 | 6 |
| --- | --- | --- | --- | --- | --- |
| Whole run | 437 | 333 | — | 295 | 314 |
| All builds added up | 384 | 530 | 533 (7 games) | 704 | 851 |
| White Wolf's build | 85 | 111 | 147 | 143 | 165 |
| Slowest launch, against its time at 1 | 1.2× (a second run) | 1.4× | 1.6× | 1.7× | 1.5× |
| Programs' CPU, average and peak, in cores | 3.3, 10 | 5.0, 9.7 | — | 5.4, 9.3 | 5.6, 10 |

- **Launches set the floor.** Eight launches one at a time take about 220 s
  between them, and builds overlap the launches even at one build at a time,
  so a run can't get much below 300 s however many build.
- **Two builds save a quarter; more save little.** From one to two the run
  took 24% less. Four took 11% less again, and six took longer than four:
  every build slowed as they shared the cores, White Wolf's from 85 s to
  165 s.
- **Launches slow from three builds.** Haunted Carousel's launch took 40–43 s
  with three or four building behind it, against 25 s alone.
- **Failures weren't from building side by side.** Runs at one build had
  their own failures (a game quitting after a Wine error, a swallowed first
  click, a build killed by SIGKILL). At three, Old Clock's installer waited
  for ever: its window took more than the 20 s the AutoIt script then
  allowed, so nothing clicked Install, and the run took 52 minutes before
  the install timed out. The script now waits for the window for as long as
  the installer runs.
- **The first run of a sweep is slower** (761 s here): it makes the Wine
  prefix that every later build copies.

So `sc` builds one game per four performance cores, at least one: two on
that Mac, one on a Mac with six. That is measured on one Mac only; on a
bigger one, try `--build-concurrency` above the default and see whether the
run's time still drops.

The Her suite tests each Her download edition whose installer is in the
installers store (`<bundle id>/her-windows/installer.exe`,
`<bundle id>/her-mac/installer.dmg`), once per edition (a Mac download's row
is `<slug> mac`), and disables itself when there are none. It always
builds, and is in `TestRunner.unitExclusions`.
[her-download.md](her-download.md#testing) has more.

The Steam suite:

- builds each requested game that's on Steam from Steam, headless, and
  launches it with WrappPuppeteer, like the disk suite (a DRM-free game is
  built to launch directly);
- needs a saved Steam sign-in on the Mac it runs on (build a Steam game from
  the app once, or copy the steam module's sign-in store,
  `~/Library/Application Support/SecondChance/stores/steam/sign-in/`, over) — without one the suite disables itself and says why;
- reports a game the account doesn't own as `skipped`, not failed. Each
  build signs in to Steam on its own, so the first one to sign in tells the
  suite (a `steamGamesOwned` bus event) which games the account owns, and the
  rest of the run skips the others without building: signing in for every game
  in a full run once got Steam's sign-ins stalled for an hour and a half;
- checks the finished wrapp carries none of the sign-in;
- checks the build's log, and a launch's that starts Steam, have Steam's
  sign-in in them (`SteamSignInWatch.waitingMarker` and `.signedInMarker`),
  so a log keeps saying how far a stalled sign-in got
  ([steam.md](steam.md#building));
- always builds: `--refresh-wrapp` applies to the disk suite's wrapps only;
- downloads every game it tests, so it's slow, and run often could trip
  Steam's rate limits. It is in `TestRunner.unitExclusions`.

The Big Fish suites, both in `TestRunner.unitExclusions`:

- `--source big-fish` builds each game Big Fish sells that the test account
  owns, signed in with `BIG_FISH_EMAIL` and `BIG_FISH_PASSWORD` from `.env`
  (which `sc` passes to the test host only for this suite). Without them the
  suite disables itself and says why. Like the Steam suite, the first build
  tells it (a `bigFishGamesOwned` event) which games the account owns and
  the rest are skipped without building; it checks the wrapp carries no
  trace of the sign-in.
- `--source big-fish-trial` builds every game's free trial, signed out, so
  any game Big Fish sells can be tested without owning it.

Both always build and download every game they test.
[big-fish.md](big-fish.md#testing) has what each checks.

The tests find the repo, and so the bundles' manifests, through
`TestPaths.repoRoot`. That defaults to `#filePath`, which is fixed at compile
time and wrong on any machine the build was copied to, so `sc test` passes
the real location as `TEST_RUNNER_REPO_ROOT`. Calling `xcodebuild` directly
on a copied build, pass it yourself. They find the installers store through
`TestPaths.installers`, which `sc test` passes as
`TEST_RUNNER_SECOND_CHANCE_INSTALLERS`.

### The installers store

The disc images and Her downloads that tests and `sc wrapp build` read are
kept once per Mac, outside every checkout, in
`/Users/Shared/second-chance/installers` (`InstallersStore`, in
`Packages/WrappBuilder`). `SECOND_CHANCE_INSTALLERS` names another, for a
test or CI. Each file is where its game's manifest says it goes,
`<bundle id>/<edition id>/<input name>.<ext>`: the program bundle's id, an
edition's `id` from its `editions:`, and the name of one of that edition's
`build.inputs` ([program-bundles.md](program-bundles.md)):

```text
/Users/Shared/second-chance/installers/
  nancy-drew/old-clock/cd/disc-1.iso
  nancy-drew/white-wolf/cd/disc-1.iso
  nancy-drew/white-wolf/cd/disc-2.iso
  nancy-drew/scarlet-hand/her-windows/installer.exe
  nancy-drew/trail-of-the-twister/her-mac/installer.dmg
  nancy-drew/stay-tuned/cd/disc-1.iso -> disc-1-slim.iso
  nancy-drew/stay-tuned/cd/disc-1-slim.iso
  nancy-drew/stay-tuned/cd/disc-1-full.iso
  nancy-drew/scarlet-hand/extras/06_SSH_Guide.pdf
```

So anything that needs an installer finds it from the manifest alone: an
input is the file in its edition's folder named `<input>.<anything>`.

- **Alternatives**: the file read may be a link to one of several kept
  beside it under any other name, which only matters to a person. Stay Tuned
  keeps its full disc and a cut-down copy that builds faster, and
  `disc-1.iso` links to whichever a run should use. A link that leads
  nowhere counts as no file.
- **Extras**: what no build reads — guides, manuals, anything kept with a
  game — goes in `<bundle id>/extras/`, and what belongs to no bundle yet
  (a game with no bundle, a loose script) in `unbundled/`.
- **Nothing per checkout**: a checkout has no `installers/` of its own, so
  every checkout and user on a Mac reads the one store, writable by every
  user. A Screen Slots slot reads its Mac's store as a store of its project
  (`screen-slots.yaml`'s `stores`), which Screen Slots fills on another Mac.
- **`sc installers list`** shows which editions' installers are all there.

Each game runs the **real** build flow — real Wine/ScummVM install, real file
copies — and asserts on the events the flow publishes:

- Disks resolved, and the game detected from the disk fingerprint
- Engine routed correctly (Wine vs ScummVM)
- Game exe path detected, matching `GameInfoProvider.internalGameExePath`
- The wrapp's `Info.plist`/`AppSettings.plist` carry the right `GameExePath`
  (and the recorded launch, which WrappPuppeteer reads the game's exe and
  graphics from),
  `GameEngine`, `GameSlug`
- Every automatic patch for the game applied (`patchApplied`), and none failed:
  a failed patch doesn't fail the build, so it has to fail the test
- The full event sequence in order, ending in `signed` then `completed`
- If `WrappPuppeteer.app` is present: the game launches, its window ends up
  as its bundle's test says (`tests.window`, [below](#scenarios)): a game
  expected fullscreen must go into a macOS fullscreen Space (native
  fullscreen for Wine, `-f` for ScummVM; a game left in a window fails, and
  so does a Direct3D game's borderless window that only covers the screen),
  and one expected windowed must not, it reaches its main menu,
  its first click isn't swallowed by cnc-ddraw, and it quits cleanly
- For a Wine game, its in-process helpers armed in it: the wrapp's log has
  `[Helpers] Native fullscreen armed`, `[Helpers] Cursor lock armed`
  when its launch asks for it (`--wine.mouse=grab-early`, or for a launch
  recorded before that option, unless the game draws with Direct3D)
  ([wine-in-process-helpers.md](wine-in-process-helpers.md#which-games-get-it)),
  `[Helpers] Mode scaling armed` unless it draws through cnc-ddraw
  ([wine-in-process-helpers.md](wine-in-process-helpers.md#mode-scaling)),
  and `[Helpers] Quit watch armed`
  ([wine-in-process-helpers.md](wine-in-process-helpers.md#quit-watch))
- Once the launch is done or skipped, and before the wrapp is deleted, a
  disk build pointed at the game the wrapp installed is turned down with
  `installedGameNotInstaller` (`InstalledGameCheck`), as for someone who
  chooses an installed game's folder instead of its disc
  ([wrapp-build.md](wrapp-build.md#the-disk-build-step-by-step)). The Her
  download and Steam suites check the same. A ScummVM wrapp skips it: it
  holds only the copied disc, which is an installer

`RecordingEventSubscriber` captures the bus events; the assertions read it.
**The bus events are the integration contract** — when moving orchestration
code between types, every `bus.publish` has to move with it, or the flow still
succeeds while the test sees nothing.

#### Planning shards for another tool

sc doesn't run shards itself: where each runs is another tool's business
(`./run-in shards`, [below](#sharded-runs-in-slots), or by hand). It gives
the pieces, as commands of their own (`ShardPlanner`, `ShardReport`, in
`Tools/sc`):

```bash
# Which games each slot runs; :steam marks one with a Steam sign-in. Runs nothing.
./sc test integration --source disk,steam --plan-shards --slot slot-1 --slot slot-2:steam > plan.json
# In each slot, each of its runs (the plan's games and sources), writing its results:
./sc test integration <games> --source <sources> --results-json test-results/slot-1.json
# Back here, one table, failing if any game failed or a run didn't report:
./sc test results merge --plan plan.json --result slot-1=slot-1.json --result slot-2=slot-2.json
```

The plan (`ShardPlan.assign`) hands out the biggest builds first (the sizes
this Mac has recorded in `test-results/integration-sizes.json`, else a disc's
worth per disc), each to the least loaded slot, which with sizes alike goes
round-robin. Every slot is taken to have this Mac's installers (whatever runs
the shards fills each Mac's store); a game none can run is a `no Mac` row,
never dropped. Steam games go only to slots marked `:steam`. A game's Steam
and owned Big Fish tests are handed out apart from its other sources'
(`ShardPlan.split`), and all of them go to one slot (`Game.signsIn`): each
signs in to one shared account, which a run takes a game at a time, and two
slots signing in to it at once would sign each other out. A slot handed more
than one set of sources makes a run for each, one after another
(`ShardPlan.runs`), each with its own results file, and takes its `--result`
files in that order.

`sc test results merge` makes one table whose first column names each row's
slot (`ShardReport.merge`). The run fails if any game failed, any run failed,
or any game couldn't be run. A run with no results file (it never ran, or
stopped before reporting) is an infrastructure failure: its games show as
`infra failed`. Nothing is retried.

#### Sharded runs in slots

`./run-in shards` puts those pieces together on Screen Slots' slots
([dev-cli.md](dev-cli.md#run-in)):

```bash
./run-in shards 3 --host <host> --host <host2> --purpose "Full run" -- test integration --source disk,steam
```

It takes as many slots as each Mac has room for (one for each 4
performance cores not busy), sends each the copy, plans with the slots that
have a Steam sign-in marked, runs the shards at once and merges their
results; each slot's output is in `test-results/shards/<time>/`. **A Mac
whose Xcode differs from the one that built the tests can't run them**: a
test bundle loads only under the Xcode that built it, so `sc runtime check`
refuses the copy there before anything runs.

## Filtering games

`TEST_RUNNER_TEST_GAMES` (the `TEST_RUNNER_` prefix is what makes xcodebuild
forward it into the test environment) limits which games run:

```bash
# Via sc, which adds the prefix for you
./sc test integration stay-tuned

# Directly
TEST_RUNNER_TEST_GAMES=stay-tuned,blackmoor-manor \
  xcodebuild test-without-building -scheme SecondChance \
  -destination 'platform=macOS' -derivedDataPath DerivedData \
  -only-testing:SecondChanceTests/DiskInstallIntegrationTests
```

A slug that matches no game fails the "Every requested game slug names a known
game" test, rather than filtering the per-game test down to zero cases — which
would pass having run nothing.

`TEST_RUNNER_SKIP_BUILD=1` makes the suite launch-test the wrapps already in
`TEST_RUNNER_WRAPPS_DIR` (default `built-apps/`) instead of installing; `sc`
sets both for `--refresh-wrapp skip|template` and `--wrapps-dir`.
`TEST_RUNNER_PROGRESS_PATH` asks the suite to write its per-game progress as
JSON lines, which is how `sc` draws the live game table.

The table gives each game's **Build** and **Launch** times, its own work alone:
a game that waited its turn while another game built or launched has that
time in a **Waited** column instead, shown once any game waited. **Disk** is
the most its build took on disk at once, sampled every 15 s: the build's
working wrapp in `$TMPDIR` and what it has saved. `sc` keeps each game's
largest in `test-results/integration-sizes.json` (`IntegrationSizes`), which
stays on each Mac, and passes the file to the suite as
`TEST_RUNNER_SIZE_ESTIMATES_PATH`. The total Swift Testing reports for a
game's test still includes its waiting.

## WrappPuppeteer

`WrappPuppeteer` (a CLI tool wrapped as an `.app`) drives the launch-and-quit
phase. It is a **build dependency of the SecondChanceTests target**, so
`sc test` builds it for you — no separate build step. If the bundle is
missing, the launch phase is skipped and the build assertions still run.

**It needs no permissions.** It never captures or clicks another app's
windows itself: it starts the wrapp with `SECOND_CHANCE_PUPPET_DIR` naming a
private directory, and the wrapp and the game then serve their own windows on
sockets there — the wrapp its info window on `wrapp.sock`, a helper inside
the game process the game window on `game-<pid>.sock` — since a process may
capture and click its own windows without Screen Recording or Accessibility.
[wine-in-process-helpers.md](wine-in-process-helpers.md#puppet-control) has
how the helper gets into each engine and what the sockets accept. If
WrappPuppeteer happens to have Screen Recording, a failed run also saves a
full-screen screenshot, and the integration test's runs record the screen;
nothing else changes.

**With Screen Recording, a failed launch comes with a video of the whole
screen.** The integration test passes `--screen-recording <file>.mp4`, and
WrappPuppeteer, if it has Screen Recording, records the main display from
the start of its run (`ScreenRecorder`, ScreenCaptureKit into an H.264
video, at up to 30 frames a second so something that only flashes up is
caught), stopping when the run ends or after `--screen-recording-limit`
seconds (2 minutes): a launch that's fine takes seconds, and a long capture
wears a test Mac down, as screenshots do. The test attaches it to the
results when the launch fails, or passes with a warning from WrappPuppeteer
(a splash screen it no longer recognises is only seen there), as
`screen-recording-<attempt>-<slug>.mov`, and otherwise deletes it. Once the recording has stopped
WrappPuppeteer writes it again beside it as a `.mov`, in place of the
`.mp4` (which stays only if that fails), without encoding it
again (a second or so), with what happened marked as chapters and captions:
its own steps (the game's process and window found, each screen matched,
each click) and the wrapp's launch, from its launch log, each placed by the
recording's first frame, whose time it logs (`VideoAnnotator`,
`RecordingEvents`). It does so whether or not the run then fails, and at
the limit too, so a run killed later still has one. Without the permission there's no
video and a log line says so. WrappPuppeteer is signed with the development
team, so a grant in System Settings survives rebuilds.

**`--keep-recordings` keeps a launch's recording that passed.**
`sc test integration --keep-recordings` keeps every launch's recording,
passed or not; name the games to keep only theirs:

```bash
./sc test integration haunted-mansion deception-island --source big-fish-trial --keep-recordings
```

Each recording then runs for up to 5 minutes rather than 2, so a slow start
is still recording when the game's first screens come
(`TEST_RUNNER_KEEP_RECORDINGS`, `TEST_RUNNER_RECORDING_LIMIT`). A launch in a
VM has no recording to keep.

**It doesn't touch the player's saves and settings.** A wrapp keeps those in
`~/Library/Application Support/<bundle id>/`
([wrapp-launch.md](wrapp-launch.md#user-files)), which a test's wrapp, with
the same bundle id, would share with the player's. WrappPuppeteer sets
`SECOND_CHANCE_APP_SUPPORT_DIR` to an empty `data` folder in its private
directory, which the wrapp uses in place of Application Support (moving any
old layout found there, as it would the real one), so each launch starts as on
a fresh Mac: the save warning shows, and no setting the player chose changes the
test. Before, Warnings at Waverly Academy failed every run on one Mac whose
`Waverly.INI` there said to play in a window.

Its exit codes (`Packages/PuppeteerCore/Sources/PuppeteerCore/PuppetResult.swift`):

| Code | Meaning |
| --- | --- |
| 0 | passed — game launched and quit cleanly |
| 1 | failed |
| 2 | forced quit |

**A heavily loaded Mac gets a minute to ease, and the game is tested
anyway.** Before a game's build, and again before its launch, the test checks
`SystemLoad`, leaving out the test host and everything it started, so the
run's own builds don't count; while other programs keep all but one
performance core busy it waits up to a minute (ten seconds after a game that
already waited it out) for that to ease, then goes ahead whatever the load,
and lists it among the game's warnings under the table (`LoadGate`). Games
used to be held back as `overloaded` instead, but in a run sharded across
slots the other slots' games are the load, so every slot added made more
games go untested: a game slow under load is for the waits below to allow,
and one stuck for good for them to notice. `--ignore-load` skips the minute.

**A game the screen kept from the front is `locked`, not failed.** No app can
come to the front while the screen is locked (the frontmost app is then
`loginwindow`) or the display asleep, so a game launched then only times out
waiting for focus. Before each launch the test asks `ScreenState`
(`Packages/SecondChanceKit/Sources/SecondChanceKit/ScreenState.swift`), and if nothing can come to the front, records
why and moves on without launching it; the build, which needs no screen, has
still been tested. The table shows those games as `locked`,
and `sc` says to keep the Mac awake and unlocked (`caffeinate -d`) and rerun
them. If the screen locks during a game, WrappPuppeteer's wait for focus stops
at once with "Game window couldn't become active: the screen is locked". The
run itself still fails, since those games went untested.

The scenario's waits are sized for a machine with every core busy, where Wine
runs many times slower; each ends as soon as what it waits for happens, so
they only lengthen a failing run. It waits for the game's process for as long
as the wrapp's launch keeps showing signs of progress, as its loading window
judges them (CPU used, programs started: `quiet` in the wrapp's `info`,
[wine-in-process-helpers.md](wine-in-process-helpers.md#puppet-control)), and
fails once it has shown none for 600 s, or after 2400 s however it's going.
A fixed limit was wrong both ways: a Big Fish trial's copy protection has taken
12 minutes on a Mac with every core busy, still working, and the wrapp may
first spend up to 600 s waiting for Wine's desktop. Then it waits 300 s for
its window, 120 s for that window to come to the front, 180 s
for the wrapp's cursor lock to finish before the first click, 300 s
to find and click Exit and 300 s for the game to quit. The wait for the
window ends early if the game's process exits first: after 10 s more to see
whether the same exe starts again (a launcher stub, such as Steam's DRM, can
re-launch it), the run fails with `<exe> exited before showing a window`
rather than waiting out the 300 s. A zombie (exited, not yet reaped) counts as
exited (`ProcessControl.isAlive`). The phases' limits are bounded together
by `--max-runtime` (2700 s, `AppPuppetRunner.maxRuntime`): a run still going
then fails, killing the wrapp, so a wedged game can't hold up the whole
integration run, and the test gives up waiting for WrappPuppeteer two minutes
after that. Before it does, it samples its own threads for 3 s and logs its
main thread's stack, so a run stuck in a step of WrappPuppeteer's says which
(the whole sample is in its temporary folder, named in the log). Reading
the screen's text (Vision, `TextRecognizer`) is given 180 s a time, as one
read once never returned and held a run until `--max-runtime`: a read that
runs out finds nothing, so the step waiting on it fails as it would on a
screen without the text, and after two in a row the run stops asking.
It normally takes a second or two, but over two minutes on a busy Mac when
Vision's models have to be compiled for the Neural Engine first, as they are
for each user, and again once macOS has deleted them. So a test with `text`
needles reads a picture of its own before it launches the program
(`TextRecognizer.prepare`), and that time is never the program's. Should
macOS delete the models during the run, what a look at the screen takes
beyond 10 s isn't counted against the stage's `timeout`, up to 6 minutes a
stage (`StageClock`): the timeout is how long the program has to show its
screen, and WrappPuppeteer wasn't looking.

**macOS deletes those compiled models when the disk is nearly full**, and a
process that had already looked them up can't read text again: every read
fails with `e5rtError(…, 13)`, whichever compute device is asked for. A new
process compiles them afresh, so after a failure WrappPuppeteer reads each
picture in a new process of itself (`--answer-text-query`), and logs that
it's doing so.

**A failed run catches what the wrapp and the game were doing before it
force quits them** (`FailureCapture`): 3 s of each one's stacks (`sample`),
then the wrapp's own diagnostics bundle (SIGUSR1), waited for up to 45 s.
The test attaches the stacks and the bundle's summary, and names the
bundle, which stays in the slot's `~/Library/Logs/SecondChance/diagnostics`.
Without it, a wrapp that stopped answering left no sign of why. A
scenario that fails leaves the wrapp and the game running for this, and
the run ends them once it's done: the scenario once ended them itself, so
the capture found them gone, as it did a Lost Queen frozen at its menu.

**A wrapp that freezes fails the test, saying so** (`WrappHeartbeat`). The
wrapp answers `info` on its socket from its main thread, so one that goes
45 s without answering is stuck for good: WrappPuppeteer asks every 5 s
while it waits for the game's process, window and fullscreen Space, and
again whenever a wait or the scenario fails. A frozen wrapp is caught as
above and force quit, and the test fails with "The wrapp froze", not as
the wait it was in: a freeze is a fault to find, so it isn't launched again.
Wrapps hosting a game's windows have frozen this way a moment after showing
them, about once in fifty launches of a sharded run.

WrappPuppeteer writes its exit code to the file the test names
(`--exit-code-file`), as the test, which launched it through LaunchServices,
isn't its parent and can't read its exit status; no file reads as a failure. The wrapp's "save
regularly" warning counts as dismissed only once the wrapp says it has gone
(the window itself stays up, showing a loading message, until the game has
loaded); if the wrapp's click on the button doesn't take, it confirms the
warning directly, and WrappPuppeteer logs that. Once the game's window is up, the window itself must
close within 30 s, or the run fails: the wrapp closes it when it sees the game
start, so one still open means the wrapp missed the game, and players would
have "Loading…" over the game until they quit. This is checked before the
focus wait, since a wrapp that missed the game never brings it to the front
either, and the focus failure would hide the cause. When the game never
comes to the front, or no Exit button or logo turns up in time, the
scenario logs the windows on screen and saves a capture of the game window to
`/tmp` (`game-window-detected-window-*.png` once the game is up,
`exit-not-found-window-*.png`), naming it in its log — plus a full-screen
screenshot (`game-not-focused-screen-*.png`, `exit-not-found-screen-*.png`, …)
if it happens to have Screen Recording, or a log line saying it doesn't. The
integration test attaches each screenshot logged (a `📸` line) to the run's
results, as `screenshot-<attempt>-<slug>-<file>.png`, since `/tmp` doesn't
outlast a restart of the test Mac. The per-attempt captures, deleted as they are
analysed, are of the game window alone, captured by the game: a notification
or another app in front of the game can't reach the OCR, and once the game
has closed its window there is nothing to capture, rather than "Exit" in
whatever app was behind it. Positions found in a capture are window points
(its pixels over its scale), clicked by the game in its own window, so the
display's shape — a notch, the window's position — never comes into it. The
game's fullscreen state comes from the game too. A failed run logs
`WRAPP_PUPPETEER: run_failed: <reason>`, and writes it in its result
([below](#reading-a-runs-result)), which the integration test quotes in its
failure. A click that can't land because the game has already
gone, before the run has clicked anything that ends it (a splash screen, or
the menu's Quit itself), fails the run: "The game quit by itself before it
could be clicked". Waiting for the game to exit would otherwise take that for
its Quit working, as it did when The Deadly Device on Wine 11.22 quit by
itself just as its Quit was about to be clicked.

WrappPuppeteer always starts a new instance of the wrapp, and kills any
instance of the same bundle ID still running first. LaunchServices would
otherwise hand back that one: a wrapp left on its "Game Crashed" window by an
earlier run was once "launched" again an hour later, and the run timed out
waiting for a game it never started.

Its force-quit is firm only when it has to be. `forceTerminate()` sends
SIGTERM, which a wrapp takes as Cmd-Q: it ends the game, waits for Wine to
finish, and kills Wine itself after 15 s. WrappPuppeteer gives it 20 s, then
sends SIGKILL. It then ends what the wrapp left of its engine, which is
usually nothing: Wine's session gets 5 s to finish, then `wineserver -k`,
then `-k9`, and ScummVM gets SIGTERM, then SIGKILL after 5 s. Anything still
running from the wrapp's own engine is then killed. All of this touches only
that wrapp's processes, never other Wine or ScummVM on the Mac, because other
games may be building alongside. Only when WrappPuppeteer is itself stopped
does it kill straight away.

**It goes when the test that started it goes.** Started through
LaunchServices, WrappPuppeteer's parent is launchd, not the test, so stopping
a run (Ctrl-C) or a crashed test host used to leave it —
and the wrapp it was driving, Steam and all — running. The test passes
`--parent-pid <its own pid>`, and WrappPuppeteer kills what it launched and
exits once that process has gone.

### Core and the scenario runner

The game draws its menus with DirectX inside Wine (or with ScummVM), so there
is no accessibility tree to query: WrappPuppeteer finds things on screen with OCR
and template matching and clicks by coordinates. It is split in two, and the
dependency only runs one way:

- **`Packages/PuppeteerCore`** (a local package, so its matching can be tested
  with `swift test`, in `Tests/PuppeteerCoreTests`) — reusable automation with no knowledge of Nancy
  Drew, wrapps or engines: the control-socket client (`InProcessControl`,
  over `Packages/PuppetProtocol`, the one definition of the control sockets'
  requests and replies, which `sc puppet` uses too and PuppeteerCore
  re-exports),
  OCR (`TextRecognizer`), template matching (`TemplateMatcher`) and screen
  fingerprints (`ImageFingerprint`) (these three a package of their own,
  `Packages/PictureMatching`, re-exported, so `sc puppet` matches needles with
  them without PuppeteerCore's dependencies), checking a picture's bars
  (`PictureFrameCheck`), recording a window (`WindowRecorder`),
  window listing (`WindowFinder`), focus (`FocusDetector`), processes
  (`ProcessControl`, `ProcessFinder`, `ProcessCleanup`), the click ring
  (`InputAutomation`), the optional full-screen screenshot (`ScreenCapture`)
  and exit codes.
- **`WrappPuppeteer/`** — everything specific to driving a wrapp's program:
  - `Run/`: launching the wrapp and bringing its program up — the save
    warning, its window found, in front and fullscreen or not — then its
    test's scenario, and seeing the program end (`ProgramRun`), the program
    up and what every part of a run does with it (`Session`), what
    happened, for its result (`RunJournal`), whether the wrapp still
    answers (`WrappHeartbeat`), and what a failed run catches before it
    force quits (`FailureCapture`);
  - `Scenario/`: running the scenario's stages (`ScenarioRunner`), its
    actions (`ScenarioRunner+Actions`), the menu check (`MenuCheck`) and
    goals that don't need the window (`GoalWatch`);
  - `NancyDrew/`, named for the games it was first written for though little
    in it is theirs now: reading the wrapp's `AppSettings.plist`
    (`WrappSettings`) and mapping its engine to process names, kill commands
    and a focus strategy (`Wrapp`); the wrapp's "save regularly" window
    (`InfoWindow`); reading the program's test from its bundle (`TestData`);
    finding a scenario's `text` and `region` needles (`MainMenuScreen`) and
    its `screen` ones (`SplashScreen`).

What it looks for and what it does when it sees it are data, not Swift
([needles](#needles), [scenarios](#scenarios)), read by the builder
package (`Packages/WrappBuilder/Sources/WrappBuilder/Testing/`), which knows
bundles and modules but no game.

Core never names a game. When a game-specific fact would make a utility work
better, Core takes it as a parameter and the scenario supplies it — for
example the quit-button search is narrowed by the quit button's needle
(`region:` in `needles/quit-button.yaml`, made a `TemplateMatchOptions` by
`MainMenuScreen.matchOptions`), which limits the search to the bottom-right
corner, sizes the template relative to the screen, and uses red-emphasis
greyscale because the button is red. Called
without options, `TemplateMatcher` searches the whole screen at the template's
own size. Its coarse pass steps across the screen in strides that grow with
the capture's width, over copies of the screen and the template blurred by
half a stride. Unblurred, a button drawn with thin lines, such as White Wolf's
quit button scaled up from 800×600, matches only within a few pixels of its
place, and the stride steps over it; the fine pass compares the originals.

The scenario clicks Exit, then parks the cursor at the left edge with a real
mouse-move event — the game draws its own cursor, and left over the button it
hides the label from the next OCR pass. If the game is still on the menu, it
clicks Exit again — where OCR finds it, or, when it can't (a game too busy to
act on the click may not have moved its drawn cursor either), every 3 s where
it was last found.

**The first click must reach the game.** A DirectDraw game draws through
cnc-ddraw, which swallows the first click in its window unless the wrapp's
cursor lock has already got it to take the cursor
([wine-in-process-helpers.md](wine-in-process-helpers.md#cursor-lock)). A
Direct3D game, which never goes through cnc-ddraw, isn't checked; WrappPuppeteer
reads which a game is from its `.exe`, as the wrapp does. Before
its first click — on a splash screen or on Exit, whichever comes
first — the scenario waits for the cursor lock to finish (up to 180 s) and asks
the game whether it holds the cursor. If it didn't, and does within 3 s of the
click, that click is what cnc-ddraw locked on, and the run fails with "The
game's first click was swallowed" and a `first-click-swallowed-*.png` capture.
A splash screen needs this check: any click skips it, so a swallowed click there would
look like a working one, and would lock the cursor in time for Exit. The
re-clicks on Exit are for a game too busy to see a click, not for this.
To see the check catch it, switch the cursor lock off for the wrapps the test
starts — they are launched through Launch Services, so it goes in the GUI
session's launchd environment, `launchctl setenv SECOND_CHANCE_CURSOR_LOCK 0`
(run in that login, not over SSH), and `launchctl unsetenv` afterwards —
and test a DirectDraw game.

Each click shows a blue ring where it landed (the click itself is the game's;
the ring is WrappPuppeteer's own window, at the point's position on screen).
Over a game in native fullscreen that needs two things: WrappPuppeteer runs
as an accessory app, since macOS keeps a regular app's windows out of another
app's fullscreen Space, and `InputControl.showClick(at:)` turns the main run
loop for the ring's fade, since the scenario otherwise only sleeps and AppKit
would never draw the ring.

To check the vision code without launching anything, run it against a saved
screenshot — this needs no permissions:

```bash
DerivedData/Build/Products/Debug/WrappPuppeteer.app/Contents/MacOS/WrappPuppeteer \
  --analyze path/to/screenshot.png
```

`FIND_IMAGE_EXTRA_DEBUGGING=true` makes the template matcher write heatmaps
and search-region/match overlays next to the screenshot. Add
`FIND_IMAGE_DEBUG_PROBE=x,y` (screenshot pixels) to also score the template at
one position and save the images compared there.

### Needles

A **needle** (openQA's word) is something the scenario looks for on the
game's screen, found by its **tags**: a `<name>.yaml`, beside `<name>.png`
for an image. Three kinds:

- `screen`: the whole capture's fingerprint against an image's, as the
  splash screens below are (`SplashScreen`).
- `region`: an image matched in part of the screen, as the quit button is
  (`region: { search, height-fraction, scales, grayscale }`, for
  `TemplateMatcher`). Each look slides the image over the `search` area, so
  keep that to around where it shows: the whole screen costs several times
  as much (2.6 s a look rather than 0.45 s for Icy Tower's logo), and each
  extra entry in `scales` a whole search again. `height-fraction` sizes the
  image to the screen, so one scale is usually enough, and the screen's
  resolution makes no difference (a Retina capture is searched in wider
  steps). `sc bundle check` warns about a needle that searches more than
  half the screen or at several sizes (`Needle.searchWarnings`).
  `TemplateMatcher` is built optimised even in a Debug build (its
  `Package.swift`): the integration tests run WrappPuppeteer's Debug build,
  where unoptimised Swift took 14 s for the same narrow look, and 91 s for the
  whole screen.
- `text`: strings read off the screen by OCR, the first found winning:
  "Exit Game" or "Quit", and "interactive" for the Her Interactive logo.
  A line need only hold the string, unless `whole-line: true` (it must be
  all of the line: a box's Load button, not its "Load Game" title) or
  `whole-word: true` (it must be words of their own, with no letter or digit
  beside it, and the click goes to them rather than the line's middle: the
  quit question's No, which OCR reads with its neighbour and their ornaments
  as "& NO & CANCEL" on a 2560x1440 screen).

`click: { x, y }` says where to click what matched, as fractions of it (of
the picture, for a `screen` needle); without it, its middle. A folder's
`defaults.yaml` describes every image in it with no file of its own, which is
how the splash folders say "a screen tagged `splash`, clicked 8% in from its
top-left corner" once.

A game's needles are its bundle's `tests/needles/`, then the needles of the
module its scenario is in (`Modules/nancy-drew/needles/`). A bundle's needle
replaces the module's of the same name, and every other is added: Scarlet
Hand's `exit-text.yaml` clicks its Exit at the label's top edge, where its
hotspot is (`click: { x: 0.5, y: 0 }`), and every other game uses the
module's. Within a tag, a `text` needle found wins over a `region` one.
WrappPuppeteer reads them from the source tree when it runs from a build
inside it, so one just made is used without rebuilding, and otherwise from
the copies of `Bundles/` and `Modules/` in its bundle (`TestData`).

`sc puppet name` cuts one from a game being driven by hand, and `sc puppet
screen` says which a screen matches, with the same matching
([dev-cli.md](dev-cli.md#named-screens-needles-and-locators)).

### Scenarios

A **scenario** is a set of handlers rather than a list of steps: each waits
for a tag and says what to do when it shows, and on every look at the
game's window they are tried in order. The quit test is the nancy-drew
module's `scenarios/quit-from-menu.yaml`, which every game's manifest names
(`tests: { scenario: "nancy-drew/quit-from-menu" }`):

```yaml
goal: "program-ends"
timeout: 300
handlers:
  - { id: "main-menu", when: "quit", repeat-where-last-seen: 3, do: [{ check: "menu" }, "click", "expect-end"] }
  - include: "nancy-drew/splash-screens"
```

and the splash screens' handlers it includes are a **fragment**, the
module's `scenarios/fragments/splash-screens.yaml`, which any scenario that
starts from a launch includes rather than copies:

```yaml
parameters:
  splash-retry: 2
  blank-start-takes-click: false
handlers:
  - { id: "black-start", when: "blank", if: "blank-start-takes-click", retry-after: "${splash-retry}",
      do: [{ click: { x: 0.2, y: 0.12 } }] }
  - { id: "splash", when: "splash", retry-after: "${splash-retry}", do: ["click"] }
  - { id: "her-logo", when: "her-logo", once: true, do: ["click"] }
```

A fragment's parameters join the scenario's, which a bundle sets alike; a
fragment can include another. The needles its handlers wait for come with it
from its module (the splash screens, for a bundle's own scenario that
includes them), but none of that module's others. Where it's included matters only among the
handlers read off the screen, which run in order: the Her logo's "interactive"
can show on a menu too, so its fragment goes after the menu's handlers.

**A scenario can go in stages**, each with its handlers, its own goal
(`until:`) and timeout (or the scenario's), the next stage's handlers taking
over once it's reached, each starting afresh:

```yaml
timeout: 300
stages:
  - id: "to-menu"
    until: { after: "load-game" }
    handlers:
      - { id: "load-game", when: "load-game", do: ["click"] }
      - include: "nancy-drew/splash-screens"
  - id: "load"
    until: { log: { store: "wine-documents", path: "Game/Debug.LOG", matches: "LOADING SCENE ([0-9]+)" } }
    handlers: [...]
  - id: "quit"
    handlers: [...]
```

- **Goals**: `{ seen: <tag> }` (a needle with the tag found on the window,
  before the stage's handlers act on that look), `{ after: <handler> }` (that
  handler has acted), `{ log: { store, path, matches } }` (a line added since
  the stage began to a file in one of the program's stores matches the
  regular expression; its first group, if it has one, is the scene the
  program says it loaded, which the run's result keeps), `{ file: { store,
  path } }` (a file in a store matching the glob was made or changed since the
  stage began) and `program-ends`, the last stage's, which it has without
  saying. A scenario without `stages:` is one stage, `main`, whose goal can
  only be `program-ends`. A stage that times out fails the run with what it
  was waiting for: "The scenario's load stage didn't get as far as …".

- **Handlers on whole screens first.** One whose tag has `screen` needles,
  or that waits for `blank` (a capture with nothing on it), is tried in
  milliseconds; the first that acts ends the look. The rest share one read of
  the window (OCR and template matches together) and each acts on what was
  found, in order.
- **Actions**: `click` (the needle's click point), `{ click: { x, y } }` (a
  point of the window), `{ check: "menu" }` (the picture's bars, and
  switching away and back, below), `expect-end` (the click before it
  should end the game: once it has, only that handler runs again),
  `{ type: "SC TEST" }` (type text, a key for each character, 120 ms
  apart, as into a box asking for a saved game's name; a character no key
  types is refused when the scenario is loaded),
  `{ key: "escape" }` (press keys, in the
  [key notation](wrappfile.md#key-sequences), checked when the scenario is
  loaded: each press held 150 ms, the steps in turn and a `*N` step's presses
  one at a time, each waiting until the picture changes, up to 10 s, so a
  key isn't lost while a screen it opened is still coming up; a `:hold` step
  is held by the helper, repeating; a `wait=` between two presses, or a
  `gap=` first, waits that long there instead of for the picture, so
  `{ key: "escape wait=0 escape" }` is two Escapes back to back and
  `{ key: "gap=300ms down down return" }` walks a menu without stopping
  to look; before each press the game must be in front, as a key reaches
  only the app that is, so if something else has come in front meanwhile,
  such as a build's installer starting beside the test, the game is
  brought back and the handler starts its keys again from its screen),
  `quit` (ask
  the program to quit as its app's Quit does, and expect it to end) and
  `expect-sound` (listen, 3 s at a time, until the program is heard, a 0.1 s
  window above -60 dBFS, and fail the run if it isn't within 15 s; each
  listen's levels go in the log, `🔊`). The sound is measured inside a Wine
  game's process by its helper
  ([audio levels](wine-in-process-helpers.md#audio-levels)), so it needs no
  permission and hears nothing else on the Mac; ScummVM and DOSBox games
  can't use it yet. The wine module's `starts-and-quits` listens on the
  first screen before it quits when a bundle sets `sound: true`, as Icy
  Tower's does, whose title screen plays its music. `{ quit: <n> }` presses
  the app's Quit that many times, for a launch whose first Quit only asks:
  each Quit but the last must leave the program running a second later (a
  run fails if the first Quit ends it), and after the last it must end
  within the usual bound, which allows for confirm keys pressed in turn, 2.5 s apart. The wine module's `starts-and-quits` takes the
  count from its `quits` parameter, 1 unless a bundle says otherwise: 2 for
  a launch whose first Quit only asks (`--wine.quit-confirm-key`,
  [wine-in-process-helpers.md](wine-in-process-helpers.md#quit-watch)), as
  Icy Tower's does. A key action's
  keys may be a parameter (`"${first-key}"`). The wine module's
  `starts-and-quits` presses a bundle's `first-key` before it quits (a first
  screen that waits for a key). For a program that ignores ⌘Q and quits only
  from its own menu, its `quits-with-keys` presses the bundle's `first-keys`
  on its first screen (`running` needles), then, once its `menu` needles
  show, its `quit-keys`, and expects it to end; a screen still showing 6 s
  after its keys gets them again (the program wasn't reading the keyboard
  yet). Iji's are `escape` at its windowed-or-fullscreen prompt, then
  `up return*2` at a main menu that shows by itself after a minute's
  loading, which no key skips.
- **`retry-after`** is how long a screen still showing after its handler
  clicked it waits before another click (a whole-screen handler's, when the
  picture hasn't moved on; one read off the screen acts on nothing found for
  that long after it acted, as a box it opened may still show its button);
  without it a handler read off the screen acts on every look its needle is
  found; **`once`** runs a handler once;
  **`repeat-where-last-seen`** clicks where its needle was last found when
  it isn't found this time, after that many seconds, but not after a
  `check` has sent the run to look again (the picture framed wrongly, or
  just switched back to), when it must be found again; **`if`** names a
  parameter that must be set: `true`, or any value but `false` or nothing.
- **Parameters** are the scenario's `parameters:`, which a bundle's
  `tests.parameters` set: Secrets Can Kill Remastered's
  `blank-start-takes-click: true`. A parameter the scenario doesn't have is
  refused.
- **Launching and quitting are WrappPuppeteer's**, as are the save warning,
  the first-click check and the checks a handler can ask for; a scenario
  only says what to wait for and do in between, and when each stage is
  done.
- **The window the game must end up in** is the bundle's `tests.window`,
  which WrappPuppeteer holds it to (`ProgramTest.window`): `fullscreen`, it
  must reach a fullscreen Space, or `windowed`, it must stay out of one,
  checked for a few seconds once its window is up. Every Nancy Drew bundle
  says `fullscreen`, as do Lure of the Temptress and Tyrian 2000, and
  LaserTank, Iji, Icy Tower and SkiFree `windowed` (Icy Tower starts in a
  window unless its saved settings say fullscreen, and a test starts with
  none). A bundle that says neither is expected fullscreen unless its
  launch keeps it windowed (`--wine.window=windowed`).

A program with no menu to quit from uses its engine module's
`scenarios/starts-and-quits.yaml` (the wine, scummvm or dosbox module's):
when its bundle's `running` needles show, it quits. SkiFree's is
the text on its slope ("Start", "Chris Pirih"), Lure of the Temptress's the
word under Revolution's logo. The scummvm module's first clicks **Start
anyway** on ScummVM's warning that a game isn't fully supported (every
Director game), the module's own `unsupported-warning` needle: the warning
is kept for the player, so they know to save often.

An edition with another title screen adds a needle under the same tag, and
leaves the scenario alone. Handler patches by id aren't written yet; they
come when a game first needs them. A program whose test can't be the
module's with its own needles and parameters has a scenario of its own, in
its bundle's `tests/scenarios/`, named `./<name>`.

### Tests and tiers

**A program can have more than one test.** Its manifest's `tests.scenario`
is its **menu test**, `menu`, which every program has: launch, get to the
menu, quit. `tests.runs` lists the rest, each with an id, a scenario, the
**tier** of integration runs it's in, its parameters and the saved games it
starts from:

```yaml
tests:
  scenario: "nancy-drew/quit-from-menu"
  window: "fullscreen"
  runs:
    - id: "play"
      scenario: "nancy-drew/play-from-save"
      tier: "play"
      fixtures: { cd: "after-lodge", her-windows: "after-lodge", steam: "after-lodge-steam" }
      parameters: { save-name: "SC TEST" }
```

- **Tiers**: `smoke` (the default, which the menu test is in) and `play`.
  `sc test integration --tier play` (or `all`) launches each game again for
  each of its tests in that tier once its menu test has passed, on the same
  build; the default, `smoke`, runs only the menu test. A test that fails
  after the menu test passed reads as a game that starts but can't be played
  (`IntegrationTiers`).
- **Every edition is tested** that has a fixture: `fixtures` maps edition ids
  (or `*`, any) to the fixture each starts from. One fixture serves the
  editions whose builds take the same save; an edition with none skips the
  test. A Big Fish free trial (`--source big-fish-trial`) runs only the menu
  test: it's built as the full game's edition, but stops partway into the
  game, and after a few launches.
- **Each launch starts as on a fresh Mac**, with only its fixture laid in, so
  one test never sees another's saves.
- `sc bundle check` reads every run as a launch would: its scenario,
  fragments and needles, and its fixture for each edition named. Only the
  check does (`ProgramBundleLoader`'s `checkTests`): loading a bundle for a
  build leaves its tests alone, as Second Chance's copy has no fixtures.

### The Nancy Drew play tests

The nancy-drew module has a play scenario for each of the interfaces Her
Interactive's games have had. Each loads the fixture through the game's own
menus, waits for the scene it was saved in, does one thing there and waits
for where it leads, saves again and sees the file written, then quits:

| Scenario | Interface | Games so far |
| --- | --- | --- |
| `play-from-save` | A bar below the picture with Load (a folder) and Save (a floppy) beside the red quit button; saves named in a box | White Wolf, Warnings at Waverly Academy |
| `play-from-save-named` | A title menu whose Load & Save Game lists saves by name, with a "Name Your Game" box; MENU on the bar | Danger by Design |
| `play-from-save-named-pictures` | `play-from-save-named`'s menus, in a game whose scenes no log names (it reads its `.ini` only from its own folder) | Last Train to Blue Moon Canyon |
| `play-from-save-classic` | A title menu whose Load & Save Game has seven rows of Load and Save; MENU beside the picture | Treasure in the Royal Tower (ScummVM) |
| `play-from-save-box` | A title menu with LOAD GAME; MENU down the side of the bar opening a box of SAVE GAME, LOAD GAME and MAIN MENU; scenes logged by no line | Tomb of the Lost Queen, The Deadly Device |

The module's needles find what every game of an interface shares (the bar's
buttons by the quit button beside them, `bar-load` and `bar-save`; the boxes'
Load and Save, whole-line `load-confirm` and `save-confirm`; the fixture's
save by its name, `fixture-save`). A bundle adds where its fixture is and
what to do there:

- **`play-from-save` and `play-from-save-named`** wait on the game's own scene
  log: a fixture keeps the game's `.ini` beside its saves with
  `DebugOutput=1`, which these games read from there, and they write
  `Debug.LOG` (or `debug.LOG`) beside the saves, a `** LOADING SCENE <id>` line
  for each scene. The bundle's parameters name the log, the line on arriving
  (`arrives`) and on acting (`acted`), and the file saving writes
  (`new-save-file`); its `act` needle is a `screen` needle of the saved scene,
  clicked where acting is. `play-from-save-named` takes `closes-after-act:
  true` and a `close-act` needle when acting opens something (a journal) to
  close before the menu.
- **`play-from-save-classic`**, **`play-from-save-box`** and **`play-from-save-named-pictures`** go by pictures: an `arrived` needle of the
  saved scene, clicked where acting is, and an `acted` needle of where it
  leads, clicked on MENU. Its parameter `save-file` is the file saving in the
  first row writes (`play-from-save-box`'s, `new-save-file`, the file a save
  under the new name writes).

A game none of these fit has a scenario of its own in its bundle
(`tests/scenarios/play.yaml`, named `./play`), on the same lines.

Leave the fixture's `.ini` without its `[SystemInfo]` section, which names the
Mac it ran on, and keep its other settings as the build made them (an LCD
game's `WindowMode=2`).

### Fixtures

**A fixture is saved games a test starts from**, in the bundle's
`tests/fixtures/<id>/`: a folder for each of the program's stores holding
what goes in it, as the wrapp keeps it in `stores/app/<store>/`, and
`fixture.yaml` saying what it is:

```text
Bundles/nancy-drew/white-wolf/tests/fixtures/after-lodge/
  fixture.yaml
  wine-documents/
    The White Wolf of Icicle Creek/
      <the saved game's files>
```

```yaml
description: "In the lodge's lobby, just after arriving, the first conversation over"
save-name: "SC TEST"                 # as the game lists it
scene: "2310"                        # the scene it loads into, where the game logs one
difficulty: "senior"
made-by: "played by hand from a new game"
made: "2026-11-28"
made-with: { edition: "cd", program: "Game.exe", sha256: "…" }
```

WrappPuppeteer copies each store's folder into the launch's own app support
folder before it starts the wrapp (`Fixture.lay`), where the wrapp mounts the
store. Fixtures travel in WrappPuppeteer's copy of `Bundles/`, never to
players: Second Chance's build leaves them out of its own copy (its "Leave
Test Fixtures Out" build phase). `made-with` names the program file a fixture was made with and its
hash, so one made on the disc's build isn't taken on trust for Steam's
patched one: check an edition loads it before naming it in `fixtures`.

**Make fixtures by playing.** Saves found online have no licence, so every
fixture is one we made: in a puppet session, play to the point (or set it up
with the game's own developer tools, then save as a player would), and copy
the save out with `sc puppet fixture` ([dev-cli.md](dev-cli.md#fixtures)).
Leave out settings files the game writes for itself, such as a game's `.ini`
beside its saves, unless the test needs one of their settings: the menu and
fullscreen checks depend on them.

**Never remake a fixture to make a failing test pass** without finding out
why it failed: a save that no longer loads after a change of engine is
exactly what these tests are for.

### Trying a scenario

`sc test scenario <program>` runs a program's test on its wrapp in the wrapps
dir as it is, as the integration test's launch would, with no xcodebuild test
run and no build: WrappPuppeteer reads the scenario, needles and fixtures
from the checkout, so an edit is tried in seconds plus the program's launch.

```bash
./run-in --purpose "White Wolf's play test" -- test scenario white-wolf --test play
./sc test scenario white-wolf --test play --record /tmp/frames   # its window, four frames a second
```

It takes the screen, so run it in a slot. It says how each stage went, and
fails with the stage the run failed at.

**Checking needles needs no game.** `WrappPuppeteer --check-frames <program>
<test-id> <frame.png|dir>…` says, for each saved frame (a puppet session's
`shot`, a recording's frames), which of the test's tags it shows (each its
handlers or goals wait for), how near the nearest `screen` needle is, and
where each would be clicked, as a run finds them:

```bash
WP=DerivedData/Build/Products/Debug/WrappPuppeteer.app/Contents/MacOS/WrappPuppeteer
$WP --check-frames waverly-academy play .run/puppet/slot-1/wa/shots/
```

A puppet session's shots show the fullscreen window's title bar, which a
test's captures don't: crop it off a frame before making a `screen` needle of
it (`sips -c <h> <w> --cropOffset <y> <x>`), then `--make-splash-reference`.

### Reading a run's result

WrappPuppeteer writes what a run came to as JSON to the file `--result-file`
names (`ProgramTestResult`): its outcome (`passed`, `failed` or
`forced-quit`) and why, the program, test and scenario, each stage with
whether it was reached and how long it took, the stage and handler it failed
at, the last scene the program said it loaded, its warnings and the captures
it kept. The integration test judges a launch by it and attaches it
(`wrapp-puppeteer-result-<attempt>-<slug>.json`); a launch through
`--launcher`, or by a WrappPuppeteer from before results, is judged by its
log's `WRAPP_PUPPETEER:` lines instead.

### Splash screens

Before its main menu a game shows a few screens a click skips: a black
screen while it starts, the Her Interactive logo (still, or the animated
magnifying-glass intro of the later games), the game's title card, and in
some games an intro animation (Ghost of Thornton Hall's runs 28 s). Waiting
them out cost tens of seconds a game, so the scenario clicks past them.

It looks for them from the moment the game says its window is in its
fullscreen Space (which it says once the move there has finished), with no
settling time once the window is focused. Each attempt's capture is first
compared with the game's splash screens (`SplashScreen`), which takes
milliseconds; only a capture that isn't one goes on to the OCR for Exit, which
takes most of a second. A splash screen is clicked near the top-left corner of
the game's picture, where no game's menu has a button, so a menu wrongly
taken for one comes to no harm.

A splash screen is clicked as soon as it's seen. The screen moving on is the
sign the click took, so one still up — the same picture as the one clicked —
is only clicked again 2 s later, as a retry: some take a click only once
they've finished appearing (`retry-after`). None is clicked once Exit has been, and a capture
that isn't clicked still goes to the OCR, so a menu wrongly taken for a splash
screen still has its Exit found. The Her Interactive logo is also still
clicked where OCR reads "interactive", which catches it in a game with no
references.

Clicking past them only saves time: a game whose splash screens go
unrecognised still reaches its menu once they've played, so that doesn't fail
it. But a run that reaches the menu without having recognised any of the
game's recorded splash screens says so, as a warning
(`WRAPP_PUPPETEER: warning: No splash screen was recognised…`). One
recognised while the click waited on the cursor lock counts, though another
handler, such as the Her logo's text, clicked it in the end. The
references may no longer match the game. A launch whose first look at the
screen came after its intros had played isn't warned about: the warning needs
more than a handful (`unrecognisedLooksAllowed`, 5) of unrecognised pictures,
not blank screens, before the menu, as any launch shows a few (the Her logo,
the menu fading in) and a splash screen left unrecognised shows many. The test attaches each warning
(`warning-<source>-<slug>.txt`), and the launch's screen recording, which
shows what the game showed instead, and `sc` lists them under its table, passed
or not, so one that starts appearing gets noticed.

**In a DirectDraw game the cursor lock decides how soon that is.** The first
click must not come before the wrapp's cursor lock has finished (see above),
a quarter of a second after the window reaches its fullscreen Space — about
2 s after it appears, while the Her Interactive logo is still up. While the
lock is still working the scenario doesn't click at all, and captures again
instead, so a click never lands on the screen that replaced the one it was
meant for. The Direct3D and ScummVM games have no lock to wait for.

From the game's window appearing to the Exit click took 3.3–13 s across all
33 games, 4.1 s for half of them, where waiting out the screens took up to a
minute (Labyrinth of Lies' and Sea of Darkness's intros run 50 s).

**A black start can take a click too.** Secrets Can Kill Remastered from disc
is black for its first five seconds, then shows its logo and title card for
fifteen more. A click in the black skips the lot: its menu came up 4.4 s in,
against 28.6 s unclicked. A game whose bundle sets
`blank-start-takes-click` has a black capture clicked as a splash screen is,
again every 2 s while it stays black. Whether a game's black start takes a click is found with
`--record-click-at` (below); one whose splash screens come within a second or
two gains little.

A screen is recognised by its **fingerprint** (`ImageFingerprint`): the dark
bars around the picture are trimmed off, so the display's shape doesn't
matter, and what's left is shrunk to a 24×18 grid of colours; two
fingerprints' distance is the mean difference per channel. A row or column of
the capture only counts as picture when 15% of it is bright: a game's own
cursor, or a line along the window's edge, can be out in a bar, and shouldn't
stretch the picture to the window's edge. A capture within
`SplashScreen.matchDistance` (0.08) of one of the game's references is that
splash screen. Across recordings of 31 games, no menu came nearer than 0.134
to any reference its game is matched against, and every game had a splash
screen recognised within its first six seconds.

The references are `screen` needles tagged `splash`: the nancy-drew
module's `needles/splash/splash-any-<what it shows>.png` for the screens
many games share — the Her Interactive logos and intro, the glowing "Nancy
Drew", and Big Fish's logos ("A New Game Every Day!" on blue, "Where the
world goes to play!" on white), on their own or above Her Interactive's,
which Big Fish's editions open with — and a game's bundle's
`tests/needles/splash/splash-<game slug>-<what it shows>.png` for its own,
mostly title cards. A game is matched against its own and every `any` one.
A new `any` one changes the module, so raise its release
([modules.md](modules.md)). Each is a recorded frame with its bars
trimmed, 160 pixels wide. An animated screen needs a reference for each look
it has long enough to be caught in.

The later games' intros end on the game's title over a background, which the
menu then adds a thin bar of text to; those frames are too close to the menu
to tell apart, and have no reference. The earlier screens each last several
seconds, so a click lands on one of them. To add or redo a game's:

```bash
WP=DerivedData/Build/Products/Debug/WrappPuppeteer.app/Contents/MacOS/WrappPuppeteer

# Record the game starting: its window from when it's fullscreen, four frames
# a second, named by milliseconds since the window appeared. Nothing is
# clicked, so the game plays through to its menu. Run it where a wrapp may
# take over the screen.
$WP "built-apps/Nancy Drew - <game>.app" --record /tmp/rec --record-seconds 60

# Make a reference from a frame partway through each splash screen
$WP --make-splash-reference /tmp/rec/004960.png \
  Bundles/nancy-drew/<slug>/tests/needles/splash/splash-<slug>-her-logo.png

# Check every frame: SPLASH, the nearest reference and its distance, and
# anything light where the bars beside a 4:3 picture should be
$WP --classify <slug> /tmp/rec

# What a click skips: click the picture 1.5 s after the window goes
# fullscreen (a comma-separated list for more), and see when the menu comes
$WP "built-apps/Nancy Drew - <game>.app" --record /tmp/rec-click --record-seconds 40 --record-click-at 1.5
```

Some of the splash frames should say `SPLASH`, early on, and every frame from
the menu on should not, with room to spare. A new `any` reference needs
checking against every game's recording, since every game is matched against
it. `--record` also works on a normal run
(without `--record-seconds`), to see afterwards what each click did. The
record directory's path must not contain spaces: the game's control socket
takes the path a capture is saved to as one word.

### Switching away and back

The first time Exit is found, before clicking it, the scenario switches
away from the game and back, as a player would. The game's helper hands
activation to the Finder (`yield`, [puppet
control](wine-in-process-helpers.md#puppet-control)), and WrappPuppeteer
then activates the Finder (`ProcessControl.switchTo`), as Cmd-Tab to it
does. The Finder's windows are on the desktop, so the screen slides off the
game's fullscreen Space. Once the game says it is no longer active and its
window is off the screen (`onspace=0`), WrappPuppeteer opens the wrapp as a
click on its Dock icon does (`ProcessControl.reopen`). The game has to be
active again, with its window back on screen, within 15 s: the wrapp brings
it forward ([the Dock](wrapp-launch.md#the-dock)). Active alone isn't
enough, as an app made active needn't take the screen to its window's Space.
The menu's frame is then checked again, below: a Direct3D game whose mode
Wine emulates once came back with its picture half a screen up. A game that
doesn't come back fails the run. A switch away that doesn't happen at all is
the test's problem rather than the game's, so it's only a warning.

WrappPuppeteer used to switch to itself instead: it became a regular app for
the moment and showed a window, which macOS can't show in another app's
fullscreen Space. On macOS 26 that never left the game's Space. macOS made
WrappPuppeteer active, or refused to, but the screen stayed on the game,
which stayed active and key, so every run only warned that it couldn't
switch away. Activating the Finder after the game's hand-over left the
game's Space at once.

### Quitting from the menu

Once a game has passed, the test launches it again and quits it the other way
a player can: through its Quit menu item, as ⌘⌥Q does, rather than the game's
Exit button (`--quit-from-menu`). Once at the menu, the game's helper calls
`-[NSApplication terminate:]`, the menu item's action (`quit`, [puppet
control](wine-in-process-helpers.md#puppet-control)), and the game has to close
within 60 s. That goes through Wine (or ScummVM) rather than the game, and it
once hung for good: with the game's process made an accessory app, White
Wolf's main thread waited in `terminate:` for an answer that never came. A
game that doesn't close fails the run, with a capture of its window. The
relaunch's time is in the **Launch** column too. It's skipped in a VM, and
for a DirectDraw game's Big Fish free trial, whose DRM turns the quit down
(the same game from its disc quits); only the tests build trials.

### The picture's bars and shape

On a display of another shape than the game's, the wrapp shows the game's
picture at its own shape, centred, with black bars beside it
(Wine does it for a Direct3D game,
[mode scaling](wine-in-process-helpers.md#mode-scaling) having done it before
Wine did, cnc-ddraw for a DirectDraw one, ScummVM for its own). Nothing
else in the run would notice a bar left light grey, or a picture stretched to
the display's shape: the game still plays. So the first capture Exit is found
in — the menu, fully drawn, which every run reaches — is checked for it
(`PictureFrameCheck`), and the first after [switching away and
back](#switching-away-and-back).

Every game draws a 4:3 picture (`Wrapp.pictureAspect`), so everything
outside a 4:3 area centred in the capture must be dark. A bar fails once 2%
of it isn't (a cursor out in a bar stays well under that), and the failure
says which way. The top 72 points of the window are left out, for its title
bar (`Wrapp.titleBarHeight`,
[the cursor and the title bar](#the-cursor-and-the-title-bar)).

- **nearly all of it one flat colour** — the bar was left undrawn, showing
  the window's own background: `the right bar is #ececec, not black`.
- **anything else** — the picture reaches out over where the bar should be:
  `the picture reaches into the left bar (100% of it isn't dark), so it's
  stretched or not 4:3`.

Light that comes and goes isn't a framing fault. A game started through
Steam shows Steam's overlay notice in the bottom-right corner for its first
few seconds, over the right bar, so for those games that corner (340 by 120
points, `Wrapp.steamOverlayNoticeSize`) is left out and the check doesn't
wait for the notice to go. For anything else that comes and goes, a capture
that fails is taken again every second, for up to 12 s, and the check fails
only if none of them passes; a run that passes first time doesn't wait.

A pass logs `🖼️  The picture is framed rightly in 2560x1440`; a failure saves
the capture to `/tmp/picture-frame-*.png` and names it in the log. On a 4:3
display there are no bars, and the check passes by having nothing to find.
`--classify` prints the same check for each frame (`light-in-bars:`).

Splash screens aren't used for this: the scenario often skips them by
clicking the Her Interactive logo before any is recognised, and the shared
`any` references don't keep one shape, since games frame them differently.

### The cursor and the title bar

macOS shows a fullscreen window's title bar, and the menu bar above it, while
the cursor rests at the top of the screen. What a test captures can change
with it, so where the cursor is matters to a run even though every click the
test makes goes through the game's socket, not the real cursor. What is known,
from experiments with White Wolf on two displays: a 2560x1440 one without a
notch, and a notched MacBook's, where the game's window is 1512x945 points
(3024x1890 pixels) below the notch's 37-point strip and the menu bar sits in
that strip, beside the notch:

- **A game started with the cursor at the top shows the title bar** from the
  start, every time, on both. WrappPuppeteer therefore moves the cursor to the
  middle of the screen's left edge before it launches the wrapp: away from
  the top, in the bar beside the picture on a widescreen display (see the
  game's own cursor, below), and clear of the Dock and hot corners.
- **Once shown, it stays until the mouse really moves.** What shows and hides
  it differs between the two displays. Mouse moves posted inside the game
  (the puppet socket's `move`) do neither alone on either. A jump of the real
  cursor (`CGWarpMouseCursorPosition`) to the top does nothing alone on the
  display without a notch, but on the notched one, where the top of the
  screen is the menu bar's strip above the game's window, it shows the title
  bar by itself. A jump followed by a few small moves in the game at the same
  height shows it at the top and hides it in the middle on both. None of
  this needs a permission. Posting mouse events from outside the game
  (`CGEventPost`) would need Accessibility, which WrappPuppeteer doesn't have.
- **Someone moving the mouse at the test Mac brings it up too**, over Screen
  Sharing included. Mid-run, nothing undoes that until the mouse moves away
  from the top again.
- **A capture of the game window shows it** across the top. The menu bar
  and title bar are a fixed height in points, whatever the display's size:
  without a notch the title bar sits below a dark strip where the menu bar
  goes, about 30 points down to 60; on the notched display the menu bar is
  outside the window, so the title bar starts at the very top and reaches
  28 points. That is why the [framing check](#the-pictures-bars-and-shape)
  leaves out the top 72 points of the window, which covers both on any
  height of display: every capture taken with it showing on the notched
  display passed the check. A splash reference recorded with it showing has it baked
  in and matches worse without it: White Wolf's `title` reference once did,
  and was recorded again.
- **It doesn't turn the bars white.** With the title bar showing, White
  Wolf's bars stay black on both displays, and on the one without a notch
  even with the mode scaling helper's handling of a
  titled window (since removed, as Wine draws the bars itself) taken out. A
  check that brought the title bar up and looked at the bars again was tried
  and dropped, as it couldn't fail. The white right bar that handling fixed,
  seen in two runs with White Wolf's window titled, has an unknown cause; it
  may have been this title bar after all, with something else that run did
  differently, or something else entirely.

The capture leaves out the macOS cursor (`showsCursor = NO` in
`puppet_control.m`), but a game that draws its own cursor, as White Wolf
does, draws it into the picture where the mouse is, and it is in the capture.
A sprite over a splash screen could push its fingerprint further from the
reference, which is the other reason the cursor starts in the bar. It didn't
show in practice: on a notched MacBook display, where the game's window is
3024x1890 below the notch, White Wolf's `title` matched at 0.055 with the
cursor in the middle and at the left edge alike, where a 2560x1440 display
without a notch gives 0.023, so the window's shape counted and the sprite
didn't.

### Pointer checks

`Tools/pointer-checks/pointer-checks.sh` checks a hosted Wine game's
pointer, its Space, its window out of it, its start and quit, and its close
button end to end ([wine.md](wine.md#the-pointer)), one kind of game per
profile, in a Screen Slots slot the caller has claimed, with a
[runtime copy](dev-cli.md#runtime-copies) and the wrapps built there:

```sh
Tools/pointer-checks/pointer-checks.sh <slot> <runtime copy, from the slot's home> <profile>|all [<wrapp>]
```

Each profile, `Tools/pointer-checks/profiles/<name>.sh`, names its wrapp,
how the game reaches its Space, a line of text OCR finds in its picture,
the picture's shape in the Space (4:3, centred at the screen's full height)
and how it quits from its own menu (`old-clock.sh` explains each). Every
position is worked out from the slot's main display, read from
`screen-slots displays`, and the window list's screenshot pixels are turned
into points by the desktop window's width, so any display size works: a
slot's display follows the Mac's own, and is 1920x1080 on a Mac with no
display attached. There is one for each kind of game:

| Profile | Kind |
| --- | --- |
| `old-clock` | DirectDraw through cnc-ddraw, which holds the pointer where the game confines it; a title bar of its own |
| `phantom-of-venice` | Her Interactive's Direct3D, a window covering the screen with its picture in the middle (`--wine.picture`) |
| `white-wolf-big-fish` | the same started through Big Fish's DRM, whose Armadillo parent owns the game's window |
| `iji` | GameMaker, fullscreen only once Return is pressed at its prompt |
| `webmaster` | Director drawing with GDI in an emulated 640x480 mode at 256 colours, with no way out of its own |
| `lure-of-the-temptress` | ScummVM, its pointer its own |
| `tyrian-2000` | DOSBox, its pointer its own |

It moves the slot's real pointer from outside (`screen-slots act`), the
only way to: WrappPuppeteer's moves go through the game's socket, and the
host's rules follow the real pointer. It reads what the host decided from
`sc puppet status`'s `pointer` line (held or free, the cursor, what's
under the pointer), the order of the host's log lines, and the host's debug
lines in the launch's log file (`~/Library/Logs/SecondChance/<game>/`,
which `sc puppet log` leaves out), and drives the game with `sc puppet`.
Flicker is never sampled from the picture: the checks count what causes it
in the log. It checks, with the spec's names:

- the game holds the pointer before any click (N1, cnc-ddraw), and is in a
  Space (N2), its window first shown covering the screen, not where the
  program put it on its way there (N6, from the host's `shown at` line;
  White Wolf's once showed as a black rectangle in the screen's corner
  first); skipped for a window the game played in first (cnc-ddraw's);
- the window waited for the game's picture, then went into its Space (N3,
  cnc-ddraw);
- left at its menu, key stays where it is: at most 4 key changes in 10 s
  (K1; Iji's runner and the host once passed key back and forth 130 times
  a second);
- in its Space: held over the picture and the bars beside it (S2); at the
  top edge free with the game's cursor, the arrow only once the menu bar
  and title bar show (the host's `menu bar and title bar shown` line comes
  before its `cursor shown: arrow`), then free with the arrow over them and
  the title bar where the window has one (S3); still free along the menu
  bar and down over a bar, held again over the picture once the bars have
  gone (S5); at the bottom edge, the way to the Dock, free with the game's
  cursor (S4); the hold set against the window's frame in its
  Space (P1); and, moved about in the menu bar and the title bar once they
  show, none of the program's warps carried out while the pointer is free
  (P2);
- going into its Space, and back into it each time, the picture fitted to
  the window and centred at every step (P3, from the host's `picture
  during a Space change` lines);
- where the profile's text falls in the Space (F0), which the rest is
  measured from;
- out of its Space and back with ⌃⌘F, three times (S6): in a window, the
  picture scaled into it (W1, the text where scaling the picture to the
  window's size puts it), free with the game's cursor over it and the arrow
  off it (S1); back in its Space, the text where it was (F1) and the
  pointer held again;
- the first time out and back in, every frame of a 60 fps recording
  (`Tools/pointer-checks/frames.swift`, run in the slot: ScreenCaptureKit,
  a PNG for each frame that changed, and a sign once the first is in, which
  the check waits on before acting, as starting took 1.3 s on a quiet Mac)
  where the window is on the desktop is close to its settled picture scaled
  to the window's size in that frame: within 0.15 RMSE of the recording's
  last frame on the way out (X1), and 0.25 of its first on the way in (X2),
  where AppKit cross-fades its snapshot of the Space's window over the
  growing one (0.12). No picture smaller than the window with black around
  it, nor a grey surface with the picture in its corner (Old Clock's, out of
  its Space, measured 0.18 and 0.72; fitted, 0.11 at most). They need
  ImageMagick and `swiftc` where the checks run (skipped without), and put a
  green backdrop (`Tools/pointer-checks/backdrop.swift`) under every window
  in the slot while they run, as the slot's desktop is as black as the bars;
- the first time in a window: out of it by its bottom and right edges a
  little at a time, none of the program's warps carried out (P4); then
  dragged by its corner much smaller, much bigger and back, it keeps the
  size it was let go at (from the host's `resized by hand to` line, as the
  window list doesn't change during a drag), the game still covers its
  screen where it's shown scaled, and the picture is scaled into it (P5);
- quitting from the game's menu, it ends in its Space (N4);
- the close button asks; Escape carries on, Quit ends the game (N5), or,
  for a window with no title bar in its Space, the app's Quit ends it;
- in a window, the close button asks and Escape carries on, the window as
  it was, not minimised (C1); then quitting from the game's menu in a
  window ends it cleanly (W2).

A game with no way out of its own skips N4 and W2. ScummVM and DOSBox
keep their own pointer, so their profiles skip the host's pointer checks,
and ⌃⌘F (or their own ⌥Return) pressed from a slot leaves them in their
Space, so their window isn't checked either: for them it's the Space, their
own quit and the app's.

What a slot's pointer can't show, so it isn't checked:

- **The stop at the picture's edges.** A slot's moves are absolute, and the
  window's mouse confinement doesn't act on them: the checks see that the
  host holds the pointer (`held=1`, the rect), not that it stops.
- **The Dock**, which comes up only for a pointer pushed against the
  screen's bottom edge.
- **macOS's own cursor** (`system=`): AppKit puts the slot's pointer at
  10,10, so it reports the cursor there. For the same reason, each probe
  ends with a move: a decision made on anything else reads 10,10.

These need a person at a Mac. The checks can fail: built with the policy
never freeing the pointer, no wait for the picture, leaving a Space at
once and no close dialog, 7 of the 18 fail, each where it should
(2026-11-26).

### Muted

**Whatever a test runs is muted**, so a background login's games and installers
aren't heard over the Mac's speakers, which every login on a Mac shares.
`sc test integration` gives the test host `SECOND_CHANCE_MUTE=1`, which the
builds' Wine programs inherit and the test passes on to WrappPuppeteer;
WrappPuppeteer gives it to each wrapp it starts (`1` when it was given none),
and `sc puppet start` to its session. A wrapp with it set mutes what it runs
(`WrappMute`):

- a Wine program through the audio levels helper, which zeroes its sound
  once it has measured it, so `expect-sound` still hears what the game played
  ([wine-in-process-helpers.md](wine-in-process-helpers.md#muting));
- ScummVM, DOSBox and Basilisk II through SDL's dummy audio driver
  (`SDL_AUDIODRIVER`, and SDL 3's `SDL_AUDIO_DRIVER`), which takes the sound
  at a real driver's pace and plays it nowhere. `sc puppet audio` can't tap
  one muted (it says so).

To hear them: `sc test integration --sound`, `sc puppet start … --debug sound`
(either sets `SECOND_CHANCE_MUTE=0`). `--debug mute` mutes `sc app run`,
`sc wrapp build` and `sc wrapp run`. A player's wrapp never has it.

## Launching somewhere else

`sc test integration --launcher <command>` builds each game here, as usual,
and hands its launch-and-quit to `<command>`, which runs it wherever it runs
things and brings the results back to be judged here
(`ExternalLauncher` and `ExternalLaunch` in the test target). sc knows
nothing of where that is: `./run-in vm` (below) passes a launcher for a tart
VM. This Mac's screen then only needs to allow windows, for the builds, and
may be locked. Games launch one at a time, as on this Mac, and only the one
way: a launcher doesn't relaunch a game to quit it from its menu.

The command is run through `/bin/sh`, so it is written as it would be typed,
with these words after it:

- **`capabilities`**, once, the first time a launch needs it. It prints JSON
  saying where it launches and what that lacks:
  `{"name": "VM sc-sequoia", "lacks": ["hardware-opengl"]}`. Lacking
  `hardware-opengl`, a game that draws with Direct3D is built but its launch
  is reported `skipped` (below). A launcher that can't answer is taken to
  lack nothing.
- **`launch --wrapp <app> --puppeteer <app> --game <slug> --out <dir>
  [--steam-sign-in <dir>] -- <WrappPuppeteer arguments>`**, once per game.
  It runs WrappPuppeteer with the wrapp and those arguments
  (`--max-runtime …`) in a GUI session, and writes to `<dir>`:
  `exit-code` (WrappPuppeteer's, required), `puppeteer.ndjson` (WrappPuppeteer's
  OSLog, `log show --style ndjson`), `game.ndjson` (the wrapp's) and, if the
  launch left any, `diagnostics.tar` (its startup diagnostics bundles). For a
  game launched through Steam, `--steam-sign-in` names this Mac's sign-in store
  to carry along, and the launcher brings the store back to
  `<dir>/steam-sign-in/`. It exits 0 once it has a result, whatever that
  result is; non-zero means the launch itself couldn't be done, and its own
  output says why.

The test reads the logs back and judges them with `AppPuppetRunner.judge`,
exactly as a local run is judged. Its output goes to the test's.

### Testing in a VM

`./run-in vm <name> -- test integration …` runs the integration test here
with each game's launch in a [tart](https://tart.run/) macOS VM: the way to
try a macOS version this Mac doesn't run, and a run that doesn't take over
this Mac's screen. `./run-in` is a tool of its own (`Tools/run-in/`, built
on first use like `./sc`), which uses sc only through its command line.

```bash
TART_HOME=<where the VMs are> ./run-in vm sc-sequoia --ssh-key <key> -- test integration ghost-dogs
```

**Setting one up.** Cirrus Labs' images are ready-made macOS installs with
SSH on, automatic login, and a passwordless-sudo `admin` user:

```bash
export TART_HOME=<a disk with ~60 GB free per macOS version>   # optional
tart clone ghcr.io/cirruslabs/macos-sequoia-vanilla:latest sc-sequoia
tart set sc-sequoia --cpu 4 --memory 8192
tart run sc-sequoia --no-graphics &                # first boot only, for the key
ssh-copy-id admin@$(tart ip sc-sequoia)            # password: admin
tart stop sc-sequoia
```

run-in signs in with a key only: `--ssh-key` (or `RUN_IN_VM_SSH_KEY`) names
one other than ssh's defaults, `--user` (or `RUN_IN_VM_USER`) another
account. A Tahoe guest (`macos-tahoe-vanilla`) runs on a Sequoia host too.

**What `run-in vm` does** (`TartVM` in `Tools/run-in`): starts the VM
headless if it's stopped (and stops it again at the end), waits for its
address and for SSH, checks someone is logged in at its console with the
screen unlocked, and installs Rosetta if it's missing — the wrapps' Wine is
x86_64, and Rosetta installs and runs in a macOS guest as on a Mac. Then it
runs `./sc` with the arguments after `--` and `--launcher "run-in vm-launch
--target <user@ip> <name>"`.

**What `run-in vm-launch` does** (`VMLaunchJob`): the launcher above, for a
VM. Its `capabilities` says the VM lacks `hardware-opengl`. Given `--target`,
a launch only uses SSH: the tests run it as part of the test host, which macOS
asks about any file it reads on another disk, and tart reading VMs kept on an
external disk waited for ever on a question nobody was there to answer.
Without it, a launch prepares the VM itself (starting it if it's stopped, and
stopping it after). A launch copies
WrappPuppeteer and the wrapp into `/tmp/run-in-vm-launch-<id>/` in the VM
with `tar` over SSH — `tar`, because the template's non-Mach-O files keep
their code signatures in extended attributes (a 3.5 GB wrapp takes about five
minutes) — and runs a job script there as a one-off LaunchAgent in the GUI
session, since WrappPuppeteer needs a WindowServer. The script first opens
the wrapp once through LaunchServices and quits it as soon as its launch log
appears: macOS checks the whole bundle of a freshly copied app the first time
it's opened, which on a VM's disk can take minutes — longer than WrappPuppeteer
waits for the save warning (seen as "Failed to dismiss info window" with no
wrapp log at all). Running the binary directly doesn't count; only an open
through LaunchServices does. Then it runs WrappPuppeteer and saves its and the
game's OSLog with `log show`, plus any startup diagnostics bundle, and copies
them into `--out`. The job, and anything it left running, is removed
afterwards, and at the start of the next launch if one was stopped partway.

**What a VM can't test.** Apple's virtualisation gives a guest a GPU with
Metal but no hardware OpenGL: OpenGL there is only the Apple Software
Renderer (legacy GL 2.1). So:

- **Direct3D games can't render.** Wine's Direct3D runs on OpenGL, gets no
  context (`wined3d_caps_gl_ctx_create Failed to find a suitable pixel
  format`), and the game quits before drawing. Their launch is reported
  `skipped` (`ExternalLauncher.launchSkipReason`); their build was still tested. A
  failed build check is never hidden behind `skipped`.
- **DirectDraw games run, but not as on a Mac.** cnc-ddraw's `renderer=auto`
  falls back from Direct3D to a software renderer, which puts "Using slow
  software rendering" on screen and sometimes draws the picture at half size in
  the corner of a Retina window, so a click on what OCR found misses. Their
  results show the helpers, input and quit path work, not the rendering.
- **ScummVM games** run as on a Mac.

**Steam.** A Steam wrapp that launches through Steam needs the shared sign-in
(docs/steam.md), which lives on this Mac. The test passes the store as
`--steam-sign-in`, and `vm-launch` copies it to the same place under the VM
user's home for the run and deletes it after, pass or fail. Steam has been
seen to sign in from a VM with it and leave the token as it was; if it ever
replaces the token, the test brings the VM's session back through
`SteamSessionStore.capture`, with its lock and newer-wins rule. A first
sign-in in a fresh VM takes a couple of minutes, while Steam updates itself.
Steam plays one game per account at a time, so don't play a Steam game
elsewhere while one is tested.

## Reading the output

Suites run **concurrently**, and so do games within a suite while they
build, so their lines interleave: the tests printed after
`Suite "X" started` mostly belong to other suites, and one game's build log
lines sit among another's. Each game's own log is in its attachment. Don't read a block of output
as one suite's results, and don't conclude a suite ran from its `started` line
alone — match on the test names, or on `Suite "X" passed`.

A suite that was filtered out produces no output at all, which looks
indistinguishable from a clean run unless you go looking for it.

### Captures slow on a test Mac that has been up for weeks

Every screen capture on a Mac — `screencapture`, ScreenCaptureKit, in or out
of process — reports itself to `systemstatusd`, the daemon behind the
menu-bar privacy indicators, and `replayd` waits for each report on a single
queue. Each run of `/usr/sbin/screencapture` leaves state behind in
`systemstatusd` that makes every later report dearer: on macOS 26.2, 500 runs
nearly doubled its cost. After two weeks of integration tests, which ran
`screencapture` for every attempt to find Exit, a test Mac's `systemstatusd`
held 39 MB (fresh, about 10 MB) and took seconds per report, so every capture
on that Mac stalled for 8–16 s. Captures made in-process leave nothing behind.

If captures are slow, check it:
`ps -o etime,time,rss -p $(pgrep -x systemstatusd)`. System Integrity
Protection stops it being restarted any other way, so reboot the Mac.

### Games and installers die at random on a test Mac after many runs

macOS has room for about a thousand IOSurface connections across the whole
Mac, and every graphical program takes one. On macOS 26.2 a test Mac gathers
a `com.apple.SafariPlatformSupport.Helper` (an XPC service launchd starts)
for each launch of a wrapp macOS hasn't seen before, as the game's Wine
window appears, with the wrapp as its responsible process (`launchctl
procinfo`), and none of them ever exits, even once the wrapp has quit; each
holds a connection and about 25 MB. A test run builds every wrapp afresh, at
a new path, so each of its launches leaves one. Launching a wrapp that's
been launched before leaves none (two launches of one in `built-apps/`
left the count where it was), so a player's Mac doesn't gather them. After a few full runs they hold nearly
all of them, and then any new graphical program can fail to start: ScummVM
dies with `_iosConnectInitalize() unable to open IOSurface kernel service:
e00002c7` and a list of the `existing clients`, and Wine programs, installers
and the Game Manager fail in ways that look like their own bugs. In one run
896 helpers held 895 of 1,020, and games failed across every source that
passed again once they were gone.

`sc test integration` ends the ones a run started as it finishes
(`LeakedHelpers`): those that weren't running when it began, as its wrapps
are gone by then. Which wrapp each belongs to only root can read
(`launchctl procinfo`). A run that was stopped can't, so before each run it
also ends what has built up, when there are more than 20, leaving the
newest five. Count them with `ps -axo comm= | grep -c SafariPlatformSupport.Helper`.
They can be ended by hand too (by pid, never `pkill` on a pattern), and
launchd starts one again when it's next wanted; a reboot clears them too.

## Reports

`sc test` writes `test-results/<timestamp>-unit.xcresult` and
`…-integration.xcresult`, converts them with `xchtmlreport` into
`test-results/<timestamp>/index.html`, and opens that when something failed
(`--open-report always|never` to change that). The terminal ends with a table
of suites or games and the totals: tests for a unit run, games for an
integration run (the result bundle counts test functions, and every game is
an argument of one). Per-run logs and WrappPuppeteer output are
attached to the test case inside the `.xcresult`. A sharded run's result
bundles and reports stay where each shard ran
([Planning shards for another tool](#planning-shards-for-another-tool)).

## Test fixtures (`TestFixtures/`)

Mock data for testing without real installers — currently
`scarlet-hand-disk/` (a mock disk structure with `autorun.inf`, `setup.ini`).
Tests that need a fixture skip explicitly when it is absent.

## Adding tests

```swift
import Testing
@testable import SecondChance

@Suite("My New Feature")
struct MyFeatureTests {
    @Test("Handles both inputs", arguments: ["input1", "input2"])
    func handlesInput(input: String) {
        #expect(transform(input) == expected(input))
    }
}
```

A new unit suite runs in `sc test unit` without any registration — add it to
the list above while you are there. A slow or environment-dependent one belongs
in `TestRunner.unitExclusions` instead. Integration coverage for a new game needs only its disc images in
the [installers store](#the-installers-store); the suite enumerates games from `GameInfoProvider`.

Adding a file under `docs/` also means adding its row to AGENTS.md's
Documentation table: `DocsTableTests` asserts the two match in both directions,
so an unlisted doc fails the unit run.

Mark tests needing absent fixtures with an explicit skip rather than returning
early, so a skipped test is visible as skipped.
