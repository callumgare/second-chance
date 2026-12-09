# A Director projector from a hybrid disc, under Wine

I SPY Treasure Hunt (Scholastic and Black Hammer Productions, 2001) is a
Macromedia Director 7 projector (`ISPY_Treasure.exe`, Director Player 7.0.2)
with its Xtras, running a movie, `DATA/ISPYMAIN6.dxr`, and cast files
(`DATA/casts/`) that stay on the CD. The disc is a hybrid: ISO 9660 and
Joliet (volume `TREASURE_HUNT`, the Windows side) and an Apple partition map
with an HFS volume for classic Mac OS (a PowerPC projector, not used here).
ScummVM's director engine detects other I SPY games (I Spy, School Days,
Spooky Mansion, Mystery) but not this one: its tracker's request was closed as
Director 7 being too far off. Under Wine it plays. The same Black Hammer
code base runs the series' other Windows games, so what follows is
expected to hold for I SPY Spooky Mansion and its kin, but only this game has
been run.

## What the build does, and why

- **Setup is a Wise installer; `Setup.EXE /s` installs it silently** in about
  two seconds, into `C:/Program Files (x86)/Scholastic/I SPY Treasure Hunt/`:
  the projector, `Run_Treasure.exe`, its Xtras (`XTRAS/`), `AniRez.ini`,
  `Thsound.ini`, `INSTALL.LOG` and `UNWISE.EXE`.
- **The projector finds the movies through a registry value.** Setup records
  the folder it was run from as `CDLet` under
  `HKLM\Software\Scholastic Inc\ISPY_Treasure`, and the projector reads its
  movie and casts from there. The build keeps the disc in the app
  (`WINE.KEEP-DISCS`) and runs Setup from that copy, so `CDLet` already names a
  folder that holds the disc's files and the game never asks for its disc.
- **16-bit colour and 640x480.** The game refuses to run on any other depth,
  and its Start menu shortcut, `Run_Treasure.exe`, is AniRez (Aniware's
  screen-mode switcher), which switches the display and starts the projector.
  Under Wine the launch skips AniRez: a `ColorDepth` of 16 under the
  projector's own `AppDefaults` key (`Mac Driver`) tells it the display is
  16-bit, and `--wine.display-mode=640x480x16` sets the mode, which Wine
  emulates and scales up. Run that way it shows its Pick a Player screen with
  no complaint about colours. It draws with GDI (`--wine.graphics=unknown`).
- **Sound.** `Thsound.ini`'s `[soundMix]` value is 0 after Setup, which the
  disc's `Sound_Fix` sets to 1 for a PC that has trouble; it plays under Wine
  as it is (measured inside the game, sound in every window).

## Saves

- One file a player's name (25 KB, binary, the name inside) in `SAVED GAMES`
  beside the projector, **written only when the game itself quits**: Esc, or
  the town centre's Stop sign, whose confirmation is followed by about 75
  seconds of credits. The folder is made at the first start and stays empty
  while playing. The app's own Quit, which is Wine's, ends the game in 30 ms
  **without saving the player**, so the launch's quit keys press Esc instead.
- Esc does nothing during a new player's train ride at the start (the intro
  doesn't read keys): the launch presses it a second time four seconds later.
  At Pick a Player, Esc quits at once.
- The build makes the folder (`cmd /c mkdir`) so the launch's store mount, a
  `files="*"` mount of its contents, has something to link. A whole-folder
  store mount outside Documents isn't carried out at launch yet
  (`RecordedLaunch.savesVolume` takes only a mount under `C:/users/`, and
  `WineRuntime.connectSaves` links Documents alone), which is why this isn't
  a plain folder mount.

## Installed copies

An installed folder holds the projector and its Xtras but not the movies, so
it can't be built from. The bundle's `installed` sign is `ISPY_Treasure.exe`,
which the disc has nowhere at its top level.

## Playing it (for tests and by hand)

Pick a Player: type a name and Return for a new player (a click on a listed
name and the GO seal for an old one). A new player's first scene is the train
station; its doors lead to the town centre, whose four views the arrows at the
sides turn between, and whose shops hold the riddles (twenty a hunt, three
hunts). Clicking the right object turns its word in the riddle blue. A window
point (x, y) in a 2560x1440 display shows game pixel ((x - 320) / 3, y / 3).

## Not known

- A finished hunt, the treasure map and the mini-puzzles were not reached.
- ScummVM's fallback detection on the installed folder was not tried.
