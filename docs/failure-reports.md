# Failure reports

When a build or a game fails, or Second Chance or a wrapp crashes, a report
goes to [Sentry](https://sentry.io), at the detail the person chose. This is
how the developer hears about failures nobody files an issue for, and how
often each one happens.

The code is the `SecondChanceReporting` module, in
`Packages/SecondChanceKit/Sources/SecondChanceReporting/`: `FailureReporter` and
`SuccessReporter` are the only files that import Sentry, and
`Views/FailureReportCallout.swift` and `Views/CrashReportPrompt.swift` are
the UI.

## Levels

One setting covers Second Chance and every wrapp (`ReportingPreferences`). It
is a JSON file, `~/Library/Application Support/SecondChance/failure-reporting.json`
(read key by key, so a file missing a key keeps the rest; one that can't be
read at all stands for the most private setting short of Off, Manual with
success reports off, as the person may have chosen to send nothing and we
can't tell),
because each wrapp is its own bundle with its own `UserDefaults`. It is read
afresh at each failure, so a change made in Second Chance reaches wrapps that
are already running.

| Setting | A failure | A crash, at the next start |
| ------- | --------- | -------------------------- |
| **Basic** (the default) | Sent basic | Sent basic |
| **Detailed** | Sent detailed | Sent detailed |
| **Manual** | The error screen offers Send Detailed / Send Basic / Don't Send | An alert offers the same |
| **Off** | Nothing sent, nothing asked | Nothing sent, nothing asked |

**A basic report can be followed by a detailed one.** Once a basic report
has gone, the error screen says what a detailed one adds and offers Send
Detailed Report (`FailureReportModel.sendDetailedToo`), for a failure the
person wants looked into properly. It sends a second event of the same
failure, which groups with the first, tagged `follows_basic` with the basic
one's event id.

**Off is only in Settings.** Reports are how failures get found and fixed,
so the first-failure question offers a basic or a detailed report, never
none; a quiet line under it says reports can be turned off in Settings. Off
is saved as `"level": "manual"` with `"off": true` beside it, because wrapps
built by an older Second Chance read the same file and don't know an `off`
level: a file they can't decode leaves them at their defaults, which send,
where Manual leaves them asking.

**The first failure anywhere sends nothing until it is asked.** Until
`promptShown` is set, `FailureReporter.report` returns
`ReportOutcome.askingHowDetailed`, and the error screen asks whether to send
a basic or a detailed report. The question makes the case that a detailed
report is usually what it takes to fix the problem. The answer sends this
report and becomes the setting, Basic or Detailed. The screen's way out (Quit,
Start Without Steam, Start Over) stays hidden until then
(`HiddenUntilReportAnswered`). Leaving anyway sends the report basic on the
way out: `FailureReporter.wait`, which every exit path calls, sends any
unanswered first failure as basic before it waits. That covers Cmd-Q, a run
that ends with no error window, and the wrapp's start-up errors. Nothing is
recorded as answered then, so the next failure asks again. A crash has no
error screen, so an alert asks the same question at the next start, and the
crash is sent at the answer. Esc picks neither. Choosing a level in Settings
counts as having been asked, even while the question is up. Saving the
settings posts a distributed notification
(`ReportingPreferences.changedNotification`), and an error screen still
asking, in Second Chance or any wrapp, takes the setting as its answer at
once (`FailureReportModel.followSettings`): it sends at that level, or
nothing for Off or Manual. The quiet line under the question says so.
Leaving before the notification arrives does the same
(`FailureReporter.unansweredDetail`). Where nobody is there to answer (a headless build, a wrapp
WrappPuppeteer drives, a test: `FailureReporter.canAsk`), which happens only
when `SECOND_CHANCE_REPORTING=1` forces reporting on, no alert is shown and a
crash goes at the setting's level, Manual sending nothing.

What each report contains:

| | Basic | Detailed |
| --- | :---: | :---: |
| Version and build, macOS version, CPU architecture, Mac model | ✓ | ✓ |
| `process` (`app` / `wrapp`), game slug, source, engine (tags) | ✓ | ✓ |
| A wrapp's: `edition` and `bundle_version` (tags), from its lock, below | ✓ | ✓ |
| `translocated`, `memory` and `memory_pressure` (tags, below) | ✓ | ✓ |
| What failed, how (`kind`) and the stage: our own fixed words | ✓ | ✓ |
| A crash's stack trace, and its message (redacted) | ✓ | ✓ |
| The `FailureSummary` block (as the event's `summary` extra) | | ✓ |
| `failure-report.zip`: the log, and the diagnostics bundle if there is one | | ✓ |
| In the zip, for a crash: macOS's crash report (the `.ips`) | | ✓ |
| In the zip, for a failure: screenshots of the process's own windows (a build's as it failed) | | ✓ |
| `startup_files` (tag): whether the game's start-up files are there and whole (`ok`, `missing`, `unreadable`) | ✓ | ✓ |
| `last_question` (tag): the latest question a build asked and how it went, below | ✓ | ✓ |
| The trail: what happened in the run before it, in fixed words with their times (breadcrumbs, below) | ✓ | ✓ |
| In the zip, a wrapp's: the game's start-up files listed (path, size, date, SHA-256, whether whole) | | ✓ |
| In the zip, for a start that failed before the game drew: those files themselves, up to 1 MB | | ✓ |
| A comment and an email address, if the person adds them | ✓ | ✓ |

**A wrapp's reports say how it was built.** One source can build a game
more than one way: a Her download is the bundle's `her-windows`, `her-mac`
or (a Mac download that is a disc image) `cd` edition. So every report a
wrapp sends carries its `source` (from `AppSettings.plist`) and, from its
lock (`WrappLock.json`), the `edition` built and the bundle's version as
`bundle_version`; its launch log's header has a `built from` line with
those and the Second Chance that built it. A wrapp built before locks
(before 2.0.0) has only the source.

**A basic report contains no message text of ours**, because messages and
associated values can hold paths; a crash's own message, redacted, is the
exception, since it is often all that says why it crashed. The kind of a thrown error is
`ErrorChain.identifier`: its type and case (`WrappBuildError.installIncomplete`,
`NSCocoaErrorDomain 513`), with underlying errors in the `caused_by` tag, and
for an error that says how a program ended (`ProgramExitError`: a Wine
program's `WineError.executionFailed` or `.terminatedBySignal`) its
`exit_code` or `signal` tag, so a basic report still tells a program that
couldn't be run at all (126) from one that failed. For a
game run it is how the run ended: `quit-unexpectedly`, `never-started`,
`killed-by-signal`, `exit-code` or `no-window`, with `exit_code`, `signal` and
`diagnostics` tags, `wine_lock_cycle` (`game`, or `other` for another
program of its session) when a diagnostics bundle's sample showed one stuck
for good on a thread suspended inside dyld
([wrapp-launch.md](wrapp-launch.md#diagnostics-bundles)), and `copy_protection` (`securom`, `safedisc`,
`starforce`) when the game's `.exe` is wrapped in disc copy protection
(`CopyProtection`). That is only a tag: whether such a wrapper is why a game
failed is for the report to show, and the launch and the build log it too.

An error that can say more about itself in fixed words conforms to
`ReportTaggedError` (`WrappLogging`), and its `reportTags` are added to the
report's tags. When a step can fail several ways that the system reports as
one error, give each its own case, so the `kind` names the step, and use the
tags for what was in the way. A drive letter a wrapp couldn't set is
`WineDrives.Failure` (`makingDrivesFolder`, `makingEntry` or
`placingEntry`), with `drive_entry` (`dosdevices`, `a:`, `y::`) and `found` and
`found_above`: what was at the entry and at the folder holding it (`nothing`,
`folder`, `file`, `link-to-folder`, `link-to-file`, `broken-link`, …).
Mounting the saves folder once failed with only `NSCocoaErrorDomain 516`
("file exists"), which a file at `dosdevices` and a link left at `a:` both
give. The log also lists every entry in `dosdevices` and where each link
goes, which a detailed report carries.

A disc image hdiutil wouldn't open, though it looks whole
(`DiscImageError.wontOpen`, [wrapp-build.md](wrapp-build.md#the-disk-build-step-by-step)),
carries what was found in its `Refusal`: `hdiutil`, what hdiutil said
(`not-recognised`, `no-mountable-fs`, `permission`, `busy`, `io-error`,
`missing`, `corrupt`, `none` or `other`); `image_kind`, what the file's
first sectors say it is (`iso9660`, `iso9660-udf`, `udf`, `apm-iso9660` for
a hybrid Mac and PC disc, `apm`, `hfs`, `hfs-plus`, `udif`, `raw-cd`,
`empty`, `unreadable` or `unknown`, with `-converted` when it was a raw
image converted first); `iso_side`, how mounting its ISO 9660 side by hand
went (`not-tried`, `attach-failed`, `mount-failed`); and `image_location`,
where the file is (`internal`, `external`, `network`, `icloud`,
`icloud-not-local` while only in iCloud, `cloud-storage` for a File
Provider such as Dropbox, or `unknown`). A basic report then tells a file
that's still in the cloud from one hdiutil reads but rejects. A file that
isn't a disc image at all (`notADiscImage`), is cut short (`incomplete`) or
that another app has open (`inUse`) carries `image_kind` and `image_location` too (`DiscImageError.Found`), so
a program or a Mac disk image chosen as the disc is told from a copy that
didn't finish.

A Steam account with none of the games (`WrappBuildError.steamNoGamesOwned`)
carries `steam_apps`, roughly how many apps it has licences for: `0`, `1-9`,
`10-99` or `100+`. Next to none may mean they hadn't all arrived; a library
of them means the account just doesn't have the games.

An engine that couldn't be downloaded from any of the URLs its module
names (`WrappBuildError.engineUnavailable`, which carries an
`EngineDownloadFailure`) says what it was and why each URL failed:
`download` (`engine`, or `mac-rom` for the ROM a Debug build fetches),
`engine_module` (`wine`, `scummvm`, …), `engine_version`, and
`download_failures`, one word for each URL in the order they were tried,
space-separated: `offline` (the Mac isn't connected), `dns`, `connection`,
`timeout`, `tls` (a certificate, or a filter or captive portal in the way),
`http-4xx`, `http-5xx`, `hash-mismatch` (an answer that wasn't the file),
`cancelled`, `disk` (the cache couldn't be written) or `other`
(`Download.FailureKind`, which the downloader works out from each URL's
error and status). So `offline offline` is the person's Mac, and `http-4xx`
from one URL while others got through is a URL of ours that has gone. A
free game's download reports each URL that failed the same way, in `reason`.

A file of an engine's that macOS refused to let be opened just after it was
unpacked (`WrappBuildError.engineFileBlocked`, which carries an
`EngineFileRefusal`) is a security program's doing, as a rule: antivirus
apps take some of Wine's own Windows programs for malware (`certutil.exe`).
Its tags are `engine_module`, `engine_version`, `errno` (1 is what a
security program's refusal gives), `blocked_file`, the file's path in the
engine, which is ours and the same on every Mac, and `security_programs`, the
known ones running, by fixed words (`SecurityPrograms`: `surfshark`,
`malwarebytes`), or `none-known`, or `unknown` when the processes couldn't
be listed. One running needn't be the one that refused. The log also names
the system extensions running, which a detailed report carries.

A disc that stopped being readable (`WrappBuildError.discUnreadable`) has
`disc_state`, `gone` when its volume was no longer mounted (a drive that
disconnected) or `mounted` when it was still there (a scratched disc, as a
rule), and `errno`, what reading it gave. Second Chance moved or deleted while
open is a kind of its own, `secondChanceMoved`, rather than whichever of its
files was missed first.

Every event says how detailed it is in the `report_detail` tag (`basic` or
`detailed`), so `report_detail:detailed` in Sentry's search finds the ones
with a zip. A crash sent at the next start also has `crash:previous-run`.

Three tags are there for crashes nobody can explain yet, to see what they
have in common. `translocated` is `yes` when macOS ran the app from a
translocated copy (`AppTranslocation`, and [Moving to
Applications](updates.md#moving-to-applications)). `memory` is the Mac's RAM.
`memory_pressure` is the worst memory pressure the Mac has reported during
the run: `normal`, `warning` or `critical`. Each is set on the scope, which
the SDK stores with a crash, so a crash's report shows them as they were
when it crashed.

Grouping is `[process, what, kind, stage]`. The game is a tag rather than part
of the fingerprint, so one Wine problem across many games is one Sentry issue,
and that issue can still be filtered by game.

### The build's questions

`last_question` is the latest question a build in this run asked and how it
went, in fixed words, `<kind>:<outcome>` (`WrappBuildViewModel.noteQuestion`,
`FailureReporter.setLastQuestion`): the question's `BuildQuestion.Kind`
(`unrecognised-disc`, `disc-2`, `steam-game`, …) and the id of the button it
was answered with (`choose-another`, `cancel`, `send-info`, …), or `asked`
while it's shown, `cancelled` when the build was cancelled meanwhile,
`withdrawn` when something else answered it (disc 2 going in), `replaced`
when another took its place. Sending installer info adds what came of it:
`unrecognised-disc:send-info:previewed` as the preview opens, then
`declined`, `sent` or `failed` (`ProgramSampleReport.Offer`), or
`unavailable` when reports can't be sent. It's set on the scope, so every
report after it carries it, a basic one included, and it isn't cleared
between builds: choosing another disc or cancelling starts the next build,
whose report then says what was done about the last one's question; the
[trail](#the-trail) says which build asked it. The log has the same, with
the time each answer took and the choice picked. Titles are never sent:
they're translated, and can name a game or a file. `setLastQuestion`
refuses anything but fixed words (`FailureReporter.isFixedWords`: letters,
digits, hyphens, dots and colons, so no sentence and no path).

### The trail

A basic report carries no log, so on its own it can't say what led up to
it: whether this was the person's first try or their fifth, or what they
did about the last one. The trail says so, in fixed words. It's the run's
newest 50 steps (`FailureReporter.trailLength`), each a category and what
happened, with its time, carried by every report at either level as
Sentry breadcrumbs:

| Category | Steps |
| --- | --- |
| `build` | `started:<source>`; each stage reached, once (`detecting-game`, `setting-up`, `copying-installer`, `installing`, `configuring`, `saving`: `WrappBuildState.trailStep`); and how it ended: `completed`, `cancelled`, `cancelled-before-start`, or `failed:` and the error's type and case, as a basic report's `kind` has it (`WrappBuildViewModel.trailOutcome`) |
| `question` | Each question shown and how it went, as [`last_question`](#the-builds-questions) has it |
| `disc` | The volume a disc build's chosen disc is on, `chosen:<kind>:<file system>` (the kinds `VolumeKinds` gives, `startup-disk` for the Mac's own: `chosen:external-drive:exfat`); and a disc that read a moment earlier and then couldn't be, `unreadable:mounted` or `unreadable:gone` when its volume was no longer mounted, a drive that dropped out (`DiskWrappBuilder.noteUnreadable`); what was given as disc 2, `disc-2:ok`, `disc-2:empty` or `disc-2:same-as-disc-1` (`SecondDiscProblem`); and `kept-from-earlier-build` when the discs came from a [layer](wrapp-build.md#the-layer-cache), not read by this build |
| `report` | Each report sent, `<detail>:<event id>`, so a later one points to it |

A near miss's report then reads as a story:
`build started:disk`, `build detecting-game`,
`question unrecognised-disc:asked`, `question unrecognised-disc:choose-another`,
`build detecting-game`, … The trail goes no further than a build's own
steps: not which game or file (the tags say the game), no text, nothing of
how the app is used apart from building. Steps are added with
`FailureReporter.addToTrail`, which refuses anything but fixed words; the
SDK's automatic breadcrumbs stay off, and the scrubber drops any breadcrumb
that isn't a trail step (`ReportScrubber.isTrailStep`): a fixed-word
category and step, with no data. A step something else needs adds a call to
`addToTrail` where it happens. The trail isn't cleared between builds, so
it reaches a few builds back; a wrapp has its own, empty until something
there adds to it.

### The game's start-up files

A file the game reads by itself as it starts can stop every start when it
is damaged, and it outlives a rebuild of the game's app, as it sits in the
game's folder in Documents: Labyrinth of Lies, after a quit cut its
`Attic.hia` short, quit 2 s into every start (SECOND-CHANCE-10). A saved
game can't be why a start fails before the game draws, as none was loaded
yet, so reports carry these files and never the saves. A bundle names them
in its volumes' `startup-files`
([program-bundles.md](program-bundles.md#volumes)), and the wrapp gives
them to `FailureReporter.setStartupFiles` as it starts (`StartupFiles`).

Every report from a wrapp whose bundle names them has the `startup_files`
tag, in fixed words: `missing` when none is there, `unreadable` when one
can't be read or isn't whole, otherwise `ok`. A detailed report's zip has
`startup-files/listing.txt`, each file's path in its volume
(`wine-documents/Labyrinth of Lies/Attic.hia`), size, when it changed,
SHA-256 and whether it is whole: a Her settings file by its layout
(`HerSettingsFile.isWellFormed`), an `.INI` by its lines, anything else
unchecked. A settings file the wrapp set aside as unreadable
(`Attic.hia (unreadable <time>)`) is listed too, as it is the one that
stopped the game. When the start failed before the game drew anything
(`kind` `never-started` or `no-window`, `diagnostics` `exited-before-window`,
`exited-before-game` or `quit-early`) or the wrapp found the settings file
unreadable (`settings_file`), the zip carries the files themselves
(`FailureReport.carriesStartupFileContents`): newest first, up to 1 MB
(`ReportBundle.startupFilesCap`), text redacted, a binary one such as
`Attic.hia` as it is. The preview lists them under the game's settings
files, a binary one shown byte by byte, with a line saying what they are.

## What leaves the Mac

Every event, ours or the SDK's, passes through `scrub` in `beforeSend`:

- it clears the server name, the request and the module list;
- it keeps only the user's random installation ID;
- for a basic report, it cuts Sentry's contexts down to the allow-list in
  `ReportScrubber.basicContextKeys` and drops extras;
- at both levels, it keeps only the [trail](#the-trail)'s breadcrumbs;
- it runs every remaining string through `ReportRedactor`.

`ReportRedactor` first redacts the paths in the text (`PathRedactor`, in
`SecondChanceKit`, below), then replaces, wherever they still stand:

- the home folder with `~`, anywhere a path didn't catch it;
- any other `/Users/<name>` or `\Users\<name>` with `/Users/<user>`;
- the user's short and full names, the home folder's name, and the Steam
  account and persona names from the saved sign-in, with `<user>`; the
  given and family names on their own too, as they are capitalised;
- the computer's names with `<computer>`;
- SteamID64s, and the `[U:1:…]` Steam3 IDs in Steam's logs, with `<steam-id>`.

It is made afresh for each report, so a Steam sign-in made since the last one
is covered, and one report's event and zip share it (`FailureReporter` hands
`scrub` the redactor the zip was made with), so a placeholder means the same
place in both.

### Paths

A path keeps what isn't the person's and loses the rest. `PathRedactor` walks
each path from the top of the disk:

- **Kept**: macOS's own layout — the folders at the top of the disk (`/System`,
  `/Library`, `/usr`, `/Applications`…), a home's standard folders (`Desktop`,
  `Downloads`, `Library`…), the Library's (`Caches`, `Application Support`,
  `Logs`…), and the temporary folders (`/private/var/folders/…/T`, `/tmp`);
  everything from a folder of ours on (`SecondChance` or an app id
  `au.gare.callum.…` in a Library folder, `/Users/Shared/second-chance`, so a
  wrapp's prefix and its stores too); and everything on a disc image or a real
  disc, or inside a program — a name ending in a disc image's extension
  (`.iso`, `.dmg`, `.sparsebundle`, `.toast`…) or a program's (`.app`, `.exe`,
  `.msi`, `.framework`…), name and all (`PathRedactor.keepExtensions`). A bundle
  of the person's own (`.photoslibrary`) is no program.
- **Redacted**: the rest, a run of the person's folders becoming one
  placeholder that says what it was: `<folder-N>`, `<file-N>` for a last name
  with an extension, `<cloud-N>` under `~/Library/CloudStorage` and
  `~/Library/Mobile Documents` (kept themselves), and for a volume that isn't a
  disc `<external-drive-N>`, `<internal-drive-N>`, `<network-drive-N>`, or
  `<volume-N>` when nothing is known of it. Another app's folder in the
  Library is redacted too; a container's app id goes, its `Data` read as a
  home. A Steam account's number in `userdata/` becomes `<steam-id>`.

```text
/Users/nancy/Downloads/stuff/nancy-drew.iso         → ~/Downloads/<folder-1>/nancy-drew.iso
/Users/nancy/Library/CloudStorage/Dropbox/a/b.iso   → ~/Library/CloudStorage/<cloud-1>/b.iso
/Volumes/MyHD/games/White Wolf.app/Contents/x       → /Volumes/<external-drive-1>/White Wolf.app/Contents/x
/Volumes/Nancy Drew/install/installer.exe (an image) → unchanged
//nancy@nas.local/share on /Volumes/share (smbfs)   → //<network-drive-1> on /Volumes/<network-drive-1> (smbfs)
```

A placeholder's number stands for one place throughout a report, so two lines
naming one folder show it, and starts at 1 again in the next, so reports can't
be linked by them. A network drive's server, account and share are one
placeholder, whether as `smb://…`, `//user@host/share` or its mount point.

Paths are found where they start in running text — `/…`, `~/…`, Wine's
`Z:\…` (and `Z:\\…` in a quoted string), `file://` (percent-encoded), the
network schemes and `//host/share` — and run to a quote, a bracket that
closes the one before them, a colon and a space, a tab, or the start of another path. Inside
a path a name may have spaces; the last name is the unclear one, as the line
goes on after it. It ends with a known extension (`Setup.exe exited 1`), or
else at a comma, an opening bracket or a dash with a space before it; failing those, the rest of the line is taken as
the name and redacted, so what can't be told is lost rather than sent. A word
after a slash that names no folder at the top of the disk (`start /wait`,
`/qn`) is no path. Redacting twice changes nothing more.

### Volumes

What a volume is can only be asked while it's mounted, and a report may come
after it's gone: a build detaches its images. So `VolumeKinds` looks at every
volume mounted when Second Chance or a wrapp starts (`VolumeKinds.start()`,
beside `FailureReporter.start`), and adds the volume of every path the person
chooses (the open panels and the env-var inputs in `WrappBuildInput`) and of
each image `ISOMounter` mounts as they come. It's kept in memory for the run
only; nothing is written. A crash reported at the next start goes by what's
mounted at that start, and a report sent before the start's look has
finished looks for itself. The look lists mounts from the kernel's own list
(`getfsstat` with `MNT_NOWAIT`), so a network share that has gone away can't
hold it up. A volume is a network drive by its file system; otherwise Disk
Arbitration says whether it's a disk image, a disc's media, or an internal or
external drive. A mount point outside `/Volumes` counts as one (a disc
mounted in a home folder), and one under `/Volumes` nothing is known of is
`<volume-N>`.

The zip's text files go through the same redactor (`ReportBundle`), and a
text file that isn't UTF-8 is left out rather than sent unchecked.

**A build's screenshots are of the step that failed**, not the error screen
that follows it. When a build fails, `WrappBuildViewModel` takes them
(`ReportScreenshots.capture`) before it shows the error screen, whichever of
the bus's `.failed` and the build's own catch gets there first, and both wait
for the same capture. That holds the error screen back for as long as the
capture takes, so it gives up after 2 s and the report goes without them.
They are taken only when a report could carry them (not with reporting off,
in this run or in Settings), ride on the `FailureReport`, and are deleted when
it is let go. Elsewhere, and for a wrapp, whose own windows at a failure are
only its loading window (the game draws in Wine's process), they are taken as
the report is sent.

The screenshots are the one thing a redactor can't check, so
`WindowScreenshots` decides what is in them. They are of the process's own
windows only: ScreenCaptureKit's current-process content, which needs no
Screen Recording permission. An open or save panel is left out, since it
shows the person's folders and files, and so is the log window, whose lines
name them. Nothing else Second Chance or a wrapp shows is personal. A wrapp's
game draws in Wine's process, not the wrapp's, so a wrapp's screenshots show
its loading and error windows, not the game. The windows are listed on the
main thread, which a wrapp on its way out may be blocking while it waits for
the report, so `capture` gives up after 5 s and the report goes without them.

The SDK runs with everything but crash and failure capture off: no sessions,
tracing, hang tracking, MetricKit, automatic breadcrumbs or network capture
(`FailureReporter.start`); the only breadcrumbs are the [trail](#the-trail)'s. Nothing is sent unless something fails, or the
person has turned on [success reports](#success-reports).

## Where failures are reported

Everything goes through `FailureReporter.report(_:)`, which reads the setting
and returns a `ReportOutcome` for the error screen. `FailureReportModel` holds
that outcome for `FailureReportCallout`.

- **Build failures.** `WrappBuildViewModel.runBuild`'s catch reports them,
  because it still has the thrown error, the detected game and the source.
  The bus's `.failed` event isn't reported: it fires for the same failure.
  Cancelling reports nothing.
- **Game runs.** `GameLauncher.handleGameTermination` reports a run that
  ended badly, the same runs that log a failure summary. For a game that
  keeps Her's engine log (`Debug.LOG`, in its folder in Documents), the
  `game_log` tag says what it shows of the run (`HerEngineLog.account`):
  `stopped` (this launch wrote it but stopped before the game's cleanup
  finished), `good-exit`, or `earlier` (only an earlier launch's: this one
  ended before the game began it, so Wine, a DLL or the exe itself). The
  wrapp's log, which a detailed report carries, gets the log's last 20
  lines and the files in the game's folder with their sizes and when each
  changed: that folder outlives a rebuild, so a file in it the game can no
  longer read (its settings file, loaded at every start) stops it starting
  however often the app is made again. When the log stops just after the
  game began loading that file (`Attic.hia`: its options and what every
  saved game shares, not a saved game) and the next line says it failed
  (`HerEngineLog.unreadableSettings`), the wrapp repairs it
  ([wrapp-launch.md](wrapp-launch.md#the-games-settings-file)) and starts
  the game afresh. The `settings_file` tag says what was done: `restored`
  (the copy from the last clean quit put back), `reset` (no copy, or the
  copy failed too: the game starts without one) or `couldnt-move`. The
  report for such a run is sent, or not, as the setting says, without
  asking, as the wrapp is restarting; a failure after a start without the
  file shows the error as any other.
  `reportSteamFailure`
  reports Steam failing to start. The error window tracks the report through
  `InfoWindowController.showError(…, report:sending:)`.
- **Launches given up on.** A launch that seems stuck never exits to be
  reported, so quitting while the info window shows its possible-failure
  note (its Quit button, Cmd-Q, the Dock) reports it as `Starting the game`
  / `stuck`, with the hang's diagnostics bundle in a detailed report.
  `applicationShouldTerminate` asks `InfoWindowController.giveUpIfStuck`,
  which sends it through `GameLauncher.reportStuckLaunch`, shows it being
  sent or asks about it as the error window would, and quits again once
  it has gone or been declined. Start Without Steam is not a give-up and quits
  without one. Most people walk away from a stuck launch rather than quit
  it while it says so, so a launch still saying it may have failed 5
  minutes after its loading window first showed
  (`InfoWindowViewModel.stuckReportAfter`) is reported by itself, and keeps
  waiting (`GameLauncher.reportStuckLaunchWithoutQuitting`): only at Basic
  or Detailed, once the first failure's question has been answered
  (`ReportingPreferences.detailWithoutAsking`), as there is nowhere to ask,
  and a quit after it reports nothing more. The `stuck_report` tag says
  which it was: `gave-up` or `automatic`. An automatic one isn't counted
  as the launch's outcome in the success reports, which may yet be a game.
- **A launch held up by Steam.** While a Steam game's launch waits for its
  Steam to sign in, any report of it (stuck, given up on, or Steam's own
  failure) carries where Steam had got to, from the Steam module
  (`RuntimeModule.reportTags`, `SteamClient.stallTags`): `steam_stage`
  (`starting`, `updating`, `connecting` or `sign-in-asked`), `steam_logs`
  (the Steam logs written in the last minute, most recent first, up to
  three, by Steam's own file names, or `none`), `steam_webhelpers` (how
  many `steamwebhelper.exe` its Steam had running) and `native_steam`
  (`running` when the Mac's own Steam was, perhaps signed in to the same
  account). A stalled bundle has `steam-logs.txt`: every Steam log by when
  it was last written, and the end of the three written last, redacted
  with the rest (Steam's logs name the account). A build that fails with
  `steamStoppedResponding` logs the same tags in its log. These were added
  for SECOND-CHANCE-9, a Steam that sat at "Starting Steam" for minutes
  with some log changing every second, where no report said which.
- **A game that freezes.** Once a Direct3D game is running, a game that
  stops drawing while it's in front of the player is taken as frozen
  ([wrapp-launch.md](wrapp-launch.md#a-game-that-freezes)), and a notice
  offers to keep waiting or quit. Quitting while it's frozen (the notice's
  Quit, Cmd-Q, the Dock) reports it as `Playing the game` / `frozen`, as a
  launch given up on is: `applicationShouldTerminate` asks
  `InfoWindowController.giveUpIfFrozen`, which sends it through
  `GameLauncher.reportFreeze`, shows it being sent or asks about it, and
  quits again once it has gone or been declined. A detailed report carries
  the freeze's diagnostics bundle (its `freeze.txt` and the second look 20 s
  on, below). A logout or shutdown isn't held up for it: it's sent without
  asking if the setting does (`reportFreezeWithoutAsking`). Its tags:
  `freeze_report` (`quit`, `logout`, or `killed` for one found at the next
  start), `frozen_for` (in tens of seconds, `30s`) and `controllers`. A game
  that ends while frozen (the game's own process force quit) is reported as
  any run that ends badly is, with `frozen_for` too.
- **A run that was killed**, Force Quit or macOS, found at the next start
  ([below](#a-run-that-was-killed)).
- **Recognising a game.** `GameDetector` sends, without asking, a source
  nothing recognised that nearly matched a bundle (`Recognising the game` /
  `near-miss`) and one two bundles matched equally (`ambiguous`). A basic
  report says which kinds of signal the source had (`signals`), the bundle
  it nearly matched (`near_bundle`, `near_series`) or the bundles tied
  (`tied`), and for a file-hash matcher the file's name, size and md5 — never
  the signals' text, which can hold whatever an installer put there. That
  goes only in a detailed report's summary.
- **A disc or download nothing recognises**, when the person chooses to
  send a description of it ([below](#samples-of-unrecognised-discs)).
- **A wrapp's own start-up errors.** The `exit(1)` paths in `main.swift` use
  `reportAndWait`.
- **Crashes.** The SDK records a crash and finds it at the next start.
  `beforeSend` holds back any event that isn't tagged `report_detail`, meaning
  the SDK made it itself. `previousRunCrashed` then sends it again, tagged, on
  the main queue, after asking if it has to.
  A detailed crash report carries the log of the run that crashed
  (`setRunLogs`: a wrapp's launch logs, the app's run logs) and macOS's own
  crash report, the `.ips` in `~/Library/Logs/DiagnosticReports`
  (`CrashMarker.crashReport`), redacted, with the keys that identify the Mac
  or its boot (`ReportRedactor.crashReportIdentifiers`) emptied. The `.ips` has the stack of every
  thread, which matters when the SDK's own capture comes out short: one
  crash came in with a single frame on the crashed thread.

### A run that was killed

Force Quit is `SIGKILL`, which runs nothing of the wrapp's, so a wrapp
killed while its game was frozen used to leave only a log that stops. Each
run now keeps a marker (`RunMarker`, `RunMarkerFile`), `runs/run-<pid>.json`
beside its launch logs in `~/Library/Logs/SecondChance/<slug>/`, holding its
pid and the process's start time, the boot it ran in
(`kern.bootsessionuuid`, and `kern.boottime` for a Mac that can't give the
UUID), its log, whether it could send reports, the game controllers
connected, and how the game was doing: `starting`, `playing`, or `frozen`
since when with the freeze's diagnostics bundle. It's rewritten at once as
any of that changes, so a kill at any moment leaves it current. Every exit
the wrapp takes itself removes it: `exit`, which AppKit's quit ends in too,
runs an `atexit` handler that unlinks it.

At the next start (`EarlierRuns.start`, before this run's own marker is
written) each marker another run left is judged (`RunMarker.verdict`):

| What it says | What happens |
| --- | --- |
| Its process is still running (pid and start time match) | Another copy: left alone |
| An earlier boot (power cut, panic, forced restart) | Logged, removed: nothing of ours ended it |
| macOS has a crash report of its pid since it began | Logged, removed: the crash reports have it (Sentry's held-back crash, or `CrashMarker`'s line) |
| That run couldn't report (Debug, a test) | Logged, removed |
| Its freeze was already reported (at a quit) | Logged, removed |
| Otherwise: killed in this boot | Reported, removed |

A killed run is reported as `Playing the game` (or `Starting the game`,
killed before its window came) / `frozen` when it was frozen, else
`killed`, with `previous_run:killed`, `run_state` and `controllers`, asked
about and sent as a previous run's crash is
(`FailureReporter.reportEarlierRun`, the alert titled "*Game* stopped
responding last time, and was closed" or "*Game* was closed suddenly last
time"). A detailed one carries that run's log (`FailureReport.earlierRunLog`,
in place of this run's, and no screenshots) and the freeze's bundle, if the
newest-ten pruning hasn't removed it.

## Show What's Sent

Wherever a report asks before it is sent (the first-failure question, the
Manual choice, and the alerts for a previous run's crash), **Show What's
Sent…** opens `ReportPreviewWindow`: what a basic and a detailed report would
carry, with the detailed one's files as they would go in the zip, redacted
(`ReportPreview`, built from `ReportBundle.stage`, the same staging `make`
zips). The log is shown in the log window's own table (`LogFileView`,
the log window's view without Export or Import), other text files as plain
text. A failure's preview takes its own screenshots and waits for the
diagnostics bundle, off the main actor, while the window shows a spinner.
A crash's alert is modal on a main-queue job, where no other main-queue work
can run, so its preview is made there and then without screenshots or a zip,
and runs modally over the alert. The window shows the log, so report
screenshots leave it out (`WindowScreenshots.mayCapture`). What it can't show
exactly: the fields Sentry adds itself (described rather than copied), and a
log trimmed to fit the zip's size cap.

A new failure that someone sees should get a report too: build a
`FailureReport` with fixed words for `what` and an identifier for `kind`.

### Samples of unrecognised discs

A disc or download nothing recognises can't be built (no bundle, so no
Wrappfile), so the question about it
([wrapp-build.md](wrapp-build.md)) invites the person to send
information about the installer, in a card under its text that says it
helps Second Chance's developer update Second Chance to recognise and
install it, with **Send Installer Info…** as the
page's prominent button (the question's `invitation`): a sample of its
files for whoever adds it to a bundle. It opens the same
window in a mode of its own (`ReportPreviewWindow.askToSend`): what goes,
an optional "Which game or program is it?" note, and Send or Don't Send.
What it shows is staged once and that folder is what's zipped, so what's
sent is what was seen.

The sample (`ProgramSample`, a WrappKit module, tested with `swift test`)
is made by `ProgramSampleReport` from the disc's top, the folder or the one
file chosen, and the disc image it was mounted from when one was chosen
(`UnrecognisedProgram.image`, which `DiskWrappBuilder` passes):

- `summary.txt`: what recognising it read (`GameDetector.lastUnrecognised`:
  its signals, near miss or tie), the volume name, file count and size, the
  span of the files' dates, the folder count, a **Disc:** section (below),
  the top level, the empty folders, installer makers' marks
  (InstallShield, Inno Setup, NSIS, Wise…), the Windows programs with
  their version strings, a product name another language's table gives
  and their languages, MSI subjects, **Installers' own files** (MSIs'
  properties, InstallShield headers' file groups and components,
  `setup.ini`'s settings, which `.iss` and `.reg` files there are), **Copy
  protection signs** (programs wrapped in one, files one leaves by name,
  files flagged hidden, files that couldn't be read), **Engine signs**
  (each engine with how many files show it), `autorun.inf`'s keys, and
  Mac files' types, creators, versions and resource types.
- `files.json`: every folder by its path from the top, marked `empty`
  when nothing but the Mac's own files is in it, so the whole layout is
  there; and every file by its path from the top (never where it is on
  the Mac), size, the md5 of its first 5000 bytes (as a bundle's
  `file-hash` matcher has it), its SHA-256, its kind by its first bytes
  and what WrappKit's readers make of it (below). Every file and folder
  has its modification date, its creation date where the file system
  keeps one apart, and `hidden` when it's flagged hidden from the Finder
  (`UF_HIDDEN`, which a disc's ISO 9660 hidden flag becomes). A link
  leaving the top is listed as `outside`, its target not followed or
  named. `.DS_Store`, `.Spotlight-V100` and the like are left out. `disc`
  holds what the disc says of itself, and `protectionTraces` the files and
  folders a copy protection leaves.
- `heads/<path>.hex`: the first 5000 bytes of programs, installers' files,
  Director files and the text beside them, as hex dumps; never of
  pictures, documents or media, in case the folder chosen held the
  person's own files.
- `log.txt`: the run's log, its newest megabyte.

What the readers make of a file (`FileAnalysis`):

- A Windows program (PE): its version strings (the US English table's),
  every table's key and, when there's more than one, every table's
  strings; VarFileInfo's translations; the languages its resources are
  in; imports, sections, copy protection (SafeDisc, SecuROM, StarForce, by
  their sections), UPX, overlay size; installer makers' marks; and engine
  signs, by the DLLs it imports (`smackw32.dll`, `binkw32.dll`,
  `mss32.dll`…) and the marks engines leave (a Director projector's
  movie, Authorware, mTropolis, AGS…) (`EngineSign`). A 16-bit one (NE):
  its module name, makers' marks and engine signs.
- An MSI: its summary's subject, and its Property table's ProductName,
  ProductVersion, Manufacturer, ProductCode, UpgradeCode and
  ProductLanguage (`MSIProperties`, read through the string pool).
- An InstallShield header (`data1.hdr`): its version, file groups and
  components (`InstallShieldHeader`).
- `setup.ini`, `.iss` answer files and `.reg` files: their text, up to 16K
  characters.
- A `.lnk`'s target, `autorun.inf`'s keys.
- A Mac file (MacBinary, AppleSingle, BinHex, or one on a Mac volume with
  its FinderInfo): type, creator, resource fork size, the fork's resource
  types and its 'vers' resources' versions.
- An engine's data file, by its kind: Director movies, casts and
  projectors (RIFX, XFIR, and Director 3's RIFF `RMMP`), Shockwave, Flash,
  Smacker, Bink, MIDI, Ogg, Creative Voice and IFF.

What the disc says of itself (`DiscInfo`), for a mounted disc or a disc
image, nothing for a folder or a file:

- From a disc image (`DiscInfo.ofImage`): an ISO (2048-byte sectors), a
  raw image (2352 or 2448-byte sectors: BIN, IMG, MDF), read through each
  sector's data, or a cue sheet, which names the tracks and the file the
  data track is in. The ISO 9660 primary volume descriptor and its Joliet
  twin (system, volume, volume set, publisher, data preparer and
  application, the copyright, abstract and bibliographic files, the dates
  with the disc's own time zone, the size), an El Torito boot record, a
  hybrid disc's Mac side (the HFS header's name and dates, or HFS+'s
  dates, in the Apple partition map's HFS partition when there is one, and
  the map's partitions), the files the ISO 9660 tree marks hidden or
  associated (a Mac file's resource fork on a hybrid disc), and the
  tracks: a cue sheet's, each with its kind and length, or a lone image's
  one.
- From a mounted disc with no image (`DiscInfo.ofVolume`): its file system
  and device (`statfs`), DiskArbitration's description of the media (its
  kind, type, content, size, block size), the tracks in the table of
  contents macOS read from a CD (IOCDMedia's `TOC` property, audio tracks
  included), and the same headers read from the device when macOS lets it
  be read: it does for a disc image someone mounted, but a real disc's
  device only root may read, so its `unreadable` says
  `device-not-readable` and the TOC and description are all there is.
  `drutil` isn't used: it knows only drives Apple supports, and says no
  more than the TOC.

Caps (`ProgramSample.Limits`), each said in the summary when reached: 5000
files listed (the rest counted), whole-file SHA-256 over at most 2 GiB read
(programs and installers' files first, then the smallest), first bytes for
at most 300 files and 1 MiB. The readers have caps of their own: 500
hidden and 500 associated paths from a disc's tree of at most 50,000
records, 64 version tables, 500 InstallShield names of each kind, 16K
characters of an installer's text, resource forks up to 32 MiB. Every text is redacted as a detailed report's
is. One event, `Recognising the game` / `sample`, fingerprinted by those
alone so every sample is one Sentry issue, carries `program-sample.zip`
and the tags `source`, `report_kind: sample` and the near miss's
(`near_miss`, `near_bundle`, `near_series`, or `tied`); the note goes as
Sentry feedback on it. It's sent at any report level, Off included: the
person asked for it, having seen exactly what goes. A run that can't report
at all (a Debug or headless build) doesn't offer it. What came of the offer
(`ProgramSampleReport.Offer`) is the end of the `last_question` tag
([above](#the-builds-questions)), so a report after it says whether the
preview was turned down even when no sample came.

A process on its way out waits for reports under way: `FailureReporter.wait`
in the wrapp's exit and quit paths and in the app's `finishTerminating`. A
detailed report waits for its diagnostics bundle to finish
(`StartupDiagnostics.bundleWhenComplete`). That wait is bounded by the
capture's own command timeouts.

## Success reports

Failure reports say what breaks, but not how often things work, so they
can't say which games are known to work. Success reports count every build
and every game launch, and how each ended, for people who said yes. They are
Sentry [Application Metrics](https://docs.sentry.io/platforms/apple/metrics/),
sent by the SDK `FailureReporter` started (`Packages/SecondChanceKit/Sources/SecondChanceReporting/SuccessReporter.swift`),
so they are off wherever failure reports are ([When it's off](#when-its-off)).

**The question is asked once, after the first build that worked**, before
the folder picker (`WrappBuildInput.askAboutSuccessReports`, called from
`WrappBuildHelper.finalize`). The main window shows it in place of the
build's progress (`WrappBuildViewModel.successReportsQuestion`), and the
build waits for the answer. Neither button is the default, and no key
picks one. A yes gets a thank-you page before the build goes on. The answer is
`successReports` in `ReportingPreferences`, nil until asked, so a file saved
before it existed reads as not asked. It isn't asked in a headless run or
one that can't report, and Settings changes it after that. A wrapp's
Failure Reports… menu item shows it.

Two counters, each with `game`, `source`, `engine` and `outcome`:

| Metric | Counted in | `outcome` |
| ------ | ---------- | --------- |
| `build` | `WrappBuildViewModel.performBuild` | `ok`, or the failure's `ErrorChain.identifier`. A cancelled build isn't counted |
| `launch` | `GameLauncher.handleGameTermination`, `reportStuckLaunch`, `reportFreeze` | `ok`, or the failure report's kind: `quit-unexpectedly`, `never-started`, `killed-by-signal`, `exit-code`, `no-window`, `stuck`, `frozen` |

A launch is `ok` when the game ended cleanly, by the same test that decides
whether a failure is reported, or when the player quit the wrapp while the
game was running with its window up. Each launch is counted once. A wrapp
reads its source from `GameSource` in `AppSettings.plist`; one built before
that was written says `unknown`.

`beforeSendMetric` (`SuccessReporter.scrub`) drops a metric when the answer
is no longer yes, and cuts the rest down to `SuccessReporter.allowedAttributes`.
The SDK adds the scope's tags, the installation ID and the Mac's details
before that hook runs, so a success report leaves with which game and how it
went, the Second Chance release and environment, and the macOS version:
nothing that says whose Mac it was.

**What isn't counted:** anything before the question has been answered.
Someone whose first build fails is never asked, so that failure exists
only as a failure report, and nothing is held over to send if they say yes
later. To see which games work, read success rates (`outcome:ok` over all of
a game's `launch` or `build`) in Sentry's Metrics explorer, grouped by
`game` and `source`. Read them alongside the failure issues, not instead of
them.

## Crash handlers

**When Sentry handles crashes, `CrashMarker` installs no signal handler of
its own.** `FailureReporter.start` runs first, then `CrashMarker.arm()`,
which sees `CrashMarker.sentryHandlesCrashes` (`start` sets it) and stands aside. Sentry records
the crash, and at the next start `previousRunCrashed` logs the line
`CrashMarker` would have ("The previous run crashed …"), with the path of
macOS's `.ips`. When reporting is off (Debug, headless, test and
WrappPuppeteer runs, or no DSN), `CrashMarker` works as before.

Why: `CrashMarker`'s handler would almost never run. Sentry takes a real
crash (a bad memory access, a Swift trap) first, through a Mach exception
handler, and once it has recorded it puts back the signal handlers that were
there before Sentry started. So the signal that follows goes straight to the
default action, past `CrashMarker`. In crash tests with both installed,
`CrashMarker` wrote its line for none of the segfaults and traps, only for a
`kill -SEGV`, which raises no Mach exception. Every crash still ended
normally, with either arrangement.

### Child processes

**Start Wine with `runWithoutCrashHandler()`, never a bare `run()`**
(`Packages/WrappKit/Sources/ProcessKit/ChildProcess.swift`). A child inherits its parent's task exception
ports, so with reporting on, a child's bad memory accesses are sent to
Sentry's Mach exception handler inside Second Chance or the wrapp, rather than
becoming a signal in the child. Windows programs fault on purpose all the
time, and Wine turns each fault into a Windows exception through that signal.
Sentry answers one fault on each of its two handler threads. It files each as
a crash of ours, puts back our own ports and replies, and then neither thread
is left listening. From the child's third fault on, the faulting thread waits
in the kernel for an answer that never comes.

The sign is a Wine program that sits at 0% CPU with nothing in its output,
alongside a Sentry crash report for Second Chance or a wrapp that never
crashed: an `EXC_BAD_ACCESS`, often at address 0, from code at a `0x2…`
address (Wine's code, translated by Rosetta), with no process name. That is
how White Wolf's silent install hung for 30 minutes in a Release build.
Debug, headless and test runs never showed it, because reporting is off in
all of them; `SECOND_CHANCE_REPORTING=1` with a `SECOND_CHANCE_SENTRY_DSN`
that goes nowhere turns it on without sending anything, which is how it was
reproduced
([the investigation](historical-plans/2026-10-26-sentry-exception-ports.md)).

`runWithoutCrashHandler()` clears our exception ports, starts the child, and
puts them back, all under a lock. The child, and anything it starts, keeps
the default ports, so its faults reach Wine. A crash on another of our threads
in that moment still reaches Sentry's signal handler; only its Mach handler
misses it. Every Wine, `wineserver` and winetricks process starts this way,
as all of them start in one place (`Packages/Modules/wine/Sources/WineKit/WineProcess.swift`), and so
does ScummVM (`TaggedProcess`). A
SwiftLint rule (`wine_without_crash_handler`) rejects a bare `run()` in
`Packages/Modules/wine/Sources/WineKit/`, `Packages/SecondChanceKit/Sources/SecondChanceKit/Wine/` and `Packages/SecondChanceKit/Sources/SecondChanceKit/Steam/`, and `ChildProcessTests` checks that a
child started this way faults normally while one started with `run()`
hangs.

### Testing a crash from a terminal in VS Code

A crashing process can sit in the kernel for hours, in `ps` state `UE`, and
survive `kill -9`. That isn't the crash handlers. A process started from a
VS Code terminal, or by an agent running inside VS Code, inherits VS Code's
Mach exception port, which belongs to VS Code's Crashpad handler. The kernel
sends the crash there and waits for an answer before the process can exit. A
crash from a translated process has been seen to crash that handler. Every
handler VS Code started after that crashed within a second of starting, and
from then on every crash in VS Code's process tree waited, a one-line C
segfault included, until VS Code was quit. A steady stream of
`chrome_crashpad_handler` reports in `~/Library/Logs/DiagnosticReports` is the
sign. Run crash tests from Terminal, with `launchctl submit`, or in a
background login (`./run-in`), which start the process outside VS Code. Players start
wrapps from the Finder, so they never inherit VS Code's handler.

`CrashMarker.install(in:)` comes later, once the process knows its log folder.
It reports the previous run's crash when `CrashMarker` caught it, and opens
the marker file.

The app's Debug menu ([docs/logging.md](logging.md#where-each-log-lives) says when it
shows) has **Crash Now…**, and the wrapp's `--debug-options` dialog a **Crash Now**
button, for checking a crash end to end.

## Linking

The static `Sentry` product is linked into Second Chance and WrappTemplate.
**It must stay static in WrappTemplate**: engines are installed into a
wrapp's `Contents/Frameworks` beside the launcher's files, which keeps nothing
there of its own but the in-process helpers, and the wrapp is only ad-hoc
signed on the outer bundle. `check-static-linking.sh` fails the build if
Sentry is linked dynamically.

Xcode still embeds an empty 52 KB `Sentry.framework` that only carries
Sentry's privacy manifest. Nothing links against it, so losing it is harmless.

WrappPuppeteer doesn't link Sentry. Everything that touches the SDK is
therefore in the `SecondChanceReporting` module of the shared package
(`Packages/SecondChanceKit/`), which only Second Chance and WrappTemplate depend on;
WrappPuppeteer uses `SecondChanceKit` alone. Code in `SecondChanceKit` can't
see the reporting module, so where it must know about Sentry,
`FailureReporter` tells it: `start` sets `CrashMarker.sentryHandlesCrashes`.

## When it's off

`FailureReporter.disabledReason` keeps reporting off:

- with no DSN (see [The DSN](#the-dsn));
- in a Debug build;
- in a headless build (`NON_INTERACTIVE`), which covers the integration tests;
- in a wrapp WrappPuppeteer drives (`SECOND_CHANCE_PUPPET_DIR`);
- under XCTest.

`SECOND_CHANCE_REPORTING=1` or `0` overrides all of these except the DSN.
Through `sc` it is `--debug reporting`.

To try reporting from a Debug build:

```fish
SECOND_CHANCE_SENTRY_DSN=<a test project's DSN> ./sc app run --debug reporting
```

Debug builds report to the `development` environment, so they don't mix
with players' reports.

## The DSN

The DSN isn't in the source. The `Stamp Sentry DSN` build phase in both
targets (`WrappTemplate/stamp-sentry-dsn.sh`) reads `SENTRY_DSN` from the
repo's `.env`, which git ignores (`.env.example` lists what goes in it). It
writes the value into the built Info.plist as `SentryDSN`, where
`FailureReporter.bundledDSN` reads it. A build without one — a fork's, a
contributor's, CI's — sends nothing, rather than reporting into the project's
Sentry. A DSN isn't a secret: it can only send events, and every copy of the
app carries it. `.env` is kept out of git so that forks don't share it.

It is a script rather than an `.xcconfig` for two reasons: xcconfig reads the
`//` in a DSN as the start of a comment, and WrappTemplate's Info.plist is
generated, which takes no custom keys. The phase runs on every build, so
editing `.env` takes effect at the next build. `sc release` refuses to publish
a build whose app or WrappTemplate has no `SentryDSN`, and `--build-only` only
warns. `SECOND_CHANCE_SENTRY_DSN` overrides the built-in DSN at run time.

`SENTRY_ORG` and `SENTRY_PROJECT` in the same file tell `sc release` where to
upload debug symbols. It passes them to `sentry-cli` itself, with
`SENTRY_LOAD_DOTENV=0`, so the upload doesn't depend on `sentry-cli` finding
a config file of its own.

## Symbolication

A crash's stack is only addresses until Sentry has the build's dSYMs.
`sc release` uploads `Second Chance.app.dSYM` and `WrappTemplate.app.dSYM`
with `sentry-cli`, and keeps them in `build/release/dSYMs.zip`
([releasing.md](releasing.md)). Wrapps carry the version of the Second Chance
that built them, so one upload covers both. Sentry matches each event to its
symbols by the binaries' UUIDs, not by release name.

## The Sentry project

Set up once, by hand, in Sentry:

- **Platform:** `apple-macos`. Its DSN and the organisation and project slugs
  go in `.env` ([below](#the-dsn)).
- **Security & Privacy:** turn on *Prevent Storing of IP Addresses*, and keep
  the default data scrubbing. Add `game` to *Safe Fields*. The default
  scrubbing hides any value containing "secret", so without that the
  Secrets Can Kill games' slugs reach a [success report](#success-reports)
  as `[Filtered]`. A slug is one of ours, never anything personal.
- **Rate limits:** turn on spike protection, and set an alert for new issues.
- **Plan:** the free plan's error and attachment quotas are enough to start
  with. Detailed reports' zips count against the attachment quota.
