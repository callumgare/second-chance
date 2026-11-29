# Hosted windows and the pointer: two rounds of fixes (2026-11-28 – 2026-11-29)

A frozen record of two rounds of fixes to the window host
([wine.md](../wine.md#a-programs-windows-in-the-wrapps-own)) after the
person testing it tried fresh wrapps of Old Clock, Iji, Phantom of Venice and
White Wolf (Big Fish) on their own Mac. It follows
[2026-11-26-hosted-windows-fullscreen-and-cursor.md](2026-11-26-hosted-windows-fullscreen-and-cursor.md).
Not kept current: the code and the docs it links are.

The rule for both rounds: every problem gets a check that fails on it first,
then the fix, then the check passing. Most checks are steps in
`Tools/pointer-checks` ([testing.md](../testing.md#pointer-checks)), run in a
Screen Slots slot on a runtime copy; what a slot can't show was checked on a
real screen with the person at it.

## Why the checks had passed

The first reports came while the pointer checks all passed. They:

- read the host's decisions (`held=1`, `cursor=…`), not what the pointer or
  the picture did;
- moved the pointer by absolute warps, which macOS's mouse confinement
  ignores, so the stop at the picture's edge was never exercised;
- took one reading per move, so flicker was never sampled;
- looked at nothing while a window went into or out of its Space, resized
  nothing by hand, and pressed the close button only for Old Clock in its
  Space.

So round 1 added checks for warps carried out while the pointer was free,
the bars at the top found by what's under the pointer, the confinement set
against the Space's frame, the layers during a Space change, hand resizes,
key changes over time, and the close button in a window; round 2 added a
60 fps recorder (`frames.swift`, ScreenCaptureKit, which signals its first
frame rather than being waited for) and a green backdrop under every window
(`backdrop.swift`), so frames on the way into and out of a Space are
measured against the settled picture (X1, X2).

## Round 1 (2026-11-28)

| # | What was seen | Cause | Fix |
| - | ------------- | ----- | --- |
| O1 | Old Clock into its Space: grey with a white edge, the picture small in a corner, then stretched | the window's own background; the surface placed only on a new frame; a GL view stretched to its new frame | black from creation; the picture placed at every layout, fitted and centred while the Space changes; a view hidden until a frame of its size |
| O3, O4 | the pointer flicking between where it was moved and the edge, along the menu bar and out of a window by its bottom or right | cnc-ddraw warps the pointer to its game's cursor on nearly every move, which stops short of the right and bottom; the host carried every warp out | warps carried out only while the pointer is held, or over the window of a program that confines it nowhere |
| O3b | the same in Wine's own fullscreen, whose helper freed a fixed band at the top | the band's height assumed | what's under the pointer decides, as in the host |
| O5 | a window resized below its minimum, snapping back on release | cnc-ddraw enforces its minimum only in `WM_SIZING` | the host asks the program the size as it's dragged (`WMH_EV_QUERY_RESIZE_SIZE`), with a learnt minimum for drivers that don't answer |
| P1, W1 | Phantom's and White Wolf's scaled windows messed up by a hand resize | the end of a hand resize told the program the scaled window's frame | a scaled window keeps its own limits and tells the program nothing |
| W2 | White Wolf's close button minimising the game | the quit sheet took key; a fullscreen Direct3D game minimises on losing focus | no `LOST_FOCUS` for the wrapp's own sheet |
| I1 | Iji's title bar and cursor flickering | GameMaker's runner focusing its 1×1 owner window, the host's focus messages feeding it back (130 a second) | a window too small to show anything stands in for the program's biggest one |
| T1 | no title bar or close button in fullscreen for Phantom, White Wolf, Iji | not built | titled before the move into the Space, so the content never changes |

## Round 2 (2026-11-28 – 29)

| # | What was seen | Cause | Fix |
| - | ------------- | ----- | --- |
| R2 | White Wolf: a black rectangle top left at launch | the game's window shown at the emulated mode's size at 0,0 before it grew to cover the screen | an untitled window held unshown while it's being placed (`beingPlaced`) |
| R3 | Old Clock out of its Space: the picture small with black round it, then a grey surface | the whole frame, bars and all, fitted to the shrinking content; the new size's first frame refused while the Space still changed | the picture's own part fitted (`drawnPart`, `picturePart`); a frame of a new size taken mid-change |
| R4 | Iji's quit from its menu failing in a check | the Mac's load: Iji ignores keys with the load near 130 | none needed |
| O5 | the resize answer never arrived | AppKit asks `windowWillResize` inside the main queue, where no message the host posts to it can arrive; the driver also held a lock across `WM_SIZING` | answers kept in a mailbox the receive thread fills (`WineHostAnswers`); the lock fixed in the driver |
| R1 | Old Clock fullscreen: past the right edge and back a little, the game's cursor didn't move | **the person's drawing tablet**: a tablet puts the pointer under its pen, so no confinement, warp or detaching the pointer holds it, in the host or in Wine | see below |

### R1, and what it turned up

R1 couldn't be reproduced with posted moves: posted events bypass the
confinement too. On a real screen the trace showed each warp undone by the
next move, the pointer's own running position carrying on past it; four
ways of warping, and detaching the pointer from the mouse in the active app,
all failed the same way, which no physical mouse could do. The device was a
drawing tablet. With the trackpad the pointer stopped at the picture's sides
and the game's cursor came back at once.

What changed for it:

- Neither the host nor Wine's own fullscreen carries out the game's warps
  for a tablet's moves (the event's subtype is a tablet point), which only
  made the pointer flicker. Wine's driver sends a move from where the
  pointer was whenever it seems stopped at the clip's edge, so moving the
  pen back moved the game's cursor off the edge until a later move put it
  back; the helper sets Wine's `forceNextMouseMoveAbsolute` for each tablet
  move, and the game's cursor waits at its edge until the pen returns.
- Wine's own fullscreen bounced the pointer off the menu bar and title bar
  below the screen's top row: the game's warps, which Wine carried out while
  the helper had let the pointer go. The helper now leaves them undone then.
- The menu bar and title bar a Space shows stay a while after the pointer
  leaves them. The pointer is held again only once they've gone, told by
  AppKit's window holding the title bar (`NSToolbarFullScreenWindow`)
  sliding back above the screen.
- At the screen's top and bottom rows the pointer is free, to push against
  the edge for the bars or the Dock, but the game's cursor stays until they
  show (`PointerPolicy.Under.edge`). Holding the bottom row lost the Dock:
  it shows only for a pointer pushed against the screen's bottom.

The pointer checks then gained S3 (the arrow only once the menu bar shows),
S4 (the bottom edge) and S5 held again once the bars have gone, and were
made to work at any slot display size: a slot's display follows the Mac's,
and is 1920x1080 on one with no display attached.

## Left open

- No pointer check covers a tablet or a real mouse's stop at the edge: a
  slot can't produce either.
- ScummVM and DOSBox leaving their Space with ⌃⌘F were not checked on a
  real screen.
- White Wolf's picture sits off-centre for about three frames on its way
  into its Space.
- The desktop and Dock show for a few frames as a game's Space comes in;
  the window delegate's custom fullscreen animation might avoid it.
- Webmaster stalling at its logo and Waverly's quit button quitting at once
  in a slot, both with the older host code too.
- The learnt minimum kept for drivers that don't answer the resize
  question, until every program's Wine does.
