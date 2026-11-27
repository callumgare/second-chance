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
# Its covering window is given a title bar in its Space.
TITLE_BAR_IN_SPACE=1
