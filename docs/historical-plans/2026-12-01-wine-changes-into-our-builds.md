# Second Chance's Wine changes into our own Wine builds (2026-11-15 – 2026-12-01)

A frozen record of the plan that moved what Second Chance did to Wine from
outside (in-process helpers, binary patches, host code working around Wine
bugs) into Wine itself, in wine-mac-builds' `macfixes` builds, and built the
Mac driver's host mode that shows a program's windows in the wrapp's own
([wine.md](../wine.md#a-programs-windows-in-the-wrapps-own)). Not kept
current: the code and the docs it links are. Phase 5 was carried out as
[2026-11-26-hosted-windows-fullscreen-and-cursor.md](2026-11-26-hosted-windows-fullscreen-and-cursor.md)
and [2026-11-29-hosted-windows-and-pointer-rounds-1-and-2.md](2026-11-29-hosted-windows-and-pointer-rounds-1-and-2.md)
record.

## How it ended (2026-12-01)

- **Every Wine program moved to one Wine**, wine-mac-builds' `macfixes`
  11.22 build 1, the first published (signed and notarized), rather than
  bundles moving a few at a time. The wine module dropped every other
  version (Sikarugir's 10.0_8, Gcenx's 11.0_1 and 11.21, the trial builds),
  so phase 4's rule (a helper goes once no listed Wine lacks its fix) let
  everything in its table go at once: `cocoa_start_wait.m`,
  `RosettaFaultFix`, `SkipSynthPlayout`, `screen_depth.m`,
  `scaled_picture_window.m`, `MachOPatch`'s weak dylib, and the Dock half of
  `hidden_windows.m`. Mode scaling kept only what Wine still gets wrong.
- **What a Wine has** is `has:` in `module.yaml` (phase 1's `fixes:`, named
  as there), and the helpers load through the Mac driver's plugin hook.
- **Not done**: phase 3's per-program arming through the driver's own per-exe
  lookup (the helpers still arm by the program's name); the upstream list,
  left for the person to review; 10.0 builds of the driver, dropped on
  2026-11-17 when every program was to move to 11.x.
- **What players see**: a wrapp built on 10.0_8 is rebuilt from its source to
  reach 11.22, as for any move across Wine majors; Webmaster's 256 colours
  come from Wine's per-program `ColorDepth` instead of `--wine.colors`.

The plan as it stood follows.

## Goal

Second Chance changes Wine from outside: about 6.4k lines of in-process helpers
that swizzle winemac's private classes and rewrite import tables, binary patches
of Wine's DLLs, and host code working around Wine bugs. That's fragile (a hook
broke silently when the linker's binding style changed; Wine 11.22 removed
methods two hooks target) and none of it helps anyone else.

Now that wine-mac-binaries builds our Wine, move each change to where it
belongs:

- **(a) good for anyone**: a documented patch in wine-mac-binaries' `macfixes`
  flavour, marked "not in Sikarugir", and offered to WineHQ;
- **(b) useful, but could surprise others**: an option in `macfixes` too, off
  unless the program running Wine asks for it;
- **(c) Second Chance's own**: stays here, as simple as it can be made.

`macfixes` stays something you could drop into an existing install for pure
gain (the user, 2026-11-15):

- **A fix may change what Wine does by default**, but only where nobody would
  want the old behaviour: a crash, a hang, a wrong picture, a limit a loaded
  Mac runs out (the Cocoa start wait, 5 s to 60 s).
- **Anything that is a choice is an option**, and does nothing until the
  program running Wine asks for it: an environment variable, a registry value,
  or choosing a driver. A patch adding one leaves the default path as it was,
  and says how it's asked for.
- So a change of default that someone could reasonably not want (turning
  `winemenubuilder` off, say) isn't made in Wine at all: the program running
  Wine does it, as Second Chance can.

Then build `winemac_appembedded.drv`, a Mac driver that hands every window to
the app that bundles Wine. It ships in `macfixes` as a driver of its own,
beside `winemac.drv`, used only by a prefix that chooses it (the user,
2026-11-15, in wine-mac-binaries' session). The wrapp owns the real windows, so the game's
windows are the wrapp's (menu bar, Dock, Cmd-Tab) and most of the remaining
helpers become unnecessary.

## Where it stands

- **Engines today** (`Modules/wine/module.yaml`): Sikarugir 10.0_8 (`wine@10`,
  nearly every bundle), Gcenx 11.0_1 and 11.21 (SkiFree, Laser Tank). Iji is held on
  10.0 (11.6+ crashes it).
- **wine-mac-binaries** (its own repository) builds
  plain `wine` 10.0, 10.20 and 11.21, and `macfixes` 10.0 (39 patches,
  matching Sikarugir's 10.0_8). A flavour is a full patch list per Wine version
  (`inputs/<flavour>/<version>.sh`). The review's (a) list is already in its
  `plan.md` under "Suggestions waiting for the user", and the driver's name is
  recorded there.
- **Moving to wine-mac-binaries builds** is under way in another session: all six games it tried pass on `wine-macfixes-10.0-build1`
  with the lazy-pointer hook fix, which is now on `main` (`f9140b16`).
- **Basilisk II already shows its screen in the wrapp's window**
  (`basilisk_display.m`, `MacScreen.swift`, another session's work in
  progress): shared memory passed over a socket, input sent back. It's the same
  shape as the embedded driver, and its host side is the model for Wine's.

## Ground rules

- **Who does what.** Wine source changes are wine-mac-binaries' work, done by
  its agent from a brief this plan gives. Everything in this repo is ours.
  Patches and anything written for wine-mac-binaries use no Second Chance terms
  (no "wrapp"): "the host app", "the app that bundles Wine".
- **Engine first, then our own patch** (as now): a fix moves into Wine, and only
  then does the helper or binary patch stand down.
- **A helper stands down by what the engine says it has, never by guessing from
  a version.** Phase 1 adds that. A helper's code is removed only once no Wine
  version the wine module still lists lacks the fix, because a wrapp updated by
  a newer Second Chance can still run an older engine.
- **Each fix is proved on the game that needed it** (table in phase 2), in a
  test session, before and after, and the touchy games stay pinned until their
  integration test passes on the new engine.
- **Upstream submissions are outward-facing**: each WineHQ merge request, bug
  report or Apple Feedback is the user's call at the time, from a draft.
- Commit each phase in this repo as it's done and carry on. Running notes go in
  the review's notes (`implementation-notes.md`, not committed).

## Phase 0 — fixes needed whatever else happens (this repo)

Small, independent, worth doing now.

1. ~~Merge the lazy-pointer hook fix (`6091c63d`).~~ Done, `f9140b16`.
2. **Mode scaling stands down where Wine already sizes the GL backing.** From
   Wine 10.8 (`271fcfd7`) Wine passes `-wine_updateBackingSize:` the game's own
   size and scales itself; the helper then divides again (an 800×600 game would
   draw at about 508×381; *inferred*). Detect it at run time: if the size Wine
   passes already equals the emulated mode, leave it alone. Test: White Wolf on
   10.0 (unchanged) and on 11.21, built by hand as docs/wine.md describes.
3. **Hooks Wine 11.22 removed.** `-setColorImage:` and the `colorImage` ivar
   went in the IOSurface rework (`b77a5f9b`, `1a357f7f`). Make the black-bars
   hook stand down when Wine draws its own letterbox (10.17+), and rework the
   GDI-centring crop to read the layer's IOSurface, or leave it to phase 2's
   Wine fix. Gate: before any bundle moves past 11.21.
4. **Hook robustness.** `imageSlotHolding` skips import sections by type, not
   by the name `__got`. The lazy-pointer path resolves through the image's own
   two-level namespace rather than `dlsym(RTLD_DEFAULT, …)`.
5. **docs/wine-in-process-helpers.md**: Wine's BITSPIXEL change is in 10.19,
   not 10.20, and may bring back the speckled colours `screen_depth` avoids
   (8-bit programs on 10.19+ are untested, as Director crashes there).
6. **msync variables only where there's msync.** Set `WINEESYNC`/`WINEMSYNC`
   only for engines that have it (phase 1's facts); they do nothing on WineHQ
   builds.
7. **Leftover variables from Sikarugir's wrapper.** Check whether
   `WINEBOOT_HIDE_DIALOG`, `CX_ROOT`, `MVK_CONFIG_*` and
   `DOTNET_EnableWriteXorExecute` matter on WineHQ and wine-mac-binaries
   builds; drop the ones that don't.
8. **`MachOPatch` on wine-mac-binaries builds**: their `winemac.so` has the
   install name `@rpath/winemac.so` (Gcenx's is bare), and they're ad hoc
   signed. Confirm the weak-dylib insert and the re-sign work there (earlier runs suggest they do; check the log line rather than infer).

Size: 2–3 days. Tests: unit tests for 2 and 4 where they can be; integration
runs of White Wolf, Bioscopia and Webmaster.

## Phase 1 — what each engine has (this repo)

So a wrapp arms a helper or applies a binary patch only on an engine that lacks
the fix.

- **`module.yaml`**: each Wine version gets `fixes: [...]`, named for what's
  fixed, e.g. `rosetta-fs-addr32`, `cocoa-start-wait`, `exception-ports`,
  `gl-backing-at-mode`, `letterbox`, `fullscreen-space-click`,
  `clip-follows-window`, `scaled-gdi-placement`, `emulated-palette`,
  `desktop-wait`, `exit-with-server`, `dmsynth-playout`, `plugin-hook`,
  `activation-policy`, `msync`. Schema, `sc generate`, and the module's
  release bumped. The names are Second Chance's, mapped from wine-mac-binaries'
  patch list by hand.
- **WineKit** answers `engine.has(.cocoaStartWait)`.
  `Wine.inProcessHelperVariables` leaves a helper's variable unset when the
  engine has its fix; `WineBuild.prepare` skips `RosettaFaultFix`;
  `WINE.PATCH skip-synth-playout` becomes a no-op with a log line.
- **`InProcessHelperReport`** doesn't expect a helper the engine made
  unnecessary to arm.
- **Docs**: docs/modules.md (the new key), docs/wine-in-process-helpers.md
  (each helper's "stands down when"), docs/wine.md.

Size: 1–2 days. Tests: unit tests of the arming per engine; one integration run
per engine family.

## Phase 2 — (a) fixes into `macfixes` (wine-mac-binaries)

Each is one patch, "not in Sikarugir", in `macfixes` 10.0 first, then in
`macfixes` for **every 11.x version** wine-mac-binaries builds (decided
2026-11-15). Those are a new set of `macfixes` versions: WineHQ 11.x plus the
CrossOver/Sikarugir patches ported to 11.x (CrossOver 26's versions where they
exist), plus our fixes (corrected 2026-11-15, confirmed by the user with
wine-mac-binaries). The first is `macfixes` 11.21, with A1 as patch 0040. For each, this repo then
records the fix in phase 1's list and proves it on its game.

### Wave A — biggest win, least risk

| Patch | Where in Wine | Size | Replaces here | Proved on |
| --- | --- | --- | --- | --- |
| A1. Emulate `fs:`-prefixed addr32 accesses Rosetta faults on | `dlls/ntdll/unix/signal_x86_64.c` `segv_handler`, 32-bit context only | 80–110 lines | `RosettaFaultFix` part 1 | Big Fish integration suite (an Armadillo game, trial and owned) |
| A2. Cocoa start: no use-after-free on timeout, limit 60 s, `CocoaStartTimeout` Mac Driver value | `dlls/winemac.drv/cocoa_main.m` | 20–35 | `cocoa_start_wait.m` | the nine-games-at-once load test (docs/historical-plans/2026-11-02-wine-hangs-under-load.md) |
| A3. Clear inherited Mach exception ports at start-up | `loader/main.c` or ntdll's unix init | 10–20 | (keeps `runWithoutCrashHandler`, which older engines need) | a Release build with reporting on launching a Wine game, three faults in |

### Wave B — display fixes

| Patch | Where | Size | Replaces here | Proved on |
| --- | --- | --- | --- | --- |
| B1. Backport `271fcfd7` + `ff5b9971` (GL backing at the game's size) to 10.0 | winemac `opengl.c` | hand port | mode scaling 4a | White Wolf |
| B2. Backport `2d9a2135`, `edfc7b57`, `189976fd` (letterbox) to 10.0 | winemac `cocoa_window.m` | hand port | mode scaling 4c | White Wolf, Bioscopia |
| B3. `WineContentView` keeps a click in a Space from the frame view | `cocoa_window.m` | ~5 | part of native fullscreen | Webmaster (the glove cursor), any game in a Space |
| B4. Re-clip the cursor when the clipping window moves or resizes | `cocoa_app.m`/`cocoa_window.m` | 15–25 | mode scaling 4f | Warnings at Waverly Academy, loaded |
| B5. GDI scaled picture placed at the client view, exact stretch ratio | winemac `window.c`/`surface.c`, win32u `map_dpi_rect` | 30–80 | mode scaling 4d | Bioscopia, Webmaster |
| B6. `macdrv_ShowWindow` restores in the emulated mode's units | winemac `window.c` | 10–20 | the core of mode scaling 4e | White Wolf, Cmd-Tab away and back |
| B7. A system palette for 8-bit emulated modes | win32u `palette.c` | 100–250 | `screen_depth`'s palette part | Webmaster, Bioscopia |

Held: backporting `1907a5b0` (BITSPIXEL follows the emulated mode) until an
8-bit program has been seen on 10.19+ without speckles. If it speckles, that's
a bug report, and `screen_depth`'s per-program answer stays.

### Wave C — waits and process lifetime

| Patch | Where | Size | Replaces here | Proved on |
| --- | --- | --- | --- | --- |
| C1. The desktop's wait: up to 120 s, or until explorer exits, rather than a fixed 10 s that never recovers | `dlls/win32u/winstation.c` | 10–30 | nothing removed (`WineDesktop` stays as the progress signal) | load test |
| C2. Wine programs exit when their wineserver is gone | `dlls/ntdll/unix/server.c` (kqueue on the server's pid) | 40–60 | simplifies `wine.server.kill()`'s escalation; the cwd sweep stays for older engines | `wineserver -k9` with a game running |
| C3. Backport the dmsynth sink series from 11.2 to 10.0 | `dlls/dmsynth/synthsink.c` (6–10 commits) | a few hundred lines | `WINE.PATCH skip-synth-playout` | Iji's load time |

### Upstream

Nothing is submitted yet (decided 2026-11-15). Every candidate is written down
in the review's notes (`upstream-candidates.md`, not committed) as it's made (a
WineHQ merge request with its reproducer, a WineHQ bug, or an Apple Feedback
report for A1, which is Rosetta's bug), and the user reviews the whole list at
the end of the plan: what goes, who submits it and under whose account.

Size: waves A and C about a week of wine-mac-binaries' time including builds;
wave B about a week, B5 and B7 being the uncertain ones. This repo's side is
half a day per patch (record, prove, stand down).

## Phase 3 — (b) options into `macfixes` (wine-mac-binaries)

Options, each off unless asked for (the rule under Goal), added to `macfixes`:
only those still needed once the embedded driver exists, or that let a
fragile hook go now. Second Chance's engines are `macfixes` builds already, so
nothing moves.

Built:

- **A plugin hook in the Mac driver.** `macdrv_init`, after `setup_options`
  and before the Cocoa start, `dlopen`s each path in `WINEMAC_PLUGINS` (or a
  Mac Driver registry value), logging failures. ~20–30 lines. Replaces
  `MachOPatch`, the re-signing of `winemac.so` and the wrapp-relative path.
- **An activation policy**: `Mac Driver\ActivationPolicy` = `accessory`
  makes `transformProcessToForeground:` give no Dock icon and no activation
  (CrossOver's hack 24141, generalised). Read as every Mac Driver option is:
  `HKCU\Software\Wine\Mac Driver` for every program in the prefix, named or
  not (what a program starts included), and `AppDefaults\<exe>\Mac Driver`
  only for one that should differ. It keeps Wine's programs from showing as
  apps of their own; it doesn't put their windows in the wrapp (the embedded
  driver does that). Not for a game while its windows are Wine's: an accessory
  app has no menu bar and isn't in ⌘-Tab. Replaces the Dock half of
  `hidden_windows.m` (armed today by exe name, or `*`); the show-on-file half
  stays ours.
- **Rosetta: skip `int 68h`/`int 41h`** behind an option (default off). It
  differs from NT on purpose; Second Chance turns it on for Big Fish games.
  Replaces `RosettaFaultFix` part 2.
- **A per-program BITSPIXEL** (`AppDefaults\<exe>\Mac Driver\ColorDepth`,
  say): the colour depth told to one program only, as `screen_depth.m` does,
  so the rest of Wine stays at 32 bits. Wine answers it inside its own
  process, embedded driver or not. Decided with wave B's B7 and the held
  `1907a5b0` question.
- **Keeping the mode and window while in the background**, the part the host
  can't do: Wine's Direct3D restores the desktop mode and minimises the window
  when it loses focus, as Windows does. An option to leave both alone; B6 fixes
  the misplaced restore. (Under the embedded driver the host may simply never
  tell the program it lost focus, which would make this unnecessary; the probe
  decides.)

Not built in Wine, the program running it does them: `winemenubuilder` off
(`WINEDLLOVERRIDES`) and a `GST_REGISTRY` per install (`Wine` already gives
each copy one).

Not built, because the embedded driver makes them unnecessary and the helpers
work meanwhile: a Space for a borderless window covering the screen, a
notch-safe display, the y=0 borderless placement, Enter Full Screen on ⌃⌘F,
and treating another app's non-activating panel as no focus loss. If the
early probe (phase 5, step 0) fails, these come back as options here (their
sketches are in `review-display.md`).

This repo, once they're built:

- The wine module lists the versions that have them in `has:`; the helpers
  dylib is loaded through `WINEMAC_PLUGINS` on engines that have the hook,
  `MachOPatch` on the rest.
- Per-program arming uses the driver's own per-exe lookup where it can, rather
  than reading argv[0] back from the kernel.
- Big Fish's Game Manager gets `ActivationPolicy=accessory` through the prefix.
- Bundles move over a few at a time, Nancy Drew in one batch after a full
  integration run.

Size: wine-mac-binaries 2–3 days; this repo 2–3 days plus integration runs.

## Phase 4 — retire what's been replaced (this repo)

When no Wine version the wine module lists lacks a fix, delete its helper or
patch, with its tests, docs and variables:

| Goes | Once every listed engine has |
| --- | --- |
| `cocoa_start_wait.m` | A2 |
| `RosettaFaultFix` (both parts) | A1 and the int 68h option |
| `SkipSynthPlayout` | C3, or Iji on 11.x |
| mode scaling 4a, 4c, 4d, 4f, the core of 4e | B1, B2, B5, B4, B6 |
| `screen_depth`'s palette | B7 |
| `MachOPatch` | the plugin hook |
| the Dock half of `hidden_windows.m` | activation policy |

Old engine versions stay listed while wrapps use them, so this phase follows
the bundles' moves rather than the builds.

## Phase 5 — `winemac_appembedded.drv` (both repos)

### Shape

A copy of `winemac.drv`, shipped in `macfixes` beside it, whose Cocoa half
(`cocoa_*.m`, the 86 functions in `macdrv_cocoa.h`) is replaced by messages to
the host app over a Unix socket named in the environment. The host owns real
`NSWindow`s and shows what the program draws. Wine's C half (`window.c`,
`opengl.c`, `keyboard.c`, …) stays as it is, and its event queue already
wakes through a file descriptor. The prefix selects it
(`HKCU\Software\Wine\Drivers`, `Graphics=`). With no host listening it behaves
as `winemac.drv`, so builds' installers and plain `wine` runs need nothing.

**Which programs' windows go to the host: globally or per program.** Wine
picks the graphics driver once, for the desktop (win32u's
`load_desktop_driver`; every process uses the desktop's), so `Graphics=` can't
differ by program. The choice is made inside the driver instead, per process,
from a Mac Driver option read as every one is: `HKCU\Software\Wine\Mac
Driver\HostWindows` for every program in the prefix (named or not, what a
program starts included), `AppDefaults\<exe>\Mac Driver\HostWindows` to
override it for one. A process with it off, or with no host listening, is
plain `winemac.drv`: its own windows and Dock icon. The host's socket is named
in the environment, which Wine passes to the programs it starts. So the
driver holds both Cocoa halves, the plain one and the host one, and picks per
process at start. A wrapp can send everything, only the game, or everything
but a launcher. (Wanted by the user, 2026-11-15.)

- **Pictures**: GDI surfaces in shared memory (as Basilisk's do) or IOSurface;
  OpenGL renders into an IOSurface-backed framebuffer, presented on each swap.
  Vulkan/Metal stays on the plain driver.
- **Input**: the host turns its `NSEvent`s into the driver's events; cursor
  shape, capture and clipping are the host's.
- **Stays in Wine's process**: clipboard, display modes, status items
  (system-wide).
- **The protocol** is written down in wine-mac-binaries, versioned, generic.

### Steps, with a stop after the probe

0. **The early probe (before phase 3).** The question everything hangs on:
   can a window's OpenGL be drawn into an IOSurface from inside the driver
   alone, with wined3d and win32u's shared OpenGL code unchanged? If it can,
   the driver is a file of its own in `macfixes`, off unless chosen. If it
   needs changes to code every program goes through that can't be left
   dormant, it gets a flavour of its own after all. On 11.x win32u already
   draws a window's OpenGL into its own framebuffer and blits it on present
   when EmulateModeset is on (`framebuffer_surface`), and the driver supplies
   the drawable (`p_surface_create`, `swap`, `flush`), so it looks possible
   there; 10.0's driver implements WGL itself and can remap framebuffer 0
   through `get_proc_address`, as it already redirects `glReadPixels`. The
   test: a patched driver that renders White Wolf into an IOSurface-backed
   framebuffer and writes each presented frame to a PNG, no host needed.
   ~2–3 days of wine-mac-binaries' time, on 11.21 then 10.0.
1. **The probe (go/no-go).** Show that IOSurface in another process, at full
   rate. If it can't be done, stop here: the (b) options deferred in phase 3
   come back instead. ~1 week.
2. **The protocol**, from `macdrv_cocoa.h`: one-way calls, the calls that
   need an answer (`get_cocoa_window_frame`, the queries), events, surfaces.
   Reviewed against Basilisk's host so one host component can serve both.
3. **Prototype**: SkiFree (GDI, one window) on 11.21 in a wrapp's window,
   mouse and keys working. ~2 weeks.
4. **OpenGL**: White Wolf (Direct3D, emulated mode), then a cnc-ddraw game.
5. **The rest of a program's windows**: owned and modal windows (a Windows save
   dialog), several Wine processes (an Explorer window), cursor and clipping,
   IME, drag and drop, resizing, fullscreen in a Space.
6. **The host in Second Chance**: one view type for Wine and Basilisk, the
   fullscreen policy (following the game, the player's choice, scaling and
   black bars), the menu bar and Dock, Quit and quit keys, puppet control from
   the shared picture.
7. **10.0 and 11.x.** A port per Wine version used; re-port at each move.
8. **Bundles move**, Nancy Drew last, each on its integration test.

Size: 2–4 months after the probe, then upkeep at each Wine version.

### What it retires (this repo)

| Goes | Why |
| --- | --- |
| `native_fullscreen.m` | the windows are the wrapp's |
| the rest of `emulated_mode_scaling.m`, `scaled_picture_window.m` | the host scales the picture |
| `display_below_notch.m` | the host reports its own geometry |
| `hidden_windows.m` (rest) | the host just doesn't show them |
| `virtual_pointer.m` | the host gives the pointer (*inferred*) |
| quit watch's first frame and quit request | the host sees both |
| the hooking half of `helper_common`, `key_names.m` | nothing's changed from outside; Swift's `KeySequence` posts keys |
| `cursor_lock.m`, `ddraw_mode_watch.m`, cnc-ddraw's `windowed=true` | if cnc-ddraw's own fullscreen mode works in the host (*inferred*, step 4 tests it) |
| `GameLauncher.bringGameForward` and the Dock hand-off | one app |

Stays: `screen_depth`'s per-program depth, `audio_levels.m` (sound still goes
through `winecoreaudio`), the nancy-drew comdlg32 proxy,
`KeepThreadHandles`, `WineDesktop`, ending sessions, clearing exception ports
(more important, as the host runs Sentry), stripping `DYLD_*`.

## Not in this plan

- **Delaying wineserver's handle reuse**, which may be why Allegro's race hits
  often under Wine. Untested idea; `KeepThreadHandles` stays.
- **The Sikarugir-only behaviours** in `macfixes` (wine-mac-binaries' own
  work).
- **Making the game's process present itself as the wrapp** (icon, menu,
  activation policy) as a stop-gap before phase 5. It could be added if phase
  5 slips; phase 3's activation policy is its first piece.

## Decisions taken in this plan (the user may change them)

1. **Opt-in changes go into `macfixes`**, since they can't break anyone's
   setup: the (b) options and the driver, each off unless asked for (the rule
   under Goal), one build per Wine version. `appembedded` is a flavour only
   for anything that can't be made opt-in, which step 0 of phase 5 will show
   (the user, 2026-11-15, in wine-mac-binaries' session).
2. **The (b) options the embedded driver makes unnecessary aren't built**
   unless the probe fails.
3. **A helper stands down by a per-engine `fixes` list** in `module.yaml`,
   kept by hand.
4. **The int 68h skip is an option, default off**, not always on.

## Decided with the user (2026-11-15)

1. **`macfixes` covers every 11.x version**: WineHQ 11.x plus the
   CrossOver/Sikarugir patches ported to it, plus our fixes.
2. **Upstream**: nothing submitted yet. Every candidate goes on the list in
   `upstream-candidates.md`, reviewed together at the end.
3. **Iji on Wine 11**: once `macfixes` 11.21 exists, find out why Wine 11.6
   and later crash Iji at start (the next section).

## Iji on Wine 11 (after `macfixes` 11.21 exists)

Wine 11.6 and later crash Iji at start, and 11.0 takes minutes to load it, so
it stays on 10.0 with `WINE.PATCH skip-synth-playout` (docs/wine.md). If it
ran on 11.21, it would get upstream's DirectMusic fix (11.2) and need neither
the binary patch nor wave C's backport.

1. Build Iji on `macfixes` 11.21 and see whether it still crashes (one of our
   fixes, or the Rosetta set, may change it).
2. If it does, bisect between 11.5 and 11.6 on plain builds (wine-mac-binaries
   builds each release) to the commit, then read the crash with `+seh` and
   the relevant channel.
3. The fix goes where its kind says: a Wine patch in `macfixes` (and on the
   upstream list), a Wrappfile setting, or a reason to keep Iji on 10.0.
4. If Iji moves to 11.x, `SkipSynthPlayout` goes with phase 4's rule, and C3
   is only needed while another 10.0 bundle uses DirectMusic.

## Order and rough size

| Phase | Who | Size | Can start |
| --- | --- | --- | --- |
| 0 fix-now | this repo | 2–3 days | now |
| 1 engine facts | this repo | 1–2 days | now |
| 2 (a) patches | wine-mac-binaries, then this repo | 2–3 weeks | now (wave A first) |
| 5 step 0, the early probe | wine-mac-binaries | 2–3 days | after wave A |
| 3 (b) options | both | ~1 week | after the early probe |
| 4 retire | this repo | as bundles move | after 2 and 3 |
| 5 driver | both | probe ~1 week, then 2–4 months | after 3 |
| Iji on Wine 11 | this repo (bisecting on wine-mac-binaries' builds) | 2–5 days | once `macfixes` 11.21 exists |
| Upstream review | the user | — | at the end |

## Decided with the user (2026-11-17)

1. **Every program aims for Wine 11.x.** The embedded driver is built for
   11.x only: no 10.0 probe and no 10.0 port (step 7 becomes 11.x alone).
   Iji, held on 10.0, is the first thing to move.
2. **Draft builds aren't a blocker.** Nothing is published until the builds
   settle; the module.yaml entries and test edits pointing at drafts stay
   uncommitted in the `wine-builds` worktree, and moving bundles onto our
   builds is committed with publishing. Work carries on meanwhile.
3. **Early probe on 11.22: yes** (2026-11-17), so the driver goes in
   `macfixes`, dormant. Under it White Wolf's title card waited for a click,
   probably for its window being active or visible; the driver must supply that.
