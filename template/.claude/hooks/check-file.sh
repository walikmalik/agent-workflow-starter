#!/usr/bin/env bash
# PostToolUse(Write|Edit): quick check of the touched file (FILE_CHECK_CMD in tools/project.conf).
# Prints at most 15 lines, so the feedback costs few tokens and the agent fixes errors at once.
input=$(cat)
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
[ -r tools/project.conf ] && . tools/project.conf
[ -n "${FILE_CHECK_CMD:-}" ] || exit 0
file=$(printf '%s' "$input" | sed -n 's/.*"file_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1 | sed 's/\\\\/\//g')
[ -n "$file" ] || exit 0
printf '%s' "$file" | grep -qE "${FILE_CHECK_RE:-.}" || exit 0
out=$(bash -c "$FILE_CHECK_CMD" _ "$file" 2>&1) && exit 0
{ echo "check of $file:"; printf '%s\n' "$out" | head -15; } >&2
exit 2
