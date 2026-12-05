---
type: llm
---

Passes only if the answer follows the skill's order of fixes: first a newer engine version that has the fix (check
whether 11.23-macfixes.1 includes the upstream commit, then try the game on it, mindful of why it was pinned), then a
winetricks verb or setting if one does the job, and only then a patch of our own; and it says the Wrappfile needs a
comment explaining whatever works around the engine. Fails if it goes straight to the patch.
