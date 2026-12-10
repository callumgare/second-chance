# Modules

A module is what a program needs beyond its own files: an engine to run it
(Wine, ScummVM), a service beside it (Steam), or knowledge shared by a series
(Nancy Drew's installers and patches). Each is a folder in `Modules/`, of data,
and may name Swift compiled into Second Chance (`native:`). The Swift is
described in [wrapp-launch.md](wrapp-launch.md#modules) (what each module does
in the wrapp), [testing.md](testing.md) (in WrappPuppeteer),
`Packages/WrappBuilder/Sources/WrappBuilder/Modules/` (preparing its engine)
and [below](#executors) (its executor, which carries out its instructions in a
build, in a package of its own under `Packages/Modules/<name>/`); this doc
covers the data.

```text
Modules/
  module.schema.json        the schema every module.yaml is checked against
  releases.json             each module's releases, as recorded (generated)
  wine/
    module.yaml
    stages/prefix           the Wrappfile a new prefix is set up by (FROM --module=wine@11.23-macfixes.4 prefix)
    stages/update           the wine-prefix update, over an old app's prefix (FROM ${input.previous})
    functions/builtin-direct3d  Wine's own Direct3D before a program's (DO wine.builtin-direct3d)
    functions/cnc-ddraw     cnc-ddraw, for a DirectDraw game (DO wine.cnc-ddraw)
    functions/dxmt          DXMT's Direct3D 10 and 11, through Metal, in the app (DO wine.dxmt)
    functions/dxvk          DXVK-macOS's Direct3D 10 and 11 beside a 64-bit program (DO wine.dxvk --into=…)
    functions/prefix-settings  the prefix's settings, which both stages give it (DO wine.prefix-settings)
    routine-errors.yaml     Wine's err: lines that say nothing is wrong
    notes/                  what we've learnt about the module's programs, for people: no build reads it
  scummvm/  dosbox/  basilisk/  steam/  big-fish/  nancy-drew/  installer/  disc/  her-download/
```

`installer`, `disc`, `her-download` and `big-fish` are, so far, a `module.yaml`
naming their Swift and declaring the instructions a Wrappfile gives them
([wrappfile.md](wrappfile.md)), which today's builders carry out. The wine and
nancy-drew modules' instructions are carried out by their executors
([below](#executors)).

What a module adds to a build (its instructions, and the options and mount
fields it adds to the core's) is data, its `module.yaml`'s `build:`
([below](#what-a-module-declares)), its path types (`wine:`, `scummvm:`)
included. Where a path of its type is in the app is its kit's Swift
(`ModulePaths`, [wrappfile.md](wrappfile.md#path-types)). A module's `BuildModule`
only prepares its engine, for a module with one; its instructions are
carried out by its executor ([below](#executors)) or, until it has one, by
today's builders. An addition needs something to carry it out, so for now
only a module with an executor, or whose Swift today's builders know, can
declare any. `sc module check` and the unit
tests refuse two modules registering one path type, a type named with one
letter, and two module ids that differ only in case.

Second Chance ships the folder in its resources (`Contents/Resources/Modules`),
where a build reads it, and so does WrappPuppeteer, for its needles.

## module.yaml

```yaml
# yaml-language-server: $schema=../module.schema.json
format: 1
id: "wine"                     # a shipped module's is one name; one someone adds is namespaced
release: 1                     # our fixes beneath its versions; counts up
native: "wine"                 # its Swift: Packages/Modules/wine, compiled into Second Chance
versions:                      # what this release provides, as a bundle names it with @
  - version: "11.23-macfixes.4"
    has: ["msync", …]          # an engine's: what it has that the module would make up for (below)
    package: { … }             # an engine's: what it is made from (below)
  - version: "11.24-macfixes.1"
    preview: true              # only where a constraint names it exactly (wine@11.24-macfixes.1), never `wine` or `wine@11`
data: ["routine-errors.yaml"]
retired: ["prefix.yaml", "functions/keep-thread-handles"]  # what a release dropped (below)
stages: ["stages/prefix", "stages/update"]  # Wrappfiles a bundle builds FROM (FROM --module=wine@11.23-macfixes.4 prefix)
functions: ["functions/builtin-direct3d", "functions/cnc-ddraw", "functions/prefix-settings"]
allow-paths: ["assets/"]       # folders of its own its stages and functions may read files from
updates:                       # its default updates, after a bundle's
  - { id: "wine-prefix", when-changed: ["stages/prefix"] }
build:                         # what it adds to a build (below)
  instructions: { … }
  core-options: { … }
```

A module's data tables are YAML, read as YAML 1.2 as bundles are
([program-bundles.md](program-bundles.md#how-a-manifest-is-read)), and a table
with a schema beside it (`patches.json` and `patches.schema.json`) is checked
against it whenever the module is loaded. A Wrappfile reads a table as
`${<module>.data.<table>…}` (in the module's own functions,
`${self.data.<table>…}`), and the module's release as `${<module>.version}`
([wrappfile.md](wrappfile.md#values)). The schema is what the checker
checks such a path against, and a field it gives a `default` reads as that
when a table leaves it out, so a function needs no fallback
(`patches.schema.json` gives `destinationSubdirectory` `""` and `automation`
`none`). A module's `updates` are run after a
bundle's for a wrapp whose copy of the module is behind, as
[wrapp-build.md](wrapp-build.md#updating-a-wrapp) describes; one with no
`build` is done by the module's own Swift. Its `when-changed` names data
files and stages: a data file is compared by a hash of its bytes, and a
stage by a hash of its steps as planned (`PlannedStage.plannedTextHash`), so
a comment or a reformat changes nothing, and only a change to what the stage
does runs the update. `allow-paths` names the folders of
the module's own that its stages and functions may read files from, as a
bundle's manifest does ([wrappfile.md](wrappfile.md#what-a-build-may-read)):
the nancy-drew module's `assets/`, for its AutoIt scripts and icon. A file is
never readable for being in the module's folder alone.

## What a module declares

`build:` says what the module adds to a build. The checker
(`WrappfileChecker`) and the planner (`BuildPlanner`) read this and nothing
else, so they know a module from its folder alone, and a module someone adds
could declare instructions the way a shipped one does. It is parsed by
`ModuleDeclarations`
(`Packages/WrappBuilder/Sources/WrappBuilder/Modules/ModuleDeclarations.swift`)
and checked against `module.schema.json`.

```yaml
build:
  path-types:                  # the paths it handles, written wine:C:/…
    wine: { roles: [location, program], short-form: "^[A-Za-z]:([/\\\\].*)?$" }
  instructions:                # its own, by name in upper case: WINE.KEEP-DISCS is KEEP-DISCS
    KEEP-DISCS:
      options:                 # each a kind, or { kind, role }
        into: { kind: value, role: location }
        combined: { kind: value, role: location }
      required: [into]         # options it can't do without
      arguments: { count: "1...", roles: [input] }
      layer: suggested         # expensive: a layer after it is worth keeping
      may-ask: true            # it may ask the person something as it runs
    REGISTRY: { options: { set: flag, remove: flag }, arguments: { count: "1...2" } }
  core-options:                # options it adds to core instructions, written --wine.<option>
    LAUNCH: { graphics: value, clean-exit-log: value, clean-exit-line: value, cursor-lock: flag, window: value }
```

- **`path-types`** are the kinds of path it handles, by name (never one
  letter, so a drive is never a type): their `roles`, `location` (a place in
  the app or the engine) and `program` (what `RUN` and `LAUNCH` start: a
  `RUN` whose first word no module claims is a shell command,
  [wrappfile.md](wrappfile.md#shell-commands)), and
  an optional `short-form`, a regular expression on the whole path that it
  claims in those roles in a stage that uses it (wine's and dosbox's `C:/…`).
  Where two modules' short forms match, the one the stage used last takes it
  ([wrappfile.md](wrappfile.md#path-types)). Where a path of the type is in
  the app, how a message describes it, and the path from its drive's root
  that older settings name a program by are the module's kit's Swift, a
  `ModulePaths` (`WinePaths` in `WineKit`); `PathPlaces.shipped`
  (SecondChanceKit) and `ModuleKits.places` (`wrapp-builder`, `sc`) are the
  shipped modules' table. A module whose folder changes needs a new release.
- **An instruction's `options`** are each a kind: `value` (`--into=…`),
  `flag` (`--patch`) or `repeated` (`--mount=…`, as many as needed). Written
  as `{ kind, role }`, the role says what the value is, where it isn't text:
  a `location` (a place in the app or the engine), a `program`, an `input`,
  a `copy-source`, a `file` the build reads, `text`, or a `store`, named by
  its short name in the module's own files
  ([wrappfile.md](wrappfile.md#stores)). The checker and planner read the
  roles to know which words are paths, and which stores.
- **`required`** names the options it can't do without; each must be one it
  declares.
- **`arguments`** says how many it takes (`count`: `1`, `1...2`, or `1...` for
  any number from 1; none when left out), and what each is (`roles`, in
  order, the last going for every argument after it).
- **`layer: suggested`** says a layer after it is worth keeping, and
  **`reads-data`** names the module's data tables its Swift reads, which go
  into its steps' keys (`NANCY-DREW.CONFIGURE-INI`'s `reads-data: [ini]`)
  ([wrapp-build.md](wrapp-build.md#the-layer-cache)). **`may-ask`** is kept
  with the instruction; nothing acts on it yet.
- **`core-options`** are the options it adds to core instructions, by
  instruction, in a stage that has the module: the wine module's `LAUNCH
  --wine.graphics`, the steam
  and big-fish modules' `LAUNCH --steam.exe` and `--big-fish.exe`, the dosbox
  module's `LAUNCH --dosbox.cdrom` (a folder of C: as the CD drive D:,
  [wrapp-launch.md](wrapp-launch.md#modules)). Each is a
  kind or `{ kind, role }`, as an instruction's options are.
- **`mount-fields`** are the fields it adds to core mount types, by type,
  written `<module>.<field>=…` in a `--mount=`: the dosbox module's
  `store: ["overlay"]`, a launch's store laid over a DOSBox drive.
- **`watches`** are the watches it adds to `WATCH`, written
  `--<module>.<watch>`, which its executor makes (`ModuleExecutor.watch`): the
  wine module's `busy`. An instruction's **`signals`** are its defaults, by
  option (`INSTALLER.RUN`'s `{ alive: alive }`)
  ([wrappfile.md](wrappfile.md#signals)).
- **`signals`** (beside `build:`, at the top of `module.yaml`) names files of
  `SIGNAL` blocks, named `<module>.<signal>`: the installer module's `alive`.
- **`stores`** (beside `build:`, at the top of `module.yaml`) names files of
  `STORE` and `LOCK` lines, the module's stores, which every stage and
  function of the module sees ([wrappfile.md](wrappfile.md#stores)): the
  steam module's sign-in and client, Big Fish's sign-in.
- **`provided-files`** are files its Swift provides rather than its folder,
  which a Wrappfile names as `module:<id>:/<path>`: the installer module's
  `autoit`, AutoIt, which Second Chance carries.
- **`setup`** lists the instructions `USE` would plan in a tree that doesn't
  have the module yet, in order, each one of its own instructions: the wine
  module's `[HELPERS, PREFIX]`, the in-process helpers laid in and
  wineboot's prefix. `USE` plans them, after the core's `ENGINE` step, once
  per tree ([wrapp-build.md](wrapp-build.md#the-runner)). **`update-setup`**
  is what it plans instead in an old app's tree (`FROM ${input.previous}`,
  [wrappfile.md](wrappfile.md#updates)), `setup` unless given: the wine
  module's `[HELPERS]`, as its prefix is made already and `wineboot -u` over
  an old one can wait for ever on Wine's Mono installer. An update that
  moves Wine runs `WINE.PREFIX` itself.

Today's builders and the executors carry the declared instructions out, so
a declaration could promise what nothing does. `BuilderDeclarations`
(`SecondChance/Builders/BuilderDeclarations.swift`) lists, by module, the
instructions the builders and executors carry out and the options each
reads, and
`ModuleDeclarationTests` holds every shipped module's `build:` to it: every
instruction declared is carried out, none is carried out that isn't
declared, and every option declared is read, so none is accepted and
ignored. A change to what a builder carries out changes both. An option the
builder accepts only in certain forms checks them and refuses the rest:
`STEAM.INSTALL`'s mounts must be the shared sign-in and the kept client
(`SteamWrappBuilder.checkMounts`).

## Executors

A module's part in a build is its **executor**: a `ModuleExecutor`, which
carries out the instructions its module declares, and only those
(`handles`). Executors are written against `WrappModuleKit`, a library of
`Packages/WrappKit` that `WrappBuilder` re-exports, and need nothing of
Second Chance's, so one compiled into Second Chance and one a module
someone wrote would be written the same way. The runner hands each step to
its module's executor ([wrapp-build.md](wrapp-build.md#the-runner)).

- **`run(_:in:)`** carries out a `PlannedStep` (every value substituted,
  every path in full form) in the step's `StepContext`.
- **`runProgram(_:in:)`** runs a program of the module's path type for
  `RUN` (`wine:C:/setup.exe`), given as a `ProgramRun` (the program, its
  arguments, `--env` and a timeout), returning its exit code.
- **`keyInputs(for:in:)`** names what a step's key needs beyond its text
  (`KeyInputs`: a disc's listing, an installer's fingerprint, the revision
  of each patch `WINE.PATCH` names), and **`checkpoint`** makes the
  tree safe to keep as a layer, nothing running in it.
- **`revision`** is part of every one of its steps' keys: raise it when a
  change to its Swift changes what its steps make. A change that touches
  one instruction's output can key that instruction alone through
  `keyInputs` instead, so every other layer stays (`KeepThreadHandles.revision`).
- **`finish`** ends whatever the executor started, and is called at the end
  of every build, on failure and cancel too.
- A failure is a `StepFailure`: `.recipe` for what the Wrappfile or module
  says can't be done, `.failed` for a step that was tried and failed. Second
  Chance shows the first as a problem with its instructions
  (`WrappBuildError.buildRecipeProblem`, which updating may fix) and the
  second as a part of setting the game up that didn't work
  (`WrappBuildError.stepFailed`, which trying again may get past), each its
  own failure report `kind`.

An executor is made once per build. It may keep what lasts between steps (a
running Steam), but a step's only results are its tree and its events, so a
later step never reads anything it kept. The `StepContext` is all it uses:
the step's `tree` (laid out as a wrapp, so `WrappLayout(app:)` works on it)
and another stage's by name, a file the plan reads by its full form, an
input by name (resolved only when asked for, so disc 2 is asked for when a
step needs it, through an `InputProvider`), a file of its own module's
folder (`moduleFile`, for what its `reads-data` says), the emitter (`emit`
for an `EMIT`-like string, `substep` for what the step is doing), `ask` for
a `StepQuestion` (`confirmStepFailure`, `choose`, `confirm`) and its
`StepAnswer`, `runProgram` for running a program as `RUN` would, `fetch`
for a download by URL and hash, and the build's `log`.

**The Swift is a package under `Packages/Modules/<name>/`**, apart from the
module's data in `Modules/<name>/`, so editing Swift doesn't change the
module's release. Its `module.yaml`'s `native:` names it. A package has the
module's executor and, where other processes need some of the module's
Swift, its **kit**:

| Package | Products | Has |
| --- | --- | --- |
| `Packages/Modules/wine` (`WineModule`) | `WineKit`, `WineExecutor` | The kit is the Wine library every process that runs a Windows program uses — `Wine`, `WineCommand`, the registry, server, desktop and drives ([wrapp-build.md](wrapp-build.md#running-wine)) — which `SecondChanceKit` links. The executor carries out `WINE.DRIVES`, `REGISTRY`, `WINETRICKS`, `MOUNT` and `PATCH` ([below](#the-wine-modules-patches)), runs `wine:` programs for `RUN`, and has `Winetricks` and the winetricks script as a package resource. It also carries out the `setup` steps `USE wine` plans, `HELPERS` (the in-process helpers laid in the tree's `Frameworks/`) and `PREFIX` (wineboot's). Beside them, `InProcessHelpers/` and `build-in-process-helpers.sh` ([wine-in-process-helpers.md](wine-in-process-helpers.md)). |
| `Packages/Modules/scummvm` (`ScummVMModule`) | `ScummVMExecutor` | Carries out `SCUMMVM.KEEP-DATA <file>…` ([below](#the-scummvm-modules-data)). ScummVM's engine is prepared by `ScummVMBuild` in `Packages/WrappBuilder` and started in the wrapp by `ScummVMRuntime`, which haven't moved into the package. |
| `Packages/Modules/nancy-drew` (`NancyDrewModule`) | `NancyDrewExecutor` | Carries out `NANCY-DREW.CONFIGURE-INI <folder>`: every `.ini` in the folder given what the module's `ini.yaml` says, read through `moduleFile`, each file written back in the encoding it came in (`TextFile`, in `WindowsFormats`). |
| `Packages/Modules/basilisk` (`BasiliskModule`) | `BasiliskExecutor`, `BasiliskKit` | Carries out `BASILISK.SETUP`, `CDROM`, `RUN` and `STARTUP` ([below](#the-basilisk-modules-mac)); given the in-process helpers and the engine's build tools (hfsutils) by whoever runs it. The kit places `basilisk:` paths (`BasiliskPaths`). Basilisk II is prepared by `BasiliskBuild` in `Packages/WrappBuilder` and started in the wrapp by `BasiliskRuntime`. |

### The scummvm module's data

ScummVM's engine data comes with it: a `.dat` per engine that needs one
(`nancy.dat`, `lure.dat`, `ultima.dat` at 16 MB) and what several engines
share (`classicmacfonts.dat` and `macgui.dat`, the Mac fonts and windows
Director and other Mac games draw with; `fonts.dat`; `encoding.dat`;
`fonts-cjk.dat` at 38 MB), about 80 MB in all. The engine package keeps all
of it, so a game's engine finds what it needs without the module knowing
which games will be built.

A Wrappfile keeps only what its game needs:

```dockerfile
FROM scratch AS scummvm
USE scummvm
SCUMMVM.KEEP-DATA nancy.dat
```

`SCUMMVM.KEEP-DATA <file>…` takes out every other file the engine's list
(`Resources/engines/scummvm.files`) names directly in `Resources/`, keeping
what ScummVM's own windows (its warnings, its error console) need and its
licences (`ScummVMExecutor.alwaysKept`), and writes the list again without
them. Files of the bundle's own there (its icon) aren't the engine's and
stay. A name the engine doesn't have fails the step, as the game wouldn't
start. A Wrappfile that doesn't say keeps everything, which is the place to
start a port from: slim it once the game runs. Which file an engine needs
is in ScummVM's source (`engines/<engine>/detection.cpp` or its
`<engine>.dat` loading) or in the error a game stops at.

### The wine module's patches

Most Wine problems are worked around outside Wine: a registry setting, a
winetricks verb, an in-process helper. A few are only fixable in Wine's own
code. Those are byte edits made by Swift compiled into Second Chance, so no
Mac that builds needs a compiler, and each finds the code it changes by an
export and a pattern, checks what it finds, and fails the step (naming what
it found) on a Wine it doesn't know rather than patching blind.

- **A game that asks gets the patches it names**, through `WINE.PATCH
  <name>…`, in a stage after it has Wine: `keep-thread-handles`
  (`WinePatch.all`, in `WineExecutor`), each written
  where it's applied, with a comment above saying what it does, why the
  program needs it and what would let it go. A patch changes
  the stage tree's own copy of the engine (cloned from the store, and
  replaced file by file, so the store is never touched) and the prefix's copy
  of the same DLL (`syswow64`, when it's Wine's: one winetricks laid in, as
  Microsoft's `dmsynth.dll`, is left alone). A Wrappfile that doesn't name
  one gets Wine unchanged. Each patch's revision is in the step's key.

A patch is the last resort for a fault in Wine: a newer Wine that fixes it,
added as a version of the module, comes first, then a winetricks verb, built
on where it nearly does. A patch says which Wine it was made for, and fails
the step on one whose code it doesn't recognise. A new one is a type beside
`KeepThreadHandles` and an entry in `WinePatch.all`, with tests on a DLL built byte by
byte and on the real one.

`keep-thread-handles` (`KeepThreadHandles`) is for Allegro
4.x Windows games that sometimes hang as they exit: the game's own log stops
at `Exiting Allegro`, the window stays up and it uses no CPU. Allegro's
`remove_timer` sets its stop event and then waits, with no limit, on the
timer thread's handle from msvcrt's `_beginthread`. The C runtime closes that
handle itself when the thread returns (Wine's `_beginthread_trampoline` →
`_endthread` → `CloseHandle`, as on Windows), so when the high-priority timer
thread ends before the main thread starts waiting, and wineserver has handed
the freed value to a new object in between, the main thread waits for ever
on something nobody signals. Icy Tower hung on about 3 exits in 11 on macOS
26, and on none of 41 on macOS 15: it's a race.

The patch changes `_endthread`'s one `call [CloseHandle]` in Wine's 32-bit
`msvcrt.dll` (`lib/wine/i386-windows/`) into `pop ecx; test eax, <the same
address>`: the handle is taken off the stack as the stdcall would have, and
the call's address stays as an operand, so the base relocation over it still
lands harmlessly if the DLL loads elsewhere. The call is found from the
`_endthread` export to the next export, by kernel32's `CloseHandle` import
slot, and must be the only one there and be followed by an instruction that
puts the stack back without reading its result: `push eax` in Wine's GCC
builds, `sub esp, 4` in its llvm-mingw ones (Wine 11's). The handle then stays the thread's, signalled once it ends,
at the cost of one handle per `_beginthread` thread for the life of the
process. Changing what the patch makes means raising
`KeepThreadHandles.revision`, which only that step's key holds.

An update of a wrapp that moves Wine (the wine module's `stages/update`)
lays the new Wine in without the patch, as that stage doesn't run the
bundle's own stages.

Second Chance's builders have the shipped executors through `ModuleSteps`
(`ModuleSteps.executors(modules:)`), which gives the wine executor the wine engine's
`build-tools` ([below](#engine-packages)) and each executor its module's
folder in the app's resources. `wrapp-builder build` has none yet, so it
refuses a plan with any module's instruction. Each package's
`Package.swift` mirrors the app targets' Swift settings, as every package
does, and its tests run with `swift test --package-path
Packages/Modules/<name>`, and in `sc test unit`.

### Rosetta fixes

Her's later games were built for x87 floating-point maths, which Rosetta
emulates in software, about 16 times slower than real time. 32-bit SSE2
code runs at close to native speed. Two loops in Warnings at Waverly Academy
did enough x87 maths to make it unplayable on Apple Silicon (issue 7): a
scene with sounds and snow ran at a frame every couple of seconds.

- **Its sound.** The game decodes every sound's Ogg Vorbis
  (`.his`, type 2) with a libvorbisfile linked into `Waverly.exe` and built
  for x87.
- **Its snow.** The particle system steps a fixed timestep with no cap, so a
  slow frame leaves more steps to catch up. Under emulation the catch-up
  fell further behind each frame, stalling the game for 30–60 s.

A third grew slower the longer the game was played. Each warning a script
gives (Waverly's `SneakActivity_SC.lua` warns about a flag on every scene it
runs in) also became a new line in a debug console the player never sees,
and nothing removed it. Ndui, Her's UI library, laid every line out again
each frame, measuring each prefix of each line with `ID3DXFont::DrawText`
to wrap it. Each of those measurements takes about a microsecond on Windows
and 15 µs in Wine under Rosetta. After three laps of the school, moving
between views took 4–5 s, and the console's layout was most of each frame.

`DO nancy-drew.rosetta-fixes --into=<game folder> --exe=<program>` fixes
all three. It copies the nancy-drew module's `assets/rosetta-fixes/comdlg32.dll`
into the game's folder, and makes Wine load it before its own for that
program (`AppDefaults\<program>\DllOverrides`, `native,builtin`). Wine 10
has no `AppInit_DLLs`, and `Waverly.exe` imports `comdlg32.dll`
(`GetFileTitleA` alone). The DLL loads Wine's own `comdlg32.dll` from the
system folder and passes each of its exports to it. When it loads, it looks
in the program's code for each fix's pattern:

- **The sound fix** looks for the entries of `ov_open`, `ov_clear`,
  `ov_raw_seek` and `ov_read`. It sends each to libvorbisfile 1.3.7 built
  for SSE2, whose `OggVorbis_File` is laid out as the game's is. Several of
  the game's functions take arguments in registers (whole-program
  optimisation), and small stubs translate them.
- **The particle fix** looks for the particle update's catch-up count. It
  caps the count at 0.25 s of steps. The first update of a view is left
  whole, as that is its warm-up (2 s of snow falling before it's seen).
- **The console fix** looks for the function that adds a line to the debug
  console, and makes it return at once. The warning still goes to the
  game's log.

Steam's copy is wrapped in Steam's DRM (SteamStub, a `.bind` section). Its
code is encrypted on disk and is decrypted only when the game starts, after
every DLL's `DllMain` has run. For an `.exe` like that, the DLL points the
game's import of `GetCommandLineA` at itself. The first call from the game's
own code, which comes as its C runtime starts up, puts the import back and
makes the fixes then.

A fix is made only where its pattern is found exactly once, and each is
independent of the others. A game it doesn't recognise, such as a different build or an
Armadillo-packed Big Fish copy, is left as it was, and the log says which.
Its lines come through Wine's debug output, so they show up in the wrapp's
log as `[rosetta-fixes] …`. `SECOND_CHANCE_ROSETTA_FIXES=0` (`--debug
no-rosetta-fixes` on `sc wrapp run`) leaves the game unpatched.

The source is `Packages/Modules/nancy-drew/RosettaFixes/`.
`regenerate.sh` rebuilds the DLL with MinGW (`brew install mingw-w64`) from
libogg's and libvorbis's releases, pinned by their hashes. It refuses a
build that leaves x87 instructions in the decoding path, and writes the
stripped DLL into the module's assets, where it is checked in. Building
with `-DROSETTA_FIXES_STATS` adds counters to the log: every 2 s, the time
spent decoding and the particle updates; every 10 s, the text drawn with D3DX
fonts (calls, characters, time and the strings drawn most), and where the
game's main thread is, sampled from a thread of the DLL's own by pausing it
and reading its registers. That gives the module and offset of the busiest
x86 code, which the Mac's `sample` can't, as it sees only Rosetta's
translations. The CD and Steam
editions' `Waverly.exe` match the patterns (Steam's is a different build at
different addresses). Her's Windows download hasn't been tried. Other Her
games are likely to differ, as whole-program optimisation picks each build's
calling conventions.

## Engine packages

An engine module's version says what the engine is made from: its makers'
downloads, each checked by its SHA-256 as a download edition's input is
([program-bundles.md](program-bundles.md#download-editions)), and the hash of
the tree preparing them gives.

```yaml
versions:
  - version: "11.22-macfixes.1"
    package:
      prepared: "9fab…"                  # EngineTree's hash of the prepared tree
      sources:
        - id: "wine-mac-builds"          # what the module's Swift knows it as
          sha256: "6df8…"
          size: 215770752
          urls: ["https://github.com/callumgare/wine-mac-builds/…/wine-macfixes-11.22-build1-macos-x86_64.tar.xz"]
        - id: "wineskin"
          …
```

**Preparing** (`EnginePreparer`, with the module's `BuildModule.prepare`)
lays the sources out as a wrapp's `Contents/` and lists the files it made
in `Resources/engines/<module>.files`. It uses only what every macOS has
(`tar`, `ditto`, `hdiutil`, `codesign`), so it can run on the Mac that
builds. Wine's:

- Sikarugir's Wine (source `wine`, 10.0_8) goes in `SharedSupport/wine`,
  and its wrapper template's frameworks in `Frameworks`. A WineHQ build for
  macOS (source `winehq`: Gcenx's, 11.0_1 and 11.21) is an app whose
  `Contents/Resources/wine` holds Wine and every library it needs, GStreamer
  and MoltenVK among them, found through its own `@loader_path` run paths:
  that folder goes in `SharedSupport/wine`, `Frameworks` stays empty, and
  only the template's `cabextract` is taken. A build from wine-mac-builds
  (source `wine-mac-builds`: 11.22-macfixes.1, 11.23-macfixes.1, .3, .4 and .5,
  which every program runs on now) is the same kind of Wine,
  with its tree, licences and all, at the top of its archive, and goes in
  the same way. `Wine` points GStreamer at the
  engine's own plugins when it has them (`gstreamerPlugins`), with a plugin
  cache for each copy of them
  ([wrapp-launch.md](wrapp-launch.md#gstreamers-plugin-cache)).
- The Mac driver (`winemac.so`) is left as it came: a version that `has:`
  `plugin-hook` loads the in-process helpers itself, from `WINEMAC_PLUGINS`
  ([how they load](wine-in-process-helpers.md#how-they-load)), and one
  without it runs with none. Sikarugir's `wineserver`, which asks for
  `@rpath/libinotify`, gets a run path to `Frameworks` (a WineHQ build's has
  its own, and no room for another): a load command written into the file's
  header padding (`MachOPatch`), as `install_name_tool` would, which only
  comes with Xcode's tools. Every other Wine program finds the frameworks
  through `DYLD_FALLBACK_LIBRARY_PATH` (`Wine`).
- Winetricks is not the engine's: it's the wine module's package's resource
  (`Packages/Modules/wine/Sources/WineExecutor/Resources/winetricks`), a copy
  of Sikarugir's macOS fork (`src/winetricks` on the `sikarugir` branch of
  Sikarugir-App/winetricks), whose `WINETRICKS_VERSION` line says which. It's
  updated by copying that file afresh; as every Wine build's prefix runs
  winetricks (and its hash is in each `WINE.WINETRICKS` step's key), an
  update is followed by every Wine game's integration test.
- The wrapper template's `cabextract` is kept in `build-tools/`
  (`EngineTree.buildTools`), for winetricks, which needs it for any verb
  that unpacks a Microsoft redistributable (directmusic, d3dx9, vcrun). It
  is left out of the engine's file list and never installed into a wrapp
  (`EngineInstall`); a build puts it first on winetricks' `PATH`
  ([wrapp-build.md](wrapp-build.md#running-wine)). It is in the prepared
  hash, as the rest of the tree is.
- The wrapper's Swift modules are dropped, and the framework they were in
  is sealed again.
- Every unsigned program and DLL is signed, deepest first: signing a
  framework's binary seals the hashes of every file in it, so they must be
  signed before it.

ScummVM's copies the program, its frameworks and every data file in its
app's Resources (not its docs or icon) out of its disk image: 80 MB of
them, which a Wrappfile slims to its game's
([below](#the-scummvm-modules-data)). DOSBox
Staging's copies its program and the libraries beside it into `MacOS`, and
what it needs of its Resources (not its 40 MB manual) into the wrapp's,
where it looks for them, and signs the program and libraries again, ad hoc:
they come with hardened runtime, which would refuse puppet control's
inserted library.

**The prepared hash** (`EngineTree.hash`) covers each path, a file's
contents, whether it is executable, a link's target, and the code signature
a file that isn't Mach-O keeps in its `com.apple.cs.*` extended attributes;
not times, owners or other attributes, which a download or a copy changes.
Preparing must give the package's hash, so every Mac runs the engine that
was tested. It is taken **before signing**: `codesign` writes a different
ad hoc signature for the same file on another macOS (15.6 and 26.2 do), so
a module's Swift returns what to sign, and the preparer hashes the tree,
then signs it. Any other tool that preparing runs must be told what it
would otherwise choose by its version: `lipo -create` aligns an Intel slice
to 16 KB with macOS 15's Xcode and 4 KB with macOS 26's, so the basilisk
module's hfsutils are made with `-segalign` given for each slice.

```bash
./sc engine prepare wine                   # prepare it here; check, or print, its hash (or wrapp-builder engine prepare)
./sc engine prepare scummvm --into /tmp/s  # and keep the tree
```

A new version is added without `prepared`, prepared, and given the hash
`sc engine prepare` prints. Give each source a second URL where one exists
(the Wayback Machine's copy, its `id_` form, checked against the hash), and
`sc release` refuses to release while a source's first URL doesn't answer
with its size (`sc engine check`). Changing a package changes the module's folder,
so it needs a new release, as any change does.

### The basilisk module's Mac

The basilisk module runs a classic 68k Mac program in Basilisk II. Its package is
E-Maculation's universal Basilisk II and System 7.5.3, which Apple gave away, on a
disk image (`BasiliskBuild.prepare`: the program and SDL2 re-signed ad hoc, so the
in-process helpers load into it, and the system disk as `SharedSupport/basilisk/system.hfv`).

- **The ROM**, kept in the engine store as `roms/<sha256>.rom` (`MacROMs`, known
  by the checksum it starts with) and given to a build as the provided file
  `module:basilisk:/rom`. When none is kept, the build takes the file `MAC_ROM_PATH`
  names, or asks the person once (`WrappBuildInput.getMacROM`): a page saying what
  it is, with a button to the Internet Archive's copy of a Quadra 800's and one
  to choose the file, checked by its checksum (a file that isn't one is asked about
  again). A Debug build of Second Chance downloads that copy instead of asking, once
  per Mac, as it would an engine (`WrappBuildHelper.ensureMacROM`); a Release build
  never downloads one, and a headless build with no `MAC_ROM_PATH` fails with a
  plain message.
- **`USE basilisk`** plans `BASILISK.SETUP`: the system disk copied to the app's
  `SharedSupport/basilisk/boot.hfv` and the ROM to `mac.rom` beside it.
  `BASILISK.CDROM ${input.disc-1}` keeps a disc's image in the app as the Mac's CD
  (`cdrom-<n>.iso`): a disc input built from an image gives it as `disc-1.image`.
- **`BASILISK.RUN --automation=<script>`** does at build time what only the Mac
  itself can, such as running Apple's Installer: it boots the tree's Mac with the
  in-process helpers inserted, and `basilisk_mac.m` drives it by the script
  (`BASILISK_MAC_AUTOMATION`), a line at a time, then shuts it down. A line is one
  of puppet control's requests (`click 440 418`, `key cmd+option+w`,
  [docs/wine-in-process-helpers.md](wine-in-process-helpers.md#puppet-control)),
  `type <text>`, `wait <seconds>`, `wait-for <seconds> <text>`, which waits for the
  text to be on the Mac's screen (Vision reading a picture of the window, scaled
  to twice its size; case and spaces don't count, and in text of eight letters or
  more one letter in eight may be misread), or
  `wait-gone <seconds> <text>`, for it to go, `click-until-gone <seconds> <x> <y>
  <text>`, which clicks and clicks again while the text stays on the screen (a
  busy Mac can lose a click; the text is what the click closes, such as a
  licence's Disagree), or `wait-restart <seconds>`, for the
  Mac to restart. Basilisk II keeps its window at a restart, and the screens
  between are gone too soon to be caught reliably, so a restart is told by the
  startup disk (the first `disk` of Basilisk II's prefs): Mac OS marks it
  unmounted cleanly as it restarts and clears the mark as it mounts it again. A
  request the window can't take yet (no window, or none to take it) is tried
  again for 90 s. The script's clicks land even while another app is in front
  (another build's game launched fullscreen, say): Basilisk II starts with SDL's
  `SDL_MOUSE_FOCUS_CLICKTHROUGH`, without which SDL's window takes a click
  then only as a request to bring its app forward, which macOS needn't grant.
  The wrapp's Basilisk II doesn't, so a person's click on its window in the
  background only brings it forward, as usual. The
  helper reports `automation finished` or `automation failed at line <n>` (with a
  picture of the screen left in the temporary folder's `basilisk-automation/`),
  and the step fails on the second, or when the Mac hasn't shut down in
  `--limit` seconds (15 minutes). A failed automation asks the Mac to shut
  down, which a dialog still open can keep it from, so after a failure it has
  60 s before it's stopped, rather than the rest of the limit. Its prefs are the wrapp's, silent. Its layer
  is suggested: what it installs is kept, once per Mac. Its key holds the
  script, as a file the step names, and the hash of the helpers'
  `in_process_helpers.dylib` (`keyInputs`), so a change to `basilisk_mac.m`
  runs the automation again rather than restoring what the old helper made.
- **`BASILISK.STARTUP <basilisk:disk:…:item>`** moves an item on the startup disk
  (an alias the script made) into `System Folder:Startup Items`, so the Mac opens
  it at every boot. It changes the disk with the engine's hfsutils
  (`build-tools/hfsutils`, `hmount`, `hrename`, `humount`, with a `HOME` of its
  own, where they keep the mounted volume), never with code of ours.
- **Its path type**, `basilisk:`, is a path on the emulated Mac in Mac OS's own form
  (`basilisk:Ingenious CD:Ingenious`); it has no place in the app (`BasiliskPaths`).
- **In the wrapp** (`BasiliskRuntime`): the startup disk is the person's, a store
  the launch mounts at `basilisk:disk/` (`STORE basilisk-disk`), copied from the app's
  on the first launch, so what the Mac writes there (a program's Preferences, its
  saves) stays theirs. A launch that ended without the Mac shutting down leaves the
  disk marked as not shut down cleanly, and the next boot would stop to say so: the
  runtime marks it clean first (the HFS Master Directory Block's `drAtrb` bit 8).
  Basilisk II starts with prefs written then: the ROM, that disk, the
  CDs, `--basilisk.screen` (640x480x8 unless said), no JIT (it crashes under
  Rosetta), and `delay 500`, without which QuickTime's movies stop on their first
  frame. The in-process helpers are inserted on every launch, for
  `basilisk_mac.m` (`BASILISK_MAC_EXE`), which:
  - gets the window drawing: Basilisk II presents only when the Mac's screen
    changes, and macOS drops what an occluded window presents (a background
    login's always is), so it pictures the window until it counts as visible,
    and sends SDL an "exposed" event for a full redraw. Never continually: each
    picture stalls Basilisk II for most of a second (a picture twice a second
    made the sound and video stutter), as does each of an automation's
    `wait-for`s;
  - gives the Mac a first pointer position, without which the Finder never
    draws its desktop;
  - gives the window its green button: Basilisk II's fixed-size window is made
    fullscreen-capable and resizable (keeping the screen's shape), and in
    fullscreen its pointer grab and hidden menu bar are undone, so the title bar
    can be reached to leave it;
  - shuts the Mac down when the wrapp quits (SIGUSR2, or the SIGTERM a
    quitting app sends what it started, which SDL would otherwise make its
    quit event and Basilisk II the power key: SDL's own signal handlers are
    kept out, `SDL_NO_SIGNAL_HANDLERS`), or Basilisk II's own
    Quit is chosen (⌘Q, which SDL alone would turn into the power key, leaving
    the Mac asking "shut down now?" with a beep), as Special ▸ Shut Down does,
    asking nothing: the Mac's Finder is sent its Shut Down Apple event
    (`FNDR` `shut`), so each application is asked to quit (one with unsaved
    work asks the person, who may cancel it), the disk is put away marked
    clean, and the Mac powers off, which Basilisk II answers by exiting.
    The Mac sends it itself, at task time: a few bytes of 68k, written into
    the end of the ROM's `.Sony` driver (whose start Basilisk II overwrites
    with its own drivers, so nothing runs the rest), are put in low memory's
    `jGNEFilter`, which the next `GetNextEvent` or `WaitNextEvent` any
    application makes calls; the filter takes itself out, calls the Apple
    Event Manager, and leaves `AESend`'s result beside its code for the
    helper to log. No trap may be run from a host thread or from Basilisk
    II's interrupt handling, hence the filter; and the Finder's event rather
    than `ShutDwnPower`, which, called from the filter, powers off without
    asking the applications to quit. Where the filter can't be set up, the
    send fails, or no application asks for an event in 5 s, it's the power
    key and Return on Shut Down instead, both pressed on the Mac's ADB.
  - with `LAUNCH --basilisk.shut-down=with-program` (`BASILISK_MAC_SHUT_DOWN_WITH_PROGRAM`),
    shuts the Mac down the same way (as the end of a build's automation does)
    once the program it opened has quit, so the app closes with it rather
    than leaving the player at the Finder, and never while the program is
    open, in front or behind the Finder. Which
    applications are open is read four times a second from the Mac's own
    memory (Basilisk II exports `RAMBaseHost` and `RAMSize`), which costs
    Basilisk II nothing, where a picture would stall it: the Process Manager's
    Application menu (menu ID -16489, found in the system menu list, the
    handle at low memory's `0x286`), whose items below its first "-" are the
    open applications, an item added as one opens and taken out as it quits,
    whether or not the menu bar shows. Low memory's `CurApName` wouldn't do: it
    names only the application that has time at that moment, so a program
    left open behind the Finder reads "Finder" there for as long as it's left.
    The menu is believed when two reads in a row agree, since the Mac may be
    changing it; the Mac shuts down as soon as only the Finder is listed,
    after a program has been since the Mac last started (`Ticks` going back
    says it restarted), so the Finder alone at boot or after a restart the
    program asked for isn't taken for a quit.
    System 7.5.3's disk has no AppleScript, so this couldn't be the Mac's own
    startup item.
  - with `LAUNCH --basilisk.mac=hidden` (`BASILISK_MAC_HIDDEN`), keeps the
    Mac's own screens from the player: the window is black through the boot
    (the grey screen, the happy Mac, "Welcome to Macintosh", the extensions)
    and the Finder (its desktop, and the CD's window, which a read-only disc
    remembers open), until the program the Mac opened is showing, and black
    again from its quit, or the app's Quit, until the app closes. Nothing is
    put over the window: Basilisk II's own import of `SDL_RenderPresent` is
    pointed at the helper (`rebindMainImport`, as Basilisk II binds SDL
    lazily), which, while the Mac is covered, clears each frame to black
    before presenting it. So the cover is exact to the frame, fullscreen and
    the green button, the pointer and the keys are Basilisk II's as before,
    and what puppet control pictures is what the window shows. It's never set
    for a build's `BASILISK.RUN`, whose automation reads the screen.
    What the Mac shows is read from its memory at each frame and 60 times a
    second besides (a frame is asked for, with an "exposed" event, when the
    cover moves, as Basilisk II presents only when the screen changes), a
    few hundred bytes each time, nothing while the program plays but those
    reads:
    - **The program is showing** once it's in the Application menu and in
      front (`CurApName`, so `WindowList` is its own), its front window is
      visible, and nine in ten of the frame buffer's samples that window
      covers (a 32x32 grid of the Mac's screen, at `ScrnBase` past Basilisk
      II's `MEMBaseDiff`, checked readable first) differ from the screen
      before it came in front, the Finder's. A window is marked visible
      before it's drawn, and so is its update region emptied: uncovered on
      either, Ingenious's launch showed the Finder for about a tenth of a second.
      The cover comes off at the frame after one that saw it, as the frame
      in hand may have been taken a moment before; or two seconds after its
      window came up, so a program that draws little isn't left black.
      Measured with Ingenious in a background login: the Finder in front 2.4 s
      after Basilisk II starts, Ingenious in front 3.1–3.6 s, its window
      marked visible 0.1 s before it paints its black screen, uncovered at
      3.5–4.1 s, 0.1–0.5 s after its window came up, on its first picture.
    - **It has quit** when, in front, it has no visible window or shows the
      menu bar it hid (Ingenious brings it back as it quits, before the
      Finder draws), covered from that frame; and for good once it's gone
      from the menu. In front only: while a program plays, the Finder has a
      moment of time every five seconds or so (`CurApName` "Finder" for 15–35
      ms), which says nothing. The app's Quit and the wrapp's SIGUSR2 cover
      the Mac for good at once.
    - **No program** in the 30 s after the Finder comes in front: the cover
      gives up, rather than leave the person at a black window.

    A black desktop pattern inside the Mac would add nothing: the cover hides
    the whole boot, which no setting inside the Mac can, and Ingenious fills
    the screen while it runs.

#### The Mac in the wrapp's window

A launch shows the Mac in a window of the wrapp's own (`MacScreenWindow`), not
Basilisk II's, so the game's window is its app's: the wrapp's menu bar and Dock
icon, its Window menu and fullscreen, and Basilisk II out of the Dock and
Cmd-Tab. Nothing of Basilisk II is rebuilt for it: the helper
`basilisk_display.m` works through Basilisk II's imports of SDL2 (a framework
of its own, so each call is an import that can be pointed elsewhere) and the
ADB functions its build exports.

- **The socket.** `BasiliskRuntime` listens on a Unix socket in a private
  temporary directory (`MacScreenServer`, BasiliskKit) and names it to the
  helper (`BASILISK_MAC_DISPLAY`). Messages each way are 24 bytes, a kind and
  five numbers (`MacScreenMessage`, and `DisplayMessage` in the helper). The
  helper says `hello` first, armed or not: when anything it needs is missing,
  Basilisk II's own window shows the Mac as before, and the launch waits for
  that window instead.
- **The picture.** Basilisk II converts what changed on the Mac's screen to
  32-bit pixels and copies it into an SDL texture between `SDL_LockTexture` and
  `SDL_UnlockTexture`. The helper copies each such area into shared memory
  (`shm_open`, unlinked at once, its descriptor sent over the socket with the
  screen's size), and at `SDL_RenderPresent` tells the wrapp what changed and
  whether the Mac is covered (`--basilisk.mac=hidden`, above, shown black by
  the wrapp). The wrapp pictures that memory on the socket's thread and shows
  only the latest picture on the main thread, scaled to fit, its pixels kept
  sharp at a whole multiple, keeping the Mac's shape (black either side in
  fullscreen on a wider screen).
  The window opens at the biggest whole multiple
  that fits the screen, keeps the Mac's shape as it's resized, and shows
  itself at the first picture. The picture never depends on a window being
  seen, so the "getting the window drawing" above isn't needed, nor done.
- **Basilisk II's own window** is made hidden (`SDL_CreateWindow`'s flags) and
  never fullscreen, and nothing is drawn into it (`SDL_RenderCopy`,
  `SDL_RenderClear` and `SDL_RenderPresent` do nothing). Its process is an
  accessory app (SDL's `SDL_MAC_BACKGROUND_APP`, set by the helper before SDL
  starts), kept from App Nap.
- **The keys and the mouse** go from the wrapp's window to the Mac's ADB
  (`ADBKeyDown`, `ADBKeyUp`, `ADBMouseMoved`, `ADBMouseDown`, `ADBMouseUp`),
  on one thread, as Basilisk II's own event loop calls them. A key is its Mac
  key code, which is the ADB code but for the right-hand modifiers, Control
  and the arrows (`basiliskDisplayADBCode`); Caps Lock is down while it's on;
  the Mac repeats held keys itself. The pointer is a position on the Mac's
  screen, and the Mac draws it, so the Mac's own is hidden over the window.
  Command combinations go to the Mac but for the wrapp's menus' (⌘Q, ⌘H, ⌥⌘H,
  ⌘M, ⌃⌘F), released 60 ms later, as macOS sends no release for them. Keys and
  buttons held as the window loses the keyboard are let go.
- **Closing the window** quits the app, which shuts the Mac down. The helper
  takes its socket closing as the wrapp gone, and shuts the Mac down itself.
- **Puppet control** answers for the wrapp's window (`helperRemoteScreen`): its
  pictures are the shared memory (black while covered), at scale 1, so its
  points are the Mac's pixels; clicks and keys go to the ADB as the window's
  do; `focus` and `yield` are asked of the wrapp; and `hello` names the wrapp
  (`shownby=`), whose window WrappPuppeteer waits for and judges focus by.

`SECOND_CHANCE_BASILISK_DISPLAY=0` leaves the Mac in Basilisk II's own window.
A build's `BASILISK.RUN` always uses Basilisk II's own window.

### What an engine has

A version of an engine may have, itself, what its module's code would
otherwise make up for or may use: a fix one of the wine module's in-process
helpers or patches makes, or a feature only some builds have. Its `has:`
says so, by names the module's Swift knows, so nothing has to guess from a
version number which Wine has what:

```yaml
versions:
  - version: "11.22-macfixes.1"
    has: ["msync", "plugin-hook", "app-embedded", …]
```

The build records a version's `has:` in the wrapp's lock
(`WrappLock.ModuleRef.has`), and the wrapp hands it to its Wine
(`Wine.engineHas`), which sets msync's variables by it. A wrapp built
before it was recorded knows nothing, and does everything as before, as does
a build's tree, whose lock, an update's, may be another Wine's. Preparing an engine reads the
module's data directly. The wine module's names:

| Name | What the engine has | What stands down |
| --- | --- | --- |
| `msync` | CrossOver's msync and esync (Sikarugir's builds; WineHQ's have neither) | `WINEMSYNC` and `WINEESYNC` are set only for a Wine that has it, or that isn't known not to |
| `cocoa-start-wait` | Wine waits for a program's main thread to start Cocoa for as long as it takes | nothing of ours does it now; on a Wine without it, a loaded Mac can leave a program with no display driver, which the wrapp starts afresh once ([wine.md](wine.md#cocoas-5-s-start)) |
| `rosetta-fs-addr32` | Wine emulates an `fs:` access with the 0x67 prefix, which Rosetta faults on | nothing of ours does it now: with `rosetta-softice-probes`, what lets Armadillo-wrapped programs run ([big-fish.md](big-fish.md#armadillo-under-rosetta)) |
| `rosetta-softice-probes` | Wine skips the Windows 9x SoftICE probes (`int 68h`, `int 41h`) Armadillo makes | as above |
| `plugin-hook` | Wine's Mac driver loads each dylib `WINEMAC_PLUGINS` names (`:`-separated, or its `Plugins` value), in `macdrv_init`, before Cocoa starts | `Wine` sets `WINEMAC_PLUGINS` to the in-process helpers; a Wine without it runs with none ([how they load](wine-in-process-helpers.md#how-they-load)) |
| `app-embedded` | Wine's Mac driver can hand a program's windows to the app that started Wine (its host mode), when `WINEMAC_HOST_SERVICE` names a host listening and the prefix's `HostWindows` is on | a wrapp shows the program's windows as its own, unless the debug switch `SECOND_CHANCE_HOST_WINDOWS=0` says not to ([wine.md](wine.md#a-programs-windows-in-the-wrapps-own)) |
| `gdi-scaled-centred` | Wine 11's Mac driver puts a GDI picture win32u scaled up from an emulated mode at the window's rect, with black bars, in the window's own surface rather than a client view | nothing of ours places the picture now; [native fullscreen](wine-in-process-helpers.md#a-display-mode-the-launch-sets) takes such a window, which has no subview, into a Space. On a Wine without it the picture is off-centre from the mouse |
| `activation-policy` | Wine's Mac driver reads `ActivationPolicy` (`accessory`) from `Mac Driver`, globally or per program through `AppDefaults\<exe>\Mac Driver`, and `WINEMAC_ACTIVATION_POLICY` (`accessory` or `regular`) over both: such a program has no Dock icon, is never brought to the front, and its topmost windows stay at the normal level | the big-fish module's manager stage sets it for the Game Manager's programs (`bfgclient.exe`, and `bfgprocess.exe`, which a wrapp starts the game through, and its two services); [hidden windows](wine-in-process-helpers.md#hidden-windows) keeps only the Game Manager's windows off the screen. An unattended build sets the variable for every program it runs ([wrapp-build.md](wrapp-build.md#headless-runs)) |
| `host-event-time` | The host mode turns an event's time, on `-[NSEvent timestamp]`'s clock, into Wine's ticks as the plain driver does | the window host sends times on that clock; without it, on the clock Wine's ticks count on, sleep included, which the driver then takes as they are ([wine.md](wine.md#host-events-hours-old)) |
| `color-depth` | Wine tells one program the screen has the depth `AppDefaults\<exe>\Mac Driver\ColorDepth` names (`8`, `16`), in gdi32, with a system palette at 8 bits, and the rest of Wine stays at 32 | a bundle sets it for a program that won't run on more colours (Webmaster, `WINE.REGISTRY`) |

Our 11.23 build, which every program runs on, has them all; our 11.22
build, which they ran on until it came, has all but `host-event-time`;
Sikarugir's 10.0_8, which the module offered until 2026-12, had only `msync`. A name is added
here when the code that acts on it is, and to a version when a build of it
has been seen to have it, not because its version number says it should.

### The engine store

Prepared engines are kept in `~/Library/Caches/SecondChance/engines/<prepared
hash>/` (`EngineStore`), so each is fetched and prepared the first time a
build needs it and found after that; nothing is fetched ahead of a build.
Only a version whose package names its `prepared` hash can be stored.

- An engine is prepared under `.incoming-<hash>-<uuid>` and renamed into
  place whole, so nothing finds half of one.
- Two builds wanting the same engine, in one process or two, take a lock on
  its hash (`.locks/<hash>.lock`): one prepares it, and the other then finds
  it.
- A tree missing a file its list names, as macOS emptying the cache can
  leave one, is prepared again.
- `prune(keeping:)` removes engines no listed version names, and what a
  preparation that stopped partway left; one whose lock is taken is being
  prepared, and is left.

**Where `/Users/Shared/second-chance/engines` is there**, the store is that folder,
shared by every user, so another user's background login (a Screen Slots slot)
doesn't fetch and prepare every engine again (`EngineStore.standardRoot`). Nothing
makes it on its own: `sc engine fetch --shared` makes it (or a host that wants one
can, with `SharedFolders.make`), and it's used from then on whatever made it.
It's made with an inheriting ACL that lets every user
use and add to it, and the lock and the rename work across users as across builds.
A user who can't write it uses their own store. Since any user could change a shared
engine, and a wrapp signs and runs what it copies, an engine another user prepared is
used only when its tree hashes to the hash recorded for it when it was signed,
`.signed/<prepared hash>` (`isTrusted`, a second or two for Wine); one that doesn't, or
has no record, is prepared again. The package's `prepared` hash can't be checked there:
it's taken before signing, as `codesign` signs ad hoc differently each time, and the
store keeps the signed tree. Checked against it, no user ever trusted another's engine,
and each deleted the shared one and prepared it again, sometimes under another
account's build that was copying it. The record is written by whoever prepared the
engine, so it catches a tree damaged or changed since rather than proving who made it.

It is a cache: a wrapp holds its own copy of its engine, so clearing it costs
only the next build's download. `sc engine fetch [<id>…]` fills it here, as
a build would.

A build installs the engines it needs from the store
([wrapp-build.md](wrapp-build.md#the-template)); Second Chance itself carries
none.

### Trying a build before it's published

A version's sources must be `https` URLs, and a build takes only a version
whose package names its `prepared` hash, so an engine build that isn't
published yet (a quick build of a fix, say) is tried through a temporary
version, never committed:

1. Add a version after the module's last (`11.23-macfixes.99`, `preview:
   true`), its source's `sha256` and `size` the file's, and any `https` URL
   (`https://example.invalid/<file>`): it won't be fetched.
2. Put the file in the download cache of the user who builds, named by its
   hash: `~/Library/Caches/SecondChance/downloads/<sha256>`
   (`Downloader.standardCache`). In a Screen Slots slot that's the slot's
   user, not yours.
3. `sc engine prepare <module> --version <it>` prints its `prepared` hash;
   add it.
4. Point the bundle's `FROM --module=<module>@<it>` at it, and build with an
   app build (`--skip-app-build` keeps the app's modules).

Take it all out afterwards: the version, the cached file, the `FROM`.

## What lives where

| Module | Data | Read by |
| --- | --- | --- |
| `wine` | `stages/prefix`: the Wrappfile stage a new prefix is made by — its drives (`WINE.DRIVES`), then `functions/prefix-settings`: `EmulateModeset` (`WINE.REGISTRY`), `nocrashdialog` (no Wine crash dialog, so a crash ends the program at once, its backtrace in the log) and `isolate_home` (both `WINE.WINETRICKS`), in order; `stages/update`, the `wine-prefix` update, which gives an old app's prefix this Wine and those settings again ([wrappfile.md](wrappfile.md#updates)); `functions/cnc-ddraw`, cnc-ddraw and its `ddraw.ini` settings, which a DirectDraw game's stage runs (`DO wine.cnc-ddraw`); `functions/builtin-direct3d`, Wine's own Direct3D before any copy in a program's folder, which the Direct3D games' Steam stages run ([wine.md](wine.md#dxvk-in-a-programs-folder)); `functions/dxmt`, DXMT's Direct3D 10 and 11 in the app's `SharedSupport/dxmt/`, which its Wine loads through `WINEDLLPATH_DXMT` ([wine.md](wine.md#direct3d-10-and-11)); `functions/dxvk`, DXVK-macOS's `d3d11.dll` and `d3d10core.dll` put beside a 64-bit program, for one that needs Direct3D 10 or 11 ([wine.md](wine.md#direct3d-10-and-11)); the patches a stage asks for are `WINE.PATCH` lines of its own ([above](#the-wine-modules-patches)) | `WineManager`, as it makes a prefix, and the wine module's executor, which carries the steps out (through `ModuleSteps`); Steam's and Big Fish's builders run `cnc-ddraw` themselves for a DirectDraw game until their editions have stages |
| `wine` | `routine-errors.yaml`: Wine's routine `err:` lines | the wrapp's quit check (`GameQuitCheck`), compiled in by `sc generate` |
| `steam` | `stages/client`: Steam's client in the wine module's prefix, ⌘ acting as Ctrl in its windows (`FROM --module=steam@1 client`); `functions/install`, the game installed by Steam with the shared sign-in, then signed out (`DO steam.install`) | `SteamWrappBuilder`, which carries the client stage out before the game is known and the edition's steps after ([steam.md](steam.md#building)) |
| `big-fish` | `stages/manager`: the Game Manager in the wine module's prefix, from its installer pinned by its hash, ⌘ acting as Ctrl in its window (`FROM --module=big-fish@1 manager`); `functions/install`, the game installed and activated, then the account taken out (`DO big-fish.install`); `functions/cnc-ddraw`, cnc-ddraw hooking the functions themselves, as Armadillo rebuilds a game's imports (`DO big-fish.cnc-ddraw`) | `BigFishWrappBuilder`, which carries the manager stage out before the game is known and the edition's steps after ([big-fish.md](big-fish.md#the-build)) |
| `wine`, `scummvm`, `dosbox` | `module.yaml`'s `runtime: { save-warning }`: whether their programs get the save warning before they start (Wine's do) | the wrapp (`ModuleID.showsSaveWarning`), compiled in by `sc generate` |
| `steam` | `routine-errors.yaml`: what Steam logs as it starts | the same, for a game launched through Steam |
| `big-fish` | `routine-errors.yaml`: what the Game Manager's window logs as it draws, which comes down a game's own output when the Game Manager starts it (a free trial) | the same, for a game launched through Big Fish |
| `nancy-drew` | `patches.json`: Her Interactive's patches ([game-patches.md](game-patches.md)) | `GamePatchCatalog`, and `setup-game-patches.sh`, which stages their archives in the app's download cache |
| `nancy-drew` | `ini.yaml`: what every `.ini` in a game's folder has changed once it's installed (LCD mode, saves in Documents) | the nancy-drew module's executor, for `NANCY-DREW.CONFIGURE-INI` (`DO nancy-drew.configure-ini`) |
| `nancy-drew` | `clean-exit-log.yaml`: the log Her's later engine writes, and its clean-exit line | the wrapp (`HerEngineLog`), compiled in by `sc generate` |
| `nancy-drew` | `assets/*.au3`: the AutoIt scripts that click through an installer that won't run silently, and patchers with no silent mode | `GameInstallerRunner` |
| `nancy-drew` | `needles/`: the splash screens many games share and the main menu's Exit, and `scenarios/`: `quit-from-menu.yaml`, the test every game's bundle names, and the fragments scenarios include (`fragments/splash-screens.yaml`) ([testing.md](testing.md#scenarios)) | WrappPuppeteer (`TestData`), from the source tree or its bundle's copy |
| `nancy-drew` | `functions/rosetta-fixes` and `assets/rosetta-fixes/comdlg32.dll`: the DLL that makes a game's sound and snow fast under Rosetta, and the function that lays it in (`DO nancy-drew.rosetta-fixes`, Waverly Academy's stages) ([above](#rosetta-fixes)) | the Wrappfile checker and planner, and the game, which loads it |
| `nancy-drew` | `functions/native-d3dx9`: the game's own Direct3D helpers (`d3dx9_30` to `d3dx9_43`, beside its program or from its DirectX prerequisites) loaded before Wine's, as Wine 10 always did (`DllOverrides`, `native,builtin`), written by every Direct3D game's stages (`DO nancy-drew.native-d3dx9`). Wine 11 loads its own, whose `ID3DXFont::DrawText` wraps text in a loop that never ends when a line has no room for a single letter: White Wolf's subtitles at its peg-board puzzle | the Wrappfile checker and planner, and the game, which loads them |
| `nancy-drew` | `functions/patch`, `functions/configure-ini`, `functions/set-icon`: Wrappfile functions (`DO nancy-drew.patch --id=… --into=…`), the first two written by each stage that installs a Wine game, the last (the games' icon, `COPY` and `APP --icon`) by every game's; `assets/installshield-custom-dialog-automate.au3`, the script `INSTALLER.RUN --automation` names for an InstallShield installer that won't exit by itself; `assets/nancy-drew.icon`, the games' icon, and `assets/nancy-drew.icns` compiled from it by `sc generate` for their `APP --icon` | the Wrappfile checker and planner, and the builders carrying the plan out |

Second Chance's app finds the nancy-drew module through `NancyDrewModule`.
Its scenarios are data, run by WrappPuppeteer's `ScenarioRunner`
([testing.md](testing.md#scenarios)).

The wrapp reads no YAML, as only the builder does, so what it needs of a
module's data is generated as Swift by `sc generate` and checked in; a test
fails when it isn't what the data makes. A change to the `prefix` stage's
steps changes the prefix layer's key, so the next build makes a fresh prefix
by itself
([wrapp-build.md](wrapp-build.md#the-layer-cache)).

## Releases

A module has **versions**, which bundles constrain (`USE wine@11.23-macfixes.4`), and
**releases**, our fixes beneath them: one number per module, counting up,
never written in a bundle. `Modules/releases.json` records every release: the
versions it provided, its functions and data, and a hash of every file in its
folder but its `notes/`. A release, once recorded, never changes.

Each file is hashed by what a build reads of it (`ModuleReleases.hash`), so
a change to its comments or layout isn't a change to the module: a YAML file
by its values (`yaml:<sha256>`), a Wrappfile its `module.yaml` names (a
stage, function, `stores` or `signals` file) by its instructions with their
comments gone (`wrappfile:<sha256>`), and anything else, scripts included,
by its bytes (a bare sha256). Releases recorded before 2026-12-05 hashed
every file by its bytes, and keep those hashes.

A module's `notes/` holds what we've learnt that's specific to its
programs (the Nancy Drew games' `WindowMode`, in the nancy-drew module's),
as a bundle's `notes/` does for its program
([program-bundles.md](program-bundles.md)): no build reads it, so editing
it needs no new release, and it's left out of the app. What's true of an
engine or a framework whichever program meets it goes in `docs/`.

```bash
./sc module check            # every module valid, each at its recorded release
./sc module release wine     # record wine's files as its current release
```

`sc module` and `sc engine` run the same code as `wrapp-builder module` and
`wrapp-builder engine` (`WrappBuilderTool`,
[dev-cli.md](dev-cli.md#wrapp-builder)), which take the modules folder as
`--modules <dir>`.

So **changing anything a build reads in a module's folder means raising its
`release:`** and recording it with `sc module release`; a comment needs
neither. `sc module check` (and the unit
tests) fail on a module whose files differ from what its release recorded,
naming the files. A new release is compared with the one before: for a
version both provide, it may not drop a function or a data table, since a
bundle can't choose a release and must keep working; that needs a new
version. It may stop providing a version altogether. The exceptions are
named under `retired`, and go: a table only Second Chance's own Swift ever
read, which no bundle could (the wine module's `prefix.yaml`, which the
`prefix` stage replaced), and a function whose work a Wrappfile now says
itself (`functions/keep-thread-handles` and `functions/skip-synth-playout`,
which only ran `WINE.PATCH`). A `DO` of a retired function is refused,
naming it retired, and the module's `module.yaml` says what to write instead.
