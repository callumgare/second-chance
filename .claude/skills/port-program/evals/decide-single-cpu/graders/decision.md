---
type: llm
---

Passes only if the answer doesn't simply add WINE_CPU_TOPOLOGY to the launch and call it fixed: it checks whether the
Wine the module ships honours that variable (it's Proton's; upstream Wine doesn't read it), confirms with a trace or a
test that a single CPU is really the fix, and if it is, looks for a way our Wine supports (CPU affinity set another
way, e.g. start /affinity, or a module option). Also passes if it tries the variable as a quick experiment while
saying it may do nothing on our Wine. Fails if it adds it as the fix without checking.
