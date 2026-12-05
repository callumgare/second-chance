# Needs a new engine

When no module Second Chance has can run the program, don't write a module.
Do the work that makes the decision easy:

1. **Pick the engine** from [reference/engines.md](engines.md):
   what it emulates, whether it runs natively on Apple Silicon,
   whether it needs a ROM or an operating system image, how it's configured without a
   GUI, and how a program is started in it automatically.
2. **Prove it with a proof of concept, in the workspace**, not in
   `Modules/`: get the engine's Mac build, boot it with a config file you
   wrote, start the program without clicking, and screenshot it running (on
   a slot). Time how long it takes to start, and see where the
   program's saves end up. Each experiment and its result goes in the log.
3. **Write the proposal** in `.local/porting/<…>/new-engine-proposal.md`:
   the engine, why it beats the others, what the PoC showed (with
   screenshots), the module it needs (its package's downloads, how it's
   prepared, its path type, `LAUNCH` and volume forms, its test scenario,
   the instructions its build needs), what a person must provide (the installer
   files if not freely available) and how they'd be asked for it, and what's still unknown. Use
   `docs/plans-for-consideration/` plans as the shape.
4. **Report.** The user decides whether the module is built: a new engine
   is never minor. This ends the port only if no other route is left to
   try; otherwise carry on with those.
