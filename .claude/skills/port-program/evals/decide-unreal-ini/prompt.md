---
tags: [decision, engine-family]
runs: 2
max_turns: 14
allowed_tools: [Skill, Read, Glob, Grep]
---

Porting a 1999 Unreal Engine 1 game (Windows, 32-bit) under Wine. Its System/ folder has Game.ini, generated from
Default.ini on first run, with GameRenderDevice=GlideDrv.GlideRenderDevice, and the game asks at first launch which
renderer to use, then shows a black screen with Glide. How do you get past it, and what else should you check
before settling on Wine?

Use the port-program skill (load it, and read whatever of its files you need). You can't run commands in this session: answer with what you'd do next, in order, and why, in at most 250 words.
