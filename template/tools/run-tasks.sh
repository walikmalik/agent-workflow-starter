#!/usr/bin/env bash
# Orchestrator: one fresh headless Claude session per task; triage, planning and milestone reviews in
# between; starts GPT lanes when Codex is logged in and merges their finished work.
# Usage: tools/run-tasks.sh [max_tasks=0]     0 = until stopped. Start it by hand, in its own terminal.
# Stop:  touch STOP          everything finishes its current task and exits
#        touch STOP_CLAUDE   only Claude workers pause (triage, planning, merging go on)
#        touch STOP_GPT      only that GPT lane stops and stays off (tools/lanes.sh start gpt)
#        Ctrl+C              stops at once; the work is kept as a WIP commit and resumed next time
# Env:   MODEL= EFFORT=         force them for every worker task (else tools/models.conf)
#        PUSH=0                 1 = push the milestone branch after every task and open its PR (needs gh)
#        PAUSE_AT_MILESTONE=1   stop after a milestone review, so the owner can try it; 0 = go on
#        GPT_LANE=1             0 = never start GPT lanes
#        GATE_FIX_PASSES=2      how often a session gets a red gate back
#        TASK_MAX_MIN=120       a longer session is stopped (0 = no limit)
#        LIMIT_WAIT_MIN=60      usage limit without a stated reset time; LIMIT_MAX_WAITS=8 in a row
#        EXIT_WHEN_IDLE=0       1 = exit instead of waiting when only the owner can unblock the queue
#        NOTIFY=1               desktop notifications
# Safety: `--permission-mode dontAsk` = only the allowlist in .claude/settings.json runs. Agents only
# commit; this script alone switches branches, merges lanes and (PUSH=1) pushes. It never merges to main.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
MAX=${1:-0}; LANE=loop
case $MAX in *[!0-9]*) sed -n '2,21p' "$0"; exit 2;; esac
. tools/lib.sh
CLAUDE=${CLAUDE_BIN:-claude}; IDLE=${IDLE:-60}
[ "$PWD" = "$(cd "$MAIN" && pwd)" ] || { echo "run it from the main checkout: $MAIN"; exit 1; }
lane_running claude && { echo "already running (pid $(cat "$STATE/claude.pid"))"; exit 0; }
[ -e STOP ] && { echo "STOP file present: delete it to run"; exit 0; }
tools/doctor.sh --quiet || { echo "fix the points above first (tools/doctor.sh)"; exit 1; }
if [ -n "$(git status --porcelain)" ]; then
  if [ -e "$STATE/in-session" ]; then commit_all "WIP: recovered after interruption"; say "recovered the work of an interrupted session"
  elif ! only_owner_files; then echo "uncommitted changes in this checkout: commit or remove them first (the loop commits everything it finds)"; exit 1; fi
fi
rm -f "${STATE:?}/in-session" "${STATE:?}/stop-all"
echo $$ > "$STATE/claude.pid"
export AGENT_LOOP=1   # hooks skip the full gate, lanes.sh refuses changes
child=""; lane_pids=""
cleanup() { rm -f "${STATE:?}/claude.pid"; }
interrupted() {
  trap '' INT TERM HUP
  [ -n "$child" ] && kill_tree "$child"
  local p; for p in $lane_pids; do kill "$p" 2>/dev/null; done
  [ -e "$STATE/in-session" ] && commit_all "WIP: interrupted by owner"
  rm -f "${STATE:?}/in-session"; say "interrupted: work kept as a WIP commit"; exit 130
}
trap cleanup EXIT; trap interrupted INT TERM HUP

# --- one Claude session ---------------------------------------------------------------------------
# session <log> <model> <effort> <turns> <prompt> [extra args]. Returns 9 on a usage limit.
session() {
  local log=$1 m=$2 e=$3 t=$4 p=$5; shift 5
  # Git Bash rewrites a leading "/" into a Windows path; "//" arrives as "/".
  case $(uname -s) in MINGW*|MSYS*) case $p in /*) p="/$p";; esac;; esac
  touch "$STATE/in-session"
  "$CLAUDE" -p "$p" --model "$m" --effort "$e" --max-turns "$t" --strict-mcp-config \
    --permission-mode dontAsk --output-format json "$@" > "$log" 2>&1 < /dev/null &
  child=$!; watch_child "${TASK_MAX_MIN:-120}"
  rm -f "${STATE:?}/in-session"; usage_claude "$log"
  if limit_hit "$log"; then return 9; fi; limit_waits=0; return 0
}
# Only an error result counts: a task may well talk about rate limits.
limit_hit() {
  grep -qE '"is_error": ?false' "$1" && return 1
  grep -qiE 'usage limit|hit your .*limit|rate.?limit|limit reached|out of extra usage' "$1"
}
limit_waits=0
on_limit() {   # sleep until the reset time the CLI states, else LIMIT_WAIT_MIN; 1 = give up
  local s t=""
  limit_waits=$((limit_waits + 1))
  [ "$limit_waits" -le "${LIMIT_MAX_WAITS:-8}" ] || { notify "Usage limit persists, loop stopped"; return 1; }
  s=$(grep -oE 'resets [A-Za-z0-9:, ]+(am|pm)' "$1" | head -1); s=${s#resets }
  [ -n "$s" ] && t=$(date -d "$(printf '%s' "$s" | tr -d ,)" +%s 2>/dev/null)
  if [ -n "$t" ]; then [ "$t" -gt "$(now)" ] || t=$((t + 86400)); t=$((t + 60)); else t=$(( $(now) + ${LIMIT_WAIT_MIN:-60} * 60 )); fi
  say "LIMIT usage limit: waiting $(( (t - $(now) + 59) / 60 )) min (touch STOP to quit)"
  while [ "$(now)" -lt "$t" ]; do nap 20; [ -e STOP ] && return 0; done; return 0
}
stamp() { echo "logs/$(date +%Y%m%d-%H%M%S)"; }

# --- git: this script is the only writer of the milestone branch ------------------------------------
ensure_branch() {
  local ms want; ms=$(milestone); [ -n "$ms" ] || return 1
  want=$(printf '%s' "$ms" | tr M m)
  [ "$(git rev-parse --abbrev-ref HEAD)" = "$want" ] && return 0
  if git rev-parse -q --verify "refs/heads/$want" >/dev/null; then git checkout -q "$want"; else git checkout -q -b "$want"; fi || return 1
  say "branch $want"
}
push() {
  [ "${PUSH:-0}" = 1 ] && git remote get-url origin >/dev/null 2>&1 || return 0
  local b; b=$(git rev-parse --abbrev-ref HEAD)
  git fetch -q origin 2>/dev/null
  if git rev-parse -q --verify "origin/$b" >/dev/null && ! git merge-base --is-ancestor "origin/$b" HEAD; then
    git merge -q --no-edit "origin/$b" >/dev/null 2>&1 || { git merge --abort; notify_once "sync-$(git rev-parse "origin/$b")" "origin/$b conflicts with the local branch: working on locally, not pushing"; return 0; }
  fi
  git push -q -u origin "$b" 2>/dev/null || notify_once "push-$(date +%F)" "Push of $b failed, will retry"
}
open_pr() {   # open_pr <milestone>
  [ "${PUSH:-0}" = 1 ] && command -v gh >/dev/null || return 0
  local b base; b=$(git rev-parse --abbrev-ref HEAD); gh pr view "$b" >/dev/null 2>&1 && return 0
  base=$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name 2>/dev/null)
  gh pr create --base "${base:-main}" --head "$b" --title "$1: $(head -1 "docs/reviews/$1.md" | sed 's/^# *//')" \
    --body-file "docs/reviews/$1.md" >/dev/null && notify "$1: pull request opened"
}
# Answers the owner typed into this checkout are committed here; any other local edit waits for them.
owner_edits() {
  local dirty; dirty=$(git status --porcelain); [ -n "$dirty" ] || return 0
  if only_owner_files; then
    commit_all "owner: answers"; say "committed the owner's answers"; return 0
  fi
  notify_once "dirty-$(printf '%s' "$dirty" | git hash-object --stdin)" "Uncommitted changes in the loop's checkout: commit or remove them, the loop waits"; return 1
}
merge_lanes() {
  local ref lane files f sha
  for ref in $(git for-each-ref --format='%(refname)' 'refs/lanes/*-ready'); do
    git merge-base --is-ancestor "$ref" HEAD && continue
    lane=${ref#refs/lanes/}; lane=${lane%-ready}; sha=$(git rev-parse --short "$ref")
    if git merge -q --no-ff --no-edit -m "lane $lane: $(git log -1 --format=%s "$ref")" "$ref" >/dev/null 2>&1; then
      say "MERGE $lane: $(git log -1 --format=%s "$ref")"; continue
    fi
    files=$(git diff --name-only --diff-filter=U); [ -e "$STATE/conflict-$sha" ] && files=""
    for f in $files; do grep -q '^<<<<<<< ' "$f" 2>/dev/null || files=""; done
    if [ -n "$files" ]; then
      : > "$STATE/conflict-$sha"; say "merge of $lane conflicts in: $(echo $files) -> one session resolves it"
      tier @triage
      session "$(stamp)-merge-$lane.json" "$T_CM" "$T_CE" 30 "A git merge of finished work of lane '$lane' stopped with conflict markers in: $(echo $files). Resolve every conflict in exactly these files so that the intent of both sides is kept and the tests pass. Task files: keep the Progress notes of both sides. Run no git commands; the script commits."
      [ $? = 9 ] && rm -f "${STATE:?}/conflict-${sha:?}"
      if ! grep -lE '^(<<<<<<<|>>>>>>>) ' $files >/dev/null 2>&1 && git add -- $files && git commit -q --no-edit >/dev/null 2>&1; then
        say "MERGE $lane: conflict resolved"; continue
      fi
    fi
    git merge --abort 2>/dev/null
    notify_once "conflict-$sha" "Work of lane $lane does not merge: run 'git merge $ref' and resolve it; everything else goes on"
  done
}

# --- orchestrator sessions ------------------------------------------------------------------------
# role <row of models.conf> <prompt>: 0 = ran, 1 = stop the loop
role() {
  local log rc t0=$SECONDS; log="$(stamp)-$1.json"
  while :; do
    tier "@$1"; say "$1: ${T_CM}/${T_CE}"
    session "$log" "$T_CM" "$T_CE" "$T_TURNS" "$2"; rc=$?
    commit_all "$1: $(milestone)"
    [ "$rc" = 9 ] || break
    on_limit "$log" || return 1; [ -e STOP ] && return 0
  done
  T_SIZE=-; record "$1" ran $((SECONDS - t0)) "$T_CM" "$T_CE"; return 0
}
triage_seen=""
triage() {
  local f answers="" st
  for f in $OWNER_FILES; do has_answer "$f" && answers=1; done
  [ -n "$answers" ] || [ -n "$(untriaged)" ] || return 0
  st=$(cat tasks/blocked/M*.md $OWNER_FILES 2>/dev/null | git hash-object --stdin)
  [ "$st" = "$triage_seen" ] && return 0   # the same state is never triaged twice
  role triage "/triage" || return 1
  triage_seen=$(cat tasks/blocked/M*.md $OWNER_FILES 2>/dev/null | git hash-object --stdin)
  grep -h '^Escalated: D' tasks/blocked/M*.md 2>/dev/null | sort -u | while read -r _ d; do
    [ -e "$STATE/told-$d" ] || { : > "$STATE/told-$d"; notify "Decision needed: $d in docs/DECISIONS_NEEDED.md"; }
  done
  return 0
}
lanes_line() { local l r=claude; for l in $(gpt_lanes); do lane_running "$l" && r="$r,$l"; done; echo "$r"; }
# Queue empty: next batch, or the milestone review once everything is planned.
plan_or_review() {
  local ms=$1
  if ! grep -q "^- $ms fully planned" docs/STATUS.md; then
    role plan "/plan milestone=$ms lanes=$(lanes_line)" || return 1
    [ "$(count_tasks todo)" -gt 0 ] || grep -q "^- $ms fully planned" docs/STATUS.md || {
      notify "The planner wrote no tasks for $ms: see docs/OPEN_QUESTIONS.md and the last logs/*-plan.json"; return 1; }
    return 0
  fi
  role review "/milestone-review" || return 1
  if [ "$(milestone)" != "$ms" ]; then
    push; open_pr "$ms"; notify "$ms finished: docs/reviews/$ms.md"
    [ "${PAUSE_AT_MILESTONE:-1}" = 1 ] && { say "pause: try it, answer the questions, start the loop again"; return 1; }
    if [ -n "$(milestone)" ]; then ensure_branch; return $?; fi
    say "no further milestone"; return 1
  fi
  [ "$(count_tasks todo)" -gt 0 ] || [ -f "docs/reviews/$ms-gate.md" ] || { notify "Review of $ms neither closed it nor wrote fix tasks: see the last logs/*-review.json"; return 1; }
}
starts=0; last_start=0; codex_checked=0; codex_said=0
supervise() {   # start every GPT lane that is on, installed, logged in and not running
  [ "${GPT_LANE:-1}" = 1 ] && [ "$starts" -lt 3 ] || return 0
  local l
  for l in $(gpt_lanes); do
    if lane_running "$l" || lane_stopped "$l"; then continue; fi
    [ $(( $(now) - codex_checked )) -ge 300 ] || continue
    if ! codex_ready; then
      codex_checked=$(now)
      [ "$codex_said" = 1 ] || say "lane $l: Codex not installed or not logged in, Claude does everything ('codex login' adds the lane without a restart)"
      codex_said=1; continue
    fi
    if [ $(( $(now) - last_start )) -lt 180 ]; then starts=$((starts + 1)); else starts=0; fi
    [ "$starts" -ge 3 ] && { notify "Lane $l keeps failing right after its start: see logs/$l.out"; return 0; }
    last_start=$(now); tools/run-codex.sh "$l" >> "logs/$l.out" 2>&1 & lane_pids="$lane_pids $!"
    say "lane $l started (logs/$l.log)"
  done; return 0
}

# --- one worker task ------------------------------------------------------------------------------
work() {   # work <task file>; 1 = stop the loop
  local task=$1 id log m e tries base rc pass errs sid f t0=$SECONDS t_in=0 t_out=0
  id=$(task_id "$task"); claim "$id" claude || return 0
  [ -e "$STATE/base-$id" ] || git rev-parse HEAD > "$STATE/base-$id"; base=$(cat "$STATE/base-$id")
  tier "$task"; m=$T_CM; e=$T_CE; tries=$(cat "$STATE/tries-$id" 2>/dev/null || echo 0)
  [ "$tries" -gt 0 ] && [ -z "${MODEL:-}" ] && { m=$(model_up "$m"); [ "$tries" -gt 1 ] && m=$(model_up "$m"); e=high; }
  log="$(stamp)-$id"; say "START $id \"$T_TITLE\" size $T_SIZE, $m/$e$([ "$tries" -gt 0 ] && echo ", attempt $((tries + 1))")"
  session "$log.json" "$m" "$e" "$T_TURNS" "/next-task $task"; rc=$?; t_in=$USE_IN; t_out=$USE_OUT
  if [ "$rc" = 9 ]; then
    commit_all "WIP $id: usage limit"; record "$id" limit $((SECONDS - t0)) "$m" "$e"; on_limit "$log.json"; return $?
  fi
  commit_all "WIP $id: leftovers of the session"
  # One full gate per finished task. Red: the same session, which still has the context, fixes it.
  if has_task done "$id"; then
    pass=0
    until errs=$(tools/gate.sh "$base"); do
      [ "$pass" -lt "${GATE_FIX_PASSES:-2}" ] || {
        f=$(ls tasks/done/"$id"-*.md | head -1); git mv "$f" tasks/todo/
        printf '\n## Gate red (%s)\nFix this first. STATUS and JOURNAL already have an entry: correct it, do not add another.\n```\n%s\n```\n' "$(date +%F)" "$(printf '%s\n' "$errs" | tail -40)" >> "tasks/todo/${f##*/}"
        commit_all "WIP $id: gate red, back to todo"; break; }
      sid=$(grep -oE '"session_id": ?"[^"]+' "$log.json" | head -1 | sed 's/.*"//')
      say "GATE  $id red -> fix pass $((pass + 1))"
      session "$log-fix$pass.json" "$m" "$e" 80 "The full gate of task $id is red. Fix the cause (never weaken or skip a test), run the failing check, commit, stop. Output:
$errs" ${sid:+--resume "$sid"}; rc=$?
      t_in=$((t_in + USE_IN)); t_out=$((t_out + USE_OUT)); commit_all "$id: gate fix"
      if [ "$rc" = 9 ]; then on_limit "$log-fix$pass.json" || return 1; [ -e STOP ] && return 0; else pass=$((pass + 1)); fi
    done
  fi
  USE_IN=$t_in; USE_OUT=$t_out
  if has_task done "$id"; then
    rm -f "${STATE:?}/tries-${id:?}" "${STATE:?}/base-${id:?}"; unclaim "$id"
    record "$id" done $((SECONDS - t0)) "$m" "$e"
    notify "$id done: $T_TITLE ($(( (SECONDS - t0 + 30) / 60 )) min, $((t_in / 1000))k in / $((t_out / 1000))k out)"
  elif has_task blocked "$id"; then
    unclaim "$id"; record "$id" blocked $((SECONDS - t0)) "$m" "$e"; say "BLOCK $id -> triage"
  else
    tries=$((tries + 1)); echo "$tries" > "$STATE/tries-$id"; record "$id" partial $((SECONDS - t0)) "$m" "$e"
    say "PART  $id not finished (attempt $tries); see $log.json$(grep -qE '"permission_denials": ?\[\{' "$log.json" && echo ' - a command was denied, check .claude/settings.json')"
    f=$(ls tasks/todo/"$id"-*.md 2>/dev/null | head -1)
    if [ $((tries % 2)) = 0 ] && [ -n "$f" ]; then   # two in a row: triage splits or clarifies it
      git mv "$f" tasks/blocked/; unclaim "$id"
      printf '\n## Blocked\n- %s loop: two sessions ended without finishing it (last log: %s.json). Question: what stops this task? Proposed answer: read Progress, then split or clarify it.\n' "$(date +%F)" "$log" >> "tasks/blocked/${f##*/}"
      commit_all "$id: parked after 2 unfinished sessions"
    fi
  fi
  return 0
}

# --- loop -----------------------------------------------------------------------------------------
ensure_branch || { echo "docs/STATUS.md needs a line 'Current milestone: **M1**'"; exit 1; }
say "start on $(git rev-parse --abbrev-ref HEAD), max ${MAX/#0/unlimited} tasks"
n=0; idle_said=""
while [ "$MAX" -eq 0 ] || [ "$n" -lt "$MAX" ]; do
  [ -e STOP ] && { rm -f STOP; say "stopped by STOP"; break; }
  if owner_edits; then
    merge_lanes; prune_claims; triage || break; supervise; push
    ms=$(milestone)
    [ -n "$ms" ] || { say "no current milestone in docs/STATUS.md: nothing to do"; break; }
    [ -f "docs/reviews/$ms-gate.md" ] && { notify "$ms does not pass its review: docs/reviews/$ms-gate.md (delete it to go on)"; break; }
    [ -e STOP ] && continue
    if ! lane_off claude && task=$(ready_task claude); then
      idle_said=""; n=$((n + 1)); work "$task" || break; push; continue
    fi
    # Blocked tasks do not stop planning, but the milestone review waits for them.
    if [ "$(count_tasks todo)" = 0 ] && { [ "$(count_tasks blocked)" = 0 ] || ! grep -q "^- $ms fully planned" docs/STATUS.md; }; then
      idle_said=""; plan_or_review "$ms" || break; continue
    fi
  fi
  busy=""; for l in $(gpt_lanes); do lane_running "$l" && busy="$busy $l"; done
  if [ -n "$busy" ]; then why="waiting for lane$busy"
  elif lane_off claude; then why="Claude workers are paused (tools/lanes.sh start claude)"
  elif t=$(ANY=1 ready_task claude); then why="$t is ready but no active lane may take it (lane, needs, tools/lanes.conf)"
  else why="everything left waits for a decision or a blocked task: docs/DECISIONS_NEEDED.md"; fi
  [ "$why" = "$idle_said" ] || { if [ -n "$busy" ]; then say "$why"; else notify "$why"; fi; }; idle_said=$why
  [ "${EXIT_WHEN_IDLE:-0}" = 1 ] && [ -z "$busy" ] && break
  nap "$IDLE"
done
for l in $(gpt_lanes); do lane_running "$l" && { touch "$STATE/stop-all"; say "lane $l finishes its task and exits; the next start merges it (tools/lanes.sh kill = now)"; }; done
say "end. todo $(count_tasks todo), blocked $(count_tasks blocked), done $(count_tasks done)"
