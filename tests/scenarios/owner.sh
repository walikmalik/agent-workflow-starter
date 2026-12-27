export CODEX_LOGGED_OUT=1 EXIT_WHEN_IDLE=1; project
echo '- M1 fully planned 2026-01-01' >> docs/STATUS.md
task M1-001 L src/a "" "" "STUB: block ok"
task M1-002 S src/b "" "prio: low" "STUB: block ok
ESC"
git add -A; git commit -qm tasks
timeout "$LIMIT" tools/run-tasks.sh
check "technical block resolved by triage" '[ -e tasks/done/M1-001-a.md ]'
check "design question waits for the owner" 'grep -q "Escalated: D1" tasks/blocked/M1-002-a.md'
check "milestone not reviewed while blocked" '! grep -q milestone-review $STUBLOG'
sed -i '/^## D1/,$ s/^\*\*Answer:\*\*$/**Answer:** yes/' docs/DECISIONS_NEEDED.md
timeout "$LIMIT" tools/run-tasks.sh
check "answer given while stopped is picked up" '[ -e tasks/done/M1-002-a.md ]'
check "milestone reviewed, next one set" '[ -e docs/reviews/M1.md ] && grep -q "\*\*M2\*\*" docs/STATUS.md'
