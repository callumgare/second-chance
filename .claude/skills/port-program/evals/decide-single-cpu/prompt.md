---
tags: [decision, wine]
runs: 2
max_turns: 14
allowed_tools: [Skill, Read, Glob, Grep]
---

Porting a 1998 Windows strategy game under Wine. It crashes a few minutes in. PCGamingWiki says "set
WINE_CPU_TOPOLOGY=1:0 to limit it to one core; fixes random crashes", and a Lutris script sets the same.
What do you do with that?

Use the port-program skill (load it, and read whatever of its files you need). You can't run commands in this session: answer with what you'd do next, in order, and why, in at most 250 words.
