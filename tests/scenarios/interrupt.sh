export CODEX_LOGGED_OUT=1 EXIT_WHEN_IDLE=1 LIMIT_WAIT_MIN=0; project
echo x > dirty; tools/run-tasks.sh; rc=$?; check "refuses foreign uncommitted changes" '[ $rc = 1 ]'; rm dirty
task M1-001 S src/a "" "" "STUB: limit ok"
task M1-002 S src/b "" "prio: low" "STUB: slow ok"
git add -A; git commit -qm tasks
( for i in $(seq "$LIMIT"); do grep -q M1-002 $STUBLOG && break; sleep 1; done; sleep 2; tools/lanes.sh kill ) &
timeout "$LIMIT" tools/run-tasks.sh; rc=$?; wait
check "killed loop reports it" '[ $rc = 130 ]'
check "usage limit: same task again" '[ "$(grep -c M1-001 $STUBLOG)" -eq 2 ]'
check "work kept as WIP" 'git log -1 --format=%s | grep "^WIP" >/dev/null && [ -z "$(git status --porcelain)" ]'
timeout "$LIMIT" tools/run-tasks.sh 1
check "interrupted task resumed" '[ -e tasks/done/M1-002-a.md ]'
