# A game's WindowMode

The Nancy Drew games' `.ini` (`Secrets.INI`, `Waverly.INI`, …) has a
`WindowMode` that decides the screen mode the game asks for. `ini.yaml`
turns each game's `WindowMode=0` into `WindowMode=2`.

The game reads the copy in the player's saves folder (the wrapp's
`wine-documents`), copied there from the game's folder.

| `WindowMode` | What the game asks for |
| --- | --- |
| `0`, "Standard (CRT)", the games' own default | 800x600, or `ForceWidth` by `ForceHeight` when both are set |
| `1`, "Windowed" | no screen mode: a window of 800x600 |
| `2`, "Widescreen (LCD)", ours | the desktop's resolution as the game starts; `ForceWidth` and `ForceHeight` are ignored |

Seen on Secrets Can Kill Remastered (2026-12-02,
[its notes](../../../Bundles/nancy-drew/secrets-can-kill-remastered/notes/screen-mode.md));
other games of the same engine are likely the same, but haven't been tried.

Wine scales whichever mode it is to the screen, so the picture fills it in
each. In mode 2 it's drawn at the screen's own resolution (its 4:3 part
1920x1440 on a 2560x1440 display), so it's sharpest; in mode 0 it's drawn
at 800x600 (or the forced size) and scaled up.

The mode the game chose stays for the whole run: a game in mode 2 whose
display is unplugged asks for a mode the display left may not have
([docs/wine.md](../../../docs/wine.md#a-mode-bigger-than-the-display)).
Our 11.22 build refused it and the game quit; our 11.23 build keeps the
mode and scales it to the display left, and Secrets Can Kill Remastered
carries on (2026-12-03). In mode 0 it asks for 800x600 (or its forced
size), which every Mac display offers, so it's expected to survive an
unplug on either; that hasn't been tried.
