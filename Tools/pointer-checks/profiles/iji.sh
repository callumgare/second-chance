# Iji: a GameMaker game that asks whether to play fullscreen and then covers
# the screen in an emulated 800x600 mode, Direct3D, its picture 640x480
# (--wine.picture).
WRAPP="built-apps/Iji.app"
READY_TEXT="Enter"
FIRST_KEYS="return"
SPACE_TEXT="MAIN MENU"
MARK_TEXT="MAIN MENU"
PICTURE=320,0,1920,1440
# Up to its menu's Quit, then Yes.
QUIT="key 'up return*2'"
# Its window, a child of GameMaker's hidden owner, can't be pictured alone,
# and the picture of it on its display comes out offset while it's in a
# window, so where its text falls there isn't measured.
MEASURE_IN_WINDOW=0
