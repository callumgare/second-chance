# Wrappfile shapes

Each shape is written in the syntax `.local/plans/builders-into-modules.md`
plans (`FROM --module=`, `APP`, `RUN` with `bind` mounts, `allow-paths`).
**`docs/wrappfile.md` is the authority**: when it says otherwise, it's right
and this file is out of date — fix this file. The shipped bundles named
with each shape are the working examples; read them first.

## Contents

- [A bare Windows program, or a zip of one (`freeware/skifree`)](#a-bare-windows-program-or-a-zip-of-one-freewareskifree)
- [A Windows installer (any `Bundles/nancy-drew/*` disc edition)](#a-windows-installer-any-bundlesnancy-drew-disc-edition)
- [A 16-bit Windows program (otvdm)](#a-16-bit-windows-program-otvdm)
- [A disc the program reads at run time](#a-disc-the-program-reads-at-run-time)
- [DOS (`freeware/tyrian-2000`)](#dos-freewaretyrian-2000)
- [ScummVM (`freeware/lure-of-the-temptress`)](#scummvm-freewarelure-of-the-temptress)
- [A classic 68k Mac program (`ingenious-consortium/ingenious`)](#a-classic-68k-mac-program-ingenious-consortiumingenious)
- [Settings files and the registry](#settings-files-and-the-registry)
- [Things a program writes: volumes](#things-a-program-writes-volumes)
- [Building a draft](#building-a-draft)
- [A stuck route's stage](#a-stuck-routes-stage)

Throughout: `INPUT`s come first, then `CONST`s; a path the program is
launched from is a `CONST`; every edition's target reaches one `LAUNCH`.

## A bare Windows program, or a zip of one (`freeware/skifree`)

```dockerfile
INPUT game
CONST install-dir = "C:/LaserTank"

FROM --module=wine@11.23-macfixes.4 prefix AS download
APP --id=${input.app-id}            # Second Chance gives it; leave out for a plain experiment
COPY --from=${input.game} . ${const.install-dir}/
LAUNCH --wine.graphics=unknown "${const.install-dir}/LaserTank.exe"
```

`--wine.graphics`: `direct-draw` (imports `ddraw.dll`; add `DO
wine.cnc-ddraw`), `direct-3d` (`d3d8`/`d3d9`), `unknown` (GDI, neither).
`identify.py` reads it from the imports; a packed exe needs `upx -d` on a
copy first.

## A Windows installer (any `Bundles/nancy-drew/*` disc edition)

Silent with an answer file or switches, through the installer module:

```dockerfile
FROM --module=wine@11.23-macfixes.4 prefix AS download
USE installer
INSTALLER.RUN --from=${input.installer} --into=${const.install-dir} \
    --creates=${const.install-dir}/Game.exe  <installer>.exe /S
```

Or as a plain `RUN` with the installer bound in, for one that takes a
silent switch and needs nothing of the installer module's (stall watch,
answer files, AutoIt):

```dockerfile
RUN --mount=type=bind,source=${input.installer},target=C:/setup \
    C:/setup/LT4_Setup.exe /S
```

What a shipped bundle does (`freeware/icy-tower`, an Inno Setup download
edition, `unpack: "none"`): copy the installer in, run it into a folder of
your choosing, remove it. `/DIR=` takes a Windows path without spaces
unquoted; the installer module's `INSTALLER.RUN` installs to the
installer's default folder instead and links `--creates` to it.

```dockerfile
COPY --from=${input.game} . C:/setup/
RUN "C:/setup/icytower13_install.exe" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /NOICONS /DIR=C:\IcyTower
REMOVE C:/setup
```

Silent switches by family: Inno `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART
/SP- /DIR="C:\…"`; NSIS `/S /D=C:\…` (`/D` last, unquoted); InstallShield
5+ `-s` with a recorded `setup.iss` (`-r` records one; `-f1<path>` names it);
MSI `msiexec /i x.msi /qn TARGETDIR=…`; Wise `/s`. An installer with no
silent mode is clicked through with `--automation=<AutoIt script>`
(`docs/wrappfile.md`, the installer module).

## A 16-bit Windows program (otvdm)

A Win 3.x program, run by otvdm inside Wine
([engines.md](engines.md#win16-under-otvdm)), as The Way Things Work is.
Fetch otvdm from its makers' release, pinned by hash, and make its 16-bit
DLLs native (the list below is otvdm 0.9.0's, all 45; `ls dll/` in the
release for another version's):

```dockerfile
FROM --module=wine@11.23-macfixes.6 prefix AS disc
WINE.KEEP-DISCS ${input.disc-1} --into=C:/the-cd
COPY --from=${input.disc-1} PROGRAM C:/PROGRAM/
DO otvdm
COPY otvdm/PROGRAM.INI C:/otvdm/WINDOWS/PROGRAM.INI
LAUNCH --wine.graphics=unknown C:/otvdm/otvdmw.exe "C:\PROGRAM\PROGRAM.EXE"

FUNCTION otvdm
  RUN --mount=type=fetch,url=https://github.com/otya128/winevdm/releases/download/v0.9.0/otvdm-v0.9.0.zip,sha256=842b11aed5fa81f3e1d4272e0ee7d37f1a5a8f936de825309dda672835e16fd4,target=/otvdm.zip \
      d=SharedSupport/prefix/drive_c/otvdm; mkdir -p "$$d" && unzip -q otvdm.zip -d "$$TMPDIR/o" && \
      cp -R "$$TMPDIR/o/otvdm-v0.9.0/." "$$d/"
  WINE.REGISTRY --set "HKEY_CURRENT_USER\Software\Wine\DllOverrides:krnl386.exe16" native
  # … one line for each of otvdm's *.dll16, *.drv16, *.exe16 and *.mod16
END
```

Its setup's work done by hand (files copied, its `.INI` written into
otvdm's `WINDOWS` folder) is usually simpler than running a 16-bit setup
under otvdm. When the 16-bit program is only a setup that installs a 32-bit
one, give otvdm its overrides under
`HKEY_CURRENT_USER\Software\Wine\AppDefaults\otvdmw.exe\DllOverrides`
instead (a `.reg` imported with `regedit /s`, as I SPY Spooky Mansion's
bundle does): set for every program, `krnl386.exe16=native` breaks a 32-bit
program's kernel32. Run the setup through `cmd /c "cd /d <its folder> &&
C:\otvdm\otvdmw.exe SETUP.EXE /s"`: from a bare `RUN` it has no current
drive and stops at once (`GetTempFileName16 could not get current drive`). A program made for one screen size wants `--wine.window=fullscreen
--wine.resize=scale`.

## A disc the program reads at run time

```dockerfile
INPUT disc-1
FROM --module=wine@11.23-macfixes.4 prefix AS disc
WINE.KEEP-DISCS ${input.disc-1} --into=C:/discs     # copied in, given D:, kept at launch
```

or `WINE.MOUNT <folder> D: --cdrom` for a folder already in the prefix. A
program that checks the volume label needs the disc kept as a CD-ROM drive
with its label.

## DOS (`freeware/tyrian-2000`)

```dockerfile
FROM scratch AS download
USE dosbox
COPY --from=${input.game} <folder in the zip> C:/GAME/
LAUNCH --mount=type=store,source=dosbox-saves,target=C:/,dosbox.overlay
LAUNCH C:/GAME/GAME.EXE
```

A game that asks questions at every start, or needs a step before it runs,
starts from a batch file of the bundle's (`psygnosis/lemmings`'s
`assets/START.BAT`, copied in and `LAUNCH`ed): DOSBox Staging's `AUTOTYPE -w 1
-p 0.5 1 2 enter` types the answers ahead of the exe, and it must end with
`exit`, as a batch file run by DOSBox's `-c` never returns to the wrapp's
later commands, so DOSBox would stay at its prompt when the game quits.

## ScummVM (`freeware/lure-of-the-temptress`)

```dockerfile
FROM scratch AS download
USE scummvm
COPY --from=${input.game} <data folder> /SharedSupport/game/
VOLUME scummvm-saves scummvm:saves/
VOLUME scummvm-settings scummvm:settings/
LAUNCH /SharedSupport/game/ <scummvm game id, e.g. lure or director:ingenious>
```

The game id is what `scummvm --detect` prints (without the engine prefix
where the shipped bundles leave it out: compare `lure`). A disc edition's
data comes from `${input.disc-1}` the same way: `ingenious-consortium/ingenious`
copies a hybrid disc's whole ISO side and launches `director:ingenious`, and
needs no Wine stage at all (`FROM scratch`), since nothing is installed. Copy only what ScummVM
needs, not installers and other platforms' executables, unless its
detection needs them (it often keys on the projector or main exe).

## A classic 68k Mac program (`ingenious-consortium/ingenious`)

The program runs on an emulated Mac booting System 7.5.3: `FROM scratch`,
`USE basilisk`, the disc as the Mac's CD, and the program named by its path on
the Mac. What only the Mac can do at build time (an Apple Installer, a Finder
alias) is a key script the in-process helper runs inside Basilisk II, which
waits on text read off the screen rather than fixed sleeps; the result is a
layer, done once per Mac. The Mac's startup disk is the person's own, a store,
so what the program saves in its Preferences stays.

```dockerfile
STORE basilisk-disk
FROM scratch AS disc
USE basilisk
BASILISK.CDROM ${input.disc-1}
BASILISK.RUN --automation=bundle:mac/setup.keys     # manifest: allow-paths: ["mac/"]
BASILISK.STARTUP "basilisk:System7_5_3:Desktop Folder:Ingenious alias"
LAUNCH --mount=type=store,source=basilisk-disk,target=basilisk:disk/
LAUNCH --basilisk.screen=640x480x8 --basilisk.shut-down=with-program --basilisk.mac=hidden "basilisk:Ingenious CD:Ingenious"
```

- Write the script from a session by hand first (`sc puppet start`, then `do
  … key`/`type`/`click` and `text`): the Finder takes type-to-select, Cmd-Down
  (open), Cmd-O, Cmd-M (make alias) and Cmd-Option-W (close every window, so
  typing goes to the desktop); a dialog with no default button needs a click
  at a fixed point (the screen is a fixed 640x480).
- Wait with `wait-for <seconds> <text>`, and for a restart with
  `wait-restart`: Basilisk II keeps its window, and the screens between pass
  too quickly to catch.
- `--basilisk.shut-down=with-program` closes the app when the player quits
  the program, rather than leaving them at the Finder: the helper reads which
  applications are open (the Process Manager's Application menu) from the
  Mac's memory (no pictures, so it costs the game nothing), and shuts down
  once only the Finder is, never while the program is open behind it. Leave
  it off for a program meant to be left for the Finder.
- `--basilisk.mac=hidden` keeps the Mac's own screens from the player: the
  window is black through the boot and the Finder until the program has drawn
  itself, and black again from its quit (or the app's) until the app closes.
  Read from the Mac's memory and its frame buffer, so it costs the program
  nothing. Use it with `shut-down=with-program`, for a program that opens at
  startup and is all the player should see; leave it off for one meant to be
  used beside the Finder. If no program opens within 30 s of the Finder, the
  cover gives up and the Mac shows.
- System 7.5.3's disk has no AppleScript (no extension, no Script Editor) and
  only HyperCard 2.4, which can't shut the Mac down by itself: anything to do
  while the program runs is the helper's, outside the Mac, not a script in it.
- Its test: a text needle on the program's first screen, tagged `running`,
  the `basilisk/starts-and-quits` scenario, and `tests: { window: windowed }`.

## Settings files and the registry

```dockerfile
EDIT C:/GAME/GAME.INI --ini=Video.Windowed=1             # fails if missing; --create to make it
WINE.REGISTRY --set "HKEY_CURRENT_USER\Software\Maker\Game:Path" "C:\GAME"
WINE.WINETRICKS win98                                     # Windows version, then any verbs
```

## Things a program writes: volumes

Find where it writes (play, save, quit, then compare the prefix or its
folder with the built app's), and make each place a volume in the manifest
and a `VOLUME` here. A game that saves beside its exe in `C:/GAME` can't
have a volume on the whole folder (its program would be "the person's
files"): look for a setting that moves saves, or a subfolder it saves into.

## Building a draft

`wrapp-builder build Wrappfile --target=<stage> --input game=<path>
--allow-path='*' --out=<scratch>/<name>.app --events=json` builds a Wrappfile
that uses only the core's instructions; `--allow-path='*'` is for experiments
only, so assets can be added without changing the build's arguments (the
bundle later names its folders in `allow-paths`).

**`wrapp-builder build` refuses any module's instruction** (it has no
executors yet, 2026-11), so a program is built with `./sc wrapp build
--bundle .local/porting/<program>/bundle` (and `--from`, `--disk` as the
edition needs), keeping the draft in the workspace until it works: no
`sc generate`, nothing in `Bundles/`
(`docs/program-bundles.md#extra-bundles`). `wrapp run`, `test
integration` and `bundle check` take `--bundle` the same way. A bundle in `Bundles/` is different: don't pass `--skip-app-build`
after changing one, as Second Chance carries its own copy of `Bundles/`
and the build silently uses the old Wrappfile (Icy Tower, 2026-11).

## A stuck route's stage

When another route wins,
the one that got part of the way stays, as a stage of its own that no
edition's `build.target` names, so nobody can build it, but it's committed
with the bundle and is where a later attempt starts. Above it, a comment
says it isn't a working route and why, one line for each blocker with what
was found and any workaround that got past it. Comment out what it would
keep in a person's files (its `STORE`s and their `LAUNCH --mount`s) until it
works, and say in the manifest's `notes` that it's there. Ingenious's
`scummvm` stage (the Windows side under ScummVM) is the model.
