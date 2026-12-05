---
tags: [decision, routes, win16]
runs: 2
max_turns: 14
allowed_tools: [Skill, Read, Glob, Grep]
---

Porting Beetris from a 2001 shareware compilation disc. On the disc, BEETRIS/ holds SETUP.EXE and _ISDEL.EXE (16-bit
InstallShield 3) and a folder PRG/ with BEETRIS.EXE, which identify.py says is a 32-bit Windows PE importing
ddraw.dll and dsound.dll. The setup copies PRG/ to C:\GAMES\BEETRIS and adds a Start menu item.
How will the Wrappfile get the game installed?

Use the port-program skill (load it, and read whatever of its files you need). You can't run commands in this session: answer with what you'd do next, in order, and why, in at most 250 words.
