#!/usr/bin/env bash
# Is the workflow ready to run? tools/doctor.sh [--quiet]   (quiet = only problems). Exit 1 on an error.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
quiet=${1:-}; bad=0
ok() { [ -n "$quiet" ] || echo "  ok    $*"; }
note() { [ -n "$quiet" ] || echo "  note  $*"; }
err() { echo "  ERROR $*"; bad=1; }
command -v git >/dev/null || { err "git not found"; exit 1; }
git rev-parse -q --verify HEAD >/dev/null 2>&1 || { err "no git repository with at least one commit here"; exit 1; }
. tools/lib.sh
git config user.email >/dev/null || err "git user.name / user.email are not set: commits would fail"
C=${CLAUDE_BIN:-claude}
if ! command -v "$C" >/dev/null; then err "claude CLI not on PATH"
elif "$C" auth status 2>/dev/null | grep -E '"loggedIn": *false' >/dev/null; then err "claude CLI is not logged in: claude auth login"
else ok "claude CLI"; fi
if codex_ready; then ok "codex logged in: GPT lane available"; else note "codex not installed or not logged in: Claude does everything (optional: codex login)"; fi
command -v node >/dev/null && ok "node: tools/meter.mjs can measure tokens and time" || note "node not found: only needed for tools/meter.mjs"
command -v gh >/dev/null && ok "gh" || note "gh not found: only needed with PUSH=1"
left=$(grep -rlF '{{' CLAUDE.md docs/VISION.md docs/ROADMAP.md docs/ARCHITECTURE.md docs/GLOSSARY.md tools/project.conf .claude/agents 2>/dev/null | grep -v '\.starter$' | tr '\n' ' ')
[ -z "$left" ] && ok "no placeholders left" || err "placeholders {{…}} left in: $left(run /bootstrap in claude)"
st=$(git ls-files --others --cached --exclude-standard | grep '\.starter$' | tr '\n' ' '); [ -z "$st" ] || err "installer leftovers to merge: $st"
[ -n "${FMT_CHECK_CMD:-}" ] || err "FMT_CHECK_CMD is empty in tools/project.conf (write 'none' if there is none)"
[ -n "${LINT_CMD:-}" ] || err "LINT_CMD is empty in tools/project.conf (write 'none' if there is none)"
[ -n "${TEST_CMD:-}" ] || err "TEST_CMD is empty in tools/project.conf"
[ -n "$(milestone)" ] && ok "current milestone $(milestone)" || err "docs/STATUS.md needs a line: Current milestone: **M1**"
lines=$(wc -l < CLAUDE.md | tr -d ' ')
[ "$lines" -le 60 ] && ok "CLAUDE.md: $lines lines" || note "CLAUDE.md has $lines lines and loads into every session: move module rules out"
for f in tools/*.sh .claude/hooks/*.sh; do
  if grep -q $'\r' "$f"; then err "$f has CRLF line endings: git add --renormalize . and check it out again"; fi
  [ -x "$f" ] || err "$f is not executable: chmod +x tools/*.sh .claude/hooks/*.sh"
done
for f in .claude/rules/*.md; do [ -e "$f" ] || continue; head -5 "$f" | grep '^paths:' >/dev/null || note "$f has no paths: it loads into every session"; done
if command -v node >/dev/null; then node -e 'JSON.parse(require("fs").readFileSync(".claude/settings.json","utf8"))' 2>/dev/null || err ".claude/settings.json is not valid JSON"
elif command -v jq >/dev/null; then jq . .claude/settings.json >/dev/null 2>&1 || err ".claude/settings.json is not valid JSON"; fi
while IFS='|' read -r id file size _ _ _ _ _ _ _ depends scope _; do
  [ -n "$file" ] || continue
  case $size in S|M|L) ;; *) note "$file: size should be S, M or L";; esac
  for d in ${depends//,/ }; do has_task todo "$d" || has_task done "$d" || has_task blocked "$d" || err "$file depends on $d, which does not exist"; done
  case ",$scope" in *,.claude*|*,CLAUDE.md*|*,tools/*) err "$file: scope has files headless sessions may not edit";; esac
done <<< "$(task_table todo)"
[ "$bad" = 0 ] && ok "ready: tools/run-tasks.sh 1"
exit $bad
