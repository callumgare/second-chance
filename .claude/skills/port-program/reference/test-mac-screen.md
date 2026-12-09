# Keeping a screen you hold clean

A screen you hold is a slot you claimed in Screen Slots, or a console screen you
agreed and claimed (AGENTS.md, "Where to run what takes the screen"). A slot's
screen is its own, so prompts there disturb nobody else, but they still break your
captures and input. Screen Slots cleans a slot when it's released (its runs
stopped, its apps quit), but not its home: saves and settings a previous holder
left can still be there.

## Contents

- [Finding what's in the way](#finding-whats-in-the-way)
- [Clearing it](#clearing-it)
- [Checking it's clean, and putting it back](#checking-its-clean-and-putting-it-back)
- [Where a port's screen work runs](#where-a-ports-screen-work-runs)

**What clutters it, and what that breaks.** A port's checks and the integration
tests capture the screen and send input to the program, so anything else on it
gets in the way:

- **macOS notifications.** For example "App Background Activity: Software from
  'OpenClaw Foundation' can run in the background", which appears when a login item
  is added and stays up, even over a fullscreen game.
- **Permission prompts.** "… would like to access the Microphone", "… find devices
  on local networks".
- **Verifying panels.** "Verifying 'wine-prefix'…" is Gatekeeper's first-run check.
  "'dosbox' Not Opened" comes from running an engine straight out of the shared
  engine store, whose files can carry a quarantine mark (seen 2026-12 on DOSBox
  0.83.0): click Done, and run the engine from a built wrapp instead
  (`Contents/…` of an app made by `sc wrapp build`), or build and launch the wrapp.
- **Windows left open.** System Settings after a grant, Activity Monitor, a
  Terminal.

They take the focus, so input meant for the game goes astray. They cover the game,
so a click or OCR hits them instead. And they end up in pictures: noise for the
agent, and a tainted needle or recording for a test.

**What the user allows** (2026-11-05): while you hold the screen (your claim, or a
run you started), you may:

- dismiss or answer notifications, alerts and prompts;
- hide, minimise or move windows that are in the way;
- change settings for as long as you're working (Do Not Disturb, an app's
  notifications, the Dock's auto-hide);
- quit an app you started yourself.

Two conditions:

1. **Put every change back when you finish.** Note each one in the porting log
   ("Screen changes") as you make it, so it gets undone even if the session ends
   early.
2. **Leave everything alone on a screen someone else holds.** Message them
   instead: they may be relying on the state you'd change.

**Answering permission prompts:**

- **Don't Allow,** unless what you're doing needs it. That's what an app bundle
  gets anyway: "sc" wanting the microphone, a test wrapp wanting the local network.
- **Allow,** when the task needs it, such as a tool you're setting up. Say so in
  the log.
- **Ask the user first** before granting a privacy permission (Screen Recording,
  Accessibility, Full Disk Access) in System Settings.

## Finding what's in the way

Screen Slots' tools see a slot's whole screen, as macOS does, with no grant of
your own (name the slot in each call). Looking needs no claim:

- **A screenshot:** `screenshot`; `zoom` for a part of it at full size. A
  program's own windows also show in `sc puppet`'s captures (`./run-in puppet
  shot`).
- **Every window, with its owner and layer:** `windows`. Windows of
  `NotificationCenter`, `UserNotificationCenter`, `SecurityAgent` and
  `CoreServicesUIAgent` (the Gatekeeper panels) are the usual intruders.
- **System alerts and permission prompts, and their buttons:** `elements` or
  `window_state` (named controls, once Accessibility is allowed for slots), or
  `text` for the words on screen and where they are.

## Clearing it

These need the screen to be yours.

- **System alerts and permission prompts:** `act_on_element` on the button you
  mean ("Don't Allow"), or `act` with `at_text`. Check with `windows` that the
  alert went.
- **Notification banners:** their "Close" or "Clear" button, the same way. The
  fallback is Do Not Disturb (below), which stops new ones.
- **Do Not Disturb while you work.** It stops new banners covering the game.
  - **Ways to switch it on:** Control Center's Focus menu, driven with `act`; or
    a Shortcuts shortcut run in the slot (`run`, `shortcuts run "<name>"`), if
    the user makes one.
  - **Note in the log whether it was on before,** and put it back.
- **An app's notifications.** In System Settings → Notifications, switch an app
  that keeps interrupting (a login item's "background activity" notice, say) to
  "None". Note it, and switch it back.
- **Windows in the way.** Hide the app, or minimise the window. Don't quit the
  user's apps; hide them.
- **The Dock and the menu bar.** Over a fullscreen game they're hidden already.
  For a windowed one, captures from the in-process helper are of the game window
  alone, so they don't matter there.

## Checking it's clean, and putting it back

- **Before a capture that matters** (a needle, a reference shot, a recording), look
  once: `windows` shows only the program and the expected system windows.
- **When you finish:**
  - undo every change in the log's "Screen changes", in reverse;
  - check with a screenshot that the screen is as you found it, apart from what you
    were asked to leave;
  - release the slot (`./run-in release`, or Screen Slots' `release`).

## Where a port's screen work runs

**Where screen-taking and heavy work runs** is AGENTS.md's "Where to run
what takes the screen" (the order, claims, agreeing a screen with other
agents, keeping it clean, leaving nothing running), with this setup's Macs
in that order in `.local/AGENTS.md`. Most of a port runs in a **slot**, a
Screen Slots login of your own: claim one and keep it for the port
(`./run-in claim --purpose "<program> port" --for 4h`, or Screen Slots'
`claim`; `renew` keeps it). Run sc there with `./run-in -- <sc args>`
(`./run-in puppet …` for a puppet session; when this agent identity holds several slots, as when sibling ports run under one session, name yours: `./run-in slot <slot> -- puppet start …`, then `./run-in puppet --slot <slot> <verb> …` for the rest, which doesn't re-send the project), and anything else with Screen
Slots' `run`, `screenshot`, `act` and friends, naming the slot. Give each
subagent that takes a screen a slot claimed for it, by name. Only the
user's own screen needs asking about (`./run-in here`); when nobody's
there to ask, never use it.
[reference/test-mac-screen.md](test-mac-screen.md) has how to
clear prompts and notifications from a screen you hold.

**Starting an engine by hand** (ScummVM, an emulator, a bare Wine)
needs a GUI session: `./run-in puppet start <name> -- <engine> …` runs it
under a puppet session in a slot (`docs/dev-cli.md#puppet-sessions`), or
Screen Slots' `run` (`screen-slots run <slot> --detach -- <command>`, then
`runs output` and `runs stop`) runs any command in the slot's login. Copy
inputs there with Screen Slots' `put` (`~/tmp/porting/<name>/` in the
slot's home) and results back with `get`. Releasing the slot stops what
its runs left; never trust a stop you haven't checked.

For `sc puppet` in a slot you hold, `./run-in puppet --slot <slot> <verb> …` takes
seconds; `./run-in slot <slot> -- puppet <verb> …` sends a runtime copy (about
160 MB) and builds first, about 20 s a call (2026-12).
