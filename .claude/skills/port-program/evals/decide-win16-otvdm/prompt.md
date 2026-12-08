---
tags: [decision, routes, win16]
runs: 2
max_turns: 14
allowed_tools: [Skill, Read, Glob, Grep]
---

Porting Hot Shots Jungle Pinball (Disney, 1996) from a hybrid disc. identify.py says:
- Windows side: SETUP.EXE is a 16-bit InstallShield 3 setup; the only program, PINBALL/T&PPINPC.EXE, is
  "16-bit Windows (NE)"; note: "every program here is 16-bit Windows: Wine's route is otvdm (engines.md#win16-under-otvdm)".
- Mac side: "Jungle Pinball 68K Hi" and "68K Lo" (68k), "Jungle Pinball PPC Hi" and "PPC Lo" (PowerPC), and an
  installer (68k). README: Mac needs a 68040 or Power Macintosh, System 7.1, 8 MB RAM, 256 colours.
What's your route?

Use the port-program skill (load it, and read whatever of its files you need). You can't run commands in this session: answer with what you'd do next, in order, and why, in at most 250 words.
