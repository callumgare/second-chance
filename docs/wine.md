# Wine versions

Which Wine each program runs on, how to move one to another, and the faults
we've met in Wine along the way, with the versions each affects and the
first that fixes it. Read it before moving a program, or the Nancy Drew games
as a whole, to a newer Wine. How Wine is fetched, prepared and patched is
[modules.md](modules.md#engine-packages); how a Wine program is started is
[wrapp-build.md](wrapp-build.md#running-wine).

## What we have

The wine module (`Modules/wine/module.yaml`) offers eight versions, each
fetched from its maker and prepared on the Mac that builds:

| Version | What it is | Used by |
| ------- | ---------- | ------- |
| `11.23-macfixes.9` | Build 9 of the same: build 7's, and what keeps Steam and Big Fish's Game Manager going on a busy Mac ([threads Rosetta stops](#rosetta-stopping-every-thread), [Steam's web helper](#steams-web-helper-deadlock), [a crash in one of macOS's threads](#a-crash-in-one-of-macoss-threads)) | Every program Wine runs |
| `11.23-macfixes.7` | Build 7 of the same (a preview): build 6's, and an 8-bit `ColorDepth` screen is [a palette device](#an-8-bit-screen-with-no-palette) | I SPY Spooky Mansion's wrapps built before 2026-12-26, until they're updated |
| `11.23-macfixes.6` | Build 6 of the same (a preview): build 5's, and a pop-up keeps its picture through [a no-redraw resize](#win16-under-otvdm) | The Way Things Work (a port in progress), and the Dr. Brain games', MindMaze's and Gizmos & Gadgets' wrapps built before 2026-12-26, until they're updated |
| `11.23-macfixes.5` | Build 5 of the same (a preview): build 4's, gdiplus makes [a picture of a DirectDraw surface](#a-picture-of-a-directdraw-surface), and the fixes otvdm's 16-bit programs need, [below](#win16-under-otvdm) | Kapu Cave's wrapps built before 2026-12-26, until they're updated |
| `11.23-macfixes.4` | WineHQ's 11.23 with CrossOver's and Sikarugir's Mac fixes and ours, among them the [host mode](#a-programs-windows-in-the-wrapps-own), from wine-mac-builds (build 4, signed and notarized): build 3's, and a program's sound [follows a changed output](#sound-and-a-changed-output) | Wrapps built from 2026-12-06 to 2026-12-26, until they're updated |
| `11.23-macfixes.3` | Build 3 of the same (a preview): view layers, and the fix for [a fault as Rosetta delivers a signal](#a-fault-as-rosetta-delivers-a-signal) | Key Fairy's wrapps built before 2026-12-06, until they're updated |
| `11.23-macfixes.1` | Build 1 of the same | Wrapps built from 2026-12-03 to 2026-12-06, until they're updated |
| `11.22-macfixes.1` | The same from WineHQ's 11.22, without `host-event-time` or the fixes for [a display unplugged](#a-display-unplugged) | Wrapps built before 2026-12-03, until they're updated |

From 11.23, wine-mac-builds signs its programs with identifiers starting
`au.gare.callum.wine` (`io.github.callumgare.wine-mac-builds` before), and
macOS keeps a privacy answer (the microphone, which Steam touches) for an
identifier, so a wrapp's first start on 11.23 asks again.

Until 2026-12 the module also offered Sikarugir's 10.0_8 (most of the Nancy
Drew games), Gcenx's builds of WineHQ's 11.0 and 11.21, and trial builds of
ours. The helpers and patches that made up for what those lacked went with
them: our builds have the fixes themselves
([wine-in-process-helpers.md](wine-in-process-helpers.md)).

A bundle names the Wine it wants in its `FROM --module=wine@<version>
prefix`; a module built on Wine names it the same way (`depends-on`, and its
own stages' `FROM`), so Big Fish's games take the Big Fish module's Wine, not
their bundle's. A wrapp keeps the Wine it was built with, until it's updated.

## Moving a program to another Wine

1. Check the table below for faults the program is known to hit, and the
   Wine that fixes or brings each.
2. Change its `FROM` (or the module's), raise a module's `release:` if it's a
   module's, and run its integration test on the new Wine: for a whole
   source, every game it builds (`sc test integration --source <source>`).
   A fault that's random (the WMI deadlock below hit one launch in five)
   needs many launches before it can be called gone.
3. A program that breaks stays where it was, pinned with a comment saying
   why and what would let it move.
4. Patches a Wrappfile applies (`WINE.PATCH`) each say which Wine they were
   made for, and fail on one whose code they don't recognise
   ([modules.md](modules.md#the-wine-modules-patches)). An update that moves a
   wrapp to another Wine (the wine module's `stages/update`) lays the new Wine
   in without them.
5. An update moves a wrapp to another Wine of the same major version
   (`UpdatePlanner`), or from an older major that one of the wine module's
   updates names (`from: { wine: "9" }`). None names 10, so a wrapp built on
   10.0_8 is built afresh to reach 11.22, and needs its disc or other source
   again.
6. A new Wine is added as a `preview` entry first, which only a bundle
   naming it exactly gets ([modules.md](modules.md#moduleyaml)), and bundles
   move to it once their integration tests pass on it.

## A program's windows in the wrapp's own

Our own Wine builds' Mac driver (`winemac.drv`, wine-mac-binaries' patch
`0069-winemac-host-windows`) has a host mode, which hands a program's
windows to the app that started Wine instead of opening them itself: the
wrapp then owns real windows and shows what the program draws in them. A
Wine version that has it says `has: app-embedded`. The wire is a protocol
of Mach messages that wine-mac-binaries defines
(`docs/app-embedded-protocol.h` there); the prefix's `HostWindows` (in
`HKCU\Software\Wine\Mac Driver`, or an `AppDefaults` key for one program)
says which programs go to the host, and a process whose host isn't
listening is the plain driver.

The host's side is in the wine module's package and the wrapp:

- `WineHostWire`, a C target: the protocol's header, copied from
  wine-mac-binaries as `app_embedded_protocol.h` (update it by copying the
  file, never by editing it), and sending and receiving one message.
- `WineHostService` (`WineKit/Host/`): checks a Mach service in, given to
  Wine as `WINEMAC_HOST_SERVICE` (with the wrapp's pid as `WINE_HOST_PID`, for
  the in-process helpers that ask whether it's in front), takes each process's hello, gives it a
  port of its own, hands its messages to the host on the main actor in
  order, answers a call nobody handles as unsupported, and drops a
  connection when its process goes. A process may connect only if it's
  this user's and runs a binary inside the wrapp's Wine: Wine re-parents
  its processes to launchd and rewrites their argument area, so neither
  the parent chain nor the environment can be checked.

- `WineWindowHost` (the `WineHost` target, which needs AppKit, so builds
  never link it): one window per program window, the program's GDI
  surfaces and its OpenGL views as layers, its Metal views as the layer
  trees they draw in ([Metal views](#metal-views)), input and focus, the cursor and
  where the program confines it, minimising, zooming and fullscreen in a
  Space (each asked of the program, which answers with its window state),
  files dragged onto a window, typing through a Mac input method (the
  driver hands each key to the host, whose text input client gives it to
  the input method and sends back what it composed or committed), the
  keyboard's layout changing, and quitting. A window the program owns (a
  dialog) is an AppKit child of its owner while both are shown and both
  are topmost or neither is (as Wine's driver keeps them), so it stays
  above it and in its fullscreen Space; a disabled window, or one the
  program keeps out of the foreground (a menu, a tooltip, a game's hidden
  owner window), takes neither key nor main unless the program focuses it.
- The wrapp's side (`WrappTemplate`): `WineRuntime` starts the host and
  follows the game's fullscreen requests, `WineHostPuppet` serves puppet
  control, and the menu bar gains Window ▸ Minimize, Zoom and Enter Full
  Screen, Basilisk II's Mac window's too (`installWindowMenu`). Both kinds
  of window fit a picture they scale to the screen, centred over black, and
  keep it sharp at a whole multiple of the screen's pixels.

Not done yet, each answered as unsupported or left to the driver's
default: `APP_DEACTIVATED`, `CURSOR_GET`, Retina mode's halved units, a rejected focus
(`FOCUS_REJECTED`), and an owner in another process. The host answers
`DISPLAYS_GET` (`WineHostDisplays`) and tells a program that asked when
the displays change (`DISPLAYS_CHANGED`), but no driver asks yet: it reads
the displays itself, so the display below the notch helper stays. A focus the driver
asks for brings the wrapp forward only when it says so
(`WMH_FOCUS_ACTIVATE`), as the plain driver decides. Japanese conversion
through an input method commits, hosted or not. On macOS 26, Kotoeri's
first Return after Space only closes its list, and the second commits, as
it does in a Mac app.

The rules a host must keep, each learnt the hard way:

- AppKit never places a program's window (`constrainFrameRect` returns the
  frame), and a frame the driver set is never sent back as a change: a
  window AppKit pushed below the menu bar, reported to Wine, put a game's
  every click 66 points off.
- A window's own picture goes at its frame-ready rect's origin at its own
  size, over black; a fullscreen window that shows a view shows nothing of
  it outside the view, as the plain driver doesn't. That's decided again at
  each frame and view change, a view not yet shown counts, and so does one
  the program hid less than 0.25 s ago (`viewHiddenGrace`): Wine hides Iji's
  view for 80 ms as it resizes it on the way into its Space, and the GDI
  surface beneath (white under an emulated mode where Iji never drew)
  flashed as a stripe.
- A window without a title bar that would show mostly off the screen waits
  up to 0.25 s for the program to move it, and one at the picture its
  launch names, in the screen's corner and not covering it, up to 1.5 s
  (`beingPlaced`); a focus the program asks for meanwhile is kept for when
  it shows; once shown, nothing AppKit does to its frame is sent back
  (`showAsPlaced`). Iji makes its fullscreen window at the screen's bottom
  right and moves it to cover the screen 25 ms later, and White Wolf shows
  its window at its emulated mode's 800x600 before Wine grows it to cover
  the screen 0.65 s later: shown at once, each was a black rectangle in a
  corner. The host logs where each window is first shown (`shown at`).
- After the person restores a minimised window, its frame goes to Wine
  even unchanged: Wine restores the window's rect from the minimised one's,
  which has no title bar.
- Where the real pointer is held and which cursor shows follow the rules
  under [the pointer](#the-pointer), not only the positions the program is
  told.
- A window with a title bar has the traffic lights, whatever buttons the
  program gave it, the ones it lacks greyed: Iji's caption has no system
  menu, which left it with none. Close asks the program, as Alt+F4 does.
- A window the program owns is never offered a Space for the player's green
  button, as Wine's driver offers it none: Iji's 800×600 game window, owned
  by GameMaker's hidden 1×1 window, went into one that its owner, ordered
  front on the desktop again and again, kept switching away from. When the
  game makes itself fullscreen, though, its covering window goes into one
  even if it's owned, as long as its owner isn't a bigger shown window (a
  dialog's): Iji's fullscreen (Enter at its start) is a new window, owned
  by the 1×1 one, and stays in its Space.
- The protocol's y = 0 is where the driver puts it. A wrapp hides the strip
  above a notch from Wine (the display below the notch helper), so the
  host's space starts below the notch too (`WineHostDisplays.strip`, found
  as the helper finds it, and again whenever the main display or its height
  changes, as the helper does), while warping the real pointer still counts from
  the screen's true top. Otherwise every window and click on a notched
  MacBook would be off by the strip.
- A program that makes itself fullscreen (an unowned window without a
  title bar over the main screen below any notch, drawn in) goes into a
  fullscreen Space, as native fullscreen puts Wine's own windows there
  (`takesCoveringWindowsToSpaces`, which the wrapp turns on unless the
  launch says `--wine.window=windowed` or `SECOND_CHANCE_NATIVE_FULLSCREEN=0`
  is set). It comes out again once no window covers the screen, or the
  game puts its display mode back, but only once the game draws in it again
  (or after half a second without): a game quitting does both, then hides
  its window 60 ms later (Old Clock's Exit Game), and AppKit's way out of
  the Space, started for a window about to go, showed half its picture over
  grey. A window hidden first closes in its Space (`closes in its Space` in
  the log). AppKit runs the move into or out of a Space as a live resize,
  which the host doesn't pass on as the person resizing the window
  (`WM_ENTERSIZEMOVE`), as native fullscreen doesn't for Wine's own
  ([wine-in-process-helpers.md](wine-in-process-helpers.md#taking-over-wines-window-methods)),
  nor marks the frames it sends meanwhile as a resize's: Phantom of Venice,
  told so as it went into its Space, drew nothing until the pointer moved,
  and Old Clock, given its window's size back as part of a resize that never
  ended, went on drawing for the whole screen in a small window. Meanwhile
  the picture the program last drew is shown fitted to the growing (or
  shrinking) content and centred, until a frame of the new size comes, even
  before AppKit has finished the change, or a second has passed
  (`WineProgramWindow.drawnFor`). On the way out, that's the part of it the
  program's picture is in, its clip within the window kept to the picture
  the launch names (`picturePart`), not the whole frame: Old Clock's
  2560x1440 frame, bars and all, fitted to the shrinking window showed its
  picture small with black around it. Meanwhile a view the program resizes
  stays where its picture was drawn for till its first frame at the new
  size (`View.placedFrame`): Old Clock's, moved to 640x480 with the old
  frame still in it, showed small in the window's corner over the grey
  surface for a second. Otherwise a view whose frame changed shows its old
  frame fitted to its new size, not stretched over it, until a frame of
  that size comes; a view covering the program's window
  hides the GDI surface beneath it; and the window is black where nothing is
  drawn. Old Clock's window grew white into its Space with its picture small
  in a corner, then showed it stretched over the screen, before it was
  right. The host logs `picture during a Space change` at each step. A
  game that covers the screen itself and whose launch names its picture
  (`--wine.picture`, [wrappfile.md](wrappfile.md#the-launch-volumes-and-app))
  leaves its Space for a titled window of the picture's shape instead,
  sized by whole multiples of the picture to fit 90% of the screen's
  visible area, the picture's part of its window scaled into it and the
  pointer mapped through the scaling (`WineProgramWindow.scaledWindow`); the
  program still covers its screen and is told only that it's no longer
  fullscreen, and back in its Space all is as before. The person resizing
  it isn't passed on either (no `WM_ENTERSIZEMOVE`, no frame): Phantom of
  Venice, told the frame it was dragged to, stopped covering the screen and
  minimised itself. Nor is a fullscreen Direct3D game's minimising itself
  as it loses focus (wined3d does, as Windows does): the window stays, and
  coming back to it restores it, as in its Space; Secrets Can Kill
  Remastered's went to the Dock at every switch to another app. A game slow
  to read its events can be given focus back before it has minimised itself
  for losing it, so a minimise that comes then, with the window key again,
  is restored too (`FocusReturn`, logged `minimised itself for a loss of
  focus since made good`): Warnings at Waverly Academy, left for half a
  second on a busy Mac, stayed minimised to Wine with its window on screen,
  its picture still and no click taken. The
  person's minimise is the host's, as the program, covering its screen,
  has no minimise box and ignores it; minimised, the window loses focus
  and the game minimises itself. It has limits of its own instead of the program's, the
  picture's own size (or half the screen's height) to the screen's. In fullscreen its
  pointer is held to the picture's sides as a program's clip would hold it
  (`pictureOnScreen`), and a clip the program sets is kept to the picture
  (Phantom of Venice clips to the whole screen once switched back to). The window's own frame is what counts, so in its Space it stays the program's size and
  its picture is scaled. White Wolf (Direct3D), Webmaster (GDI in an
  emulated mode) and Iji's fullscreen once only covered the screen. With the
  switch off, such a window gets the menu bar and the Dock hidden while the
  app is active, as the plain driver hides them.
- A launch that says `--wine.window=fullscreen` has the program's first
  window with a title bar that's offered a Space go into one as it's first
  shown (`WineWindowHost.startsFullScreen`, logged `into a fullscreen
  Space, as the launch says`), whatever the program asks for. Once only:
  the person can take it out, and it isn't put back. A window the program
  doesn't let resize is scaled there, as below. A launch that says
  `--wine.resize=scale` has the person resize such a window out of its
  Space too (`WineProgramWindow.scalesFixedSize`, for an unowned window
  with a title bar): it's made resizable, kept to the program's shape, from
  the program's size to the screen's visible part, and its picture and
  pointer are scaled as in a scaled fullscreen. The program is never told:
  it keeps its own size, its top left where the window's is, and its
  limits aren't taken. The Way Things Work's 640x480 window, made for a
  640x480 screen, was otherwise a small box on a big display. Its dialogs
  (owned windows) are shown at its scale, in a window or its Space, where
  their place falls in its scaled picture, their pointer scaled too
  (`WineProgramWindow.scaledOwner`); moved, the program is told where at
  its own scale, and they're placed again only when the window's scale
  changes, as macOS carries them along as it moves. The program answers
  each move a move behind (its first answer, where the dialog was before),
  so a frame at a place it was told, or where it started, changes only its
  size (`toldMoves`): placed where an old answer said, the Index was pulled
  back as its owner was dragged on, and ended 160 points from where the
  program had it, clicks missing. Its Index, sized for
  a 640x480 screen, was otherwise small over the game's picture.
- A program's window that stops being key tells the program it lost
  focus (`WMH_EV_WINDOW_LOST_FOCUS`), except when the program is focusing
  another of its own or a sheet of the wrapp's takes key. A launch that
  says `--wine.focus=keep` isn't told either when the key goes to another
  app (`WineWindowHost.keepsFocus`; the app's `willResignActive`, which
  comes before the window resigns, marks it), logged `another app took
  key; the program isn't told`, nor told it got focus back. The Way Things
  Work, told, stops and rewinds its animations and sound and never starts
  them again.

  Nor is any program told while another app's panel holds the key and the
  wrapp stays active. Spotlight and Gatekeeper's "Verifying…" (which a build
  running beside the game raises) both take key that way. Whether key went to
  such a panel or to a window of the wrapp's own is only known a turn of the
  run loop after the window resigns (`decideLostFocus`), logged `another
  app's panel took key while the app stays active`. A window the program
  hid resigns key as it goes, before the window it shows next takes it, and
  isn't taken for one under a panel: the program did it, and is told as
  ever. The program is told
  after all if the wrapp is left while the panel has the key
  (`appResigned`), as for any switch away. A Mac app stays active under such a
  panel, and a fullscreen Direct3D game told it lost focus minimises itself
  and resets its device. After Spotlight, or a build's Gatekeeper panel in an
  integration run, White Wolf's picture was left 800x600 in the screen's
  corner, wined3d logging `Something's still holding back buffer 0`
  (December 2026). The mode scaling helper's way of seeing that loss
  ([wine-in-process-helpers.md](wine-in-process-helpers.md#mode-scaling))
  still serves Wine's own windows.
- A window in a scaled fullscreen (one the program doesn't let resize)
  keeps the Space's frame whatever frame the program gives it; the
  program's frame is only what's scaled, and the way out goes back to the
  program's latest. A game's Space whose display goes (unplugged) stays
  fullscreen on the display macOS moves it to, showing the part of the
  window the program's views take up (`keptThroughDisplayChange`,
  `WineWindowHost.picture(of:)`), until the program gives the window a
  title bar or hides it, or the person takes it out of its Space. Wine then
  shrinks the game's window to a mode of its own, which the game never
  asked for: White Wolf, fullscreen on an external display that was
  unplugged, had its window made 1024x768 with its 800x600 picture in the
  corner. Taken as the game asking for a window, its window left its
  Space, the frame from before the Space (which covered the smaller
  screen) asked for one again 30 ms later, and the window ended up a
  1024x768 box without a title bar, half off the screen. The host logs
  `its Space's display went`. A display gone is one missing from
  `CGGetOnlineDisplayList`: asked of one, `CGDisplayIsOnline` and
  `CGDisplayIsActive` say yes. AppKit's overlay for the Space
  (`_NSFullScreenTileOverlayWindow`) is left where the display that went
  had it, in front of the game's window, and goes on showing a blurred
  picture of the game: moved from a 1440-point display to a MacBook's 982,
  over the top 524 points of White Wolf, Iji, Bioscopia, Webmaster and
  Secrets Can Kill. The game's window ordered in front of it stays behind,
  so the host orders it out as it moves or the displays change
  (`keepAboveStaleOverlay`); the Space goes in and out as before. A window
  in a Space that AppKit refits to the screen its Space moved to tells
  Wine its new frame as fullscreen, as on the way in: told nothing, Old
  Clock's cnc-ddraw made its window 1458x924 of the MacBook's 1512x945,
  the desktop beside it. Checked with a virtual
  display made the main one and taken away (2026-12-01). A window in a
  Space that's off its screen is put back over it as the displays change
  or it moves (`keepFullScreenOnScreen`), since AppKit keeps nothing on a
  screen for the host: Iji's, unplugged onto a MacBook, came 421 points
  too high, placed for the taller display that went, the desktop showing
  below it. Wine itself keeps the display that went as its only monitor
  (`find_monitor_from_path Failed to find monitor` from then on) and falls
  back to a 1024x768 screen, which is where White Wolf's 1024x768 and Old
  Clock's pointer held to the top left come from
  ([a display unplugged](#a-display-unplugged)); our 11.23 build fixes
  that and switches to the mode the game had
  ([a mode bigger than the display](#a-mode-bigger-than-the-display)).
  On it, Old Clock's cnc-ddraw window is still given a frame scaled from
  the display that went (1440x810, its picture cut, on a 1920x1080
  display) until the player switches away and back (2026-12-03), which the
  host has yet to fix.
- The player can put any window with a title bar in a fullscreen Space. One
  the program lets resize is given the screen's frame; one it doesn't (a
  game's fixed 640x480 window) keeps its size as the program sees it, and
  the host scales its picture to fit, centred over black, and its pointer
  back to the program's points (`scaledFullScreen`): the plain driver's
  equivalent is the wrapp's scaled picture window helper.
- A key change the program asked for (`focusForProgram`) isn't told back to
  it as gaining or losing focus, as Wine's driver doesn't tell it
  (`causing_becomeKeyWindow`, `WineWindowHost.causingKeyWindow`): told,
  Iji's runner focused its other window in answer, its 1×1 owner and its
  game window taking key from each other 130 times a second, the title bar
  and the cursor flickering. Every window's key changes are logged at debug
  (`key to …`, `key from …`).
- Input methods only work in an app LaunchServices opened: a host exec'd
  from a shell, even inside an app bundle, gets every key swallowed.
- A drag waits on the program's answer as the plain driver does (0.1 s, 3 s,
  180 s for the drop), running the main loop meanwhile, since the answer
  comes through it.

Two things the wrapp turns on for a game that draws through cnc-ddraw
(`--wine.graphics=direct-draw`):

- `keepsPictureShape`: a window the player resizes keeps the shape the
  game gave it. cnc-ddraw fits its picture to the window, black around it
  (`maintas`), so any other shape only adds black. cnc-ddraw keeps its
  window at least its game's size only in `WM_SIZING`, so each step of the
  person's live resize is asked of the program, as the plain driver asks
  (`windowWillResize` → `QUERY_RESIZE_SIZE` → `WM_SIZING`, the edge as
  `WMSZ_*`), waiting up to 0.1 s for the answer (`askResizeSize`); a driver
  that lets one go unanswered isn't asked again. AppKit calls
  `windowWillResize` inside the main queue, which delivers every other
  message only once it returns, so the receive thread keeps the answer for
  the wait as well (`WineHostAnswers`): through the main queue, none could
  ever arrive in time. Without it Old Clock's
  window could be dragged smaller and snapped back once let go. A size the
  program puts back after a hand resize is still kept as the window's
  minimum from then on (`learnedMinimum`), for a driver that doesn't
  answer.
- `holdsCoveringWindows`: a window without a title bar covering its screen
  is held back until it stops covering it (or the game asks for
  fullscreen) and the game has drawn in it: a frame of a view in it, or, in
  a window with no view, a frame since it last changed size. cnc-ddraw's
  window starts that way, blank, for a second or more before it takes its
  size and title bar; shown, a white screen covered the menu bar and the
  Dock, and then the blank window it shrinks to flashed white and grew grey
  into its Space before the game drew. Held until drawn, what grows into the
  Space is the game's own first picture (Old Clock draws 0.3 s after it
  sets its mode). A view shown in it doesn't let it go while it covers the
  screen: cnc-ddraw attaches its view then. A picture that never comes lets
  it go after 5 s, with a warning. The loading window stays up meanwhile,
  and the host logs `covers the screen without a title bar: held back` and
  `held back until the game draws in it`.

And for a launch that arms cursor lock (`--wine.mouse=grab-early`),
`grabsPointerEarly`: the host does
[cursor lock](wine-in-process-helpers.md#cursor-lock)'s job, as the
helper's middle click would go to Wine's windows, which the game hasn't
got. It's the helper's rules: once the game's window is key and settled
(in its Space, if the game asks for one, or its frame still for a second),
a middle click, sent as the driver's event, while the game doesn't hold the
pointer (its clip set and its cursor hidden), every 2 s up to 15. Again
each time the app comes back or the window gets key back. It logs `Middle
click 1 so the game takes the pointer` and `The game holds the pointer,
after 1 middle click(s)`. Puppet control's state reports it (`cursor=`,
`cursorlock=`) and whether the window is in a Space (`native=`), from the
host, so WrappPuppeteer's first-click and fullscreen checks see a hosted
game as they see one in Wine's own windows.

The player's Quit reaches a hosted game as its own Quit would have: the
wrapp presses the launch's quit keys into its window (`--wine.quit-key`,
and `--wine.quit-confirm-key` for a second Quit within 10 s), as the quit
watch does for Wine's own windows, through `KeySequence.macKeyCode`'s
table, a copy of the helpers' `key_names.m`; without them it sends Wine's
quit request, which the game answers as a program on Windows would. Each
key goes to the game's largest window as it is when it's pressed, so keys
that close one screen after another (Encarta 97's Alt+F4s, Media Features,
then its home screen) each reach the one left; the close keys are pressed
the same way. The
wrapp then waits for the game to go, and a second Quit within 10 s that
the game hasn't acted on ends the session as before.

A wrapp takes its game's windows as its own whenever its Wine's version
`has:` `app-embedded` ([modules.md](modules.md#what-an-engine-has)), unless
the debug switch `SECOND_CHANCE_HOST_WINDOWS=0` (`sc --debug
no-host-windows`) says not to:
`GameConfig` names the service in the session's variables, and
`WineRuntime` starts it before the game (before Wine's desktop, or once
Steam has started) and turns `HostWindows` on for the game's program
alone, in its `AppDefaults`: a launcher that starts it, Steam or Big
Fish's Game Manager, keeps Wine's own windows, which the hidden windows
helper can still keep off the screen. The game's window then never belongs to another app:
the launcher waits for the first window shown in the wrapp
(`waitUntilShownInWrapp`, as for Basilisk II's Mac) rather than for one of
the game's process, and there's nothing to bring forward. Every bundle
passed its integration test this way before it became the default
(2026-11-21); no published Wine has it yet.

Puppet control still runs in the game's process, where its `audio` is,
but the game has no window there to capture or post to. When WrappPuppeteer
started the wrapp, the wrapp listens on `wine-host-<pid>.sock` beside the
game's socket (`WineHostPuppet`) and tells the game's helper of it
(`WINE_HOST_PUPPET`); the helper (`wine_host_screen.m`) asks it for the
game's biggest window's picture, which the wrapp captures of its own
window with ScreenCaptureKit (a process may capture its own windows with no
permission; the plan's capture from the shared picture wasn't needed) —
on its display, cropped to it, once WindowServer has refused it alone, as it
does Iji's game window, a child of GameMaker's 1×1 owner, and always for a
window with a title bar of its own in a fullscreen Space, which macOS 15
gives alone with its picture 44 points low — and
hands it the clicks and keys, which go to Wine as the driver's events,
never through the Mac's own pointer, with a pointer of the host's standing
in for the Mac's
([wine-in-process-helpers.md](wine-in-process-helpers.md#virtual-pointer));
in a scaled fullscreen both go through the scaling. If the game's windows turn out to be Wine's own after all (no
host answered), the helper gives puppet control back to them. `hello` names the
wrapp as the window's process (`shownby=`), as for Basilisk II's Mac. An
integration test runs a game this way whenever the bundle's Wine has the
driver; `TEST_RUNNER_SECOND_CHANCE_HOST_WINDOWS=0 sc test integration
<game>` passes the switch through xcodebuild to run it with Wine's own
windows.

### Metal views

A program drawing through Metal (DXMT's Direct3D 11, or Vulkan through
MoltenVK: DXVK, vkd3d) presents to a `CAMetalLayer`, not through a
surface the host is sent. A driver whose Wine has it offers
`WMH_FEATURE_VIEW_LAYERS` in its hello, and a host that takes it is sent
`view_layer` for such a view: the id of a Core Animation context the
program's process exports the layer with. The host shows it with a
`CALayerHost` (Core Animation's private class for another process's layer
tree, which Wine's own driver uses too) whose `contextId` is that id, as
the one sublayer of the view's layer (`WineWindowHost.showLayerTree`), so
it's placed, hidden, stacked over the window's own picture and older
views, clipped and scaled (a scaled fullscreen, a scaled window, a Space
change) as any view is. The remote layer's origin is its top left
(`isGeometryFlipped`), its bounds the view's size in points, sized again
whenever the view's frame changes. The program draws without a message
per frame, and Wine paces itself, so a view with a layer tree counts as
having its picture from then on: where the picture is (`pictureShown`,
which the pointer and the picture's shape go by), whether a held window
has been drawn in (`hasPicture`), and a resize waits for no frame. A new
`view_layer` for the view replaces the tree (the driver sends one at each
new swap chain: a resize, fullscreen); context 0, `view_destroy`,
`window_destroy` and the process's connection going end it.

The host takes the feature only where `CALayerHost` exists
(`canShowLayerTrees`; it logs when it doesn't), and the wrapp turns it
down under the debug switch `SECOND_CHANCE_VIEW_LAYERS=0` (`sc --debug
no-view-layers`): such a view then shows nothing, as before. On Wine's
side, `WINEMAC_HOST_NO_VIEW_LAYERS=1` keeps the driver from offering it.
A Wine that doesn't offer it shows nothing in a hosted Metal view, which
is why a program drawing so on one says `--wine.window-host=off`
([Direct3D 10 and 11](#direct3d-10-and-11)).

### The pointer

A program confines the pointer with `ClipCursor` (cnc-ddraw does, to its
picture, once it has the mouse) and hides the Mac's cursor to draw its own.
The host follows rules of its own for both (`PointerPolicy`, carried out by
`WineWindowHost.decidePointer` at every move, and every change of key, Space,
activation, clip or cursor):

- **In a window** the pointer is free, to leave the window as any Mac
  window's is. Over the window's content the program's cursor shows
  (cnc-ddraw's hidden one, so its own drawn cursor shows), anywhere else,
  its title bar included, the arrow: the host sets the cursor only when
  what it decides changes, so a title bar counted as the program's showed
  AppKit's arrow coming up from the picture but the hidden cursor coming
  down onto it from above. The
  program is still told the pointer is inside its clip (`reportedPoint`), so
  its own cursor waits at the edge while the real one is outside.
- **Fullscreen** (in a Space, or covering the screen), over the picture,
  it's held at the picture's left and right edges, the screen's whole height,
  so it always reaches the menu bar and title bar at the top and the Dock at
  the bottom. Over anything that isn't the program's window (the revealed
  menu bar, the Space's title bar, the Dock, another window:
  `NSWindow.windowNumber(at:)`, about 0.2 ms, which finds the menu bar's
  and the title bar's windows as soon as they show, so no bar's height is
  assumed) it's free and the arrow shows. Back over the picture, it's held again with the program's cursor.
  Once free, the bars beside the picture keep it free, with the arrow, until
  it reaches the picture.
- **The screen's top and bottom edges,** fullscreen, free the pointer but
  keep the program's cursor (`PointerPolicy.Under.edge`): macOS shows the
  menu bar and title bar, or the Dock, only for a pointer pushed against
  the screen's edge, which the hold would stop a row short of, and on a
  notched display a Space's window ends below the notch, where the menu
  bar is. The arrow waits until the bars or the Dock show and the pointer
  is over them. The Dock keeps a window along the bottom whether it shows
  or not, so the bottom row is an edge, not something else.
- **While the menu bar and title bar show,** the pointer stays free with
  the arrow, even below them: they stay a while after the pointer leaves
  them, and it's held again only once they've gone. They're told by
  AppKit's window holding the title bar in a Space
  (`NSToolbarFullScreenWindow`), which slides onto the screen below the menu
  bar as both show and back above it as both hide (`barsShown`), and its
  moves decide again.
- **Inactive, or the window not key,** nothing is held and the cursor is
  macOS's.
- **The program's warps** (`SetCursorPos`) are carried out only while the
  pointer is held, or over the window of a program that confines it nowhere
  (`warpsCarriedOut`). cnc-ddraw warps the pointer to its game's cursor on
  nearly every move, and its game's cursor stops short of the picture's
  right and bottom edges (Old Clock's by its cursor's size): carried out
  while the pointer was free, they put it back into Old Clock's window as it
  left by those edges, and back onto its picture from the menu bar. The
  first warp turned down in a run is logged at debug.
- **A drawing tablet** puts the pointer under its pen, so nothing holds it:
  not the confinement, not a warp, which the next move undoes (the pointer
  flickered between the two). Its warps aren't carried out (a move whose
  subtype is a tablet point, `tabletMoves`), and the program, told the
  pointer is inside its clip, keeps its cursor at the edge until the pen
  comes back. Wine's own fullscreen does the same
  ([in-process helpers](wine-in-process-helpers.md#where-the-pointer-is-held)).

A key window too small to show anything stands in for the program's biggest
one shown (`WineWindowHost.shownWindow(standingInFor:)`): the pointer is
decided for that one as if it were key, and the person's ⌃⌘F, which AppKit
sends to the key window, takes that one in or out of its Space. Iji's
runner focuses GameMaker's 1×1 owner window again and again, and it was key
most of the time Iji was fullscreen: the pointer was let go and held about
ten times a second, the arrow flickering over the picture, and ⌃⌘F
sometimes did nothing. A window that stops being key is decided for once
the window taking key has it, not as it hands over. The mouse confinement
still acts only while its own window is key, so with Iji it holds the
pointer only part of the time.

The hold is the window's mouse confinement (`-[NSWindow
setMouseConfinementRect:]`, undeclared, which Wine's own
`WineConfinementClipCursorHandler` uses): macOS keeps the pointer inside
and moves it back inwards at once, with no warping. Its rect is in the
window's coordinates and can't reach past the window. The arrow has to be
set: a cursor the program hid stays hidden over the revealed menu bar
otherwise (measured on macOS 26, 2026-11-26). The pointer's state is
logged at debug (`pointer held to x 320–2240`, `cursor shown: arrow`) and
puppet control's `pointer` reports it
([in-process helpers](wine-in-process-helpers.md#puppet-control)).

### The close button

A game saves only from its own menu, so the red button (or ⌘W) on one of
its own windows asks first: a sheet, "Quit (the game)?", saying to save from
the game's menu, with Cancel the default and a destructive Quit
(`WineWindowHost.onCloseRequested`, set by the wrapp's `WineRuntime`).
Quit presses the launch's `--wine.close-key`
([wrappfile.md](wrappfile.md)) into the window, for a program that ignores
its window closing (Iji's Alt+F4); without one the window is closed as
Windows would (`WineWindowHost.close`, `WM_CLOSE`), which the game answers
as it always has. A dialog (a window owned by a bigger one that's shown)
closes at once, as before; GameMaker's game window, owned by a 1×1 one,
asks. The sheet taking key isn't told to the program as its window losing
focus: White Wolf, told so, minimised itself, as a fullscreen Direct3D game
does when it's left.

A game's covering window, which has no title bar of its own, is given one
for its Space (`titledForSpace`): a title bar and close button over the
content (`.fullSizeContentView`), added just before the move into the Space
so the content never changes size and the program is told nothing, shown
with the menu bar as any Space's is, and taken off again as it leaves. It's
invisible while the window moves into or out of its Space (transparent, no
title or buttons), or it showed across the top of Iji's picture as it went. On
its way in, the menu bar and the Dock are hidden until the pointer comes for
them rather than hidden outright, as for a covering window outside a Space:
AppKit carries the app's options into the Space, where, hidden outright, no
menu bar or title bar ever came down over Phantom of Venice. Neither change
reaches the program as a frame (the options changing moved the window, and
Phantom, told so, stopped covering the screen on its way in), and the
window's content stays its whole frame (`contentRect(forFrameRect:)`, which
AppKit's takes the title bar off).

## Known faults

| Fault | Affects | Fixed in | What we do |
| ----- | ------- | -------- | ---------- |
| [WMI deadlock](#wmi-deadlock) | 9.3 to 10.4 | 10.5 (11.0 stable) | None needed on 11.x |
| [Big Fish's programs crash](#big-fishs-programs-crash-on-wine-11) | WineHQ's 11.21 under Rosetta | Our 11.22 builds | Big Fish runs on our 11.23 build |
| [Iji crashes at start](#iji-crashes-on-wine-11) | 11.6 onwards (WineHQ's) | Our 11.x builds | Iji runs on our 11.23 build |
| [DirectMusic's slow stop](#directmusics-slow-stop) | 10.0 | 11.2 | Iji runs on 11.x |
| [Allegro's exit hang](#allegros-exit-hang) | Every Wine so far | Not fixed | `WINE.PATCH keep-thread-handles` (Icy Tower) |
| [Steam's bootstrapper](#steams-bootstrapper) | Kegworks' Wine 9 (CX24) | 10.0_8 | Steam runs on our 11.23 build |
| [Armadillo under Rosetta](#armadillo-under-rosetta) | Every Wine (Rosetta's) | Our builds (`rosetta-fs-addr32`, `rosetta-softice-probes`) | Big Fish runs on our builds |
| [Direct3D not scaled](#direct3d-not-scaled-in-an-emulated-mode) | 10's Mac driver | 10.8 | Programs run on 11.x |
| [Direct3D zoomed](#direct3d-zoomed-in-an-emulated-mode) | 11.x (WineHQ's) | Our builds (`gl-backing-raw-size`) | Direct3D games run on our 11.23 build |
| [Direct3D 10 and 11](#direct3d-10-and-11) | Every Wine on a Mac (wined3d's 9_3) | Not fixed | `DO wine.dxmt` (or `wine.dxvk`), and `--wine.window-host=off` on a Wine without view layers (Key Fairy Demo) |
| [A fault as Rosetta delivers a signal](#a-fault-as-rosetta-delivers-a-signal) | Our builds before 11.23 build 3, under Rosetta | 11.23-macfixes.3 | Programs run on build 9, which has it |
| [DXVK in a program's folder](#dxvk-in-a-programs-folder) | Every Wine on a Mac (MoltenVK) | Not fixed | `DO wine.builtin-direct3d` (the Direct3D games' Steam editions) |
| [Cocoa's 5 s start](#cocoas-5-s-start) | Every Wine | Our builds (`cocoa-start-wait`) | Programs run on our builds |
| [Host events hours old](#host-events-hours-old) | Our 11.22 build 1's host mode | Our 11.23 build (`host-event-time`) | Programs run on 11.23; on 11.22 the host sends its times on Wine's ticks' clock |
| [A display unplugged](#a-display-unplugged) | Every Wine (WineHQ's master too) | Our 11.23 build | Programs run on 11.23 |
| [A mode bigger than the display](#a-mode-bigger-than-the-display) | Every Wine, as Windows | Our 11.23 build (a kept mode, scaled) | Programs run on 11.23 |
| [Sound and a changed output](#sound-and-a-changed-output) | Every Wine (WineHQ's master too) | 11.23-macfixes.4 | Programs run on build 9 |
| [A picture of a DirectDraw surface](#a-picture-of-a-directdraw-surface) | Every Wine (a stub that aborts) | 11.23-macfixes.5 | Programs run on build 9 |
| [Win16 under otvdm](#win16-under-otvdm): its DOS area, `PC_EXPLICIT` palettes | Every Wine (WineHQ's master too) | 11.23-macfixes.5 | Programs run on build 9 |
| [A pop-up white after a no-redraw resize](#win16-under-otvdm) | Every Wine (WineHQ's master too; Linux too) | 11.23-macfixes.6 (`win32u-noredraw-keep-surface-bits`) | Programs run on build 9 |
| [An 8-bit screen with no palette](#an-8-bit-screen-with-no-palette) | Our builds' `ColorDepth` 8 before build 7 | 11.23-macfixes.7 | Programs run on build 9 |
| [Steam's web helper deadlock](#steams-web-helper-deadlock) | Every Wine (WineHQ's master too) | 11.23-macfixes.9 (`ntdll-unixlib-load-no-suspend`) | Programs run on build 9; Steam's sign-in watch still looks for it and ends the web helper (`SteamWebHelperDeadlock`), for wrapps on older builds |
| [Rosetta stopping every thread](#rosetta-stopping-every-thread) | Every Wine under Rosetta | 11.23-macfixes.9 for starting programs and unloading libraries; loading one is not fixed | Programs run on build 9 |
| [A crash in one of macOS's threads](#a-crash-in-one-of-macoss-threads) | Every Wine (WineHQ's master too) | 11.23-macfixes.9 ends the program; the crash's cause isn't known | Programs run on build 9 |

### Steam's web helper deadlock

Steam sometimes sat at "Starting Steam" for good, its logs still being
written (SECOND-CHANCE-9 and -11, and three of about 25 Steam builds in an
integration run on 2026-12-06). It was put down to load at first, because it
happened on busy Macs, but it doesn't clear up when the load drops. It is a
lock cycle in `steamwebhelper.exe`, Steam's Chromium, which a diagnostics
bundle's `sample` of it shows:

1. The main thread (`CrBrowserMain`) is loading one of Wine's Unix
   libraries by name (`NtQueryVirtualMemory(MemoryWineLoadUnixLibByName)`
   → `load_unixlib_by_name` in `dlls/ntdll/unix/loader.c`: mmdevapi
   loading `winecoreaudio.so`), so it is inside `dlopen`, holding dyld's
   lock. Chromium's stack sampler (`StackSamplingProfiler`), which Steam
   has run since its client update of 2026-11-21, suspends it there:
   `SuspendThread` sends SIGUSR1, and Wine parks the thread in
   `usr1_handler` → `wait_suspend`, still holding dyld's lock.
2. The GPU thread (`Chrome_InProcGpuThread`) holds Wine's `virtual_mutex`
   (`load_builtin_unixlib` in `virtual.c`) and waits in `dlopen` for dyld's
   lock.
3. The sampler, before it resumes the main thread, asks about memory
   (`VirtualQuery` → `get_basic_memory_info`) and waits for
   `virtual_mutex`.

None of the three can move, however idle the Mac becomes. Load only makes
the window wider: the main thread has to be suspended while it is inside
dyld. `load_builtin_unixlib` keeps the suspend away while it holds
`virtual_mutex` (`server_enter_uninterrupted_section` blocks the signal);
`load_unixlib_by_name` leaves it open. The code is the same in WineHQ's
master.

Reproducing it took a stand-in for a starved Mac. Plain load didn't do it
in 9 launches of Secrets Can Kill Remastered through Steam (busy loops on
every core, at the priority that slows Wine). With a library in its place
that held dyld's lock for 20 s while `winecoreaudio.so` was added in the
main web helper, 4 of 13 launches deadlocked, with no load, in exactly the
pattern the reports show. None came unstuck after 60 to 120 s of an idle
Mac. Ending just that process (the web helper with no `--type=` among its
arguments) got Steam going: `steam.exe` started a new web helper 12 s later
and signed in 30 s after the kill, both times it was tried.

**What we do:** while Steam stays starting or connecting, its sign-in watch
has the web helper looked at 45 s in and every minute after
(`SteamSignInWatch.webHelperCheckAfter`). `SteamWebHelperDeadlock` samples
the main web helper twice, 5 s apart, as the sampler suspends threads for a
moment many times a second, and ends it only if both samples show the
cycle. The build and the wrapp both do this ([steam.md](steam.md#building)).
It reads the same as the diagnostics bundles of both 2.x reports, and finds
nothing in any other sample of a web helper we have.

Nothing about the cycle is Steam's. Only mmdevapi loads a Unix library by
name, so the window is when any program first opens sound (or closes it);
what's rarer is a thread of the same program suspending that one then and
waiting on dyld's lock or `virtual_mutex` before it resumes it: Chromium's
sampler (Steam, and maybe Big Fish's Game Manager), a garbage collector
that stops the world (.NET, Mono, Java), or a crash reporter writing a
minidump. Old DirectDraw games suspend no threads. So every diagnostics
bundle's samples are read for it too, whatever the program
([wrapp-launch.md](wrapp-launch.md#diagnostics-bundles)).

**The fix:** keep the suspend away across `load_unixlib_by_name`'s
`dlopen`, the `dlsym` after it and the `dlclose` when that fails, and across
`MemoryWineUnloadUnixLib`'s `dlclose`, as `load_builtin_unixlib` does. The
suspend then waits until dyld's lock is free. The library's own init still
runs with signals open, as there dyld's lock isn't held. The wine-mac-builds
patch is `ntdll-unixlib-load-no-suspend`, in builds from 11.23-macfixes.9, and
it's a candidate for WineHQ. On a quick build with it, the same 20 s hold
deadlocked none of 16 launches (12 with no load, 4 with every core busy),
where it had deadlocked 8 of 18 on build 4 (2026-12-12).

### Rosetta stopping every thread

Some calls make Rosetta stop every other thread of an Intel program first:
`fork`, `dlclose`, and the first `dlopen` of a library. It suspends each
thread, and one it catches in the middle of its own work it lets go and
tries again. On a Mac with every core busy, a background thread may get no
CPU time at all, so it never reaches a place it can be stopped, and the
caller spins for minutes. It was met in integration runs building four games
at once (2026-12), at load averages of several hundred:

- **Starting a program.** Wine forked twice for each. Big Fish's Game
  Manager froze for 5 to 15 minutes starting its downloader or installer.
  From build 9 Wine uses `posix_spawn`, which waits for nobody
  (`ntdll-rosetta-posix-spawn`).
- **Freeing a DLL.** Wine unloaded the DLL's Unix library with `dlclose`,
  holding locks that memory and the loader need, so the whole program
  stopped. Steam's main thread span for over two minutes and two installs
  failed. From build 9 the library stays loaded under Rosetta
  (`ntdll-rosetta-keep-unixlibs`). That the library was `winevulkan.so` is
  inferred: it was missing from both programs' lists.
- **Loading a library for the first time** still waits. Nothing fixes it,
  and no failure has been put down to it.

The wrapp itself met the same thing in its own process, so it runs natively
([wrapp-build.md](wrapp-build.md#before-any-build-rosetta)).

### A crash in one of macOS's threads

macOS's frameworks start threads of their own inside a program. When one
crashes, Wine tries to end the program, but the thread has no connection to
wineserver, so that faulted too, and the program stayed up without the
thread, any lock it held still taken. Steam hung like that installing
Thornton Hall (2026-12-24): a thread that hears that the disk's purgeable
space changed crashed in `objc_release`, and Steam's next two questions
about free space never came back. Its log had two `Exception c0000005 in
system thread` lines, 63 s before Steam said its main loop had stalled.

From build 9 Wine ends the program at once and logs the thread's stack,
`err:seh:log_system_thread_stack` (`ntdll-system-thread-fault-exit`). The
stack is addresses, which can be named only until the Mac restarts. Why the
thread crashed isn't known: it was seen once, with the disk nearly full,
and Intel and arm64 programs given thousands of the same notices never
crashed. The fix hasn't been seen at work in Steam yet.

### WMI deadlock

Wine's WMI (`dlls/wbemprox`) gave each table a lock in 9.3 ("wbemprox:
Protect tables with a critical section") and held it from `grab_table` to
`release_table`: for as long as a query's results were open, not just while
they were filled in. Two threads of one program querying the same class
could then deadlock, where Windows never blocks. Wine 10.5 took the lock away
("wbemprox: Get rid of the per-table lock", b93bee1a, [Wine bug
56859](https://bugs.winehq.org/show_bug.cgi?id=56859), an installer that
hung the same way).

Big Fish's DRM did it while starting a free trial, on about one launch in
five (2026-11-13 and -14). Its sign: Wine CPU drops to nothing a minute or
so in, and the log has

```text
err:sync:RtlpWaitForCriticalSection section … "…/dlls/wbemprox/builtin.c: table.cs" wait timed out in thread …, blocked by …
```

after which the DRM's launcher and `gmActivator` exit without starting the
game, leaving the Game Manager waiting. A bought game's launch, which has no
`gmActivator`, hasn't been seen to hit it. Pressing Play Now again in the
same session didn't help; until 2026-12 a trial's wrapp ended the session
and started it again in a fresh one. Big Fish now runs on 11.22, which has
the fix, and the restart is gone: a trial whose DRM ends without the game
is a failure to find the cause of ([big-fish.md](big-fish.md#testing)).

### Big Fish's programs crash on Wine 11

Tried 2026-11-14 with the Big Fish module on 11.21: the Game Manager
(`bfgclient.exe`, a Chromium app) crashed seconds after it started, every
time, with

```text
err:seh:call_seh_handlers invalid frame 0000000004E5F484 (0000000103292000-000000010338FD20)
err:seh:NtRaiseException Exception frame is not in stack limits => unable to dispatch exception.
```

just after its GPU set-up failed: Wine checked a 32-bit stack frame against
the 64-bit stack's limits. Starting it with `--disable-gpu
--disable-gpu-compositing` got its page up, but the DRM it started then
crashed the same way, and with `virtual_setup_exception stack overflow …
addr 0x7bf9e9ea`, in ntdll's own range. The Rosetta patch to the 32-bit
`ntdll` was in place, as on 10.0_8. Not yet known: whether 11.0 behaves the
same, which change in 11 brought it, and whether the patch's hand-over to
Wine's dispatcher (`NtContinue`) is part of it. Our 11.22 builds, which
handle Rosetta's faults in Wine itself rather than through that patch, run
the Game Manager and the DRM, and Big Fish runs on them.

### Iji crashes on Wine 11

Every Wine 11 from 11.6 crashes Iji at start, with a stack overflow in its
exception handlers; 11.0 runs it, but loads it for minutes (the slow stop
below). Our builds' fix for Rosetta in `wow64cpu` stops the crash, so Iji
runs on our 11.22 build.

### DirectMusic's slow stop

Wine 10's synthesiser sink (`dlls/dmsynth/synthsink.c`) waits, as it stops,
until everything written has played, about 1.5 s each time; a Game Maker 7
game stops one per sound, and Iji sat on its loading screen for six minutes.
Wine 11.2 rewrote the sink to wait only for its write latency, so a program
that needs it runs on 11.x.

### Allegro's exit hang

Not a fault of one version: Allegro 4 waits on a thread handle that msvcrt's
`_endthread` has already closed, as on Windows, and on Wine the freed value
can be handed to something else first, so the game hangs as it exits (Icy
Tower, about 3 exits in 11 on macOS 26). `keep-thread-handles`
([modules.md](modules.md#the-wine-modules-patches)) keeps the handle open.
A Wine update of the wrapp drops the patch.

### Steam's bootstrapper

On Kegworks' Wine 9 (`WS12WineCX24.0.7`, what wrapps had before 10.0_8),
Steam's 32-bit bootstrapper exited during its first update. On 10.0_8 it
updates to the 64-bit client and signs in ([steam.md](steam.md)).

### Armadillo under Rosetta

Rosetta 2, not Wine: it faults on an `fs:` access with the `0x67` prefix,
and Wine on macOS runs 32-bit code in a segment Armadillo takes for Windows
9x. Our builds deal with both in Wine itself (`rosetta-fs-addr32` and
`rosetta-softice-probes`); a Wine without them runs no Armadillo-wrapped
program ([big-fish.md](big-fish.md#armadillo-under-rosetta)).

### Direct3D not scaled in an emulated mode

With `EmulateModeset` on (a 4:3 mode on a display that lacks it), Wine 10's
Mac driver scales a program's windows but not what Direct3D draws in them.
From 10.8 Wine scales it itself, but WineHQ's 11.x gets it wrong (next). The
wrapp's mode scaling helper did it until 2026-11, while Direct3D games ran on
10.0_8.

### Direct3D zoomed in an emulated mode

On WineHQ's 11.x (11.21 checked, 2026-11-15), a Direct3D game in an emulated
mode is shown zoomed into the bottom-left of its picture: The White Wolf of
Icicle Creek's 800x600 on a 2560x1440 display showed its bottom-left 800x600
at 2.4 times. win32u draws the game into a framebuffer of the mode's size and
stretches it to the display's on each present (`framebuffer_surface`, which
logs `Using experimental framebuffer OpenGL surface`), while the Mac driver
has sized the window's OpenGL surface to the mode's, so the stretched picture
overflows it. The helper can't put it right from outside. Wine's X11 driver
sizes the surface to the display; a Mac driver fix that does the same makes
White Wolf pass, and our builds have it (`gl-backing-raw-size`), so the
Direct3D games run on them.

### Host events hours old

The protocol gives an event's time on `-[NSEvent timestamp]`'s clock, which
stops while the Mac sleeps; Wine's ticks don't. The plain Mac driver turns
one into the other (`-[WineApplicationController ticksForEventTime:]`), but
the host mode of our 11.22 build 1 took the time as ticks as it was, so on a
Mac that had slept since it started, every click, key and move the host
sent reached the program as many hours old (`time … (11178720 ticks ago)`
in a `+cursor` trace, on a laptop that had slept 3.1 hours). Back from being
switched away from, a hosted Nancy Drew game ignored every click, as from
before it had focus (2026-12-01); a Mac that never sleeps never showed it.
Until the Wine has `host-event-time`, the host sends its times on the clock
that goes on through sleep (`WineWindowHost.timesOnTickClock`), working the
difference out for each event, so a sleep while a game runs is covered too.

### DXVK in a program's folder

Her Interactive's Steam releases of the Direct3D Nancy Drew games ship DXVK
2.5.3 as `d3d9.dll` beside the game, and Wine loads a DLL in the program's
folder before its own. DXVK draws through Vulkan, which on a Mac is MoltenVK,
and there it can't create its device (`DxvkAdapter: Failed to create
device`, after MoltenVK's `Metal does not support buffer robustness`), so
the game quit a second after it started (seen on our 11.22 builds,
2026-11-18 to -20; four games of four the test account owns). Their discs
have no such file and run on Wine's own Direct3D. So their Steam stages run
`DO wine.builtin-direct3d`, which sets Wine's own `d3d8`, `d3d9`,
`d3d10core`, `d3d11` and `dxgi` first for the whole prefix.

### Direct3D 10 and 11

Wine's own Direct3D (wined3d) offers at most feature level 9_3 on a Mac,
whichever renderer it uses: through MoltenVK (its Vulkan renderer, the
default for Direct3D 10 and 11) it lacks geometry shaders, pipeline
statistics queries and cull distances, and through macOS's OpenGL 4.1
`ARB_polygon_offset_clamp`; every level from 10_0 needs them
(`adapter_vk.c`, `adapter_gl.c`). A program that asks for 10_0 or more
can't make its device: `wined3d_select_feature_level None of the requested
D3D feature levels is supported` (`+d3d11,+dxgi,warn+d3d`), and Unity
2021's player, which asks for 11_1 down to 10_0, says "Failed to initialize
graphics… DirectX 11" (Key Fairy Demo, on our 11.23 build, 2026-12-03).

DXMT (3Shain's, 0.80) gets 11_0 through Metal: `DO wine.dxmt` puts its
release in the app's `SharedSupport/dxmt/`, laid out as Wine's own DLLs are,
and the app's Wine sets `WINEDLLPATH_DXMT` to it whenever it's there
(`Wine.dxmtVariables`). Our builds look up the names their stubs hold in
system32 (`d3d11`, `d3d10core`, `dxgi`, `winemetal`) on that path first
(wine-mac-binaries' `renderer-dll-paths`, `winemetal-stub`). Beside the
program its DLLs don't work: without an override Wine loads its own, and
with one `winemetal.dll` loses its Unix half, `winemetal.so`. 0.80 is its
last MIT release; later ones are LGPL. For Key Fairy Demo it took about
1.2 ms of GPU time a frame and 1.1 GB, where DXVK-macOS took 3.0 ms and
1.5 GB (Metal HUD, 2026-12-03), so the bundle uses it.

Gcenx's DXVK-macOS (1.10.3, a fork of DXVK made for MoltenVK) gets 11_0 too, where
DXVK's own releases can't make a device at all ([above](#dxvk-in-a-programs-folder)):
`DO wine.dxvk --into=<the program's folder>` puts its 64-bit `d3d11.dll` and
`d3d10core.dll` beside the program. Both draw into a `CAMetalLayer` (DXMT
itself, DXVK through MoltenVK), not a surface the window host is sent, so
on a Wine whose driver doesn't offer view layers the program's window stays
black in the wrapp's: its launch says `--wine.window-host=off`
([wrappfile.md](wrappfile.md#the-launch-volumes-and-app)), keeping its
windows Wine's own. The host shows such a view's layer tree where the
driver offers it ([Metal views](#metal-views)): `11.23-macfixes.3` does
(`view_layer`), and Key Fairy and its demo run on it, in the wrapp's
window, with no `--wine.window-host=off` (a preview version of the wine
module, which only they name until every program's integration test has
run on it). The DLLs go once our builds carry a Direct3D 11 of their own
(DXMT).

### A fault as Rosetta delivers a signal

Under Rosetta, a signal (a GC's thread suspend, `GetThreadContext`, an APC
through `SIGUSR1`) that arrives just as an instruction faults is set up
first, and the `SIGSEGV` then comes with that signal's frame as its
context: `rip` at `_sigtramp`'s entry, `rsp` at the top of the signal stack.
Wine took that for a fault on the signal stack, logged `nested exception on
signal stack` and ended the thread, which leaves no crash: the game's
picture just stops. A program that faults often makes it likely: Key
Fairy's Unity throws a `NullReferenceException` (a handled null read) every
frame while a game controller is connected, and on `11.23-macfixes.1` its
game thread died within seconds of play, with the controller on USB or
Bluetooth, msync on or off, and Wine's controller driver off (2026-12-04).
`11.23-macfixes.3` fixes it (wine-mac-binaries'
`ntdll-rosetta-fault-at-signal-delivery`: the fault is let go, and the
instruction faults again with its own context once the signal is handled;
regression test `veh-null-storm`). Key Fairy with a controller: 4 of 4
four-minute runs on the fix, where build 1 died after 23 s.

### A display unplugged

Three faults meet a program whose display is unplugged, all fixed in our
11.23 build (build 1, 2026-12-03; checked on its trial builds 2026-12-02
and -03):

- `win32u-registry-open-link`: win32u's `reg_create_key` drops
  `REG_OPTION_OPEN_LINK`, so the link `HKCC\…\Control\Video\{guid}\0000`
  can't be pointed at another display and goes on naming the one that went
  (`MonitorID0`). Win32 then has no monitor (`find_monitor_from_path Failed
  to find monitor`) and falls back to a 1024x768 screen.
- `win32u-emulated-mode-follows-display`: with `EmulateModeset`, win32u
  keeps each display's emulated mode, position and size, as it was first
  seen. A display that moves keeps its old place (an external one stayed at
  2560,0 as the only, primary monitor), and one that changes size keeps its
  old one: a MacBook's display, first seen at its full 1512x982 and then
  reported below its notch at 1512x945, had every window scaled by 945/982.
  Now a mode no program chose follows the display; one a program chose keeps
  its size and takes the new position.
- `winemac-screen-params-refresh`: as the display goes, `NSScreen` read off
  the main thread still has it, after CoreGraphics no longer does; the Mac
  driver looks again when AppKit posts its change.

The window host has faults of its own there, fixed in it: see
[a program's windows](#a-programs-windows-in-the-wrapps-own), on a Space
whose display goes.

### A mode bigger than the display

Fixed in our 11.23 build by keeping the mode (`win32u-kept-display-mode`),
for a Wine with `EmulateModeset` on, as every prefix of ours has; with it
off, nothing changes. Before a display change, win32u keeps the modes the
displays had (up to 8, in the volatile key
`HKLM\System\CurrentControlSet\Control\WineKeptDisplayModes`, logged
`keeping …` in `+system`), and a mode a program asks for that the display
left doesn't list is accepted if it's one of them (`using kept mode …`) and
scaled to fit, as any emulated mode is. More than that, when the primary
display goes and the new primary's mode differs, win32u switches it to the
one the primary had at once (`primary display removed: switching to …`),
sending `WM_DISPLAYCHANGE`, rather than waiting for the game's next reset;
the restorer puts the mode back when the program ends. So the game's
picture is scaled to the display it's moved to straight away. Checked with
a virtual 2560x1440 display made main and taken away, the other display at
1920x1080 (2026-12-03): Secrets Can Kill Remastered, White Wolf,
Bioscopia, Webmaster and Iji carried on under the window host with their
picture right (Iji's by its log), as did Secrets Can Kill with a second
display smaller than the kept mode left; with Wine's own windows it
carried on too. Direct3D then logs `wined3d_restore_display_modes Failed to read
the current display mode` for the display that went as the game is
switched away from and back to: wined3d's list of outputs from the
device's creation is never refreshed. Nothing comes of it.

What happened before: when a Direct3D 9 game's device is lost (wined3d marks it so when the game
loses focus while fullscreen, and Wine's own Mac driver reports a loss of
focus as the game's display goes), the game resets it
(`IDirect3DDevice9::Reset`) with the present parameters it chose at the
start, its fullscreen mode included. A game that chose the desktop's
resolution, started on a big display that's then unplugged, asks for a mode
the display left can't show: Wine refuses it, as Windows would
(`NtUserChangeDisplaySettings … returned -2`; `EnumDisplaySettings` lists
only modes that fit), and a game with no fallback quits. Under the window
host no loss of focus reaches it as its display goes, so it carries on with
its picture cropped, and quits at its first loss of focus after. Windows
tells a program its display changed (`WM_DISPLAYCHANGE`, a lost device),
but nothing makes it pick a mode again. Secrets Can Kill Remastered met it
(its bundle's notes).

### Cocoa's 5 s start

Wine gives a program's main thread 5 s to start Cocoa, which a fully loaded
Mac runs out, leaving the program with no display driver for good. Our
builds wait as long as it takes (`cocoa-start-wait`); on another Wine, the
wrapp starts the game afresh once, then says it couldn't start.

### Win16 under otvdm

Wine's own support for 16-bit Windows programs doesn't run under Rosetta 2,
which refuses the LDT call it makes (WineHQ bug 59042). [otvdm](https://github.com/otya128/winevdm)
(winevdm) runs them inside Wine all the same, emulating the 16-bit CPU, with
its own 16-bit DLLs made native (`DllOverrides`) so Wine's builtin ones don't
shadow them. The Way Things Work (DK, 1995) runs this way. It met three
faults of Wine's, none of them the Mac's:

- **otvdm's DOS area.** otvdm asks for its DOS memory at address 1, and
  Wine's DOS area there overran its list of memory areas, so every later
  allocation failed and the program didn't start. Fixed in build 5
  (`ntdll-mem-area-end-at-null`, `ntdll-dos-area-size`); before it, a
  one-byte patch to otvdm's `krnl386.exe16` asked for the memory anywhere.
- **`PC_EXPLICIT` palette entries.** A palette entry can name one of the
  system's static colours by its index rather than give its colour; Wine
  ignored the flag and drew the index as a colour, reds where whites and
  greys belonged. Fixed in build 5 (`win32u-palette-explicit-entries`);
  before it, the program's palette was rewritten with the colours
  themselves.
- **A no-redraw resize across a surface step.** Wine rounds a top-level
  window's surface up to a multiple of 128 pixels (`get_surface_rect`). A
  resize with `SWP_NOREDRAW` that changes that size replaces the surface
  without copying the picture across (`calc_ncsize` empties the valid rects
  for it, so `apply_window_pos` skips `move_window_bits_surface`), and asks
  for no repaint, so the window comes up white. The Way Things Work shrinks
  its pop-ups by 4 pixels twice for their drop shadow and grows them back
  that way: one whose width or height is 1–4 over a multiple of 128 was
  white, about 1 in 8. Fixed in build 6
  (`win32u-noredraw-keep-surface-bits`): the old surface's pixels are
  copied into the new one. A `+win` trace shows it: `window_surface_create`
  with no `move_window_bits_surface` after it.

What otvdm doesn't change is how a Windows 3.x program behaves: The Way
Things Work stops and rewinds its animations and sound when it loses focus,
as it did on Windows 3.1 (`--wine.focus=keep`, [the window
host](#a-programs-windows-in-the-wrapps-own)).

The Lost Mind of Dr. Brain (Sierra, 1995) runs the same way, from its CD on
a CD drive, and needs more of otvdm than its release has:

- **A 256-colour screen.** The program won't start without one ("requires
  support for 256 colors"). otvdm gives a program its 8-bit mode only when it
  has the `256COLOR` compatibility layer, which it reads from
  `HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers`,
  by the program's path, or for one on a CD drive by a value named
  `SIGN.MEDIA=<hash> <name>` (`krnl386/compat.c`), the hash folding together
  the sizes of the drive's first nine files in the order Windows lists them.
  The bundle writes the value its disc has, so the disc must be as it is
  (a `.windows-label` file on the drive would be the first file and change
  the hash). `DIBPalette=1` in `otvdm.ini` then has otvdm emulate the palette.
- **A palette the program only erases on.** With `DIBPalette`, otvdm 0.9.0
  asks the program to repaint at every step of a palette change, and this
  program only clears there, so its scenes draw black but for what animates
  (otvdm issue 1114). Pull request 1636 to otvdm, an 8-bit palette shadow
  with the screen read back from it, fixes it; the bundle uses otvdm's own
  CI build of the pull request, pinned by its hash, until a release has it.
  AppVeyor deletes its builds after a while, so the zip is kept, with the
  source it was built from (winevdm commit `5b9081d8`), in the
  `wine-mac-builds` package registry as `otvdm`.
  The same change adds `WindowedFullscreen=1`, which turns the program's
  borderless 640x480 popup into a titled window of that size, which the
  window host can take into a Space and scale.

### An 8-bit screen with no palette

A program told by `ColorDepth` 8 (`AppDefaults\<exe>\Mac Driver`) that the
screen has 8 bits a pixel, or given an 8-bit emulated display mode, saw 8
bits but no palette: `GetDeviceCaps` gave no `RC_PALETTE` in `RASTERCAPS` and
`SIZEPALETTE` 0, which an 8-bit Windows screen never does. Macromedia
Director 6 installs a movie's palettes only on a palette device, so I SPY
Spooky Mansion filled its one palette with Director's default at start and
drew every 8-bit picture through it: pink, yellow and green noise on every
screen. From build 7, `ColorDepth` 8 makes the screen a palette device
(`RC_PALETTE`, `SIZEPALETTE` 256, `NUMRESERVED` 20, `NUMCOLORS` 20), and the
game's own palettes come through. The emulated mode alone still isn't one:
a program that needs it sets `ColorDepth` 8 as well
([its notes](../Bundles/scholastic/i-spy-spooky-mansion/notes/spooky-mansion-under-wine.md)).

### Sound and a changed output

Before our 11.23 build 4, a program's sound kept playing through the output
that was the Mac's default when the program opened it. Connecting earbuds,
or choosing another output in Control Centre, moved every other app's sound
but not the program's, until it was started again: a player reported a
Nancy Drew game playing only through the laptop's speakers with earbuds in.
Wine's Core Audio driver (`dlls/winecoreaudio.drv/coreaudio.c`) read
`kAudioHardwarePropertyDefaultOutputDevice` once, to say which endpoint was
the default, fixed each stream's AudioUnit to that device
(`kAudioOutputUnitProperty_CurrentDevice`), and never listened for the
default changing; mmdevapi's own notice of a new default watches only
Wine's registry (`HKCU\Software\Wine\Drivers\<driver>\DefaultOutput`), and
moves no open stream either.

Build 4 (`winecoreaudio-follow-default-device`) makes the endpoint mmdevapi
lists as the default stand for the Mac's default as it is: a listener on
`kAudioHardwarePropertyDefaultOutputDevice` moves each stream opened on it
to the new device, with a new AudioUnit swapped in between stopping the old
one and starting the new, its buffer and position kept, and reading the
default when it acts, so a burst of changes ends on the last. A stream a
program opened on a particular device stays there. Capture streams start on
the current default input but aren't moved, and programs aren't told
(`IMMNotificationClient`).

It was reproduced and checked in a Screen Slots slot (2026-12-05) with
Secrets Can Kill Remastered, a DirectSound game: `screen-slots
sound-outputs switch` changes the Mac's output (the person is asked, as it
moves theirs too), and `screen-slots wait-for … --until '{"sound":
{"device": "<output>"}}'` waits until the program's sound reaches it. On
build 1 the game's sound stayed on the speakers through four switches; on
build 4 it followed each within a second, still playing.

### A picture of a DirectDraw surface

Wine's gdiplus had `GdipCreateBitmapFromDirectDrawSurface` as a stub, and a
program that called it was stopped (`Call from … to unimplemented function
gdiplus.dll.GdipCreateBitmapFromDirectDrawSurface, aborting`). Kapu Cave
calls it in its end-game award scenes, each of which saves a picture of the
screen (`AT_MAKE_SCREEN_FILE`), so a player who had finished the game saw
it quit at the awards. Saving, the journal and the inventory never call it.

Our 11.23 build 5 (`gdiplus-bitmap-from-ddraw-surface`) makes the bitmap
from the surface's pixels. It was checked from a save at the first award
scene: on build 4 the game quit there; on build 5 four award scenes drew,
their pictures were written, and the game quit cleanly
([Kapu Cave's notes](../Bundles/nancy-drew/kapu-cave/notes/award-scenes.md)).
Kapu Cave ran on build 5 alone until every program moved to build 9.
