#!/usr/bin/env bash
# Control and status of the loop. Usage: tools/lanes.sh <command>
#   status                 lanes, tasks in hand, next tasks, progress of the milestone
#   start <lane>|all       switch a lane on (a running loop starts the worktree lanes by itself)
#   stop <lane>|all        finish the current task, then stop; a single lane stays off until `start`
#   kill                   stop everything now; work is kept as WIP commits
#   detach <lane>          give up a lane with a worktree: hand its unfinished task back, remove its worktree
#   report [days=7]        runs, results, minutes, tokens and list-price cost per lane, size and model
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tools/lib.sh
cmd=${1:-status}; lane=${2:-}
case $cmd in start|stop|kill|detach) [ -z "${AGENT_LOOP:-}" ] || { echo "refused inside a loop session"; exit 3; };; esac
need_lane() { [ -n "$lane" ] && [ -n "$(lane_engine "$lane")" ] || { echo "unknown lane '$lane' (have: $(lanes_all | tr '\n' ' '))"; exit 2; }; }
case $cmd in
status)
  lane_running claude && echo "loop: running (pid $(cat "$STATE/claude.pid"))" || echo "loop: stopped"
  for l in $(lanes_all); do
    if lane_off "$l"; then s="off (STOP_$(upper "$l"))"; elif lane_running "$l"; then s=running
    elif [ "$(lane_engine "$l")" = gpt ] && ! codex_ready; then s="unavailable (codex not installed or not logged in)"; else s="on, not running"; fi
    t=""; for c in "$STATE"/claims/*; do [ -e "$c" ] && [ "$(cat "$c")" = "$l" ] && t="$t ${c##*/}"; done
    printf '  %-8s %-7s %s | in hand:%s | next: %s\n' "$l" "$(lane_engine "$l")" "$s" "${t:- -}" "$(ready_task "$l" || echo -)"
  done
  ms=$(milestone); d=0; a=0
  for dir in done todo blocked; do
    while IFS='|' read -r id file _; do
      [ -n "$id" ] && [ "${id%%-*}" = "$ms" ] || continue
      tier "$file" "$dir"; a=$((a + T_PTS)); [ "$dir" = done ] && d=$((d + T_PTS))
    done <<< "$(task_table $dir)"
  done
  echo "milestone ${ms:-none}: $d of $a planned points$(grep -q "^- $ms fully planned" docs/STATUS.md || echo ' (more will be planned)'); todo $(count_tasks todo), blocked $(count_tasks blocked)"
  for f in tasks/blocked/M*.md; do [ -e "$f" ] && echo "  blocked: ${f##*/} $(grep -m1 '^Escalated' "$f" || echo '(triage pending)')"; done; exit 0 ;;
start)
  if [ "$lane" = all ]; then rm -f "${MAIN:?}/STOP"; for l in $(lanes_all); do rm -f "${MAIN:?}/STOP_$(upper "$l")"; done
  else need_lane; rm -f "${MAIN:?}/STOP_$(upper "$lane")"; fi
  echo "on; $(lane_running claude && echo 'the running loop picks it up' || echo 'start the loop: tools/run-tasks.sh')" ;;
stop)
  if [ "$lane" = all ]; then lane_running claude || { echo "the loop is not running"; exit 0; }; touch "$MAIN/STOP"; else need_lane; touch "$MAIN/STOP_$(upper "$lane")"; fi
  echo "requested: stops after the current task" ;;
kill)
  touch "$STATE/stop-all"
  for l in claude $(wt_lanes); do lane_running "$l" && { p=$(cat "$STATE/$l.pid"); kill "$p" 2>/dev/null; echo "stopping $l ($p)"; }; done
  for i in $(seq 20); do r=""; for l in claude $(wt_lanes); do lane_running "$l" && r="$r $l"; done; [ -n "$r" ] || break; sleep 1; done
  [ -z "$r" ] && echo "stopped" || { for l in $r; do kill_tree "$(cat "$STATE/$l.pid")"; done; echo "forced:$r"; } ;;
detach)
  need_lane; [ "$lane" != claude ] || { echo "the lane 'claude' works in this checkout: nothing to detach"; exit 2; }
  lane_running "$lane" && { echo "$lane is running: tools/lanes.sh stop $lane, wait for its end"; exit 1; }
  touch "$MAIN/STOP_$(upper "$lane")"
  for c in "$STATE"/claims/*; do   # tasks finished but not merged yet keep their claim
    [ -e "$c" ] && [ "$(cat "$c")" = "$lane" ] || continue
    id=${c##*/}
    git ls-tree -r --name-only "refs/lanes/$lane-ready" -- tasks/done tasks/blocked 2>/dev/null | grep "/$id-" >/dev/null || { unclaim "$id"; echo "released $id"; }
  done
  wt=$(lane_wt "$lane")
  if [ -e "$wt/.git" ]; then git -C "$wt" add -A; git -C "$wt" commit -qm "WIP: $lane lane detached" 2>/dev/null; git worktree remove "$wt" && echo "worktree removed; branch lane/$lane kept"; fi ;;
report)
  f=$MAIN/logs/tasks.tsv; [ -r "$f" ] || { echo "no runs yet"; exit 0; }
  days=${2:-7}; since=$(date -d "-$days days" +%F 2>/dev/null || date -v "-${days}d" +%F)
  echo "since $since (tok_in includes cached input, which is much cheaper; Codex reports one total and no cost; details: node tools/meter.mjs show)"
  awk -F'\t' -v s="$since" 'NR > 1 && $1 >= s { k = $2 "\t" $4 "\t" $5; n[k]++; if ($7 == "done" || $7 == "ran") d[k]++; m[k] += $8; i[k] += $10; o[k] += $11; u[k] += $12 }
    END { printf "%-8s %-5s %-10s %5s %6s %7s %9s %9s %8s\n", "LANE", "SIZE", "MODEL", "runs", "done", "min", "tok_in", "tok_out", "usd"
          for (k in n) { split(k, x, "\t"); printf "%-8s %-5s %-10s %5d %6d %7d %8dk %8dk %8.2f\n", x[1], x[2], x[3], n[k], d[k], m[k], i[k] / 1000, o[k] / 1000, u[k] } }' "$f" ;;
*) sed -n '2,8p' "$0"; exit 2 ;;
esac
