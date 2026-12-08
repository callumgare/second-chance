# The award scenes and gdiplus

After the ending, the game shows its awards (from scene S6517,
`LET_AwardIntro`). Scenes S6520 to S6529 and S6554 to S6557 each start with
`AT_MAKE_SCREEN_FILE` (action type 141), which saves a picture of the
screen as an `Award*.jpg` in the game's install folder through gdiplus's
`GdipCreateBitmapFromDirectDrawSurface`. Saving, the journal and the
inventory don't reach it.

Wine had that function as a stub that aborts, so the game quit at the first
award scene (exit 1, after `Call from … to unimplemented function
gdiplus.dll.GdipCreateBitmapFromDirectDrawSurface, aborting`), about 48
minutes into a player's run, at the end of the game. Our Wine's 11.23
build 5 implements it ([docs/wine.md](../../../../docs/wine.md#a-picture-of-a-directdraw-surface)),
and the bundle names that build.

How it was checked (2026-12-08): a save patched to start at scene 6520 (a
`.HiCreSave` file, whose scene number can be changed in place), loaded from
the main menu. On build 4 the game quit at once; on build 5 four award
scenes drew, the JPGs were written, and the game quit cleanly when asked.

The pictures land in the install folder inside the wrapp, which the game
writes to as it likes. They are only for the player to look at, and nothing
reads them back.
