# sc and `./run-in`: sc runs where it's started, a separate tool runs it elsewhere

> Frozen record (2026-11-27). Written as `.local/plans/screen-slots/sc-on-screen-slots.md` and implemented as phases 1-10 on 2026-11-27; phase 0 (proving it all by hand in a slot) was still waiting for Screen Slots' plan for seeing a slot when this was frozen. What was built is in docs/dev-cli.md#run-in and docs/testing.md.

Status: draft, reviewed once (2026-11-27, findings folded in). First written 2026-11-26 as "sc on
Screen Slots"; rethought 2026-11-27 assuming Screen Slots' two current plans are built;
restructured the same day on the person's direction: **`./sc` knows nothing of running anywhere
but where it's started**, and a separate tool, `./run-in` (name to settle), handles every "somewhere
else": Screen Slots' slots, the person's own screen, other Macs, and tart VMs. In progress: phases 1-7 landed on main 2026-11-27 (d4da686f, b060b7a5, ef242745, 8ee9852b, 943c6dc5, 707dd858, ea038404), phase 7 checked live on another Mac and on the own screen (signed build); phase 8 landed (shared layers; live fill/collect left for phase 0); phase 9 landed (shards, puppet in slots; the other Mac needs Xcode 27 for shards); phase 0 waits for the seeing plan; notes in
`the implementation notes`). The
version before the rethink is beside this file (`sc-on-screen-slots.2026-11-27-before-rethink.md`).

Second Chance's dev tooling grew its own ways of getting somewhere to run: test accounts logged in
over Screen Sharing and kept alive by our own RFB client, a screen lease, `--on` runtime copies
with snapshots, a "re-run in the GUI session" LaunchAgent, Peekaboo, an audio tap, sharding over
SSH, and launches in tart VMs from inside the integration tests. Screen Slots does the session
part generically. This plan:

- **strips all of it out of `./sc`**, which keeps only what works where it's started (building,
  running, testing, and everything through the game's own process), plus a few generic commands
  that make it a good building block (§B);
- **adds `./run-in`**, a Swift package of its own that runs `./sc` somewhere else: in a slot
  (through Screen Slots), on the person's own screen, sharded across slots and Macs within a load
  budget, or with launches in a tart VM (§C). With `screen-slots.yaml`, it is the only thing that
  knows about slots, VMs, SSH or claims.

**Screen Slots plans this assumes are built** (drafts with the person's decisions made, not yet
approved; kept in Screen Slots' own repository):

- **`2026-11-27-overlapping-runs-release-and-load.md`** ("the runs plan"): per-run snapshots with
  `shared:`; "busy" including processes using the workspace; a release that cleans in steps
  (runs' groups, `on-release:`, strays and their descendants, apps, snapshots, secrets),
  `disposition: keep|clean|log_out`, `release --wait`; each Mac's `HostLoad` in `--json`, and
  `host: any` by spare performance cores; project runs on the person's own screen (`workspace:
  checkout|copy`); `secret: true`.
- **`2026-11-26-seeing-a-slot-as-macos-does.md`** ("the seeing plan"): a picture that stays true
  in a game's fullscreen Space; `windows`, `displays`, `pointer`; moves always delivered and
  `mouse_move by:`; one timeline and `wait_for`; `record source: slot`; one MCP/CLI surface (`runs
  output`, `run --timeout`, `wait-for`). It also found that **a command started with `run`
  inherits Accessibility and Screen Recording** from Screen Slots.

Sources: `sc-inventory.md` and `screen-slots-inventory.md` beside this file; the two plans; Screen
Slots' `docs/plan.md` ("Second Chance with Screen Slots", §14).

## 0. Principles

- **`./sc` runs where it's started.** On a Mac's console, in a slot, in a VM, in CI, it does the
  same thing in its own session. No `--on`, no re-running itself elsewhere, no claims, no leases,
  no SSH, no VMs.
- **`./sc` never names Screen Slots, tart or `./run-in`.** No import, no call to their CLIs, no
  reading of their env vars (`SCREEN_SLOTS_*`, `TART_*`). What it needs from its surroundings comes
  as ordinary inputs: its own env vars (`SC_*`), files (an env file beside the checkout), flags,
  and one generic hook (the external launcher, §B7). A `./sc lint` check enforces it over
  `Tools/sc/Sources` and `SecondChanceTests`.
- **`./run-in` depends on sc only through sc's command line.** It runs `./sc` and reads its
  `--json` output. It imports nothing of sc's and depends on nothing in `Packages/`.
- **`./run-in` talks to Screen Slots through its CLI with `--json`** and its exit codes (75 busy,
  77 not yours, 78 needs the person, 79 timed out, 80 uncertain, 64 usage, 69 unreachable, 70
  unavailable). It reads `--json` (`still_running`) rather than codes alone, since a command's own
  status passes through `run`. sc's own exit 75 (the lease's) goes with the lease.
- **Ordinary slot runs need no `./run-in`.** `screen-slots run <slot> -- ./sc …` (CLI or the MCP
  `run` tool) with the repo's `screen-slots.yaml` is complete. `./run-in` is for orchestration:
  choosing a slot, sharding, the load budget, many short puppet calls, signed builds, VMs.
- **In-process control stays ours** (memory `screen-slots-plan.md`): picture matching, audio
  levels and everything through the game's in-process helper.
- **Docs change with the code that changes them**, phase by phase (AGENTS.md), not in a docs phase
  at the end.

## 1. What we have today

| Area | Size | Where |
| --- | --- | --- |
| Test sessions: pool, `session …`, keep-alive, RFB client, session-input socket, Setup Assistant handling, Peekaboo/audio/signing/screensaver setup | ~3,210 | `Tools/sc/Sources/SCKit` (`TestSessions.swift`, `ScreenSharing.swift`, `SessionPool.swift`, `SessionInputServer.swift`, `SessionDo.swift`, `PeekabooSetup.swift`, `AudioTapSetup.swift`, `SessionSetup.swift`, `SigningIdentity.swift`, …) |
| Screen lease: `sc lease`, `--purpose`, `--ignore/--break-screen-lease`, agent identity over `--on` | ~850 | `Lease.swift`, `ScreenLease.swift`, `AgentSessionInfo.swift`, `Session.leasePolicy` |
| `--on` runtime copies and sync, snapshots, GUI-session re-run, `in-gui-session`, `attach` | ~1,360 | `Remote.swift`, `RuntimeCopy.swift`, `RuntimeSnapshot.swift`, `GUISession.swift`, `InGUISession.swift`, `Attach.swift`; called from `Entry.swift:12-36` |
| Sharded integration runs | ~600 | `ShardedRun.swift` (pure: `ShardPlan`, `ShardResult`, `ShardReport.merge`; SSH: `ShardCoordinator`) |
| tart VMs | ~590 | `Tools/sc/Sources/SCKit/Support/TestVM.swift` (194), `SecondChanceTests/Integration/VMPuppetRunner.swift` (396), its hook in `TestHelpers.swift:426` |
| `sc puppet` and SC Audio Tap | ~4,580 | `Puppet*.swift`, `Tools/sc/AudioTap/` |
| sc tests of the above | ~1,940 | `Tools/sc/Tests/SCKitTests` |
| Skill and agents | — | `.claude/skills/port-program/` (SKILL.md, `test-mac-screen.md`, `subagents.md`, `token-budget.md`, `troubleshooting.md`, log/report templates, `scripts/gui-run`), `.claude/agents/porting-*.md` |

**Kept code that leans on code being removed** (from the review; must be moved out first, §3
phase 6): `sc puppet` takes the lease and uses `ScreenLease`'s helpers (`acquire`,
`holderVariable`, `parseDuration`, `clock`, `duration`, `shortHostName`) and
`SessionPool.screenName` (`Puppet.swift:85-367`, `PuppetWine.swift:316`, `PuppetMedia.swift:337`,
`PuppetSenses.swift:320`); `Xcode.signingOverrides` uses `SessionPool.quickly` and
`SigningIdentity.hasDevelopment` (`Xcode.swift:43-49`); the screen-lock check and §B5's guard
need `SessionPool.logins` (ioreg parsing); `sc release`'s README screenshots use
`ScreenshotsInSession.freeTestSession` (`Release.swift:665-673`); `EngineStore.sharedRootIfUsable`
keys on the pool file (`EngineStore.swift:68-73`).

## 2. The sorting

### A. Gone from sc, replaced by Screen Slots

| Today in sc | Instead | Notes |
| --- | --- | --- |
| `sc session add/logout/remove`, the pool file, keep-alive, RFB client, unlock, Setup Assistant, screensaver | Screen Slots' setup window; its core keeps slots logged in, unlocked and drawing | `slot-N`; `second-chance-testing-N` retired |
| `sc session claim/release`, `sc lease …`, `--purpose`, `--ignore/--break-screen-lease` | `screen-slots claim/release/renew/slots list`, or `./run-in claim/release/status` | Claims follow the Claude Code session |
| `sc lease` for the person's screen | A claim of the person's own screen, via `./run-in --here` | sc's guard (§B5) stops an accidental run there |
| `sc session screenshot`, Peekaboo and its setup | `screenshot`, `windows`, `displays`, `pointer`, `elements`/`window_state`/`act_on_element`, `text` | A run inside a slot inherits Screen Slots' grants |
| `sc session do …` | `act` (`at_text`, `then: settle`, `mouse_move by:`) | |
| `sc session view` | Peek | |
| `--on`, GUI-session re-run, `in-gui-session`, `attach`, `scripts/gui-run` | `screen-slots run` (`--detach`, `--timeout`, `runs attach/output/list/stop/fetch`, `wait-for --run`) | sc in a slot is already in a GUI session. Over plain SSH sc refuses window-opening commands with a hint (§B5) |
| Runtime-copy sync, installers sync, "binary beside a running job", snapshots | `screen-slots.yaml` (`send`, `shared:`, `stores`, `outputs`) and `snapshot: auto` | Big files and store reuse across Macs deployed (68674b9) |
| `.env` copied by hand into a test account | `.slot.env` in `send` with `secret: true`, read by sc as an ordinary env file (§B4) | |
| Leftover-Wine cleanup in test accounts | Release's strays step plus `on-release: ./sc wine stop-all` | |
| SC Audio Tap | `sound`, `wait_for {sound: …}` | In-process levels stay |
| `sc screenshot --in-session`, `ScreenshotsInSession.freeTestSession` | `./run-in -- screenshot …` (a slot's display is 2×) | `sc release`'s screenshot step runs with an implied `--here`, as the person runs a release |
| WrappPuppeteer's optional Screen Recording | Nothing: in a slot its run has the grant | Phase 0 checks it reaches WrappPuppeteer |

### B. In sc: generic building blocks

1. **`./sc` works as a runtime launcher.** `send` copies paths as they are, with no renaming, and
   today's runtime copy lays a different launcher and a marker at the copy's root
   (`RuntimeCopy.swift:23-44`), which `send` can't do. So:
   - `./sc runtime prepare` stages the built sc at `.sc/sc` in the checkout (gitignored), beside
     the build in `DerivedData/`;
   - the `./sc` script runs `.sc/sc` directly when `Tools/sc/Package.swift` isn't there, instead
     of building;
   - `Repo.isRuntimeCopy` becomes "no `Tools/sc` sources", not "has a `.sc-runtime` marker", so the
     checkout itself (and an own-screen `workspace: checkout` run) is never mistaken for a copy.
2. **`./sc runtime prepare` / `./sc runtime check`.** `prepare` builds the app and tests here
   (signed as §B3 says), stages `.sc/sc`, and writes `.slot.env`. Screen Slots' `before` gets no
   arguments, so it reads its own env vars, which the caller's environment passes through:
   `SC_RUNTIME_BUILD=app|tests|both` (default both) and `SC_RUNTIME_ENV=big-fish` (adds the Big
   Fish test account from `.env`). `.slot.env` always gets `SECOND_CHANCE_HIDE_TEST_UI=1`. `check`
   runs where the copy lands: the build stamp matches, and the Steam sign-in is there when a Steam
   suite is asked for, failing early with a plain message.
3. **Signing that works in any shell.** `Xcode.signingOverrides` falls back to ad hoc only when no
   identity is *listed*; an agent's shell has one listed but can't use its key
   (`errSecInternalComponent`). Instead: `codesign` a scratch file with the identity once per build;
   on that error, sign ad hoc with a one-line note. `--sign identity|adhoc` overrides;
   `--sign identity` fails rather than falling back. The identity listing moves out of
   `SessionPool`/`SigningIdentity` into a small `Signing.swift`. (Until then: `CI=true ./sc app
   build`.)
4. **An env file beside the checkout.** `.env` is read at three call sites (`TestRunner.swift:132,181`,
   `Wrapps.swift:207`, `Release.swift:498`). One loader replaces them: `.env`, then `.slot.env` over
   it (a key in both takes `.slot.env`'s). sc doesn't know who wrote `.slot.env`.
5. **Guards against the wrong screen.** Removing the lease and the GUI-session re-run removes what
   stopped two mistakes, so window-opening commands (`app run`, `wrapp build/run/wine`,
   `screenshot`, `test integration`, `puppet start`) check two things first:
   - **Not in a GUI session** (`launchctl managername` isn't `Aqua`, as over SSH): refuse with
     AGENTS.md's hint, rather than Wine's misleading "exit 1". The screen-locked check
     (`GUISession.checkLock`) stays too.
   - **Someone is using this screen**: sc runs as the user logged in at the Mac's console, and that
     console has had input in the last few minutes (HID idle time): refuse, saying to run it
     somewhere else (`./run-in`) or pass `--here`. `SC_HERE=1` does the same for the person's own
     shell. A slot's user isn't the console user, a VM's console has no person, and CI has no
     input, so none are refused. `sc release` implies `--here`. The console-login reading moves out
     of `SessionPool` into `ConsoleState.swift`.
6. **Sharding's building blocks, on the command line.** The pure parts of `ShardedRun.swift` stay
   in sc, behind:
   - `./sc test integration … --plan-shards --slot <name>[:steam] … --json > plan.json`: which
     games each named slot runs, assigning Steam games only to slots marked `:steam`. Installer
     awareness goes: Screen Slots' `stores` give every Mac's slots the installers. Weights and
     source choice move out of the private `runShards` into the planner.
   - `./sc test integration … --results-json <file>` runs one shard (exists).
   - `./sc test results merge --plan plan.json <results…>`: the merged table, rows for shards that
     never ran from the plan's labels, non-zero exit if any game failed.
7. **An external launcher for the integration harness** (generic, replacing `VMPuppetRunner`'s
   place in it). Today `TestHelpers.swift:426` hands a launch to `VMPuppetRunner` when `--vm` set
   `TEST_RUNNER_VM_*`. Instead, `sc test integration --launcher <command>` passes
   `TEST_RUNNER_LAUNCHER`, and the harness, rather than launching WrappPuppeteer itself, runs
   `<command> launch --wrapp <path> --puppeteer <path> --game <slug> --out <dir> -- <WrappPuppeteer
   arguments>` and judges what lands in `<dir>` (WrappPuppeteer's exit code, its log, the game's
   log, any diagnostics bundle) with `AppPuppetRunner.judge`, exactly as a local run. The launcher
   can say what its place lacks: `<command> capabilities` prints JSON such as `{"lacks":
   ["hardware-opengl"]}`, and the harness skips a Direct3D launch where hardware OpenGL is lacking,
   as `VMTarget.launchSkipReason` does now. The harness knows nothing of what or where the launcher
   is. `--vm` goes.
8. **`./sc wine stop-all`.** Ends every Wine session this user has (each prefix has its own
   wineserver), through `ProcessList` and `wine.server.kill()`. Useful by hand too.
9. **Caches every user on a Mac can share.**
   - **Engines** stay where they already work for every user, `/Users/Shared/second-chance/engines`.
     `EngineStore` uses it when that folder exists or a setting says so, not because the pool file
     does. Not a Screen Slots `shared-caches` entry: an engine's trust record (`.signed/<hash>`) is
     outside the entry and hidden, so it wouldn't travel, and `touch` rewrites the tree's time
     (`EngineStore.swift:152-157,196`).
   - **Layers** become safe to share: `LayerStore.touch` rewrites `meta.json` inside the entry on
     every use (`LayerStore.swift:76,235-245`). `lastUsed` moves to a side index outside the
     entries, so an entry is never written once made, and a half-written entry is never visible
     (check). Then layers can be a `shared-caches` entry, ending ~40 GB per slot.
10. **`sc steam copy-sign-in --from <store>`**: copies a Steam sign-in into this user's store,
    idempotent. Run once per slot; a slot's home survives release, even `log_out`.

### C. `./run-in`

A Swift package of its own, `Tools/run-in/`, launched by a `./run-in` script beside `./sc` that
builds it as `./sc` builds sc. Its only links to the rest are command lines: `./sc` (reading
`--json`), `screen-slots --json`, `tart`, `ssh`. It builds in seconds.

1. **A Screen Slots client**: finds `/Users/Shared/ScreenSlots/bin/screen-slots`, runs it with
   `--json`, decodes replies and errors, follows the seeing plan's surface.
2. **Run sc in a slot: `./run-in [slot [<name>] | host <mac> | here] [--purpose …] -- <sc
   arguments>`.** Reuses the slot this agent session holds, else claims one (`host: any`) with
   `--purpose` required, then `screen-slots run <slot> -- ./sc <arguments> --skip-app-build`,
   streaming output and exit status, with `SC_RUNTIME_BUILD`/`SC_RUNTIME_ENV` set from what the sc
   command needs. `here` targets the person's own screen (`workspace: checkout`) and passes sc's
   `--here`. `./run-in claim/release/status` hold one slot across commands. A `--bundle` from
   `.local/` (a port in progress) is sent with `screen-slots put` before the run, since `.local` as
   a whole is gigabytes and isn't in `send`.
3. **Sharded runs: `./run-in shards <n> [--host <mac>…] -- test integration …`.** Claims slots
   within the budget (next), asks sc for the plan (`--plan-shards`, marking slots with the Steam
   sign-in), runs each shard with `--results-json` in its slot, fetches the results, runs `./sc
   test results merge`, releases on Ctrl-C.
4. **The load budget.** Wine's cliff is once every performance core is busy. The units rule (a
   launch or a build counts as one; at most 4 on an 8-performance-core Mac) moves here, reading
   each Mac's `HostLoad` from `screen-slots hosts list --json`. It decides how many shards a Mac
   gets and holds back a claim that would go over. `SystemLoad` stays in the product. Screen Slots'
   weighted claims (runs plan §3.3) would take it over later.
5. **Puppet in a slot: `./run-in puppet <verb> …`.** `start` runs sc's puppet server with
   `screen-slots run --detach` (phase 0 checks the server outlives it); each verb is `screen-slots
   run <slot> --no-sync -- ./sc puppet <verb>`. If too slow per verb, one relay run forwards
   requests. Shots, recordings and logs land in the slot user's `…/SecondChance/puppet`
   (`PuppetSession.swift:38-54`), so `./run-in` fetches them with `screen-slots get` and prints
   local paths (puppet's own `scp` hints go). `audio --tap` becomes `sound`. Mac-native dialogs are
   driven with Screen Slots' `act`/`elements` from outside, by the agent or `./run-in`.
6. **Signed builds: `./run-in here -- app build --sign identity`.** A project run on the person's
   own screen, in their GUI session where the keychain opens. Runs plan L3 checks codesign there.
7. **Launches in a tart VM: `./run-in vm <name> -- test integration …`** runs sc's integration
   suite here with `--launcher "./run-in vm-launch <name>"`. `vm-launch` is the launcher protocol
   (§B7) for tart: start the VM headless if it's stopped (and stop it after), wait for its address
   and SSH, check someone is logged in at its console unlocked, install Rosetta if missing, copy
   WrappPuppeteer and the wrapp in with `tar` over SSH (code signatures in extended attributes),
   open the wrapp once through LaunchServices so macOS checks the bundle, run WrappPuppeteer as a
   one-off LaunchAgent in the VM's GUI session, then copy back its exit code, logs (`log show`) and
   diagnostics into `--out`. `capabilities` says `hardware-opengl` is lacking. This is `TestVM.swift`
   and `VMPuppetRunner.swift`'s SSH and tart code, moved; `SC_VM_SSH_KEY`, `SC_VM_USER` and
   `TART_HOME` become `./run-in`'s. Builds stay here, as now.

### D. `screen-slots.yaml`

At the repo root. It names only sc commands. Draft; verify every path. In phase 2 it's written
without the runs plan's keys (`shared:`, `on-release:`, `secret:`), which Screen Slots ignores
today without a word (`Projects.swift:35-41`); they're added once that plan is built.

```yaml
send:
  - sc                                    # the launcher script: runs .sc/sc when Tools/sc is absent
  - .sc/                                  # sc, staged by ./sc runtime prepare
  - DerivedData/Build/Products/           # less Release/, as today's sync (Remote.swift:121-124);
                                          # includes the .xctestrun (Repo.swift:56-60)
  - Bundles/
  - Modules/
  - TestFixtures/
  - path: .slot.env
    secret: true
shared:                                   # one copy for every run, linked from snapshots
  - built-apps/
  - test-results/
  - DerivedData/sc-logs/
before: ./sc runtime prepare
before-in-slot: ./sc runtime check
outputs:
  - test-results/
  - DerivedData/sc-logs/
env: [SECOND_CHANCE_MUTE, SECOND_CHANCE_WINEDEBUG, SC_HERE, SC_RUNTIME_BUILD, SC_RUNTIME_ENV]
stores:
  installers: /Users/Shared/second-chance/installers
shared-caches:
  layers: ~/Library/Caches/SecondChance/layers   # once §B9 makes entries write-once
on-release: ./sc wine stop-all
clear: ./sc clean layers
id: second-chance
```

`DerivedData/sc-jobs/` is gone: only the GUI-session re-run wrote it. `.local/` isn't sent;
`./run-in` puts the paths a command names (§C2).

### E. Signing, in short

Nothing an agent builds needs a real signature any more: SC Audio Tap goes, and a run in a slot
inherits Screen Slots' grants whatever its signature. Agent builds sign ad hoc (§B3); a real
signature comes from the person's own session (§C6, or their terminal); no certificate goes into
any slot.

### F. Still open

Closed by the two plans: overlapping runs, what release leaves, load numbers, the console with no
helper, secrets, accessibility inside a slot, stale pictures in fullscreen Spaces, big files and
store reuse across Macs (first live run to the other Mac still to report to a Screen Slots session).

| Still open | Why it matters | What to do |
| --- | --- | --- |
| **A game's own warps go to (10,10) in a slot** | cnc-ddraw; Screen Slots can't fix it | `virtual_pointer.m` stays. Phase 0 checks first clicks, drags, and Screen Slots' nudge |
| **Window confinement can't be tested in a slot** | Hosted windows' confinement | On the person's own screen with `mouse_move by:`, with their say-so |
| **Weighted load budget** | Several agents on one Mac | `./run-in`'s budget until Screen Slots' weighted claims |
| **Release doesn't wipe the slot's home** | Saves and App Support from a previous holder; the Steam sign-in, which we want kept | Accept; note it in the skill |
| **The console guard is a heuristic** | An agent on a Mac whose person just stepped away isn't refused | Acceptable: the skill and AGENTS.md send screen work through `./run-in` |
| **Agent coordination** | The lease said who held a screen | Screen Slots records holders; timing-sensitive runs still agreed by message |

### G. Kept as is

WrappPuppeteer and its scenarios, PuppeteerCore, PictureMatching, PuppetProtocol, the in-process
helpers, `PuppetServer`/`WineHostPuppet`, `sc puppet`'s game verbs, AutoIt's control tree,
`ProcessList` and `SystemLoad`, `LeakedHelpers`, the integration harness's gates and judging.

## 3. Phases

Each phase ends with its commits, the docs its code changes, and a passing `./sc lint` / `./sc
test unit`. Phases 1-4 need nothing from Screen Slots and start now. Phases 0 (in slots), 7 and
later need the runs plan's §1-2 and the seeing plan's §7 built; phase 9's sharding needs runs plan
§3.

1. **Signing and Wine cleanup (§B3, B8).** `Signing.swift` with the usability test and `--sign`;
   `sc wine stop-all`. docs/dev-cli.md and docs/releasing.md's signing lines.
2. **Runtime launcher and env (§B1, B2, B4).** `./sc` runs `.sc/sc` without `Tools/sc`;
   `isRuntimeCopy` by sources; `runtime prepare/check`; the one env loader. `--on` keeps working
   meanwhile (its sync is changed to lay out the new runtime). `screen-slots.yaml` without the
   runs plan's keys.
3. **Guards (§B5).** `ConsoleState.swift`; the Aqua and console checks; `--here`, `SC_HERE`;
   `sc release` implying it. The lease still runs beside them until phase 10.
4. **Caches and sharding's building blocks (§B6, B9, B10).** The engine store's own setting;
   layers' side index; `--plan-shards`, `results merge`; `steam copy-sign-in`.
5. **External launcher (§B7) and `./run-in vm` (§C7).** The harness's `--launcher` and capabilities;
   `Tools/run-in/` with `vm` and `vm-launch` (moved from `TestVM` and `VMPuppetRunner`); `--vm`,
   `TestVM.swift` and `VMPuppetRunner.swift` removed; docs/testing.md "Testing in a VM" rewritten.
   A VM run of a ScummVM game and a DirectDraw game passes as before.
6. **Untangle what's kept from what goes.** Take the lease out of `sc puppet` (a slot or `--here`
   says where it runs now); move `parseDuration`, the clock and durations, `shortHostName` and
   `screenName` to where puppet needs them; `Entry.swift` no longer calls `RuntimeSnapshot`/`Remote`
   (they're reached only from `--on`).
0. **Prove it by hand in a slot** (once the runs and seeing plans are built; no new code): with
   phase 2's yaml plus the new keys and `./sc` from phases 1-4: a full disc integration run
   (clicks, drags, first click through cnc-ddraw, fullscreen Spaces), a Steam game after
   `steam copy-sign-in`, a Big Fish trial, puppet verbs one by one with their cost measured (and the
   server outliving its `run --detach`), a second run while the first is going (a snapshot sharing
   `built-apps/`), a release leaving no Wine, a run on the other Mac's slots with the installers
   store already there, WrappPuppeteer's failure screenshot with no grant of its own. Also our
   offered live checks L1 and L5 for the runs plan.
7. **`./run-in`'s slots (§C1, C2, C6).** The client, `./run-in [slot|host|here] -- …`,
   `claim/release/status`, `put` for `.local` bundles, signed builds via `here`. The full yaml.
8. **Shared layers live.** Move existing layer caches into the shared cache; remove test accounts'
   copies.
9. **`./run-in shards` and puppet (§C3, C4, C5).** Sharding on slots with the budget on `HostLoad`;
   puppet verbs in slots, fetching outputs; SC Audio Tap removed. docs/testing.md's sharding.
10. **Delete from sc**, each with its docs: `sc session` (all), keep-alive, `ScreenSharing.swift`,
    `SessionInputServer`, Peekaboo setup, `sc lease`, `ScreenLease`, `AgentSessionInfo`, `--on`,
    `Remote`, `RuntimeCopy`'s sync, `RuntimeSnapshot`, `GUISession`'s re-run (keeping
    `checkLock`), `LaunchAgentJob`, `in-gui-session`, `attach`, `gui-run`, `--shard`/`--shard-on`
    and `ShardCoordinator`, `ScreenshotsInSession`'s test-session path, `SigningIdentity`'s import,
    the pool file, `.local/tools/session-keepalive/`. The lint check that sc never names Screen
    Slots, tart or `./run-in`. Docs: AGENTS.md ("Where to run what takes the screen", "Over SSH",
    the dev-cli row, a row for `./run-in`), CONTRIBUTING.md, docs/dev-cli.md, docs/testing.md,
    docs/releasing.md, failure-reports.md, wrapp-build.md, logging.md, wine-in-process-helpers.md,
    modules.md (the pool), `SharedFolders.swift`'s comments; the port-program skill (SKILL.md,
    `test-mac-screen.md`, `subagents.md`, `token-budget.md`, `troubleshooting.md`, templates) and
    `.claude/agents/porting-*.md`; `.local/AGENTS.md`; the memories about test sessions. Retire
    `second-chance-testing-N` on both Macs (needs an admin: the person). Write the historical plan.

## 4. Requests to Screen Slots

All raised; the two plans answer them. Left: report to a Screen Slots session after the first live run to
the other Mac; run the runs plan's L1 and L5 in a the main Mac slot once it's approved; later, weighted claims.

History (2026-11-26/27): big files and store reuse (a Screen Slots session, deployed 68674b9); snapshots,
release, load, the own screen and secrets (a Screen Slots session; our review's points all taken).

## 5. Decisions

Made by the person, 2026-11-27:

1. **`./sc` knows nothing of running anywhere but where it's started**: sessions, slots, remote
   Macs, SSH and VMs all belong to the separate tool.
2. **The separate tool is a package of its own**, linked to sc only through its command line.
3. **The console guard** (§B5): refuse window-opening commands on a console someone has used in
   the last few minutes, unless `--here`.
4. **Steam and Big Fish:** `sc steam copy-sign-in` once per slot, and `.slot.env` per run.
5. **Signing:** ad hoc for every agent build; a real signature only through the person's own
   session.
6. **The `second-chance-testing-N` accounts** are retired at the end.
7. **tart VMs stay**, run by the separate tool.

Still to settle: the tool's name (`./run-in` reads as `./run-in slot -- …`, `./run-in vm
sc-sequoia -- …`, `./run-in here -- …`).
