# Token budget: what looking costs, and when it pays

Written 2026-11-05 for Claude Opus 5.5 (the model this skill runs on, through a
Claude subscription). Check [Anthropic's vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
when the model changes: the numbers below are its "high-resolution" tier.

## Contents

- [What a picture costs](#what-a-picture-costs)
- [A turn costs more than a small picture](#a-turn-costs-more-than-a-small-picture)
- [A picture keeps costing after it's read](#a-picture-keeps-costing-after-its-read)
- [When each kind of look pays](#when-each-kind-of-look-pays)
- [Measuring it](#measuring-it)
- [The rules in short](#the-rules-in-short)
- [Improving the tools](#improving-the-tools)

The commands named below are `sc puppet`'s (`docs/dev-cli.md#puppet-sessions`): `do`
replies with what changed, `wait`, `text` (OCR), `shot`, `log --count`. A whole screen
(a prompt, an installer) is Screen Slots' `screenshot` of the slot.

## What a picture costs

An image costs **⌈width ÷ 28⌉ × ⌈height ÷ 28⌉ tokens**. Anything with a long edge
over 2,576 px, or over 4,784 tokens, is scaled down to fit, so 4,784 is the most one
image costs.

| What | Pixels | Tokens |
| --- | --- | --- |
| A crop around a button or a line of text | 300 x 200 | 88 |
| A DOS game's frame | 320 x 200 | 96 (too small to read well: send it at 2x, 640 x 400, for 345) |
| A Windows game at 640 x 480, as the game draws it | 640 x 480 | 414 |
| 800 x 600 | 800 x 600 | 638 |
| 1024 x 768 | 1024 x 768 | 1,036 |
| ScummVM's 2x window, or a window shot of a 2560 x 1440 screen | 1280 x 992 | 1,656 |
| 1080p | 1920 x 1080 | 2,691 |
| A 2560 x 1440 screen, whole | 2560 x 1440 | 4,784 |

For comparison, a line of text is about 10–20 tokens, and an OCR listing of a
dialog or menu is about 100–300.

## A turn costs more than a small picture

Every tool call is a turn, and every turn re-reads the whole context. Most of it
comes from the cache, at a reduced rate, but it still counts. Deep into a long
session that is tens of thousands of tokens a turn. So:

- **One look that answers beats three cheap ones that don't.** A 640x480 frame
  (414 tokens) costs less than the extra turn it saves. Climbing from `state` to
  `text` to `ask` to a picture, one call each, is the expensive way.
- **Ask for everything you'll need in one call.** Chain commands in one shell call,
  and prefer tools whose reply carries the outcome, the change and the text at once.
  Steps that need no judgement between them go in one `do` with `--then`
  (`do <name> key escape --then "key down" --then "key return"`), each step
  still replied to.
- **Text isn't free either.** Tool output stays in the context too. A 30-line
  listing costs about what a game frame does. Ask for what's needed (`--max`,
  `grep`, counts), not everything.

## A picture keeps costing after it's read

- **It stays in the context** for the rest of the session, or until it's
  compacted, and every later turn carries it. Cached reads are cheaper than new
  input but still count toward the subscription's usage. Ten full screenshots early
  in a long session are still being paid for hours later.
- **The context fills, and compaction comes sooner.** Compaction summarises and
  loses detail.
- **Over 20 images in one request,** every image gets a stricter size limit,
  earlier ones included.

So the cost of a look is its tokens times how long the session goes on. That's the
case for doing picture-heavy work (playing through a game, comparing many frames)
in a **subagent**: its pictures die with it, and only its text report comes back.

## When each kind of look pays

Commands are `sc puppet …` (`docs/dev-cli.md#puppet-sessions`), run in a slot:
`./run-in puppet <verb> <name> …`.

| Situation | Usually best first | Why |
| --- | --- | --- |
| Did my click/key do anything? | `do`'s reply: `changed N%`, new windows, program ended | A yes/no question; a picture adds nothing |
| Is it still loading / black / playing video? | `wait --still <s>` / `--change`, `log --count` | Measured from thumbnails; the log says why |
| What did that message box say (a Wine program)? | The wrapp's log: `trace:msgbox` has its text (`scripts/wine-digest.py <log>` quotes it) | Free, and there after the box has gone; a program's own dialog windows aren't traced |
| What does this dialog / menu say, and where? | `text` (OCR, with points to click) | Real text and its place; Bioscopia's whole main menu came this way |
| Where's the button labelled X? | `text`, then `do click` at its centre | OCR gives the box |
| Which screen am I on (one seen before)? | `text`; named screens are planned (`screen`, not built) | |
| A screen nothing has described yet | **Look at it** (`shot`; ~285 tokens at 0.4 of 1280x992) | The context of a whole screen is what you need; a summary may mislead |
| A nearly black screen with hidden buttons | One `shot`, brightened here (`magick in.png -level 0%,25% out.png`) | Bioscopia's start button was invisible until brightened |
| Something's wrong and I don't know why | **Look**, plus `log --count` | Understanding beats checking; one picture can save several wrong turns |
| Where are the hotspots in a painted scene? | Look; a hover probe is a candidate (not built) | Local models fail on game art |
| Does it look right (colours, scaling, glitches)? | **Look**, ideally beside a reference picture | A judgement only you can make |
| Many routine steps to reach a point | A **subagent**, or a script of commands | Keeps their pictures out of your context |

**What the tools get wrong:**

- `shot` and `text` never capture above the window's own scale: an OpenGL game's
  surface comes back at its own size in a corner of a bigger picture.
- OCR misreads pixel fonts ("ialo" for "into" in Lure); the boxes are still right.
- `changed 0%` after a click can mean it missed: check with a key you know works
  (ScummVM's Ctrl-F5 opens its menu) before blaming the game. A small change says
  where it was (`changed <1% at 312,240 180x24`): on a menu that's the highlight
  moving. A screen slow to redraw can still read 0% at the default `--wait`
  (Tyrian's submenu took over a second): try `--wait 1.5` before deciding
  nothing happened.

**Rules of thumb:**

- **Look yourself when** being wrong would send you down a path, or when you're
  deciding what to do next on a screen you haven't seen.
- **Use a light tool when** you know what you expect and only need to confirm it.
- **A local model's answer is a hint, not a fact,** unless it says it's confident
  and a second signal (OCR, the outcome, the log) agrees.
- **Crop rather than shrink to read small text.** A shrunken screen loses the text.
  The vision docs advise against cropping out context just to enlarge text, so crop
  to the area, not the word.
- **Under about 200 px**, the vision docs warn of hallucinations. Send small game
  frames at 2x.

## Measuring it

Each porting log notes:

- the pictures read (`port-record.py usage` counts them, per session and
  subagent), and roughly their sizes;
- what the light tools answered instead;
- where a light answer misled you, and what looking would have saved.

The tokens themselves, per session and per subagent, are in `port.json`,
written by `scripts/port-record.py usage`. Compare ports from that file,
not from estimates.

That's how this file's advice, and the tools, improve.

## The rules in short

**Spend tokens where they buy the most progress.** The aim is the
cheapest *route* to the right answer, not the cheapest single look. A
picture that shows at once what's really going on can save several wrong
turns, which cost far more than the picture. So prefer the light tools for
routine questions, and use your own eyes whenever you judge they're the
quicker way to understand. Read [reference/token-budget.md](token-budget.md)
for the costs and when each kind of look pays.

- **Light by default:** a log line, OCR, whether the picture changed, a
  named screen, a local model's one-line answer. These answer "is it
  loading?", "did the click do anything?", "what does the dialog say?" for
  tens of tokens.
- **Look yourself:** when something's new, puzzling or looks wrong; when a
  light answer is unsure or doesn't add up; when you're about to decide
  where to go next; or when the quality of the port is the question. Even
  then, a crop or the game's own resolution often does as well as the
  whole screen.
- **Long or picture-heavy jobs go to a subagent** (below), so their
  pictures and logs stay out of your context.
- **This is about how to look, never a reason to do less** or to stop
  early: an unfinished port wastes everything spent on it.
- **Logs:** filter and count them (`grep … | sort | uniq -c`) rather than
  pasting them.
- **The porting log is the shared memory,** so neither a later session nor
  a subagent rediscovers anything.

## Improving the tools

**Improving the tooling** (scripts here, and the toolkit that drives programs,
`docs/historical-plans/2026-11-06-puppet-toolkit.md`) follows the same rule as
spending tokens:

- **What a tool prints by default is what an agent needs to decide its next
  step, in as few tokens as that takes:** a one-line summary, numbered refs,
  paths to the images rather than the images.
- **More is on request:** `--json`, `--verbose`, a picture.
- **Prefer a local, deterministic or on-device answer** (OCR, fingerprints,
  a local model) when it's as good as a paid model's, and say how sure it
  is, so the agent knows when to look for itself.
- **The test for a change:** fewer tokens or fewer steps on a real port,
  shown in its porting log.
- **Don't build what no port has needed.** Note an idea as a candidate,
  and build it when a port wants it.
