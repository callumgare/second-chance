# Running a Win16 program from its CD under otvdm

The Lost Mind of Dr. Brain (Sierra On-Line, 1995, made by Bright Star
Technology) is a 16-bit Windows 3.x program: `DRBRAIN3.EXE` is an NE
executable, and its scenes, songs and puzzles are resource-only NE DLLs
(`0GLOBAL.DLL`, `9MAZE.DLL`, `0SONG01.DLL` to `0SONG30.DLL`…) beside it on the
CD, with `24001.SND` for a sound. The same executable carries a Mac's error
texts, so Sierra's engine here is a shared Windows and Mac code base. ScummVM
doesn't know it (its Dr. Brain games are SCI; this one isn't), and nobody else
runs it on a Mac. Wine's own 16-bit support can't run under Rosetta 2 (WineHQ
bug 59042), so otvdm does, inside Wine
([docs/wine.md](../../../../docs/wine.md#win16-under-otvdm)).

## What its setup does, and why the build skips it

`SETUP.EXE` (itself 16-bit, driven by `sierra.inf`) copies one 8-byte file,
`INSTALLD.DB3`, to the chosen folder, writes `[Doctor Brain 3]` in
`SIERRA.INI` (`Directory=<dest>`, `CDRomDrive=<cd>\`, `HardDriveSearch=FALSE`)
and makes a program item running `<cd>\DRBRAIN3.EXE`. The game runs from the
CD. So the build does the same by hand: `INSTALLD.DB3` copied, `SIERRA.INI` in
otvdm's own `WINDOWS` folder (otvdm's issue 1207 says Sierra's setup is broken
under otvdm anyway), and the disc kept on `D:`.

The disc's top level has no folder but `HELPDIR/` (Multimedia Viewer 2 help,
Win16 too). `AUTOPLAY.EXE` is only the autorun launcher. There is no copy
protection. Its volume name is `DRBRAIN3IBM`. A copy of the disc made
elsewhere can differ in size from the one this was built and tested with, so
the bundle recognises it by its volume name and files, not a hash.

Hence `installed: []`: an installed folder holds `INSTALLD.DB3` and, later,
`SAVEGAME/`, nothing detection could take for the game, and a build couldn't
use one without the disc.

## Its 256-colour mode

The program refuses to start without a 256-colour display ("requires support
for 256 colors"; it also checks 640x480, a sound driver that plays
asynchronously and a sound card of 11 kHz or better). otvdm only emulates an
8-bit display for a program with the `256COLOR` compatibility layer, read from
`HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers`.
For a program on a CD drive otvdm doesn't key the layer by the program's path
but by `SIGN.MEDIA=<hash> <name>`, the hash folding together the sizes of the
first nine non-empty files in the drive's `FindFirstFile` order
(`rol1(h) ^ size`, `krnl386/compat.c`). For this disc it is
`SIGN.MEDIA=4F6B5000 DRBRAIN3.EXE`, set to `~ 256COLOR 640X480`.

Two ways of getting it wrong were met:

- Keying the layer by the path of a copy of the exe in `C:\SIERRA\DRBRAIN3`
  gets past the colour check, then the program faults (`les bx,es:[bx]` with
  ES=0): it no longer finds its DLLs beside it.
- A hidden `.windows-label` file (Wine's way of giving a drive its label,
  11 bytes) sorts first in the drive's listing and changes the hash, so the
  layer's name wouldn't match. The disc is kept with no label file.

## Its palette

The program animates its palette about thirteen times a second and calls
`AnimatePalette` without `SelectPalette`, so otvdm can't tell which windows
to repaint. With `DIBPalette=1` (otvdm.ini) the colours are right, but the
scenes draw black but for what animates; without it the first scene draws
black and the program faults (`cmp es:[bx],ax`), so it is needed. That is
otvdm's issue 1114, and WineHQ bug 48908 is the same on Wine's own Win16.

Pull request 1636 to otvdm (palette shadow: an 8-bit copy of the screen
recoloured by palette changes, screen reads from it, `WM_PALETTECHANGED`,
and an optional windowed mode) was written for this disc. otvdm's own CI
(AppVeyor) built it merged on master (`otvdm-master-2714.zip`), and the
Wrappfile fetches that build by its hash, from a copy in wine-mac-builds'
registry since 2027-01-01, as AppVeyor had deleted its own. It was read before it was run
(2026-12-09): `gdi` and `user` only, no file, registry, network or process
calls. With it the title, the intro and the lab draw in full and the puzzles
draw. A release of otvdm with the pull request merged would let the pinned
CI build go.

`WindowedFullscreen=1`, also the pull request's, turns the program's
borderless 640x480 popup into a titled window of that size with the
program's coordinates unchanged. The window host takes only titled windows
into a Space, so without it the game's window stayed beside the desktop; with
it the game fills a Space, scaled three times with bars, and clicks land
where aimed.

## Saves

One `.DB3` file for each player's name, in `SAVEGAME\` in the game's folder
(`C:\SIERRA\DRBRAIN3\SAVEGAME\<NAME>.DB3`, about 620 bytes), written on
leaving a puzzle or when a new name is entered. There is no Save item:
progress is saved under the player's name. A name already saved isn't
accepted for a new game, and Restore (in the book that follows the title,
and in the lab's Controls) lists the names.

A Wine program's saves can only be a volume under `C:/users/` (see
`RecordedLaunch.savesVolume`), and these are beside the game. So the build
makes `SAVEGAME` and the launch mounts the `saved games` store over it with
`files="*.DB3"`: a new player's file is moved into the store and linked back
when the game ends.

## Playing it (2026-12-09)

Played from the title through the intro to the lab, into the Neural Maze
(its play area stays black until a difficulty is clicked, then draws; moves
by clicking a stone), with sound (peak about -1 dBFS), a save and a restore
from the book, and the QUIT sign quits with exit 0. No Wine errors in the
log. The title's own letters cycle in colour, so its picture is never the
same twice, and OCR can't read "Click to Continue"; the copyright lines at
the bottom are what the test's needle reads. The first click on a page of
the book only activates it. The lab's button back from a puzzle sometimes
takes about ten seconds.

The lab's wave streams were seen climbing from 4 to 42 in a session, which
may be wave handles the program leaks; nobody has played a long session.

## Not done

The other puzzles (Music Region, File Sorting, Motor Programming, Train of
Thought, Pentode, Synaptic Cleft, Word Surge, 3-D Construction, Dreamland)
and the ending were not played, so otvdm's limits (the pull request says it
mirrors `StretchBlt`/`BitBlt` from 8-bit bitmaps and `FillRgn`, not `TextOut`,
`PatBlt`, lines or `StretchDIBits`) may show in one of them.
