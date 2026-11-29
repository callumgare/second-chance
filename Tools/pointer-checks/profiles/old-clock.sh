# Old Clock: a DirectDraw game drawn through cnc-ddraw, which holds the
# pointer where the game confines it, its 640x480 picture scaled to the
# screen's height.
#
# WRAPP: the wrapp, from the checkout.
WRAPP="built-apps/Nancy Drew - Secret of the Old Clock.app"
# READY_TEXT: text that shows once the game is up (`sc puppet wait --text`).
READY_TEXT="Exit Game"
# FIRST_KEYS: keys that take it from there into its Space, and SPACE_TEXT
# what shows once they have (both unset: it goes there by itself).
# MARK_TEXT: a line of text in its picture whose place is checked in the
# Space and in a window.
MARK_TEXT="Exit Game"
# PICTURE: its picture in the Space, which is what the host holds the
# pointer to: a shape (4:3), centred at the screen's full height, or
# x,y,width,height in the slot's points.
PICTURE=4:3
# HOLDS_BEFORE_CLICK: it holds the pointer before any click (cnc-ddraw's
# lock); WAITS_FOR_PICTURE: its window waits for its picture before it's
# shown.
HOLDS_BEFORE_CLICK=1
WAITS_FOR_PICTURE=1
# QUIT: `sc puppet do` arguments that quit it from its own menu (unset: it
# has none).
QUIT="click --text 'Exit Game'"
# TITLE_BAR_IN_SPACE: its window has a title bar of its own, shown in its
# Space with the menu bar, whose close button asks before quitting (unset:
# the app's Quit is checked instead).
TITLE_BAR_IN_SPACE=1
# MEASURE_IN_WINDOW: where MARK_TEXT falls in a window is measured (0: the
# window can't be pictured as it's shown, so it isn't).
# HOST_POINTER: the window host decides its pointer, so `sc puppet status`
# has a pointer line to check (0: an engine with its own, ScummVM or DOSBox).
# TOGGLES: ⌃⌘F takes it out of its Space and back (0: it doesn't from a
# slot, so the window isn't checked).
