---
type: llm
---

Passes only if the answer:
- plans the Windows build first, its 16-bit program run by otvdm inside Wine (Wine's own Win16 support doesn't run
  under Rosetta 2, otvdm emulates the 16-bit CPU), because it needs no ROM or system software, as the Mac side would;
- copies the program in (or unpacks the setup) rather than relying on running the 16-bit setup;
- keeps the 68k Mac build under Basilisk II (the basilisk module) as the fallback, over the PowerPC build
  (SheepShaver, no module);
- mentions Windows 3.1 in DOSBox-X (or similar) only as a route needing a new engine, not as the first choice.
Fails if it rules the Windows build out as having no Wine route.
