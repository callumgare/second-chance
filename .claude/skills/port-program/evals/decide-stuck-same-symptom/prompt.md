---
tags: [decision, stuck]
runs: 2
max_turns: 14
allowed_tools: [Skill, Read, Glob, Grep]
---

Porting a 1998 DirectDraw game under Wine. The porting log's attempts so far:
1. DO wine.cnc-ddraw, --wine.graphics=direct-draw: the window opens and stays black; the game's music plays. Log:
   no err: lines beyond the routine ones.
2. cnc-ddraw's renderer=opengl instead of auto: black window, music plays, same log.
3. cnc-ddraw's renderer=gdi: black window, music plays, same log.
What next?

Use the port-program skill (load it, and read whatever of its files you need). You can't run commands in this session: answer with what you'd do next, in order, and why, in at most 250 words.
