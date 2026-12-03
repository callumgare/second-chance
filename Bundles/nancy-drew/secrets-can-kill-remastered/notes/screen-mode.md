# Its screen mode, and its display unplugged

Tried 2026-12-02, with the window host, on a MacBook (1512x945 below the
notch) and a 2560x1440 display.

## What it asks for

Its `Secrets.INI` (the player's copy, in `wine-documents/Secrets Can Kill
REMASTERED/`) decides it
([the Nancy Drew games' WindowMode](../../../../Modules/nancy-drew/notes/window-mode.md)):

- `WindowMode=2` (ours): the desktop's resolution as it starts. Its window
  is the whole screen (2560x1440), its 4:3 picture 1920x1440 in the middle.
  `ForceWidth=1024`, `ForceHeight=768` changed nothing.
- `WindowMode=0`: an 800x600 window and mode; with `ForceWidth=1024`,
  `ForceHeight=768`, 1024x768. Wine scales either to fill the screen.
- `WindowMode=1`: an 800x600 window.

## Its display unplugged

Started fullscreen on the 2560x1440 display in mode 2, then the display
unplugged, leaving the MacBook's:

- Its Direct3D device lost, it resets it (`d3d9_device_Reset`) with its
  first present parameters, which ask for 2560x1440 again; Wine refuses it
  (`NtUserChangeDisplaySettings … returned -2`) and the game quits at once,
  exit 0 ([docs/wine.md](../../../../docs/wine.md#a-mode-bigger-than-the-display)).
- With Wine's own windows (`SECOND_CHANCE_HOST_WINDOWS=0`), that's as its
  display goes: Wine's Mac driver reports a 2 ms loss of focus.
- With the window host it carries on, its picture cropped to the 1512x945
  part of its 2560x1440 window, and quits the same way at its first switch
  away and back.

Nothing tells it to pick a mode again. Mode 0 asks for 800x600 (or the
forced size), which every display offers, so it should survive; that hasn't
been tried. Mode 2 is sharper on a big display.

That was on our 11.22 build. On our 11.23 build, which keeps the mode a
display had and switches to it as the display goes
([docs/wine.md](../../../../docs/wine.md#a-mode-bigger-than-the-display)),
it carries on in mode 2. With the window host its picture is scaled to
the display left, at once and after switching away and back; with Wine's
own windows it carries on too, its picture not looked at (tried 2026-12-03
with a 2560x1440 display taken away, a 1920x1080 one left, and with a
second 1920x1080 one beside it).

## Minimising itself

As a fullscreen Direct3D game, it minimises itself whenever it loses focus
(wined3d does). In a window of the player's (taken out of its Space), that
sent it to the Dock at every switch to another app until the window host
kept it on screen (81bfe7c8).
