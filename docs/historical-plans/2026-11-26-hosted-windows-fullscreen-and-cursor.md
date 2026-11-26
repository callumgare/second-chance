# Plan: hosted game windows, fullscreen and the cursor

Status: done 2026-11-26. Phases 1–4 in 9b1650b0, Phase 6 (the close button)
in ed0b9341, Phase 5 (start and quit) in 7f330d3d, Iji's fullscreen in
6adf0854, the end-to-end checks in b7155133. What changed from the plan as
it was carried out is at the end, in "How it turned out".

The user's spec was a note of theirs, kept outside the repo. The rest
comes from their notes on test wrapps they tried (2026-11-26). The
scope is games whose windows the wrapp shows itself (the window host:
`WineWindowHost`, `WineProgramWindow`). That's every Wine game in the draft
builds, Webmaster included, since it's on 11.22-macfixes there. Wine's own
windows (the published Wine 10 builds, `SECOND_CHANCE_HOST_WINDOWS=0`) keep
what `fullscreen_cursor_clip.m` gives them (68b59705) and get nothing more
here. ScummVM, DOSBox and Basilisk II are their own windows and are out of
scope.

## What the user asked for

Cursor (the spec):

- **S1, in a window:** the pointer moves in and out freely. Outside, the
  Mac cursor shows. Over the window, the Mac cursor is hidden and the game's
  cursor shows and follows it.
- **S2, in fullscreen, over the picture:** the Mac cursor never shows. The
  pointer is held at the picture's left and right edges, as at a display's
  edge: moving further does nothing, and moving back moves inwards at once.
- **S3, in fullscreen, up and down:** it can always reach the top and
  bottom (within the picture's sides), to bring up the menu bar, the title
  bar and the Dock.
- **S4, in fullscreen, over anything that isn't the picture** (menu bar,
  title bar, Dock, a notification, a dialog): the Mac cursor shows and the
  sides aren't held. Back over the picture, it hides and is held again.
- **S5, the bars beside the picture** (agreed): once the pointer is free,
  a bar keeps it free until it reaches the picture.
- **S6:** going in and out of fullscreen switches between the two sets of
  behaviour seamlessly.

Other notes:

- **N1, Old Clock, cursor frozen until the first click.** Cursor lock's
  middle click only reaches Wine's own windows, so with hosted windows
  nothing gets cnc-ddraw to take the mouse. WrappPuppeteer's first-click
  check reads the lock from Wine's controller too, so it can't see it
  either.
- **N2, White Wolf, Webmaster and Iji's Enter don't open in a Space.** The
  host leaves a borderless window that covers the screen as it is ("fullscreen
  already"). With Wine's own windows the native fullscreen helper would have
  put it in a Space.
- **N3, Old Clock's start.** The whole screen flashes black, then a small
  grey window animates into its Space while a black square fades in over it,
  then the Her logo. Wanted: the window shows the game's first frame and
  that frame grows into the Space.
- **N4, Old Clock's quit.** The window coming out of its Space shows the
  picture in its right half, at full size, over grey.
- **N5, the red button on every hosted game** opens a dialog: save from the
  game's own menu first, with Cancel and a destructive Quit. Quit does what
  the red button does today (asks the program to close). For Iji, which
  ignores that, Quit presses Alt+F4.

## Phase 0: experiments, to settle what's unknown

Each ends with a short note in this plan and in implementation-notes. Where
an answer rules something out, the plan changes before any code.

- **E1, what's under the pointer.** Over a game in a fullscreen Space, does
  `NSWindow.windowNumber(at:belowWindowWithWindowNumber:)` report the menu
  bar, the Space's title bar, the Dock, a notification banner and another
  app's dialog (`osascript display dialog`) as windows that aren't the game's?
  If not, try `CGWindowListCopyWindowInfo` (on-screen windows with their
  layer and bounds, which need no Screen Recording), cached and refreshed
  on change. Measure each call's cost at mouse-move rates.
- **E2, how to hold the pointer.** Compare the host's warp-back (`confine()`,
  `CGWarpMouseCursorPosition`) with window confinement
  (`-[NSWindow setMouseConfinementRect:]`, which Wine's
  `WineConfinementClipCursorHandler` uses): does each stop at the edge and
  move inwards at once on reversing (S2), without jitter, on a Mac's console
  and in a Screen Slots slot?
- **E3, can a test drive the real pointer?** In a slot the test-session
  pointer was pinned and warps did nothing (ab08115a), and WrappPuppeteer
  can't post events without Accessibility. So: do Screen Slots' `act`
  moves reach the app as real mouse moves (with deltas), and do E2's holds
  act on them? If not, can WrappPuppeteer be given Accessibility in the test
  logins only (`CGEventPost`), and does a hold act on those? This decides
  where the end-to-end pointer tests run (Phase 7).
- **E4, events over other UI.** While the app is active and the pointer is
  over the menu bar or the Dock, does the app still get mouse moves (local
  monitor), or does it need a global monitor (mouse events need no
  permission there)? Needed to notice the pointer coming back.
- **E5, the cursor over the menu bar.** Does `NSCursor.arrow.set()` (or
  `unhide`) show the arrow over the menu bar and title bar after the game
  hid it, and stay shown there?
- **E6, cnc-ddraw's clip.** In a Space, does cnc-ddraw clip to the picture
  (with `maintas`) or to the whole window? S2 needs the picture's edges. If
  it clips the window, the host works the picture out from the shape it
  already keeps (`keepsPictureShape`) and the window's content.
- **E7, N3's black flash and grey window.** Record frames of Old Clock's
  start, then compare host log lines (shown, frame_ready, views, fullscreen
  toggles) to find what draws the black and the grey.

### Phase 0 results (2026-11-26, a Screen Slots slot, PointerLab and Old Clock)

- **E1, what's under the pointer: yes, and cheap.**
  `NSWindow.windowNumber(at:belowWindowWithWindowNumber: 0)` takes about
  0.2 ms. In and out of a Space it names:
  - the revealed menu bar: Window Server, layer 24, "Menubar";
  - the Dock: layer 20;
  - a Space's title bar: a window of the app's own, but not the program's
    window.

  So "over the picture" means the program's window is under the pointer and
  the point is inside the picture. A notification banner couldn't be made in
  a slot. It would be another process's window, so the same test covers it.
  Another app's dialog takes the app out of its Space and makes it inactive,
  so R7 covers it.
- **E2, how to hold the pointer: untestable in a slot.** Neither
  `setMouseConfinementRect:` (set and read back correctly) nor a warp acts
  on a slot's pointer moves. Choice: window confinement, Wine's own default
  (`WineConfinementClipCursorHandler`), with no warping and so no jitter.
  The warp-back stays as a fallback if the selector is missing. That it
  stops at the edge and moves back at once (S2) is checked by the user on
  their own Mac once built.
- **E3, can a test drive the real pointer: partly.**
  - Screen Slots' moves (`screen-slots act --points`, from outside the slot)
    put the pointer at absolute positions. The app gets them as real moves,
    and they bring up the menu bar and title bar at the top.
  - Confinement doesn't act on them.
  - A warp in a slot sends the pointer to (10, 10).
  - Events posted from inside the slot need Accessibility.

  So the end-to-end pointer tests run from here: Screen Slots moves the
  pointer, and the wrapp is asked for its state, not the pointer's position.
  Gaps for Screen Slots were noted for its own work.
- **E4, events over other UI: no global monitor needed.** While the app is
  active, its local monitor gets every move over the menu bar and Dock.
- **E5, the cursor: must be set.** A hidden cursor stays hidden over the
  revealed menu bar (the user's report). `NSCursor.arrow.set()` there shows
  the arrow along the menu bar, and the view's `cursorUpdate` hides it again
  back over the window. `NSCursor.currentSystem` tells the true cursor
  (1×1 hidden, the arrow's image). Screen Slots' screenshots draw their own
  pointer marker, so they can't show it, but the wrapp can report it.
- **E6, cnc-ddraw's clip is the picture.** In a Space on 2560×1440, once
  cnc-ddraw has the mouse it clips to x 320, width 1920, the full height:
  exactly the picture. Before that it clips the screen-sized window, then
  nothing. A middle click through the host made it take the mouse
  (cursor hidden, clip set). That's Phase 3's mechanism, confirmed.
- **E7, Old Clock's start.**
  - The black flash: the held window was let go at 32.267 while it still
    covered the screen, probably when cnc-ddraw attached its view. For about
    60 ms it was shown borderless over the screen, with the menu bar and Dock
    hidden, before cnc-ddraw shrank it.
  - The white window: the window's first surface (2560×1536, drawn while
    held), before cnc-ddraw draws.
  - The grey: AppKit's animation into the Space.
  - Black until the Her logo: the Space before the game's first frame.
    Quit watch reports "first frame on screen" at 32.662.

  Phase 5: hold the window until it no longer covers the screen *and* the
  game has drawn (its view's first frame, or quit watch's "first frame on
  screen"), then show it and go into the Space.

## Phase 1: the cursor rule as a model

A `PointerPolicy` in `WineHost`, with no AppKit state of its own. Given:
- the window's mode (a window, a Space, or covering its screen without a
  title bar);
- the picture rect and the program's clip;
- the pointer, and what's under it (the picture, the window outside the
  picture, or other UI, from E1);
- whether the app is active and the window key;
- whether the program hides its cursor;
- the previous state (held or free).

It returns whether and where to hold the pointer (sides only in
fullscreen), which cursor shows (the program's or the arrow), and the point
the program is told. Its rules map one-to-one to S1–S6, plus:
- R7: an inactive app, or a window that isn't key, holds nothing.
- R8: a scaled fullscreen (a fixed-size window scaled into a Space) holds
  through the scaling.

Unit tests (package, `swift test`): a table test per rule, plus sequences
as a small state machine:
- out to the left past the edge and back;
- up to the menu bar, along it past the edge, then down onto a bar and on
  into the picture;
- a notification appearing under the pointer;
- in and out of a Space mid-move;
- the app deactivating while held.

## Phase 2: the host carries the rule out

- One input path: mouse moves (local monitor, plus a global one if E4 says
  so), the window entering or leaving a Space, key and activation changes,
  and the program's clip and cursor messages. Each feeds the model, and
  the host applies what it decides:
  - the hold (E2's mechanism);
  - the cursor (the program's when over the picture, otherwise the arrow);
  - the reported point (today's `reportedPoint`).
- This replaces today's `confine()` and the reveal band (4857de64): the
  band is a stand-in for "over the menu bar", which E1 makes exact.
- Debug logging of each change of state (`held`, `free: menu bar`, `cursor:
  arrow`), which the end-to-end tests read too.

## Phase 3: cursor lock for hosted games (N1)

- The host does cursor lock's job for a hosted game whose launch asks for
  it (`--wine.mouse=grab-early`), with the helper's rules:
  - once the window is key and settled (in its Space, if it's going there);
  - a middle click, sent as the driver's event, only while the game isn't
    holding the cursor (its clip, and cursor hidden), up to 15 tries;
  - again on each return to the app and each regained key.
- The helper stays for Wine's own windows.
- Puppet control's lock status (`cursorLockHeld`, read by the first-click
  check) comes from the host for a hosted game, through `wine_host_screen.m`,
  so the check sees the lock again. Then check the first-click check fails
  with the lock switched off (`SECOND_CHANCE_CURSOR_LOCK=0`), as
  testing.md describes.

## Phase 4: fullscreen for programs that make themselves fullscreen (N2)

- The host treats a shown, unowned window without a title bar that covers
  its screen (in the protocol's space, so below a hidden notch) and has
  drawn, as the game asking for fullscreen. That's the native fullscreen
  helper's rule for Wine's own windows (a Direct3D view, or a GDI picture
  Wine scaled up). It puts that window in a Space, and takes it out when it
  stops covering the screen.
- cnc-ddraw's held-back first window (`holdsCoveringWindows`) stays
  separate: it's held until it's sized, so it never counts.
- The same `--wine.window` overrides apply (`windowed` never, `fullscreen`
  always).
- Iji drops `--wine.window=windowed`. Escape at its prompt must still stay
  in a window, and Enter must reach a Space.
- WrappPuppeteer's fullscreen check (`tests.window: fullscreen`) must
  require a real Space for a hosted window, not a window covering the
  screen. That's how Webmaster passed while it never reached one.

## Phase 5: start and quit (N3, N4)

- From E7: whatever draws the black screen and the grey window is either
  held back or drawn black.
- The game's window is shown only once it has drawn a frame after taking
  its size, so the frame that grows into the Space is the game's.
  macOS always animates into a Space, so the animation itself stays.
- Leaving a Space, the picture is scaled to fit the shrinking window (as
  `scaledFullScreen` does) until the program draws at the new size. And
  when the game is quitting (its windows going, or the app's Quit under
  way), the window closes in its Space without coming out of it.

## Phase 6: the red button (N5)

- The host tells the wrapp when the player closes a program's main window
  (`onCloseRequested`), and doesn't ask the program itself. Owned windows
  (a game's own dialogs) close as now.
- The wrapp shows a sheet on that window: "Quit {game}?", "To keep your
  progress, save from the game's own menu first.", Cancel (default) and Quit
  (destructive). The text is plain, written for translation, and synced
  into both string catalogs.
- Quit does what the red button does today: Wine's close request to the
  window. A launch can say what keys to press instead, a new
  `--wine.close-key` (key notation, as `--wine.quit-key`). Iji's says
  `alt+f4`. The option goes in wrappfile.md and module.yaml's declarations,
  with lint.

## Phase 7: tests

Unit and package tests (every run, seconds):

- `PointerPolicy`: Phase 1's tables and sequences, one or more per S1–S6, R7
  and R8.
- The host's decisions without a real program: a fake driver client
  connecting to `WineHostService` in a test that sends window create, frame,
  features, clip and cursor messages, then checks:
  - the window offered a Space or held back;
  - the picture shape kept;
  - the close request turned into `onCloseRequested`;
  - the cursor lock's middle click sent and stopped once the clip and
    hidden cursor arrive.

  `WineHostServiceTests` has the wire half of this already. If AppKit
  windows in a package test prove awkward, these go in `SecondChanceTests`
  as Icon Lab's window tests do.
- The fullscreen-ask rule (N2) and held-back rule: covering, below a notch,
  owned, titled, drawn or not.
- `--wine.close-key`: parsing, lint, and what Quit sends.

End-to-end, in a game, through WrappPuppeteer. They're opt-in per bundle
(scenario parameters or a `tests.pointer: true`), so not every game runs them:

| Check | Spec | Game | How it's driven and seen |
| --- | --- | --- | --- |
| The game's cursor follows the first move, with no click | N1 | Old Clock | host lock status; the game's drawn cursor (needle) moves |
| In a window: out and back; arrow outside, hidden and the game's cursor over it | S1 | Old Clock, taken out of its Space | real pointer moves (E3); host state log; capture |
| In a Space: past the left and right edges and back, moving inwards at once | S2 | Old Clock | pointer position after each move |
| Up to the menu bar and down to the Dock; along the menu bar past the edge; arrow there | S3, S4 | Old Clock | menu bar and Dock shown (capture or AX); host state |
| Back over a bar stays free until the picture | S5 | Old Clock | host state |
| A dialog over the picture frees the pointer | S4 | Old Clock | `osascript display dialog` in the test login |
| In and out of a Space mid-session | S6 | Old Clock | the green button, ⌃⌘F |
| Opens in a Space | N2 | White Wolf (Direct3D), Webmaster (GDI), Iji with Enter | the stricter fullscreen check |
| No black or white screen before the first frame; the frame grows into the Space | N3 | Old Clock | host log order (first shown after first frame); recorded frames where E7 says they're reliable |
| Quit doesn't show the picture half-drawn | N4 | Old Clock | host log (no exit animation on quit), frames |
| Red button, Cancel then Quit | N5 | Iji (Alt+F4), Old Clock (today's close) | dialog through the host's puppet socket; program ends |

- Where they run depends on E3: in a Screen Slots slot if its moves are
  real and holds work there, or in a test login with Accessibility given to
  WrappPuppeteer for its `CGEventPost`.
- Failing that, they run on a test Mac's console by agreement, and are marked
  as such so a normal run skips them rather than passing.
- A run of the pointer checks must be able to fail. Each check is run once
  against today's code (4857de64), where S2–S5 and N1–N5 should fail, before
  the fix makes it pass.
- Then a full hosted integration run of every source, as before publishing,
  as these change every hosted game's window.

## Phase 8: docs

- wine.md's window host section, with the rules that replace the band.
- wine-in-process-helpers.md: cursor lock for hosted games.
- testing.md: the pointer checks, where they run and why.
- wrappfile.md: `--wine.close-key`.
- Then this plan moves to `docs/historical-plans/` with the date it was
  done.

## Order and commits

Phase 0 first, then a check-in with the user if an experiment rules
something out. Then:

1. Phases 3 and 4: small, and they fix what the user sees most.
2. Phases 1, 2 and 7's pointer tests together.
3. Phases 5 and 6.

Each phase is committed with its tests when it passes. The draft Wine
entries and pins stay uncommitted in wine-builds, as before.

## Risks

- **E1 finds no cheap way to see the menu bar** under the pointer. The
  fallback is the band at the top (and bottom, for the Dock), which can't
  tell a notification or dialog over the picture: S4 would be partial.
- **E3 finds no way to move the real pointer in a test login.** The pointer
  checks then need the console, so they can't run unattended in a normal
  run.
- **Holding only the sides lets the pointer reach the top and bottom of
  the picture freely.** That's what the user wants, but a game that reads
  the pointer at the screen's edge (scrolling) would see it there. None of
  ours is known to.

## How it turned out

- **Phase 7's host tests with a fake driver** weren't written: the fake
  driver in `WineHostServiceTests` can't send surfaces, which the held-window
  and Space rules turn on. The end-to-end checks
  (`Tools/pointer-checks/pointer-checks.sh`, [testing.md](../testing.md#pointer-checks))
  cover them instead, with `PointerPolicy`'s, the close key's and the
  modifier flags' package tests. They ran from a Screen Slots slot; that
  they can fail was shown by a build with four deliberate faults rather than
  against 4857de64, which can't answer the `pointer` request at all.
- **The close button** (N5) needed more than the plan said. Iji's game
  window is owned by GameMaker's shown 1×1 window, so "a window of its own"
  became "not owned by a bigger shown window". Wine's Mac driver reads Alt
  from Command, not Option, so the wrapp sends Command for `alt`. And Iji
  reads keys once a frame, so its close key is held: `alt+f4:hold=1s`.
- **Start (N3)**: holding the window until it stopped covering the screen
  wasn't enough; cnc-ddraw's window then showed blank for a moment and grew
  grey into its Space. It's held until the game has drawn in it.
- **Quit (N4)**: the window isn't scaled on the way out of its Space.
  Leaving waits for the game to draw again, and a window hidden first
  closes in its Space.
- **Iji's Enter (N2)** didn't reach a Space after Phase 4: its fullscreen
  window is owned too, by the same 1×1 window. Owned windows now count when
  the owner isn't a bigger shown window.
- **Left for a person at a Mac**: the physical stop at the picture's edges,
  and the Dock, which a slot's pointer can't bring up.
