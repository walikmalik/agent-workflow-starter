# ADR-0001: Agent workflow
Status: accepted

**Context**: The context window is the main cost: everything in it is paid for again in every turn. Long instructions, wide reading and long sessions cost more than the code itself.
**Decision**:
1. One task file = one fresh session. State between sessions lives in files: the task's `## Progress`, `docs/STATUS.md`, git.
2. Context in layers: root `CLAUDE.md` (< 60 lines, always) -> module `CLAUDE.md` and `.claude/rules/` with `paths:` (when files there are touched) -> `API.md` instead of a neighbour's sources -> ADRs by title. No @imports.
3. Noisy or expensive-to-carry work (test logs, screenshots, reviews) goes to subagents that return ≤ 12–18 lines.
4. The model follows the task's size (`tools/models.conf`); an unfinished session moves the next attempt one model up.
5. One full gate per finished task, run by the loop outside the session. Red: the same session gets the errors.
6. Agents only commit. The loop owns branches, merges and pushes; one writer per branch.
7. Workers block only on design questions. Triage settles technical ones; the owner sees decisions with options and a recommendation.
8. User-visible work starts from a story and ends with a test of the real product.
9. Optional further lanes in their own worktrees: Codex on its own quota, more Claude agents on the shared one. They cannot stall the queue: what fails twice goes to Claude or to triage.
10. Merge conflicts, in both directions, go to one strong session that must state that both intents survive; without that statement nothing is merged.
11. User scenarios are played by scripts without an agent, in the gate; one session judges the evidence of several finished stories at once.

**Consequences**: Planning quality matters more than the worker's model. Tasks must be small and self-describing. The owner's time goes into the vision, answers and trying the product.
**Rejected alternatives**: one long session per milestone (context rot, costly compaction); one large instruction file; a full test run at every stop of every session; agents pushing and merging on their own; a judge per story that plays the script again.
