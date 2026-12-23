#!/usr/bin/env bash
# Copies the workflow into a git repository. Existing files are never overwritten: the new version is
# put beside them as <file>.starter, and /bootstrap merges it.
# Usage: bash install.sh <path to your repository>
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd); dst=${1:-}
[ -n "$dst" ] && [ -d "$dst" ] || { echo "usage: bash install.sh <existing directory of your project>"; exit 2; }
dst=$(cd "$dst" && pwd)
[ "$dst" != "$src" ] || { echo "give the path of your project, not of this package"; exit 2; }
[ -e "$dst/.git" ] || { echo "$dst is not the root of a git repository: run 'git init' there first"; exit 1; }
new=0; kept=""
while IFS= read -r f; do
  case $f in */*) [ -d "$dst/${f%/*}" ] || mkdir -p "$dst/${f%/*}";; esac
  case $f in .gitignore|.gitattributes)   # append once
    if [ -e "$dst/$f" ]; then
      grep -q '^# agent workflow' "$dst/$f" || { printf '\n'; cat "$src/template/$f"; } >> "$dst/$f"; continue
    fi;; esac
  if [ ! -e "$dst/$f" ]; then cp "$src/template/$f" "$dst/$f"; new=$((new + 1))
  elif ! cmp -s "$src/template/$f" "$dst/$f"; then cp "$src/template/$f" "$dst/$f.starter"; kept="$kept  $f"$'\n'; fi
done < <(cd "$src/template" && find . -type f | sed 's#^\./##' | sort)
[ -e "$dst/docs/WORKFLOW_GUIDE.md" ] || cp "$src/README.md" "$dst/docs/WORKFLOW_GUIDE.md"
cd "$dst"
chmod +x tools/*.sh .claude/hooks/*.sh
# Windows file systems have no executable bit: record it in git, so clones and worktrees have it.
git add tools/*.sh .claude/hooks/*.sh && git update-index --chmod=+x tools/*.sh .claude/hooks/*.sh
echo "installed $new files into $dst"
[ -z "$kept" ] || printf 'already there, new version saved as <file>.starter:\n%s' "$kept"
cat <<EOF
next:
  1. review and commit:  git add -A && git commit -m "Add agent workflow"
  2. open claude in the project and run:  /bootstrap <your concept or the path of a note>
  3. guide: docs/WORKFLOW_GUIDE.md
EOF
