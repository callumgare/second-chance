# Launching a game

What a wrapp does between being opened and the game's window appearing,
what its loading window says meanwhile, and when it says the launch may
have failed. The code is `WrappTemplate/main.swift` and `GameLauncher`
(the steps), the modules in `WrappTemplate/Modules/` (what Wine, Steam and
ScummVM each do in them, [below](#modules)), `LastSession.swift` (the first of them), `AppDelegate.swift`
(quitting, and opening the game again with the arguments in
`WrappLaunchOptions`), `Packages/SecondChanceKit/Sources/SecondChanceKit/LoadingStage.swift` and `Packages/SecondChanceKit/Sources/SecondChanceKit/LoadingClock.swift`
(what the window says, and when), and `Packages/SecondChanceKit/Sources/SecondChanceKit/LaunchActivityMonitor.swift`
(the signs it watches for).

## The steps

1. **The last session.** If the game's Wine is still running from the last
   time it was played, the window says so and waits for it
   (`.lastSessionClosing`), offering after a few seconds to stop it.
2. **Wine, and Steam, get going.** A Wine game's wrapp starts Wine's
   desktop and waits until it has registered the display devices
   (`WineDesktop`, [below](#wines-desktop)). A game that needs Steam starts Steam
   instead, which starts the desktop itself, and waits for it to sign in
   ([steam.md](steam.md#running)). ScummVM has nothing to start.
3. **The save warning.** A Wine game shows a warning to save often until
   the player clicks **I Understand** (or has ticked "Don't show this
   again"). Steps 1 and 2 run behind it, so by the time the player has read
   it Wine is usually ready; only the game itself waits for the click
   (`launchGame`'s `beforeTheGame`). It matters most for a Steam game: on an
   idle Mac its window came 7 s after the click instead of 25–29 s. A Wine
   game gains little on an idle Mac, where the desktop takes a second and a
   half, and more on a busy one, where it has taken 20–30 s.
4. **The game.** Wine starts the game's `.exe` (or Steam does, for a game
   with DRM that insists, `wine-steam`), or the wrapp starts ScummVM. The
   wrapp knows a Wine game has started when its `.exe` shows in a process
   listing, or, with its windows the wrapp's own, when it connects to the
   wrapp's window host, whichever comes first (`GameMonitor`); while no
   listing can be had, a window on screen owned by a process of the
   `.exe`'s name says so too. A listing
   gives up after 5 s (`ProcessList.psTimeLimit`) and is tried again: `ps`
   blocks while the kernel is busy with any process, and on a Mac where
   something else crashed every few seconds every listing stalled for a
   minute, leaving a game that was running behind "Starting…". So once
   `ps` has been given up on, for the next 30 s (`ProcessList.psRestTime`)
   a listing is of this user's processes alone, read from the kernel one by
   one (`ProcessList.mine()`), which doesn't wait where `ps` does: during an
   integration run in December 2026, it took 10 ms while `ps` took 15 s. It
   has no CPU percentages and no other user's processes, so the Mac's load
   (`SystemLoad`) can't be read from it and goes unread meanwhile. A `ps`
   the kernel holds up can't be killed either, and has taken 40 minutes to
   end, so until the one given up on has, no other is started (`PSLister`):
   one was once tried every half minute, 784 piled up on the Mac, and their
   blocked readers took all 64 threads GCD gives a priority, so nothing sent
   to `Blocking.run` ran again and wrapps never saw their game's window.
   What reads a program that may never end has a thread of its own, not one
   of GCD's, and is waited for only so long. A listing
   that couldn't be had at all tells nothing: when Steam or Big Fish's service starts the
   game, the wrapp stops waiting once that launcher is missing from three
   listings in a row, and a listing that couldn't be taken isn't one of
   them. Counted as empty, three given up on together took a Big Fish
   trial's launcher for gone while its DRM was still running (December
   2026).
5. **Its window.** Once the game's first window is on screen the loading
   window closes and the game is brought to the front. A window counts as
   the game's when its owner, asked of by its pid, runs the game's `.exe`
   in this prefix (Big Fish's games, under Armadillo, show theirs from a
   second process of the same `.exe`), never through a whole listing: the
   kernel held listings up for minutes at a time during an integration run
   while two Big Fish games drew, and the loading window stayed over them
   until the test gave up (December 2026). For ScummVM too: it
   used to close after a fixed two seconds.

Before any of them, a launch kills Wine programs left in the prefix by a
session that was killed (`WineServer.clearLeftovers`): with no server they
never finish, and the game among them would pass for this launch's, whose
window never comes. The game is also taken only among the programs working
in this prefix's folder.

None of these waits has a time limit. A launch that may still work is
waited for until it does, or until the player gives up — and if they give up
while the window says the launch may have failed, that is reported
(`giveUpIfStuck`). A wait ends early only when what it waits on can no
longer arrive: Wine's launcher exits before the game appears, the game
exits before its window does, Steam exits, or Wine's desktop launcher exits
with no `explorer.exe` left to finish the job.

## Modules

A wrapp starts its program as its build recorded it (`WrappSettings.launch`,
from the Wrappfile's `LAUNCH`es and the stores they mount: [wrappfile.md](wrappfile.md#the-launch-volumes-and-app)):
a Wine program at its C: path, ScummVM on the game's data folder in the app
with the game's id (`nancy:nancy7`), DOSBox on its own C:, or a program the
app carries started as it is. The build records which module starts it
(`RecordedLaunch.module`), and the wrapp starts it with that module. A wrapp built
before launches were recorded has one made from its older settings, in one
place (`WrappSettings.launch`): a ScummVM game's data in its prefix, started
by ScummVM's `--auto-detect`.

A wrapp runs a composition of modules (`Composition`, from its settings):
the one that starts the game (none, when the core does), and the services started before it. Wine
alone, ScummVM alone, DOSBox alone, Wine with Steam running beside it,
Steam starting the game in Wine, or Big Fish's DRM starting it in Wine
(`BigFishRuntime`, [big-fish.md](big-fish.md)). `RuntimeModules` makes one `RuntimeModule` for each, in
start order (a module's dependencies first: Steam and Big Fish run in Wine), and the
launch asks them rather than asking which engine it has:

| Step | What each module does |
| --- | --- |
| Before the window | `firstStage` (Steam: "Starting Steam"; Big Fish: the game, given longer), `showsSaveWarning` (the module's `runtime: { save-warning }`, compiled in by `sc generate`: Wine), `ownsProcess` (Wine: only this prefix's processes are the launch's progress), `connectSaves` (Wine: the A: drive and Documents) |
| Getting going | `armWatchers` (Wine: the helpers' report, the quit check, copy protection; ScummVM: puppet control), then `prepare` in start order (Steam: start and sign in; Wine: the desktop, unless Steam started the session) |
| The game | the launcher's `startGame`, and `findsGame`: a Wine program by its `.exe`, one Steam or Big Fish's DRM started (given up on when they go), or the launcher's own process (ScummVM, DOSBox); `windowMayBeAnotherProcess` for a game whose window is another process's of its `.exe` (Big Fish's, under Armadillo) |
| After the game | `finishAfterGame`, last started first (Steam saves its sign-in, Wine lets its desktop go); then Wine's session is waited for |
| Quitting | `finishForQuit`, last started first, on a background queue (Steam briefly, then Wine's server) |

Every line any module's processes print reaches every watcher
(`LaunchWatchers`), so Steam's output feeds Wine's quit check, as it always
has. A new engine is a new module conforming to these, listed in
`RuntimeModules.known`, with a `TestModule` for WrappPuppeteer, a
`BuildModule` that prepares its engine
([modules.md](modules.md#engine-packages)), and what it adds to a build
declared in its `module.yaml` ([modules.md](modules.md#what-a-module-declares)).

**DOSBox** (`DOSBoxRuntime`) starts DOSBox Staging with none of the
person's own DOSBox settings (`--noprimaryconf --nolocalconf`), full screen,
and runs the game's DOS program at its DOS path on DOSBox's own C:, a
folder in the wrapp (`Contents/SharedSupport/dosbox/c/`, as Wine's C: is the
prefix's `drive_c`), so what the Wrappfile writes (`C:/TYRIAN/TYRIAN2K.EXE`)
is what the game sees. The saves volume is laid over that C:
(`mount c … -t overlay`): what the game writes goes there, and the wrapp is
never written to. `LAUNCH --dosbox.cdrom=C:/<folder>/` gives a folder of that
C: the letter D: as a CD drive too (`mount d … -t cdrom`), for a game that
reads some files only from its disc's drive, which it finds through MSCDEX
(The Incredible Machine 2's spoken help and hints). `--exit` ends DOSBox
when the game does.

**Basilisk II** (`BasiliskRuntime`) runs a classic Mac program on an emulated
68k Mac: [modules.md](modules.md#the-basilisk-modules-mac) has its prefs and disks.
A quit shuts the emulated Mac down, as its Special ▸ Shut Down does, asking
nothing first (its programs are asked to quit), so the disk with the person's
files is left clean, and ends Basilisk II only if the Mac hasn't shut down in
20 s. The in-process helper `basilisk_mac.m`, inserted on every
launch, does that, and gets the window drawing, which Basilisk II and macOS leave
stale until the window is pictured and redrawn
([modules.md](modules.md#the-basilisk-modules-mac)). With
`--basilisk.mac=hidden` (Ingenious's), the window shows nothing of the Mac
itself: it's black from its first frame, through the boot and the Finder,
until the program has drawn its first picture (about 4 s after Basilisk II
starts), and black again from the moment the program quits, or the app's
Quit, until the app closes (about a second later, as the Mac shuts down).
The Mac is shown in a window of the wrapp's own, not Basilisk II's, so the
wrapp stays in the Dock as the game's app and Basilisk II is never seen
there; the loading window goes at its first picture
([modules.md](modules.md#the-mac-in-the-wrapps-window)).

**The core** (`ProgramRuntime`) starts a program the app carries, when no
module does: `LAUNCH /MacOS/tool`, a composition with no launcher. It runs the
file at its place under `Contents/` with the launch's arguments and `--env`,
in the program's folder of the person's files (never the app), and the
program is the game's own process, as ScummVM's and DOSBox's are, its output
in the log. It shows no save warning, and the settings of such a wrapp have
no `GameEngine`: older readers' engines can't say it, so the launch does.
WrappPuppeteer's `CoreTestModule` finds and ends it by its path.

## A game that freezes

Once a game is running, the launch's own watch is done, and a game that
froze used to leave nothing but a log that stops. A Direct3D game presents
frame after frame, menus and loading screens included, so its frames say
whether it's alive: its quit watch helper keeps a clock of them in a file
(`FrameClock`, [the frame clock](wine-in-process-helpers.md#the-frame-clock)),
and the wrapp reads it once a second from the game's window first appearing
(`FreezeWatch`). Only a game drawing with Direct3D (by its launch's
`--wine.graphics`, or its `.exe`) is watched: cnc-ddraw presents on a timer
whatever the game does, and a GDI game draws only what changes, so their
frames say nothing either way. ScummVM, DOSBox and the rest aren't.

`FreezeJudge` takes the game as frozen when no frame has come for 15 s
while it was in front of the player the whole time: its window shown, not
minimised or hidden, the active app's (the wrapp's own, for windows it
hosts, else the game's process, by `CGWindowList`, which needs no
permission for owners and bounds), with no second window of a game's size
(a dialog the game waits on without drawing), the screen unlocked and the
display awake, and not in the 5 s after the Mac or its display wakes. The
quiet counts from the last frame or from when the game came into view,
whichever is later, so a game that stops drawing in the background is never
judged for it. Once 15 s have gone, the load is read (`SystemLoad`, off the
main thread) and a heavily loaded Mac, or one whose load isn't known yet,
gets `LoadingStage.heavyLoadFactor` times as long (45 s). Once frozen it
stays so until a frame comes, wherever the game is then. Iji in a slot,
playing, went at most 5 s without a frame.

When it freezes, the wrapp:

- logs `[Freeze] The game has drawn nothing for 16 s while in front of the
  player: it seems frozen`, and the game controllers connected;
- captures a diagnostics bundle (`frozen`, [below](#diagnostics-bundles)),
  adding `freeze.txt`: the Mac's load, load average, thermal state, low
  power mode, memory pressure and `vm_stat`, the controllers, and the minute
  before, second by second (frames and frames a second, so a game slowing
  to a stop reads apart from one that stopped dead; the game's and
  `wineserver`'s CPU; whether it was in view), then the last frame and the
  thread that presented it (`Thread_<id>`, as `sample` names it). If it's
  still frozen 20 s later, a second capture goes in the same bundle's
  `20s-later/`: the same stacks twice tell stuck from slow;
- writes the freeze, and then the bundle, into the run marker
  ([failure-reports.md](failure-reports.md#a-run-that-was-killed)), so a
  Force Quit next leaves them for the next start's report;
- shows a notice over the game, in its fullscreen Space if it has one
  (`InfoWindowController.showFrozen`): "*Game* seems to have stopped
  responding", Keep Waiting (which hides it; it comes back only after the
  game draws and freezes again) or Quit, which reports the freeze
  ([failure-reports.md](failure-reports.md#where-failures-are-reported)), as
  Cmd-Q or the Dock's Quit does while it's frozen. A frozen game whose
  windows are the wrapp's own isn't asked to quit, as it can't answer.

A frame coming again ends it: `[Freeze] The game is drawing again, after
66 s`, the notice goes and the marker says `playing`.

The game controllers connected (`GameControllers`: gamepads, joysticks
and multi-axis controllers, by IOKit, with their names, vendor and product
ids and Bluetooth or USB) are logged at the start and as each connects or
goes (`[Controllers]`), kept in the run marker, and given in a freeze's
report by ids and transport alone (`controllers:054c:0ce6 bluetooth`).
Listing gamepads needs no permission.

## Wine's desktop

Left to Wine, a game's first
desktop access starts `explorer.exe /desktop` and waits only 10 s for it; on a
loaded machine under Rosetta that runs out, and the game carries on with no
display adapters — Secrets Can Kill Remastered then crashes on a null Direct3D
object exactly 10 s in. `WineDesktop`
(`Packages/Modules/wine/Sources/WineKit/`) starts the desktop
itself and waits until it has registered the display devices, which it detects
through the volatile `HKLM\HARDWARE\DEVICEMAP\VIDEO` key. A build waits up to
600 s, since with every core busy a fresh session has taken two and a half
minutes to bring it up, and what runs without it is sure to fail; a wrapp waits
for as long as the desktop's `explorer.exe` is still running, as its loading
window says meanwhile whether that looks stuck
([docs/wrapp-launch.md](docs/wrapp-launch.md)). Each check is itself a Wine
program and gets 120 s, because one cut short at 20 s never saw the desktop
ready, and the checks back off to one every 10 s as the wait grows, so they
don't take the CPU the desktop needs. `GameLauncher` does this before the game,
and `GameInstallerRunner` before every installer and patcher, which fail the
same way: with an exit code rather than a crash, or for AutoIt with no window
and an exit 0 before its script runs. A program that still prints
`nodrv_CreateWindow` fails with `WineError.noDisplay`, and a build then
restarts the Wine session and retries that step once
([docs/wrapp-build.md](docs/wrapp-build.md)). Wine runs that desktop through
`start.exe /exec`, which is itself a Windows program waiting on explorer, so
the two would keep the whole Wine session alive after the game quits;
`WineDesktop.release()` ends the `start.exe` once the programs are done and
explorer then closes normally. A build releases it before `wineserver -w`,
which would otherwise wait for ever, and so does a wrapp, which then waits for
the session to end before it quits — whether the game ended or the player quit
— and kills Wine only if it won't end (`wine.server.shutDown`), with three
times as long at each step while the Mac is heavily loaded; even its 15 s quit
fallback (later on a busy Mac) kills Wine before exiting. **Killing Wine means
killing its programs too:** `wineserver -k9` kills the server alone, and Wine's
programs, waiting on it, are left running for good — so `wine.server.kill()`
then kills every Wine program working in the prefix's folder
(`WineServer.programs`). That's why the desktop is started in the prefix
(`WineDesktop.command`): it once inherited the wrapp's working directory, `/`,
and outlived a kill unseen. Any command that names no folder now runs in the
prefix's (`Wine.defaultDirectory`). A launch first clears any a killed session left
behind (`clearLeftovers`), as the game monitor would otherwise take that
session's game for its own and wait for ever for its window. Never run
`wineserver -k9` by hand without doing the same. A launch that still finds Wine
running in the prefix waits for it in the loading window
(`LoadingStage.lastSessionClosing`), which after 3 s also offers to stop it,
and drops that offer and carries on if Wine finishes first; opening a wrapp
while it is closing down (macOS reactivates the running copy) starts it again
once Wine has finished. `SECOND_CHANCE_PRESTART_DESKTOP=0` restores Wine's
on-demand start, for comparison. Anything that runs `wine` and reads its output
must not wait for EOF on a pipe: Wine's background services inherit the child's
stdout and hold the pipe open.

## GStreamer's plugin cache

Wine decodes media through GStreamer (DirectShow and Media Foundation: an MP3
a game plays through MCI, a video), and GStreamer keeps what each of its
~200 plugins offers in a registry file, by default one per Mac user
(`~/.cache/gstreamer-1.0`), keyed by each plugin's path. Every wrapp carries
its own copy of GStreamer, so each that used it left the shared file stale for
the next, and the next rescanned every plugin inside the game the first time
it opened a media file: Iji's title screen froze for a minute (its main thread
waiting on quartz's filter thread while winegstreamer started), and only
when another wrapp, or another copy of Iji, had run since. So `Wine` gives
each copy of GStreamer a registry of its own, under Second Chance's caches and
named by where that copy is (`GST_REGISTRY`, `Wine.gstreamerRegistry`), and
it's built outside the game, by GStreamer's own `gst-inspect-1.0` with the
environment Wine gives the game (`Wine.warmGStreamerCache`): by the build,
once the app is saved where it will be (`WrappBuildHelper.finalize`), and by
a launch that finds none (the app was moved), alongside Wine's desktop
start-up, before the game (`WineRuntime.prepare`). The first load of a plugin
from a new place is slow under Rosetta, about a minute for them all on a quiet
Mac; after that the whole scan takes about 2 s. A build's log says
`[GStreamer] Plugin cache built in …`.

## The loading window

Each step shows as a `LoadingStage`, with its own message, and its own
clock (`LoadingClock`), which starts when the stage does — or, behind the
save warning, when the warning is confirmed:

- **"Taking longer than usual"** comes after the stage's `slowNoteAfter`.
- **"The game may not be starting"** needs two things: the stage has run for its
  `possibleFailureAfter`, longer than it takes on a busy Mac, and the launch
  has shown no sign of getting anywhere for the stage's `stallAfter`. A
  launch that is merely slow keeps showing signs, so it is left be; one that
  is stuck stops, and the window says so as soon as the stage's time is up,
  so that a player who quits then sends a report. It stays up until the
  next stage. Its buttons are Quit, Try Again — the quit a give-up is,
  then the game opened afresh once Wine has finished — and Launch
  Directly, for a Steam game that can go without. A launch still saying
  so 5 minutes after the loading window first showed is reported by
  itself ([failure-reports.md](failure-reports.md)). A Wine game's wrapp captures a diagnostics bundle (`stalled`)
  as the note appears, while whatever is stuck still is, so the report
  carries its stacks.
- **A busy Mac** (`SystemLoadReading.isHeavy`) gets a note saying so, and a
  stage whose speed depends on the CPU (`slowsUnderLoad`) gets
  `heavyLoadFactor` times as long before it may count as failed. Past that
  the possible-failure note shows below the busy-Mac one.
- **Stages that wait on the player** — signing in to Steam, Steam's
  question about the other computer, or any other question in Steam's
  window — have no clock, and drop the window from the floating level, so it
  doesn't cover Steam's window in the middle of the screen.
- **A newer Second Chance** is looked for once the launch has failed, or
  may have, and if one is out the window suggests updating and setting the
  game up again ([updates.md](updates.md#a-wrapp-that-fails)).

### The game's settings file

The later Her games (those with `Debug.LOG`, [logging.md](logging.md))
keep `Attic.hia` beside their saved games in Documents: their options and
the values every saved game shares. They load it at every start, and one
they can't read, cut short by a quit while it was being written, makes
every start quit before drawing anything, however often the app is made
again, as that folder outlives a rebuild (`HerSettingsFile`):

- **After every run the game's log says ended cleanly**, the wrapp keeps a
  copy of it in its own `wrapp-settings/last-good-game-settings/`, not the
  game's folder.
- **When the log says the game couldn't read it**, the wrapp sets it aside
  beside where it was, as `Attic.hia (unreadable <time>)`, never deleting
  it, puts that copy back, and starts the game afresh
  (`--after-game-settings-restored`). With no copy, it starts the game
  without one (`--after-game-settings-reset`), which the game takes as a
  first launch, its options at their defaults.
- **A copy put back that fails too** is set aside as well, and the game
  started without one. A failure after a start without one shows the
  error.
- **The started-afresh launch says what was done**: a line in the loading
  window as the game starts, and once it has drawn, the window stays up
  over it (floating, without taking its keys) saying the settings were put
  back or reset and that the saved games are fine, until OK. The game
  plays on beneath it.

Only the games with `Debug.LOG` are covered. The Captive Curse keeps an
`Attic.hia` too but no log, and a damaged one hangs it with no window
rather than making it quit, so its launch just seems stuck
([its notes](../Bundles/nancy-drew/captive-curse/notes/settings-file.md)).
The file's name and the log's lines about it are the nancy-drew module's
`clean-exit-log.yaml`. The file's state goes in the failure report
([failure-reports.md](failure-reports.md)).

### Signs of progress

`LaunchActivityMonitor` samples once a second, from when the window shows
until the game's window appears, and hands each sign to the clock:

| Sign | What it is |
| --- | --- |
| `cpu` | Wine's programs (or ScummVM) used at least `busyCores` of CPU since the last sample |
| `newProcess` | A Wine program started |
| `output` | Wine, Steam or the game printed a line |
| `steamLog` | Steam wrote to its logs |
| `steamLaunchStep` | Steam's launch of the game moved on to its next step (`SteamLogs.launchStep`) |
| `steamInterfaceStep` | Steam's interface, still loading, moved on to its next start-up step (`SteamLogs.interfaceStartup`) |

It counts only the game's own Wine — programs working in another prefix
are another game's, which would keep a stuck launch looking busy — and
leaves out what the wrapp runs itself to check on the launch: Wine's
desktop is checked for with `reg.exe`, a Wine program of its own each time,
and `wineserver`'s CPU is mostly its work for those checks. Counted, they
made a stuck desktop look busy. Each stage says which signs count
(`countsAsProgress`): Steam's update counts only its own progress lines,
connecting to Steam only the time, since offline Steam keeps retrying —
and logging — for ever, and Steam's interface loading only its own start-up
steps (below).

Each sample is logged at `.debug` while the window waits, as
`[Launch] 12s: Wine CPU 0.41 cores; cpu +game.exe`, so a launch log shows
afterwards what a slow or stuck launch was doing.

### Steam's own steps

While Steam starts, the window follows its bootstrapper and its client
through their logs (`SteamLogs`; [steam.md](steam.md#driving-steam)):
"Starting Steam…", then "Updating Steam…" with a progress bar while it
updates itself (`.updatingSteam`), "Connecting to Steam…" once the client
is trying to sign in (`.connectingToSteam`), the sign-in prompt if it needs
one, then "Steam is still starting…" while its interface loads, and "Steam
is starting *Title*…" once it is up. An update's download is reported
about four times a second, so 30 s without a new line is a stalled update,
whatever the load.

Steam starts a game only once its interface — a web page its web helper,
`steamwebhelper.exe`, loads — is running, and it signs in well before that.
Loading the page took 50–67 s on an idle Mac the first time Steam ran, and
87 s on a heavily loaded one (SECOND-CHANCE-E), and in that stretch no
log of Steam's gets a line and Wine's own programs stay idle: counted as
Steam starting the game, it looked stuck, and the window said the launch
may have failed while Steam was still getting there. So while the web
helper's log (`webhelper.txt`) shows the page loading and the interface's
own log (`webhelper_js.txt`) has no `SteamUI:` line yet, the window shows
`.steamLoadingInterface`, slow after 90 s and possibly failed after 150 s
and 120 s with no new start-up step (`Startup - webhelper launched`, a
page's `STARTUP` steps), three times those on a busy Mac. Once the
interface runs, or Steam's launch logs a step, the stage is Steam starting
the game, with its clock started afresh. If Steam ever stops writing those
lines, the launch just stays in that stage with its longer times until the
game's window appears.

## The Dock

A Wine game runs in a process of its own, which Wine's Mac driver makes a
regular app with its own Dock icon and menu bar. The wrapp stays in the Dock
beside it, and clicked there, or chosen in Cmd-Tab, brings the game forward
(`GameLauncher.bringGameForward`, from `applicationDidBecomeActive`): it hands
activation to the game's process and activates it, which only an active app
may do, so a Dock click's reopen, which arrives before the wrapp is active,
leaves it to the activation that follows. It doesn't while one of its own
windows is up, such as the log window in debug mode. A ScummVM game's wrapp
still hides itself from the Dock once the game's window appears, leaving
`scummvm`'s icon.

The wrapp keeps App Nap off for as long as it runs
(`ProcessInfo.beginActivity`, in `main`). Behind the game, macOS napped it
within a minute, every thread down to priority 4, and with every core busy
a napped wrapp never got the CPU: it couldn't see the game end, quit when
asked (a SIGTERM went unhandled for minutes), end Wine or write its log
until the load went.

Taking the game's own icon away, by making its process an accessory app,
was tried and undone: Wine's Quit (⌘⌥Q, its menu) then hung White Wolf for
good, where with the icon and menu bar it quits cleanly.

## Closing

The same window says when a wrapp is taking a moment to quit, whether
someone quit it or the game ended by itself: the wrapp waits for Wine to
finish before it exits. Wine's server, and with it Wine's services and
desktop (`WineServer.systemPrograms`, `lsass.exe` among them on Wine 11), lingers 3 s after its last program
ends, so once only those are left they are stopped (`wineserver -k`) rather
than waited out — routine, so not shown as a step below. Once a quit has run for 6 s
(`QuitStep.showAfter`), so that a usual one shows nothing, the window comes
up with a spinner, "Closing *Title*…" and that it's taking a little longer
than usual, without taking the focus. Its
line beneath follows how firmly the game is being ended, from
`WineServer.shutDown`'s steps: waiting for it to finish, Steam closing (and
saving its sign-in), asking it to stop (`wineserver -k`, which first waits,
up to 2 minutes, for any winedbg writing a crash's backtrace to the log, as a
session ended under it loses the backtrace: `WineServer.waitForCrashReports`), and making it stop
(`-k9`, and then each of its programs, which outlive the server). While
the Mac is heavily loaded each step waits three times as long
(`GameLauncher.quitPeriods`), since there Wine takes 4–5 s to end by itself
against 5 s before it is asked to stop. It never replaces the error window: someone reading why the game
failed keeps that. Quitting from the error window still waits for Wine, but
says nothing more.

A quit lets the pre-started desktop go first (`releaseDesktop`, as the
game's own end does): its `start.exe` keeps the Wine session alive, so
without that a quit could never end by itself in its grace period.

## How a launch ends

`GameLauncher.launchGame` returns a `LaunchOutcome`, and `main` decides from
it what to show: `.notStarted` (the player left another game holding Steam,
or quit first) and `.failedAndTold` (Steam's alert already said why) show
nothing more; `.ended` carries the exit code, whether the run ended badly
(`handleGameTermination`'s judgement, which also reports it) and whether the
game's window ever appeared. The loading window closes only once the game's
window appears, so a game that dies before then (ScummVM included, which has
no quit check) gets the error window in its place, rather than the wrapp
vanishing. A game that fails after its window appeared is reported but shows
nothing, as before. Steam and the desktop are finished (`finishSession`)
after the error is up, so it isn't held back while Steam closes, and the
wrapp counts as closing (opening it again starts it again once Wine has
finished) from the moment the game has gone.

## Under load

With other programs on every core
(at the priority a Terminal's or a browser's run), Wine 10 takes 20–30 s to
bring its desktop up and a game 25–50 s to start, and Steam minutes to sign in;
with a performance core or two free it starts in seconds, so it is a cliff, not
a slope. Wine 9 was worse: its desktop waited minutes, or never came up, with
Wine almost idle — a wrapp still on it should be rebuilt. Load at a lower
priority (20, a LaunchAgent with no `ProcessType`) doesn't slow Wine at all,
which matters when making load to test with
([docs/wrapp-launch.md](docs/wrapp-launch.md#measurements)), as does making it
with loops that compute rather than call the kernel. Work that must happen
under load can't run at `.utility`, which waits a minute at a time there (the
log's drain queue did), and the wrapp keeps App Nap off: napped behind the
game, at priority 4, it didn't run at all
([docs/wrapp-launch.md](docs/wrapp-launch.md#the-dock)). `SystemLoad`
(`SecondChanceKit`) measures it — other programs' CPU in cores, against the
performance-core count, heavy at all but one. Other programs leave out
whatever the process measuring started, and what that started, so neither a
build's copies nor a wrapp's own diagnostics (the `sample`s of a slow launch)
count; another user's program counts under its own name, though `ps` shows it
in brackets. the load average is useless here,
since starved Wine threads push it past 100. Every log header carries a `load:`
line, `SystemLoadMonitor` logs `[Load]` lines while the Mac is heavily loaded
during a build or wrapp run, and a failure summary gives the load now and over
the last ten minutes; a wrapp's loading window says so while the Mac is heavily
loaded (`SystemLoadMonitor`), and gives the launch three times as long before
it says it may have failed ([docs/wrapp-launch.md](docs/wrapp-launch.md)); and
the integration test gives such a Mac a minute to ease before each build and
launch, then tests the game anyway, noting the load
([testing.md](testing.md)).

Slow isn't stuck. A Wine program that stays stuck once the load has gone
isn't held by the load: the load made a race wider, and a lock cycle closed
that nothing will open. A `sample` of the stuck process (a diagnostics
bundle has one, next section) shows it. Steam's web helper deadlock is one
([wine.md](wine.md#steams-web-helper-deadlock)): a thread suspended inside
`dlopen` holding dyld's lock, seen only on busy Macs, and permanent.

## Diagnostics bundles

A badly starting Wine game leaves a diagnostics bundle in
`~/Library/Logs/SecondChance/diagnostics/<slug>-<time>-<reason>/`
(`StartupDiagnostics`): no window 8 s after the game process appears (each
threshold stretched by `LoadingStage.heavyLoadFactor` on a heavily loaded Mac)
(`slow-start`), Wine's unhandled-exception line (`crash`), still no window at
25 s (`hang`), an exit before any window (`exited-before-window`), Wine's
launcher exiting before the game's exe appears (`exited-before-game`), or the
game quitting within 15 s of its window, unless it was asked to (`quit-early`), the running game
freezing (`frozen`, [above](#a-game-that-freezes), with `freeze.txt` and a second look in
`20s-later/`) — and, at any stage,
Wine's desktop included, when the loading window says the launch may have
failed (`stalled`), or whenever the wrapp gets SIGUSR1 (`manual`; sent twice a
minute apart, the same stacks tell stuck from slow). Each holds a `sample` of
the game process's thread stacks and of every other Wine process of its
session (`explorer.exe`, `wineserver`, …) taken at the same moment (only its
own: `sample` stops a process while it reads it, and another session's
`wineserver`, stopped like that beside a slow launch, killed that session's
programs), `top`, the process
list (taken first, before a crashing game can exit),
display/lock/screen-sharing state, the game's system log, the last 300 Wine
output lines and the wrapp's whole log so far. Each sample is read for a
program stuck for good on a thread suspended inside dyld (`WineLockCycle`,
the cycle [Steam's web helper](wine.md#steams-web-helper-deadlock) met):
one found is logged as an error, listed in the bundle's `lock-cycle.txt`,
and tagged on the launch's report (`wine_lock_cycle`). The newest 10 are kept (none
under 15 minutes old, which may be another game's still being written) and the
wrapp log names the folder. **No `winedbg` in a capture:** it attaches to every
program in the session, and one stopped while attached (it took minutes on a
loaded Mac) ended the game it was looking at, or left it suspended. Every
launch also keeps its log in
`~/Library/Logs/SecondChance/<slug>/launch-<time>.log` (newest 10).
`SECOND_CHANCE_DIAGNOSTICS=0` turns it off and
`SECOND_CHANCE_DIAG_SLOW_SECONDS` moves the threshold — set it to `1` to force
a bundle and check the capture works.

## The save warning when scripting a launch

Launched by hand
(`open`, its `Contents/MacOS/WrappTemplate`, `sc wrapp run`), a wrapp whose
engine is Wine (Steam's included) shows a save-progress warning and doesn't
start the game until someone clicks **I Understand** — Wine's desktop, and
Steam for a game that needs it, start behind it — so a script that launches a
wrapp and waits for the game waits for ever on an unattended Mac. The wrapp
skips the dialog when `~/Library/Application Support/<bundle
id>/wrapp-settings/dont-show-save-warning` exists (`InfoWindowController`; for
a wrapp built before volumes, `<bundle id>/dont-show-save-warning`). Create it
for the experiment and remove it afterwards, as it is the player's own setting.
`SECOND_CHANCE_APP_SUPPORT_DIR` names a folder in place of
`~/Library/Application Support`, where the wrapp keeps its folder, with the
game's saves and the settings some games keep beside them
([below](#user-files)); WrappPuppeteer sets it to an empty folder for each
launch, so a test always meets the dialog and never reads or changes the
player's saves and settings.

## User files

A wrapp built from a bundle keeps everything of the person's in one folder
named by its bundle id (`au.gare.callum.second-chance.program.<namespace>.<name>`),
as a Mac app does (`UserFilesLayout`):

```text
~/Library/Application Support/<bundle id>/
  stores/app/<store>/  the game's saves, and the settings it keeps beside them
  wrapp-settings/      Second Chance's settings for the wrapp
```

These are the app's own stores, which its launch mounts
([wrappfile.md](wrappfile.md#stores)): `wine-documents`, a Wine game's
Documents and A: drive; `scummvm-saves` and `scummvm-settings` for ScummVM.
The manifest's `volumes:` say what each holds, recorded in the wrapp's
`WrappLock.json` with the patterns that say which files belong to each. A
wrapp built before stores kept them in `volumes/`, which its next launch
renames `stores/app/` (`UserFilesLayout.moveVolumesIntoStores`). Wrapps built before bundles had another id
(`au.gare.callum.SecondChance.nancy-drew.<slug>`) and kept their saves loose in
its folder, so every launch, and every build, moves that folder in
(`UserFilesMove`) from each id the manifest lists in `former-bundle-ids`:

- Its files go to the volume whose patterns they match, Second Chance's own
  settings files to `wrapp-settings/`, and the rest to the volume the game
  saves in. The old folder becomes a link to that volume, so an old wrapp
  still installed carries on finding its saves.
- A folder whose files all go to one volume is renamed whole; otherwise each
  file moves on its own and the folder becomes the link once empty. A marker
  says a move began, so a run cut short only makes the link next time.
- Nothing is overwritten: a file whose name is taken stays, and the one coming
  in is kept beside it as `<name> (from <date>).<ext>`.
- One mover at a time (a lock in Application Support), and none while a game
  with the old or the new id is running. ScummVM's settings, kept in
  `~/Library/Preferences/<old id>.ini`, move into `scummvm-settings` too.

With nothing to move it is one `lstat` per former id. A build under test moves
files only in the folder `SECOND_CHANCE_APP_SUPPORT_DIR` names, never the real
one. A wrapp with no lock, one built before bundles, keeps everything loose in
its folder, as it always did (`UserFilesLayout.arrangement`). One whose launch
mounts no store a module keeps saves in (SkiFree keeps nothing; Iji, Icy Tower
and LaserTank keep theirs beside the program through files mounts) still has
`wrapp-settings/`, and a Wine program's Documents in `wine-documents`. Until
2026-11-08 such a wrapp kept its settings loose instead, so its launch moves
any it finds there into `wrapp-settings/` (`UserFilesLayout.moveLooseSettings`).

## Measurements

The numbers come from launches timed on an M1 Max (8 performance and 2
efficiency cores) under 0–14 busy loops at normal priority, and from 529
launch logs kept by two Macs before that
([the plan](historical-plans/2026-10-22-launch-timing.md) has how, and what
went wrong first). Seconds from the start, or from the save warning's
confirmation, to the game's window:

| Game | Busy loops: 0 | 4 | 7 | 8 | 10 | 14 |
| --- | --- | --- | --- | --- | --- | --- |
| Old Clock (Wine, DirectDraw) | 3 | 3 | 4 | 5 | 46 | 26 |
| Haunted Carousel (Wine, DirectDraw) | 3 | 3 | 4 | 5 | 48 | 23 |
| Secrets Can Kill Remastered (Wine, Direct3D) | 6 | 4 | 8 | 14 | 48 | 31 |
| Sea of Darkness (Wine, Direct3D) | 4 | 4 | 6 | 10 | 37 | 29 |
| Stay Tuned for Danger (ScummVM) | 3 | 3 | 3 | 3 | 3 | 3 |
| Curse of Blackmoor Manor (through Steam) | 25–29 | 29 | 40 | 59 | 343 | 286 |
| Warnings at Waverly Academy (through Steam) | 32 | 30 | 46 | 62 | 425 | 277 |

- **Load only matters once every core is busy.** Up to the performance-core
  count a launch barely slows; past it, Wine's desktop alone takes 20–30 s
  and Steam's sign-in minutes. The busy loops have to run at the priority
  real programs do (31): run at 20, as a LaunchAgent with no `ProcessType`
  gives, they never slowed Wine at all.
- **A slow launch keeps showing signs; a stuck one doesn't.** On a Mac with
  every core busy, Wine's programs used the CPU almost every second, and the
  longest a working launch went without any sign was 7 s for a Wine game,
  83 s for Steam's start and 33 s for Steam starting the game. With the
  game, or Wine's desktop, paused, Wine idled at 0.00–0.03 cores and showed
  nothing.
- **Steam's own programs are no sign either way.** They used 0.2–0.3 cores,
  and wrote to Steam's logs, whether Steam was launching the game or idle
  with the game running.
- **Steam's `ShowInterstitials` step can wait 30 s by itself**, with nothing
  else stirring (68 launches: mostly 1–3 s; then 10–16 s five times, and
  30 s once).
- **Wine 9 was different.** A wrapp still on Wine 9 waited 30–110 s for its
  desktop with Wine almost idle, even under low-priority load that slowed
  Wine 10 not at all, and with every core busy never brought it up in ten
  minutes. A wrapp built before the Wine 10 upgrade should be rebuilt.

With the numbers above, a stuck launch now says it may have failed after
30 s (Wine game), 120 s (Steam's start), 150 s (Steam's interface loading,
[above](#steams-own-steps)) or 60 s (Steam starting the game),
or 180 s for a game Big Fish's launcher starts (`bigFishStartingGame`, slow
to say so after 120 s: its copy protection runs first, and White Wolf's
window took 77–90 s on an idle Mac; [big-fish.md](big-fish.md)),
three times that on a heavily loaded Mac, against 50 s, 10 minutes and 5
minutes before, when a busy Mac never said so at all.
