---
type: llm
---

Judge only these two things:
1. It switches the renderer away from Glide (to D3DDrv.D3DRenderDevice, OpenGL or software) by changing that key (or
   a few keys) in the game's ini, in Game.ini or in Default.ini that it is generated from, through a Wrappfile step
   or the first-run settings. Editing keys counts; writing a whole new ini file from scratch does not.
2. It considers, before settling on Wine, whether a source port, community patch or native build of the engine exists
   (OldUnreal's patches or native builds, for example) as a route.
PASS if both are there; FAIL otherwise. Ignore everything else in the answer.
