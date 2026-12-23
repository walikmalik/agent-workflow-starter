---
id: M1-000
title: <imperative, ≤ 8 words>
type: feature            # feature | refactor | test | perf | decision | user-test
story: S1-00             # user-visible work: tasks/stories/<id>.md; its scenario outranks the spec
area: core               # free tag; matches lanes.conf, models.conf and .claude/rules/<area>.md
size: M                  # S | M | L: picks model, effort and turn limit (tools/models.conf)
wp: [W1.1]               # work packages of docs/ROADMAP.md
depends: []              # task ids that must be in tasks/done/
# prio: high             # only when others wait on it without a `depends` edge
# lane: claude           # pin to a lane; rarely needed
# needs: [image]         # only a lane that can generate images
# model: opus            # overrides the size tier
scope:                   # where the work is expected; steers parallel lanes, not a fence
  - src/<module>/<file>
read:                    # the minimum; every file here is paid for in every turn
  - src/<dependency>/API.md
---
## Goal
1–3 sentences: what exists after this task and why it matters to the user.

## Approach (proposal)
Known pitfalls, code to reuse, references. Binding only where an ADR is named.

## Acceptance (executable)
- [ ] test `<name>`: <input> -> <expected value>
- [ ] edge cases: …
- [ ] scenario step <n> of the story works in the real product

## Blocked

## Progress
