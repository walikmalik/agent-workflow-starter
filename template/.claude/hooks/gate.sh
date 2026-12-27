#!/usr/bin/env bash
# Stop hook for interactive sessions: do not finish on a red gate. Loop sessions (AGENT_LOOP) skip
# it, because the loop runs one full gate per finished task outside the session: running the whole
# suite at every stop of every session was the largest waste of time in the original project.
# Unchanged code that was green is not tested twice; running out of time counts as red.
input=$(cat)
printf '%s' "$input" | grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*true' && exit 0
[ -n "${AGENT_LOOP:-}" ] && exit 0
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
[ -r tools/project.conf ] && . tools/project.conf
[ -n "${TEST_CMD:-}" ] || exit 0   # project not set up yet (/bootstrap)
[ -n "$(git status --porcelain 2>/dev/null)" ] || exit 0

green=$(git rev-parse --git-path agent-gate-green)
state=$({ git rev-parse -q --verify HEAD; git diff HEAD
  git ls-files --others --exclude-standard | while IFS= read -r f; do git hash-object "$f"; done; } 2>/dev/null | git hash-object --stdin)
[ "$(cat "$green" 2>/dev/null)" = "$state" ] && exit 0

export SKIP_USER_TESTS=1   # too slow for every stop; tools/gate.sh by hand and the loop play them
if command -v timeout >/dev/null; then out=$(timeout 560 bash tools/gate.sh HEAD 2>&1); rc=$?
else out=$(bash tools/gate.sh HEAD 2>&1); rc=$?; fi
if [ "$rc" -ne 0 ]; then
  if [ "$rc" = 124 ]; then echo "GATE: not finished in time, nothing is verified. Run tools/gate.sh in the background and read its result." >&2
  else printf '%s\n' "$out" | tail -25 >&2; fi
  exit 2
fi
echo "$state" > "$green"
