# Big Fish Games

Big Fish Games sells 30 of the Nancy Drew games, as downloads its own app, the
**Game Manager**, installs. The Big Fish source builds a wrapp from a game the
person owns there: the Game Manager runs in the build's Wine prefix, they sign
in in its own window, pick one of their games, and it downloads, installs and
activates it. As with Steam, the Game Manager's window is only seen for the
sign-in: otherwise its windows are kept off the screen
([hidden windows](wine-in-process-helpers.md#hidden-windows)), it has no Dock
icon (its `ActivationPolicy`, set by the big-fish module), and Second
Chance's own window shows what it is doing.

## What Big Fish ships

- **The Game Manager** (version 4.0.1.5 when this was written) comes from
  `bfginstaller35.exe` on Big Fish's CDN, the same file for everyone (a game's
  "free trial" download from the website is a small stub that fetches it). It
  installs into `C:\Program Files (x86)\bfgclient` (about 730 MB) and is a
  Chromium (CEF) app: its whole window is one web page, from
  `C:\ProgramData\Big Fish\Game Manager\resources`.
- **A game** is identified by its SKU, `F<product>T1L<language>`: `F2435T1L1` is
  product 2435 (The White Wolf of Icicle Creek) for Windows (`T1`) in English
  (`L1`); `L2` is German and `L4` French. The catalog keeps each game's product
  number (`GameInfo.bigFishProduct`, from its bundle's `big-fish` edition), so
  any language's edition maps to it (`BigFishSKU`,
  `GameInfoProvider.game(forBigFish:)`). `T2` is the Mac version. Big Fish
  sold some of the games for the Mac once, and their owners' accounts still
  list them (`F6180T2L1`), but its shop has had none, for sale or as a trial,
  since at least January 2027, and the Game Manager here is the Windows one. An
  account with only those gets `bigFishOnlyMacVersions`.
- The Game Manager downloads a game's installer (Big Fish's own NSIS wrapping
  tool) and a split 7z archive into `C:\BigFishCache\GameManager\GameDB\<SKU>`,
  and installs it into `C:\Program Files (x86)\Nancy Drew - <Title>`. The folder
  holds:
  - the game itself, its `.exe` wrapped in **Armadillo**, a 2000s DRM wrapper;
  - Big Fish's DRM launcher, also Armadillo-wrapped, with a random name
    (`rvlrkpp.exe`, `wqxgxgg.exe`): what the Game Manager runs to activate and
    start the game;
  - `bfgstate.xml`, which names the SKU, the launcher (`executablePath`) and,
    for a trial, its length;
  - `LaunchGame.bfg`, the message Big Fish's own Play shortcut sends.

  Its installer also runs Microsoft's DirectX web setup, which isn't needed.
- **Activation**: after installing, the Game Manager runs the launcher to
  activate the game for this computer (DRM1, against
  `activation.bigfishgames.com`). A trial's 60 minutes are kept in the prefix.

## The build

A game's Big Fish edition has a stage, `big-fish`, built `FROM
--module=big-fish@1 manager`, the big-fish module's own stage
(`Modules/big-fish/stages/manager`, itself built from the wine module's
prefix), the same shape as Steam's ([steam.md](steam.md#building)):

```dockerfile
FROM --module=big-fish@1 manager AS big-fish
DO pre-install-setup                    # the bundle's: nancy-drew, the icon, the saves volume
DO big-fish.install --game=${input.game} --into=${const.install-dir}
DO nancy-drew.configure-ini --into=${const.install-dir}
LAUNCH --wine.graphics=direct-3d \
    --big-fish.exe=${const.program} "big-fish:${const.install-dir}/LaunchGame.bfg"
```

The manager stage installs the Game Manager (`BIG-FISH.MANAGER`, its
installer a `fetch` mount pinned by its sha256) and has ⌘ act as Ctrl in its
window (`WINE.REGISTRY`). The `install` function
(`Modules/big-fish/functions/install`) has the Game Manager download, install
and activate the game, declining DirectX's setup (`BIG-FISH.INSTALL
--decline-directx`), and makes `--into` a link to the folder it installed
the game in, then signs out and takes the account out of the prefix
(`BIG-FISH.SIGN-OUT`). The launch is the folder's `LaunchGame.bfg`, which
Big Fish's DRM starts, naming the program it starts (`--big-fish.exe`) for
the wrapp to find the game's process by. A DirectDraw game's stage also has
`DO big-fish.cnc-ddraw` (`Modules/big-fish/functions/cnc-ddraw`), after the
wine module's cnc-ddraw: cnc-ddraw then hooks the Windows functions
themselves (`hook=2`) rather than the game's imports, which Armadillo
rebuilds after cnc-ddraw has patched them. Without it the game read the
unscaled mouse, so in fullscreen its cursor sat at the picture's edge and no
click reached its menu.

Under Armadillo the game runs as two processes of the same `.exe`, and the
window is the second's; the first, its launcher, ends once an owned game has
started, while a trial's stays as long as the game. So the wrapp watches the
process whose window it found, not the first it saw, to tell when the game
has ended (`GameLauncher`, `windowMayBeAnotherProcess`). Its in-process
helpers reach an owned game through every program of its Wine session, as a
Windows service starts it
([wine-in-process-helpers.md](wine-in-process-helpers.md)). A ScummVM game's stage installs it
in a stage of its own and copies its data into the app, which keeps no Wine
and so no Game Manager.

`BigFishWrappBuilder` (`SecondChance/Builders/`) builds through the runner
([wrapp-build.md](wrapp-build.md#the-runner)), its steps carried out by the
big-fish module's executor (`BigFishExecutor`: `MANAGER`, `INSTALL`,
`SIGN-OUT`). A game picked from the app is picked first, in a tree of the
manager stage's own (`BigFishWrappPreparer.prepare`) where the Game Manager
signs in and lists what the account owns, which is thrown away after, the
sign-in kept for the build; a game named up front is found among what the
account owns as `INSTALL` runs. Step by step:

1. **The game named up front**, if any: `BIG_FISH_GAME_SLUG`, which a headless
   run must set. `BIG_FISH_TRIAL=1` builds that game's free trial instead (its
   English edition), with no sign-in and no library: it is for the
   integration tests, which can then try every game Big Fish sells. A trial
   wrapp records `BigFishTrial` in its settings.
2. **The Game Manager is installed** in the manager stage's tree
   (`BIG-FISH.MANAGER`, through `BigFishWrappPreparer.installGameManager`),
   restored from its layer when there is one. `bfginstaller35.exe` is the
   stage's `fetch` mount, which the runner puts in place through the
   download cache, and used only when its sha256 is the one the stage pins. Big Fish replaces the file
   at that address whenever it updates the Game Manager, so a build then
   fails at the hash, rather than installing something nobody has tried,
   until the stage is updated with the new one. Its `/S` isn't silent: it
   relaunches itself for administrator rights, and the relaunch stops on its
   licence page. `big-fish-game-manager-setup.au3` (in the app's Resources)
   clicks whichever of its buttons is live (`I Agree`, then `Next`, `Install`,
   `Finish` or `Close` if a build of it shows them) until `bfgclient.exe` is
   there and the wizard has gone. The installer starts the Game Manager as it
   finishes; only one runs in a prefix (a second hands over to the first and
   exits, so its DevTools port never answers), so the session is ended there.
   AutoIt and the installer are staged under `C:\second-chance-big-fish` and
   removed after. ⌘ is made to work as Ctrl for the Game Manager alone
   (the stage's `WINE.REGISTRY` steps: `LeftCommandIsCtrl` and
   `RightCommandIsCtrl` under Wine's `AppDefaults\bfgclient.exe\Mac Driver`),
   so ⌘C and ⌘V work in its sign-in form: Wine otherwise keeps ⌘ for its own
   Mac menu, and a Windows program knows only Ctrl. The installer runs Big Fish's `epoch.exe`, which searches
   every drive, folder by folder, for a `bfgextstate.json` a Big Fish CD
   would have. Given a drive showing the whole Mac, as Wine's Z: is unless
   it's taken away, that takes hours through Wine, with the installer
   looking stuck on "Execute: …\bfgclient\epoch.exe"; a prefix has no such
   drive ([wrapp-build.md](wrapp-build.md#what-a-wrapp-holds)), so it
   searches only C:.
3. **It starts** with its DevTools port (`BigFishGameManager.start`), in the
   picking tree and again in the edition's, for `BIG-FISH.INSTALL`. The port
   is a free one the system gives (`DevToolsPage.freePort`), but never 65535:
   the Game Manager's Chromium (75) takes `--remote-debugging-port` only
   below it, and given 65535 opens no DevTools at all and says nothing, so
   its page would be waited for until the start's 10 minutes ran out. The
   system's ephemeral ports reach 65535, so about one start in 16,000 drew it.
4. **Sign-in.** A sign-in kept from an earlier build is put back first
   ([below](#the-kept-sign-in)), so the Game Manager usually starts signed
   in, and already signed in is fine. Otherwise, from the app, the
   Game Manager's sign-in form is opened and, once it's there, the page is
   restyled to show that dialog alone, centred in the window, without its close
   button and with Escape doing nothing (`Script.signInOnly`); only then is
   the window, hidden until now, shown and brought forward, and brought
   forward again whenever the person comes back to Second Chance other than
   by clicking its window (`SignInWindowFollow`, as for
   [Steam](steam.md)). It stays the
   Game Manager's own size: the Game Manager holds its window at its
   minimum, which is far bigger than the dialog, whether macOS or Windows
   (AutoIt's `WinMove`) resizes it. The progress screen tells
   the person to sign in there, and the build looks every 2 s for up to 30
   minutes, failing if the Game Manager quits. Once they have signed in, the
   window is hidden again (`hideWindow`). The
   person's password never passes through Second Chance. A headless build
   can't ask anyone, so it fails (`bigFishSignInRequired`) unless it's the
   test harness's: `BIG_FISH_TEST_SIGN_IN=1` with `BIG_FISH_EMAIL` and
   `BIG_FISH_PASSWORD` fills in and sends the Game Manager's own form
   (`signInForTesting`).
5. **The game.** The account's library (`ownedGames`) is matched to the
   catalog by product number, so every language edition is a choice of its
   own, labelled with its language when it isn't English; they're offered in
   the order the games came out, in Second Chance's main window as Steam's
   are (`WrappBuildViewModel.ask`). The build publishes
   `.bigFishGamesOwned`. A game named up front takes its English edition if
   the account has it, else any edition it has.
6. **Download, install, activate** (`BIG-FISH.INSTALL`). `downloadNewGame` with
   `downloadFullVersion` false for a trial. A game bought is asked for only
   once the page has the Mac's hardware ID (`GM.data.userData.hardwareID`,
   which the native side sends as `hardwareIDUpdate` a while after it
   starts), asking for it as the page itself does, for up to 15 minutes:
   the game is activated with it the moment it's installed, and without it
   the page puts up error 1401 ("Unable to find the hardwareID") and the
   game fails, as a White Wolf build's did on a loaded Mac in December 2026.
   Then the game's state is read every
   2 s for up to 4 hours. Downloading and installing show their progress.
   Activation ("Activating the game", with no percentage) has no state of
   its own for a game bought: the Game Manager runs the game's Big Fish
   launcher a few times, each slowed by its copy protection (White Wolf's
   took 2½ minutes), while it still says it's installing, at 100%. So the
   install at 100% is activation, as are a trial's unlocking (state 18), the
   wait after installing, and a ready state before the game's folder has its
   `bfgstate.xml`. A failed state fails
   the build as a download, install or activation failure, and so does the
   Game Manager quitting. So does an error its page puts up for a person
   (`BigFishGameStatus.pageError`), which the status script notes by
   wrapping `GM.overlay.open` on its first look: some errors exist only as
   that overlay. An activation its own code fails (error 803, "This game
   could not be activated") leaves the game installing at 100% for ever,
   and a build waited out the test's timeout on one (December 2026). The
   codes 801–811 and 1401–1402 are activation's; any other fails the step
   the game was on. A failed build's log ends with the last 40 lines of the
   Game Manager's own, `bfglog.txt` (`GAME_LOCAL_ACTIVATION_BEGIN` without
   its `END` is an activation that failed), as its prefix goes with the
   build. A page that doesn't answer 15 times in a row fails the build. In
   one December 2026 run the Game Manager's page stopped answering for good
   partway through a trial's install, with Wine's loader lock held in it
   (`loader_section … wait timed out`) and nothing seen of what held it. So
   after two in a row the build samples the Game Manager's main process,
   keeps the sample in `~/Library/Logs/SecondChance/diagnostics/` and logs
   whether it shows the lock cycle of
   [Steam's web helper deadlock](wine.md#steams-web-helper-deadlock) (it
   didn't, the one time since); a launch whose Play can't be pressed for the
   same reason does the same before it gives up. And when the Game Manager's
   state and percentage haven't moved for 10 minutes (`stallLookAfter`; a
   trial's install once sat at 99% for 40), the build lists its Wine
   programs with their CPU and samples each but the Game Manager's own,
   once. The samples keep their own newest 20 there, apart from the wrapps'
   diagnostics bundles, whose pruning once took the only one.
   Meanwhile, as `--decline-directx` says,
   `big-fish-directx-cancel.au3` cancels Microsoft's DirectX web setup, which
   each game's installer starts and would otherwise sit on its licence page.
   Then `--into` is made a link to the folder the game went in.
7. **Keep the sign-in, or sign out** (`BIG-FISH.SIGN-OUT`). The wrapp mustn't carry the sign-in,
   and an owned, activated game plays signed out. A person's sign-in is kept
   for the next build ([below](#the-kept-sign-in)): the Game Manager is shut
   down signed in, and its values saved. The test harness's account is
   signed out instead, waiting until the page says so. (Neither for a
   trial, which never signed in.) Either way the account is then taken out
   of the prefix. Signing out isn't enough on its own: the Game Manager keeps the account's
   access and refresh tokens and email in
   `HKCU\Software\Big Fish Games\Client`, and its browser profile
   (`C:\ProgramData\Big Fish\cef`) keeps the store's session cookies, so
   `BigFishWrappPreparer.forgetAccount` deletes those values and the profile
   (which the launch doesn't need; the Game Manager makes a new one if it runs).
8. **Configure.** The rest of the edition's steps (cnc-ddraw for a DirectDraw
   game, its `.ini` settings, the icon). The wrapp records the plan's launch,
   whose program a build checks is there, and for an older Second Chance
   `BigFishLaunchFile` (the launch's `LaunchGame.bfg`, from the root of C:)
   and `BigFishSKU`, and keeps the Game Manager: its `bfgprocess.exe` and
   `bfggameservices.exe` start the game, as the wrapp's `big-fish` module has
   them (`BigFishRuntime`, [wrapp-launch.md](wrapp-launch.md#modules)). A game
   ScummVM runs (Haunted Mansion, Royal Tower) is a ScummVM wrapp of its data,
   copied into the app, as from Steam. No official Her Interactive patch is
   applied to a Big Fish copy: its stage has none.

A failure anywhere shuts the Game Manager down (the executor's `finish`),
keeps a person's sign-in, and removes the build folder. `BigFishWrappBuilderTests` drives all of this with a fake Game Manager
and a fake preparer.

## The kept sign-in

As with Steam, a person signs in once, and later builds use that sign-in
(`BigFishSessionStore`). The Game Manager keeps it as six values in
`HKCU\Software\Big Fish Games\Client` (`BigFishGameManager.accountValues`):
its access and refresh tokens, when each expires, and the account's address.
It starts signed in from those alone, without its browser profile, which is
226 MB of mostly cache. So after a build the person signed in to, once the
Game Manager has stopped and Wine has written its registry, those lines of
the prefix's `user.reg` are kept as a `.reg` fragment in
`~/Library/Application Support/SecondChance/stores/big-fish/sign-in/sign-in.reg`,
the big-fish module's `sign-in` store (`Modules/big-fish/stores`; Second Chance
moves one from the old `…/SecondChance/BigFish/` as it starts) (readable by
the person alone), and the next build `reg import`s it before starting the
Game Manager. A build that fails after the sign-in keeps it too, so trying
again doesn't ask again. The build isn't signed out with the Game Manager's
own sign-out, which may end the sign-in with Big Fish as well; the values
are taken out of the wrapp instead.

The refresh token lasts about a week from when it was last used. A kept
sign-in that has run out finds the Game Manager signed out, and the person
signs in as before, which keeps the new one. Neither a trial nor the test
harness (`BIG_FISH_TEST_SIGN_IN`) uses or replaces it. *Sign Out of Big Fish
Games*, in the Second Chance menu while one is kept (`StoreSignIns`),
deletes it; the games already built play as before, as they never had it.

## Testing

`BigFishWrappBuilderTests` runs the whole build against a fake Game Manager in
the unit run. Real builds come from `sc`:

```bash
./sc wrapp build white-wolf --from big-fish                    # the full game, as the test account
./sc wrapp build white-wolf --from big-fish --big-fish-trial   # its free trial, signed out
./sc test integration --source big-fish [<slug>…]              # owned games
./sc test integration --source big-fish-trial [<slug>…]        # every game's free trial
```

**The test account.** A headless build has nobody to sign in, so the full
game signs in with the account in the repo's `.env`, `BIG_FISH_EMAIL` and
`BIG_FISH_PASSWORD` (`.env.example`). `sc wrapp build` reads them and hands
them to the app with `BIG_FISH_TEST_SIGN_IN=1`; `sc test integration` passes
them to the test host as `TEST_RUNNER_BIG_FISH_EMAIL` and `_PASSWORD`, and
only when the owned suite runs, and `IntegrationTestInput` sets
`BIG_FISH_TEST_SIGN_IN` for its builds. Neither is ever printed. Without them
`--from big-fish` refuses to start (unless `--big-fish-trial`), and the owned
suite skips itself and says why.

The two suites, in `BigFishInstallIntegrationTests.swift`, go through
`IntegrationGameRun` like the others and reserve disk as a Steam build does,
since the download's size isn't known beforehand:

- **Big Fish install — per game (owned)** (`BigFishOwnedInstallIntegrationTests`,
  `--source big-fish`) builds each game Big Fish sells that the account owns,
  one at a time, build and launch together (`IntegrationStages.bigFish`):
  each build signs the one account in and out. The first build's
  `.bigFishGamesOwned` event tells the suite which games the account owns,
  and the rest of the run skips the others without building, as the Steam
  suite does. It checks the build's log has the sign-in, the library and the
  installed game in it; that the wrapp records `GameSource` `big-fish`, the
  game's `BigFishSKU` and, for a Wine game, a `BigFishLaunchFile` that is
  there; and that **no sign-in shipped**: the account's address (as it is,
  lower-cased, URL-encoded or UTF-16) is in none of the prefix's registry
  files nor anything up to 32 MB under `drive_c/BigFishCache`,
  `drive_c/ProgramData/Big Fish` or `drive_c/users`.
- **Big Fish install — per game (trial)** (`BigFishTrialInstallIntegrationTests`,
  `--source big-fish-trial`) builds every game's free trial, signed out, side
  by side with other builds. Each build's prefix is new, so each trial has
  its full 60 minutes; the launch only goes as far as the menu, which the
  wrapp reaches by pressing the Game Manager's Play Now (with its window
  hidden, and started with the game's in-process helpers armed, since the
  game it starts takes its environment). It checks the
  wrapp records `BigFishTrial` and the English edition's SKU. On Wine 10, about one
  launch in five deadlocked in Big Fish's DRM's WMI queries
  ([wine.md](wine.md#wmi-deadlock)), which then ended without starting the
  game, and 11.22 has the fix. Once the DRM (`gmActivator.exe` and the
  game's launcher) has run and been gone for 20 s without the game, the
  trial's wrapp says the launch failed (`BigFishRuntime.whileWaitingForGame`)
  rather than waiting on the Game Manager, which stays open. Then, and when
  the game's service quits without starting the game, it logs the
  end of the Game Manager's `bfglog.txt` and the game's state and last
  error on its page, which is all that says why: the game's service starts
  the launcher without a line in Wine's output. Only the
  wrapp's own prefix's programs count, there and for the launcher's checks:
  in one account a build's activator, running beside a launch, kept a
  failed launch waiting 95 s rather than 20. A Game Manager that quits
  before its page has loaded (a crash, or its Wine session ending) fails
  the launch at once: `BigFishGameManager.start` watches the process it
  started, which `wine` keeps running exactly as long as the Game Manager,
  rather than any `bfgclient.exe` in the account. It doesn't
  start it again: until 2026-12 it did, up to twice, which hid failures
  whose cause was still to find. Each start uses up one of the trial's
  launches, which stop working after three or four.

**Armadillo is slow under Rosetta.** Its child processes (gmActivator's and
the game's launcher's) decrypt themselves in place: a loop `xor`s or `add`s
each byte of the next layer on the image page it runs from, and each layer
does the same to the one after it. Under Rosetta every write to a page being
run makes the code be translated again, about 0.1 ms per byte on an M-series
Mac, the same with or without Wine, so this runs perhaps a thousand times
slower than natively: one core busy in the child, its parent idle, waiting
on debug events. On a quiet Mac an activation reaches the game in 20 to
55 s (newer games' in about 20 s), and a busy Mac, or several activations at
once in one account or several, makes it far longer. Big Fish's game service
gives up on an answer that comes after about 60 s, logging `HandleError
<SKU> 802` in `BigFishCache/GameManager/log/bfglog.txt`, and never starts
the game, so the launch clock holds its clock back while the DRM runs
([the launch clock](#the-launch-clock)). Until 2026-12 the tests also let
only one account on a Mac run Big Fish at a time (`BigFishMacLock`), which
the clock made unneeded: games are run on busy Macs, and the tests run them
as they'd be run.

Both download the Game Manager's installer once, before the first build
(`IntegrationStages.bigFishInstaller`), so builds side by side don't each
fetch it and race to save it. `sc clean downloads` deletes it with the rest
of `~/Library/Caches/SecondChance`'s downloads.

## The launch clock

Between Play Now and the game's window, three of Big Fish's programs hand
the launch along. The game service, `bfggameservices.exe` (started by the
Game Manager for a trial and by `bfgprocess.exe` for an owned game), makes a
token from the time, `TID#BFG_DRM_…::<GetTickCount>`, and starts the game's
Armadillo launcher with it. The launcher decrypts itself (slow under
Rosetta: [Armadillo under Rosetta](#armadillo-under-rosetta)), checks the
licence, sends the answer back to the service's window in one
`WM_COPYDATA`, and quits; the service then starts the game's `.exe` itself.
The service's IPC code (`bfgcommon.dll`, which the Game Manager also
loads) times each request by its clock and drops an answer that comes too
late, silently, logging nothing: Wine traces showed an answer 36 s after the
token starting the game and an identical one 61 s after it doing nothing,
the launcher's work and its answer the same in both. A launch that fails
like that fails from the time alone, the licence answered.

So the big-fish module holds that clock back while the DRM is at work, as
compensation for a Mac slower at this than the PCs it was written for. Its
`manager` stage puts a small DLL beside the Game Manager,
`C:/Program Files (x86)/bfgclient/shfolder.dll`, a proxy for Windows'
`shfolder.dll` that `bfgcommon.dll` imports, and sets `shfolder` to
`native,builtin` in `AppDefaults` for `bfggameservices.exe` and
`bfgclient.exe` (built from `Packages/Modules/big-fish/LaunchClock/` by its
`regenerate.sh`, with an i686 MinGW compiler; the `.dll` is checked in as
the module's asset). When it is loaded, and only when
`SECOND_CHANCE_LAUNCH_CLOCK_GAME` names the game's `.exe`, it points
`bfgcommon.dll`'s imports of `GetTickCount`, `QueryPerformanceCounter` and
`timeGetTime` at a clock of its own, and its `SetTimer` and `timeSetEvent`
for timers of 5 s or more at timers counted on that clock: besides its
60 s, the service gives up on a launch after 300 s with a window timer,
which a launcher starved of CPU on a busy Mac was seen to outlast (741 s).
Shorter timers, used for polling, keep real time. The clock keeps real time, except
while a program the process started is still running, other than Big Fish's
own `bfg` programs and the game: the game's launcher in the game service,
`gmActivator.exe` in the Game Manager. Then it creeps, at a fiftieth of real
time (`SECOND_CHANCE_LAUNCH_CLOCK_RATE`, from 0 to 1), so the service waits
as long as the DRM is working, however slow the Mac, and a DRM that ends
without answering is timed out as quickly as before. Once a process of the
game's name is running, or after 30 minutes, the clock jumps to real time
and stays there, so nothing measured after the game starts, such as a
trial's minutes, runs slow. No other module, program or clock is touched,
and Big Fish's files are left as they are: an unlicensed launch fails just
as before.

**It holds the clock back while the game service starts, too.** Big Fish's
programs find each other by hidden windows titled with their addresses; the
game service's is `BFG_DRM_<guid>`. When a trial's page has loaded, the Game
Manager starts `gmActivator.exe` and the game service, then looks for the
service's window every 15 ms, for 30 s of `bfgcommon.dll`'s clock, before
filling in the page's games. If the window isn't up in that time it stops
looking, and a Play Now pressed then is dropped silently: the service sits
idle until its 300 s timer ends it, and the wrapp says Big Fish's launcher
has exited without starting the game. Pausing the service as it starts makes
this happen every time (the clock creeps while `gmActivator.exe` runs, so
the looks last about 30 s after it ends). So the proxy also watches `bfgcommon.dll`'s looks: it finds
`FindWindowW` by name rather than importing it, so the proxy points
`user32.dll`'s export of it at its own before `bfgcommon.dll` runs, passing
every other caller's straight on. While a look for the game service's window
misses, the clock creeps as for the DRM, until the window is up or 10 minutes
of real time have passed, so a service that never comes is still given up
on; a pause in the looks doesn't end the wait. It logs whether it watches
them at all (`waits for the game service yes`, in the line it logs once in
place), the wait's start (`bfgcommon.dll is waiting for the game service's
window`), a pause in it (`hasn't looked for the game service's window for
10 s: still waiting`), its end (`the game service's window is up after 0.5 s
(33 looks)`, or `is up at the first look` when the service was already
running) and its cap (`the game service's window isn't up after 10
minutes`). It also logs each program `bfgcommon.dll` starts and how long the
start took (`bfgcommon.dll started bfggameservices.exe (pid 512) in 0.3 s`),
so a service that was never started shows in the log as such.

The wrapp presses Play Now only once the proxy says the Game Manager has
found the window (`BigFishLaunchClock.ServiceWatch`). A page that doesn't
answer meanwhile isn't a failure. If the 10-minute cap passes, the launch
fails at once with that reason rather than pressing a Play that would be
lost. The game service loads `bfgcommon.dll`, and so the proxy, too, and
its own look for its window (`is up at the first look`, from the service's
pid) says nothing of the Game Manager's. So the wrapp counts only the lines
of processes other than the services `bfgcommon.dll` started, read from
`started bfggameservices.exe (pid …)`.

Across December 2026's runs, a trial's Play reached the game service in two
cases only:

- It came after the Game Manager had found the window. Sometimes the Game
  Manager starts its service by itself about half a second after
  `gmActivator.exe` starts, and then finds the window within a second or so.
- It came with no look under way and `gmActivator.exe` already ended. The
  Play then started the service, and the page held it until the window was
  up.

Every other Play was lost (17 launches), their looks ending after two. A
fault in the launch clock, since fixed, ended looks like that and may
have been behind all of them ([below](#the-clock-never-steps-back)); the
wrapp still waits, as it costs nothing. Some came during a look: going as
soon as the page showed the game pressed Play 10 to 90 ms after the looks
began, because the game shows on the page at about the moment the Game
Manager starts its service by itself. Others started the service while
`gmActivator.exe` still ran: the Game Manager looked twice or not at all,
and never found the window. That happened with Play at a fixed 60 s or 75 s
after the launch began.

So Play waits for one of those two cases
(`BigFishLaunchClock.ServiceWatch.playReachesService`). The game can't
start before `gmActivator.exe` ends in either case, so the wait costs
nothing. Only when neither an activator nor a look shows within 2 minutes
does Play go regardless (`BigFishGameManager.noActivatorWait`).

The wrapp sets `SECOND_CHANCE_LAUNCH_CLOCK_GAME` for an owned game's Wine
session and the Game Manager's environment sets it for a trial
(`BigFishLaunchClock`); `SECOND_CHANCE_LAUNCH_CLOCK=0` (`--debug
no-launch-clock` on `sc wrapp run`) leaves it unset, so
the clock runs at its real rate, and the Game Manager's wait for its game
service is left alone, in a build's Game Manager too. The proxy logs to the wrapp's log as
`[launch-clock]`: when the DRM started and ended, how the wait for the game
service went, and how far ahead the clock jumped when the game started.

**A build's Game Manager has it too.** Activating a bought game runs the
launcher three times, and the Game Manager gives all of it 300 s, then error
802 ("request timed out" in `bfglog.txt`). Pausing the launcher during a build
brings it on every time. On a loaded Mac in December
2026 the Game Manager then left White Wolf in its ready state (5) with only
the error code to say so, the build took it as activated, and the app it made
asked to be activated when opened. So a build sets
`SECOND_CHANCE_LAUNCH_CLOCK_INSTALL` (no game starts in a build, so there's
none to name), and the clock creeps while the DRM runs, as in a launch. The 30
minutes then count from when the DRM started, as the download before it can
take longer, and the game's own installer (`setup_….exe`), which the Game
Manager runs as well, isn't counted as DRM. In a build the launcher is
started by the game service while the Game Manager waits on the service, so
a program any of Big Fish's started counts in both. A game that is ready with an
activation error's code fails the build as an activation that failed
(`BigFishGameStatus.phase`).

### The clock never steps back

`bfgcommon.dll` waits for the game service with
`while (timeGetTime() - start < 30000)`, unsigned, so a reading even 1 ms
before `start` ends the wait at once and what was to be handed over is
dropped. Until December 2026 the proxy's `timeGetTime` worked out its offset
from the tick count anew at each call, from two clocks read a moment apart,
which varied by 1 ms. At real speed the 10 ms between looks hid that; with
the clock creeping nothing did. When `start` happened to be the later of the
two, the looks ended after exactly two. In a build, a trial's download then
never started: the page stayed in state 16 for good, about one build in seven
on a busy Mac. Now the offset is read once, and the real time under the
clock's lock, so a change of speed can't take it back either. After changing
the clock, run `Packages/Modules/big-fish/LaunchClock/clock_check.c` under
Wine (its first lines say how): the old clock ended 269 of 400 such waits
early, the fixed one none.

## Armadillo under Rosetta

Every Armadillo-wrapped program crashed at once under Wine on Apple silicon,
with `virtual_setup_exception stack overflow … addr 0x7ffe4800`. Two things
Rosetta 2 does differently from an Intel CPU running Windows cause it. Both are
fixed in our Wine builds, which say so with `rosetta-fs-addr32` and
`rosetta-softice-probes` ([modules.md](modules.md#what-an-engine-has)); a
Wine without them can't run an Armadillo-wrapped program. (Until 2026-11
Second Chance patched Wine's 32-bit `ntdll.dll` itself as Wine was prepared,
`RosettaFaultFix`.)

1. **An `fs:` access with the `0x67` address-size prefix** (16-bit addressing in
   32-bit code). Armadillo removes each of its exception handlers with
   `pop dword fs:[0000]` encoded that way (`64 67 8F 06 00 00`). Rosetta raises
   an access violation for it instead of running it. Armadillo's handler then
   skips over it two bytes at a time, as if it were a fault it caused on
   purpose, so the handler record stays linked; its stack slot is reused, and
   the next deliberate fault calls whatever is there (0x7FFE4800) until the
   stack runs out. Rosetta runs the instruction correctly when it's
   single-stepped, which is how it was found.
2. **The Windows 9x check.** Armadillo's runtime tells Windows 9x from NT by the
   high byte of the code segment selector: 0 on NT (`cs` 0x1B, or 0x23 for a
   32-bit program on 64-bit Windows). Wine on macOS runs 32-bit code in an LDT
   segment, `cs` 0x0107, so Armadillo takes the 9x path and probes for the
   SoftICE debugger with `int 68h`, which faults (Wine reports a read of
   0xFFFFFFFF), and Armadillo gives up with "Access violation at 0x00EEC5D8".
   The selector can't change: Rosetta only runs 32-bit code in such a segment,
   and Wine's Windows version setting doesn't affect it. Without SoftICE,
   `int 68h` does nothing, and that's what the fix makes it do (`int 41h`, the
   other 9x debugger probe, likewise).

Our builds handle both where Wine dispatches an exception, in its 32-bit
`ntdll`: for those two cases Wine does what Windows would have done and
resumes the thread; anything else reaches the program's handlers as before.
That covers Armadillo's second process (it runs the game as a child under
its own debugger) as well as the Game Manager's launcher.

Red herrings, for whoever looks next:

- Wine logs "Setting debug registers is not supported under Rosetta, faking
  success" hundreds of times. Armadillo only writes DR7 = 0x155 with DR0–3 = 0
  (an anti-debugger trick); faking it is harmless.
- Wine under Rosetta pushes a single-stepped `call`'s return address 4 bytes
  too low. It only matters to tools that trace with the trap flag; Armadillo's
  own `iret` single-step trick isn't a `call` and works.
