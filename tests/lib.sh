# Helpers of the scenarios. Each scenario runs in its own temporary directory $T with stub agents.
export LIMIT=${LIMIT:-150}   # seconds per loop run; raise it on a busy machine
export PATH="$ROOT/tests/bin:$PATH" NOTIFY=0 POLL=1 IDLE=2 GPT_IDLE=2 STUBLOG=$T/calls STUBDIR=$T/stub
mkdir -p "$STUBDIR"; : > "$STUBLOG"
check() { if eval "$2"; then echo "  pass $1"; else echo "  FAIL $1   [$2]"; touch "$T/failed"; fi; }
project() { cp -R "$FIXTURE" "$T/app"; cd "$T/app" || exit 1; }   # own copy of the configured project
fixture() {   # a repo with the workflow installed and configured (built once by run.sh)
  mkdir "$FIXTURE"; cd "$FIXTURE" || exit 1; git init -q -b main
  git config user.email test@example.com; git config user.name Test; git config core.autocrlf false
  echo '# own rules' > CLAUDE.md; echo 'build/' > .gitignore; git add -A; git commit -qm init
  bash "$ROOT/install.sh" . > "$FIXTURE.log" || exit 1
  mv CLAUDE.md.starter CLAUDE.md
  grep -rl '{{' CLAUDE.md docs tools/project.conf .claude/agents | while read -r f; do sed -i 's/{{[^}]*}}/filled/g' "$f"; done
  sed -i "s/^FMT_CHECK_CMD=.*/FMT_CHECK_CMD='none'/; s/^LINT_CMD=.*/LINT_CMD='none'/; s/^TEST_CMD=.*/TEST_CMD='test ! -e src\/bad || { echo bad file; exit 1; }'/" tools/project.conf
  git add -A; git commit -qm workflow
}
task() {   # task <id> <size> <scope> <depends> <extra front matter> <body>; "STUB: a b" = result per attempt
  printf -- '---\nid: %s\ntitle: task %s\ntype: feature   # comment\nsize: %s\ndepends: [%s]\n%s\nscope:   # comment\n  - %s\n---\n%s\n\n## Progress\n' \
    "$1" "$1" "$2" "$4" "${5:-area: core}" "$3" "$6" > "tasks/todo/$1-a.md"
}
