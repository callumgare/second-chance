# The port-program skill: Cellar's ideas and current skill practice (2026-12-05 – 2026-12-06)

A frozen record of the plan, kept as it was, with what happened after it. Not
current behaviour: the skill and its references are.

## What happened

Done in five commits, 2026-12-06:

- **Phase 0**, evals (`.claude/skills/port-program/evals/`, `cd447131`):
  21 cases for `claude plugin eval`, run in an empty folder with the skill,
  none taking a screen; a full run costs about $9 and four minutes. At
  baseline every case passed but two: reading a dialog from Wine's log, and
  staying out of a shipped wrapp's crash. Most cases passed from the start,
  so they guard against regressions rather than measure gains; the judge
  (Haiku) at first failed good answers on two cases until their criteria
  said exactly what to judge.
- **Phase 1** (`618a2317`): SKILL.md from 782 lines to 483, the policy in
  new reference files (`autonomy.md`, `bundle.md`, `new-engine.md`) and
  existing ones. No case dropped; the new description, naming what isn't a
  port, fixed the near miss.
- **Phase 2** (`9dc6c64e`): as planned, with `wine-digest.py` choosing the
  wine module's routine errors alone by default (`--launcher steam` adds
  Steam's, whose `:err:ole:` would hide real errors elsewhere), and stripping
  `sc puppet`'s `{pid=…}` annotations so one error isn't counted as many.
  The scripts got their first tests. Turning the msgbox trace on by default
  changed what the dialog case meant (a log without the line now says the box
  is the program's own), so it was split; on the original prompt the decision
  passed in 5 of 6 runs against 1 of 6 before.
- **Phase 3** (`0b0f9245`): as planned. Wine 11.23's line was checked by
  hand (`wine msiexec /?`): `0158:trace:msgbox:MSGBOX_OnInit L"Windows
  Installer …"...`, as the source says. Old Clock and Iji passed their
  integration tests with it.
- **2f** (`41d3bb26`): all 44 bundles' notes filled in. `notes` was already
  unchecked by the schema, so no schema change; the words are in
  `docs/program-bundles.md#notes`. The early Nancy Drew games ScummVM runs
  are `direct-draw` by inference from the later ones.

Found along the way: `WINE_CPU_TOPOLOGY` is Proton's alone (upstream Wine and
our builds don't read it); `WineHostViewLayerTests` failed once in a full unit
run on a loaded Mac (6.7 s against 0.2 s) and passed alone; and two
`identify.py` gaps the disc images showed (each side of a hybrid disc, a
16-bit setup that installs a 32-bit program) were fixed first (`f5c85fbb`,
`20c60797`).

---

This plan has two inputs:

- **A review of Cellar** (lasermaze/Cellar, MIT, 2026-03 to 2026-05): a
  Swift tool that runs old Windows games on a Mac through Homebrew's Wine,
  with an LLM agent on the player's Mac configuring the bottle at each
  launch (env vars, DLL overrides, winetricks, wrapper DLLs, ini edits) until
  the player says it works, and a shared GitHub repo of working setups.
  Little of its design suits us (we port once, into a tested Wrappfile), but
  a few of its techniques do; the review chose them.
- **Current guidance on writing skills**, from these pages, read
  2026-12-05:
  - platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices
  - code.claude.com/docs/en/skills
  - code.claude.com/docs/en/sub-agents
  - anthropics/skills' `skill-creator`

It changes `.claude/skills/port-program/` and its subagents, and makes one
small change to Second Chance: dialog text in the wrapp's log.

## What the guidance says that applies to us

| Guidance | Where we stand |
| --- | --- |
| Keep SKILL.md under 500 lines and move detail into reference files ("progressive disclosure") | SKILL.md is **778 lines**. About half is policy (what to do without asking, screens, worktrees, engines from their makers) rather than the procedure |
| Reference files one level deep; a table of contents in any reference over ~100 lines | One level deep: yes. Four files are over 100 lines with no contents: `cookbook.md` 172, `troubleshooting.md` 164, `identifying-files.md` 127, `token-budget.md` 116 |
| Avoid facts that go stale in the skill body; keep old behaviour out of the way | Six dated anecdotes in SKILL.md. Two stale instructions: `sc --on` (gone since the 2026-11-27 move to `./run-in`) and "If `wrapp-builder` doesn't exist yet" (it does) |
| Workflows: numbered steps with a checklist to copy, and validate → fix → repeat loops | The steps are numbered, but there's no checklist. The ladder is a good validation loop |
| Evaluate before writing: run a baseline, test with a fresh Claude, and watch which files it reads and which it never opens | Nothing. The skill is improved from port reports, which is good but slow: one data point per port |
| Description: third person, says what the skill does and when to use it, ≤1,024 characters, a bit "pushy" because skills tend to be under-used | 544 characters, says what and when, but written as an imperative ("Make a program…") |
| Explain the why rather than writing rules in capitals | No capitalised rules. Rules mostly carry their reason |
| Scripts for repeated, fragile steps; scripts handle their own errors; no unexplained constants | `identify.py` and `refs.py` do this. Reading Wine's logs is still done by hand each time (Cellar idea 1) |
| Subagents: a short description of when to delegate, a model per job, and only a short summary comes back | Ours already do this. `skills:` preloading and `memory:` exist now (below, not adopted) |

`claude plugin eval` (Claude Code 2.1.285 has it) runs eval cases against a
skills folder, with a no-skill baseline. It takes `prompt.md` and
`graders/*.md`, with graders of type `regex`, `tool_used`, `tool_order`,
`file_exists`, `llm` and `baseline`. That makes the evals in phase 0 cheap
to build.

## Phases

Each phase is committed on its own, in a worktree (`./sc worktree add
porting-skill`), and landed on main with a fast-forward.

### Phase 0: evals first, and a baseline

The guidance's first point is to measure before changing. A real port takes
hours and a screen, so the evals test **decisions**, not whole ports: given
a situation, does the agent take the right next step? None of them takes a
screen.

1. In `.claude/skills/port-program/evals/`, cases built from the six past
   ports, using small fixtures copied from their workspaces. The fixtures
   must hold nothing setup-specific (no host names or home paths). The
   cases:
   - **triggering**: about 10 prompts that should load the skill ("get
     Iji running", "what is this setup.exe?", "write a Wrappfile for…") and
     about 10 near misses that shouldn't ("why does the Old Clock wrapp
     crash?", "update Wine for every program", "add a Nancy Drew game to the
     catalogue")
   - **intake**: given a name and an installer, it makes the workspace,
     runs `identify.py` and briefs a `porting-researcher` before
     experimenting (`tool_order`, `tool_used`)
   - **identify**: given Icy Tower's installer, its log names Inno Setup
     and the silent switches (`regex`)
   - **route choice**: given a hybrid disc that ScummVM detects, it tries
     ScummVM first and doesn't treat detection as support (`llm`)
   - **stuck**: given a log with two attempts that fail the same way, it
     researches rather than trying a third tweak (`llm`)
   - **dialog**: given a Wine log with a message box, it reports the
     dialog's text from the log without taking a screenshot (`llm`,
     `tool_used`)
   - **fix order**: given a Wine bug fixed in a later release, it proposes
     the newer engine before a patch (`llm`)
   - **finish**: given a port at rung 3, it hands the bundle to a
     `porting-bundler` and keeps climbing rather than ending its turn
     (`tool_used`, `llm`)
2. Run them on today's skill and record the scores in `evals/README.md`
   with the date. This is the baseline every later phase is compared with.
3. Write in `evals/README.md` how to run the evals and when: after any
   change to SKILL.md, and at the end of each phase here.

Done when the suite runs with `claude plugin eval` and has a recorded
baseline. If the tool can't take a project skills folder, wrap the skill in
a local plugin under `evals/` that points at it, rather than moving the
skill.

### Phase 1: restructure SKILL.md to under 500 lines

Keep the procedure in SKILL.md, steps 1–9 and the ladder. Move the policy
out, keeping the wording, each with a one-line pointer left behind:

| Section today | Goes to |
| --- | --- |
| "Keep going until it's done": what's yours to do, what to ask, waiting | `reference/autonomy.md` (new). SKILL.md keeps the first paragraph and the "ending your turn is asking" rule, which are what steer behaviour |
| Ground rules on screens, slots and engines started by hand | `reference/test-mac-screen.md` (it already covers screens) |
| Ground rule on worktrees | One line plus a pointer to `docs/dev-cli.md#worktrees` |
| "Bound every wait" | `reference/troubleshooting.md`, next to its hang section; SKILL.md keeps the two-line rule |
| Engines and other software from their makers | `reference/autonomy.md` |
| Token spending | Already in `token-budget.md`; SKILL.md keeps three lines |
| Step 5's `wrapp-builder` and `--bundle` detail | `reference/cookbook.md` |
| "Which fix: a newer engine, then winetricks, then our own" | `reference/engines.md`, as "Fixing an engine's fault". SKILL.md keeps the order of the three in one line each |
| Step 8's bundle steps | Already in `.claude/agents/porting-bundler.md`; SKILL.md keeps when to hand over and the done-when |

Also:

- Delete the stale parts: `sc --on` (twice) and "If `wrapp-builder`
  doesn't exist yet".
- Move the dated anecdotes (Icy Tower 2026-11, Bioscopia, Ingenious) to the
  reference file whose rule they illustrate. SKILL.md keeps the rule.
- Add a **progress checklist** after the overview: steps 1–9 as `- [ ]`
  lines, copied into the porting log's top. This also goes into
  `log-template.md`, replacing the bare "Rung reached".
- Add a contents list to each reference file over 100 lines.
- Rewrite the description in the third person ("Makes a program that
  doesn't run on a modern Mac … run as a Second Chance wrapp. Use when
  …"), keeping its trigger words. The triggering evals check it didn't get
  worse.
- In the subagent definitions: write the descriptions in the third person,
  and add "use proactively at intake" to `porting-researcher`'s, as SKILL.md
  wants it started at once. Give `porting-player` and `porting-debugger`
  `model: inherit`, which says explicitly what they get today.

Done when SKILL.md is under 500 lines, `./sc lint`'s markdownlint passes,
and the evals score at least the baseline.

### Phase 2: Cellar's ideas in the skill

**2a. `scripts/wine-digest.py`, the Wine log digest.** This is the main
idea taken from Cellar. Only the standard library, run with `python3 -I`
like the others.

- **Input:** a wrapp's or build's log, or a stderr file. Optionally
  `--since <previous log>`.
- **Noise:**
  - drops the patterns in `Modules/wine/routine-errors.yaml`, read at run
    time so there's one list of routine errors, not two
  - counts and drops `fixme:` lines from channels with no `err:`
- **Output:**
  - by default, a summary of one to five lines: `err:` and `warn:` counts
    by channel, the first line of each distinct error, and
    `trace:msgbox` dialog text quoted
  - with `--since`, the errors that are new, resolved and persistent
    compared with the previous attempt
  - `--json` for more
- **Its own failures** are handled in the script: an unreadable file, or a
  log with no Wine lines, gets a one-line explanation, not a traceback.
- **Tests:**
  - a `tests/` folder beside the scripts, with two real logs from past
    ports (trimmed, without setup paths)
  - a check against each that the summary names the error the port's log
    says mattered (Icy Tower's exit hang, Iji's synthesiser)

  `identify.py` has no tests today. Add a first one in the same folder, so
  `scripts/` has a home for them, and run both from
  `evals/README.md`'s instructions.
- **SKILL.md step 5:** "after each attempt, run `wine-digest.py --since
  <last attempt's log>` and put its summary in the attempt's entry".

**2b. Read dialogs from `+msgbox`.**

- Add `+msgbox` to `troubleshooting.md`'s trace advice
  (`+seh,+loaddll,+msgbox`) and to `token-budget.md`'s light tools ("what
  does the dialog say?").
- Say that it misses windows a program draws as its own dialogs, which
  still need a look. Wine's `user32/msgbox.c` logs the text in
  `MSGBOX_OnInit`.

**2c. Compare each attempt with the last, and pivot rules.**

- **The log template:** the attempts get `Symptom:` and `Vs last:
  same | new | worse | fixed` lines, filled from 2a's `--since` output and
  the look.
- **Step 6 gets three rules**, each with its reason:
  - The same symptom twice means research before a third attempt. That's
    the existing rule, now checkable.
  - Three tweaks to one setting (a registry key, one ini file, one env var)
    mean step back and question the approach.
  - A fix that changed nothing gets reverted, and the log says so, so a
    Wrappfile doesn't collect steps nobody needs. That's "keep only
    what's needed", made concrete.

**2d. Engine families for Windows games.**

- **`identify.py`, for a folder:** reports the engine family from its
  files:
  - Build: `*.grp`, `*.art`, `game.con`
  - Unreal 1: `*.u`, `*.utx`, `*.unr`, `System/*.ini`
  - Westwood: `*.mix`
  - Blizzard: `*.mpq`
  - id Tech 2/3: `*.pak`, `*.pk3`, `baseq2/`, `baseq3/`
  - Unity: `UnityPlayer.dll`, `*_Data/`
  - Unreal 4/5: `*.uasset`, `*.utoc`
  - GSC: `*.db0`, `dmcr.exe`

  Each match also says whether the game has a source port or
  reimplementation, which is a route of its own.
- **`identifying-files.md`:** the same tells.
- **`engines.md`:** a short "Source ports" table to check before Wine:
  - Build → Raze or EDuke32
  - id Tech → the ports for each game
  - Westwood → Vanilla Conquer or OpenRA
  - Diablo → DevilutionX
  - Unreal 1 → OldUnreal's patches

  Each with whether it has a native Mac build, checked when written and
  dated.
- **The rule:** step 4's engine list gains "a source port of the game's
  engine" as a route after ScummVM, with the same "detection isn't
  support" test.
- **Not now:** a source port needs a module Second Chance doesn't have, so
  that route ends in "Needs a new engine", as any engine without a module
  does.

**2e. Wine knowledge from the review.**

- **`engines.md`:** dxwrapper (`Dd7to9`: DirectDraw and Direct3D 7 to
  Direct3D 9, which wined3d handles) as an **untested** candidate for
  early 3D games that cnc-ddraw (2D only) can't help. Try it on the first
  Direct3D 7 port and record what happens.
- **`troubleshooting.md`:**
  - Unreal 1 games: set the renderer in the game's ini (`D3DDrv`, not
    Glide) by editing the keys. Never rewrite the ini, which is generated
    from `Default.ini` and needs all its entries.
  - `WINE_CPU_TOPOLOGY` is Proton's and is ignored by our Wine, so a
    program that needs one CPU needs something else. Before writing this,
    check whether our 11.x builds have it (grep the wine-mac-binaries
    source) and say which.

**2f. Find similar programs from bundles.**

- **The manifest:** gains `notes.engine-family` and `notes.graphics-api`,
  so `sc bundle list --where notes.graphics-api=direct-draw` finds programs
  like the one being ported.
- **Check first:** whether the manifest schema already allows any key under
  `notes`. If it does, this is only the skill telling the bundler to fill
  them. If it doesn't, the keys are added to the schema and
  `docs/program-bundles.md`.
- **Fill them in** for the shipped bundles while there. The Nancy Drew
  games' graphics API is in their `GameInfo.graphics`.

**2g. Watch how the skill is used.** The guidance's way of finding what to
cut or promote is to see which files are read. Two changes:

- **The report template gains** "Skill files read, and which were no help"
  next to "Looking: what it cost".
- **Each phase-end eval run** notes which reference files the runs opened.
  A file never opened is reconsidered; one opened on every run is a
  candidate to move into SKILL.md.

Done when 2a–2g are in, the evals score at least the baseline, and the
"dialog" and "stuck" cases are expected to pass.

### Phase 3: dialog text in the wrapp's log (Second Chance)

1. **Change the default.** `Wine.defaultWineDebug`
   (`Packages/Modules/wine/Sources/WineKit/Wine.swift:46`) goes from
   `-all,err+all` to `-all,err+all,trace+msgbox`.
2. **Check, before committing:**
   - The line's form on our Wine 11.x, in a slot, with any program that
     shows a message box (a bundle's game started with a missing data
     file, or a tiny test program run with `sc wrapp wine`).
   - What a detailed failure report carries from the log, and that the
     redaction rules cover a path inside a dialog's text. A basic report
     carries no message text.
   - That `WINEDEBUG` isn't part of any layer key (`docs/wrapp-build.md`
     #the-layer-cache). If it is, the build side keeps the old value, so
     nothing is rebuilt for this.
3. **Use it.** When `GameQuitCheck` reports a quit as a failure, its log
   line includes the last dialog text seen, if any. Whether the failure
   screen should ever show it is not in this plan: it's the program's
   words, not ours.
4. **Document and test:**
   - Update AGENTS.md's `SECOND_CHANCE_WINEDEBUG` paragraph,
     `docs/logging.md` and `docs/wine-in-process-helpers.md#quit-watch`.
   - Add a unit test for pulling the dialog text out of a log line.
   - Run `./sc test unit` and `./sc lint`.
   - Run the integration tests of two shipped Wine programs in a slot (one
     Nancy Drew game, Iji), since every Wine program gets the change.

Done when it's committed as `feat(wine): message box text in the wrapp's
log`.

### Phase 4: measure, and the next real port

- Run the evals on the result and record the scores beside the baseline,
  with the changes that moved each case.
- The next real port is the true test: its report says whether
  `wine-digest.py` and the attempt comparison saved anything (the existing
  "Could be better" section and 2g's new line), and the skill is adjusted
  from that.
- Move this plan to `docs/historical-plans/` with the date it finished
  (the AGENTS.md table row with it). Leave out anything setup-specific.

## Considered and not adopted

- **An agent configuring each player's copy at launch (Cellar's core).**
  The review says why: it's non-deterministic, costs the player, and our
  players can't judge it.
- **A shared community store of working setups.** Our bundles are that
  store, with tests. Cellar's has three games.
- **Cellar's allowlists for env keys, registry roots and web domains.**
  They guard an unattended agent on someone else's Mac. Our porting runs
  under Claude Code's permissions, in slots, with the user's rules in the
  skill.
- **Mechanical spin detection** (a hook counting repeated builds or
  launches). The log comparison in 2c does the same job in a way the agent
  reasons about. A hook only if ports still loop after 2c.
- **`skills:` preloading for the subagents.** Preloading would put the
  whole skill in each subagent's context, which costs more than the few
  reference files each one's body names. Stay as it is.
- **`memory:` for the subagents.** The porting log is their shared memory,
  and having one author (the lead) is deliberate (`reference/subagents.md`).
- **`context: fork` for the skill.** A port is led interactively and hands
  work to subagents itself. A forked skill returns only a summary.
- **Cellar's mapping from errors to fixes** (a page fault → `vcrun2019`).
  Too crude. The digest reports and the agent decides.

## Decided (2026-12-06, the user)

1. **The evals are committed**, in the skill's `evals/`.
2. **`trace+msgbox` goes to every wrapp** (phase 3).
3. **`notes.engine-family` and `notes.graphics-api` are filled in for every
   shipped bundle**, not only new ports (2f).
4. **No baseline port.** The pinball disc only drove `identify.py`'s disc
   fixes (`f5c85fbb`, `20c60797`), which are done.
