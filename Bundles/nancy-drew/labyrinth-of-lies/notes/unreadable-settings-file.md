# A settings file the game can't read

Labyrinth of Lies keeps `Attic.hia` in its folder in Documents (the wrapp's
`wine-documents` store), beside the saved games (`<name>.HiLieSave`). It
isn't a saved game: it's a hundred or two bytes holding the game's options
and what every saved game shares (`FASTCONVO`, `ABSOLUTETIME`,
`RECORDCOUNTER` and the like). The game writes it at every quit and loads it
at every start. That folder outlives a rebuild of the wrapp.

Tried on Wine 11.23 (2026-12-07), with the file replaced:

| `Attic.hia` | What the game did |
| --- | --- |
| none | Started, as on a first launch, and wrote one at its quit |
| empty, cut short or random bytes | Quit about 2–4 s in, before drawing anything, exit 0, every launch |

Its `Debug.LOG` ends on `Attempting to load file 'Attic.hia'` and then a
line starting `Failed to ` (`Failed to skip meta info`, `Failed to read the
count of savable chunks from file`, `Failed to read an OutputBuffer key from
file` then `Failed to read main info`, depending on where the file goes
wrong).

So one bad quit (a crash or a forced quit while it was writing the file)
leaves a game that can never start again, however often the app is rebuilt.
Failure reports of Labyrinth runs that quit before showing anything, after
earlier runs had been played for a while, fit this, though none carried the
log to show it. The wrapp now keeps a copy after each clean quit and puts it
back, or starts the game without one, and tells the player
([docs/wrapp-launch.md](../../../../docs/wrapp-launch.md#the-games-settings-file)).

Only a quit from the game's own menu writes `Attic.hia` and ends
`Debug.LOG` with its good exit (2026-12-07). Quitting from the app (Cmd-Q,
which asks the game to quit as Wine asks a program) ended the game within
a second with neither, so the copy the wrapp keeps is from the last time
the game was quit from its menu.
