# a second Claude agent in its own worktree; the lane `claude` is off, the loop only merges and judges
export CODEX_LOGGED_OUT=1 TICK=2 USER_TEST_BATCH=2; project
echo 'claude2 claude -image -' >> tools/lanes.conf
sed -i "s/^USER_TEST_CMD=.*/USER_TEST_CMD='bash \"\$1\" \"\$2\"'/" tools/project.conf
mkdir -p ut; for s in S1-01 S1-02; do printf -- '---\nid: %s\nusertest: ut/%s.sh\n---\n' $s $s > tasks/stories/$s.md; echo 'echo seen > "$1/shot.txt"' > ut/$s.sh; done
task M1-001 S src/a "" "type: user-test
story: S1-01" "STUB: ok"
task M1-002 S src/b "" "type: user-test
story: S1-02" "STUB: bad"
task M1-003 S src/c "" "prio: low" "STUB: partial partial ok"
git add -A; git commit -qm tasks; touch STOP_CLAUDE
( for i in $(seq "$LIMIT"); do [ "$(ls tasks/done/M*.md 2>/dev/null | wc -l)" -ge 3 ] && [ -e tasks/stories/JUDGED ] && break; sleep 1; done; touch STOP ) &
timeout "$LIMIT" tools/run-tasks.sh
for i in $(seq 60); do [ -e .git/agent-lanes/claude2.pid ] || break; sleep 1; done
check "all done by the worktree lane" '[ "$(ls tasks/done/M*.md | wc -l)" -eq 3 ] && git log --oneline | grep "lane claude2: M1-001" >/dev/null'
check "red gate fixed by the same session" 'grep -q "The full gate of task M1-002" $STUBLOG'
check "unfinished twice: parked, triaged, one model up" '[ "$(grep "next-task M1-003" $STUBLOG | cut -d" " -f1 | tr "\n" " ")" = "sonnet opus opus " ] && ls logs/*M1-003-wip.patch'
check "two stories judged by one session, from evidence" 'grep -q "sonnet | /judge-stories S1-01 S1-02" $STUBLOG && [ -s user/tests/S1-02/shot.txt ] && [ "$(wc -l < tasks/stories/JUDGED)" -eq 2 ]'
check "tree clean" '[ -z "$(git status --porcelain)" ]'
tools/lanes.sh detach claude2; check "detach removes the worktree" '[ ! -e "$T/app-claude2" ]'
