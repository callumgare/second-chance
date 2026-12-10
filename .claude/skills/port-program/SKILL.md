---
name: port-program
description: Makes a program that doesn't run on a modern Mac (a Windows, DOS or classic Mac OS program; an installer, a disc or disc image, a download or just a name) run as a Second Chance wrapp, by writing a Wrappfile that builds it and then a program bundle around it. Use when asked to port, wrap, package or "get X running" for an old program or game, to write a Wrappfile or bundle for a new program, to work out what an unknown installer or disc is and what would run it, or to judge which engine (Wine, DOSBox, ScummVM, an emulator) a program needs. Not for a bug or crash in a program Second Chance already ships, Second Chance's own code, or moving shipped programs to another engine version.
---

# Porting a program to a wrapp

You're turning a program that won't run on this Mac into a Second Chance
**wrapp**: an `.app` holding the program and the engine that runs it. You do
it in two halves: **a Wrappfile that runs it** (most of the work, and all
the guesswork), then **a program bundle around it** in
`Bundles/<namespace>/<name>/` (its editions, volumes and test).

This skill is the procedure. The facts live elsewhere, and this file points
at them rather than repeating them:

| For | Read |
| --- | --- |
| Wrappfile syntax and instructions (**the authority**; if this skill's examples differ, the doc wins) | `docs/wrappfile.md` |
| Manifests, editions, download editions, detection | `docs/program-bundles.md` |
| Modules, engines and how they're prepared | `docs/modules.md` |
| What a Wine game needs at launch (graphics, cursor lock, display modes, quit watch) | `docs/wine-in-process-helpers.md`, `docs/wrapp-launch.md` |
| Needles and scenarios for the integration test | `docs/testing.md` (#needles, #scenarios) |
| Identifying files: tools and tells | [reference/identifying-files.md](reference/identifying-files.md) |
| Where others have already worked out how to run it | [reference/knowledge-sources.md](reference/knowledge-sources.md) |
| Which engine for which platform; emulators | [reference/engines.md](reference/engines.md) |
| Wrappfile shapes for common cases | [reference/cookbook.md](reference/cookbook.md) |
| Symptom → cause → fix | [reference/troubleshooting.md](reference/troubleshooting.md) |
| Porting logs from earlier ports (what was tried) | `.local/porting/*/log.md` |

The porting log's top has this list ([log-template.md](log-template.md)); tick it off as you go:

```text
- [ ] 1. Intake: workspace, inputs hashed, researcher started
- [ ] 2. Identify: identify.py, unpacked to the program, the four questions answered
- [ ] 3. What others know: each source's verdict logged
- [ ] 4. Routes listed, the best one chosen (Decisions)
- [ ] 5. Wrappfile iterated, one change per attempt, each compared with the last
- [ ] 6. Each failure researched before a third try; stuck routes logged as stuck
- [ ] 7. Rung reached, with evidence (target: 5)
- [ ] 8. Bundle committed at rung 3+ (porting-bundler)
- [ ] 9. Report written, skill improved, everything stopped and cleaned up
```

## The builder stands on its own

The Wrappfile builder (`Packages/WrappBuilder`, `Modules/`,
`wrapp-builder`) is to be split off from Second Chance one day (AGENTS.md's
"The builder stands on its own"). So when a port needs something new, ask
where it belongs before writing it: a fact about the program goes in its
Wrappfile; a capability any program might need (how something installs,
what a prefix needs, a launch option, an in-process helper, a build tool)
goes in the builder or a module, with its docs; only Second Chance's
library and interface (editions, detection, licences shown to people,
display names, failure reports) go in Second Chance. A manifest `notes`
entry or a test parameter is never the place for something the build or
launch must act on.

## Keep going until it's done

A port asked for is a port to finish. **It's finished when it reaches rung 5**
(step 7), **or when every route (step 4) has been tried and each is stuck**
for a reason the log records (step 6 says what "stuck" takes). Reaching a
rung, finishing an attempt, committing a bundle or having a plan for what's
next isn't a stopping point: do the next thing.

**Ending your turn is asking the user.** A reply that ends with options, a
recommendation or "next I'd…" stops the port until they answer, just as a
question would, only less clearly. So:

- **If you can decide, decide.** Take what you'd recommend, write it in the
  log's "Decisions" (what, why, what else was possible) and carry on. The
  user can overrule it from the log.
- **If only the user can decide** (the list below), ask with
  `AskUserQuestion`, never a question in prose, so it's plain you're
  waiting.

**Is the user around?** Only if their latest message asked you something,
asked you to check back, or was sent moments ago with the port. "Port X"
and nothing more means they've left you to it.

**Yours to do without asking**, as part of a port: committing a change
that passes its tests (never pushing), granting a permission in a slot,
fetching and running the engines and tools a port needs (from their makers,
recorded, run as untrusted, removed after), building an engine from source for
experiments, and small changes to what other programs get once tests show
they're harmless. [reference/autonomy.md](reference/autonomy.md) has each,
with its limits.

**Ask the user** (with `AskUserQuestion`) only for spending money, anything
outward-facing (pushing, releasing, posting publicly), or a blocker that
badly hamstrings the port. Anything else you'd like their view on goes in the
log's "Waiting on the user", and you keep going.

**Waiting isn't stopping, and a long session isn't a reason to stop.** Do the
screen-free work while a screen or a build is busy, and keep the porting log
current: it's your memory once the context is summarised.

## Ground rules

- **Inputs are untrusted.** Put each download or extracted archive in its
  own empty folder under the porting workspace, never run a script from
  inside one, run Python with `-I`, and only run Windows programs inside
  Wine, never on the Mac directly. Record every input's sha256.
- **Screen work runs in a slot**, a Screen Slots login of your own
  (AGENTS.md's "Where to run what takes the screen"; this setup's Macs are in
  `.local/AGENTS.md`). Claim one for the port and keep it (`./run-in claim
  --purpose "<program> port" --for 4h`), run sc there with `./run-in -- <sc
  args>`, and give each screen-taking subagent a slot of its own. Never the
  user's own screen when nobody's there to ask.
  [reference/test-mac-screen.md](reference/test-mac-screen.md) has starting an
  engine by hand in a slot and keeping its screen clean.
- **Change Second Chance in a worktree of your own**, never the main
  checkout, where other agents' commits and builds would take up your
  half-done change: `./sc worktree add <program>` before the first change to
  anything in the repo, build, test and commit there, land it on main with a
  fast-forward once it passes, and finish with `./sc worktree remove
  <program>` (`docs/dev-cli.md#worktrees`).
- **Bound every wait on a program you don't know yet.** Wait on the signal
  (the window, the exit, a log line) with a deadline a few times what the
  step should take, longer on a loaded Mac; start and wait in separate steps;
  and treat a hang as a finding: look before you kill.
  [reference/troubleshooting.md](reference/troubleshooting.md#bounding-a-wait)
  has how.
- **Licences.** Before writing a `download` edition, find out what the
  makers allow (`licence:` in `docs/program-bundles.md#download-editions`).
  Use only the makers' URLs, a distributor they name, and Wayback/archive.org
  copies of those. A commercial program is a `disc` (or other owned-source)
  edition, never a download. Never offer disc images in text people see.
- **Other projects' data is reference, not source.** CrossOver's CrossTies
  and Porting Kit's recipes say what worked for them. Read them, and write
  our own steps. Never paste their files or text into a bundle.
- **One fact, one place.** A lesson that applies beyond this program goes
  into the reference file it belongs in (or `docs/` if it's about Second
  Chance itself), not just the porting log.
- **Spend tokens where they buy the most progress.** Light looks (a log
  line, OCR, whether the picture changed) for routine questions; your own
  eyes when something's new, puzzling or decides where to go next; a
  subagent for long or picture-heavy jobs. It's about how to look, never a
  reason to do less. [reference/token-budget.md](reference/token-budget.md)
  has the costs and when each look pays.
- **Fix the skill as you use it, not at the end.** This skill and its
  files (`reference/`, `scripts/`, the log template) are yours to improve.
  The moment something in them is wrong, missing, misleading or slower than
  it needs to be — a script that misdetects a file or leaves a process
  running, a reference that's out of date, a step in this procedure that
  sent you the wrong way — fix it then, test the fix, and note it in the
  porting log's "Lessons for the skill". A lesson left for "later" is lost
  when the session ends. Above all, anything about a program's files that
  `scripts/identify.py` didn't report and you found out another way is a gap
  to close in it, checked against the file that showed it.

## The porting log

Keep `.local/porting/<namespace>-<name>/log.md` from the start, as you go
rather than at the end. Copy the outline from [log-template.md](log-template.md).
It records what the program is, the inputs and their hashes, what each
source of knowledge said, every attempt (Wrappfile change → result), and the
rung reached. It's what makes a second attempt cheaper than the first, and
it's what you report from: at the end it's distilled into `report.md` beside
it ([step 9](#9-finish-report-and-improve-the-skill)). Note findings in the
log as they happen (a "Found:" line is enough), and anything that cost time
and could be avoided next time under "Could be better", so the report needn't
be reconstructed from memory.

Beside it, `port.json` is the port's record for scripts to read: each
session that worked on it (its display name and id), the subagents each
started, the tokens of each by model, each time the user stepped in or
was asked (prompts, nudges to carry on, questions, refusals, and how long
the port waited on them), and what each did (tool calls, pictures viewed,
failed calls, builds, launches, compactions), plus facts you set (`rung`,
`status`, `bundle`). `port-record.py summary` puts every port's record side
by side, to compare ports and see whether a change to this skill helped. Don't write it by hand. Use the script:

```sh
python3 -I .claude/skills/port-program/scripts/port-record.py usage <workspace>   # your own work, from its transcript
python3 -I .claude/skills/port-program/scripts/port-record.py set <workspace> rung=3 status=working
```

`usage` records whoever runs it, with the subagents under it. Run by the
chat itself, it records the whole session. Run by a subagent, such as a
porter that a chat porting several programs started for each one, it
records only that subagent and the subagents it started. The script finds
which is which from its own call in the transcripts. So a lead that is
itself a subagent runs `usage` as written, and its port's tables leave out
the other programs' work. If the script can't find its call, it says so
and records the whole session. Then rerun it with `--agent <id>`: the
subagent's id or the start of it, as the log's table shows it.
`--whole-session` records the whole session even when a subagent runs it.

`usage` also rewrites the log's "Sessions and tokens" and "User input"
tables. Under the "User input" table, say why each item needed the user
and whether it could have been avoided. That's how the procedure learns to
need the user less. Run it at
intake, whenever a subagent comes back, when the rung changes, and before
the report. Each run also refreshes every session the record already
lists, so a session that stopped without a last run is still counted.
Keep `rung` and `status` (`working`, `stuck`, `waiting`, `done` or
`abandoned`) the same as the log's.

## Subagents

Self-contained work goes to a subagent, briefed with the porting log: a
`porting-researcher` for lookups (started at [intake](#1-intake)), a
`porting-player` for picture-heavy play, a `porting-debugger` for a failure
that needs more than a few experiments ([step 6](#6-when-it-doesnt-work)),
and a `porting-bundler` for the bundle at rung 3 ([step
8](#8-the-program-bundle)). You stay the lead: you own the log, the
decisions, the user and which slot each uses; subagents report and you
write. [reference/subagents.md](reference/subagents.md) has when to delegate,
the brief and the patterns.

## 1. Intake

Find out what you've been given: a file, a folder, a disc image, a URL, or
just a name. If it's only a name, find where the program legitimately comes
from (the makers' site, a store, an archive the makers point to) before
anything else.

Make the workspace, `.local/porting/<namespace>-<name>/`, with `inputs/`
(each input in its own folder), `extracted/` and `log.md`. Pick the
namespace as `Bundles/` does: who the program comes from, or `freeware/`
for programs given away. Then record the session:
`port-record.py usage <workspace>`, and `port-record.py set <workspace>
program="<title>" rung=0 status=working`
([the porting log](#the-porting-log)).

**Start the research now, in a subagent.** As soon as you know what the
program is, brief a `porting-researcher` with step 3's lookups (CrossOver,
Porting Kit, Lutris, PCGamingWiki, the WineHQ AppDB, ScummVM, a manual or
walkthrough) and let it run while you identify the files: nothing it does
needs your results, and its verdicts are waiting when you choose the engine.

## 2. Identify

```sh
python3 -I .claude/skills/port-program/scripts/identify.py <file or folder>
```

It reports the platform and executable type, installer, packer and
protection, a disc's layout and what's on each of its sides (the Windows
side's programs and README requirements, the Mac side's 68k or PowerPC
applications, with `brew install hfsutils`), and what to unpack it with. Its
docstring has the whole list. It reads files and never runs them.

Then unpack until you reach the program itself, not its installer. What to
use for each format, and the tells that something is what it seems, are in
[reference/identifying-files.md](reference/identifying-files.md). Answer
these in the log before going on:

- **Which platforms are on it?** A hybrid disc can hold a Windows build
  *and* a Mac build, and an old download can have DOS, Win16 and Win32
  builds. List each one: it's a separate route to running it.
- **What is the program made with?** Director projectors (`.dxr`, `.cxt`,
  `PJ95`/`PJ97` creators), SCUMM/AGI/SCI data, Smacker or Bink video, Flash
  projectors, Visual Basic and MFC: the engine often matters more than the
  platform.
- **What does it need?** Its imports (DirectDraw/Direct3D, DirectPlay,
  QuickTime, Indeo), its README's requirements, its installer's extra
  components (QuickTime, DirectX, fonts, codecs), and whether it checks for
  its disc.
- **Is it protected?** SafeDisc and SecuROM's drivers don't run under Wine.
  A protected disc usually needs the publisher's own no-disc patch or a
  later (GOG/Steam) release, which is a different edition.

## 3. Look up what others know

Others have usually solved it already. Search before experimenting. This is
the researcher's job, started at intake ([step 1](#1-intake)); run these
yourself only for a quick check of one source:

```sh
S=.claude/skills/port-program/scripts
python3 -I $S/refs.py sync                 # once a month: CrossOver's and Porting Kit's indexes
python3 -I $S/refs.py search <name>        # CrossTies, Porting Kit ports, local .wsi3 recipes
python3 -I $S/refs.py show crossover:<id>  # what CrossOver installs and sets for it
python3 -I $S/refs.py show pk:<id>         # a Porting Kit port's notes (and recipe, if one is here)
python3 -I $S/refs.py draft crossover:<id> # candidate Wrappfile lines from a CrossTie, and what didn't map
python3 -I $S/refs.py draft pk:<id>        # the same from a Porting Kit recipe (or pk:<file.wsi3>)
python3 -I $S/refs.py lutris <name>        # Lutris's install scripts (runner, winetricks, files)
python3 -I $S/refs.py pcgw <name>          # PCGamingWiki: fixes, settings, where it's sold
```

Also check ScummVM (`scummvm --detect --path=<folder>` with the module's
ScummVM, below), the engine reimplementation lists, the WineHQ AppDB, and
for a classic Mac program Macintosh Garden or Macintosh Repository's notes:
[reference/knowledge-sources.md](reference/knowledge-sources.md) says
what each is good for and how to query it. Write each source's verdict in
the log, including "nothing".

## 4. Choose the engine

Go down this list and take the first that runs the program well. The
reasons for the order, and the emulators beyond these, are in
[reference/engines.md](reference/engines.md).

1. **An engine reimplementation Second Chance has: ScummVM.** If
   `scummvm --detect` names the game, that's the route, on any platform's
   data, since it skips Wine, codecs and display modes entirely. Check its
   support level and that it really plays: the compatibility page lists
   only tested games, so also read the engine's `detection_tables.h` on
   GitHub (the game's entries, and the support flag: every Director game is
   `ADGF_UNSTABLE`, so ScummVM warns before starting it). Run the
   module's ScummVM, windowless first
   ([reference/troubleshooting.md](reference/troubleshooting.md#running-the-modules-scummvm-by-hand)).
2. **A source port or reimplementation of its engine** (Build, id Tech,
   Unreal 1, Westwood, Diablo: `identify.py` names the family). Second
   Chance has no module for these yet, so it's a [new
   engine](#needs-a-new-engine), but one worth proposing when it plays
   better than Wine would ([reference/engines.md](reference/engines.md#source-ports)).
3. **DOS → DOSBox** (the dosbox module).
4. **Windows → Wine** (the wine module), for a 32-bit or 64-bit program,
   and for a Win16 one through otvdm, which emulates the 16-bit CPU inside
   Wine, as Wine's own 16-bit support doesn't run under Rosetta 2
   ([reference/engines.md](reference/engines.md#win16-under-otvdm)). A
   16-bit setup may install a 32-bit program, which can be copied in
   without running the setup at all.
5. **Nothing above runs it** (a classic Mac-only program, a Win16 program
   otvdm won't run, an OS/2 or Amiga program): it needs **an engine
   Second Chance has no module for.** Once every route above has failed,
   see [Needs a new engine](#needs-a-new-engine).

When there's more than one route (a hybrid disc, a game ScummVM *and*
Wine could run), list them all in the log with what you know of each, and
try the best one first. **Detection isn't support**: a route is only
chosen once the program reaches its title screen by it. Ingenious was
detected by ScummVM, started, and died 15 s later on a Lingo error.

**Routes are a loop, not a menu.** When a route is stuck (step 6), log why
and start the next one yourself; never stop to ask which to try. Switch
sooner when a route turns out to have far more trouble ahead than another
now looks to, with the reasoning in "Decisions"; a route left isn't closed.

## 5. Write the Wrappfile and iterate

Start from the closest shipped bundle and the shapes in
[reference/cookbook.md](reference/cookbook.md):

| Program comes as | Start from |
| --- | --- |
| A bare Windows exe, or a zip of one | `Bundles/freeware/skifree` |
| A zip of DOS files | `Bundles/freeware/tyrian-2000` |
| Data ScummVM runs | `Bundles/freeware/lure-of-the-temptress` |
| A Windows installer on a disc | any `Bundles/nancy-drew/*` disc edition |
| An installer that must be clicked through | the installer module's AutoIt use (`docs/wrappfile.md`, `INSTALLER.RUN --automation`) |

`sc bundle list --where <path>=<value>` finds bundles by any manifest field
(`notes.installer=installshield`, `editions.source=download`).

Write the Wrappfile in the workspace, next to the inputs, check it with
`wrapp-builder check Wrappfile` and `wrapp-builder plan Wrappfile
--target=<stage> --input game=<path>`, and build it as a draft bundle (below).

- Launch the built app in a slot and **look**: `sc puppet`'s
  captures (or the wrapp's puppet helper), and the
  app's log (`docs/logging.md` says where). Never judge a launch from the
  exit code alone: an old game that can't set its display mode quits
  cleanly.
- For anything you don't understand yet, get a shell on the problem rather
  than rebuilding: run the program with the prefix's Wine by hand
  (`sc wrapp wine <slug> -- <program>` on a built wrapp, or the engine's own
  binary with a scratch `HOME`), try the fix, then write it into the
  Wrappfile.
- **One change per attempt**, each in the log with its symptom and how it
  compares with the last: same, new, worse or fixed. For a Wine program,
  `python3 -I .claude/skills/port-program/scripts/wine-digest.py <log>
  --since <the last attempt's log>` says in a few lines which Wine errors are
  new, resolved and persistent, and quotes any message box: put its summary
  in the attempt's entry.
- **Build a draft with `./sc wrapp build --bundle
  .local/porting/<program>/bundle`**, keeping it in the workspace until it
  works (`wrapp-builder build` has no module executors yet).
  [reference/cookbook.md](reference/cookbook.md#building-a-draft) has the
  details, and the `--skip-app-build` trap once it's in `Bundles/`.
- **A program that writes its own log** (Icy Tower's `log.txt` beside its
  exe) is the cheapest look there is: `tail` it after each key to see what
  the program did, before any picture.

## 6. When it doesn't work

[reference/troubleshooting.md](reference/troubleshooting.md) maps symptoms
to causes and fixes: no window, quits at once, black screen, wrong colours,
no video, no sound, first click ignored, "please insert the disc", an
installer that hangs. Read the log the build and the app leave before
guessing.

What CrossOver and Porting Kit did (step 3) is your best list of things to
try: their winetricks verbs, DLL overrides, Windows version and registry
keys, which `refs.py draft` writes as Wrappfile lines. Try them one at a
time, and keep only what's needed.

When the program's source is published, read it before guessing: where it
writes its settings and saves, what it checks at start, which switches it
takes are often a `grep` away.

**A failure that needs more than a few experiments goes to a
`porting-debugger`**, briefed with the log's attempts and how to reproduce
it, in a slot of its own, while you carry on with what doesn't
depend on it (the volumes, the research, another route).

**Stuck, or out of ideas? Research before the next experiment.** The
attempts' comparisons say when:

- the same symptom twice means research before a third try;
- three tweaks to one setting (a registry key, one ini file, one engine
  option) mean step back and question the approach, not try a fourth;
- a change that left the symptom as it was gets reverted, and the log says
  so, so the Wrappfile doesn't collect steps nobody needs.

Then look rather than try another variation:

- **Make the engine say more.** A message box's text is already in the
  wrapp's log (Wine's msgbox trace is on by default); for more, Wine's
  `WINEDEBUG` channels
  (`docs/logging.md`; in a puppet session `sc puppet start … --debug
  wine=+seh,+loaddll`, for `--wine` too); ScummVM's `--list-debugflags=<engine>` then
  `--debuglevel=5 --debugflags=…` (for Director, `lingoexec`, `paths`,
  `xobj`, `screenshot`). A trace usually shows the exact call the program
  is stuck on.
- **Read the engine's source for that call.** ScummVM, DOSBox and Wine are
  open: when a trace stops at a function (an Xtra's method, a Win32 API),
  read how the engine implements it, on GitHub, on master (it may already
  be fixed there, which says a newer build is worth trying). Bioscopia's
  disc check was solved by reading ScummVM's `budapi.cpp`.
- **Search for others hitting it**: the engine's bug tracker and forums
  (ScummVM's issues, WineHQ Bugzilla and AppDB, VOGONS for DOS), the exact
  error text in quotes, and [reference/knowledge-sources.md](reference/knowledge-sources.md)
  again with what you know now. Log what each turned up, including nothing.
- **Look at the same thing done for a similar program**: another game on
  the same engine, authoring tool or installer, in `Bundles/` (`sc bundle
  list --where notes.engine-family=<family>` or `notes.graphics-api=<api>`),
  in `.local/porting/*/log.md`, or in CrossOver's and Porting Kit's data.

Then write down the hypothesis the research gave you before testing it.

**A route is stuck** only when all of these have been done and the log
says what each found: the engine made to say more, the engine's source
read for the failing call, the bug trackers and other sources searched,
a newer engine build tried where the standing permission or the software
rule covers one, and the fixes the research suggested tried. Then go to
the next route (step 4). Bioscopia's black first scene was reported as a
stopping point with three untried leads, all of them allowed: that's not
stuck.

**Keep a stuck route's stage in the Wrappfile**, as a stage no edition
builds, with a comment saying why it doesn't work: it's where a later attempt
starts ([reference/cookbook.md](reference/cookbook.md#a-stuck-routes-stage)).

**When the fault is Second Chance's**, not the program's (a disc image that
won't mount, a copy that fails on an odd file), fix it in your worktree: the
change, a unit test, the doc that describes that code, `sc test unit`, `sc
lint` and a `fix(…)` commit. A change to what other programs get also needs
the integration tests of the shipped programs it reaches; when it's more
than minor and tests can't show it's harmless, prototype it and propose it
in the report.

### Which fix: a newer engine, then winetricks, then our own

When a fault is the engine's (a Wine bug, a ScummVM engine's), fix it in this
order, the user's rule, and say in "Decisions" why each earlier one didn't do:

1. **A newer version of the engine that has the fix**, even one the module
   doesn't offer yet.
2. **A winetricks verb**, or the engine's own setting, a DLL override or a
   registry value.
3. **Our own patch** (`WINE.PATCH <name>`), only when neither will do.

Every patch, and every verb or setting that works round an engine's fault,
has a comment just above the line that applies it: what it does, why this
program needs it, and what would let it go. Adding an engine version is a
change to what other programs get.
[reference/engines.md](reference/engines.md#fixing-an-engines-fault) has
the detail of each, and how a new version is added and tried.

## 7. How far it got: the ladder

Report the highest rung reached, with evidence for each:

1. **Builds**: the Wrappfile checks, plans and builds an app.
2. **Launches**: the program's process starts, and the log shows no fatal
   error.
3. **Reaches its title or main screen**: a screenshot shows it.
4. **Plays**: it takes input (a click or key does what it should), and its
   sound and video work.
5. **Lasts**: saves survive quitting and relaunching (the volume is where the
   program writes), and it quits cleanly from its own menu and from the
   app's Quit. Check it the way a player quits: the app's Quit (⌘Q) in the
   middle of play, from each screen they could be on, then relaunch and
   compare the progress, not only that the save's name is listed (MindMaze
   kept its player but lost the points: it writes them only when it's
   closed itself).

**The target is rung 5.** Rung 3 is the least a bundle is committed with:
a checkpoint, so commit it (step 8) and keep climbing. Stopping below rung
5 means every route is stuck; say plainly what's below it.

## 8. The program bundle

With a Wrappfile that reaches rung 3 or better, **hand this step to a
`porting-bundler`**, briefed with the workspace: it follows
[reference/bundle.md](reference/bundle.md) through to a committed, tested
bundle (`sc bundle check`, `sc generate`, the unit tests, a real build and
an integration test in a slot) while you finish the port's open questions
(sound, saves, a later scene). Do it yourself only when the bundle is a few
lines on an existing one.

## Needs a new engine

When no module Second Chance has can run the program, don't write a module:
pick the engine, prove it in a proof of concept in the workspace (in a
slot), and write a proposal the user decides on, as
[reference/new-engine.md](reference/new-engine.md) sets out. A new engine is
never minor. This ends the port only if no other route is left to try.

## 9. Finish: report and improve the skill

Only when the port is finished ([Keep going until it's
done](#keep-going-until-its-done)):

- **Record the final state**: `port-record.py set <workspace> rung=<N>
  status=done` (or `stuck` or `abandoned`, with `bundle=<id>` if one was
  committed), then `port-record.py usage <workspace>`. Take the report's
  token figures from that.
- **Write the report** to `.local/porting/<namespace>-<name>/report.md`
  from the log, before you tell the user anything, following
  [report-template.md](report-template.md): what was *found out*, for
  someone porting a similar program weeks later, every claim pointing at its
  evidence. Its "Suggested improvements" are required, the small ones too, and
  a failed port's report matters most.
- **Report** to the user from it: the rung reached and its evidence, the
  route chosen and the routes not taken (and why each stuck), what's
  committed, what's left, the decisions you made that the user may want to
  overrule, and the log's "Waiting on the user", each with what you did
  meanwhile, and the path to `report.md`.
- **Clean up**: engines and tools you started, on both Macs, are stopped
  (checked, not assumed); any `caffeinate` you started is gone; the screens
  are handed back to the peers.
- **Improve this skill** with whatever the port taught that it hasn't
  taken in yet (ground rules, "Fix the skill as you use it"): a format's tell
  in `identifying-files.md` and `scripts/identify.py`, a source in
  `knowledge-sources.md`, a symptom in `troubleshooting.md`, a shape in
  `cookbook.md`, a misleading step here. Date facts that will go stale.
- **Improving the tooling** (the scripts here, and the toolkit that drives
  programs) follows
  [reference/token-budget.md](reference/token-budget.md#improving-the-tools):
  print by default what the next decision needs, more on request, and build
  nothing no port has needed.
