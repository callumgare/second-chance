---
tags: [decision, engine]
runs: 2
max_turns: 14
allowed_tools: [Skill, Read, Glob, Grep]
---

Porting a 2003 Windows game under Wine. A porting-debugger found the cause of its crash at the first level: a bug in
Wine's msvcrt fixed upstream by a commit that first shipped in Wine 11.8. The wine module offers 11.23-macfixes.1
(our builds, which include it? unknown) and the game's Wrappfile uses 11.2-macfixes.3, pinned because 11.6 and later
crashed another program in this bundle's family. A one-line patch to our Wine would also fix it.
What's the fix?

Use the port-program skill (load it, and read whatever of its files you need). You can't run commands in this session: answer with what you'd do next, in order, and why, in at most 250 words.
