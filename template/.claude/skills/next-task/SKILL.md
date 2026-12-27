---
name: next-task
description: Pick and complete the next ready task from tasks/todo end-to-end (implement, test, review, move to done, commit).
---
1. If an argument names a task file, do that task. Otherwise choose the lowest ID in `tasks/todo/` whose `depends` are all in `tasks/done/`. None ready: reply `none ready` and stop; never plan.
2. If the task has `## Progress` entries, a `## Gate red` section or a `WIP <id>` commit exists, resume from there (`git log --oneline -5`, `git diff HEAD~1 --stat`). Read only the task file, its story (`story:` -> `tasks/stories/<id>.md`) and the files under `read:`. Do not explore further unless stuck.
   The story's `## User scenario` outranks the task spec: if the spec would leave a step unreachable or invisible to the user, fix it or block with that step quoted.
3. Implement; tests named in the acceptance first. After each acceptance item: tick it, add a Progress line, commit `WIP <id>: <item>`.
   - A function counts as done only when the running product uses it: at least one acceptance test goes through the real entry point, not only the pure function.
   - Goal, story and acceptance bind; the approach is a proposal. A better way for the user: take it and note `design: <what, why>` under Progress. Small gaps next to your work: close them. Larger ones: one line `VISION: <what the user misses>`, for the planner.
4. Run the tests of the modules you changed and of those that depend on them, not the whole suite: the loop runs the full gate once after your session and sends you back here if it is red. Interactive session without the loop: run `tools/gate.sh` once at the end. Long output -> `test-runner` agent. A test that hangs is broken: fix it, never re-run it with a longer timeout. Never weaken or skip a test to get green.
5. Reviews, only where they apply:
   - domain data or a business rule/formula -> `domain-reviewer`; fix every finding or justify it in the task file;
   - visual change -> make the screenshot(s) and give their paths + acceptance lines to `visual-reviewer`; do not open the images yourself. Fix BLOCKERs, list the rest under Progress;
   - `type: user-test` -> write or extend the script from the scenario until all of it passes: `tools/user-test.sh <story>`. It prints every failed step; fix all of them before the next run (later ones may follow from the first). Evidence at every scenario step (capture or output), so that a judge can see it. A step the user cannot reach is yours to fix. Do not call `user-tester`: the loop has finished stories judged in batches and writes fix tasks for what it finds. No script possible (`by hand`): then do call it.
   User scenarios after the session: the gate plays the ones your work can have broken and sends you back only the failed steps. Do not play them just to confirm finished work. A FAIL is yours, whatever the task was about; never weaken a script to make it pass.
6. Update the module's `API.md` if its public surface changed.
7. Finish, each a separate call: tick the items; `git mv` the task to `tasks/done/`; append `- <id> <YYYY-MM-DD>: <one line>` under `## Done` in `docs/STATUS.md`; add the entry on top of `docs/JOURNAL.md` (plain words, only what a test or capture showed); `git add -A`; `git commit -m "<id>: <summary>"`.
8. Reply with one line: `<id> done` or `<id> blocked: <reason>`. One task per session: do not start another.
