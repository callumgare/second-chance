# I SPY Spooky Mansion under Wine

I SPY Spooky Mansion (Scholastic and Black Hammer Productions, 1999) is a
Macromedia Director 6.0.2 projector (`_Spooky.exe`) with its Xtras, running
the movies on the CD (`Data/ISPYMAIN2.DXR` and its casts, Smacker videos in
`Data/SMACKS/`, sounds in `Data/AIFFS/`). The disc is a hybrid: ISO 9660 and
Joliet (volume `ISPY_SPOOKY`, the Windows side) and an HFS volume for classic
Mac OS (not used). It is the same Black Hammer code base as
[I SPY Treasure Hunt](../../i-spy-treasure-hunt/notes/director-projector-under-wine.md),
two Director versions older.

## What the build does, and why

- **Setup is a 16-bit Wise installer**, which Wine's own Win16 support can't
  run under Rosetta, so it runs under otvdm (its CI build, as Dr. Brain's).
  `SETUP.EXE /s` installs silently into
  `C:/Program Files (x86)/Scholastic/I SPY Spooky Mansion/`: the projector,
  `RunSpooky.exe` (the AutoRun launcher), `_Spooky.ini`, `Lingo.ini`, the
  Xtras (`XTRAS/`), an empty `Make Your Own` and `UNWISE.EXE`, two fonts into
  `C:/windows/Fonts`, and `spookydisplay.ini` into otvdm's Windows folder. It
  says "Could not Self-Register Budapi32.dll", which the game doesn't need.
- **otvdm's DLL overrides are for otvdm alone.** otvdm needs its own 16-bit
  `krnl386.exe16`, `user.exe16` and the rest loaded as native; set for every
  program, `krnl386.exe16=native` broke the 32-bit projector's kernel32
  forwards and it crashed. `otvdm/dll-overrides.reg` sets them under
  `AppDefaults\otvdmw.exe\DllOverrides`.
- **Setup needs a current drive**: run straight from `RUN`, it stops at once
  with `GetTempFileName16 could not get current drive`, so it runs through
  `cmd /c "cd /d <disc> && otvdmw.exe SETUP.EXE /s"`.
- **The projector finds the movies through a registry value.** Setup records
  the folder it was run from as `CDLet` under
  `HKLM\Software\Scholastic Inc\I SPY Spooky Mansion`. The build keeps the
  disc in the app (`WINE.KEEP-DISCS`) and runs Setup from that copy, so the
  game never asks for its disc.
- **DirectDraw is off for the projector.** The Smacker Xtra
  (`smackx32.x32`) opens DirectDraw for its videos and, with the emulated
  8-bit mode, writes through a bad pointer at `smackx32.x32+0x41b8` as its
  window shows its first frame (4 runs in 4). With `ddraw` disabled for
  `_Spooky.exe` it draws its videos through GDI: 7 runs, no crash, the BHP
  logo playing in its own colours. Before that the crash looked
  intermittent, as some launches got past the first video's frame.
- **640x480 at 256 colours.** The game's screen check (the DisplayRes Xtra)
  asks to change any other depth, and a 640x480x32 mode leaves it waiting on
  a black screen. `--wine.display-mode=640x480x8` sets the mode, which Wine
  emulates and scales up, and `ColorDepth` 8 under the projector's
  `AppDefaults` key (`Mac Driver`) tells it the screen is a palette device.
- **Colours need Wine 11.23-macfixes.7.** Director 6 installs a movie's
  palettes only when the screen's `GetDeviceCaps` has `RC_PALETTE`. Wine
  11.23-macfixes.6 says 8 bits a pixel but no `RC_PALETTE` (and
  `SIZEPALETTE` 0), so Director never installs the score's palettes, fills
  its one palette with its default system palette at start and draws every
  8-bit bitmap through that (`SetDIBitsToDevice`, `DIB_PAL_COLORS`): pink,
  yellow and green noise on every screen. Build 7 makes a `ColorDepth` 8
  screen a palette device (`RC_PALETTE`, `SIZEPALETTE` 256, `NUMRESERVED`
  20) and every screen shows as it should
  ([docs/wine.md](../../../../docs/wine.md#an-8-bit-screen-with-no-palette)). The art and palettes were checked separately: decoded
  from `ISPYMAIN2.DXR`, the Pick the Player background is parchment on dark
  wood with its own palette (cast member 65) and exactly the noise with the
  system palette.
- **Things that didn't help on 11.23-macfixes.6**, before build 7: no `ColorDepth` (the
  640x480x8 mode alone already says 8 bits), `ColorDepth` 24 (a colour-depth
  question, then the same), `_Spooky.ini`'s `[Graphics] FixedBitDepth=8` and
  `[Palette] Animation=1`, and `the paletteMapping` or `puppetPalette` from
  `Lingo.ini` (set at `startup`, before a movie is open, it crashes the
  projector; an `actorList` object's `stepFrame` was never called).

## Saves

- `getPrefsPath` in `ISPYMAIN2.DXR`'s movie script: one file a player's name
  (no extension) in `Saved Games` beside the projector, written by
  `savegame`, which `GoExit` (Esc, Ctrl+Q, or the Stop sign) calls. Wine's
  own quit ends the game without saving the player, so the launch's quit
  keys press Esc. The game makes the folder at its first save; the build
  makes it so the launch's `files="*"` store mount has something to link.
- A player's own riddles (Make Your Own) go in `Make Your Own/<name>/`
  beside the projector, copied from the disc's `MYOSAMPLES` when the player
  is first saved. They stay in the app: a `files=` mount takes no
  subfolders, and a whole-folder mount outside Documents isn't carried out
  at launch yet.
- Esc does nothing during a new player's intro, outside the mansion (keys
  aren't read there): the quit keys press it a second time four seconds
  later. Inside the mansion it quits in about two seconds.
- Checked: a new player quit with Esc, and on build 7 with the app's Quit
  (AppleScript's, as the Dock's), the app relaunched, the player listed at
  Pick the Player and resumed in the mansion.
- Not settled: the app's Quit by Cmd+Q, sent by Screen Slots' keyboard in a
  background login, pressed the quit keys and the game didn't quit (three
  tries, with other keys first too); the same Quit through AppleScript, as
  the Dock's is, quit it in two and a half seconds with the player saved.
  Whether a person's Cmd+Q does the same wasn't tried.

## Playing it (for tests and by hand)

Pick the Player: click the line, type a name and Return for a new player
(typing before the click goes nowhere); click a listed name and the spider
for an old one. A new player's intro is the mansion's gates, then its front
("Enter if you dare"), whose door a click opens, after a few seconds of
narration, into the hall: the Secret Message frame, an umbrella stand, a
door, the Stop sign at the top left, help at the top right and the turn
arrow at the bottom right. A window point (x, y) on a 2560x1440 display is
game pixel ((x - 320) / 3, y / 3).

## ScummVM

ScummVM's director engine detects the game (`director:ispyspooky`, marked
unstable) from `_Spooky.exe` and its Xtras, which come out of Setup's Wise
payload as raw deflate streams; the Xtras must be renamed to ScummVM's names
(`DispRes`, `RegRead`, `Mui Dialog`, `Smackx32`, `budapi`, `Audio`), and
`enable_unsupported_game_warning=false` keeps it from stopping at its
warning. It was not chosen:

- It reads a D6 score's cleared palette channel (`castLib 0, member -1`)
  as a switch to the Mac system palette, so every screen is drawn through
  it; `true_color=true` in `[scummvm]` works around it.
- FileXtra's `FileExists` is a stub that always says a file exists, so
  every new name is taken for an old player: an "Error:OK" alert, then the
  new-player intro is skipped.
- Return at Pick the Player crashes it (`lingo-code.cpp` stack assertion):
  `sendSprite` runs a handler that ends with `go`, and ScummVM pops a value
  from the stack the `go` emptied.

Both are ScummVM bugs, with reports drafted in the port's notes.

## Not known

- Riddle rooms, puzzles, Make Your Own and a finished game were not reached.
- The Smacker videos' frames past the BHP logo, with the palette fix, were
  not looked at closely.
