project
check "existing files kept" 'grep -q "CLAUDE.md" "$FIXTURE.log" && grep -q "^build/" .gitignore && grep -q "^logs/" .gitignore'
check "scripts executable in git" 'git ls-files -s tools/gate.sh | grep ^100755 >/dev/null'
check "doctor green" 'tools/doctor.sh'
export CLAUDE_PROJECT_DIR=$PWD; hook() { echo "$2" | bash .claude/hooks/$1.sh; }
hook gate '{}'; rc=$?; check "stop hook: clean tree" '[ $rc = 0 ]'
mkdir -p src; echo x > src/bad; hook gate '{}'; rc=$?; check "stop hook: red blocks" '[ $rc = 2 ]'
hook gate '{"stop_hook_active": true}'; rc=$?; check "stop hook: only once" '[ $rc = 0 ]'
# a change list longer than a pipe buffer must not read as "no code changed"
long=$(printf 'x%.0s' $(seq 180)); for i in $(seq 500); do : > "src/$long$i"; done
check "gate: red with very many changed files" '! tools/gate.sh HEAD'
sed -i "s/^FILE_CHECK_RE=.*/FILE_CHECK_RE='good'/; s/^FILE_CHECK_CMD=.*/FILE_CHECK_CMD='exit 1'/" tools/project.conf
hook check-file '{"tool_input":{"file_path":"src/good"}}'; rc=$?; check "file check reports" '[ $rc = 2 ]'
hook check-file '{"tool_input":{"file_path":"src/other"}}'; rc=$?; check "file check skips others" '[ $rc = 0 ]'
. tools/lib.sh
check "scopes: nested overlap" 'paths_overlap src/a src/a/x && paths_overlap "src/a/**" src/a/b.c'
check "scopes: siblings and shared paths do not" '! paths_overlap src/ab src/a && ! paths_overlap src/x/API.md src/x/API.md'
task M1-009 S src/a M1-777 "" x
check "doctor finds a missing dependency" '! tools/doctor.sh --quiet'
