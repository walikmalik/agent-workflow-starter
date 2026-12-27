export CODEX_LOGGED_OUT=1 EXIT_WHEN_IDLE=1; project
timeout "$LIMIT" tools/run-tasks.sh
check "empty queue is planned, twice" '[ "$(grep -c "opus | /plan milestone=M1 lanes=claude" $STUBLOG)" -eq 2 ]'
check "planned task done" '[ -e tasks/done/M1-090-a.md ]'
check "review after the last package" 'grep -q "opus | /milestone-review" $STUBLOG && [ -e docs/reviews/M1.md ]'
