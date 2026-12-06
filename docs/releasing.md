# Releasing

`./sc release` prepares a release; `./sc release --dry-run` shows what one
would contain without writing anything. The version comes from the
conventional commits since the last tag — see
[AGENTS.md](../AGENTS.md#releasing) for the commit-message rules that decide
it.

## Pre-releases

`./sc release --pre beta` makes a pre-release instead (any lowercase label
works: `rc`, `alpha`). Its version is the next release's with the label and a
number, which cog counts on from the last pre-release of that version:
`2.1.0-beta.1`, then `2.1.0-beta.2`, and a plain `./sc release` afterwards
makes `2.1.0`. A commit that warrants a bigger bump moves the next one on
(`2.1.0-beta.1`, then a `feat!`, gives `3.0.0-beta.1` after 2.x). `--version
2.1.0-rc.1` names one outright.

A pre-release goes through every step a release does, with these
differences:

- **Its notes cover the commits since the tag before it**, a pre-release's
  or a release's, while a release's cover everything since the last release,
  as its readers may never have had a pre-release. Both get a section in
  `CHANGELOG.md`, and pre-releases' sections stay when the release is made.
- **The README's pictures aren't retaken**, as the README shows the latest
  release.
- **The GitHub release is marked as a pre-release.** GitHub never makes one
  the latest release, and installed copies' update feed is the latest
  release's appcast ([updates.md](updates.md#the-feed)), so they aren't
  offered it; people trying it download it from its release page. A copy
  running a pre-release is offered the next release once it's out, since
  its build number, the commit count, is higher.

## Lint first

Straight after its preflight checks, before it works out the version or has
Claude Code rewrite the notes, `sc release` runs the linters, as `sc lint`
does ([dev-cli.md](dev-cli.md#lint)). If they find anything it shows what, and
asks whether to release anyway, defaulting to no; a run that can't ask stops.
A dry run only reports what they found.

Then it checks that every engine's downloads are still where their modules
say (`sc engine check`, [modules.md](modules.md#engine-packages)): Second
Chance carries no engine, so a release whose engine can't be fetched builds
nothing for anyone who hasn't prepared it already. A source that fails stops
the release, naming it and saying what it answered: gone, a different size,
refused (a sign-in its `headers` should give), the server's trouble or no
answer, each with what to do about it.

Then, before the long part of the run, it asks whether to publish the release
as soon as it's built rather than stop for you to check the build first,
defaulting to no ([Publishing](#publishing)). The tests, build and symbol
upload take a while, so answering yes lets you leave it to finish. The notes
still stop for review before any of that starts.

## What it writes

It starts by emptying `build/release/` of whatever an earlier release left
there, so everything in it afterwards is this release's (`--dry-run` leaves it
alone, as it writes nothing). Just before the Release build it removes the
`Second Chance.app` an earlier release left in `DerivedData/Build/Products/Release/`:
that copy is signed with the Developer ID, and macOS's App Management
protection stops a terminal without that permission writing into it, so Xcode
building over it fails with "You don't have permission to save the file
“Bundles” in the folder “Resources”".

- **The version.** `MARKETING_VERSION` goes into the `SecondChance` and
  `WrappTemplate` targets only; `WrappPuppeteer` and `SecondChanceTests` are
  never shipped and stay at 1.0. `CURRENT_PROJECT_VERSION` is set to the commit
  count. The layer cache isn't keyed on either: its keys say what each layer
  was made from ([wrapp-build.md](wrapp-build.md#the-layer-cache)).
- **`CHANGELOG.md`.** Each release's section holds its release notes
  ([below](#release-notes)) and goes above the previous one. Don't edit it by
  hand: edit the notes when `sc release` pauses for them, or let it regenerate
  them. When a section for the version already exists
  — usually left by an earlier attempt — it asks whether to replace it, and
  keeps it when there's no terminal to ask.
- **`build/release/RELEASE_NOTES.md`** and **`build/release/SecondChance.zip`**,
  after running the unit tests and a Release build (`--notes-only` stops before
  those, `--skip-tests` skips the tests).
- **The README's pictures**, `docs/app-welcome-light.png` and `-dark.png`,
  retaken from the Release build, on this Mac's screen (`sc screenshot app
  --on-screen --state welcome`, [dev-cli.md](dev-cli.md#screenshots)), which
  puts the app's window up for a moment and gives 1× pictures on a 1×
  display. Each goes into the release commit only when
  it looks different from the committed one (`ImageComparison`: more than 8
  pixels changed noticeably, where one changed character is over a hundred
  and a capture of the same window changes none), so a picture that was only
  encoded again isn't committed. One that came out at a lower scale than the
  committed one (a 1× display) is never committed
  either: the release asks whether to try again, once a Retina display is
  connected, or to go on keeping the committed
  pictures, and with no terminal to ask it warns and goes on. A picture that
  can't be taken is warned about, and the release goes on. `--build-only` skips this.
- **A check that the build has a Sentry DSN.** It comes from `SENTRY_DSN` in
  `.env`. Without it the release would send no failure reports, so the
  release stops ([failure-reports.md](failure-reports.md#the-dsn)).
- **`build/release/dSYMs.zip`**, the Release build's debug symbols, which
  are also uploaded to Sentry with `sentry-cli`, so that crash reports from
  this version show function names
  ([failure-reports.md](failure-reports.md#symbolication)). `--build-only`
  skips this step. A failed upload stops the release before anything is
  committed or published, unless you try again
  ([below](#when-a-step-fails)), because a release whose crashes can't be
  read is worth fixing first. The upload needs:
  - `sentry-cli` (`brew install getsentry/tools/sentry-cli`; `sc setup`
    lists it);
  - `SENTRY_ORG` and `SENTRY_PROJECT` in `.env` (see `.env.example`);
  - a sign-in to Sentry: `sentry-cli login`, which keeps a token in
    `~/.sentryclirc`, or an auth token with the `project:releases` scope in
    the login keychain,
    `security add-generic-password -s sentry-auth-token -a "$USER" -w <token>`,
    which is used ahead of the other when both are there.

  All of this is checked before the tests and the build, not when the
  upload comes. With no sign-in, the release asks you to sign in and try
  again.
- **`build/release/appcast.xml`**, the feed installed copies check for updates.
  It is signed with the Sparkle key in the login keychain, and the release
  can't go on without that key, or with one that isn't the one the app
  trusts. The key is checked before the tests and the build too, once a
  build has fetched Sparkle's tools on this Mac.
  [updates.md](updates.md) covers the feed and the key.

## Release notes

[cocogitto](https://docs.cocogitto.io) generates the notes from the commit
messages since the last tag, with `.cog/release-notes.tera`. Those are written
for developers, so when Claude Code is installed (`claude` on the `PATH`),
`sc release` has it rewrite them for players. It runs `claude -p` with the
instructions in `.cog/release-notes-prompt.md`, the generated notes and the
full commit messages since the last tag. Where a message doesn't make a change
clear, the prompt has it look at the change itself. It may only read: `git
show`, `git log` and `git diff`, and the repo's files, with no MCP servers, and
`--permission-mode dontAsk` refuses anything else rather than asking. It answers in a fixed JSON
shape and `sc` lays out the Markdown (`ReleaseNotes` in `Tools/sc`):

- Changes a player would notice, in plain language under **New**,
  **Improved** and **Fixed**. The heading follows what the player saw
  before, not the commit type: a `feat` that makes something work that used
  to fail is a fix to them. Under each heading the biggest change for a
  player comes first.
- Everything else — `sc`, tests, docs, refactors, diagnostics — in a
  collapsed `<details>` section headed **Behind the scenes**. Since it costs
  the reader nothing until opened, these say what changed and why rather than
  only naming the change.

Nearly all of its time goes on thinking before it writes, not on looking
at commits, so it runs with `--model sonnet --effort low` unless
`--notes-model` or `--notes-effort` says otherwise (`default` for either
leaves it to Claude Code). Low took about 30 s on a 34-commit release where
Claude Code's defaults took nearly three minutes, and medium about 90 s, with
notes no better. Its output is
streamed (`--output-format stream-json`), so the step's spinner says what it
is doing — which commit it is reading, a file, writing the notes — and how
long it has taken, and the whole session is kept in
`DerivedData/sc-logs/<time>-release-notes.log`, which `sc release` names once
the step ends.

To change how the notes read, edit the prompt. Without Claude Code, with
`--plain-notes`, or when the rewrite fails, the generated notes are used as
they are; a release never stops for want of nicer notes. `--dry-run` runs the
rewrite too and prints the result.

Then `sc release` writes the notes into the version's section of
`CHANGELOG.md`, prints them and pauses so you can edit them there. That is the
committed copy, so it's the one to edit. When you continue, it reads the
section back, and what it says then goes into `build/release/RELEASE_NOTES.md`
(the GitHub release's notes) and the appcast. Answering no stops the release. Run with no terminal to ask, it
doesn't pause. The appcast gets the notes without their `<details>` sections,
since Sparkle's update window renders Markdown but not HTML.

## When a step fails

Some steps can fail for a reason you can put right while the release waits:
a key or sign-in missing from the keychain, the network, or Apple's or
Sentry's service. Stopping at one of those after the tests and the build
would mean doing them again, so the release shows why it failed and asks
whether to try that step again. It asks about:

- the Developer ID and notarytool checks before the build, and the Sentry
  sign-in and Sparkle key;
- signing with the Developer ID, notarizing, uploading the debug symbols and
  writing the appcast;
- the release commit and tag, and the push.

Answering no, or running with no terminal to ask, stops the release as
below. A failed test or build, a signature that doesn't verify or a build
with no Sentry DSN isn't asked about: those need a change and a new build.
Neither is `gh release create`, which can leave a draft behind that a second
try would trip over: it names what's left to run instead.

## When it stops

If it fails or is interrupted partway, it takes its own changes back out of
the project file, `CHANGELOG.md` and the release notes, so the tree is clean for
the next attempt. Only its own changes: anything else in those files — edited
before the run or while it was building — is kept. A file that changed after
the release wrote it is put back with a three-way merge (`git merge-file`), and
when the other change touched the same lines the file is left alone and named,
for you to sort out by hand.

`--build-only` builds what the next release would be without changing the
repo: it writes the version into the project file for the build, builds and
zips the app without running the tests (it implies `--skip-tests`) and skips the appcast, then takes
its version change back out of the project file, as above. It writes no changelog or notes and doesn't commit, tag or push,
so it works on a dirty tree, building whatever is uncommitted.

## Publishing

Once the build is packaged it commits the project file, `CHANGELOG.md` and any README picture that changed as
`chore(release): vX.Y.Z` and tags the commit `vX.Y.Z`, both locally — the
rollback above takes them back out if either fails. Unless you said at the
start to publish once built, it then asks whether to push the branch and tag to `origin` and create the GitHub release with `gh`,
with the zip and `appcast.xml` attached. Publishing the release is what offers
the update to installed copies, since their feed is the latest release's
appcast, so the release is created as a draft, and made public only once both
files are seen on it: a published release missing its appcast would break
every installed copy's update check. Before packaging, the app is signed with
the Developer ID and notarized ([below](#signing-and-notarization)).
Answering no, or running with no terminal to ask, prints those commands
instead. A failed push or `gh release create` leaves the commit and tag in
place and names what is left to run.

A tag for the new version that's already there stops the release when origin
has it too, as that version is out. When only this clone has it, usually left
by an attempt you took back without publishing, the release says which commit
it's on and asks whether to delete it and carry on; no, or no terminal to ask,
stops the release. `--dry-run` only says it would ask.

So that last step can't be the first to find out the account is wrong, the
preflight checks that the account `gh` is signed in as can write to the repo,
and stops before anything is written if not. For the same reason it fetches the
branch from `origin` and stops if the branch is behind it, which the push
would otherwise only refuse after the tests, the build and the symbols upload. GitHub answers a release created
without that access with a 404, which `gh` blames on a missing `workflow`
scope — the check names the account and its permission instead.

`gh` has one active account, not one per repo, so `sc release` runs it as the
account named after the repo's GitHub owner when `gh` is signed in to one
(`gh auth token --user <owner>`), and as the active account otherwise. A
`GH_TOKEN` already set wins over both.

## Signing and notarization

A release is **signed with a Developer ID and notarized by Apple**, so a
downloaded copy opens without being approved in System Settings → Privacy &
Security. That needs, on the Mac that releases:

- a **Developer ID Application** certificate in the login keychain, made in
  Xcode → Settings → Accounts → Manage Certificates by the Apple Developer
  Program's account holder;
- **notarytool's credentials** saved in the login keychain as a profile,
  with an App Store Connect API key or an app-specific password:
  `xcrun notarytool store-credentials notary --key <AuthKey.p8> --key-id <id>
  --issuer <issuer> --keychain ~/Library/Keychains/login.keychain-db`.
  `notary` is the name sc looks for; `NOTARY_KEYCHAIN_PROFILE` in `.env` names
  another. Save it with `--keychain`: without, notarytool keeps it in the
  data-protection keychain, which macOS closes while the screen is locked, and
  sc, which names the login keychain in every call, won't find it.

The Apple Development certificate the build is signed with first is there
too. For a release run where no dialog can be answered (a job started in
your GUI session by `launchctl bootstrap`, as wine-mac-builds' builds are),
each certificate's key must let `codesign` use it without asking. Otherwise
codesign fails with `errSecInternalComponent`. Add `codesign` to the key's
partition list once, keeping whatever `security dump-keychain -a` shows
there already; it asks for your login password:
`security set-key-partition-list -S <existing>,apple-tool:,apple:,codesign:
-s -l "<the key's label>" ~/Library/Keychains/login.keychain-db`.

The Developer ID and the profile are looked for before the tests and the build, and the profile is
tried against Apple then: the release stops there when either is missing or
can't be used. Both are in the login keychain, which only your own GUI
session can open ([dev-cli.md](dev-cli.md#signing)). So a release run
outside it (over SSH, from an agent's shell) while you're logged in at the
Mac runs what needs the keychain in that session, each as a launchd job in
your `gui/<uid>` domain (`LoginKeychain`, `GUISessionJob`), as any sc command
does once an identity is locked to its own session: the builds, which
sign with the Apple Development identity, signing with the Developer ID,
notarytool, Sparkle's tools and the Sentry token's lookup. Everything else,
and every question it asks, stays in your terminal. Those jobs can't answer a
dialog, so each key needs `codesign` in its partition list, as above. With
nobody logged in at the Mac, the release stops at the Developer ID as
before.

xcodebuild builds the app signed with the Apple Development identity (with
`--sign identity`, as for any build that must not be ad hoc), and leaves
code it only copies in as it came: Sparkle's package ships its helpers
(Autoupdate, Updater.app, its XPC services) signed ad hoc, and the
in-process helpers' dylib is signed ad hoc by its build script. Notarization
refuses any of that. So once it's built, sc signs the whole app again with
the Developer ID (`DistributionSigning`): every piece of code in it, innermost
first, as a bundle's signature seals what it holds, each with the hardened
runtime and a secure timestamp and keeping its identifier and entitlements
(less `get-task-allow`, which only a development signature may have). It then
checks every piece is signed so, and the app with `codesign --verify --deep
--strict`.

It then zips the app, sends the zip to Apple with `notarytool submit --wait`
(usually a few minutes), and on Apple's acceptance staples the ticket to the
app, so it opens without asking Apple first, and checks Gatekeeper takes it
as notarized (`spctl --assess`). If Apple refuses it, the release stops with
the issues from `notarytool log`. Only then is the zip people download made,
from the stapled app, and the update signed for Sparkle, so the signature
covers the zip as published.

`--build-only --skip-notarization` signs with the Developer ID but sends
nothing to Apple, for a quick build or one made offline. A release is always
notarized.

Wrapps aren't signed with the Developer ID or notarized, and needn't be:
Second Chance makes each one on the person's own Mac and signs it ad hoc
there, and takes the quarantine attribute off the template it copies, so
Gatekeeper doesn't check it. A wrapp copied to another Mac (AirDrop, a
download) is quarantined there and won't open without approval.
