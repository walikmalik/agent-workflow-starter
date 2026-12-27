#!/usr/bin/env bash
# Tests of the workflow scripts: every scenario in parallel, each in its own temporary repository, with
# stub `claude` and `codex` (tests/bin). Needs bash, git and GNU sed. Usage: [LIMIT=150] tests/run.sh [scenario ...]
set -uo pipefail
export ROOT; ROOT=$(cd "$(dirname "$0")/.." && pwd); tmp=$(mktemp -d); rc=0; pids=""
[ $# -gt 0 ] || set -- $(cd "$ROOT/tests/scenarios" && ls | sed 's/\.sh$//')
for f in "$ROOT"/install.sh "$ROOT"/template/tools/*.sh "$ROOT"/template/.claude/hooks/*.sh; do bash -n "$f" || rc=1; done
export FIXTURE=$tmp/fixture
( export T=$tmp/fixture-env; . "$ROOT/tests/lib.sh"; fixture ) >/dev/null 2>&1
for s in "$@"; do
  mkdir "$tmp/$s"; ( export T="$tmp/$s"; . "$ROOT/tests/lib.sh"; . "$ROOT/tests/scenarios/$s.sh"; echo "$SECONDS" > "$T/finished" ) > "$tmp/$s.log" 2>&1 &
done; wait
for s in "$@"; do
  if [ -e "$tmp/$s/finished" ] && [ ! -e "$tmp/$s/failed" ]; then echo "PASS $s ($(grep -c '^  pass' "$tmp/$s.log") checks, $(cat "$tmp/$s/finished") s)"
  else echo "FAIL $s"; cat "$tmp/$s.log"; rc=1; fi
done
echo "logs: $tmp"; exit $rc
