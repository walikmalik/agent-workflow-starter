project
task M1-001 S src/a "" "type: test" "STUB: ok"
task M1-002 S src/b "" "lane: gpt" "STUB: ok"
task M1-003 S src/c "" "lane: gpt" "CXFAIL
STUB: ok"
task M1-004 S src/d "" "type: decision" "STUB: ok"
git add -A; git commit -qm tasks
( for i in $(seq "$LIMIT"); do [ "$(ls tasks/done/M*.md 2>/dev/null | wc -l)" -ge 4 ] && break; sleep 1; done; touch STOP ) &
timeout "$LIMIT" tools/run-tasks.sh
for i in $(seq 60); do [ -e .git/agent-lanes/gpt.pid ] || break; sleep 1; done
check "all done" '[ "$(ls tasks/done/M*.md | wc -l)" -eq 4 ]'
check "gpt work merged" 'git log --oneline | grep "lane gpt: M1-002" >/dev/null'
check "failed twice on gpt, finished by claude" '[ "$(grep -c "codex.*M1-003" $STUBLOG)" -eq 2 ] && grep -q "sonnet.*M1-003" $STUBLOG'
check "failed attempt left no junk" '[ ! -e src/M1-003.junk ] && ls logs/*M1-003-wip.patch'
check "lane exits on STOP" '[ ! -e .git/agent-lanes/gpt.pid ]'
tools/lanes.sh detach gpt
check "detach removes the worktree" '[ ! -e "$T/app-gpt" ]'
