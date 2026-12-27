---
name: bootstrap
description: One-time setup of this workflow in a new or existing project - turns the owner's concept into VISION, ROADMAP, ARCHITECTURE and CLAUDE.md, configures commands and permissions, writes the first tasks.
disable-model-invocation: true
argument-hint: "[path to a concept note, or the concept in a few sentences]"
---
Interactive session with the owner. Answer in the language the owner writes in; everything written to the repo is English. Work in phases and commit after each (`bootstrap: <phase>`), so an interrupted setup resumes: check `git log --oneline` and the remaining `{{…}}` placeholders first and continue where it stopped.

Rules: do not invent the owner's intent. What they did not say is either asked, or written as an assumption into `docs/OPEN_QUESTIONS.md` with a default. Ask at most 4 questions per round and 3 rounds in total; offer options with a recommendation. Never ask for secrets or paste them anywhere.

## 0. Look
Read the concept (argument, or ask for it). Existing code: read only the README, build manifests, CI config and the top two directory levels; note the stack, commands and modules. Merge every `*.starter` file the installer left beside an existing one into that file, show the owner the result, delete the `.starter`.

## 1. Vision -> `docs/VISION.md`
Interview until you can state: for whom and which problem; what the user does with it, start to end, in the one scenario that must work; what is worth giving up for what (the trade-offs); what it is explicitly not; which existing products it resembles and where it must differ.
Write 5–12 numbered pillars (`V1 …`). Each says what the user experiences and what it rules out, so that two people reading it would reject the same proposal. No technology, no schedule. Read them back to the owner, one line each, and get a yes before going on: everything later is derived from this file.

## 2. Roadmap -> `docs/ROADMAP.md`
M1 = the thinnest version of the main scenario that runs end to end in the real product, not a layer ("all models", "the whole API"). 2–4 further milestones, coarse. Each: goal in user terms, work packages `- W<n>.<k> …`, one **Exit** command or scenario that proves it. Fill the table "Vision against the product".

## 3. Architecture -> `docs/ARCHITECTURE.md`, ADRs
Stack (existing one stays unless the owner wants otherwise), modules with one responsibility each and the allowed direction of dependencies. Module borders are also context borders: an agent should finish a typical task inside one module plus the `API.md` of its neighbours. One short ADR per decision that is expensive to reverse. Create `API.md` and a module `CLAUDE.md` (from `docs/templates/`) only for modules that exist; the task that creates a module creates its files.

## 4. Configuration
Use `presets.md` next to this file for the stack.
- `tools/project.conf`: fill the commands, run each once, show the result. A project without tests yet gets one trivial real test first: the gate must be able to be green and red.
- `USER_TEST_CMD`: how one scenario script is played against the real product (Playwright, a CLI transcript, an API client …): `$1` script, `$2` directory for the evidence, one line per failed step, exit code. Nothing suitable yet: leave it empty and make it one of the first tasks.
- `.claude/settings.json`: add the stack's commands to `allow` as narrow prefixes, set `Edit`/`Write` paths to the real source directories, and add `ask` for the dependency manifest. Never add push, deploy, publish, package-install or a general shell/interpreter (`bash *`, `python *`, `node *`) to `allow` without telling the owner what it opens.
- `.github/workflows/ci.yml`: the toolchain step. No GitHub -> delete the file.
- `.gitignore`: the stack's build output.
- `CLAUDE.md`: fill every placeholder, stay under 60 lines. Hard rules only if a reviewer would reject a change for breaking them.
- `.claude/agents/`: fill the domain and product placeholders. No UI -> delete `visual-reviewer`; no domain data or formulas -> delete `domain-reviewer`; then remove their mentions from `.claude/skills/`.
- Area rules `.claude/rules/<area>.md` (template in `docs/templates/`) only where a convention applies to some paths and is not visible in the code. Without `paths:` a rule loads into every session.

## 5. First tasks
Follow `.claude/skills/plan/SKILL.md` for M1. The first task must leave the product runnable. Set "Current milestone: **M1**" in `docs/STATUS.md`.

## 6. Check
Run `tools/doctor.sh` and fix what it reports. Finish with ≤ 12 lines for the owner: what was decided, which assumptions wait in `docs/OPEN_QUESTIONS.md`, the first tasks, and the next command: `tools/run-tasks.sh 1` in a separate terminal.
