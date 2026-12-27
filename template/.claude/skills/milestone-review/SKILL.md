---
name: milestone-review
description: Close a milestone - run its exit check and all user tests, write docs/reviews/M<N>.md for the owner, or write fix tasks when something fails.
---
1. Find the milestone in `docs/ROADMAP.md`. Run its **Exit** check and `tools/gate.sh --all` (through `test-runner`). Play all scripts once: `tools/user-test.sh --all`; then `user-tester` with the milestone's story files and `user/tests/`, 3–4 stories per call. It reads the evidence and does not play the scripts again. Add stories without a BLOCKER to `tasks/stories/JUDGED`, one id per line.
2. **Gate.** Exit check red, or any `BLOCKER` from `user-tester`: do NOT close the milestone. Write one fix task per failure into `tasks/todo/` (story-linked; acceptance = the failing step), append `- M<N> gate <date>: <n> fix tasks` under `## Planning` in `docs/STATUS.md`, commit `M<N>: gate failed, fix tasks`, stop. On the third such line for this milestone write instead a ≤ 20-line `docs/reviews/M<N>-gate.md` for the owner (what fails as a user sees it, what was tried); the loop stops while that file exists.
   Update the table "Vision against the product" in `docs/ROADMAP.md`. A pillar this milestone promised and plainly missed counts as a failure.
3. Write `docs/reviews/M<N>.md` in plain words, ≤ 80 lines, first line `# <milestone name>`:
   - what is new (≤ 8 bullets, user terms) · how to run it (exact commands);
   - to try by hand: checkboxes, each with what to do and what should be seen;
   - decisions: only pointers to `Q<n>` in `docs/OPEN_QUESTIONS.md`;
   - known problems (≤ 5) · numbers (tests, exit check).
   Then `brief-checker` on the review; apply every `FIX:`.
4. Set "Current milestone" in `docs/STATUS.md` to the next one (`**done**` after the last). Commit `M<N>: milestone review`. Stop. Never push or open a PR: the loop does that when the owner has switched it on.
