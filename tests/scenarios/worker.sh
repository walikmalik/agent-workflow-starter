export CODEX_LOGGED_OUT=1 EXIT_WHEN_IDLE=1; project
task M1-001 S src/a "" "" "STUB: ok"
task M1-002 M src/b "M1-001" "" "STUB: bad"
task M1-003 S src/c "" "prio: low" "STUB: partial ok"
git add -A; git commit -qm tasks
timeout 150 tools/run-tasks.sh 4
check "all done" '[ "$(ls tasks/done/M*.md | wc -l)" -eq 3 ]'
check "red gate goes back to the session" 'grep -q "sonnet | The full gate of task M1-002" $STUBLOG'
check "unfinished task retried one model up" '[ "$(grep M1-003 $STUBLOG | cut -d" " -f1 | tr "\n" " ")" = "sonnet opus " ]'
check "tree clean, on m1" '[ -z "$(git status --porcelain)" ] && [ "$(git rev-parse --abbrev-ref HEAD)" = m1 ]'
check "no claims left" '[ -z "$(ls .git/agent-lanes/claims)" ]'
check "report" 'tools/lanes.sh report | grep opus >/dev/null'
