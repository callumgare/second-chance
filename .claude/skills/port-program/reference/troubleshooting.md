# Symptom → cause → fix

Read the logs first: the build's (`sc wrapp build` prints where; every step
under `DerivedData/sc-logs/`), and the wrapp's own (`docs/logging.md`
says where). Wine's `err:` lines usually name the cause, and a message box's text is
there too (`trace:msgbox:MSGBOX_OnInit L"…"`, on by default; a program's own
dialog windows aren't traced). `scripts/wine-digest.py <log>` sums both up,
and `--since <earlier log>` says what changed. For more,
`SECOND_CHANCE_WINEDEBUG=+seh,+loaddll open -n <app>`, or in a puppet
session `sc puppet start <name> --wrapp <app> --debug wine=+seh,+loaddll`
(keep runs short). `--keep-saves` keeps a session's saves for the next
`start` of the same name, to test loading a save after a relaunch.

## Contents

- [Wine](#wine)
- [Building from a disc image](#building-from-a-disc-image)
- [Testing (WrappPuppeteer)](#testing-wrapppuppeteer)
- [ScummVM](#scummvm)
- [DOSBox](#dosbox)
- [Director games, whatever runs them](#director-games-whatever-runs-them)
- [Director games under ScummVM: getting at a failing scene](#director-games-under-scummvm-getting-at-a-failing-scene)
- [Bounding a wait](#bounding-a-wait)
- [A hang: cleaning up after it](#a-hang-cleaning-up-after-it)

## Wine

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Quits within seconds, exit 0, nothing drawn | The display mode switch failed | The prefix has `EmulateModeset` already; check the log for `ChangeDisplaySettings … returned -2`. `GameQuitCheck` reports it (`docs/wine-in-process-helpers.md#quit-watch`) |
| `nodrv_CreateWindow … no driver could be loaded` | Run outside the GUI session (SSH) | Run it in a slot: `./run-in -- <sc args>`, or Screen Slots' `run` for anything else (sc itself refuses outside a GUI session) |
| Wrong colours, slow 8/16-bit game | DirectDraw palette on Mac | `DO wine.cnc-ddraw` and `--wine.graphics=direct-draw` |
| First click does nothing | cnc-ddraw swallows it | The launch's `--wine.graphics=direct-draw` arms the cursor lock; check the log for it (`docs/wine-in-process-helpers.md#cursor-lock`) |
| Black screen, D3D game | wined3d lacking a feature, or an unscaled emulated mode (a Wine before 10.8, or WineHQ's 11.x) | Our 11.x builds; `+d3d` trace briefly |
| D3D10/11 program fails ("Failed to initialize graphics… DirectX 11", `d3d11: failed to create device`) | wined3d gives at most feature level 9_3 on a Mac (`+d3d11,+dxgi,warn+d3d`: `wined3d_select_feature_level None of the requested…`) | `DO wine.dxmt` (or `DO wine.dxvk --into=<the exe's folder>`) and `LAUNCH --wine.window-host=off` (`docs/wine.md#direct3d-10-and-11`); D3D12 is out of reach |
| Vulkan/DXVK game's window all black, frames presented | The wrapp's window host doesn't carry Vulkan surfaces | `--wine.window-host=off` (try `--debug no-host-windows` first to confirm) |
| An Unreal Engine 1 game asks for a renderer, then shows black with Glide | It defaults to Glide, which no Mac has | Set `GameRenderDevice=D3DDrv.D3DRenderDevice` (or OpenGL) in `System/<Game>.ini`, or in the `Default.ini` it's made from: change the keys, never write a whole ini (it holds dozens of entries the engine needs). Check OldUnreal's patches first ([engines.md](engines.md#source-ports)) |
| A guide says to set `WINE_CPU_TOPOLOGY=1:0` for an old game's crashes | Proton's variable: upstream Wine and our builds don't read it (checked 2026-12-06), so it does nothing | Confirm one CPU is really the fix first; then CPU affinity another way (`start /affinity 1` in the launch, or a module option), not the variable |
| "Please insert the disc" | Disc check | Keep the disc as a CD-ROM drive with its label (`WINE.KEEP-DISCS`, `WINE.MOUNT --cdrom`) |
| Disc check fails, SafeDisc/SecuROM files present | Protection driver can't load | Another edition (GOG/Steam) or the publisher's no-CD patch |
| A 16-bit program or `SETUP.EXE` fails at once (`LDT`, `winevdm`) | Wine's own Win16 support under Rosetta 2 | Use the program's 32-bit build; or run it under otvdm ([engines.md](engines.md#win16-under-otvdm)); for a setup, unpack it (`deark`, `unshield`) and do its steps |
| Under otvdm, every allocation fails after the program's start, or `krnl386.exe16` fails to load (`c06d007e`) | A Wine before 11.23 macfixes build 5 (its DOS area overruns Wine's memory areas); or otvdm's DLLs not native | Build 5 or later; every otvdm `*16` DLL native in `DllOverrides` ([engines.md](engines.md#win16-under-otvdm)) |
| Under otvdm, "requires 256 colors" (or a similar colour-depth refusal) | otvdm reports the true-colour screen unless the program has the `256COLOR` compat layer | The layer in `HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers` (`~ 256COLOR 640X480`) plus `DIBPalette=1` in `otvdm.ini`; keyed as otvdm keys it, which differs for a program on a CD ([engines.md](engines.md#win16-under-otvdm)) |
| Under otvdm with `DIBPalette`, scenes stay black but for what animates, or sprites leave black boxes | otvdm 0.9.0 repaints on every palette step, and a game that only erases in `WM_PAINT` (Lost Mind of Dr. Brain) is left black (otvdm #1114) | otvdm PR #1636's palette shadow; check `gh search issues --repo otya128/winevdm "<title>"` for the program first (2026-12) |
| A Wine program's saves stay in the app though `LAUNCH` mounts a store over their folder | A Wine whole-folder store counts only under `C:/users/` (`RecordedLaunch.savesVolume`); one elsewhere is recorded and never connected, and the checks don't say so | The build makes the folder and the launch keeps its files: `--mount=type=store,source=saves,target=<folder>/,files="*.DB3"` (Lost Mind of Dr. Brain, 2026-12); new files move into the store when the game quits; `files="*"` for a folder of saves named by the player (I SPY Treasure Hunt's `SAVED GAMES`, 2026-12). Even under `C:/users/`, the wrapp links only Documents to the saves store (`WineRuntime.connectSaves`), so a whole-folder mount at `AppData/…` (Key Fairy Demo's) looks unconnected too: check a launch's log for `[User files]` lines and the folder for a link |
| A game's window is a borderless popup the size of its screen and `--wine.window=fullscreen` leaves it a window | The window host takes only titled windows into a Space | Under otvdm, `WindowedFullscreen=1` (PR #1636's) makes it a titled window; otherwise, for now, it stays a window |
| A Win16 or 8-bit program's picture has red blotches where whites or greys belong | Its palette names the system colours by index (`PC_EXPLICIT`), which Wine before 11.23 macfixes build 5 drew as reds | Build 5 or later |
| Some pop-ups or dialogs come up plain white (border drawn, inside not), always the same ones | The program resizes them with `SWP_NOREDRAW` (a drop shadow, say) across a 128-px step of Wine's window surface, which Wine before 11.23 macfixes build 6 lost the picture of: a white one's width or height is 1–4 over a multiple of 128 (The Way Things Work, 2026-12) | Build 6 or later. A `+win` trace shows `window_surface_create` with no `move_window_bits_surface` after it |
| Animations and their sound stop when the person switches to another app, and stay stopped (or start over) when they're back | The program stops its media on `WM_ACTIVATEAPP` and never restarts it, as it did on Windows (The Way Things Work); not Wine's. Its handler is quick to find by disassembly | `LAUNCH --wine.focus=keep`: the program isn't told it lost focus to another app |
| A program ignores clicks for a few seconds at a time | It takes no input while one of its own animations plays (The Way Things Work) | Nothing to fix: a test waits for the animation (the picture still) before clicking |
| A window made for 640x480 is a small box on a big display | The program won't let it be resized | `LAUNCH --wine.window=fullscreen --wine.resize=scale`: it starts in a fullscreen Space, and out of it can be resized, its picture and dialogs scaled |
| "An unknown error has occurred while initializing…", "Required files are missing… run Setup again" from a program installed by hand (its setup couldn't run) | Values its setup writes in the registry, or files it copies elsewhere too, are missing | A `+reg,+file,+msgbox` trace (the engine's own `wine` on the prefix, in a slot): list the `RegQueryValueEx` names it asks for just before the message, and the `not found` files. The value names are often UTF-16 strings in a resource DLL, beside how they're used. Encarta 97 (2026-12): `BookPath`, `DATPath`, `CodePath`, `DiscPath0` (`D:\`, where its `ENC97.CD1` marker is), and its `UPDATES\*` beside the exe |
| The app's Quit keys stop working part-way, after one closed a window (an Alt+F4 that closes an inner screen) | Before 2026-12-10 the quit watch posted every key to the window the first went to, and a closed window's events are lost | Fixed (each key goes to the game's window as it is then, `quit_watch.m`); check the log for "the quit keys go on in the game's window now" |
| Installer hangs at the end | It waits on a dialog, or spawned a process that never exits | Its log/screenshot; `--automation` with AutoIt, or `--creates` so the build knows when it's done |
| No video, black where a cutscene goes | Codec or QuickTime missing | Imports/requirements: `winetricks icodecs` (Indeo), `cinepak`, `quartz`; QuickTime for Windows (`quicktime72`). Smacker/Bink need nothing |
| A Director game says "Please install QuickTime" though QuickTime 7 is installed | Apple's QuickTime 7.6 (`winetricks quicktime76`) under Wine 10 (wow64): its msiexec crashes at the end (and winetricks' hidden winedbg dialog then hangs the build), and `QuickTime.qts`'s DllMain returns 0 (a `+loaddll,+module` trace: "Initialization of QuickTime.qts failed") | Use the QuickTime the disc ships (Bioscopia's QuickTime 4 setup), clicked through by AutoIt under `RUN` (`sc puppet start --wine` + `controls`/`do … click cN` + `autoit` drafts the script). Close any folder window the setup opens, or the build waits on `wineserver -w` for ever (Bioscopia, 2026-11) |
| A Wine game's puppet captures all fail: "the game window isn't in its fullscreen Space yet", `state` stuck at `fullscreen=1 native=0`; the log says "re-entering native fullscreen" every 0.5 s with no will-enter | The program made a borderless window the size of the screen (a Director projector), Wine counts it as maximized, and Wine's own toggle refuses a maximized window | `LAUNCH --wine.display-mode=<its stage's size>`, which the native fullscreen helper now takes into a Space (below, Director); `--wine.window=windowed` only keeps it out of one (Bioscopia, 2026-11) |
| A program's picture sits small in the middle of a black, screen-sized window | It covers whatever screen it finds and draws at its own size, without setting a display mode (a Director projector) | `LAUNCH --wine.display-mode=<its size>` (`docs/wrappfile.md`): Wine scales its window up and the helpers fit the picture, aspect kept (`docs/wine-in-process-helpers.md#a-display-mode-the-launch-sets`) |
| With an emulated display mode, a GDI picture is drawn from the left edge with a white bar on the right, and clicks land a bar's width off | WineHQ's Mac driver shows win32u's scaled GDI surface from the window's origin while the mouse is mapped as centred (10.0 to 11.22) | A Wine that has `gdi-scaled-centred` (our builds) |
| A thin flat-grey or white strip, a few pixels wide, at the right and/or bottom of a scaled GDI picture, only on some displays | win32u scales by a whole-number DPI (`round(96 × display/mode)`, the smaller axis) but places the client view by the exact ratio, so on a display that isn't near a multiple of the mode it paints a few pixels short (2560x1440 at 800x600: 1917x1438 in 1920x1440) | A Wine that has `gdi-scaled-centred` (our builds, which paint at the exact ratio). To check a change, look at the picture's edges at a display size far from a multiple of the mode; a background login's display was only 1920x1080, so run a test program at another mode (Bioscopia's log, step 26) |
| No music | DirectMusic, MIDI | Wine's own DirectMusic first; MIDI goes to macOS's synth. `winetricks directmusic` only if Wine's can't: it brings Microsoft's `dsound.dll` too |
| Stuck on a loading screen for minutes; `err:dmsynth:synth_sink_render_thread WaitForMultipleObjects returned 0` every ~1.5 s | Wine 10's DirectMusic synthesiser plays out its 2 s buffer each time a sink stops, and Game Maker 7 games stop one for every sound they load (Iji, 2026-11) | Wine 11.2 rewrote it: move the program to a Wine 11 (Iji runs on our 11.22 builds). Not `WINE.WINETRICKS directmusic`: it loads as fast, but its Microsoft `dsound.dll` leaves MCI's (DirectShow's) MP3 music silent |
| A screen freezes, no frames at all, for about a minute the first time the program plays a sound or video, then carries on; only sometimes (after another app has run) | GStreamer rescanning its plugins inside the game; fixed 2026-11-07 by a plugin cache per copy, built by the build ([docs/wrapp-launch.md](../../../../docs/wrapp-launch.md#gstreamers-plugin-cache)) | If it's back: is the build's log missing `[GStreamer] Plugin cache built`? A sample (SIGUSR1 to the wrapp) shows the game's thread waiting in quartz while a thread loads `winegstreamer.dll` |
| MP3 music plays (MCI says its position advances) but nothing is heard; sound effects fine | Microsoft's `dsound.dll` (`winetricks directmusic` or `dsound`) under Wine's DirectShow audio renderer (Iji, 2026-11) | Leave dsound Wine's own. A quick check: play the MP3 by hand through `mciSendString` in the prefix and measure with `sc puppet audio` |
| A winetricks verb fails: `Cannot find cabextract` | The wine engine's `build-tools/cabextract` isn't on winetricks' `PATH`: winetricks was run outside a build (by hand, or from a script), or the engine was prepared before it had one | Run the verb through a build (`WINE.WINETRICKS`), which puts the engine's `build-tools/` first on `PATH`; by hand, put that folder on `PATH` yourself ([docs/modules.md](../../../../docs/modules.md#engine-packages)) |
| `WINEDLLOVERRIDES=… open <app>` changes nothing | The wrapp builds Wine's environment itself and doesn't pass it on | Experiment in the prefix directly (`WINEPREFIX=<app>/Contents/SharedSupport/prefix WINE=<app>/Contents/SharedSupport/wine/bin/wine`), or a `WINE.REGISTRY` DllOverrides step |
| Text missing or wrong font | Its fonts weren't installed | The installer installs them; or copy the `.fon`/`.ttf` into `C:/windows/Fonts` and register them |
| `Unhandled page fault` on start, Armadillo/protected exe | Rosetta faults on its tricks | A Wine that has `rosetta-fs-addr32` and `rosetta-softice-probes` (our builds; `docs/big-fish.md#armadillo-under-rosetta`) |
| "The MIDI driver for your sound card could not be found" (Exit only), then it quits | A Learning Company game (Gizmos & Gadgets) probing Windows 3.1's `C:\windows\system\midimap.cfg` (WineHQ bug 60122; MR 11568 unmerged 2026-12) | An empty file: `RUN mkdir -p SharedSupport/prefix/drive_c/windows/system && touch …/midimap.cfg` |
| "The … CD could not be found" though `WINE.KEEP-DISCS` gave it D: | The game reads where its disc is from an ini its setup wrote (TLC's `CDDrive=` in `ssgwincd.ini`), not by looking | `+file,+profile` trace (`sc puppet start … --debug wine=+file,+profile`, then grep the launch log for `GetPrivateProfileString`): it shows the file, section and keys; write the ini in the build |
| The players' saves are back to the build's after rebuilding or updating the app | A `files=` store's file the build wrote (a `RUN`, an extraction) is dated the day of the build, so it's newer than the person's and `FilesMount.connect` moves it over theirs (Gizmos & Gadgets, 2026-12) | Date it as a setup would: `touch -t` an old date, or the archive member's own date (Gizmos & Gadgets' `is3-extract.pl`); a `COPY` from the disc is fine |
| The app's Quit leaves the game's own "Exit… your game will be saved? Yes/No" up and kills it 21 s later, losing progress | Wine's quit closes the window, the game asks, nobody answers | `--wine.quit-key` and `--wine.close-key` that close and answer (`alt+f4 wait=1s return`), twice if a hint or message can swallow the first (Gizmos & Gadgets) |
| Runs, but saves vanish on relaunch | It writes outside any volume | Find where it writes; make a volume |
| Saves beside its exe, or in `C:/windows` | A Wine volume can only be under `C:/users/` (2026-11) | Look for a setting that moves them (LaserTank's `NETWORK_INI` only moves them to `C:/windows`); otherwise note in the manifest that they stay in the app, and report it |
| The app's Quit does nothing; the wrapp ends the game by force and its scores/settings (written on exit) are lost | The game ignores Wine's quit (`WM_QUERYENDSESSION`): Allegro 4 games do (Icy Tower, 2026-11), Game Maker 7 ones too (Iji) | `LAUNCH --wine.quit-key=<keys>`, in the key notation (`docs/wrappfile.md#key-sequences`): `f12:hold=5s` holds F12 for 5 s, repeating as a held key does (a game that takes repeats as presses walks its menus), and a hold always says how long; `up return*2` presses keys in turn, 2.5 s apart, unless a `wait=` between two (`escape wait=0 escape`) or a `gap=` first (`gap=500ms up up return`) says otherwise. When the quit key first asks the player, `--wine.quit-confirm-key=<keys>` is what a second Quit presses (Icy Tower: `--wine.quit-key=escape --wine.quit-confirm-key=escape:hold`). Write `:hold` rather than a bare key, which `sc bundle check` warns of. Try the keys first with `sc puppet do <name> key escape:hold=4s`. Find the game's own quit path by hand first, from a game, its menu and paused. A Director projector quits at once on Wine's quit **without** running its quit handlers, so a game that saves only as it quits (I SPY Treasure Hunt) loses the player's progress: give it its own quit key (`escape`), and press it twice a few seconds apart if a scene ignores keys (its intro train ride did) |
| Keys reach the game from `sc puppet do`, but not ones a helper posts | An `NSEvent` key with empty `characters` is unseen by a game reading typed keys; a down and up let out together (Cocoa's main thread held up) are a press a polling game misses | Give posted keys their characters (`\x1b` for Escape); time each up from its down. `SECOND_CHANCE_WINEDEBUG=+key` shows each press and release as Wine got it |
| Hangs on exit: its own log stops at its last shutdown step, 0% CPU, window still up; intermittent, more on one Mac than another | Allegro 4.x's `remove_timer` waits INFINITE on a `_beginthread` handle the CRT already closed; wineserver reuses the value (Icy Tower, 2026-11: ~3/11 exits on macOS 26, 0/41 on macOS 15) | `WINE.PATCH keep-thread-handles` in the stage, after it has Wine: its msvcrt then keeps `_beginthread` handles open (`docs/modules.md#the-wine-modules-patches`). A Wine-side backtrace of a hung game: `winedbg` attached through `sc wrapp wine` (one capture per hang: attaching ends it under wow64) |
| The log warns "Native fullscreen: no eligible window after 90s" and "Cursor lock: no settled game window after 100s", yet the game is fullscreen and takes clicks | A false alarm when the wrapp hosts the game's windows: the game's process never has a window of its own, and the two helpers' searches time out there (every hosted game that runs over 90 s, 2026-12) | Judge fullscreen and the pointer from the `[WineHost]` lines instead ("into a fullscreen Space", "The game holds the pointer"); `sc puppet` state answers from the host too. Until the helpers stand down when hosted, ignore those two warnings |
| A DirectDraw game's windowed mode fails under cnc-ddraw (its log: setting a windowed mode failed, then fullscreen), or switching to it from its options crashes it (`Unhandled page fault` on a NULL `screen`) | Asked for a window (`DDSCL_NORMAL`), cnc-ddraw makes up a display mode the size the window has then, often a sliver, and its `GetClientRect` hook reports that size; Allegro 4's windowed driver checks the client area is the size it asked for and gives up (Icy Tower, 2026-11) | Give the game's exe its own `ddraw.ini` section with a made-up mode of the size it asks for: `EDIT C:/windows/syswow64/ddraw.ini --ini=<exe name>.fake_mode=640x480x16` after `DO wine.cnc-ddraw`. cnc-ddraw doesn't lock the cursor in that mode, so the cursor lock helper gives up after its 15 clicks |

## Building from a disc image

| Symptom | Cause | Fix |
| --- | --- | --- |
| `hdiutil: attach failed - no mountable file systems` | A hybrid Mac/PC disc: hdiutil follows its Apple partition map to the HFS side | Fixed 2026-11-04 (`ISOMounter.mountISOSide` mounts the ISO 9660 side). By hand: `hdiutil attach -nomount -readonly <iso>`, `mount -t cd9660 -o rdonly <dev> <dir>`; `umount` before `hdiutil detach`. If that detach then times out, `kill -9` the image's `diskimages-helper` (a hand `mount_cd9660` behind DiskArbitration's back can leave the disk half-released, 2026-12-09) |
| Some files read as I/O errors once mounted (`cp`: `fcopyfile failed: Input/output error`), bsdtar says "Invalid location of extent of file", `hcopy`: "incomplete block read" | A truncated image: the ripper copied only the ISO 9660 side's declared size, and a hybrid disc keeps files past it (archive.org's The Time Warp of Dr. Brain, 22 MB short, its exe among them) | identify.py says `TRUNCATED` and names the files. Nothing rebuilds them: get a complete image (a redump-verified one where it exists; check its SHA-1 at redump.org) |
| A plain `hdiutil attach` of anything takes ~120 s, or fails at once with "Resource temporarily unavailable"; detaches time out ("timeout for DiskArbitration expired"); `diskutil eject` of even a healthy, mounted image hangs; `hdiutil create -srcfolder` hangs too (it attaches inside) | A disk image left half-attached (a device in `hdiutil info`, no mount point) keeps DiskArbitration from going idle. The trigger caught: an attach made while another image's detach was stalled. It's Mac-wide: another session's or tool's tests (wrappa's) can cause it | `hdiutil info`: `kill -9` the stuck image's `diskimages-helper` (its "process ID") if it's yours. One attached with `diskutil image attach` is served by `diskimagesiod`, which only root can kill: ask the person. **Never fall back to `diskutil image attach`** (it hangs for good, not 120 s), and don't rely on `hdiutil detach -force` (it only prints a deprecation warning). Attach one image at a time, never while a detach is running. A hybrid disc that took 4 min to mount took 0.7 s once this was cleared (2026-12-09). Meanwhile, build from the disc's files: extract the ISO 9660 side (`bsdtar -xf <iso>` into an empty folder) and pass the folder as `--disk`, which DiskWrappBuilder takes without mounting; `sc test scenario` on that wrapp still checks needles and quitting (I SPY Treasure Hunt, 2026-12) |
| `couldn't be copied … Attribute not found` / EINVAL on a folder | A hybrid disc's ISO side lists Mac forks as AppleDouble `._` files | Fixed 2026-11-04 (`copyContents` copies contents alone, without `._` files) |

## Testing (WrappPuppeteer)

| Symptom | Cause | Fix |
| --- | --- | --- |
| `Game window did not go into a fullscreen Space within 120s` | The program asks for a window, and native fullscreen leaves it in one (`Native fullscreen: the game asks for a window`): it goes fullscreen only when the program asks (a Direct3D borderless window covering the screen, a DirectDraw game setting a display mode through cnc-ddraw). A test with no `tests.window` expects fullscreen | If the program's window is what it should be, say so: `tests: { window: windowed }` (LaserTank, SkiFree, Icy Tower). If it should be fullscreen and the helper misjudges it, `LAUNCH --wine.window=fullscreen` forces it (docs/wine-in-process-helpers.md, "When the launch says") |
| `--wine.graphics=direct-3d` but the log says `Cursor lock armed` | The in-process helpers read the exe's imports (`ddraw.dll` → DirectDraw), not the launch (seen with Iji, 2026-11) | The lock is the launch's choice now: `--wine.mouse=grab-early` (with `DO wine.cnc-ddraw`), or `--wine.mouse=free` for a game played with the keyboard; a launch recorded before the option still infers it |

## ScummVM

**Look inside with ScummVM's debugger first**, for any ScummVM game and any
engine: an error, a hang, a scene that never comes, a puzzle that won't
take a click. Run the wrapp under `sc puppet start <name> --wrapp <app>`.
An engine error opens the console by itself, and Ctrl+Alt+D opens it at
any time (after `sc puppet do <name> focus`). Type commands with `sc puppet
do <name> type "<command>" --then "key return"`, and read what they print
with `sc puppet log <name> --grep '  ScummVM  '`, which has all of it,
however many screens long (`docs/dev-cli.md#scummvms-debugger`). `help`
lists the engine's own commands (each engine has its own: Director's
`bt`, `v`, `disasm`, `xl` and breakpoints; others show rooms, scripts,
inventory or flags), and every engine has `debugflag_list`,
`debugflag_enable <channel>` and `debuglevel <n>` (a channel prints
nothing until the level is high enough: 5 is a lot), which turn its debug
channels on into the same log from that moment, so what happens next is
traced.

| Symptom | Cause | Fix |
| --- | --- | --- |
| `--detect` finds nothing | Wrong folder, Mac files without resource forks, or an unknown release | `--recursive`; for Mac data use MacBinary or `dumper-companion`; ScummVM's "unknown variant" message gives md5s to compare with its detection table |
| A Director game's Lingo error ("Builtin 'count' did not return value!", "… should be of type ARRAY …, not VOID") | A builtin was given VOID: usually what an Xtra or file call returned for something ScummVM doesn't do | At the error, in ScummVM's debugger (above): `bt` for the handler, `v` for the VOID, `disasm <script>:<handler>` for the call that gave it; then that Xtra's or builtin's source in ScummVM (`engines/director/lingo/xtras/`, `lingo-builtins.cpp`). Ingenious: FileXtra's `DirectoryToList` gives VOID for a folder that isn't there |
| "Unable to locate the '….dat' engine data file" | The Wrappfile's `SCUMMVM.KEEP-DATA` took that file out | Name it in `SCUMMVM.KEEP-DATA` too |
| A warning that the game is unstable/unsupported | ScummVM's support level for it (every Director game is `ADGF_UNSTABLE`) | Keep it: the player should know a game isn't fully supported, and save often. Test how far it plays; say in the manifest's `notes` what works. The integration test must click past it (a needle for the dialog's button in the bundle's `tests/needles/`) |
| Detected, starts, then exits 1 after seconds: `ERROR: Builtin '…' did not return value!` (Lingo) | The director engine can't yet run something the game's scripts do (Ingenious under 2026.3.0, 2026-11) | `--detect` isn't "it runs": always launch to the title. Try a newer ScummVM (its releases, or a daily build) by hand, under the ground rule on engines from their makers, and, if fixed, propose the scummvm module's update. Otherwise the next route (Wine) |
| Director: `LINGO: syntax error, unexpected tEQ` in `MovieScript id: 0` at a line like `_name = "…"` | ScummVM can't parse a bare `x = y` assignment in the projector's startup script, `Lingo.ini` beside the exe (2026.3.0 and 2026.4.0); the globals it sets stay empty, and the game fails later for what looks like another reason (Bioscopia: the disc-2 check built `e:\` with no file name) | Rewrite each assignment as `set x to y` in a copy of `Lingo.ini` (a `COPY` in the Wrappfile replacing the game's); report it to ScummVM |
| Director: the game says its disc isn't in the drive | Its Lingo finds the CD by drive type, often through the Buddy API Xtra's `baDiskInfo(letter, "type")`; ScummVM's emulation says `E:` is the CD-ROM and `C:` the hard disk, and maps `E:\…` to the game folder | Trace it (`--debuglevel=5 --debugflags=lingoexec,paths,xobj`) and see which path it builds: put the disc's files (and its marker file, e.g. `CDNr2.rup`) at the game folder's root, and check every global in the path is set |
| A ScummVM wrapp logs `critical … Error setting up cached prefix … "prefix" doesn't exist` | The wrapp sets up a Wine prefix it doesn't have | Harmless; ignore |
| Running ScummVM windowless (`SDL_VIDEODRIVER=dummy`) to test without a screen: `Could not load any graphics mode!!`, exits at once | The OpenGL graphics manager needs a real display, and `--gfx-mode=normal` on the command line doesn't avoid it | **Windowless works** (2026.3.0 and 2026.4.0, 2026-11-05) with `gfx_mode=surfacesdl` in the config's `[scummvm]` section plus `SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy` and `mute=true`. Add `--debugflags=screenshot` (Director) to get a PNG of every frame in `./dumps/`: pictures with no screen, so it can run on any Mac without asking for a screen (but no input: it stops where the game waits for a click). Set `enable_unsupported_game_warning=false` in that scratch config only, as nobody can click the warning. A ScummVM built from source against Homebrew's SDL2 (sdl2-compat) also needs `SDL_RENDER_DRIVER=software`, or `SDL_CreateRenderer` fails ("Parameter 'renderer' is invalid") and nothing runs. |
| Clicking into an engine run by hand: macOS asks "would like to control this computer using accessibility features", or the click is dropped | Posting input to another app needs Accessibility, which a command run over SSH has not | **Run it in a slot and click with Screen Slots' `act`** (or `act_on_element`): it posts input with Screen Slots' own grants, and a command a slot's `run` starts inherits them. For a game, click as a hand would, at a point in the slot's last `screenshot` (or `at_text`). Better still, run the engine under `./run-in puppet start <name> -- <engine> …`, which inserts the helper and clicks from inside it with no grants (`docs/dev-cli.md#puppet-sessions`). A built wrapp needs none of this: WrappPuppeteer clicks from inside it |
| A windowless or hand-run ScummVM still running after `kill <pid>` | It doesn't always end on SIGTERM while busy | Check with `kill -0`/`pgrep` after a second or two, then `kill -9 <pid>`; never assume a kill worked |
| A bare ScummVM stops at "check for updates?" | First run with no settings | `--config=<ini>` with `[scummvm]` `updates_check=0`, as the wrapp's template has. Leave `enable_unsupported_game_warning` alone in the wrapp: the warning is wanted (a scratch config for a windowless experiment may turn it off) |

### Running the module's ScummVM by hand

The prepared engine is in
`~/Library/Caches/SecondChance/engines/<prepared hash>/MacOS/scummvm`
(`sc engine fetch scummvm` if it's missing). Run it with `HOME=<scratch>`, so
it doesn't touch the user's settings, and with `--config=<ini>` holding
`[scummvm]` `updates_check=0`, or a first run stops at a dialog. It can run
with no window (`gfx_mode=surfacesdl`, `SDL_VIDEODRIVER=dummy`, and for
Director `--debugflags=screenshot` for a PNG per frame), which needs no
screen at all: do that first, and run with a window only for what needs
input. An unstable game's "not fully supported" warning stays in the wrapp:
the player should know, and save often.

## DOSBox

| Symptom | Cause | Fix |
| --- | --- | --- |
| Too fast or too slow | `cycles` | A GOG or eXo `.conf` for the game says what works |
| No sound | Sound card settings in the game's own setup | Run its `SETUP.EXE`/`INSTALL.EXE` in DOSBox once and keep the config file it writes |
| Too fast, and no `.conf` for it | The module sets no cycles (DOSBox Staging gives a real-mode game 3000/ms) | `LAUNCH` a `.BAT` the build writes: `config -set cpu_cycles=<n>`, the program, then `exit` (Supaplex's `assets/arrange.sh`) |
| A `.BAT` launch leaves DOSBox at its `C:\>` prompt after the game quits | A batch file run as DOSBox's last `-c` swallows `--exit` | End the batch file with `exit` |
| Near silence | The game's own config picks the PC speaker (Supaplex ships `SUPAPLEX.CFG` `ikny`) | Have the build write the config for a Sound Blaster (DOSBox's default SB16, A220 I7 D1) |
| A key press does nothing, a held one works | The game polls scancodes and misses a 60 ms press | In a slot, hold keys: `space:hold=300ms` |
| Clicks and moves in a slot never reach the game's pointer | DOSBox holds the pointer in fullscreen on one display (its `seamless` mode works there only with two), so SDL reads only a move's distance, which `sc puppet`'s moves didn't carry (Supaplex, Lemmings, 2026-12) | Since 2026-12-10 puppet control's moves carry a distance, but the game scales it: push into a corner (`do move 0 0`), then aim by looking. Lemmings' clicks took with `--hold 400`. Supaplex's clicks were tried before this; by keyboard, a menu that takes arrows only without a mouse driver can be tried with `--set dos_mouse_driver=false` |
| The game asks the same questions (graphics, machine) at every start | Its exe asks; no switch skips it | A `START.BAT` that `AUTOTYPE`s the answers ([cookbook](cookbook.md#dos-freewaretyrian-2000)); Lemmings, 2026-12 |
| `sc puppet do key y` types nothing in DOSBox (`z` works) | Not found (2026-12-09) | Type it through Screen Slots' `act key` instead |
| Black screen (or a busy clock) for minutes after the mode switch, keys and clicks do nothing | A late real-mode game slowed to a crawl at Staging's 3000 cycles (The Incredible Machine 2's title took minutes) | `config -set cpu_cycles=max` in the start batch file; check the game's pace after (2026-12-10) |
| A CD game's speech or help is silent though its files are on C: | It reads them only from the drive MSCDEX names (TIM2's HELP/HINT `.VOC`s, 2026-12) | `LAUNCH --dosbox.cdrom=C:/<folder>/`: that folder as D:, a CD drive. By hand, `imgmount d c:\x.iso -t cdrom` takes a DOS path; `mount … -t cdrom` takes only a Mac path |
| `sc puppet`/absolute clicks land in the wrong place in a slot | DOSBox reads movement only | Screen Slots' `act mouse_move by:[dx,dy]`, then `left_mouse_down`/`up` with `nudge: false`; park at a corner with a big negative move (TIM2, 2026-12-10) |
| Asks for its key disk after some starts | A start counter file (Lemmings' `RUSSELL.DAT`) | Put the file back before each start, in the start batch file |

## Director games, whatever runs them

What Macromedia Director itself does, so it holds under Wine (the projector)
and ScummVM alike. Found on Bioscopia (Director 8, 2026-11-07).

- **The projector doesn't set a display mode.** It covers the screen it finds
  with one borderless window and draws its stage (often 800x600) in the
  middle. A title that wants a size may only check the desktop's (Bioscopia's
  start screen says "requires 800 x 600" otherwise, and goes straight on at
  that size). Under Wine: `LAUNCH --wine.display-mode=<the stage's size>`.
  Look for Buddy API's `baSetDisplay` in the Lingo before assuming otherwise.
- **A laggy cursor is the movie's frame rate, not Wine.** Titles that draw
  their own cursor hide the system's (`cursor(200)`) and move a sprite to
  `the mouseH`/`the mouseV` in `on idle`, so it moves once a stage frame.
  Director's default tempo is a movie's `frameRate`, kept in its config
  chunk (ScummVM's log prints it as `frameRate: n` when it loads the movie);
  Bioscopia's is 10, so the cursor redraws every ~100 ms whatever the Mac.
  Measure before blaming the engine: CPU low and frames ~1/frameRate apart
  means the tempo caps it, and a cheaper redraw can't help.
- **The tempo can't be raised from outside the movies.** `puppetTempo` in
  `Lingo.ini`'s `startup` doesn't outlast the first movie change, and nor
  does a `timeoutScript` set there (Bioscopia, Windows projector). Raising it
  means patching each movie's `frameRate`; in an Afterburner (`.dcr`/`.cct`)
  movie that chunk is compressed and carries a checksum Director checks, so
  decompress, edit, re-checksum and recompress. Not built: the user chose to
  keep Bioscopia's 10 fps (2026-11-07). Animations timed by `the ticks` or in
  milliseconds keep their speed; ones moved a step a frame (Bioscopia's
  inventory bar) would speed up.
- **QuickTime:** see the Wine table ("Please install QuickTime").

## Director games under ScummVM: getting at a failing scene

At a running game's error, ScummVM's debugger (above) is quicker than a
trace: `bt`, `v` and `disasm` at the moment it fails. What follows is for
getting to that moment without playing there.

- **Skip the menus:** `--start-movie=<movie>` (e.g. `Game/01_entry.dcr`) with a windowless
  run goes straight to the movie under test, no clicks needed.
- **Find where a handler lives:** `--dump-scripts` decompiles every script to `.lingo`;
  `grep -l '^on <handler>'` over them names the movie or cast that defines it.
- **"Call to undefined handler" with `tell sprite(n)`:** Director 8 "code library" pattern:
  game logic in a linked movie (a `MovieCastMember` on a sprite), reached by
  `tell sprite(n)`. ScummVM 2026.4.0 (and master as of 2026-11) only `tell`s windows
  (`wrong argument type`, type 19 = sprite ref), so the linked movie's handlers are never
  found. An engine gap, not a data problem (Bioscopia).
  A patch (Bioscopia's port, 2026-11-07, not upstream) gets past it by making `tell sprite`
  switch the window's current movie to the linked one, and `tell the stage` inside it switch
  back (the library's handlers wrap their work in it); then `count(str, #char)` and
  `getProp(str, #char, i, j)` (how D5+ compiles `str.char.count` and `str.char[i..j]`) had to
  take strings too.

## Bounding a wait

**Bound every wait on a program you don't know yet.** A program being
ported hangs in ways nobody has seen: on exit (Icy Tower's did), on a
dialog nobody can see, in `hdiutil` (which once wedged a test Mac's disk
service until its helper was killed). A command that blocks on one costs
the whole of its tool call, or the program's own limit (WrappPuppeteer
waits 300 s for an exit, an install up to 30 min), and teaches nothing
meanwhile. So:

- **Wait on the signal, with a deadline.** Wait for what the step stands
  in for (the window, the exit, a log line), never a fixed sleep, but give
  the wait a bound of a few times what the step should take. Make it
  generous, and longer on a loaded Mac: Wine slows sharply once every core
  is busy, and a tight bound there reports a hang that's only slowness.
- **Use the tools' own bounds first:** `sc puppet wait … --timeout`, `do …
  --wait`, a background run (`run_in_background`) with a Monitor that
  reports the outcome or the deadline. Where only a shell will do, macOS
  has no `timeout`: `perl -e 'alarm 60; exec @ARGV' <command>`.
- **Start and wait separately.** Launch, quit or install in one step and
  wait for its outcome in another, so a hang says which part hung.
- **A hang is a finding.** When the deadline passes, look before you kill:
  a shot of the window, the log, `sample <pid>` or a diagnostics bundle
  for a Wine game. Then stop it and clean up as
  [reference/troubleshooting.md](troubleshooting.md#a-hang-cleaning-up-after-it)
  says, and note it in the log.
- **When sc's own limit is longer than you need**, say so in "Lessons for
  the skill" with the step and the bound you'd have wanted: a port wants to
  know at 30 s what an integration run waits 300 s for (the exit wait).
  The fix is an explicit, shorter option on that sc command for porting
  runs, made as any change to sc
  ([autonomy.md](autonomy.md), changing what other programs get), not a lower default, which the
  integration tests' allowance for load relies on.

## A hang: cleaning up after it

When a bounded wait runs out (SKILL.md, "Bound every wait"), look first, then stop it, then check it's gone.
Killing the process you started is rarely enough:

| What hung | Look at first | Stop it with | Left behind if you don't |
| --- | --- | --- | --- |
| A Wine program (game, installer) | A puppet `shot`, the wrapp's log (Wine's `err:` lines), `sample <pid> 3`; a diagnostics bundle (`kill -USR1` the wrapp, `docs/wrapp-launch.md#diagnostics-bundles`) | `sc puppet stop`, which ends the prefix's whole Wine session; by hand, `wineserver -k` in that prefix, then check (`pgrep -u <user> -fl wine`). Never `wineserver -k9` alone | A wineserver and its devices holding the prefix, which hang the next run in it |
| A wrapp that won't quit (its window says the game quit unexpectedly) | Its log's last lines: was the quit a failure? | Quit it as a person would (`sc puppet stop`); `kill` by pid only after | A wrapp holding its lock, so the next launch attaches to it instead of starting |
| `hdiutil attach`, or a detach or eject | `hdiutil info` (does the image have a device, but no mount point?) | Kill `hdiutil` with SIGKILL (it ignores SIGTERM), then the `diskimages-helper` whose pid `hdiutil info -plist` gives for that image (`hdid-pid`), as this user. Second Chance's own attaches do this themselves (`DiskImage.attach`). A stuck `diskutil image attach` needs root (`sudo kill -9` its `diskimagesiod`): ask the person | A wedged disk service for every user on that Mac: `diskutil list` hangs, other mounts take minutes or fail, until a restart |
| A program run by hand in a slot (an engine) | Its run's output (Screen Slots' `runs output`) | `runs stop` (its whole group), then `pgrep` by pid; releasing the slot stops what's left | A window on the slot's screen, and its load |

Kill by pid, never by a pattern you built (`pkill -f`): a pattern that comes out empty matches everything.
