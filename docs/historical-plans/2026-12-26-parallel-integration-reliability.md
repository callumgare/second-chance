# Plan: full integration runs across slots pass, with no reruns

## Context

A full integration run (`./run-in shards 4 -- test integration --source all`)
builds and launches games in four slots at once. On 2026-12-18 it failed 15
games, a different set each time, and most passed when run again by
themselves. Rerunning hid the question: a player's Mac can be busy too.

**The goal:** a full run passes, first time, with every failure on the way
explained, reproduced, and fixed where it starts.

**The rules that shaped it**, set as the work went on:

- No retries and nothing made easier for the tests. The first plan had stuck
  launches noticed and started again, and `147a0a8d` did it; it came out
  again (`46cbbf3c`), as a test that quietly relaunches hides what a player
  would meet. If something must be tried again, the wrapp does it, for
  everyone.
- Work out why before restarting or resetting anything, as a restart destroys
  the evidence.
- A cause counts as found when it can be made to happen on demand. The notes
  kept what was shown apart from what was inferred.

## What was wrong

It wasn't one fault with "load" as its name. Each failure under load was a
limit, a lock or a shared resource that only a busy Mac reaches.

| What failed | Why | What changed |
| --- | --- | --- |
| Discs that never mounted | macOS's disk probes hung because the Mac's 16 MB store for pipes was full: Wine programs' output, and process listings closed late | Wine's output is read from socket pairs (`38b4f677`), listings are closed at once (`b8223558`) |
| Big Fish games, trials most of all, that ended without starting | The game service ignores its copy protection's answer after about 60 s, and that work alone takes about 35 s under Rosetta | The launch clock ([big-fish.md](../big-fish.md#the-launch-clock)) |
| A trial's Play that did nothing | Pressed before the Game Manager had found its game service | Play waits for that (`fb788bf6`, `b93b7baf`) |
| Programs frozen for minutes as they started another, or freed a library | Under Rosetta, `fork` and `dlclose` wait for every other thread to stop, and a starved one doesn't | Wine 11.23 build 9 ([wine.md](../wine.md#rosetta-stopping-every-thread)) |
| The wrapp itself freezing | The same family, in the wrapp's own process | The wrapp runs natively (`7e84f6e8`) |
| ScummVM games with no window | A deadlocked macOS service kept ScummVM waiting for its voices | No voices unless the player uses speech (`5e1f13d5`) |
| Launches timed out while `ps` hung | The kernel holds every `ps` at times | Processes are read one by one meanwhile (`ef06f3b4`) |
| Fullscreen games left minimised | They minimised themselves after losing focus to another program's panel | Restored once focus is back (`bb520b96`) |
| Steam installs failing on a dropped connection | The build failed at once | It waits for Steam to reconnect (`da788313`) |
| A test that couldn't read the screen | macOS deletes its text recognition models when the disk is nearly full, and a process that had them open can't recover | Read in a new process (`4bb35d66`) |
| Programs that ran, but whose test found nothing | macOS had deleted its text recognition models, compiled them again for every user at once, and the test's first look took over two minutes of the program's two | Compiled before the program is launched, and a look that slow isn't counted against it ([testing.md](../testing.md)) |
| Steam hung for good while installing | One of macOS's own threads crashed in it, and Wine couldn't end the program | Wine build 9 ends it ([wine.md](../wine.md#a-crash-in-one-of-macoss-threads)); why the thread crashed isn't known |

## How it went

Failures per full run (of about 86 games it could test): 15, then 10, 3, 5,
5, 4, 5, 5, 1, 6, 1, 1, and 0. Fixing one fault let runs get further into
the next, and several rises were a new fault rather than an old one back.
Runs stopped early aren't counted.

The run with no failures (2026-12-25) took two hours: 86 passed, 50 skipped
as games the test accounts don't own, and 13 not run as their installers
weren't on that Mac. It ran on a test build of Wine with the same patches as
build 9. Three runs in a row on the published build were to follow.

_Added after implementation, 2027-01-01 (Claude, for Callum Gare), to record
how that went:_ three full runs in a row on the published build passed with no
failures, each with 91 passed, 50 skipped and 8 programs with no installer.
They took between 2 h 10 min and 2 h 35 min. Two programs that need otvdm,
I SPY Spooky Mansion and The Lost Mind of Dr. Brain, were left out, as its
download had gone. An earlier try, started with 23 GB free, was stopped when
the disk filled: each slot's build gate counts the Mac's free space as its
own.

Two early answers were wrong and came out again. The Big Fish trials were
first put down to another account running the Game Manager, and the tests
made to take turns (`3f0db4e3`, gone in `901d91ea`): several at once only
made the slow step slower. And a wait on the game service's window was a
guess that a trace disproved.

## What was learnt

- **Free space matters as much as CPU.** A run writes about 16 GB in its
  first minutes. Under about 12 GB free macOS deletes what it can, which
  caused one failure and preceded another. Start with 35 GB. Cached layers
  deleted from the slots alone free little: Screen Slots keeps a shared copy
  of each and gives it back.
- **A frozen program's stack said more than its log**, and a spindump more
  than a sample, as it shows which threads were runnable and never ran.
- **An isolating program of a few dozen lines settled arguments** that days
  of runs couldn't: a fork under load, a pipe store filled up, a lock held as
  its thread is stopped.

## Left open

- Why macOS's thread crashed in Steam (seen once).
- Loading a library for the first time under Rosetta can still wait.
- Lost Queen's disc edition froze once in about 40 launches, not explained.
- Rosetta's translation service stopped answering for 22 hours after a run,
  so no newly built Intel program could start, and then recovered by itself.
  Neither is explained; a debugger attached to an Intel program is suspected.
