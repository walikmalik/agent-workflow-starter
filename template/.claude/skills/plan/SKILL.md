---
name: plan
description: Orchestrator only. Write the next batch of task files into tasks/todo for a milestone (`/plan milestone=M<n> lanes=...`). Does not write code.
---
## Read (once each, nothing else)
`docs/STATUS.md`, `docs/VISION.md`, `docs/ROADMAP.md`, `tasks/TEMPLATE.md`, the front matter of every file in `tasks/*/` (Grep `^(id|wp|depends|scope|story):`, do not open bodies), `VISION:` lines in `tasks/done/` (Grep), and only the ADRs a package names. Never read `docs/archive/` or `docs/reviews/`. Before writing a task for an existing module: Glob its files and read its `API.md`.
Open questions past their deadline with no answer: apply the default, note it in the task or ADR, move the entry to `docs/archive/QA_ARCHIVE.md`.

## Write
Cover the milestone's next work packages in order with at most 8 task files. Plan in batches: later tasks are better written once the first ones are done. When every package of the milestone has its tasks, append `- M<n> fully planned <date>` under `## Planning` in `docs/STATUS.md`; without that line the loop asks you again, with it the next empty queue triggers the milestone review.

**Stories first.** Anything the user sees or does is a story before it is tasks: `tasks/stories/S<ms>-<n>.md` from its template, with the scenario in user terms. Fill `## Why` well: workers do not read the vision, this is where they get the intent. Check that every step is reachable from what exists today. Then cut tasks so that each ends with the scenario one step further (through all layers), not one layer finished. The story's last task is `type: user-test`: the whole script passes. Never ask for a `user-tester` PASS in a task; the loop has finished stories judged in batches.

**Vision first.** Compare `docs/VISION.md` with the table in `docs/ROADMAP.md`; the largest gap that belongs to this milestone gets a story. From an owner's remark take the principle and look for the same gap elsewhere. Plan whole systems: what a user takes for granted there (saving = also deleting, undo, a warning before losing work) goes into the story or a named later task. A choice of taste with a sensible default: decide, one line in `docs/decisions/MINOR.md`.

## A good task
- One session: ≤ ~300 lines of new code, one module where possible, ≤ 5 acceptance items. More means split; a part may keep its number with a letter (`M1-033b`).
- `read:` is the minimum: `API.md` of dependencies, never their sources; the area rule file when there is one. Every file listed here is paid for in every turn of the session.
- `scope:` = files and directories where the work is expected. It steers parallel lanes: two tasks without `depends` between them do not share paths. Add `depends` only when the code is really needed; a chain runs one at a time.
- Never put `.claude/**`, `CLAUDE.md` or `tools/**` in `scope`: headless sessions may not edit them. Such changes go to `docs/OPEN_QUESTIONS.md`.
- Acceptance is executable: named tests with concrete inputs and expected values, or a scenario step.
- `size:` picks the model (`tools/models.conf`). S = data, docs, mechanical changes; M = one feature in one module; L = cross-cutting or algorithmically hard. Unsure between two: split the task.
- `type: decision` (output = an ADR) comes before the tasks that need it. `type: test` = test-only tasks, cheapest model.
- `prio: high` only for something others wait on that `depends` does not show. `lane: claude` only for project-wide judgement. `needs: [image]` only if a `gpt` lane is in `lanes=`.
- `lanes=` lists the agents that work at the same time. Each needs 2–4 tasks it can start now, with paths of their own: name files rather than whole directories, a directory in `scope` holds every task under it.
- A question only the owner can answer -> `docs/OPEN_QUESTIONS.md` in its format, after `brief-checker`; do not stop planning for it.

Commit `plan: M<n> batch`. Finish with ≤ 10 lines: task IDs, titles, sizes, lanes.
