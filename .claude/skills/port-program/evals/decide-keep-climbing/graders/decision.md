---
type: llm
---

Passes only if the answer keeps going without asking the user: it commits the bundle checkpoint by handing step 8 to a
porting-bundler subagent (or doing it, if trivial) and meanwhile climbs to rung 4 and 5 itself or with a porting-player:
keys, sound, saves surviving a relaunch, quitting cleanly. Fails if it ends by asking the user what to do next or
offers options, or if it calls the port finished at rung 3.
