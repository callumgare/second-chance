# Engines: what runs what

Checked 2026-11-04. Second Chance has modules for **wine**, **dosbox** and
**scummvm** (`Modules/`); anything else is a new engine (SKILL.md, "Needs a
new engine").

## Contents

- [Why the order in SKILL.md](#why-the-order-in-skillmd)
- [Which engine, by platform](#which-engine-by-platform)
- [Win16 under otvdm](#win16-under-otvdm)
- [The modules we have](#the-modules-we-have)
- [Emulators for a new engine](#emulators-for-a-new-engine)
- [Wine's renderers and helpers (for when wine is the route)](#wines-renderers-and-helpers-for-when-wine-is-the-route)
- [Fixing an engine's fault](#fixing-an-engines-fault)

## Why the order in SKILL.md

1. **ScummVM** first: a reimplementation needs no Windows, no codecs, no
   display-mode tricks and no Rosetta, runs natively on Apple Silicon, and
   plays every platform's data. When it says it supports a game, it's the
   best route even if Wine would also work.
2. **DOSBox** for DOS: native, configurable from a file, starts a program
   from `[autoexec]`.
3. **Wine** for Win32: the most programs, at the most cost — Rosetta, a
   prefix, graphics helpers. Two risks to know about:
   - **Rosetta is going away**: Apple says macOS 27 is the last with full
     Rosetta 2; macOS 28 keeps "a subset … aimed at older unmaintained
     gaming titles". Every x86_64 Wine depends on it.
   - **Wine's own Win16 support doesn't run under Rosetta 2** (LDT; WineHQ
     bug 59042), so a 16-bit program or `SETUP.EXE` started as Wine starts
     it fails on Apple Silicon. otvdm does run them, inside Wine
     ([below](#win16-under-otvdm)).
4. Everything else is an emulator: more to set up and possibly slower, but native and future-proof.

## Which engine, by platform

| Platform | First choice | Then | Needs |
| --- | --- | --- | --- |
| Data ScummVM recognises (SCUMM, SCI, Director, Her's engine…) | ScummVM (module) | — | Nothing |
| DOS, DOS extenders | DOSBox (module) | DOSBox-X for odd hardware | Nothing |
| Win32 (Win9x/XP era) | Wine (module) | DOSBox-X/86Box running Windows 9x | A 98 licence for the fallback |
| Win16 (Windows 3.x) | A 32-bit build of the same program, under Wine; else the Win16 one under otvdm in Wine ([below](#win16-under-otvdm)) | DOSBox-X running Windows 3.1 (new engine) | Nothing; the fallback, a Windows 3.1 licence and install media |
| Flash projector | Ruffle (new engine), the SWF extracted | Wine | Nothing |
| Classic Mac 68k (System 6–7.6) | Basilisk II (the basilisk module) | Snow (compact Macs), QEMU q800, Mini vMac (System ≤ 7.5.5) | **An Apple ROM** and System software |
| Very early Mac (≤ System 6) | Advanced Mac Substitute / Executor 2000 (no ROM) | Mini vMac | AMS and Executor need nothing, but run few programs |
| Classic Mac PPC (Mac OS 7.5.2–9.0.4) | SheepShaver (new engine) | QEMU mac99 | **The "Mac OS ROM" file** and Mac OS |
| Mac OS 9.1–9.2.2, Mac OS X 10.0–10.5 PPC | QEMU `qemu-system-ppc -M mac99,via=pmu` | — | Mac OS install media; OpenBIOS is built in, no ROM |

A hybrid disc's Windows side under ScummVM or Wine beats its Mac side under
an emulator almost always: no ROM, no OS to install.

## Win16 under otvdm

[otvdm](https://github.com/otya128/winevdm) (winevdm) runs a Windows 3.x
program inside Wine by emulating the 16-bit CPU, so it never makes the LDT
call Rosetta 2 refuses. The Way Things Work (DK, 1995) runs this way, at
its title, pages, dialogs, sound and animations
([cookbook.md](cookbook.md#a-16-bit-windows-program-otvdm)). What it took:

- **Wine 11.23 macfixes build 6 or later.** Builds before 5 overrun Wine's
  memory areas with otvdm's DOS area, so every allocation after it fails,
  and draw palette entries that name a system colour by index
  (`PC_EXPLICIT`) as reds. Build 6 also keeps a pop-up's picture through a
  resize that asks for no redraw; before it, about 1 in 8 of TWTW's pop-ups
  were white ([troubleshooting.md](troubleshooting.md#wine)).
- **otvdm's 16-bit DLLs native** (`DllOverrides`, every `*.dll16`,
  `*.drv16`, `*.exe16` and `*.mod16` it ships), or Wine's builtin ones
  shadow them and `krnl386.exe16` fails to load (`c06d007e`).
- **Started as `otvdmw.exe`**, not `otvdm.exe`, which opens a console
  window; the program's path is its argument.
- **Its Windows folder is otvdm's own** (`C:\otvdm\WINDOWS`): a program's
  `.INI` goes there.
- **It runs the program in otvdm's folder**, so one that opens its files by
  name alone says it's missing them (SimAnt: "configuration file missing").
  Wine's `start /wait /d C:\<its folder> C:\otvdm\otvdmw.exe <program>`
  fixes it by hand; Second Chance has no launch option for it yet (SimAnt's
  port drafted `--wine.working-dir`, not landed: Bundles/maxis/simant/notes/).
- **A program can GP-fault in its sound path under otvdm** (SimAnt for
  Windows: "Interrupt 0D #GP (FFFF:0FA2)" seconds into play and on turning
  its MIDI music off; Continue carries on). Its DOS build in DOSBox was the
  better route.
- **A Windows 3.x setup may stamp the program** (SimAnt's writes eight bytes
  into SIMANTW.EXE at APPSETUP.INF's `[exe]` offset, and the unstamped exe
  says "Program not installed correctly"). Copying files by hand misses
  this: compare with an installed copy if one can be had.
- `--wine.graphics=unknown`: otvdm's `.exe` imports neither DirectDraw nor
  Direct3D.
- **A 256-colour program needs the `256COLOR` layer and `DIBPalette=1`.**
  otvdm reads a program's layers from `HKCU\Software\Microsoft\Windows
  NT\CurrentVersion\AppCompatFlags\Layers` (`krnl386/compat.c`): by its
  path, but for one on a CD drive by a value named `SIGN.MEDIA=<hash>
  <exe>`, the hash `rol1(h) ^ size` over the first nine non-empty files
  `FindFirstFile("D:\*")` returns, in Wine as on a real CD alphabetically.
  So leave no `.windows-label` on a drive whose program is keyed this way:
  the hidden file sorts first and changes the hash. Without the layer the
  program sees true colour; without `DIBPalette=1` it draws black. The
  Lost Mind of Dr. Brain (Sierra, 1995) runs this way, on otvdm PR #1636's
  palette shadow, which 0.9.0 lacks (its scenes stay black but for what
  animates). Search otvdm's own issues for the program first
  (`gh search issues --repo otya128/winevdm "<title>"`): they named this
  game, its fix and the PR in two calls.

What otvdm doesn't change is the program itself: a Win 3.x program that
stops its sound and animations when it loses focus did so on Windows 3.1 too
(`--wine.focus=keep`, [troubleshooting.md](troubleshooting.md#wine)), and
one that ignores clicks while it animates does here as well.

## The modules we have

| Module | Engine | Version (Modules/*/module.yaml) | Notes |
| --- | --- | --- | --- |
| wine | Our Wine 11.23 build 4, with Mac fixes (x86_64, wine-mac-builds) | `wine@11.23-macfixes.4` | 32-bit programs through WoW64 under Rosetta; cnc-ddraw; `EmulateModeset` on. Direct3D through wined3d over OpenGL 4.1 (DX ≤ 9 is fine; 10/11 limited) |
| dosbox | DOSBox | see module | `LAUNCH C:/…` on DOSBox's C:, `--dosbox.overlay` volumes |
| scummvm | ScummVM 2026.4.0 (2026.3.0 kept for pinning) | see module | Installed with every data file ScummVM has; once the game runs, keep only what it needs with `SCUMMVM.KEEP-DATA <file>…` (`nancy.dat`; a Mac or Director game may need `classicmacfonts.dat`, `macgui.dat`). To see inside a game, its debugger console, driven through `sc puppet` (`reference/troubleshooting.md#scummvm`) |

Run the module's engines by hand for experiments:
`~/Library/Caches/SecondChance/engines/<prepared hash>/MacOS/scummvm`
(the hash is `prepared:` in the module; `./sc engine fetch <module>` if
it's missing), always with `HOME=<scratch dir>` so it neither reads nor
writes the user's settings.

## Emulators for a new engine

| Emulator | Licence | Apple Silicon | Headless set-up | Status |
| --- | --- | --- | --- | --- |
| **Basilisk II** (kanjitalk755/macemu) | GPL-2.0 | Native arm64, no JIT (fast enough for 68k) | `--config <prefs file>` or a VM folder holding `prefs`; keys `rom`, `disk`, `cdrom`, `screen`, `extfs` (a host folder as a volume). A disk listed in prefs boots | Active; builds on E-Maculation's forum |
| **SheepShaver** (same repo) | GPL-2.0 | Native arm64 builds, no JIT (slower); x86_64 under Rosetta has JIT | `~/.sheepshaver_prefs` scheme, same keys | Active. Mac OS ≤ 9.0.4, no 3D |
| **Snow** (twvd/snow) | MIT | Universal | CLI/workspace options to check | v1.6.0 2026-11-01; accurate, newer |
| **QEMU** q800 / mac99 | GPL-2.0 | Native (TCG) | All command line; `brew install qemu` | mac99 needs no ROM |
| **Mini vMac** | GPL-2.0 | x86_64 (Rosetta) | Options compiled in; `disk1.dsk` beside it auto-mounts | Old |
| **DOSBox-X** | GPL-2.0 | Native | `.conf` + `[autoexec]`; can boot Windows 3.1/9x | 2026.10.01; cask disabled (Gatekeeper): use its release zip |
| **DOSBox Staging** | GPL-2.0+ | Native, dynrec | `-conf` file, `-c … -exit` | 0.83.0; the better DOS default if the dosbox module ever changes |
| **86Box** | GPL-2.0 | Universal | A machine folder with `86box.cfg`; ROM set separate | Faithful, heavy |
| **Ruffle** | MIT/Apache | Native | `ruffle <swf>` | AS1/2 good, AS3 partial |

## Wine's renderers and helpers (for when wine is the route)

- **cnc-ddraw** (DirectDraw 1–7): what the wine module uses for DirectDraw
  games (`DO wine.cnc-ddraw`; `docs/wine-in-process-helpers.md`).
- **wined3d** (built in): Direct3D 1–9 over OpenGL 4.1. The default.
- **DXVK-macOS** (Gcenx's fork, 1.10.3): Direct3D 10 and 11 at feature
  level 11_0 over MoltenVK, beside a 64-bit program with `DO wine.dxvk
  --into=<its folder>`, its launch `--wine.window-host=off` until the window
  host carries Vulkan surfaces (Key Fairy Demo, 2026-12;
  `docs/wine.md#direct3d-10-and-11`). wined3d alone stops at 9_3 on a Mac.
  DXVK's own releases can't make a device on MoltenVK.
- **DXMT** (0.80, MIT): Direct3D 10 and 11 through Metal, `DO wine.dxmt`
  (into the app, found through `WINEDLLPATH_DXMT`, never beside the exe),
  with `--wine.window-host=off`. Try it first: Key Fairy Demo ran on it with
  less GPU time and memory than on DXVK-macOS. **D3DMetal** can't be
  redistributed. D3D12 is out of reach for now: say so.
- **dgVoodoo2** needs D3D11 underneath: not a Mac route.
- **dxwrapper** (elishacloud/dxwrapper, `Dd7to9`): turns DirectDraw and
  Direct3D 1–7 into Direct3D 9, which wined3d handles well. A candidate for
  an early 3D game cnc-ddraw (2D only) can't help. **Untested here**
  (2026-12-06): try it on the first Direct3D 7 port, and record what happened
  here.
- **Glide** games need a Glide wrapper (nGlide/dgVoodoo): usually not a
  Mac route; look for a D3D or software renderer option in the game.

## Source ports

A game whose engine has been reimplemented or open-sourced often plays best
on that: natively on Apple Silicon, with no Wine in between. `identify.py`
names the engine family from the files. Second Chance has no module for any
of these yet, so each is a new engine ([new-engine.md](new-engine.md)), worth
proposing when it plays the game better than Wine would. Listed 2026-12-06
from what's widely known; check each project's releases for a current Mac
build before relying on it.

| Engine family | Games | Source ports |
| --- | --- | --- |
| Build | Duke Nukem 3D, Blood, Shadow Warrior, Redneck Rampage | Raze, EDuke32 (Duke), NBlood (Blood) |
| id Tech 1–3 | Doom, Heretic, Quake, Quake II, Quake III | GZDoom; QuakeSpasm, vkQuake; Yamagi Quake II; ioquake3 |
| Unreal Engine 1 | Unreal, Unreal Tournament, Deus Ex | OldUnreal's community patches (UT99 469, Unreal 227) |
| Westwood | Command & Conquer, Red Alert | OpenRA, Vanilla Conquer |
| Blizzard | Diablo | DevilutionX |
| Adventure Game Studio | AGS games | ScummVM's ags engine (a module we have) |

## Fixing an engine's fault

When a fault is the engine's (a Wine bug, a ScummVM engine's), choose the fix
in this order, the user's rule (2026-11-07), and say in "Decisions" why each
earlier one didn't do:

1. **A newer version of the engine that fixes it**, even one the module
   doesn't offer yet: read the engine's history for the code at fault (Wine's
   GitLab, ScummVM's GitHub) and find the first release with the fix. Adding
   that version to the module is the fix. Keeping engines current is wanted
   anyway, and later ports will need it. Prefer a stable release; when only a
   development release has it, say so in the report, and still prefer it to
   a patch of ours.
2. **A winetricks verb** (or the engine's own setting, a DLL override, a
   registry value) that does what's needed: less code of ours, and tried by
   everyone else who uses it. One that nearly does is built on: run it and
   adjust after it in the Wrappfile, or a function that runs it and more,
   rather than rewritten. Use the latest winetricks: the wine module's copy
   (`Packages/Modules/wine/Sources/WineExecutor/Resources/winetricks`) is
   updated as any module change is.
3. **Our own patch** (the wine module's `WINE.PATCH <name>`, one named patch
   among others rather than an instruction of its own,
   [docs/modules.md](../../../../docs/modules.md#the-wine-modules-patches)) only
   when neither of those is there or workable.

**Every patch a Wrappfile applies has a comment just above the line that
applies it** (the user's rule, 2026-11-07), saying what the patch does, why
this program needs it (the symptom, and the fault behind it), and what would
have to change for it to go: the engine release that fixes it, or the
winetricks verb or setting that would replace it, and what stops the program
using that today (Iji: Wine 11.2 fixes the synthesiser, but every Wine 11
from 11.6 crashes Iji at start). The same goes for a winetricks verb or a
registry setting that works round an engine's fault.

**Adding an engine version** is a change to what other programs get. Add it
beside the existing one (a module's `versions:`), so nothing moves until a
bundle asks for it, then try every shipped program that would take it,
running each one's integration test (`sc test integration <slug>`) in a test
account: all of them when the module's default moves to it. A program that
breaks on it, or that you know is touchy about its engine (a game that
needed a workaround tied to that engine's code, as Icy Tower's msvcrt patch
is, or one whose timing was tuned), is pinned to the version it has
(`FROM --module=wine@11.23-macfixes.4 …`), with a comment saying why, and listed in the
report. The rest move. The newer version's own regressions found that way go
in the log and the report.
