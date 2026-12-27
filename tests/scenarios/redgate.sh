export CODEX_LOGGED_OUT=1 EXIT_WHEN_IDLE=1 STUB_NOFIX=1; project
task M1-001 S src/a "" "" "STUB: bad bad"; git add -A; git commit -qm tasks
timeout "$LIMIT" tools/run-tasks.sh 2
check "never counted as done" '[ ! -e tasks/done/M1-001-a.md ]'
check "parked for triage with the errors" 'grep -q "## Gate red" tasks/blocked/M1-001-a.md && grep -q "^## Blocked" tasks/blocked/M1-001-a.md'
