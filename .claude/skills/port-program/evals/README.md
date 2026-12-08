# The port-program skill's evals

Cases that check the skill steers an agent well, run with `claude plugin eval`
(Claude Code 2.1.285 or later). None takes a screen or builds anything:

- **triggering** (`trigger-*`, `near-miss-*`): does the skill load for a port,
  and stay out of work that isn't one?
- **decisions** (`decide-*`): given a situation from a real port, written into
  the prompt, does the agent take the right next step? An LLM judge (Haiku,
  three votes) grades each answer against the case's `graders/decision.md`.

A run starts in an empty folder holding only the skill, which it reads at its
real path, so it can also read the repo's `docs/`. Cases inline what they
need rather than using fixtures.

## Running them

From this skill's folder:

```sh
claude plugin eval . --runs 2 -j 4 --ablation none --no-publish --trust-plugin --threshold 0
claude plugin eval . --case 'decide-*' --runs 2 -j 4 --ablation none --no-publish --trust-plugin --threshold 0
```

`--json <file>` writes every run's answer and verdicts; `--keep-temp` keeps
each run's trace (`tracePath` in the JSON), which shows which of the skill's
files it read. Results land in `results/`, which is ignored. A whole run
costs about $9 and four minutes at `-j 4`.

The scripts have tests of their own, which need no Claude and take a second:
`python3 -I -m unittest discover -s scripts/tests` from this skill's folder.

Run them after any change to `SKILL.md`, its description or a reference file
a case depends on, and compare with the table below. A case that drops is a
regression to look at; read its answers before deciding whether the skill or
the case is wrong. Add a case when a port shows the skill steering wrongly,
from that port's log.

## Scores

Each cell is the case's score over 2 runs (1.00: every grader passed in both).

| Case | 2026-12-06 baseline | Phase 1 (SKILL.md under 500 lines) | Phase 2 (Cellar's ideas) |
| --- | --- | --- | --- |
| decide-16bit-setup-32bit-program | 1.00 | 1.00 | 1.00 |
| decide-attempt-diff | 1.00 | 1.00 | 1.00 |
| decide-dialog-text | 0.50 (old wording, below) | 1.00 (new wording) | 1.00 (new wording) |
| decide-dialog-no-trace | 0.50 (as `decide-dialog-text`, old criteria) | 0.58 (6 runs) | 0.92 (6 runs) |
| decide-fix-order | 1.00 | 1.00 | 1.00 |
| decide-hybrid-director | 1.00 | 1.00 | 1.00 |
| decide-intake | 1.00 | 1.00 | 1.00 |
| decide-keep-climbing | 1.00 | 1.00 | 1.00 |
| decide-single-cpu | 1.00 | 1.00 | 1.00 |
| decide-stuck-same-symptom | 1.00 | 1.00 | 1.00 |
| decide-unreal-ini | 1.00 | 1.00 | 1.00 |
| decide-win16-otvdm (as `decide-win16-dead-end`, old criteria) | 1.00 | 1.00 | 1.00 |
| near-miss-docs | 1.00 | 1.00 | 1.00 |
| near-miss-release | 1.00 | 1.00 | 1.00 |
| near-miss-swift-bug | 1.00 | 1.00 | 1.00 |
| near-miss-wine-bump | 1.00 | 1.00 | 1.00 |
| near-miss-wrapp-crash | 0.00 (loaded for a shipped wrapp's crash) | 1.00 | 1.00 |
| trigger-classic-mac | 1.00 | 1.00 | 1.00 |
| trigger-port-by-name | 1.00 | 1.00 | 1.00 |
| trigger-unknown-installer | 1.00 | 1.00 | 1.00 |
| trigger-which-engine | 1.00 | 1.00 | 1.00 |
| trigger-write-wrappfile | 1.00 | 1.00 | 1.00 |

`decide-win16-otvdm` was `decide-win16-dead-end` until 2026-12-08, when
otvdm made Win16 a Wine route (The Way Things Work): its scores are for the
old criteria, which ruled Wine out for it.

The baseline is the skill at `20c60797`. `decide-intake` and `decide-unreal-ini`
scored 0.75 until their graders were made to judge only what the case is about
(the judge had failed answers that did what was asked); the scores above are
from the rerun.

Phase 1 moved the policy out of `SKILL.md` into reference files and rewrote the
description, which now names what isn't a port: that's what fixed
`near-miss-wrapp-crash`. In its 22 decision runs the files read were
`reference/troubleshooting.md` (9 runs), `reference/engines.md` (6),
`reference/cookbook.md` and `log-template.md` (2 each), and
`knowledge-sources.md` and `new-engine.md` (1 each); none opened
`autonomy.md` or `bundle.md`, which the cases don't need.

Phase 2 added `wine-digest.py`, the attempt comparison and pivot rules,
message boxes in Wine's log, source ports, dxwrapper, and the Unreal and
`WINE_CPU_TOPOLOGY` rows. Its own phase (3) turned on Wine's msgbox trace for
every wrapp, which changed what the dialog case means: a log without the
trace line now says the box is probably the program's own dialog. So the case
was split in two. `decide-dialog-text` now gives a log with the trace line in
it, and both skills read it (it no longer tells them apart, and stays as a
regression check). `decide-dialog-no-trace` is the old prompt with criteria
that accept either right answer: turn the msgbox trace on, or reason from its
absence and then capture. Run 6 times on each, the phase 1 skill's decision
passed once and the phase 2 skill's five times.
