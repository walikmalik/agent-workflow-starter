# {{PROJECT_NAME}}

{{ONE_PARAGRAPH: what it is, for whom, what matters more than what}}
Current scope: `docs/ROADMAP.md`. Direction: `docs/VISION.md` (planning only; workers get the intent through the story's `## Why`).

## Layout (a module with its own rules has its own CLAUDE.md; read it only when working there)
- {{`src/<module>/`: one line per module, what it owns, what it must not depend on}}
- `docs/` design docs. `tasks/` work queue (`tasks/parked/` = frozen by the owner, never pick from it). `tools/` agent loop.

## Commands
- Gate (format, lint, tests; what CI runs): `tools/gate.sh`. The single commands are in `tools/project.conf`.
- One module: `{{COMMAND_TO_TEST_ONE_MODULE}}` · One user scenario: `tools/user-test.sh <story>`

## Workflow (one task per session)
1. Take the task you were given, else the lowest-numbered `tasks/todo/*.md` whose `depends` are all in `tasks/done/`. Read only that file + the files it lists.
2. Implement. `scope` is where the work is expected, not a fence: when the task needs another file (a test, a schema, the module next door), change it and add one line under `## Progress`: `scope+ <path>: <why>`. Off limits: `.claude/`, `tools/`, `CLAUDE.md`, other tasks' work.
3. After each acceptance item: tick it, add 1 line under `## Progress`, commit `WIP <id>: …`. A new session resumes from Progress + `git diff`; never restart a task from scratch.
4. Tests of what you touched are green -> move the task file to `tasks/done/`, append one line to `docs/STATUS.md` and an entry to `docs/JOURNAL.md` (format at its top), commit `<id>: <summary>`. The loop runs the full gate once after the session.
5. Headless runs (`dontAsk`) allow only the commands in `.claude/settings.json`: **one command per Bash call**, cwd is the repo root, no `cd`, `&&`, `;`, `|`, `>`, heredocs. Edit files with Edit/Write. A denied command is not retried: note it under `## Blocked`.
6. User first: a task with `story:` is done when its scenario works in the real product, not when unit tests pass.
7. Blocked = only a design question the docs do not answer, or work that is denied to you. A stale number, a missing scope path, a spec that clashes with code: decide yourself, note it under `## Progress`, go on. Otherwise write ONE concrete question + your proposed answer under `## Blocked`, move the file to `tasks/blocked/`, stop. Never ask the owner directly: triage decides what reaches them.

## Hard rules
- Language: English everywhere in the repo: code, docs, tasks, commits. Owner-facing files (`docs/JOURNAL.md`, `docs/reviews/`, `docs/DECISIONS_NEEDED.md`, `docs/OPEN_QUESTIONS.md`) in plain words, without code jargon.
- {{3–8 project invariants a reviewer would reject a change for, each checkable}}
- Do not read another module's sources when it has an `API.md`: read that. Update your module's `API.md` when its public surface changes.
- New dependency or cross-module API change -> short ADR in `docs/decisions/`.
- Never write secrets into the repo, logs, task files or prompts; name the variable, not the value.
- Keep docs terse. No restating code in prose.

## Where to look (only when needed)
`docs/ARCHITECTURE.md` design · `docs/decisions/README.md` ADR index · `docs/GLOSSARY.md` terms · `docs/VISION.md` pillars · `tasks/stories/` user scenarios
