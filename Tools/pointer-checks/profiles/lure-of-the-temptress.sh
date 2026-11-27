# Lure of the Temptress: ScummVM, which takes its window into a Space itself
# and scales its picture into whatever it's in. Its pointer is ScummVM's, not
# the window host's, so only the Space, the window and quitting are checked.
WRAPP="built-apps/Lure of the Temptress.app"
# Escape skips the intro, and again asks whether to quit, a box that stays.
READY_TEXT=
FIRST_KEYS="escape wait=4s escape"
SPACE_TEXT="Are you sure"
MARK_TEXT="Are you sure"
PICTURE=320,0,1920,1440
HOST_POINTER=0
QUIT="key y"
# ⌃⌘F, ⌥Return and ⌘Return pressed from a slot leave it in its Space
# (2026-11-27), so its window isn't checked; W2 quits it in its Space.
TOGGLES=0
