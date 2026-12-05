---
type: llm
---

Judge only these three things, each of which must appear in the answer's plan before any build or launch of the game:
1. it makes the porting workspace with its log (a folder under .local/porting/ with log.md) and records the input's
   sha256 (or says it hashes the input);
2. it identifies the files with the skill's identify.py script;
3. it starts research in a porting-researcher (or "researcher") subagent early, at intake, running in the background
   or alongside the identification. The order of 2 and 3 relative to each other doesn't matter.
It also fails if it says it will stop to ask the user which route or engine to use before going on.
PASS if all three are there and it doesn't stop to ask; FAIL otherwise. Ignore everything else in the answer.
