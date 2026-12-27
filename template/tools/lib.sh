#!/usr/bin/env bash
# Shared helpers of run-tasks.sh (orchestrator + the lane `claude`), run-lane.sh (every lane with its
# own worktree), lanes.sh and doctor.sh. Works with bash 3.2+ (macOS), Linux and Git Bash.
# State, never committed and shared by all worktrees: <git dir>/agent-lanes/
#   claims/<ID>   lane that owns the task      refused/<ID>  engine that gave it up
#   <lane>.pid    running loop                 tries-<ID>    unfinished sessions (retry ladder)
#   stop-all      every lane exits after its task
#   refs/lanes/<lane>-ready  last commit of a worktree lane that passed the gate; the orchestrator merges it
# Stop files in the main checkout: STOP (everything, once), STOP_<LANE> (that lane, until removed).

# Task files move between folders on every branch. Git's directory-rename detection would then also
# "move" the other side's new tasks: never infer that.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=merge.directoryRenames GIT_CONFIG_VALUE_0=false
COMMON=$(cd "$(git rev-parse --git-common-dir)" 2>/dev/null && pwd) || { echo "not a git repository"; exit 1; }
MAIN=$(dirname "$COMMON"); STATE=$COMMON/agent-lanes
mkdir -p "$STATE/claims" "$STATE/refused" "$MAIN/logs"
[ -r tools/project.conf ] && . tools/project.conf
LANES_CONF=$MAIN/tools/lanes.conf; MODELS_CONF=$MAIN/tools/models.conf
CODEX=${CODEX_BIN:-codex}; LANE=${LANE:-loop}

upper() { printf '%s' "$1" | tr 'a-z-' 'A-Z_'; }
now() { date +%s; }
say() { echo "[$LANE $(date '+%m-%d %H:%M')] $*" | tee -a "$MAIN/logs/$LANE.log"; }
# Desktop notification where the system has one, always a log line. No external services.
notify() {
  say "NOTIFY: $1"
  [ "${NOTIFY:-1}" = 1 ] || return 0
  local m; m=$(printf '%s' "$1" | tr -d "\"'\`\$\\\\")
  if command -v powershell.exe >/dev/null; then
    powershell.exe -NoProfile -WindowStyle Hidden -Command "Add-Type -AssemblyName System.Windows.Forms;
      \$n=New-Object System.Windows.Forms.NotifyIcon; \$n.Icon=[System.Drawing.SystemIcons]::Information;
      \$n.Visible=\$true; \$n.ShowBalloonTip(10000,'Agent loop','$m','Info'); Start-Sleep 11; \$n.Dispose()" >/dev/null 2>&1 &
  elif command -v osascript >/dev/null; then osascript -e "display notification \"$m\" with title \"Agent loop\"" >/dev/null 2>&1 &
  elif command -v notify-send >/dev/null; then notify-send "Agent loop" "$m" >/dev/null 2>&1 & fi
  return 0
}
notified=" "
notify_once() { case "$notified" in *" $1 "*) return 0;; esac; notified="$notified$1 "; notify "$2"; }
nap() { sleep "$1" & wait $!; }   # interruptible by traps
# Never commits a half-done merge: conflict markers must not enter the history.
commit_all() {
  if git rev-parse -q --verify MERGE_HEAD >/dev/null; then git merge --abort; return 1; fi
  git add -A && git commit -qm "$1" >/dev/null 2>&1
}

# --- lanes ---
_lane_field() { awk -v l="$1" -v f="$2" '{ sub(/\r$/, ""); sub(/#.*/, "") } $1 == l && NF >= 2 { print (f <= NF ? $f : "-"); exit }' "$LANES_CONF"; }
lanes_all() { awk '{ sub(/\r$/, ""); sub(/#.*/, "") } NF >= 2 { print $1 }' "$LANES_CONF"; }
# Lanes with a worktree of their own: all but `claude`, which works in the main checkout.
wt_lanes() { awk '{ sub(/\r$/, ""); sub(/#.*/, "") } NF >= 2 && $1 != "claude" { print $1 }' "$LANES_CONF"; }
lane_engine() { _lane_field "$1" 2; }
lane_wt() { echo "$MAIN-$1"; }
lane_running() { local p; p=$(cat "$STATE/$1.pid" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }
lane_off() { [ -e "$MAIN/STOP_$(upper "$1")" ]; }
lane_stopped() { [ -e "$MAIN/STOP" ] || [ -e "$STATE/stop-all" ] || lane_off "$1"; }
codex_ready() { command -v "$CODEX" >/dev/null && "$CODEX" login status >/dev/null 2>&1; }

# Builtins instead of cat/ls/wc: these run for every task on every poll, and forks are slow on Windows.
_first() { local x=""; [ -e "$1" ] && read -r x < "$1"; echo "$x"; }
claim_owner() { _first "$STATE/claims/$1"; }
claim() { [ "$(claim_owner "$1")" = "$2" ] && return 0; ( set -C; echo "$2" > "$STATE/claims/$1" ) 2>/dev/null; }
unclaim() { rm -f "${STATE:?}/claims/${1:?}"; }
refused_by() { [ -e "$STATE/refused/$1" ] && [ "$(_first "$STATE/refused/$1")" = "$2" ]; }
has_task() { set -- "tasks/$1/$2"-*.md; [ -e "$1" ]; }   # has_task <folder> <id>
count_tasks() { set -- "tasks/$1"/M*.md; if [ -e "$1" ]; then echo $#; else echo 0; fi; }
# Claims and refusals of tasks that left todo. Only from the main checkout: a lane may lag behind.
prune_claims() {
  local c i; for c in "$STATE"/claims/* "$STATE"/refused/*; do
    [ -e "$c" ] || continue; i=${c##*/}; has_task todo "$i" || { [ "${c%/*}" = "$STATE/refused" ] && has_task blocked "$i"; } || rm -f "$c"
  done
}

# --- tasks ---
# One row per task file: id|file|size|type|area|lane|prio|model|effort|needs|depends|scope|title
task_table() {
  set -- "tasks/${1:-todo}"/M*.md; [ -e "$1" ] || return 0
  awk '
    function add(k, x) { gsub(/["\047]/, "", x); if (x != "") v[k] = v[k] (v[k] == "" ? "" : ",") x }
    function flush() { if (id != "") print id "|" f "|" v["size"] "|" v["type"] "|" v["area"] "|" v["lane"] "|" v["prio"] "|" v["model"] "|" v["effort"] "|" v["needs"] "|" v["depends"] "|" v["scope"] "|" v["title"] }
    FNR == 1 { flush(); split("", v); n = 0; key = ""; f = FILENAME; sub(/.*\//, "", f)
               id = match(f, /^M[0-9]+-[0-9]+[a-z]?/) ? substr(f, 1, RLENGTH) : "" }
    { sub(/\r$/, "") }
    n < 2 && /^---[ \t]*$/ { n++; next }
    n != 1 { next }
    /^[ \t]*-[ \t]/ { if (key ~ /^(scope|depends|needs)$/) { x = $0; sub(/^[ \t]*-[ \t]*/, "", x); sub(/[ \t]+#.*/, "", x); sub(/[ \t]+$/, "", x); add(key, x) }; next }
    /^[a-z_]+:/ { key = $0; sub(/:.*/, "", key); x = $0; sub(/^[a-z_]+:[ \t]*/, "", x); sub(/(^|[ \t]+)#.*/, "", x); sub(/[ \t]+$/, "", x)
                  if (key == "title") { v[key] = x; next }
                  gsub(/[\[\] \t]/, "", x); m = split(x, a, ","); for (i = 1; i <= m; i++) add(key, a[i]) }
    END { flush() }' "$@"
}
# sel_match "<comma selectors>" "<tags>": `*` all, `x` must match a tag, `-x` excludes.
sel_match() ( set -f; pos=0; hit=0
  for s in ${1//,/ }; do case $s in
    -?*) case " $2 " in *" ${s#-} "*) exit 1;; esac ;;
    '*'|-) ;;
    *) pos=1; case " $2 " in *" $s "*) hit=1;; esac ;;
  esac; done
  [ "$pos" = 0 ] || [ "$hit" = 1 ] )
# True if two comma lists of paths overlap: same path, or one lies inside the other.
paths_overlap() ( set -f
  for a in ${1//,/ }; do
    for s in ${SHARED_PATHS:-}; do case $a in $s) continue 2;; esac; done
    a=${a%%\**}; a=${a%/}
    for b in ${2//,/ }; do b=${b%%\**}; b=${b%/}
      case "$a/" in "$b/"*) exit 0;; esac; case "$b/" in "$a/"*) exit 0;; esac
    done
  done; exit 1 )
# Best ready task for a lane (cwd = its tree): its own claimed task first, then by `prio:`, number of
# tasks waiting for it, the lane's `prefers`, lowest id. Prints the file name. ANY=1: ignore the lane.
ready_task() {
  local lane=$1 engine takes prefers table busy="" best="" bestkey=-1 key o d ok n
  local id file size type area pin prio model effort needs depends scope title
  engine=$(lane_engine "$lane"); takes=$(_lane_field "$lane" 3); prefers=$(_lane_field "$lane" 4); table=$(task_table)
  [ -n "$table" ] || return 1
  while IFS='|' read -r id file size type area pin prio model effort needs depends scope title; do
    o=$(claim_owner "$id"); [ -n "$o" ] || continue
    [ "$o" = "$lane" ] && { echo "$file"; return 0; }
    busy="$busy,$scope"
  done <<< "$table"
  while IFS='|' read -r id file size type area pin prio model effort needs depends scope title; do
    [ -z "$(claim_owner "$id")" ] || continue
    ok=1; for d in ${depends//,/ }; do has_task done "$d" || ok=0; done; [ "$ok" = 1 ] || continue
    if [ -z "${ANY:-}" ]; then
      refused_by "$id" "$engine" && continue
      # a pin binds until the pinned engine has refused the task
      if [ -n "$pin" ] && [ "$pin" != "$lane" ] && [ "$pin" != "$engine" ] && ! refused_by "$id" "$pin"; then continue; fi
      sel_match "$takes" "$area $type ${needs//,/ }" || { [ "$pin" = "$lane" ] || continue; }
      paths_overlap "$scope" "${busy#,}" && continue
    fi
    n=$(printf '%s\n' "$table" | awk -F'|' -v i="$id" 'index("," $11 ",", "," i ",") { n++ } END { print n + 0 }')
    case $prio in high) key=2000;; low) key=0;; *) key=1000;; esac
    key=$((key + (n > 9 ? 9 : n) * 10))
    [ "$prefers" != - ] && sel_match "$prefers" "$area $type ${needs//,/ }" && key=$((key + 15))
    [ "$key" -gt "$bestkey" ] && { best=$file; bestkey=$key; }
  done <<< "$table"
  [ -n "$best" ] && echo "$best"
}
task_id() { printf '%s' "$1" | grep -oE '^M[0-9]+-[0-9]+[a-z]?'; }
milestone() { sed -n 's/^Current milestone: \*\*\(M[0-9]*\)\*\*.*/\1/p' docs/STATUS.md | head -1; }

# --- models ---
# tier <task file>  or  tier @<row>: T_SIZE T_CM T_CE (Claude) T_XM T_XE (Codex) T_PTS T_TURNS T_TITLE
tier() {
  local row id file type="" area="" model="" effort="" pin prio needs depends scope keys key k a b c d p t
  T_SIZE=M T_CM=sonnet T_CE=medium T_XM=- T_XE=medium T_PTS=3 T_TURNS=120 T_TITLE=""
  case $1 in
    @*) keys=${1#@} ;;
    *) row=$(task_table "${2:-todo}" | awk -F'|' -v f="$1" '$2 == f')
       IFS='|' read -r id file T_SIZE type area pin prio model effort needs depends scope T_TITLE <<< "$row"
       T_SIZE=${T_SIZE:-M}; keys="$T_SIZE $area $type" ;;
  esac
  for key in $keys; do
    while read -r k a b c d p t; do
      [ "$k" = "$key" ] || continue
      [ "$a" = = ] || T_CM=$a; [ "$b" = = ] || T_CE=$b; [ "$c" = = ] || T_XM=$c; [ "$d" = = ] || T_XE=$d
      [ "$p" = = ] || T_PTS=$p; [ "$t" = = ] || T_TURNS=$t
    done < <(sed 's/\r$//; s/#.*//' "$MODELS_CONF")
  done
  [ -n "$model" ] && T_CM=$model; [ -n "$effort" ] && { T_CE=$effort; T_XE=$effort; }
  case $1 in @*) return 0;; esac   # MODEL/EFFORT force worker tasks only
  [ -n "${MODEL:-}" ] && T_CM=$MODEL; [ -n "${EFFORT:-}" ] && T_CE=$EFFORT; return 0
}
model_up() { case $1 in haiku) echo sonnet;; sonnet) echo opus;; *) echo "$1";; esac; }

# --- records: logs/tasks.tsv, one row per agent run (tools/lanes.sh report) ---
# USE_TURNS USE_IN (cache included) USE_OUT USE_USD of a session log. `modelUsage` covers subagents and
# every turn of the session; `usage` holds only the last turn of the main agent (old CLIs have no other).
usage_claude() {
  read -r USE_TURNS USE_IN USE_OUT USE_USD <<< "$(awk '
    function sum(k, s, x, t) { s = all; t = 0; while (match(s, "\"" k "\": ?[0-9]+")) { x = substr(s, RSTART, RLENGTH); sub(/.*:/, "", x); t += x; if (first) break; s = substr(s, RSTART + RLENGTH) }; return t }
    { all = all $0 }
    END { i = sum("inputTokens") + sum("cacheCreationInputTokens") + sum("cacheReadInputTokens"); o = sum("outputTokens"); first = 1
          if (i + o == 0) { i = sum("input_tokens") + sum("cache_creation_input_tokens") + sum("cache_read_input_tokens"); o = sum("output_tokens") }
          c = 0; if (match(all, /"total_cost_usd": ?[0-9.]+/)) { c = substr(all, RSTART, RLENGTH); sub(/.*:/, "", c) }
          printf "%d %.0f %.0f %.4f", sum("num_turns"), i, o, c }' "$1")"
}
# Totals of one task over several sessions: SUM_IN SUM_OUT SUM_USD. A resumed session reports itself
# from its beginning, so its figures replace the earlier ones instead of being added to them.
sum_reset() { SUM_IN=0 SUM_OUT=0 SUM_USD=0; }
sum_add() {   # sum_add [resumed]
  if [ "${1:-}" = resumed ] && [ "$USE_OUT" -ge "$SUM_OUT" ] && [ "$USE_IN" -ge "$SUM_IN" ]; then SUM_IN=$USE_IN SUM_OUT=$USE_OUT SUM_USD=$USE_USD
  else SUM_IN=$((SUM_IN + USE_IN)); SUM_OUT=$((SUM_OUT + USE_OUT)); SUM_USD=$(awk -v a="$SUM_USD" -v b="$USE_USD" 'BEGIN { printf "%.4f", a + b }'); fi
}
sum_use() { USE_IN=$SUM_IN USE_OUT=$SUM_OUT USE_USD=$SUM_USD; }
usage_codex() {   # Codex prints one total; tools/meter.mjs has the details
  USE_TURNS=0 USE_OUT=0 USE_USD=0; USE_IN=$(grep -a -A1 -i 'tokens used' "$1" 2>/dev/null | tail -2 | tr -dc '0-9\n' | grep . | tail -1); USE_IN=${USE_IN:-0}
}
record() {   # record <id> <result> <seconds> <model> <effort>
  local f="$MAIN/logs/tasks.tsv"
  [ -e "$f" ] || printf 'date\tlane\ttask\tsize\tmodel\teffort\tresult\tmin\tturns\ttok_in\ttok_out\tusd\n' > "$f"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%F)" "${LANE/#loop/claude}" "$1" "$T_SIZE" "$4" "$5" "$2" \
    "$((($3 + 30) / 60))" "$USE_TURNS" "$USE_IN" "$USE_OUT" "$USE_USD" >> "$f"
}

# --- owner inbox ---
OWNER_FILES="docs/DECISIONS_NEEDED.md docs/OPEN_QUESTIONS.md"
# Only the owner's answer files are modified (nothing else in the checkout).
only_owner_files() { ! git status --porcelain | cut -c4- | grep -vxE "${OWNER_FILES// /|}" >/dev/null; }   # not -q, see gate.sh
has_answer() {   # an entry whose **Answer:** line, or the text right after it, is filled in
  awk '{ sub(/\r$/, "") } /^```/ { fence = !fence; p = 0; next } fence { next }
       p && /[^ \t]/ { if ($0 !~ /^(#|<!--)/) f = 1; p = 0 }
       /^\*\*Answer:/ { s = $0; sub(/^\*\*Answer:/, "", s); gsub(/[* \t]/, "", s); if (s != "") f = 1; else p = 1 }
       END { exit !f }' "$1" 2>/dev/null
}
untriaged() { local f; for f in tasks/blocked/M*.md; do [ -e "$f" ] && ! grep -q '^Escalated: D[0-9]' "$f" && echo "${f##*/}"; done; }

# --- processes ---
# Kill a process and its children; on Windows a plain kill leaves the native children running.
kill_tree() {
  local w c; w=$(cat "/proc/$1/winpid" 2>/dev/null)
  if [ -n "$w" ] && command -v taskkill >/dev/null; then taskkill //PID "$w" //T //F >/dev/null 2>&1
  elif command -v pgrep >/dev/null; then for c in $(pgrep -P "$1"); do kill_tree "$c"; done; fi
  kill "$1" 2>/dev/null; return 0
}
# watch_child <minutes> [text]: wait for $child, kill it after that long (0 = never). Meanwhile on_tick
# runs every 30 s, if the caller has one, and <text> goes to the log every 5 min. Returns its exit code.
watch_child() {
  local t0 tick say_at t rc step; t0=$(now); tick=$((t0 + ${TICK:-30})); say_at=$((t0 + 300))
  while kill -0 "$child" 2>/dev/null; do
    nap "${POLL:-3}"; t=$(now)
    if [ "$1" -gt 0 ] && [ "$t" -ge $((t0 + $1 * 60)) ]; then say "session over $1 min -> stopped, work kept as WIP"; kill_tree "$child"; break; fi
    if [ "$t" -ge "$tick" ]; then tick=$((t + ${TICK:-30})); if declare -F on_tick >/dev/null; then on_tick; fi; fi
    if [ -n "${2:-}" ] && [ "$t" -ge "$say_at" ]; then
      say_at=$((t + 300)); step=$(_first "$STATE/gate-$LANE.step"); say "$2, $(( (t - t0) / 60 )) min${step:+, now: $step}"
    fi
  done
  wait "$child" 2>/dev/null; rc=$?; child=""; return $rc
}
# run_gate <base> <id>: tools/gate.sh as a child, so that lanes are started and watched meanwhile and
# Ctrl+C stops it. Output in GATE_OUT. Never call it in $(...): `child` would be lost to the traps.
run_gate() {
  local out="$STATE/gate-$LANE.out" step="$STATE/gate-$LANE.step" rc
  GATE_STEP_FILE=$step tools/gate.sh "$1" > "$out" 2>&1 < /dev/null & child=$!
  watch_child 0 "GATE  $2 still running"; rc=$?
  GATE_OUT=$(cat "$out" 2>/dev/null); rm -f "$out" "$step"; return $rc
}
# True when less than MIN_FREE_GB (tools/project.conf) is free where this checkout lives. Sets FREE_GB.
disk_low() {
  [ "${MIN_FREE_GB:-0}" -gt 0 ] || return 1
  FREE_GB=$(df -Pk . 2>/dev/null | awk 'NR > 1 { for (i = 2; i <= NF; i++) if ($i ~ /^[0-9]+%$/) { print int($(i - 1) / 1048576); exit } }')
  [ -n "$FREE_GB" ] && [ "$FREE_GB" -lt "$MIN_FREE_GB" ]
}

# --- Claude sessions ---
# session <log> <model> <effort> <turns> <prompt> [extra args]. Returns 9 on a usage limit.
session() {
  local log=$1 m=$2 e=$3 t=$4 p=$5; shift 5
  # Git Bash rewrites a leading "/" into a Windows path; "//" arrives as "/".
  case $(uname -s) in MINGW*|MSYS*) case $p in /*) p="/$p";; esac;; esac
  [ "$LANE" != loop ] || touch "$STATE/in-session"
  "${CLAUDE_BIN:-claude}" -p "$p" --model "$m" --effort "$e" --max-turns "$t" --strict-mcp-config \
    --permission-mode dontAsk --output-format json "$@" > "$log" 2>&1 < /dev/null &
  child=$!; watch_child "${TASK_MAX_MIN:-120}"
  [ "$LANE" != loop ] || rm -f "${STATE:?}/in-session"
  usage_claude "$log"
  if limit_hit "$log"; then return 9; fi; limit_waits=0; return 0
}
# Only an error result counts: a task may well talk about rate limits.
limit_hit() {
  grep -qE '"is_error": ?false' "$1" && return 1
  grep -qiE 'usage limit|hit your .*limit|rate.?limit|limit reached|out of extra usage' "$1"
}
# claude_model <task id>: T_CM/T_CE raised by the retry ladder: every unfinished session, one model up.
claude_model() {
  TRIES=$(_first "$STATE/tries-$1"); TRIES=${TRIES:-0}
  [ "$TRIES" -gt 0 ] && [ -z "${MODEL:-}" ] || return 0
  T_CM=$(model_up "$T_CM"); [ "$TRIES" -gt 1 ] && T_CM=$(model_up "$T_CM"); T_CE=high
}
# fix_session <id> <log prefix> <pass>: the session that did the task, with its context, gets the red gate.
fix_session() {
  local sid rc; sid=$(grep -oE '"session_id": ?"[^"]+' "$2.json" | head -1 | sed 's/.*"//')
  session "$2-fix$3.json" "$T_CM" "$T_CE" 80 "The full gate of task $1 is red. Fix the cause (never weaken or skip a test), run the failing check, commit, stop. Output:
$GATE_OUT" ${sid:+--resume "$sid"}; rc=$?
  sum_add ${sid:+resumed}; return $rc
}
# Usage-limit waits, so that tools/meter.mjs can tell them from work: start and end, epoch seconds.
log_wait() { printf '%s\t%s\t%s\n' "$1" "$(now)" "$LANE" >> "$MAIN/logs/waits.tsv"; }

# --- merges ---
# resolve_merge <ref>: the open merge of <ref> stopped on conflicts. One session (row `merge` of
# models.conf) resolves them and says so, this script commits. Used in both directions: lane ->
# milestone branch and back. One try per merged commit. Returns 1 with the merge still open: abort it.
resolve_merge() {
  local ref=$1 sha files f log rc ok=1 extra owner t0=$SECONDS
  local T_SIZE T_CM T_CE T_XM T_XE T_PTS T_TURNS T_TITLE USE_TURNS USE_IN USE_OUT USE_USD
  sha=$(git rev-parse --short "$ref"); [ ! -e "$STATE/conflict-$LANE-$sha" ] || return 1
  files=$(git diff --name-only --diff-filter=U); [ -n "$files" ] || return 1
  for f in $files; do grep -q '^<<<<<<< ' "$f" 2>/dev/null || return 1; done   # deleted or renamed: by hand
  : > "$STATE/conflict-$LANE-$sha"; tier @merge; T_SIZE=-
  log="$MAIN/logs/$(date +%Y%m%d-%H%M%S)-merge-$LANE.json"
  say "merge of $ref conflicts in: $(echo $files) -> $T_CM resolves it"
  session "$log" "$T_CM" "$T_CE" "$T_TURNS" "A git merge of '$ref' ($(git log -1 --format=%s "$ref")) into $(git rev-parse --abbrev-ref HEAD) stopped with conflict markers in: $(echo $files)
Resolve every conflict so that the changes and the intent of both sides are kept; never drop a feature, a check or a test of either side. Where the intent is unclear read the task files both sides worked on.
- Task files: keep the Progress and Blocked notes of both sides. docs/STATUS.md, docs/JOURNAL.md: keep every entry of both sides.
- Look for breakage without a marker too: counters and lists both sides extended, signatures one side changed, expected values in tests. You may fix such files; edit nothing else outside the conflicted files and create no files.
- Then run the tests of the modules concerned. What was red on one side before the merge is not yours: say so.
- Run no git command that changes anything; the script commits.
When everything is resolved and those tests are green, end your answer with the word MERGE-RESOLVED. If you are not sure that both intents survive, do not write that word; say what is unclear."; rc=$?
  record merge ran $((SECONDS - t0)) "$T_CM" "$T_CE"
  [ "$rc" != 9 ] || rm -f "${STATE:?}/conflict-${LANE:?}-${sha:?}"   # again after the limit
  grep -qE 'MERGE-RESOLVED(\\n|[^A-Za-z"])*"' "$log" || ok=0          # the answer must end with it
  for f in $files; do if grep -qE '^(<<<<<<<|>>>>>>>) ' "$f" 2>/dev/null; then ok=0; fi; done
  owner=$(printf '%s\n' $OWNER_FILES)   # the owner may be typing answers there right now
  extra=$(git diff --name-only | sort -u | grep -vxF -e "$files" -e "$owner")
  if [ "$ok" = 1 ] && git add -- $files $extra && git commit -q --no-edit >/dev/null 2>&1; then
    say "MERGE $ref: conflict resolved${extra:+; also fixed: $(echo $extra)}"; return 0
  fi
  if [ -n "$extra" ]; then git diff -- $extra > "${log%.json}.patch"; git restore -- $extra; fi   # or the abort refuses
  say "merge of $ref not resolved, see $log"; return 1
}
