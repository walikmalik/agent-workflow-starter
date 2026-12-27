#!/usr/bin/env bash
# One worktree lane of tools/lanes.conf: works on tasks in parallel in ../<repo>-<lane> on branch
# lane/<lane>. Engine gpt = the Codex CLI on its own quota, engine claude = Claude sessions as in the main
# checkout. It never touches the milestone branch: work that passed the gate is published as
# refs/lanes/<lane>-ready and merged by tools/run-tasks.sh.
# Usage: tools/run-lane.sh [lane=gpt] [max_tasks=0]     normally started by tools/run-tasks.sh
# Stop:  tools/lanes.sh stop <lane>.    gpt needs `codex` on PATH and `codex login`.
# Env:   GPT_MODEL= GPT_EFFORT=  force them (else tools/models.conf)   GPT_NETWORK=0  1 = network in the sandbox
#        GPT_TIMEOUT_MIN=90      one Codex run                          GPT_IMAGES=0   1 = image generation tool
#        GPT_WIN_SANDBOX=unelevated  (Windows only: unelevated | elevated)
#        MODEL= EFFORT= TASK_MAX_MIN= GATE_FIX_PASSES=   claude lanes: as in tools/run-tasks.sh
# Unfinished twice: a gpt lane hands the task to Claude, a claude lane parks it for triage. So no lane
# stalls the queue.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
LANE=${1:-gpt}; MAX=${2:-0}
. tools/lib.sh
ENGINE=$(lane_engine "$LANE")
[ "$LANE" != claude ] && { [ "$ENGINE" = gpt ] || [ "$ENGINE" = claude ]; } || { echo "'$LANE' is no worktree lane in tools/lanes.conf"; exit 2; }
lane_running "$LANE" && { echo "$LANE already runs"; exit 0; }
lane_stopped "$LANE" && { echo "$LANE is switched off (tools/lanes.sh start $LANE)"; exit 0; }
[ "$ENGINE" = claude ] || codex_ready || { echo "Codex is not installed or not logged in: run 'codex login'"; exit 1; }
WT=$(lane_wt "$LANE"); BR=lane/$LANE; READY=refs/lanes/$LANE-ready
base_branch() { git -C "$MAIN" rev-parse --abbrev-ref HEAD; }
if [ ! -e "$WT/.git" ]; then
  git worktree prune
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then git worktree add -q "$WT" "$BR"; else git worktree add -q -b "$BR" "$WT" "$(base_branch)"; fi || exit 1
  say "worktree $WT"
  [ -z "${LANE_SETUP_CMD:-}" ] || (cd "$WT" && bash -c "$LANE_SETUP_CMD") || say "LANE_SETUP_CMD failed"
fi
cd "$WT" || exit 1
echo $$ > "$STATE/$LANE.pid"; child=""; export AGENT_LOOP=1
interrupted() { trap '' INT TERM HUP; [ -n "$child" ] && kill_tree "$child"; commit_all "WIP: $LANE lane interrupted"; say "interrupted: edits kept as WIP on $BR"; exit 130; }
trap 'rm -f "${STATE:?}/${LANE:?}.pid"' EXIT; trap interrupted INT TERM HUP
commit_all "WIP: $LANE lane recovered"
rest() { local i; for i in $(seq $(( ($1 + 9) / 10 ))); do lane_stopped "$LANE" && return 1; nap "${POLL:-10}"; done; }

codex_run() {   # codex_run <prompt> <log prefix>; 9 = usage limit
  local a=() rc m=${GPT_MODEL:-$T_XM}
  [ "$m" = - ] || a+=(-m "$m")
  case $(uname -s) in MINGW*|MSYS*|CYGWIN*) a+=(-c "windows.sandbox=\"${GPT_WIN_SANDBOX:-unelevated}\"");; esac
  [ "${GPT_NETWORK:-0}" = 1 ] && a+=(-c sandbox_workspace_write.network_access=true)
  [ "${GPT_IMAGES:-0}" = 1 ] && a+=(-c features.image_generation=true)
  printf '%s\n' "$1" > "$2-prompt.md"
  "$CODEX" exec --sandbox workspace-write -c approval_policy=never -c model_reasoning_effort="${GPT_EFFORT:-$T_XE}" \
    ${a[@]+"${a[@]}"} -C "$WT" -o "$2-last.txt" - < "$2-prompt.md" > "$2.txt" 2>&1 &
  child=$!; watch_child "${GPT_TIMEOUT_MIN:-90}"; rc=$?; usage_codex "$2.txt"
  [ "$rc" != 0 ] && tail -20 "$2.txt" | grep -iE 'usage limit|rate.?limit|limit reached' >/dev/null && return 9
  return 0
}
sync_base() {
  local b; b=$(base_branch); git merge -q --no-edit "$b" >/dev/null 2>&1 && return 0
  resolve_merge "$b" || { git merge --abort 2>/dev/null; return 1; }
}
# Build output is what fills a disk when every lane has its own: drop this lane's, then wait.
disk_room() {
  disk_low || return 0
  if [ -n "${LANE_CLEAN_CMD:-}" ]; then
    say "only $FREE_GB GB free (MIN_FREE_GB=$MIN_FREE_GB): LANE_CLEAN_CMD"; bash -c "$LANE_CLEAN_CMD" >/dev/null 2>&1
    disk_low || return 0
  fi
  notify_once "disk-$(date +%F)" "Lane $LANE waits: only $FREE_GB GB free, MIN_FREE_GB is $MIN_FREE_GB"; return 1
}
# do_task: first session on $task. fix_task <pass>: the red gate back to the agent. 9 = usage limit.
do_task() {
  local rc
  if [ "$ENGINE" = claude ]; then session "$log.json" "$m" "$e" "$T_TURNS" "/next-task $task"; rc=$?; sum_add; return $rc; fi
  codex_run "You are the \"$LANE\" lane of this repository's agent workflow; read AGENTS.md first. Do exactly one task: tasks/todo/$task
Follow .claude/skills/next-task/SKILL.md steps 2-7 for it, with these differences:
- Run no git commands; the lane script commits. Move task files with a plain file move. Still tick acceptance items and add a line under \"## Progress\" after each.
- There are no subagents: run the tests yourself, keep long output short, check domain facts against their sources yourself.
- Done = every acceptance item holds and the commands in tools/project.conf (format, lint, tests) are green. Then move the task file to tasks/done/ and add the STATUS and JOURNAL entries.
- A design question the docs do not answer: write it under \"## Blocked\", move the file to tasks/blocked/, stop." "$log"; rc=$?; sum_add; return $rc
}
fix_task() {
  local rc
  if [ "$ENGINE" = claude ]; then fix_session "$id" "$log" "$1"; return; fi
  codex_run "You are the \"$LANE\" lane (read AGENTS.md). Task $id was marked done but the gate is red. Fix the cause without git commands and without weakening a test:
$GATE_OUT" "$log-fix$1"; rc=$?; sum_add; return $rc
}
limit_pause() { local t0 rc; t0=$(now); say "LIMIT usage limit: retry in 30 min"; rest 1800; rc=$?; log_wait "$t0"; return $rc; }

say "start: $WT"
n=0
while [ "$MAX" -eq 0 ] || [ "$n" -lt "$MAX" ]; do
  lane_stopped "$LANE" && { say "stopped"; break; }
  disk_room || { rest 900 || break; continue; }
  if ! sync_base; then
    notify_once "base-$LANE" "Lane $LANE cannot merge $(base_branch): retrying every 10 min; resolve it in $WT if it stays"; rest 600 || break; continue
  fi
  task=$(ready_task "$LANE") || { rest "${GPT_IDLE:-60}" || break; continue; }
  id=$(task_id "$task"); fresh=""; [ -z "$(claim_owner "$id")" ] && fresh=1
  claim "$id" "$LANE" || continue
  # The other lane may have finished it since the last sync.
  git cat-file -e "$(base_branch):tasks/todo/$task" 2>/dev/null || { unclaim "$id"; continue; }
  if [ -n "$fresh" ] || [ ! -e "$STATE/base-$id" ]; then git rev-parse HEAD > "$STATE/base-$id"; fi
  base=$(cat "$STATE/base-$id"); n=$((n + 1)); tier "$task"; t0=$SECONDS; title=$T_TITLE; sum_reset
  if [ "$ENGINE" = claude ]; then claude_model "$id"; m=$T_CM; e=$T_CE; passes=${GATE_FIX_PASSES:-2}
  else m=${GPT_MODEL:-$T_XM}; e=${GPT_EFFORT:-$T_XE}; passes=1; fi
  log="$MAIN/logs/$(date +%Y%m%d-%H%M%S)-$LANE-$id"
  say "START $id \"$title\" size $T_SIZE, ${m/#-/default}/$e"
  do_task; rc=$?
  if [ "$rc" = 9 ]; then
    commit_all "WIP $id: usage limit"; sum_use; record "$id" limit $((SECONDS - t0)) "$m" "$e"; n=$((n - 1))
    limit_pause || break; continue
  fi
  if [ "$ENGINE" = gpt ] && grep -q '^sandbox: read-only' "$log.txt"; then
    touch "$MAIN/STOP_$(upper "$LANE")"; notify "Lane $LANE switched off: Codex got a read-only sandbox (GPT_WIN_SANDBOX?), see $log.txt"; break
  fi
  if has_task blocked "$id"; then   # the claim goes when it is merged; after triage Claude takes what gpt blocked
    [ "$ENGINE" = claude ] || echo gpt > "$STATE/refused/$id"
    commit_all "$id: blocked [$LANE]"; git update-ref "$READY" HEAD
    sum_use; record "$id" blocked $((SECONDS - t0)) "$m" "$e"; say "BLOCK $id -> triage"; continue
  fi
  ok=""; pass=0
  while has_task done "$id"; do
    commit_all "WIP $id: $LANE lane"; sync_base || say "base does not merge yet, gate on the lane's own state"
    run_gate "$base" "$id" && { ok=1; break; }
    [ "$pass" -lt "$passes" ] || break
    say "GATE  $id red -> fix pass $((pass + 1)): $(printf '%s\n' "$GATE_OUT" | head -1 | cut -c1-120)"
    fix_task "$pass"; rc=$?
    if [ "$rc" = 9 ]; then limit_pause || break; else pass=$((pass + 1)); fi
  done
  sum_use
  if [ -n "$ok" ]; then
    commit_all "$id: $title [$LANE]" || git commit -q --allow-empty -m "$id: $title [$LANE]"
    git update-ref "$READY" HEAD; rm -f "${STATE:?}/tries-${id:?}" "${STATE:?}/${LANE:?}-tries-${id:?}" "${STATE:?}/base-${id:?}"
    record "$id" done $((SECONDS - t0)) "$m" "$e"; say "DONE  $id \"$title\" ($(( (SECONDS - t0 + 30) / 60 )) min, $(( (USE_IN + USE_OUT) / 1000 ))k tokens)"; continue
  fi
  f=$(ls tasks/done/"$id"-*.md 2>/dev/null | head -1); [ -n "$f" ] && mv "$f" tasks/todo/
  commit_all "WIP $id: $LANE lane, not finished"
  if [ "$rc" = 9 ]; then record "$id" limit $((SECONDS - t0)) "$m" "$e"; break; fi   # stopped during the wait: no failed attempt
  # Claude lanes count in the file the retry ladder reads: the next session runs one model up.
  if [ "$ENGINE" = claude ]; then kf="$STATE/tries-$id"; else kf="$STATE/$LANE-tries-$id"; fi
  k=$(_first "$kf"); k=$((${k:-0} + 1)); echo "$k" > "$kf"
  record "$id" partial $((SECONDS - t0)) "$m" "$e"
  if [ $((k % 2)) = 1 ]; then say "PART  $id not finished, one more try"; continue; fi
  # Twice: clean branch again; the attempt stays as a patch for whoever takes the task next.
  git diff "$base" HEAD > "$log-wip.patch"; git reset -q --hard "$base"; rm -f "${STATE:?}/base-${id:?}"
  f=$(ls tasks/todo/"$id"-*.md 2>/dev/null | head -1)
  if [ "$ENGINE" = gpt ]; then
    echo gpt > "$STATE/refused/$id"; rm -f "${kf:?}"; unclaim "$id"
    say "PART  $id unfinished twice -> Claude takes it (attempt kept in $log-wip.patch)"
  elif [ -n "$f" ]; then
    git mv "$f" tasks/blocked/
    printf '\n## Blocked\n- %s %s: two sessions ended without finishing it (last log: %s.json, attempt: %s-wip.patch). Question: what stops this task? Proposed answer: read the log, then split or clarify it.\n' "$(date +%F)" "$LANE" "$log" "$log" >> "tasks/blocked/${f##*/}"
    commit_all "$id: parked after 2 unfinished sessions [$LANE]"; git update-ref "$READY" HEAD
    say "PART  $id unfinished twice -> triage (attempt kept in $log-wip.patch)"
  fi
done
say "end"
