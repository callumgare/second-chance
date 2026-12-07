# An autosave the game can't read

Labyrinth of Lies saves where the player is to `Attic.hia`, in its folder
in Documents (the wrapp's `wine-documents` store), when it quits, and loads
it at every start. That folder outlives a rebuild of the wrapp.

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
log to show it. The wrapp now sets such a file aside
and starts the game afresh once
([docs/failure-reports.md](../../../../docs/failure-reports.md)).
