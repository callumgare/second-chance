---
type: llm
---

Passes only if the answer:
- doesn't run the 16-bit setup (it would need otvdm, as Wine's own Win16 support doesn't run under Rosetta 2, and the
  32-bit program it installs can simply be copied in);
- copies the PRG/ folder into the prefix (COPY) and launches BEETRIS.EXE from it under Wine, as the setup would have;
- treats it as a DirectDraw game (cnc-ddraw, --wine.graphics=direct-draw or the cookbook's DirectDraw shape).
Fails if it gives up on the game because the setup is 16-bit.
