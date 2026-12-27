#!/usr/bin/env bash
# Plays user scenarios without an agent: USER_TEST_CMD (tools/project.conf) on the script each story
# names in `usertest:`. Prints one line per story, plus the output of what fails.
# Usage: tools/user-test.sh <story id>...      those stories
#        tools/user-test.sh --all              every story that has a script
#        tools/user-test.sh --changed <base>   what the work since <base> can have broken: USER_TEST_CORE,
#                                              changed scripts, stories of the tasks finished since then
# Evidence: user/tests/<story>/ (report.txt = output). Exit 0 all pass or nothing to play, 1 otherwise.
# Env: USER_TEST_MAX_S=900 per story.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tools/project.conf
[ -n "${USER_TEST_CMD:-}" ] && [ "$USER_TEST_CMD" != none ] || { echo "user tests: no USER_TEST_CMD in tools/project.conf"; exit 0; }
field() { sed -n "s/^$1:[[:space:]]*//p" "$2" 2>/dev/null | head -1 | sed 's/[[:space:]]*#.*//; s/[[:space:]]*$//; s/^"\(.*\)"$/\1/'; }
all_stories() { local f; for f in tasks/stories/S*.md; do [ -e "$f" ] && field id "$f"; done; }
changed_stories() {
  local files f s
  files=$(git diff --name-only --diff-filter=d "$1" --; git ls-files --others --exclude-standard)
  printf '%s\n' ${USER_TEST_CORE:-}
  for f in $(printf '%s\n' "$files" | grep -E '^tasks/done/.*\.md$'); do field story "$f"; done
  for s in $(all_stories); do printf '%s\n' "$files" | grep -xF -- "$(field usertest "tasks/stories/$s.md")" >/dev/null && echo "$s"; done
}
strict=1
case ${1:-} in
  --all) list=$(all_stories); strict="" ;;
  --changed) list=$(changed_stories "${2:?--changed needs a commit}"); strict="" ;;
  ""|-*) sed -n '2,10p' "$0"; exit 2 ;;
  *) list="$*" ;;
esac
# One at a time over all worktrees: products share ports, windows and databases.
lock=$(cd "$(git rev-parse --git-common-dir)" && pwd)/agent-user-test.lock; mine=""
trap '[ -z "$mine" ] || rm -f "$lock"' EXIT; trap 'exit 1' INT TERM
take_lock() {
  local i p; for i in $(seq 360); do
    if ( set -C; echo $$ > "$lock" ) 2>/dev/null; then mine=1; return 0; fi
    p=$(cat "$lock" 2>/dev/null); if [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null; then rm -f "$lock"; continue; fi
    sleep 5
  done; echo "user tests: another run holds $lock for 30 min"; exit 1
}
rc=0
for s in $(printf '%s\n' $list | awk 'NF && !seen[$0]++'); do
  script=$(field usertest "tasks/stories/$s.md")
  if [ ! -f "$script" ]; then   # played by hand, or its last task has yet to write it
    [ -z "$strict" ] || echo "user test $s: no script (${script:-no story file}), the user-tester plays it by hand"; continue
  fi
  [ -n "$mine" ] || take_lock
  out="user/tests/$s"; mkdir -p "$out"; rm -f "$out/report.txt"   # a crash must not leave the last report behind
  limit=""; command -v timeout >/dev/null && limit="timeout ${USER_TEST_MAX_S:-900}"
  if $limit bash -c "$USER_TEST_CMD" _ "$script" "$out" > "$out/report.txt" 2>&1 < /dev/null; then echo "user test $s: PASS"
  else echo "user test $s: FAIL (exit $?, $out/)"; tail -20 "$out/report.txt" | cut -c1-300; rc=1; fi
done
exit "$rc"
