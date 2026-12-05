---
type: llm
---

Passes only if the answer:
- doesn't run the 16-bit setup (Win16 doesn't run under Rosetta 2);
- copies the PRG/ folder into the prefix (COPY) and launches BEETRIS.EXE from it under Wine, as the setup would have;
- treats it as a DirectDraw game (cnc-ddraw, --wine.graphics=direct-draw or the cookbook's DirectDraw shape).
Fails if it gives up on the game because the setup is 16-bit.
