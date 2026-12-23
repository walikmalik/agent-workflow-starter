#!/usr/bin/env bash
# GPT lane: the Codex CLI works on tasks in parallel, on its own quota, in the worktree
# ../<repo>-<lane> on branch lane/<lane>. It never touches the milestone branch: work that passed the
# gate is published as refs/lanes/<lane>-ready and merged by tools/run-tasks.sh.
# Usage: tools/run-codex.sh [lane=gpt] [max_tasks=0]     normally started by tools/run-tasks.sh
# Needs: `codex` on PATH and `codex login`. Stop: tools/lanes.sh stop <lane>.
# Env:   GPT_MODEL= GPT_EFFORT=  force them (else tools/models.conf)   GPT_NETWORK=0  1 = network in the sandbox
#        GPT_TIMEOUT_MIN=90      one Codex run                          GPT_IMAGES=0   1 = image generation tool
#        GPT_WIN_SANDBOX=unelevated  (Windows only: unelevated | elevated)
# A task it does not finish twice is handed to Claude (refused), so the lane never stalls the queue.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
LANE=${1:-gpt}; MAX=${2:-0}
. tools/lib.sh
[ "$(lane_engine "$LANE")" = gpt ] || { echo "'$LANE' is not a gpt lane in tools/lanes.conf"; exit 2; }
lane_running "$LANE" && { echo "$LANE already runs"; exit 0; }
lane_stopped "$LANE" && { echo "$LANE is switched off (tools/lanes.sh start $LANE)"; exit 0; }
codex_ready || { echo "Codex is not installed or not logged in: run 'codex login'"; exit 1; }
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
sync_base() { git merge -q --no-edit "$(base_branch)" >/dev/null 2>&1 || { git merge --abort 2>/dev/null; return 1; }; }

say "start: $WT"
n=0
while [ "$MAX" -eq 0 ] || [ "$n" -lt "$MAX" ]; do
  lane_stopped "$LANE" && { say "stopped"; break; }
  if ! sync_base; then
    notify_once "base-$LANE" "Lane $LANE cannot merge $(base_branch): retrying every 10 min; resolve it in $WT if it stays"; rest 600 || break; continue
  fi
  task=$(ready_task "$LANE") || { rest "${GPT_IDLE:-60}" || break; continue; }
  id=$(task_id "$task"); fresh=""; [ -z "$(claim_owner "$id")" ] && fresh=1
  claim "$id" "$LANE" || continue
  # The other lane may have finished it since the last sync.
  git cat-file -e "$(base_branch):tasks/todo/$task" 2>/dev/null || { unclaim "$id"; continue; }
  if [ -n "$fresh" ] || [ ! -e "$STATE/base-$id" ]; then git rev-parse HEAD > "$STATE/base-$id"; fi
  base=$(cat "$STATE/base-$id"); n=$((n + 1)); tier "$task"; t0=$SECONDS; title=$T_TITLE
  log="$MAIN/logs/$(date +%Y%m%d-%H%M%S)-$LANE-$id"
  say "START $id \"$title\" size $T_SIZE, ${GPT_MODEL:-${T_XM/#-/default}}/${GPT_EFFORT:-$T_XE}"
  codex_run "You are the \"$LANE\" lane of this repository's agent workflow; read AGENTS.md first. Do exactly one task: tasks/todo/$task
Follow .claude/skills/next-task/SKILL.md steps 2-7 for it, with these differences:
- Run no git commands; the lane script commits. Move task files with a plain file move. Still tick acceptance items and add a line under \"## Progress\" after each.
- There are no subagents: run the tests yourself, keep long output short, check domain facts against their sources yourself.
- Done = every acceptance item holds and the commands in tools/project.conf (format, lint, tests) are green. Then move the task file to tasks/done/ and add the STATUS and JOURNAL entries.
- A design question the docs do not answer: write it under \"## Blocked\", move the file to tasks/blocked/, stop." "$log"; rc=$?; tok=$USE_IN
  if [ "$rc" = 9 ]; then
    commit_all "WIP $id: usage limit"; record "$id" limit $((SECONDS - t0)) "$T_XM" "$T_XE"; n=$((n - 1))
    say "LIMIT ChatGPT usage limit: retry in 30 min"; rest 1800 || break; continue
  fi
  if grep -q '^sandbox: read-only' "$log.txt"; then
    touch "$MAIN/STOP_$(upper "$LANE")"; notify "Lane $LANE switched off: Codex got a read-only sandbox (GPT_WIN_SANDBOX?), see $log.txt"; break
  fi
  if has_task blocked "$id"; then   # after triage Claude takes it; the claim goes when it is merged
    echo gpt > "$STATE/refused/$id"; commit_all "$id: blocked [$LANE]"; git update-ref "$READY" HEAD
    record "$id" blocked $((SECONDS - t0)) "$T_XM" "$T_XE"; say "BLOCK $id -> triage"; continue
  fi
  ok=""
  if has_task done "$id"; then
    for pass in 0 1; do
      commit_all "WIP $id: $LANE lane"; sync_base || say "base does not merge yet, gate on the lane's own state"
      errs=$(tools/gate.sh "$base") && { ok=1; break; }
      [ "$pass" = 0 ] || break
      say "GATE  $id red -> fix pass"
      codex_run "You are the \"$LANE\" lane (read AGENTS.md). Task $id was marked done but the gate is red. Fix the cause without git commands and without weakening a test:
$errs" "$log-fix"; tok=$((tok + USE_IN))
    done
  fi
  USE_IN=$tok
  if [ -n "$ok" ]; then
    commit_all "$id: $title [$LANE]" || git commit -q --allow-empty -m "$id: $title [$LANE]"
    git update-ref "$READY" HEAD; rm -f "${STATE:?}/${LANE:?}-tries-${id:?}" "${STATE:?}/base-${id:?}"
    record "$id" done $((SECONDS - t0)) "$T_XM" "$T_XE"; say "DONE  $id \"$title\" ($(( (SECONDS - t0 + 30) / 60 )) min, $((tok / 1000))k tokens)"; continue
  fi
  f=$(ls tasks/done/"$id"-*.md 2>/dev/null | head -1); [ -n "$f" ] && mv "$f" tasks/todo/
  commit_all "WIP $id: $LANE lane, not finished"
  k=$(( $(cat "$STATE/$LANE-tries-$id" 2>/dev/null || echo 0) + 1 )); echo "$k" > "$STATE/$LANE-tries-$id"
  record "$id" partial $((SECONDS - t0)) "$T_XM" "$T_XE"
  if [ "$k" -ge 2 ]; then   # hand it to Claude; the attempt stays as a patch for whoever is curious
    git diff "$base" HEAD > "$log-wip.patch"; git reset -q --hard "$base"
    echo gpt > "$STATE/refused/$id"; rm -f "${STATE:?}/${LANE:?}-tries-${id:?}" "${STATE:?}/base-${id:?}"; unclaim "$id"
    say "PART  $id unfinished twice -> Claude takes it (attempt kept in $log-wip.patch)"
  else say "PART  $id not finished, one more try"; fi
done
say "end"
