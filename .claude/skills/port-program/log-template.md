# <Program> — porting log

Started YYYY-MM-DD. Rung reached: **0** (update as it climbs; see the ladder in SKILL.md).

- [ ] 1. Intake: workspace, inputs hashed, researcher started
- [ ] 2. Identify: identify.py, unpacked to the program, the four questions answered
- [ ] 3. What others know: each source's verdict logged
- [ ] 4. Routes listed, the best one chosen (Decisions)
- [ ] 5. Wrappfile iterated, one change per attempt, each compared with the last
- [ ] 6. Each failure researched before a third try; stuck routes logged as stuck
- [ ] 7. Rung reached, with evidence (target: 5)
- [ ] 8. Bundle committed at rung 3+ (porting-bundler)
- [ ] 9. Report written, skill improved, everything stopped and cleaned up

## What it is

- Title, maker, year, platforms it was released for:
- Where it legitimately comes from (and the licence):
- Made with (engine/authoring tool):
- Needs (from its README/requirements/installer):

## Inputs

| Input | Where from | sha256 | size |
| --- | --- | --- | --- |

## Identification

What `identify.py` and unpacking showed: platforms on it, executables and their
types, installer family, protection, disc layout.

## What others know

| Source | Verdict |
| --- | --- |
| ScummVM `--detect` | |
| CrossOver CrossTie | |
| Porting Kit | |
| Lutris | |
| PCGamingWiki | |
| WineHQ AppDB | |
| Other (Macintosh Garden, eXo, …) | |

## Routes

Each way it could run (engine × platform build), and what's known of each.

## Decisions

What you chose without asking (a route, a switch between routes, a change to a module,
software fetched, a permission granted in a slot), why, and what else was possible.

- <date>: <choice> — <why>; else <alternatives>

## Waiting on the user

Questions only the user can answer, and what you did meanwhile. Empty is normal.

## Attempts

### 1. <what was tried>

Wrappfile change / command → result (screenshot path, log lines that matter).

- Symptom: <what was seen>
- Vs last: same | new | worse | fixed
- Wine errors (`wine-digest.py <log> --since <last log>`): new …; resolved …; persistent …

## Where it writes

Saves, settings: the paths, and the volumes they became.

## Result

The rung reached and its evidence; what's below the next rung; routes not taken.

## How to play it

From the manual, a walkthrough or play: how to get from the start to each place the
tests and checks need (a new game, the first scene, a save point), and what each
should look like. Sources linked.

## Subagents' notes

- <date> <type>: <one line> → `notes/<file>.md`

## User input

Each time the user was asked something or stepped in. The script counts and
lists them between the markers (`port-record.py usage`). Below the end marker,
write a line for each one: why it needed the user (a decision only they can
make, something physical, an access or permission, a correction, a nudge
because you'd stopped), and whether it could have been avoided. If it could,
say what would have avoided it, and add that to "Could be better".

<!-- port-record:user-input:start -->
<!-- port-record:user-input:end -->

- <time>: <kind> — <why it needed the user>; avoidable: no | yes, <what would have avoided it>

## Sessions and tokens

Each session that worked on the port (or, for a port led by a subagent, that
subagent), the subagents under it and their tokens.
`scripts/port-record.py usage <workspace>` writes the table between the
markers. Don't edit it by hand: rerun the script.

<!-- port-record:sessions:start -->
<!-- port-record:sessions:end -->

## Looking: what it cost

Pictures read (the count is in "Sessions and tokens"; roughly what size); what light tools answered instead; any
light answer that misled, and what a look would have saved
(`reference/token-budget.md`).

## Screen changes

Settings changed and windows hidden on the test Mac while working (Do Not Disturb,
an app's notifications…), each ticked off when put back
(`reference/test-mac-screen.md`).

- [ ] <change> (was: <before>)

## Could be better

As it happens, a line for each thing that cost time and could be avoided next time: in Second Chance, `sc`, a module,
the bundle format, the skill. The problem, what it cost, what you'd change. `report.md`'s "Suggested improvements" is
written from these.

## Lessons for the skill

What went into which reference file (or should).
