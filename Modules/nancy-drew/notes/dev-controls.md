# Nancy Drew games: hidden developer controls

Researched 2026-11-17. The question was whether the pre-Unity Nancy Drew games
have hidden developer controls that would help automate testing, above all
jumping to a location or story point and moving around the game without
clicking through it.

**Short answer:** yes. Her Interactive left its developer tools in the
shipped games:

- a key chord that turns on developer keys;
- a "Cheat Sheet" that sets the scene, flags and inventory;
- a "cheat save" the game can start from when a key chord is held at the logo;
- a saved game passed on the command line;
- a debug log.

ScummVM gives the games it runs a console and command-line options that cover
the same ground.

**Nothing here has been run yet.** The White Wolf findings come from taking
its program apart. The rest come from strings in the programs, fan sources and
ScummVM's source. [What to check next](#what-to-check-next) lists the
experiments that would confirm it.

## Contents

1. [Sources and confidence](#sources-and-confidence)
2. [White Wolf: the developer key handler](#white-wolf-the-developer-key-handler)
3. [White Wolf: starting at a prepared point](#white-wolf-starting-at-a-prepared-point)
4. [White Wolf: Test Mode](#white-wolf-test-mode)
5. [The ini settings](#the-ini-settings)
6. [The other engine generations](#the-other-engine-generations)
7. [What fans and other sources report](#what-fans-and-other-sources-report)
8. [ScummVM games](#scummvm-games)
9. [What this could mean for testing](#what-this-could-mean-for-testing)
10. [What to check next](#what-to-check-next)
11. [How the analysis was done](#how-the-analysis-was-done)

## Sources and confidence

| Source | What it covers | Confidence |
| --- | --- | --- |
| Disassembly of White Wolf's `Game.exe` (the build in `built-apps/`) | Key handler, logo-screen chords, command-line save, Test Mode, Cheat Sheet dialog | High for what the code does. It hasn't been run, so whether it works under Wine is unknown |
| Strings in Ghost Dogs' `Game.exe`, Waverly's `Waverly.exe` and Alibi's `Alibi.exe` | Which of those features each generation has | Medium: a string being present doesn't show how a feature is reached |
| Fan guides, Reddit, the fan "Iceberg" doc, TCRF snippets | Ctrl+Shift+Tab+C cheat menu in several games | Medium-high for the chord. Several independent sources agree; there is no official documentation |
| ScummVM `engines/nancy/` (master as of 2026-11-17, and commit `6a07442d53` from 2021) | Console commands, command-line options, save format, and its earlier copy of the original cheat dialog | High for ScummVM itself. Medium as evidence of what the originals do |

## White Wolf: the developer key handler

All of White Wolf's developer keys go through one key handler, at
`0x4c2e17`–`0x4c2fe5` in its `Game.exe`. Every key except Ctrl+Shift+Tab is
gated on a **"developer keys on" byte**: offset `+4` of the input object
pointed to by `0x5ba265`. Most keys also need the main loop to be in state 4,
which is normal play. The main loop's state is in `0x530360`; state 5 is
cheat mode.

### Turning developer keys on

- **Ctrl+Shift+Tab** flips the developer-keys byte (`0x4c2f70`). The handler
  checks with `GetKeyState` that both Ctrl and Shift are down when Tab arrives.
- It plays sound 0x17 when it turns the keys on and 0x14 when it turns them
  off, so a toggle can be heard.
- It is a toggle: pressing the chord again turns developer keys off.

### Keys that work once developer keys are on

These are virtual-key codes; "during play" means main-loop state 4.

| Key | What it does | Notes |
| --- | --- | --- |
| **C** | Opens the **Cheat Sheet** during play | Sets flag `+0x21`; the main loop then switches to state 5. The dialog is created at `0x4cdeb6` |
| **F8** | Developer **quick save** during play | Saves under the name `#$HiNanDrewQuickSave&#` (`0x4c2ace`) |
| **F7** | Sets flag `+0x26` | Very likely the matching quick load ("Failed to load quick save game" is a string). Not traced |
| **D** | During play, toggles a readout through `0x4c5c66` / `0x4c5c76` | Possibly the diagnostics readout. Not traced |
| **F** | During play, toggles `+0x22` and calls `0x4c5c76` | Not traced |
| **T** | During play, steps a counter (`0x5ba2b1`) from 0 to 19, then wraps | Not traced |
| **P** or **F1** | Sets `+0x1c` | Probably pause. Not traced |
| **F2** | Toggles `0x5ba240` | Not traced |
| **F10** | Calls `0x4c4c15` | Not traced |
| **F6** | Toggles `0x5bc064` through `0x4c5851` | Not traced |
| **F5** | Calls `0x47f6d1` | Not traced |
| **M** | Toggles `+0x24` | Not gated on developer keys, so probably an ordinary game key |

### The Cheat Sheet

The Cheat Sheet is an MFC property sheet titled "Nancy Drew Mystery : Cheat
Sheet" (class `CCheatEvents`, pages `CGenPropPage`, and so on). Its labels, read
from the program's UTF-16 strings, are:

- **Scene data:** **Scene Number**, **Frame Number**, Background Top (Y),
  **Restart the Scene**.
- **Player data:** Player Difficulty Level, Player Time (hours and minutes),
  Nancy or Frank.
- **Trigger data:** timers with Pause, Stop Timer Trigger, Continue Timer
  Trigger and Triggered.
- **Inventory:** Inventory, Inventory Cursor, Select All, Select None.
- **Events:** Generic Flags, with Search, Clear Search and Show Events
  (All, Timer or Generic; True or False).
- **Puzzles:** Slider Puzzle, Player Has Tried Puzzle, Puzzle Tile Values.
- **File buttons:** **Load Cheat File**, **Save Cheat Settings**, and Reload
  Current Settings.

Setting Scene Number and pressing **Restart the Scene** is a scene jump.
Setting flags and inventory sets up the story state the jump needs.

The dialog code is at `0x4ce02c`, and dispatches on `0x530370`:

| `0x530370` | Calls | What it does |
| --- | --- | --- |
| 0 | `0x4cdb0d` | Prepares, then sets the value to 1 |
| 1 | `0x4cdeb6` | Shows the dialog |
| 2 | `0x4cde72` | Leaves the dialog |

"ERROR - You haven't saved a CHEAT FILE yet!" is shown when a cheat file is
loaded before one has been saved.

The program's string table also holds an MFC template menu, with entries such
as "Toggle Diagnostic readouts." and "Save Game Status to INI File.". The
program has no menu or accelerator resources, so these look like leftovers
that nothing can reach.

## White Wolf: starting at a prepared point

### Key chords at the logo

The splash screen (`0x4ced8c`) checks the keyboard with `GetAsyncKeyState`
while the logos show:

- **N+D held:** sets the main loop straight to play, which logs "Cheating
  straight to startup scene", and turns developer keys on (`0x4cedd7`).
- **N+C held** (or test-mode data present): loads the **cheat saved game**
  (`0x4ce052`, which uses `_HICheatSave`) and turns developer keys on
  (`0x4cee4f`).
  - It logs "Loaded cheat saved game" when it finds one.
  - Otherwise it logs "No cheat save game available, starting new game".
  - The cheat save is presumably what the Cheat Sheet's **Save Cheat
    Settings** writes. Where it is written hasn't been found yet; look in the
    game folder and the save folder after saving once.

So the route to a fixed test point would be:

1. Once, by hand: open the Cheat Sheet, set the scene, flags and inventory,
   and press **Save Cheat Settings**.
2. Keep the cheat file that produces.
3. In each test: launch the game with N and C held, and it starts at that
   point.

### A saved game on the command line

If `argc > 1`, the code at `0x4c4d6e` takes `argv[1]` as a saved game:

1. It turns the path into its long form with `GetLongPathNameA`.
2. It removes the folder and the extension.
3. It logs "Raw save game name from command line", "Long save game name from
   command line" and "Command line saved game name".

So `Game.exe "<path to save>"` starts that save, probably the same way as
double-clicking a save file. Waverly and Alibi have the same strings.

## White Wolf: Test Mode

White Wolf has a test mode that walks through a range of scenes and writes a
report:

- Its output is "Test Mode Output File - testing %d scenes, %d to %d" and
  "Scene %4d Test Completed, %3d loops...", in a `.log` file named "Test Mode".
- It finishes with "Test Mode Complete - SUCCESS - shutting down...".

The code that drives it is at `0x4c26c0` and `0x4c28bb`. It uses these globals:

| Global | What it holds |
| --- | --- |
| `0x5bbf28` | Test mode on or off |
| `0x5bbf3c` | The current or starting scene |
| `0x5bbf2c`, `0x5bbf30` | The first and last scene of the range |
| `0x5bbf34`, `0x5bbf38` | The number of loops per scene, and the count so far |

In the shipped program the only writes to `0x5bbf28` are resets to 0
(`0x4c541b`, `0x4c4034`). The message "Test Mode requested but no command line
starting scene!" suggests the switch was a command-line option that has since
been compiled out.

- **Using it would mean patching the program**, for example setting the
  globals at start-up.
- It is still interesting: it would check that every scene in a range loads,
  with no clicking at all.
- TCRF's notes on Blackmoor say the same: a test mode exists, and its key
  combination is "lost".

## The ini settings

Read from White Wolf's ini reader (`0x4c5…`):

| Setting | Effect |
| --- | --- |
| `DebugOutput=1` | Writes `Debug.LOG` in the game folder (the string `\Debug.LOG` is in the programs) |
| `ExternalCifFileChecking=1` | Looks for loose game-data (CIF) files outside the packed tree. It is on in every game's shipped ini, so a loose file could override packed data |
| `RunInWindowedMode`, `VerticalSync`, `StretchMode`, `SwapLeftAndRightSoundChannels`, `Language` | Ordinary settings |

`TestingModeEnabled=0` is in White Wolf's shipped `Game.ini`, but the program
never reads it. TCRF says the same of Blackmoor.

The program has log lines that would tell a test where the game is, if
`DebugOutput` sends them to the file:

- "** LOADING SCENE "
- "Action Zone initiating scene change to scene %d"
- "Scene %d complete.  ARs executed:"
- "Scene: %d"

Which lines `DebugOutput` actually writes is untested.

## The other engine generations

### Feature strings in each program

| Program | Cheat Sheet | `_HICheatSave` | N+D "cheating straight" | Command-line save | Test Mode | `DebugOutput` |
| --- | --- | --- | --- | --- | --- | --- |
| Ghost Dogs (2004), `Game.exe` | yes | no | no | no | no | yes |
| White Wolf (2006), `Game.exe` | yes | yes | yes | yes | yes | yes |
| Waverly (2008), `Waverly.exe` | `CheatDialog` | yes | no | yes | no | yes |
| Alibi in Ashes (2011), `Alibi.exe` | `CheatDialog` | yes | no | yes | no | yes |

### Ghost Dogs

Ghost Dogs is the older engine. It has the Cheat Sheet title, but no cheat
save, no logo chords and no command-line save. The Ctrl+Shift+Tab+C chord is
probably there, as fans report it for older games still. Its program reads
`DebugOutput`; what it writes when that is on hasn't been checked.

### Waverly and Alibi

These are the newer engines, and Alibi is scripted in Lua (`lua5.1.dll`).

- **The cheat dialog's parts:** `CheatDialog`, `CheatFlagList`,
  `CheatFlagSearch`, `CheatInvList`, `CheatVarList`, `CheatVarValEditBox`,
  `CheatPlayerDiffCheck`, the day, hour and minute edit boxes, and
  `CheatManagerTab`.
- **Lua settings fields:** `environment`, `difficulty`, **`cheatMode`**,
  **`fastConvo`**, `hourFormat`, `loadName` and **`cheatSavePrefix`**.
- **A loose Lua file:** Alibi reads `Ndtl.lua` from its game folder. It holds
  only `WindowInit:Create { title = "Alibi in Ashes" }`.
- **A lead, untested:** with `ExternalCifFileChecking=1`, a loose file might
  override the packed table that sets `cheatMode` and `fastConvo`. That would
  turn on cheat mode and fast conversations with no keys.
- **What ScummVM's notes say** about these generations:
  - From Ransom of the Seven Ships on, a script-visible `Game.cheatMode`
    turns on views for debugging puzzles.
  - The Lua games (Thornton Hall and later) have "cheat tools": a menu that
    starts script streams by name, flag and variable lists, and logic
    overrides (`Brain:OverrideFromCheat`).
  - In Silent Spy, the cheat tools' inspector needs `DebugOutput`, which ships
    switched off.

## What fans and other sources report

- **The Ctrl+Shift+Tab, then C cheat menu.**
  - Reported in Stay Tuned for Danger, Blackmoor, Thornton Hall (Steam
    edition) and White Wolf; fans say it's in "every game".
  - Guides say:
    - It doesn't always register the first time.
    - On laptops, add Fn.
    - On Steam, close the overlay if it pops up.
  - One Mac user said the chord just quit the game.
  - The reported tabs are Logic (flags, searchable), Inventory, money and
    counters.
  - **Load Game File** pulls the current game state into the menu. Saving cheat
    settings without it restarts the game from the cheat state, which matches
    the N+C cheat-save path above.
  - Sources:
    - <https://kosgames.com/nancy-drew-ghost-of-thornton-hall-how-to-enable-bonus-content-phone-charms-games-46042/>
    - <https://docs.google.com/document/d/1U8oMaFMvYEbSDSTvLkExMLz3gYvihulluV-aP_fw4xI>
      (the fan "Iceberg" doc)
    - <https://tcrf.net/Talk:Nancy_Drew:_Curse_of_Blackmoor_Manor_(Windows)>
- **One claim that may be a readout:** a single Reddit comment says
  Ctrl+Shift+Tab alone puts a "technical note" in a corner of the screen.
  - This would match the sound the toggle plays, and possibly a readout of
    the scene number.
- **ScummVM's old copy of the chords.** Until commit `8a378fb89b` (2023),
  ScummVM copied the original's cheat dialog and these Ctrl+Shift+Tab chords.
  It is the only evidence for the chords other than C, and not all of them
  match White Wolf: there, V does nothing and F8 is the quick save.
  - `+c`: cheat menu
  - `+v`: event flags
  - `+f`: fast conversation
  - `+e`: end conversation
  - `+F2`: main menu
  - `+F3`: save and load
  - `+F4`: reload the last save
  - `+F6`: setup
  - `+F7`: credits
  - `+F8` or `+m`: map
- **Saves:**
  - Speedrunners use a glitch where a save made mid-conversation reloads
    somewhere else. It isn't useful as a tool.
  - Ready-made save downloads exist.
  - No save editor or parser for the original games was found.

## ScummVM games

These are Secrets Can Kill, Stay Tuned, Haunted Mansion, Royal Tower, Final
Scene, Scarlet Hand and Ghost Dogs' ScummVM bundle. The engine's source is in
`engines/nancy/`.

### Supported games

ScummVM fully supports nancy1–9, which covers every game Second Chance runs
through ScummVM. nancy10–15 are marked testing and later ones unstable.

### Starting at a point

- `-x <slot>` (or `--save-slot=<slot>`) with `--savepath=<dir>` loads a save
  and skips the menus (`nancy.cpp:544-550`, `state/scene.cpp:2082-2093`).
- Saves are standard ScummVM saves, which hold the game's boot summary, the
  scene id, the frame, the flags and the action-record state. Keep real saves
  rather than crafting them.
- The highest slot is reserved for the automatic "SECOND CHANCE" save.

### Knowing where the game is

- `-d0 --debugflags=Scene --logfile=<file>` logs `Loading new scene %i: …` at
  every scene load (`state/scene.cpp:2227`).
- `--debugflags=ActionRecord` adds a trace of the action records.

### The console

Ctrl+Alt+D opens the console (`console.cpp:54-91`). Its commands are:

- **Scenes:** `load_scene <id>`, `scene_id`.
- **Story state:** `get_eventflags`, `set_eventflags <id|name> <true|false>`,
  `get_inventory`, `set_inventory`, `hold_item`.
- **Player:** `set_money`, `set_player_time`, `set_difficulty`.
- **Display:** `debug_hotspots`.
- **Media:** `play_video`, `play_sound`.
- **Action records:** `list_actionrecords`.
- **Game files:** the CIF and chunk export commands.

Nothing feeds the console from the command line. `exec <file>` runs a file of
commands, but it has to be typed into the console.

### Engine options and the input recorder

- There is no start-scene or skip-intro option. The logos last 4 s.
- `--record-mode=record|playback` with `--record-file-name` is ScummVM's own
  input recorder. Its reliability with this engine is unchecked.

## What this could mean for testing

1. **A fixed starting point for each test.**
   - Wine games from White Wolf on: a kept cheat file, started by holding N+C
     at the logo, or a kept save passed as `argv[1]` through `LAUNCH`.
   - ScummVM games: a kept save with `-x`.
   - Either way, a scenario starts at the story point it tests rather than
     clicking there.
2. **A signal for where the game is.**
   - Wine games: `DebugOutput=1` and the scene lines in `Debug.LOG`, if they
     are written.
   - ScummVM games: `--debugflags=Scene`.
   - Either way, the harness waits on a scene id, not on a picture.
3. **Moving around during a test.** The Cheat Sheet's Scene Number and Restart
   the Scene, or the console's `load_scene`, jump between locations without a
   route of clicks. A cheat file or save is more dependable for a fixed test.
4. **Scene coverage.** If White Wolf's Test Mode could be switched on, it
   could check that every scene in a range loads. This would need a patch.

## What to check next

These need a screen, so they should run in a slot.

1. **The cheat menu under Wine.** In White Wolf, press Ctrl+Shift+Tab (listen
   for the sound), then C during play. Then try the same in Waverly and Ghost
   Dogs.
2. **A scene jump.** In the Cheat Sheet, set a scene number, press Restart the
   Scene, and see where the game lands.
3. **The cheat save.** Press Save Cheat Settings, find the file it writes, then
   relaunch holding N+C and see whether the game starts there.
4. **A command-line save.** Launch with a save as `argv[1]`, through a
   `LAUNCH` argument or `LAUNCH_GAME_ARGS`.
5. **The debug log.** Set `DebugOutput=1`, play a few scenes, and see which
   scene lines `Debug.LOG` gets.
6. **The Lua settings.** For Alibi, try a loose Lua file that sets `cheatMode`
   or `fastConvo`. This needs finding which packed script declares them first.
7. **ScummVM.** For one game, try `-x` with a kept save and
   `--debugflags=Scene`.

## How the analysis was done

The scripts are in [`dev-controls-tools/`](dev-controls-tools/), beside this
note, and are plain Python 3 with no packages. Run them with `python3 -I`.

| Script | What it does |
| --- | --- |
| `wstrings.py <exe>` | Lists UTF-16 strings, which is where the dialog labels are |
| `peres.py <exe> [type]` | Lists PE resources. Type 9 dumps accelerators, and type 4 menus |
| `xref.py <exe> "<string>"…` | Finds a string's address and the code that refers to it |
| `xaddr.py <exe> 0xADDR…` | Finds references to an address (absolute, `call` or `jmp`) |
| `sat.py <exe> 0xADDR…` | Prints the string at an address |

The disassembly was done with LLVM's
`llvm-objdump -d --no-show-raw-insn --start-address=… --stop-address=… <exe>`.
The programs are 32-bit and image-based at `0x400000`.

All addresses in this doc are for the White Wolf `Game.exe` in `built-apps/`.
Another edition, or another game, will differ. To look at another game:

1. Find its strings with `xref.py`.
2. Find the key handler by searching the disassembly for `cmpl $0x43, %eax`
   (the C key) near the developer-keys check.
3. Find the logo chords by searching for `pushl $0x4e`, the N key passed to
   `GetAsyncKeyState`.
