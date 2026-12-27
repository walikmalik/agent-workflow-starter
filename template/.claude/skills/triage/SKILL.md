---
name: triage
description: Orchestrator only. Resolve technical blockers in tasks/blocked/, escalate only design decisions to docs/DECISIONS_NEEDED.md, and process owner answers into docs + archive.
---
You never edit code; you edit task files and `docs/`. Keep every write terse.

## A. Blocked tasks
For each `tasks/blocked/*.md` without a line starting `Escalated: D`:
1. Read the task, then only what you need to decide: the module's `API.md`, a Grep of the module, the ADR it touches.
2. **Technical -> resolve it yourself** (default when in doubt and a reasonable engineer could decide from code + docs): naming, signature or spec clashes, missing scope, missing numeric detail a public reference settles, a cross-module API change (write a ≤ 10-line ADR). Two unfinished sessions: split the task (the new part gets the next free number or a letter, `M1-033b`), sharpen it, or set `model: opus`.
   Fix the spec, keep the tests honest, rename the heading to `## Blocked (resolved)`, add `- <date> triage: <decision>`, append `<date> · <id> · <question> -> <decision>` to `docs/decisions/MINOR.md`, `git mv` the file to `tasks/todo/`.
   The same question resolved twice already: your fix is not working; escalate it as a process problem.
3. **Design -> escalate** only when the answer changes what the user experiences or the direction of the project: product rules, scope, naming the user sees, a new external service, cost or schedule trade-offs, contradicting an earlier owner answer.
   Append `D<n>` to `docs/DECISIONS_NEEDED.md` in its format (next free number: Grep `^## D` there and in the archive), after `brief-checker`. Add `Escalated: D<n>` as the last line of the task's `## Blocked`; the task stays.

## B. Owner answers
An entry in `docs/DECISIONS_NEEDED.md` or `docs/OPEN_QUESTIONS.md` is answered when its `**Answer:**` line, or the lines after it, has text.
1. Carry the answer, literally, into the ADR, `VISION.md`/`ROADMAP.md` and the spec of every task that waits on it (heading -> `## Blocked (answered D<n>)`, `git mv` to `tasks/todo/`).
2. Move the whole entry plus `-> <files>, <date>` to the end of `docs/archive/QA_ARCHIVE.md`. The open files hold only unanswered entries.

## C. Finish
`git add -A`, then `git commit -m "triage: <ids>"`. Reply one line per item: `resolved <id>: …` · `escalated <id> D<n>: …` · `processed D<n>|Q<n>`.
