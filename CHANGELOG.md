# Changelog

All notable changes to Second Chance.

## 2.4.0 — 2027-01-01

### New

- Add the Russian version of Curse of Blackmoor Manor. Discs in other languages are now recognised more often too.

### Improved

- Show clearer messages when something goes wrong with a disc. If the Mac stops being able to read a disc, Second Chance now says to clean it and check the drive's cable.
- Say when a Steam account has none of the games. It checks again for a short while first, and explains how to use another account.
- Say when a Big Fish account's games are the Mac versions, instead of saying it has none.
- Say when an antivirus app may be blocking a file, instead of only telling you to try again.
- Offer to reopen Second Chance if it was moved or deleted while it was open. Before, every attempt to add a game failed until you reopened it.
- Show that Steam is still starting while its interface loads, instead of saying the launch may have failed.

### Fixed

- Fix games freezing on a busy Mac. Your game's app now runs in a way that stops these freezes, and every game uses an updated version of the software that runs it.
- Fix ScummVM games never opening a window on some Macs. They now start without waiting for the Mac's voices.
- Fix Steam getting stuck on "Starting Steam" for good in some cases. Second Chance now spots the stuck part and restarts it so you can sign in.
- Fix Steam installs failing when Steam briefly lost its connection. Second Chance now waits for it to reconnect.
- Fix Big Fish games failing to start or to be added on slow or busy Macs. They are given as much time as they need, and trials are no longer restarted behind your back.
- Fix some Big Fish games failing to download after being bought, and builds waiting for hours when Big Fish couldn't activate a game. These now finish or stop with a clear failure.
- Fix fullscreen games minimising themselves and staying stuck when another app's panel, such as Spotlight, briefly took focus.
- Fix discs that are already open on the Mac failing to be read.
- Fix a wrong or empty disc 2 being kept, which made every later try fail the same way. You are now asked for disc 2 again.
- Fix the Mac going to sleep while a game is being added, which could make the build fail.
- Fix a game being blamed for quitting unexpectedly when another program, such as Steam's, crashed in the background.
- Fix disc reading hanging on a busy Mac while several games were being added.
- Fix a wrong message saying a sample program was keeping the Mac busy when a game was slow to start.

<details>
<summary>Behind the scenes</summary>

- Parallel integration runs were made reliable and three clean runs in a row were recorded. The fixes covered pipe memory use (Wine output now uses socket pairs, ps listings close their pipes), the disk service's hung probes (images are unmounted before detaching, and the attach limit and retries were removed), and ps stalls (processes are listed one by one while the kernel holds ps up, and no new ps starts meanwhile).
- The wrapp is now a universal binary that runs natively, and only Wine runs under Rosetta. This stops Rosetta freezing every thread on a busy Mac. The in-process helpers now look up the program's image instead of assuming the first loaded one.
- Every program now runs on Wine 11.23 build 9, which has the fixes for Rosetta thread freezes, Steam's web helper deadlock and a crashed macOS thread leaving a program hung.
- Steam's web helper deadlock (a thread suspended inside dyld while another holds Wine's virtual_mutex) is detected by two samples 5 s apart, and the helper is ended so steam.exe starts a new one. Diagnostics bundles also now check every sample for this lock cycle (WineLockCycle) and tag reports with wine_lock_cycle.
- Big Fish work: the launch clock creeps only while the DRM runs, counts the service's long timers, never steps back, and is armed in builds too. The Game Manager's DevTools port never uses 65535 (Chromium opens no DevTools there). Play is pressed only once the Game Manager has found its game service. The page's evaluations now time out on their own and one reader hands answers to each waiting evaluation. Builds wait for the hardware ID before downloading a bought game, and Game Manager samples are kept when its page stops answering.
- Reporting improvements: every report carries a trail of the run's last 50 steps in fixed words, build questions and answers are logged and tagged as last_question, wrapps' reports include source, edition and bundle version, failed downloads name the reason for each URL, skipped patches say how they failed, and disc reports say what the disc is on and whether its volume went.
- WrappPuppeteer: it waits for a program as long as the launch shows progress (up to 40 minutes) instead of a fixed 15 minutes, asks a game's helper hello until it answers, and gets Vision text recognition ready before launch. Reads run in a fresh process once Vision fails, with a 180 s limit. A failed run samples the wrapp and game and asks for a diagnostics bundle before force quitting. A frozen wrapp fails the test with stacks rather than being relaunched.
- The key notation gained :hold=<n>frames, so keys can be held for a number of the program's frames. Iji's quit keys use it so they work on a busy Mac.
- Headless builds that were stopped now kill their Wine and remove their temporary wrapp, and the next start ends the Wine left behind by any build that was killed or crashed. The app ignores SIGPIPE so this cleanup is no longer cut short.
- Fixed smaller issues: wrapp frame clock files are removed when a game ends, a child's output is read until end-of-file, late puppet replies can't kill the wrapp, engine downloads fetch the newest released version, and the unit test for disc image years now uses UTC.
- run-in: sharded runs are followed again after Screen Slots restarts, stopping one starts none of its other runs, Steam games can be kept to one named slot, and wrapps built from Big Fish or Steam get what they need in the slot. Big Fish tests are no longer limited to one Mac account at a time, and the load gate lets a game be tested after a minute instead of holding it back.
- Documentation: notes on why Armadillo's decryption is slow under Rosetta, corrected notes on why Big Fish trials fail, the removed --on flag and screen lease dropped from the docs, and a record of the web helper deadlock's fix.

</details>

## 2.3.0 — 2026-12-11

### New

- Add support for raw CD images (.bin, .cue, .img, .mdf). Second Chance now converts them and opens them like a normal disc image, so discs that used to stop with "a form a Mac can't open" now install.
- Add a way to send a description of a disc or download that Second Chance doesn't recognise. You see exactly what will be sent first, and the old "Install Anyway" button, which never worked, is gone.
- Add a Send Detailed Report button after an automatic basic failure report has been set, so you if you want to improve
  the chance of the issue you hit being fixed you can opt-in to send a more detailed report.

### Improved

- Make the unrecognised-disc screen clearer. It now has a card asking you to send installer info, in plainer words, and the preview opens on what was read from the disc.
- Change Try Again to Choose Another Disc… when the disc itself was the problem, so you aren't sent round the same failure.
- Make disc images attach faster and more reliably when several builds run at once.

### Fixed

- Fix an unreadable Labyrinth of Lies settings file stopping the game from starting. It is put back from the last clean quit, and you're told your saved games are fine.
- Fix The Deadly Device and The Lost Queen being reported as crashing when you quit them normally.
- Fix Kapu Cave quitting at the end-game awards.
- Fix Steam sometimes staying stuck on "Starting Steam" during a launch. It is now restarted after 4 minutes.
- Fix White Wolf being reported as failing when you quit it from its menu.
- Fix disc images sometimes failing to attach and making a build wait about two minutes.

<details>
<summary>Behind the scenes</summary>

- Every Wine version now takes cabextract from wine-mac-builds, because Sikarugir's template it came from is gone (404) and no Wine engine could be prepared afresh. Code that only existed for the old template was removed, and the wine module is now release 50.
- Wine 11.23 builds 5, 6 and 7 are added as previews. Build 5 has a gdiplus fix, build 6 stops pop-ups from losing their picture on a no-redraw resize, and build 7 makes an 8-bit screen report as a palette device.
- Disc attaches now take one of two Mac-wide slots, detaches wait for both, stuck images are cleared, and a disk the disk service loses on arrival is released and attached again (three tries) rather than waiting out the 120 s timeout. When only an administrator can clear a stuck image, the attach fails and names the command.
- New launch options: --wine.focus=keep, --wine.window=fullscreen, --wine.resize=scale (with dialogs shown at the window's scale and kept where the program puts them), and --dosbox.cdrom for using a folder of C: as the CD drive. Wine launches also now pass their LAUNCH arguments to the program, and 16-bit Windows programs run through otvdm.
- Failure reports gained a lot: installer info now covers disc headers, tracks, dates, hidden flags, languages, MSI and InstallShield data, resource forks, copy protection and engine signs, and every folder. Reports also carry start-up files, game log state, Steam stage details and a follow-up detailed report. The report preview no longer promises saved games are never sent.
- Quit judging changed: a display mode refused as a settled game quits no longer counts as why it quit, and integration tests now fail a launch that reports a non-zero exit after its window.
- The disc integration suite now picks up bundles whose disc edition isn't called cd, and puppet moves now reach DOSBox games that hold the pointer. A test covers two mounts of one disc image being unmounted when either fails, and another covers a folder disc input in the installers store.
- The port-program skill's tooling gained port.json records of sessions, subagents, tokens, user input and activity, with a subagent recording only its own part. identify.py reads raw-sector images, flags truncated images and lists hybrid discs bsdtar can't. refs.py warns when an index is missing.
- run-in now keeps a carried bundle's folders when run from a worktree.
- Many porting cookbook and troubleshooting docs were updated, along with the generated table of games and icon sources.

</details>

## 2.2.0 — 2026-12-06

### Fixed

- Fix sound staying on the speakers when you change output. If you plugged in earbuds or picked another output while a game was running, the game kept playing through the old one. It now follows the Mac's sound output.

<details>
<summary>Behind the scenes</summary>

- The wine module moves to 11.23-macfixes.4, a signed and notarized build of WineHQ 11.23 with our Mac fixes. It adds a fix that makes a program's sound follow the Mac's default output when it changes. Every bundle and module that names Wine now uses it, including Key Fairy and its demo, which were on build 3. Builds 1 and 3 stay available for apps already built on them. The docs, the porting skill's examples and the plan tests name the new version.
- Wine's message box text now reaches the log. Old games often explain why they quit in a message box that shows for a moment, and none of it was logged before. The default WINEDEBUG now turns on Wine's message box trace, so each box's text is logged as a notice for every Wine program, installers included. When the quit check calls an exit a failure, its report includes the last box's text. WINEDEBUG isn't part of any layer key, so nothing is rebuilt.
- A module's release hash no longer changes when only a comment changes. YAML files are hashed by their values and a Wrappfile by its instructions with comments removed. Other files are hashed by their bytes as before. Before this, a comment edit in basilisk's module.yaml made sc module check and the unit tests fail. Every module's current release was re-recorded in the new form, and older releases keep their byte hashes.
- sc signing now works from outside the GUI session. If the Apple Development identity is locked to the current session (over SSH, or from an agent's shell) and the person is logged in at the Mac, the keychain switches to the GUI session and tries again. Every build that signs now gets the real identity instead of an ad hoc signature, not only sc release. The switch is announced once per run.
- sc release now removes the previous signed Release app before building. The Developer ID signed app from an earlier release is protected by macOS App Management, which stopped a terminal without that permission from re-copying Bundles and Modules into it, so the next release's build failed.
- The port-program skill gained ideas from a review of Cellar, an agent that configures Wine for old games. A new wine-digest.py script sums up Wine's log, and with --since it says which errors are new, resolved or persistent since the last attempt. Each attempt in the log now records its symptom and how it compares with the last one, with rules for when to research or step back. Message boxes in Wine's log are read before any screenshot. identify.py names a game's engine family from its files, and engines.md lists the source ports that count as routes of their own. The scripts got their first tests. In the skill's evals, a case about a dialog with no trace line passed 5 of 6 runs, up from 1 of 6.
- The port-program skill's SKILL.md went from 782 lines to under 500. The procedure stays in it, and the policy (what a port may do without asking, screens and slots, bounding waits, and so on) moved into reference files with pointers left behind. Two stale instructions were removed, and a checklist and contents lists were added. The evals score as before, and the shipped-wrapp near miss now passes.
- Added 21 evals for the port-program skill, for use with claude plugin eval. Ten check whether the skill loads for a port and stays out of other work. Eleven check the decisions it steers, each from a past port or disc. None takes a screen or builds anything, and the baseline is recorded in the README.
- identify.py now says what's on each side of a disc image. It lists the Windows side with bsdtar and identifies the programs and setups, noting when every program is 16-bit. It quotes the README's system requirements and lists the Mac side with hfsutils, saying which applications are 68k, PowerPC or fat. It also reads more discs: Word Wizard's Mac side is listed by volume name when hfsutils can't list the root, Director projector creators are named, autorun targets without .exe are taken for the launcher, Windows Installer and Acrobat redistributables are left out, and discs whose programs sit in installer archives say so. Two bugs were fixed: it passed hmount the partition map's number instead of the HFS partition number, and it told people to check for a WoW64 Wine for Win16 programs, which can't run under Rosetta at all.
- Every bundle's notes now name its engine family and graphics API (engine-family and graphics-api, filled in for all 44 bundles). A port can find similar shipped programs with sc bundle list --where notes.graphics-api=…. The vocabulary is documented in docs/program-bundles.md.
- Docs: added a note on a Steam that hangs at its start while its logs keep changing, and recorded the port-program skill's improvement plan as done.
- Test: the message box test's real log line is kept whole past the line length limit.

</details>

## 2.1.0 — 2026-12-04

### Improved

- Add a notice when a game freezes, offering to keep waiting or quit. If a game was force quit or stopped responding, Second Chance can send a report the next time it opens, if you've allowed reports.
- Show more game's graphics in your game's app window.

<details>
<summary>Behind the scenes</summary>

- Wine 11.23 build 3 is added as a preview version, used only where a bundle asks for it exactly, until every program's integration test has run on it. Under Rosetta, a signal arriving just as an instruction faults no longer makes Wine kill the thread. That was what killed Key Fairy's game thread with a controller connected: it survived 4 of 4 four-minute runs on build 3. Wine module release 45.
- The wrapp's window host now takes the driver's view layers, so a Metal view's Core Animation context (DXMT, MoltenVK) is shown by a CALayerHost filling the view's layer. It is placed, hidden, clipped and scaled like any other view. It is only used where CALayerHost exists, and SECOND_CHANCE_VIEW_LAYERS=0 (sc --debug no-view-layers) turns it off.
- Freeze detection: a running Direct3D game's quit watch keeps a frame clock in a file, and the wrapp reads it once a second. A game is called frozen after 15 s without a frame while in front of the player (45 s on a heavily loaded Mac). It then captures a diagnostics bundle (load, memory, thermal state, controllers, the last minute's frames and CPU) with a second look 20 s later. Game controllers are now logged as they connect and disconnect.
- Each run keeps a marker that every exit of its own removes. A marker left in the same boot by a run that didn't crash, could report and wasn't reported is reported at the next start, as a previous run's crash is.
- sc release can now run outside the GUI session, such as over SSH or from an agent's shell, where the login keychain is shut. If the person is logged in at the Mac, the builds, Developer ID signing, notarytool, Sparkle's tools and the Sentry token lookup run as launchd jobs in their gui/<uid> domain, while questions stay in the terminal.
- Key Fairy: the bundle gains a launch-mode choice (directly, Steam taken out of the app, or through Steam), and the full game is built the way the demo is. The demo's icons gain a "Demo" label as a separate layer group. The full game isn't built or played yet because the test account doesn't own it, so integration runs skip it. The choice to start it through Steam goes until the steam module's client stage moves to build 3.
- wrapp-builder: two versions of a module's stage are now two planned stages, each FROM built on the one its constraint picks.
- Fixed a flaky Icon Lab test (HostRouteTests) that failed on a busy CI runner when removing its scratch folder gave "Operation not permitted". Removal is now retried for a few seconds, and if the folder still won't go the failure lists what's left in it.
- Removed the adhoc signature warning from the docs.

</details>

## 2.0.0 — 2026-12-03

### New

- Releases are now offically signed so no annoying prompt when you first run 🎉
- Add a Window menu for your game's windows. Minimise, Zoom and Enter Full Screen work from the menu, and Control+Command+F takes a game in and out of fullscreen like other Mac apps.
- Show a game's windows as its own app windows, with a title bar and a red close button. The close button asks "Quit?" first, since games save from their own menus.
- Add a fullscreen button for games with a fixed-size window. The picture is scaled to fit the screen with black bars around it.
- Support typing with Mac input methods, such as Japanese, in game windows.
- Build a game from a Big Fish Games purchase. Choose Big Fish Games as the source on the welcome screen.

### Improved

- Run every game on a newer, signed version of the Mac Windows compatibility layer. The first start of a game may ask again for permissions such as the microphone.
- Ask questions during a build in the main window instead of pop-up alerts. This covers disc 2, which game to get from a store, and how a free Steam game should start.
- Keep the done screen open when you press Play Now, with a spinner until the game starts.
- Show Play Now and Show in Finder as soon as the game is saved.
- Say more clearly what the build is doing between steps.
- Make the Nancy Drew games' fullscreen behave better when you unplug or switch displays, including on a laptop.
- Keep the pointer where it should be in fullscreen. It is free over the menu bar, title bar and Dock, and works with a drawing tablet.
- Let you copy and paste in Steam's sign-in window.
- Keep your Steam and Big Fish sign-ins between builds and add Sign Out menu items.
- Build a game's app faster when its install was already done once before.
- Say when a game's app chosen for update is already up to date.
- Add a clearer message when a build step fails, instead of blaming Second Chance's instructions.

### Fixed

- Fix the window freezing for a while after choosing Steam and clicking Continue.
- Fix Waverly Academy getting slower the longer it was played.
- Fix games not accepting clicks after you switched back to them, including on a Mac that had slept.
- Fix a fullscreen game showing a blurred picture or the wrong size after a display was unplugged.
- Fix Secrets Can Kill Remastered going to the Dock every time you switched to another app.
- Fix Secrets Can Kill Remastered quitting after a display was unplugged.
- Fix White Wolf's picture looking washed out, and its saves not loading at one puzzle.
- Fix the Direct3D games' subtitles hanging White Wolf at a puzzle.
- Fix a game's picture appearing in a corner, or at the wrong size, when it went in or out of fullscreen.
- Fix some games not opening a window when started from Steam.
- Fix Steam sessions staying open after the game quit.
- Fix Her Interactive's Steam editions of some games quitting at once.
- Fix a build of Warnings at Waverly Academy failing from its disc.
- Fix some disc builds failing because a file on the disc couldn't be read.
- Fix a disc image that was already in use by another build failing a build.
- Fix rebuilding a disc game over its existing app failing to save.
- Fix a build waiting for ever on a program left running by an installer.
- Fix the Big Fish Game Manager's account being left in the game's app.
- Fix Big Fish trials that sometimes hung when starting.
- Fix Big Fish games getting stuck in a window with no working menu.
- Fix a game's saved picture settings being lost when its window lost focus to another app.
- Fix a white or grey strip at the edge of some games' pictures on large displays.
- Fix the first click being ignored in some Nancy Drew games after another app's window appeared.
- Fix a crash dialog from the compatibility layer holding up builds.
- Fix a game quitting by itself being reported as a clean quit.
- Fix some clean quits being reported as failures when a game logged routine errors.

<details>
<summary>Behind the scenes</summary>

- The window host is a new feature: Wine's Mac driver can now show a program's windows as windows of the wrapp itself, through a Mach service, with its own pointer rules, fullscreen Spaces, scaled pictures, input-method support, puppet control and Quit handling. Many fixes above come from tuning it, and end-to-end pointer checks (Tools/pointer-checks) cover it.
- Every program moved from Sikarugir's Wine 10 and Gcenx's builds to wine-mac-builds' signed and notarized 11.22, then 11.23 build 1, with Second Chance's fixes inside Wine itself. The in-process helpers load as the driver's plugins, and the workarounds older Wines needed (Cocoa start wait, screen depth helper, Rosetta fault fix, DirectMusic patch) were removed. Engine versions now say what they have (`has:`) and the wrapp acts on it.
- Builds now go through one runner: each stage is built in its own tree, every step is keyed and cached as a layer, stores replaced volumes, signals watch steps while they run, and Steam, Big Fish, disc and Her downloads all build this way. Modules declare their instructions in module.yaml, can bring their own sandboxed program, and wrapp-builder checks, plans and formats Wrappfiles. A RUN no module claims is now a sandboxed shell command.
- Added a Basilisk II module for classic 68k Mac programs, a DOSBox module, and a Big Fish module. ScummVM moved to 2026.4.0 and keeps every data file, with SCUMMVM.KEEP-DATA to slim an app.
- Icon Lab, a tool for designing program icons, was built as a package with a web page and added to the Debug menu. ProgramImages and icon-extract find every image in a program, installer, disc or wrapp, reading PE/NE resources, classic Mac resource forks and HFS volumes. Icon Lab's many commits cover layers, masks, effects, pins, search merging and activity lanes.
- sc was reworked: it now runs only where it started, and a new ./run-in tool runs it in Screen Slots slots, on a person's own screen or in a tart VM, with sharded integration runs. Test sessions, the screen lease and --on were removed. Also added: sc puppet (drive a game by hand, record, replay, OCR, audio), sc worktree, sc store, runtime copies, --bundle, --launcher, and release --pre for pre-releases.
- Release tooling now signs with the Developer ID, notarizes, staples and checks Gatekeeper before zipping, and prints the published release's link. Engine download checks send each source's headers and name failures.
- Failure reports now keep only the parts of a path that aren't the person's, replacing the rest with numbered placeholders. A drive-letter failure now reports which step failed, and repeated log lines are logged three times and then counted.
- Added play-from-save integration tests for nearly every Nancy Drew game, plus scenarios in stages, tiers and fixtures, a puppet protocol package shared by WrappPuppeteer and sc, and screen recordings of failed runs with annotated chapters and captions.
- Fixed hangs and races in tests and tools: Vision text recognition and Icon Lab analysis moved off Swift concurrency's thread pool, which hung 3-core CI runners; RPCConnection no longer slows with each message or waits on other connections; Process.output returns at exit instead of waiting for pipes; module programs answer an early hello and deliver events in order.
- Fixed builds with Xcode 26's compiler, Xcode 26.6 and Xcode 27, and SwiftPM's newer resource bundle layout. Bundles' test fixtures are left out of the app's copy of Bundles, and loading a bundle no longer reads its tests.
- Documentation: added docs/wine.md with faults found per Wine version, notes/ folders for bundles and modules, plans for the window host, pointer fixes, sc on Screen Slots and Wine fixes in our builds, and the Ingenious port, among others.

</details>

## 2.0.0-beta.2 — 2026-11-17

### New

- Show classic Mac programs in the app's own window, with its own menu bar, Dock icon and fullscreen. Quitting the app now also shuts the Mac down cleanly.

### Fixed

- Fix the window freezing after choosing Steam and clicking Continue. You now go straight to a progress screen that says what's happening.
- Fix Waverly Academy getting slower the longer it's played. Clicks used to take seconds to respond after a while, and now they stay quick.
- Fix some games being reported as quitting unexpectedly when you quit them yourself from their own menu. The Deadly Device was one of them.
- Fix some games not being able to fill the screen properly, and clicks missing in some games, such as Shadow Ranch and Old Clock, on certain setups.

<details>
<summary>Behind the scenes</summary>

- Puppet tooling: a new input recorder (`sc wrapp run --debug record-input`) writes each click and key the game gets as JSON lines, with clicks stored as a share of the game's picture so they land in the same place on a different screen size. `sc puppet replay` plays a recording back, waiting for the game to answer each step (`--react-timeout`, 15 s), keeping the person's own gap between steps (`--max-gap`, 15 s), and reporting how long each step took and the median per quarter of the replay, so a game that slows down shows it. `--picture` gives the game's picture by hand, and `sc puppet start --player-saves` starts a session with a copy of the player's saves.
- The Waverly Academy slowdown (issue 7) came from every Lua warning also being added to Her's hidden debug console, which nothing empties and which was laid out again on every frame. The Rosetta fixes' proxy now finds the function that adds a line to that console by byte pattern and makes it return at once. A replayed route across the map answers each click in about 0.6 s throughout, where it grew from 0.8 s to 4 s. The stats build also gained a sampling profiler and counts of D3DX text drawn.
- The Steam and Big Fish builds now show a 'Getting ready' progress screen at once. Modules are read once per build and off the main thread, and the engine store lookup, Steam sign-in checks and saved sign-in copies run off it too. A Steam build from scratch shows its first step 0.3 s in and logs no main-thread stall.
- Engines: a Wine engine package can now come from `wine-mac-builds`. A module version marked `preview: true` is picked only by a constraint naming it exactly, such as `wine@11.21-macfixes.1`.
- A Wine version's `has:` list (msync, cocoa-start-wait, rosetta-fs-addr32, rosetta-softice-probes) is recorded in the wrapp's lock and passed to the in-process helpers as `WINE_ENGINE_HAS`. msync and esync are asked for only of a Wine that has them, the Cocoa start wait stands down on a Wine with the fix, and the Rosetta fault fix is left out of an engine that fixes both its faults.
- In-process helpers: imports are now looked up in the library the image's two-level ordinal names, as dyld does, rather than across every loaded image. On a Wine built for macOS before 12, lazy imports bound through `__la_symbol_ptr` are now redirected too, which fixes clicks missing in test sessions. Mode scaling leaves Direct3D's backing size to Wine from 10.8, and native fullscreen handles the GDI picture Wine 11 centres itself (seen with Bioscopia on a macfixes 11.22 build).
- The quit check no longer blames a quit on a Wine error the game logs all along: an error logged for 10 s or more before the exit, or 20 times in the second before it, is ignored. Errors are matched by kind, and the check keeps when it first and last saw each. WrappPuppeteer now fails a run when a click can't land on a game that has already gone, instead of reading the exit as a clean quit.
- Native fullscreen now reports `settling=<s>`, the seconds until it gives up on a window it can't put in a Space, and `sc puppet` prints it when a wait times out without a picture.
- `sc` fixes: a screen lease whose holder is stuck exiting, or a zombie, now counts as gone and is taken over by the next command. `sc release` prints the link to the published release instead of the draft's, which stops working once it's published.
- Docs: Direct3D in an emulated mode is zoomed on WineHQ's 11.x, so Direct3D games stay on 10.0_8 until a Wine with the Mac driver fix is offered. The docs also had Wine's BITSPIXEL change in 10.20, and it is 10.19.
- Refactor: Wine no longer sets `CX_ROOT`, which none of our engines reads. `WINEBOOT_HIDE_DIALOG` stays.

</details>

## 2.0.0-beta.1 — 2026-11-15

### New

- Add Big Fish Games as a way to build a game's app. Pick a game your Big Fish account owns and Second Chance builds it
- Add Enter Full Screen on Control-Command-F in games, as in other Mac apps. A game's fullscreen button also remembers your choice for games that keep a fullscreen setting.

### Improved

- Make game apps much smaller to download and quicker to set up. Second Chance itself shrank from 1.4 GB to 122 MB, because game engines are now fetched only when a game needs them.
- Rebuilding a game from the same disc or download is faster, as the install is reused.
- Keep your Big Fish and Steam sign-ins between builds, with Sign Out items in the app menu. Copy and paste now work in Steam's sign-in window.
- Show Play Now and Show in Finder as soon as the game is saved, and keep the done screen when you press Play Now.
- Say what the build is doing between a step's details, and show clearer progress while a disc is being copied.
- Games that go fullscreen only when they ask now follow that, and the game's window can be resized and has a title bar when taken out of fullscreen.
- Update some older Wine-based games to use Wine 11.21 where it works better, and add ScummVM 2026.4.0 for ScummVM games.
- Ask the build's questions in the main window. Questions like which game to get from a store, putting in disc 2, or which program is the game now appear there instead of in pop-up alerts.

### Fixed

- Fix Waverly Academy running at about half a frame per second on Apple Silicon Macs. It now runs at full speed.
- Fix Big Fish free trials that sometimes hung when they started. The app now starts them again automatically.
- Fix games freezing for about a minute the first time they play a sound.
- Fix the Mac's pointer being stuck in a corner of the screen in some games after the game changed its screen size.
- Fix the mouse arrow in fullscreen games, so it shows over the black bars and no longer sticks to the game's cursor after a click.
- Fix games from Big Fish that crashed on Apple Silicon Macs, couldn't find their files, or ignored the mouse in fullscreen.
- Fix builds failing when rebuilding a disc game over its existing app.
- Fix disc builds failing on hybrid Mac and PC discs, and on discs with a file that is hard to read.
- Fix two builds from the same disc image at once interfering with each other.
- Fix Steam builds failing when Steam updated itself part way through, so the game got none of its helpers.
- Fix a thin grey line at the edge of some older games' pictures in fullscreen.
- Fix games losing their screen size when another app's panel, like macOS's Verifying message, popped up.
- Fix a game's clicks being lost when another app's panel took focus.
- Fix a Mac installer on a dual-platform disc being built into a game that couldn't start. It is now refused with a pointer to use the discs.
- Fix Wine crash dialogs appearing in games. A crashed game now just ends.
- Fix builds that waited forever on a program left running.
- Fix Wine programs being able to see your whole Mac as a drive.
- Fix the Big Fish installer appearing stuck for hours.
- Fix your Big Fish account details being left inside a built game's app.
- Fix a game that was told to quit starting again anyway.

<details>
<summary>Behind the scenes</summary>

- Builders became modules: the runner carries out a plan of steps through module executors, with stage trees, layer caching keyed on every step, stores replacing volumes, signals that watch a step while it runs, and sandboxed module programs. Disc, Her download, Steam and Big Fish builds all go through it now.
- Engines (Wine, ScummVM, DOSBox, Basilisk II) are prepared from their makers' downloads into a per-Mac engine store instead of living in the app template, which shrank from 1.4 GB to 122 MB. Added Wine 11.0 and 11.21, ScummVM 2026.4.0, DOSBox Staging and a Basilisk II module with hfsutils build tools.
- Each game has a program bundle with a manifest and a Wrappfile, a Dockerfile-like build description. Detection, build plans, launch settings, tests and names all come from bundles. wrapp-builder checks, plans and formats Wrappfiles, and the new key notation (:hold=, wait=, gap=) is shared by quit keys, puppet and scenarios. --wine.mouse replaces --wine.cursor-lock, and bare :hold is refused (both breaking).
- Icon Lab was rebuilt as a Swift engine package (IconLabKit, IconLabAPI) with a React page, hosted in the app's Debug menu or a dev server. Many fixes and features went in: masks, effects, pins, merging search results, the eyedropper, scan lanes and activity panel. The ProgramImages and WindowsFormats packages extract every image from programs, discs and wrapps.
- Test sessions: sc keeps a pool of background-login test users per Mac with a keep-alive, screen leases, session add, setup, view, logout, do (clicks, keys, text over Screen Sharing), screenshots and Peekaboo and audio tap setup. Integration tests can shard across sessions and Macs, read logs from files, run from a runtime copy sent with --on, and share installers and engine stores.
- New puppet tools: sc puppet start, do, wait, screen, name, expect, record, sheet and audio, plus a protocol package (PuppetProtocol) and in-process helpers for virtual pointer, audio levels, screen depth, display mode and scaled-picture windows. Integration tests can listen for sound and keep annotated screen recordings.
- Failure reports keep only the parts of a path that aren't the person's, with numbered placeholders per report, and a wine-drive failure now says which step failed. sc release gained --pre for pre-releases, tag clean-up, Retina README shots from a test session, and a better engine download check.
- Build and test robustness: RPCConnection no longer slows with each message or reorders notifications, Process answers at exit rather than when pipes close, Vision work runs off Swift's cooperative pool, repeated log lines are collapsed, and several tests were made stable on CI's macOS 26 runners and Xcode 26.6.
- sc speed-ups and fixes: builds are optimised file by file, rebuild only when needed, run from a copy a rebuild can't delete, and say when waiting on a lock. Also added worktree commands, !<game> exclusions, duration formatting, and DerivedData clean-up.
- Documentation: new docs on Wine versions and faults, Icon Lab, program images, builders, signals and the porting skill, which now lives in the repo with its subagents. Several plans were filed as historical, and new plans for consideration were added.
- Wine fixes that players don't see directly: prefix drive letters are protected from Mac discs, Wine's desktop starts in the prefix so killed sessions don't leave it running, Steam shutdown clears leftover processes, and the Steam installer waits for Wine's desktop.

</details>

## 1.1.0 — 2026-11-02

### New

- Add a choice about crash and failure reports. When something goes wrong you can send a basic or detailed report, see exactly what would be sent, or turn reports off in Settings.
- Add a Try Again button when a game may not be starting. It closes the stuck game and opens it again.
- Keep you informed while a game installs. Quitting mid-install asks first, the Dock icon bounces when something needs you, and disc 2 is picked up by itself once you put it in.
- Add a Play Now button when your game's app is ready, and tell you which folder it was saved in.
- Offer Try Again on every build failure, using the same disc or download if it's still there.

### Improved

- Make quitting a game faster. Closing a game now finishes in under a second instead of waiting several seconds.
- Show errors in plain words. Failed builds now say what went wrong in everyday language and check for free space before copying a disc.
- Handle a Steam that gets stuck signing in. Second Chance restarts it by itself, then offers to sign in afresh, and fails with a clear message if it still won't start.
- Ask first if saving your game's app is cancelled. You can choose a place again instead of losing the finished install, and an existing app is only replaced once the new one is safely saved.
- Add VoiceOver support for the progress bar, new instructions, and the finished and failed screens.
- Count the time a step has taken up every second instead of every five.
- Say more clearly when a previous copy of the game is still closing, with simpler buttons.

### Fixed

- Fix games crashing as they quit, and apps crashing right at start-up after an internal update.
- Fix games not starting on a very busy Mac. Games now wait for the display to be ready, and start again by themselves if it wasn't.
- Fix games hanging on the next launch after being force-closed.
- Fix a busy Mac stopping a game's app from quitting.
- Fix the official game patch prompt never appearing when a patch failed to install.
- Fix Second Chance quitting when its window was closed.
- Fix a game's app showing an error screen or vanishing when the game failed before its window opened.
- Fix a Steam build waiting up to 20 minutes with no way out when Steam went quiet while signing in.
- Fix some games' folder names with apostrophes breaking when opened.
- Fix the first-failure report question having no way to say no.
- Fix the game's app sometimes failing to notice a stuck launch because another game was running.
- Fix some game setup files with special characters being read or saved wrongly.

<details>
<summary>Behind the scenes</summary>

- Wine's server is now stopped as soon as only it and Wine's system programs remain in the prefix, rather than waiting out its 3 s linger. On the test Mac a game's Wine ended 0.55 s after exit instead of 6.3 to 6.8 s.
- Moved the packages, Second Chance, the wrapp, WrappPuppeteer and the tests to Swift 6 language mode. This produced two crash fixes along the way: run-time isolation traps at launch and in the game-exit handler (SIGILL).
- Wine's Cocoa start wait is now 10 minutes via a new in-process helper, and a launch that still loses its display driver is reported and restarted once. SECOND_CHANCE_COCOA_START_WAIT=0 restores Wine's limit.
- Shutdowns now kill every Wine program left in the prefix, including after wineserver -k9. A launch clears leftovers first, and the game monitor ignores games in another prefix.
- The wrapp holds a user-initiated activity to stay out of App Nap, which had starved its threads on a busy Mac. The log's drain queue moved off .utility.
- Stalled launches now leave a diagnostics bundle and can be captured with SIGUSR1. winedbg was dropped from bundles because attaching ended games on loaded Macs, and bundles under 15 minutes old are no longer pruned.
- A launch stuck for 5 minutes now reports itself without waiting for a quit, and its diagnostics are included even if the game never started.
- SteamStallPolicy and a shared sign-in watch now handle a quiet Steam for both builds and wrapps: notice at 2 minutes, restart at 4, then offer Sign In Again, with all times tripled under heavy load.
- Added SECOND_CHANCE_WINE_SYNC (sc --debug wine-sync=) to turn off Wine's msync or esync when diagnosing hangs.
- Reporting: an unreadable settings file now means the most private setting, the redactor is rebuilt per report and removes more (Steam3 IDs, Z: paths, home folder names), crash .ips files lose Mac-identifying keys, and a basic report keeps a crash's redacted message again. Settings changes answer a pending report question at once through a distributed notification.
- Fixed selectedWrappSource never being set, so reports went out without their source and the Steam timing hint never showed on a first Steam build.
- Cancelling a build now stops running programs, discs are copied in one cancellable pass (DiscCopy), and the event bus gives each subscriber its own queue so events stay in order.
- Blocking.run now uses GCD instead of detached tasks so it no longer starves Swift concurrency's thread pool. ProcessLineLogger, the VDF reader, CrashMarker and LogStore were hardened against bad input and races.
- GameInstallerRunner's attempts are now decided by InstallerPlan, patches moved to their own file, and the patch-failure prompt is actually connected.
- Game detection now matches the catalogue's titles instead of a 33-branch if/else, so a new catalogue entry is recognised automatically. Builders share WrappBuildHelper.completeBuild.
- Headless builds now run through the app window's view model (SECOND_CHANCE_SHOW_UI=1 shows it). Integration test builds get their own BuildWindow, and SECOND_CHANCE_HIDE_TEST_UI hides them.
- WrappBuildViewModel is now @Observable, so the step timer no longer re-renders every view. The main window is a single Window scene.
- The wrapp's main.swift was split into several files, with WrappLaunchOptions and SavesLink tested in SecondChanceKit. A real Documents folder is moved aside, never deleted.
- New test targets: SecondChanceKitTests (runs with swift test in a fraction of a second) and PuppeteerCore (WrappPuppeteer's generic core, now a package). sc test unit runs both.
- Puppeteer: --max-runtime bounds a run, the real exit code is reported through --exit-code-file, and a stuck ScummVM from another run is no longer mistaken for the game. Secrets Can Kill Remastered's black start is now clicked through, and a flaky quick-switch test was dropped.
- sc changes: bare sc test now runs unit tests only (sc test all is the long run), sc clean only deletes without a terminal when given -y and has a downloads target, --on no longer sends build state or deletes remote installers, sc screenshot replaces sc app screenshot and sc app states, and sc release retakes README pictures only when more than 8 pixels change.
- sc release publishes as a draft until the zip and appcast are both uploaded, checks the branch isn't behind origin, and verifies the app's signature before zipping. Release notes are now sorted by how a player would see each change and ordered by size.
- Build downloads (Wine, Wineskin, AutoIt, ScummVM, game patches) are pinned to SHA-256 hashes through download-verified.sh, and a Release build fails if any patch is missing.
- CI runs ./sc test unit, caches downloads, shellchecks scripts, and uses Dependabot. The Sentry DSN stamp no longer re-signs the app when nothing changed. Lint now covers the shared packages again.
- Updated Sentry to 9.32.0 and moved success-report counting to its current metrics call. An earlier attempt was reverted.
- Prepared player-facing text for translation with String Catalogs for the app and the wrapp, using whole sentences.
- Removed unused code (ScummVMService, ProgressTracker, DebugUtils, FileUtilities and others), shared one process listing between monitors, and shellQuote now quotes anything outside a small safe set.
- Docs: moved AGENTS.md's long essays into the feature docs (56 KB down to 47 KB), documented required Xcode and tools, and froze the plan for Wine hanging under load.
- Integration test fixes: Steam sign-in markers are read from the shared package's log lines, fixtures are found from the repo, and two tests that passed vacuously now check real cases.

</details>

## 1.0.0 — 2026-11-01

### New

- Show Steam's progress while a game builds. The app now says when Steam is updating or connecting, fills the progress bar, and shows how much of the game has downloaded and roughly how long is left.
- Ask before using a disc with no installer. If a disc doesn't have an installer the app recognises (a special edition or another language, say), it asks whether to try one of its programs, pick another disc, or cancel.
- Give each game one Dock icon. Clicking it in the Dock or choosing it with Cmd-Tab brings the game back.

### Improved

- Warn when a download is stuck. If a Steam download makes no progress for a minute, the app tells you to check your internet, and the build stops if it stays stuck for 30 minutes.
- Warn if the Mac is out of space during a Steam build.
- Explain when a game's app is missing something it needs, instead of showing developer instructions.
- Explain why a disc image won't open and what to do about it.
- Check the save location earlier. If you can't add apps to the Applications folder, the save window opens in your own Applications folder and turns down a folder you can't save to, so you don't lose a finished install.

### Fixed

- Fix a bug that causes the game's graphics to become screwed up when using Cmd+Tab.
- Fix Quit from the game's own menu hanging in some games, such as The White Wolf of Icicle Creek.
- Fix clicking a game in the Dock not taking you back to the game's fullscreen screen.
- Fix Steam games never getting past starting Steam when the app had been run straight from a download.
- Fix Steam builds waiting for hours when Steam closed or crashed partway through. The build now restarts Steam once, then fails with a clear message.
- Fix builds failing when two games were built at the same time.
- Fix some InstallShield games waiting forever for an install button that never got clicked on a busy Mac.
- Fix installing some games, such as The White Wolf of Icicle Creek, installing the wrong thing and failing.
- Fix a game's installer sometimes being given mangled file locations.
- Fix disc images not being opened unless their name ended in .iso.
- Fix the Debug menu's Wine Config option never opening.
- Fix quitting Second Chance mid-build leaving the installer running.
- Fix a Steam game's leftover session keeping your Steam account busy after you quit, for games run from a disk image.

<details>
<summary>Behind the scenes</summary>

- Quarantine is now removed from the game's app template copy, so macOS no longer runs built apps from a read-only copy.
- Wine is now started through one launcher (Wine, WineCommand, wine.registry, wine.server, wine.start, Winetricks) instead of a shell script, and Winetricks, wineserver calls and registry access go through it. Added a lint rule to keep Wine's folder inside the library.
- ExifTool is no longer bundled. Game detection reads Windows program version info and MSI subjects natively, and the product name now reaches the game fingerprint for the first time.
- The shared code is now a local Swift package (Packages/SecondChanceKit with SecondChanceKit and SecondChanceReporting), and the game database moved to its own GameCatalog package.
- A wrapp's settings, layout and drives are shared types (WrappSettings, WrappLayout, Wine.drives). The wrapp and WrappPuppeteer use the catalog's GameEngine. ProcessList is now the one place that reads running processes.
- Steam's sign-in wait and lock wait are shared between build and wrapp (SteamSignInWatch, SteamActiveLock.take). Steam shutdown waits on wineserver -w rather than polling.
- Builds are tagged with a log context and report on their own bus, so builds can run side by side in one process. The Wine prefix cache is made one at a time and copied in by rename. A cache bug that removed the new prefix itself is fixed, and caching failures no longer fail a build.
- Integration tests build games side by side (BuildGate, --build-concurrency, --disk-margin, default one build per four performance cores) and launch them one at a time. Results report build, launch, wait and disk separately. Every source runs through IntegrationGameRun. A silent-install failure in a build under test no longer retries with the wizard.
- Integration tests now switch away from each game and back through the wrapp, relaunch it and quit it from its menu, check an installed game is turned down, and attach WrappPuppeteer's screenshots. The installed-game check builds on its own bus.
- WrappPuppeteer now starts each game with the cursor away from the top, ignores the title bar and Steam's notice corner in the framing check, shows a window to really leave the game's Space, and ends only the tested wrapp's Wine or ScummVM with a graceful stop before a kill.
- The Dock icon is handled by the wrapp (SECOND_CHANCE_ONE_DOCK_ICON=0 or --debug no-one-dock-icon turns it off). Wine's mode scaling helper now answers restore and minimize requests as done while the game is in the background, until the game asks for its own mode again.
- A build logs and tags failures for games whose .exe is wrapped in copy protection (SecuROM, SafeDisc, StarForce). The load and launch monitors' log lines now carry their build.
- The AutoIt script for InstallShield now waits while the installer runs and closes it if the click fails. DYLD_ variables from the test host are kept out of Wine's environment.
- sc: --on now syncs only DerivedData's built products, and only sends this Mac's app build with --skip-app-build. It leaves out .claude/worktrees and no longer syncs .env, and says plainly when a sync stops partway. Test host windows are hidden only when .env sets SECOND_CHANCE_HIDE_TEST_UI.
- The Steam stall check now always says a download is stuck before failing. A unit test no longer depends on timing, and a few other tests were made less flaky (fake Wine records, exception ports lock).
- Documentation added or updated for the Wine library, its historical plan, the shared-wrapp review, concurrent integration builds, and the title bar and notched display experiments.

</details>

## 0.10.0 — 2026-10-30

### Fixed

- Fix a white bar beside the picture in White Wolf. When the game's picture is scaled up on a wide screen, the empty space on the right is now black, including when the window has a title bar.
- Fix the Settings window jumping around when you open or close "What's in a report?". The window now keeps a fixed height, so nothing is cut off.

<details>
<summary>Behind the scenes</summary>

- The `sc` tool's sync to a remote Mac (`--on`) now skips Xcode's compilation cache in DerivedData. That folder holds huge sparse files that every build touches, and sending them in full stretched a sync from seconds to over a quarter of an hour.
- The puppeteer test that clicks quit now checks that a game's picture is 4:3 with black bars on either side. A flat light colour means a bar was never drawn, and anything else means the picture was stretched into it. `--classify` prints the same measure. White Wolf's title-screen reference image is replaced with one cut from the picture alone, without the window's title bar.
- The black-bar fix for a titled window can't be reproduced on demand, so the integration test does not exercise it. The fix only paints the background beside the OpenGL view while a picture is being scaled, since an ordinary titled window's view fills the window.

</details>

## 0.9.0 — 2026-10-27

### Improved

- Offer to install Rosetta when it's missing. Second Chance needs it to build a game's app, and before this a Mac without it failed at the first step, so now you're asked and it installs with your administrator password.

<details>
<summary>Behind the scenes</summary>

- Failure reports for a failed Wine program now include its exit code or signal as the exit_code or signal tag, as a game run's report already did. Before, a build failure was reported as WineError.executionFailed with no exit code, so a program that couldn't be run at all (126) looked the same as one that failed. WineError now adopts ProgramExitError, the error type that says how a program ended. Both values are numbers, so they hold no paths.
- The Rosetta check works like this: before any build, Second Chance runs an x86_64 program to see whether one can run, and if not, it offers to install Rosetta through softwareupdate. Declining returns to the welcome screen. A headless build fails with the command to run instead. Game apps need no check, since they are Intel-only and macOS offers Rosetta when one is opened.

</details>

## 0.8.0 — 2026-10-26

### Improved

- Ask what to do with a game that isn't recognised. If a disc or download isn't a game Second Chance knows, you can now choose another one, install it anyway, or cancel, instead of it being installed without a word.
- Notice a stalled install much sooner. If an install stops getting anywhere, Second Chance now spots it within a couple of minutes instead of waiting 30. If the installer is asking you a question, its window comes to the front and the progress screen tells you to answer it.
- Keep the window responding while a game's app is being built, including Steam games. Before, it could freeze for a few seconds at a time.
- Add a setting to show the Developer menu.

### Fixed

- Fix games freezing, or installs hanging for 30 minutes, in some cases. White Wolf's install was one. Rebuild a game's app to get this fix.
- Fix a loading message that sat at the top of the icon's height instead of being centred beside it.
- Fix "What's in a report?" in Settings so it opens when you click anywhere on its row, without a flicker.

<details>
<summary>Behind the scenes</summary>

- Log window cells now show every line of a multi-line entry, such as the run's header, instead of only the first.
- Headless builds, WrappPuppeteer-driven runs and tests with reporting forced on no longer show the "how detailed?" alert for a previous crash and wait on it forever. They send the crash at the setting's level without asking.
- Wine is now started with the app's Mach exception ports cleared (Process.runWithoutCrashHandler). With reporting on, Wine processes inherited Sentry's handler and hung at their next intentional fault. A lint rule covers Shared/Wine and Shared/Steam, and ChildProcessTests checks the port isn't inherited.
- The unattended install watch (InstallStallWatch) looks for signs of progress: CPU use by Wine programs, new processes, output lines, and growing install folders. SECOND_CHANCE_INSTALL_STALL_SECONDS (sc --debug install-stall=) sets the window, and 0 turns it off. On a stall with nothing on screen, the Wine session is stopped and the build falls back to the installer's wizard, or a headless build fails with a plain error.
- Blocking tools (hdiutil, codesign, cp, xattr, chmod, exiftool, unzip) and large copies or removals during a build now run through Process.output and Blocking.run off the main thread. Waits for Wine to stop and the Steam client cache restore and save do too. Debug builds log [Hang] when the main thread stalls.
- sc release now runs gh as the account named after the repo's owner when signed in to one. The preflight stops if that account can't write to the repo, and failed push or release steps end on a ✖ instead of a success message.
- The test host no longer opens its window or shows in the Dock or foreground while tests run.
- The loading window is now rendered among the info window's screenshots.
- Docs: recorded the polish notes and what was done about each.

</details>

## 0.7.0 — 2026-10-23

### Improved

- Suggest updating Second Chance when a game fails to launch. If a game won't start and a newer version of Second Chance has come out since you set it up, it will now suggest updating and setting the game up again.

### Fixed

- Fix Steam-based games sometimes failing to open right after you finish setting them up, because Steam was still tied up finishing the setup process.

<details>
<summary>Behind the scenes</summary>

- sc release: the tool now asks right at the start whether to publish once the build finishes, instead of leaving the release sitting half-finished at that prompt after the long test/build/symbol-upload run.
- sc (Noora) prompts: fixed a bug where pressing an arrow key then Enter at a yes/no prompt could register as the opposite answer, because stdin buffering let a whole arrow-key escape sequence slip past the prompt's key reader. stdin is now unbuffered so each key is seen as it's typed.
- her-download: the file-open prompt for a Mac download's disk image now mentions the installer app inside it, not just the .dmg file, since the open panel already accepted the app. The README's explanation of why Cider's system32 folder is mostly left behind was also corrected to note its graphics and input DLLs are empty placeholders backed by Mac frameworks, so only its C runtime DLLs would actually override Wine's.
- README: added more entries to the credits.
- wrapp loading screen: reworded and iterated on the message shown while Steam is starting before a game, settling on explaining that the game runs through Steam so Steam starts first (rather than wording implying Steam just "needs to be running"). Also added a temporary offscreen-rendering helper for generating screenshots of the info window's various states, for use in reviewing UI changes.

</details>

## 0.6.0 — 2026-10-23

### New

- Add support for games downloaded from the Her Interactive digital store, for both Windows and Mac downloads.
- Add crash reporting. If a game fails to build, something goes wrong while you play, or Second Chance itself crashes, it can now send a report so the problem can be fixed.
- Ask whether to send a report each time a game builds and launches successfully, so working games get noticed too, not just broken ones. You're only asked once, and can change your mind later in Settings.

### Improved

- Redesign the main window to walk you through building a game step by step, like a typical installer, with a sidebar showing your progress.
- Tell a slow launch from a stuck one more accurately, so you're less likely to be told a launch may have failed when it's actually still working, and more likely to be told when it really has gotten stuck.
- Show progress while Steam updates itself, and bring Steam's window forward when it needs your attention, such as signing in or asking you to quit a game playing elsewhere.
- Wait for a game's previous session to fully close before starting a new one, instead of showing a confusing warning after a silent wait.
- Give the launch and crash windows a more native look and feel, and make sure all the buttons fit properly on newer versions of macOS.
- Lighten the app's accent colours in dark mode so they're easier to read.
- Fix various accessibility issues, including for VoiceOver users, across both the main window and the game launch window.
- Ask you to quit a game yourself before offering to quit it for you, so you don't lose unsaved progress by accident.

### Fixed

- Offer to move Second Chance into your Applications folder if it's run from somewhere else to fix app translocation issues.
- Ask for disc 2 only once disc 1 has finished copying, with a button to eject disc 1 first, so a Mac with only one disc drive can be used for two-disc games.
- Fix some games not quitting their background processes properly, which could leave things running after you closed the game.
- Fix some Direct3D games going black when moving into or out of full screen on a separate desktop Space.
- Fix a game sometimes being reported as having failed when it actually quit normally.
- Fix the loading window's buttons being pushed off screen on newer versions of macOS.
- Fix a game's window sometimes being waited for even after the game had already quit, which could cause a long, pointless delay.
- Fix the "move to Applications" message being needlessly long.

<details>
<summary>Behind the scenes</summary>

- Added `sc lint` (SwiftLint plus markdownlint for the docs), run in CI and before every release, with `sc setup` checking the tools are installed.
- Fixed Swift 6 concurrency warnings across the app, Shared and the wrapp targets by marking pure value types and already-thread-safe classes `nonisolated`, and cleaned up several other compiler warnings (unused results, deprecated APIs, an Optional printed literally in a log line).
- Removed stale framework/library search paths left over from a deleted Wine engine cache, and skipped App Intents metadata extraction since no target uses it.
- Fixed `sc wrapp build`/`run` and `sc app run` running under `sc`'s own responsible process (causing spurious macOS permission prompts) by spawning with `POSIX_SPAWN_SETEXEC` instead of exec'ing.
- Added `sc test integration --vm <name>` to run integration tests inside a tart VM, for testing another macOS version without taking over the local screen; VM GPUs lack hardware OpenGL so Direct3D launches are reported as skipped rather than failed.
- Fixed `sc --on` using whichever `rsync` came first on each machine's PATH, which could silently drop the template's code signatures depending on the remote's rsync flavor; now pins `/usr/bin/rsync -aE` on both ends.
- Fixed `sc wrapp update` not copying the template's asset catalog, so an accent colour or icon change never reached an already-built wrapp.
- Fixed the test table showing a stuck "pending" row for Her downloads that only have a Mac installer.
- Fixed Her Interactive Windows installers unpacking into a `Disk1` subfolder that the build didn't look in, and made Cider-based Mac downloads keep the few DLLs Wine has no builtin for.
- Added `her-download` as a build source and test suite (`HerDownloadInstallIntegrationTests`) for testing Her Interactive downloads.
- Fixed a build failure before the first progress step inheriting the previous successful build's last-known stage in reports.
- Fixed integration test launches waiting for a game's window after the game process had already exited, and made the wrapp quit only after confirming Wine itself had actually stopped.
- Fixed a Wine error more than 1 second before a quit being wrongly blamed for that quit.
- Made each test launch use its own empty data folder instead of the player's real save/settings folder, so test runs can't pick up a player's local `Waverly.INI` window-mode setting.
- Added `sc app screenshot`, used to retake the README screenshots automatically by sizing the app's window, waiting for it to appear, and capturing it with its shadow.
- Rewrote the README for players, moving build/test/architecture documentation to a new CONTRIBUTING.md, and documented the Her Interactive download formats in docs/her-download.md.
- Fixed a build run from a corrupted copy of the app template failing slowly and confusingly; now checks the template's code signatures up front and fails immediately with a clear error.
- Made the source picker in the main window a real `List` again (for proper VoiceOver/keyboard support) while fixing the pixel-rounding bug that previously caused it to visually "nudge" rows on selection.

</details>

## 0.5.0 — 2026-10-21

### New

- Add crash and failure reporting. If a game fails to build, something goes wrong while you're playing, or Second Chance itself crashes, it can now send a report so the problem gets fixed. The first time this happens it asks how much detail you're comfortable including, and you can change your answer later in Settings.
- Full screen games now behave like other full screen apps on your Mac, so you can switch away to another app or Mission Control and back without losing full screen.

### Fixed

- Fixed The White Wolf of Icicle Creek quitting a few seconds after it starts on some Macs.
- Fixed Second Chance closing silently and without explanation when a game failed to start properly. It now tells you what went wrong.
- Fixed menus closing by themselves a couple of seconds after you open them while playing some games in full screen.
- Fixed your first click sometimes being ignored right after a game goes full screen.
- Fixed the cursor landing slightly off from where you click while playing full screen games on Macs with a notch.

<details>
<summary>Behind the scenes</summary>

- Rewrote the release notes generator's prompt so bullets lead with a short headline, stay to two sentences, drop technical details players don't care about, and avoid telltale AI writing habits (em dashes, "it's not X, it's Y", lists of three, words like "seamless" and "quietly").
- Sped up the release notes rewrite step from 2-3 minutes to about 30 seconds by running it with a faster model and lower reasoning effort, and made it stream its progress (what file it's reading, what it's writing) instead of sitting silently.
- Corrected the documented explanation for why crashed wrapps used to hang beyond kill -9: it wasn't two crash handlers conflicting, it was inherited Crashpad state from being launched inside VS Code. Clarified why the crash reporting SDK still has its own handler stand aside for Sentry.
- Moved the Sentry crash-reporting DSN and project identifiers out of source code and into a gitignored .env file, so forks and other contributors' builds no longer report crashes into this project's Sentry account. The release process now refuses to publish a build with no DSN configured.
- Documented how failure reports work: what each detail level includes, how data is redacted, and the chain of crash handlers involved. Release builds now upload debug symbols to Sentry automatically so crash reports can be matched back to source code.
- Fixed a bug where a crash from the previous run could be resent repeatedly in a loop instead of once, and trimmed a detailed report's process list down to just Wine and Second Chance's own processes instead of every process running on the Mac.
- Added the crash reporting SDK to the app and to each game's generated app, wired up so it stays off during development, testing and headless runs until a reporting key is configured.
- Added a way for a game's wrapper app to detect when a game quit before it actually started (rather than a clean exit from the player quitting), by watching for its first rendered frame and for quit requests reaching the game process directly.
- Fixed games that need a 4:3 display resolution quitting on Macs whose screen doesn't support one, by telling Wine to pretend the switch succeeded and scaling the game's picture to fit instead.
- Fixed the cursor lock in DirectDraw games taking about 5.6 seconds to engage after going full screen; it now takes effect within about 2 seconds by watching for the actual lock instead of waiting on a fixed delay.
- Reworked how the automated test suite captures and clicks through games: it now talks to lightweight in-process helpers built into each game's app over local sockets, instead of relying on screen recording and accessibility permissions, which previously had to be granted and made test runs flakier.
- Fixed the automated tests failing to capture ScummVM-based games on macOS 15 due to how those games report their compatibility version to the OS.
- Fixed the automated tests waiting out long timeouts instead of failing quickly and clearly when a game's window couldn't come to the front because the screen was locked.
- Fixed the automated tests failing to recognize a fullscreen Direct3D game's window as fullscreen, and improved their ability to click through games' intro and splash screens so test runs finish faster.
- Fixed `sc wrapp update` not copying one of the in-process test/diagnostic helpers into an existing game app, which meant test runs were sometimes exercising stale code.
- Changed system load logging so it only logs during a build or game run (and only while load is heavy, rather than constantly), making logs more useful for diagnosing slow performance without spamming them.

</details>

## 0.4.0 — 2026-10-20

### New

- Second Chance now updates itself when a new version comes out.

<details>
<summary>Behind the scenes</summary>

- `sc release` now signs the packaged app with the Sparkle key from the login keychain and publishes an `appcast.xml` alongside the zip on the GitHub release, so the app can find the update. It checks up front that the key in the keychain matches the one the app trusts, and stops before packaging if it doesn't.
- `sc release` now turns the changelog generated from commit messages into notes aimed at players: when Claude Code is installed it rewrites them into New / Improved / Fixed with the developer-only changes tucked into a collapsed "Behind the scenes" section, reading the git history where a commit message doesn't explain itself. Those notes go into the version's section of `CHANGELOG.md` — the copy that gets committed — and the release pauses there so they can be edited by hand. When it continues, it reads that section back and uses it for both the GitHub release and the app's update window. `--plain-notes`, a missing Claude Code, or a failed rewrite all fall back to the generated notes as they are.
- Ctrl-C at one of `sc`'s prompts now actually stops it. The prompt library's key reads blocked on stdin and ignored the cancelled task, so the first Ctrl-C printed "stopping" and hung until a second one killed the process outright, skipping cleanup — which is how `sc release` managed to leave a half-applied version bump behind. Key reads now poll and give up once the task is cancelled, and the prompt throws instead of acting on whatever option happened to be highlighted.

</details>

## 0.3.0 — 2026-10-20

### Bug Fixes

- **sc-cli:** Sc release takes back only its own changes when it stops
- **steam:** List owned games in release order, without "Nancy Drew: "
- **wrapp:** Don't hang when quit before the game has started
- **sc-cli:** Keep both integration suites' progress in sc's game table
- **wrapp:** Open Wine games fullscreen again, Steam-launched ones included
- **wrapp:** Judge the later Her games' exit by their own log, not their exit code
- **steam:** Explain what Steam's local network prompt is for
- **sc-cli:** Undo a failed release's changes
- **sc-cli:** Don't read an unparsed option group in release
- **sc-cli:** Start the app as its own responsible process in wrapp build
- **test:** WrappPuppeteer stops with its test, and ends the wrapp's whole Wine prefix
- **build:** Key the Wine prefix cache on the engine and drop stale prefixes
- **build:** Make copied game discs writable so wrapps can be deleted
- **wrapp:** Bring a slow-starting game to the front when its window appears
- **test:** Count the save warning confirmed once its button has gone
- **test:** Only count the save warning dismissed once it has closed
- **test:** Click Exit again where it was found when OCR loses it
- **build:** Keep working when every core is busy
- **test:** Keep a screenshot when the main menu never appears
- **build:** Retry an installer or patcher that found no display
- **wrapp:** Wait up to 3 minutes for Wine's desktop before a game too
- **build:** Wait up to 3 minutes for Wine's desktop before an installer
- **test:** Give a game's first window 30 s to come to the front
- **build:** Get the Castle Malloy and Blue Moon patchers to finish
- **test:** Never test a wrapp instance an earlier run left behind
- **build:** Wait for an installer's handed-off processes before checking it
- **build:** Find InstallShield 7+'s uninstall log where it keeps it
- **build:** Fail an install its installer never recorded finishing
- **build:** Unmount and report a failure while reading the discs
- **test:** Let processes a test starts write to os_log
- **logging:** Reset the crash handler by hand, since macOS ignores SA_RESETHAND for SIGILL
- **logging:** Log ScummVM not finding the game as an error
- **wrapp:** Say when the game never started, rather than that it exited
- **logging:** Tell an SSH session from the GUI one by launchd's session type
- **logging:** Leave debug chatter out of the summary's Wine output
- **logging:** Name an NSError by its domain and code in the summary
- **wrapp:** Don't report a game stopped by quitting as a failure
- Don't follow links out of the folder being measured
- **wrapp:** Measure linked game folders, and quieten ScummVM shutdown
- **build:** Remove the unused engine whole, so the wrapp still signs
- **build:** Say why a disc image won't mount, and where a save failed
- **sc:** Survive a closed terminal, and unblock signals before exec
- **build:** Catch incomplete installs and discs of the wrong game
- **wrapp:** Report the game's real exit status, and cut routine log noise
- **build:** Strip the unused engine from wrapps
- **wrapp:** Close the info window on the main thread
- **patches:** Run patch installers by their Windows path and check the exit code
- Make wrapp focus-when-started more reliable
- Sign with apple account cert
- **wrapp:** Start Wine's desktop before launching the game
- Test hang issue
- Arch selection
- Caching logic for wine and scummvm
- Don't show cancel error if build not started
- Log to console when run from terminal
- Use native os fullscreen for wine
- Ci tests

### Documentation

- Note the save-progress dialog that holds a hand-launched wrapp
- Move release instructions to docs/releasing.md
- Historical plan for Steam support
- **steam:** Note that sc wrapp build disclaims responsibility for the app
- **steam:** Steam's permission prompts only stall builds run under sc
- Note where InstallShield 7+ keeps its uninstall log
- Record the logging overhaul as a historical plan
- Add more info on wrapp build process
- Update docs after refactor

### Features

- **wrapp:** Offer to launch without Steam under the busy-Mac note too
- **wrapp:** Offer to launch without Steam when a launch through Steam fails
- **steam:** Bring Steam's sign-in window forward, and stop Steam on quit
- **wrapp:** Say whether Steam or the game is loading, and wait longer for Steam
- **sc-cli:** Sc release --build-only skips the tests
- **steam:** Sign in first, then offer only the games the account owns
- **sc-cli:** Sc release --build-only
- **sc-cli:** Commit and tag in release, and offer to publish
- **sc-cli:** Offer to replace an existing changelog section in release
- **sc-cli:** Sc clean steam-session and steam-client
- **steam:** Steam integration suite, and Steam on the welcome screen
- **steam:** Wrapps start Steam for games that need it
- **steam:** Build wrapps from Steam
- **steam:** Steam app data for every game on Steam, and its launch engine
- **steam:** Shared Steam sign-in and a driver for the Steam client
- **wrapp:** Warn on the loading window when the Mac is too busy
- **build:** Apply the wizard-style game patches by driving them with AutoIt
- **wine:** Log what was running when a Wine run times out
- **logging:** Keep log metadata and add a JSON-lines log
- **logging:** Record crashes and termination signals
- **wrapp:** Keep a log file per launch, and capture more bad starts
- **logging:** End failed builds and bad game launches with a summary
- **logging:** Open every log with a context header and run ID
- **wine:** Stream Wine runs and log how each one ends
- **wine:** Let Wine's err class through by default
- **logging:** Classify subprocess output and give log levels a meaning
- Replace control scripts with single cli tool
- **wrapp:** Capture diagnostics when a Wine game starts badly
- Apply all game patches
- Add setup for applying game patches
- Add export/import from log window
- Improve log window formatting

### Performance Improvements

- **wrapp:** Back off the desktop readiness checks as the wait grows

### Refactoring

- GamePuppeteer to WrappPuppeteer
- Use one system for test input injection
- Rename GameWrapper to WrappTemplate
- Use the name wrapp
- Extract headless CLI driver from InstallationViewModel
- Inject dependencies into build services
- Replace InstallationContext with unified WrappBuildInput
- Extract GameInstallerRunner and ISOMounter from install services
- Use swift-log for logging

