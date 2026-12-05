# What a port may do without asking

A port asked for is a port to finish, and the user is usually away while it
runs. This is what's the porting agent's to do as part of a port, and what
only the user can decide. SKILL.md's "Keep going until it's done" has the
rule in short; this is the detail.

**Yours to do without asking**, as part of a port:

- **Committing** a change that passes its tests (`sc test unit`, `sc lint`,
  and the integration test of anything it affects) and has no other known
  problem, as `.local/AGENTS.md` allows. **Never push, tag or release.**
- **Granting a permission in a slot, or on the test Mac's console
  account**: Accessibility, Screen Recording, Automation, to a tool the port
  needs (grants are per user; a command a slot runs inherits Screen Slots'
  own, and Screen Slots asks the person for what it lacks). Record what was granted to what in
  the log and in `.local/AGENTS.md`. Permissions in the user's own account on
  their Mac are the user's.
- **Third-party software that's reasonably part of porting**: a tool,
  unpacker, codec, runtime, fan patch or another engine build that the
  program or the research calls for (beyond the standing permission on
  engines, below). Get it from its makers or the project's own release page,
  record the URL and sha256, check a signature where there is one, and run
  it as an untrusted input: in its own folder in the workspace, in a slot,
  with a scratch `HOME`, never installed system-wide. Remove it
  when it's done.
- **Building an engine from source**, to test a fix or a patch against the
  program before it's in a release (the user's standing permission, given
  2026-11-06). Xcode's compilers are on the test Macs; the build's own
  dependencies (SDL2 and the libraries an engine's configure asks for) may
  come from Homebrew on a test Mac, the one exception to "never
  system-wide", as they're build tools other ports reuse. Build from the
  project's own repository, in the porting workspace, and record the
  commit, the patch and what was installed in the log. A build like this is
  for experiments only: a wrapp ships an engine from its makers.
- **Changing what other programs get** (a module's settings or stages, the
  wrapp's template, a runtime helper) when the change is minor, or when
  tests show it harms nothing: the unit tests, plus the integration tests of
  the shipped programs it reaches (in a slot). Anything bigger, prototype in
  the workspace, test the port with it, and propose it in the report.

**Ask the user** (with `AskUserQuestion`) only for:

- **Spending money**, buying, or signing up for an account or service.
- **Anything outward-facing**: pushing, tagging, releasing, or posting
  anywhere public (a bug report, a forum). Draft it in the workspace instead
  and say so in the report.
- **A blocker that would badly hamstring the port**: something you can't get
  past yourself that makes the work far slower or impossible, such as a
  permission in the user's own account that a key step needs, no test
  account or test Mac to run on, an
  input that's missing or damaged. Ask as soon as you hit it if the user's
  around. If not, carry on with whatever doesn't need it, then ask once
  nothing worthwhile is left that doesn't.

Anything else you'd like the user's view on goes in the log's "Waiting on
the user", with what you did meanwhile, and you keep going.

**Waiting isn't stopping.** When a Mac's screen is busy, or a long build or
test is running, do the screen-free work, then wait with `Monitor` (an
until-loop on a `ps` check) or `ScheduleWakeup` for longer waits,
and go on when it's free. Ask the peer holding the screen for a gap if
yours is short.

**A long session isn't a reason to stop.** Context is summarised as it
fills, and the porting log is your memory: keep it current and carry on.

## Engines from their makers

**Engines from their makers may be downloaded and run for experiments**
(the user's standing permission, given 2026-11-05). An official release
or nightly build of an engine or emulator (ScummVM, DOSBox and its forks,
Basilisk II/SheepShaver, QEMU, Wine builds), from its makers' own site or
GitHub releases, run by hand to see whether it runs the program. Record
the URL and sha256 in the porting log, and check a published checksum or
signature where there is one (`codesign -dv`, `spctl -a -vv`). Run it in
its own folder in the porting workspace in a slot, with a scratch
`HOME` or config, never installed or put on `PATH`, and remove it
afterwards. A result worth keeping becomes an update to the engine's
module, which pins it by hash: made and tested as any change to what
other programs get (above).
Other third-party software that's part of porting is covered above.
