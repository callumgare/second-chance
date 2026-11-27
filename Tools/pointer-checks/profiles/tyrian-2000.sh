# Tyrian 2000: DOSBox, which takes its window into a Space itself, its
# 4:3 picture scaled into the middle. Its pointer is DOSBox's, not the window
# host's, so only the Space, the window and quitting are checked.
WRAPP="built-apps/Tyrian 2000.app"
# Its setup screen, which shows first and stays.
READY_TEXT="SETUP"
MARK_TEXT="Sound Effects"
PICTURE=320,0,1920,1440
HOST_POINTER=0
# Its setup goes on into the game, not out: the app's Quit is checked.
QUIT=
# ⌃⌘F, ⌥Return and ⌘Return pressed from a slot leave it in its Space
# (2026-11-27), so its window isn't checked; W2 quits it in its Space.
TOGGLES=0
