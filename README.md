# Agent workflow starter

A ready-made way of building a project with Claude Code: you describe the concept, agents plan it, build it task by task and test it, and you decide the direction and try the result. An optional GPT lane (OpenAI Codex) works in parallel on its own quota and joins by itself once you are logged in.

It is distilled from a workflow that was tuned on a real project over many tasks. It is not tied to a language or framework.

**The idea in one paragraph.** Everything in an agent's context is paid for again in every turn. So each task gets a fresh session, reads only the few files it lists, and leaves its state in files. Rules load only where they apply, noisy work goes to cheap subagents, the model follows the difficulty, and a plain shell script, not a model, does the orchestration.

## Quick start

You need `git`, `bash` (on Windows: Git Bash) and the [Claude Code](https://code.claude.com/docs) CLI, logged in. Optional: `codex` for the GPT lane, `gh` for pull requests, `node` 18+ for the token and time meter.

```bash
# 1. install into your project (new or existing; existing files are never overwritten)
git clone <this repository> agent-workflow-starter
bash agent-workflow-starter/install.sh path/to/your-project
cd path/to/your-project
git add -A && git commit -m "Add agent workflow"

# 2. bring in the concept: an interactive session that interviews you and fills in everything
claude
> /bootstrap docs/my-concept.md        # or: /bootstrap A tool that ...

# 3. check, then watch one task
tools/doctor.sh
tools/run-tasks.sh 1

# 4. let it run
tools/run-tasks.sh
```

`/bootstrap` works in phases and commits after each one. If it is interrupted, run it again: it continues where it stopped.

## Bringing in your concept

This is the step that decides the quality of everything after it. Agents fill gaps in a concept with averages; the vision file is where you prevent that.

### Before `/bootstrap`: a one-page note

Rough is fine. Answer these, in any form:

1. **Who** has **which problem**, and what do they do about it today?
2. **The one scenario that must work**, start to end, as the user lives it.
3. **What wins when two good things collide?** Correct or fast? Few options or full control?
4. **What is it not?** Name the features people will expect and you do not want.
5. **What is it like**, and where must it differ from that?
6. Fixed constraints: stack, budget, deadlines, law, existing code.

What you do not know, say so. It becomes a question with a default instead of a silent guess.

### What becomes of it

| File | Holds | Who reads it |
|---|---|---|
| `docs/VISION.md` | 5–12 numbered pillars, the main scenario, trade-offs, non-goals | planner, triage, user-tester, milestone review |
| `docs/ROADMAP.md` | milestones you can run and judge, each with an exit check; a table "vision against the product" | planner, milestone review |
| `docs/ARCHITECTURE.md`, `docs/decisions/` | modules and the decisions that are expensive to reverse | a task that needs them |
| `CLAUDE.md` | hard rules, commands, workflow; under 60 lines | every session |
| `tasks/stories/` | what the user does and sees, step by step, and why | workers of that story |
| `tasks/todo/` | one session of work each | one worker |

Workers never read the vision. It reaches them through the story's `## Why`: two sentences instead of a long document in every session.

### What a good pillar looks like

A pillar is good when two people reading it would reject the same proposal. Example, for an imaginary app that splits household costs:

- Weak: *"Simple and intuitive interface."* Nobody can disagree, so it decides nothing.
- Good: *"**V2 Settling up takes one look.** The first screen says who owes whom how much, in one sentence per person. No charts, no categories there. Anything that needs explaining is a detail screen."*
- Weak: *"High performance."*
- Good: *"**V5 Works in the shop.** Adding a cost takes under 10 seconds with no signal; it syncs later. We accept that two people may briefly see different totals."*

Pillars say what the user experiences and what that rules out. Technology goes to the architecture, dates to the roadmap.

### Changing direction later

- Edit `docs/VISION.md` and commit; the next planning run follows it. For work already queued, tell Claude in an interactive session what changed and let it adjust `tasks/todo/`.
- A remark such as "this list needs a search field" is treated as an example: the planner looks for the principle and for the same gap elsewhere.
- Freeze tasks by moving them to `tasks/parked/`. Agents never touch that folder.

### An existing project

The installer puts its version next to a file that exists (`CLAUDE.md.starter`) and `/bootstrap` merges them. It reads manifests and the top of the tree, not the whole code. Module notes (`CLAUDE.md`, `API.md` in a module) are written when a task works there, not up front.

## Working with it

Your part takes minutes, not hours:

| When | You do |
|---|---|
| A notification "Decision needed" | write after `**Answer:**` in `docs/DECISIONS_NEEDED.md` and save; the loop does the rest |
| Now and then | look at `docs/OPEN_QUESTIONS.md`; no answer by the deadline = the stated default |
| After each task | `docs/JOURNAL.md` says in plain words what changed and how to see it |
| End of a milestone | the loop pauses; try the checklist in `docs/reviews/M<n>.md`, answer, merge the branch `m<n>`, start the loop again |

Controls:

| Command | Effect |
|---|---|
| `tools/run-tasks.sh [n]` | run the loop, at most `n` Claude tasks |
| `tools/lanes.sh status` | who does what, what is next, progress |
| `tools/lanes.sh stop all` · `Ctrl+C` | stop after the current task · stop now (work is kept as a WIP commit) |
| `tools/lanes.sh stop claude` / `start claude` | pause and resume Claude workers |
| `tools/lanes.sh report [days]` | runs, results, minutes and tokens per lane, size and model |
| `tools/doctor.sh` | what is missing or misconfigured |

While the loop runs, do not edit in its checkout, except the two question files. For your own work use a second worktree (`git worktree add ../my-work`). Settings such as `PUSH`, `PAUSE_AT_MILESTONE` and time limits are described at the top of `tools/run-tasks.sh`.

You can also work without the loop: open `claude` and run `/next-task` or `/plan milestone=M1` yourself.

## How it works

```
VISION + ROADMAP --/plan--> stories + tasks/todo --+--> Claude worker (one session per task) --+
      ^                                            +--> GPT lane (own worktree, optional) -----+
      |                                                                                        v
 owner's answers <--/triage-- tasks/blocked <---- design question ---- gate: format, lint, tests
      ^                                                                                        |
      +---- docs/reviews/M<n>.md <--/milestone-review-- user-tester on the real product <-- tasks/done
```

The loop (`tools/run-tasks.sh`) is a shell script and costs no tokens. It picks a ready task, starts a session with the right model, runs the gate, and hands a red result back to the same session. A usage limit makes it wait. A crash or reboot loses nothing: the next start resumes from the task's `## Progress` and git.

### Who does what

| Role | Model | Task | Why separate |
|---|---|---|---|
| planner (`/plan`) | Opus | stories and small tasks | a good plan saves more than a bigger worker model |
| worker (`/next-task`) | by size: Sonnet, or Opus for L | one task, one session | short context |
| triage (`/triage`) | Sonnet | settles technical blockers, turns design ones into questions with options | you see only real decisions |
| `test-runner` | Haiku | runs long output, returns ≤ 12 lines | logs stay out of the worker's context |
| `domain-reviewer` | Sonnet | checks facts, units and formulas | a second pair of eyes without the author's assumptions |
| `visual-reviewer` | Sonnet | judges screenshots | images are expensive to carry through a session |
| `user-tester` | Opus | plays the scenario, never sees the code | catches "all tests green, product unusable" |
| `brief-checker` | Opus | checks texts written for you | no claims without evidence |
| GPT lane (`tools/run-lane.sh gpt`) | Codex | parallel tasks on the ChatGPT quota | more throughput, separate limit |
| more Claude lanes (`tools/run-lane.sh claude2`) | by task size | parallel tasks in their own worktrees | more throughput, same plan limit |

### Where the tokens are saved

| Mechanism | Where |
|---|---|
| One task = one fresh session; state in files | `tasks/`, `docs/STATUS.md`, git |
| Short root rules; the rest loads only when files there are touched | `CLAUDE.md`, module `CLAUDE.md`, `.claude/rules/*.md` with `paths:` |
| A neighbour module is read through its `API.md`, not its sources | `docs/templates/module-API.md` |
| Each task lists the few files to read | `read:` in the task |
| Model, effort and turn limit follow the task size; a failed session moves one model up | `tools/models.conf` |
| Long output and images stay in subagents | `.claude/agents/` |
| User scenarios are played by scripts without an agent; one session judges several finished stories | `tools/user-test.sh`, `judge-stories` |
| Quick check of the edited file at once, the full gate once per task | `.claude/hooks/`, `tools/gate.sh` |
| Answered questions leave the open files | `docs/archive/` |
| Unused MCP servers are not loaded into worker sessions | `--strict-mcp-config` in the loop |

## The GPT lane (optional)

```bash
npm install -g @openai/codex     # or another way from the Codex documentation
codex login                      # with your ChatGPT account
```

Nothing else: the running loop notices the login between two tasks and starts the lane. Without it, Claude does everything.

- It works in its own worktree `../<project>-gpt` on the branch `lane/gpt`, in a sandbox without network. The script commits, runs the same gate, and the loop merges.
- Two lanes never take tasks whose `scope` overlaps.
- What it fails twice goes to Claude, so it cannot stall the queue.
- Dependencies that live in the project directory (`node_modules`, `.venv`) need `LANE_SETUP_CMD` in `tools/project.conf`.
- `tools/lanes.sh stop gpt` turns it off, `detach gpt` also removes the worktree. What each lane takes is set in `tools/lanes.conf`; another `gpt` line there is another lane.

## More Claude agents at a time (optional)

Uncomment `claude2` (and `claude3`) in `tools/lanes.conf`; the running loop starts them within a minute. Each works in its own worktree `../<project>-claude2` like the GPT lane. They finish sooner, they do not save tokens: all of them share your plan limit.

- With two or more, run `tools/lanes.sh stop claude`: the main checkout then only plans, merges and judges, so finished work is integrated at once.
- Every lane has its own build output. `MIN_FREE_GB` and `LANE_CLEAN_CMD` in `tools/project.conf` keep the disk from filling up.
- When two lanes changed the same lines, one Opus session resolves the conflict. It must confirm that both intents survive; otherwise nothing is merged and you get a notification.

## Measuring tokens and time

`tools/meter.mjs` reads the transcripts Claude Code and Codex keep on your machine. It costs no tokens and measures the loop, one interactive session and `claude -p` in the same way: subagents, retries, planning and all lanes included.

```bash
node tools/meter.mjs show --days 7                   # what the last week cost, by model and purpose
node tools/meter.mjs start loop-1                    # or measure one piece of work ...
node tools/meter.mjs stop --gate                     # ... and save it in logs/meter/loop-1.json
node tools/meter.mjs compare single-1 loop-1
```

- **Compare the cost, not the token sum.** A cache read is 10 to 40 times cheaper than fresh input, and models differ in price. The cost uses API list prices (`tools/prices.json`) as the common weight; on a subscription it is not your bill.
- **Time**: start to end, the part in which agents worked, waiting for usage limits, and agent hours (parallel agents add up). The pause between an answer and your next prompt is not counted as work.
- Codex models have no price until you add one to `tools/prices.json`; their tokens are always shown.
- Stop a measurement before Claude Code deletes old transcripts (30 days by default). Work in cloud sessions leaves no transcript here and is not seen.

`tools/lanes.sh report` stays the quick view per lane, size and model.

### Benchmark: this workflow against a single agent

1. Prepare one commit with the workflow installed, `/bootstrap` done and the tasks of the test written. Write an acceptance check that neither side sees (a script outside the repository, exit code 0 = good).
2. Clone that commit once per run, e.g. `bench-single-1`, `bench-loop-1`, so that no run sees another's work.
3. Single agent: `node tools/meter.mjs start single-1`, then one session that gets all the task files at once ("Do all tasks in tasks/todo in order of their dependencies, in this session, without the loop"), then `stop --gate --check "<acceptance check>"`.
4. Loop: `start loop-1`, `EXIT_WHEN_IDLE=1 tools/run-tasks.sh`, `stop` with the same options.
5. Repeat each side at least three times and compare the medians, with paths to the saved files:

```bash
node tools/meter.mjs compare ../bench-single-1/logs/meter/single-1.json,../bench-single-2/logs/meter/single-2.json ../bench-loop-1/logs/meter/loop-1.json,../bench-loop-2/logs/meter/loop-2.json
```

What makes it fair: the same tasks and the same start; the same models allowed (the loop picks a smaller model for easy tasks: run the single agent once on Opus and once on Sonnet to see how much of the difference that alone explains); lanes switched to one agent (`GPT_LANE=0`) when tokens are the question; nobody else working in the clones. A run that fails its check is not a saving. The planning of the tasks is part of the price of this workflow: measure `/plan` or `/bootstrap` too and add it.

## Safety

- Worker sessions run with `dontAsk`: only commands listed in `.claude/settings.json` run, everything else is refused. Agents cannot push, switch branches, use `gh` or `curl`, or edit their own rules.
- An allowed test or build command still runs code the agent wrote, with your user's rights. The allowlist is not a sandbox. For sensitive machines run the loop in a container or VM.
- The loop works on the branches `m1`, `m2`, … and never merges into your main branch. It pushes only with `PUSH=1`.
- The loop commits with `git add -A`. Keep secrets out of the project directory, or in `.env`, which is ignored by git and blocked for reading.
- `WebFetch` and `WebSearch` are allowed for workers. Remove both from `allow` if web content should not reach them.

## Adapting it

| You want | Change |
|---|---|
| more or fewer agents at a time | rows in `tools/lanes.conf` |
| another stack or command | `tools/project.conf` and `allow` in `.claude/settings.json` |
| cheaper or stronger models | `tools/models.conf` |
| rules for one part of the code | copy `docs/templates/area-rule.md` to `.claude/rules/<area>.md` |
| another specialist reviewer | a file in `.claude/agents/`; say in `next-task/SKILL.md` when to call it |
| a newer version of this starter | run `install.sh` again; changed files arrive as `*.starter` to compare; `tools/run-codex.sh` of older versions is now `tools/run-lane.sh`, delete the old file |

Hard-won advice:

- Slice by what the user can do, not by layer. Layers that are finished separately tend not to meet.
- When something goes wrong twice, fix the rule or the check, not just the result. When a rule no longer earns its place, delete it.
- If tasks often end as `PART` in the report, they are too big. Split them before reaching for a bigger model.
- Look at `tools/lanes.sh report` after the first ten tasks and adjust `tools/models.conf` to what you see.

## When something is stuck

| You see | Do |
|---|---|
| "placeholders left" | finish `/bootstrap` or fill in the named files |
| "a command was denied" | add the exact command to `allow` in `.claude/settings.json`, if you agree with it |
| "uncommitted changes in this checkout" | commit or remove them; the loop would otherwise mix them into its work |
| "is ready but no active lane may take it" | remove the task's `lane:` or `needs:`, or switch that lane on |
| "does not pass its review" | read `docs/reviews/M<n>-gate.md`, decide, delete the file, start again |
| "Work of lane … does not merge" | run the `git merge` it names and resolve the conflict; the other lanes go on |
| a lane "waits: only … GB free" | free disk space, set `LANE_CLEAN_CMD`, or lower `MIN_FREE_GB` |
| the GPT lane "got a read-only sandbox" (Windows) | try `GPT_WIN_SANDBOX=elevated`, then `tools/lanes.sh start gpt` |
| anything else | `logs/loop.log`, `logs/gpt.log` and the session log it names |

## What is in this repository

```
install.sh       copies template/ into your project
template/        the workflow: CLAUDE.md, AGENTS.md, .claude/, docs/, tasks/, tools/, CI
tests/run.sh     tests of the scripts with stub agents; needs no accounts
```

## License

[MIT](LICENSE)
