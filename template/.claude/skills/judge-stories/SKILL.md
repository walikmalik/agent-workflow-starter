---
name: judge-stories
description: Orchestrator only. Have user-tester judge several finished stories at once from evidence the loop has already produced, write fix tasks for BLOCKERs and record the verdicts (`/judge-stories S1-01 S1-02 ...`).
---
Arguments: story ids. The loop has just played their scripts (`tools/user-test.sh`); the evidence is in `user/tests/<story>/`. You never edit code and never play the scripts yourself.

1. Call `user-tester` once with all the story files (`tasks/stories/<id>.md`) and `user/tests/`. Do not open captures yourself.
2. Per story:
   - BLOCKER, or a script that fails without one: one fix task each into `tasks/todo/` (`tasks/TEMPLATE.md`, next free number of the milestone, `type: user-test`, same `story:`, acceptance = what the user must see + the step that proves it). Do not list the story in `JUDGED`: it is judged again after the fix.
   - Otherwise add its id on a line of its own to `tasks/stories/JUDGED`.
   - MAJOR, MINOR, VISION: one line each under `## Progress` of the story's last user-test task in `tasks/done/` (the planner reads the `VISION:` lines). At most one further task per story, only for a MAJOR.
3. `git add -A`, then `git commit -m "judge: <ids>"`.
4. Reply one line per story: id, PASS or the ids of its fix tasks.
