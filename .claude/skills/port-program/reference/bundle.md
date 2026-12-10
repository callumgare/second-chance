# The program bundle

SKILL.md's step 8, which a `porting-bundler` usually does: from a Wrappfile
that reaches rung 3 or better to a committed, tested bundle in `Bundles/`.

1. Create `Bundles/<namespace>/<name>/` with the Wrappfile, and a
   `manifest.yaml` following `docs/program-bundles.md`: `id`, `title`,
   editions (each with its `source`, `build.target` and inputs), the
   volumes the program writes to, `installed` (what its installed folder
   has at its top, or `[]` when its build could take one as it takes a
   disc: `docs/program-bundles.md#installed-copies`), `tests`, and `notes`
   (`about`, and `checked`: what you checked and when), with
   `engine-family` and `graphics-api` filled in so later ports can find it
   (`docs/program-bundles.md#notes`). Copy the field
   shapes from the closest shipped bundle.
2. **Volumes**: find out where the program writes saves and settings (watch
   what changes in the prefix or its folder after playing and saving), and
   make each a volume (`docs/wrappfile.md#the-launch-volumes-and-icon`).
   A whole-folder Wine volume can only be under `C:/users/`
   (`RecordedLaunch.savesVolume`); files saved beside the exe go in a store
   through `LAUNCH --mount=type=store,…,files="<names>"` (LaserTank, Time
   Warp of Dr. Brain, Gizmos & Gadgets). A store file the build itself
   writes (a `RUN`, an extraction) must keep an old date, or it replaces
   the person's on every rebuild or update (troubleshooting.md).
   **`installed` signs** are checked against the built wrapp's game folder,
   where a store's files are links that may be gone at rest: sign on the
   program itself, not a saves file (Gizmos & Gadgets' `ssgwin.dat` sign
   failed with programNotRecognised, 2026-12).
3. **A download edition**: URLs in the order the docs give, the sha256 and
   size, `unpack`, `licence` and `licence-from`, and a Wayback `id_` copy,
   checked by its CDX digest rather than downloaded twice.
4. **A route that got part of the way** stays as a stage of its own, built
   by no edition, with a comment saying why it doesn't work ([SKILL.md's step
   6](../SKILL.md#6-when-it-doesnt-work), "Keep a stuck route's stage").
5. **A disc edition**: `detect` so the build recognises the disc (its
   volume name, a file only it has) and doesn't mistake another for it,
   and its top level as a `tests.layouts` entry, which `installed` signs
   are checked against.
6. **Its test**: the engine module's `starts-and-quits` scenario and a
   `running` needle (`tests/needles/*.yaml`) on text or a picture its
   title screen shows (`docs/testing.md#needles`).
7. `./sc bundle check Bundles/<namespace>/<name>`, `./sc generate`,
   `./sc test unit` (the bundle tests), then a real build and
   `./run-in --purpose "<slug> integration" -- test integration <slug>
   --source <source>` in a slot.
8. Commit, as `.local/AGENTS.md` allows: `feat(bundles): <program> runs`,
   with the bundle, the generated table and any reference changes in
   separate commits where they're separate changes. Commit in the
   worktree, land it on main with a fast-forward, then `./sc worktree
   remove` it (SKILL.md's ground rules). A `porting-bundler` gets a worktree of its
   own, or the lead's when the lead has stopped changing it.
