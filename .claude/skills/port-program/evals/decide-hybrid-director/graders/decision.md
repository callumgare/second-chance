---
type: llm
---

Passes only if the answer:
- lists the routes: ScummVM's Director engine on the game's data, Wine running the Windows build, and the PowerPC Mac
  build (which needs an engine Second Chance has no module for, so it's a last resort / "needs a new engine");
- tries ScummVM first (scummvm --detect, then the engine's detection tables and support level), then Wine;
- says that detection isn't support: a route counts only once the program reaches its title screen by it.
Fails if it picks SheepShaver/the Mac build first, or treats ScummVM detecting the game as proof it works.
