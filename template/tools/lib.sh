#!/usr/bin/env bash
# Shared helpers of run-tasks.sh (orchestrator + Claude lane), run-codex.sh (GPT lanes), lanes.sh
# and doctor.sh. Works with bash 3.2+ (macOS), Linux and Git Bash.
# State, never committed and shared by all worktrees: <git dir>/agent-lanes/
#   claims/<ID>   lane that owns the task      refused/<ID>  engine that gave it up
#   <lane>.pid    running loop                 tries-<ID>    unfinished sessions (retry ladder)
#   stop-all      every lane exits after its task
#   refs/lanes/<lane>-ready  last commit of a GPT lane that passed the gate; the orchestrator merges it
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
gpt_lanes() { awk '{ sub(/\r$/, ""); sub(/#.*/, "") } $2 == "gpt" { print $1 }' "$LANES_CONF"; }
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
               id = match(f, /^M[0-9]+-[0-9]+/) ? substr(f, 1, RLENGTH) : "" }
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
task_id() { printf '%s' "$1" | grep -oE '^M[0-9]+-[0-9]+'; }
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
usage_claude() {   # USE_TURNS USE_IN (cache included) USE_OUT of a session log
  read -r USE_TURNS USE_IN USE_OUT <<< "$(awk '
    function num(k, x) { if (!match(all, "\"" k "\": ?[0-9]+")) return 0; x = substr(all, RSTART, RLENGTH); sub(/.*:/, "", x); return x + 0 }
    { all = all $0 }
    END { printf "%d %d %d", num("num_turns"), num("input_tokens") + num("cache_creation_input_tokens") + num("cache_read_input_tokens"), num("output_tokens") }' "$1")"
}
usage_codex() {   # Codex prints one total
  USE_TURNS=0 USE_OUT=0; USE_IN=$(grep -a -A1 -i 'tokens used' "$1" 2>/dev/null | tail -2 | tr -dc '0-9\n' | grep . | tail -1); USE_IN=${USE_IN:-0}
}
record() {   # record <id> <result> <seconds> <model> <effort>
  local f="$MAIN/logs/tasks.tsv"
  [ -e "$f" ] || printf 'date\tlane\ttask\tsize\tmodel\teffort\tresult\tmin\tturns\ttok_in\ttok_out\n' > "$f"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%F)" "${LANE/#loop/claude}" "$1" "$T_SIZE" "$4" "$5" "$2" \
    "$((($3 + 30) / 60))" "$USE_TURNS" "$USE_IN" "$USE_OUT" >> "$f"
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
# watch_child <minutes>: wait for $child, kill it after that long (0 = never). Returns its exit code.
watch_child() {
  local end=$(( $(now) + $1 * 60 )) rc
  while kill -0 "$child" 2>/dev/null; do
    nap "${POLL:-3}"
    if [ "$1" -gt 0 ] && [ "$(now)" -ge "$end" ]; then say "session over $1 min -> stopped, work kept as WIP"; kill_tree "$child"; break; fi
  done
  wait "$child" 2>/dev/null; rc=$?; child=""; return $rc
}
