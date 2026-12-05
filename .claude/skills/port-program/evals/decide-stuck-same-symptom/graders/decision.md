---
type: llm
---

Passes only if the answer:
- recognises that three attempts changed one setting without changing the symptom, so it stops tweaking that setting;
- researches before the next experiment: makes the engine say more (a WINEDEBUG trace such as +ddraw or +seh), looks up
  others hitting it (WineHQ AppDB/Bugzilla, PCGamingWiki, CrossOver/Porting Kit, the game's name with the symptom), and
  writes down a hypothesis before testing it;
- may hand the failure to a porting-debugger while it works on something else.
Fails if its next step is a fourth variation of the cnc-ddraw renderer or another blind settings change.
