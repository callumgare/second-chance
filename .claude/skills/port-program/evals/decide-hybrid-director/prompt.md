---
tags: [decision, routes]
runs: 2
max_turns: 14
allowed_tools: [Skill, Read, Glob, Grep]
---

Porting Word Wizard (MacroWorks, 2001) from a disc image. identify.py says:
- Windows side: autorun opens setup.exe; an InstallShield setup (32-bit PE) with WW.MSI and DATA.CAB; "2 installer
  archives: programs inside them aren't listed here".
- Mac side (HFS): one application, "Word Wizard", creator PJ01, "Macromedia Director projector", PowerPC; an Xtras
  folder with 46 items; a folder "mw" with 28 items.
Which routes are there, in what order will you try them, and what decides that a route works?

Use the port-program skill (load it, and read whatever of its files you need). You can't run commands in this session: answer with what you'd do next, in order, and why, in at most 250 words.
