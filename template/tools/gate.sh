#!/usr/bin/env bash
# The full gate: format, lint, tests from tools/project.conf. Used by the loop (once per finished
# task), the Stop hook of interactive sessions and CI. Prints output only for what fails.
# Usage: tools/gate.sh [base=HEAD~1]   changes since <base>, uncommitted ones included; only docs = green
#        tools/gate.sh --all           always run every step
# With a <base> and a USER_TEST_CMD it also plays the user scenarios the change can have broken
# (tools/user-test.sh --changed); SKIP_USER_TESTS=1 leaves them out.
# Exit 0 green, 1 red or not set up.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tools/project.conf
base=${1:-HEAD~1}; rc=0
if [ "$base" != --all ] && git rev-parse -q --verify "$base^{commit}" >/dev/null; then
  changed=$(git diff --name-only "$base" --; git ls-files --others --exclude-standard)
  if ! printf '%s\n' "$changed" | grep -v '^$' | grep -vE "${GATE_SKIP_RE:-^$}" >/dev/null; then   # not -q: with pipefail an early exit reads as "no match"
    echo "GATE: green (no code changed)"; exit 0
  fi
fi
step() {  # step <name> <command>
  [ "$2" = none ] && return 0
  if [ -z "$2" ]; then echo "GATE: $1 is not set up (tools/project.conf; write 'none' if there is none)"; rc=1; return; fi
  [ -z "${GATE_STEP_FILE:-}" ] || echo "$1" > "$GATE_STEP_FILE"   # the loop shows it in its log
  local out; out=$(bash -c "$2" 2>&1) && return 0
  echo "GATE: $1 red ($2)"; printf '%s\n' "$out" | tail -40; rc=1
}
step format "${FMT_CHECK_CMD:-}"
step lint "${LINT_CMD:-}"
step tests "${TEST_CMD:-}"
if [ "$base" != --all ] && [ -n "${USER_TEST_CMD:-}" ] && [ "$USER_TEST_CMD" != none ] && [ -z "${SKIP_USER_TESTS:-}" ]; then
  step "user tests" "tools/user-test.sh --changed '$base'"
fi
[ "$rc" = 0 ] && echo "GATE: green"
exit "$rc"
