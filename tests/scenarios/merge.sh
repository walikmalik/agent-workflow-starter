# conflicts in both directions, user-test.sh and the disk check, without a running loop
project; . tools/lib.sh; child=""; LANE=claude2; git checkout -q -b m1
mkdir -p src; echo base > src/f; git add -A; git commit -qm base
git branch other; echo mine > src/f; git commit -qam mine
git checkout -q other; echo theirs > src/f; git commit -qam theirs; git checkout -q m1
git merge -q other >/dev/null 2>&1; STUB_MERGE="not sure" resolve_merge other; rc=$?
check "no confirmation, no merge" '[ $rc = 1 ] && git rev-parse -q --verify MERGE_HEAD >/dev/null'
git merge --abort; git merge -q other >/dev/null 2>&1; resolve_merge other; rc=$?
check "one try per merged commit" '[ $rc = 1 ]'; git merge --abort
rm .git/agent-lanes/conflict-*; git merge -q other >/dev/null 2>&1; resolve_merge other; rc=$?
check "resolved, both sides kept" '[ $rc = 0 ] && grep -q mine src/f && grep -q theirs src/f && ! git rev-parse -q --verify MERGE_HEAD'
check "by the model of the merge row" 'grep -q "^opus | A git merge" $STUBLOG'
MIN_FREE_GB=99999999; check "disk: too little" disk_low; MIN_FREE_GB=0; check "disk: check off" '! disk_low'
sed -i "s/^USER_TEST_CMD=.*/USER_TEST_CMD='bash \"\$1\" \"\$2\"'/; s/^USER_TEST_CORE=.*/USER_TEST_CORE='S1-01'/" tools/project.conf
mkdir ut; echo 'exit 0' > ut/a.sh; echo 'echo step 3 failed; exit 1' > ut/b.sh
printf -- '---\nid: S1-01\nusertest: ut/a.sh   # x\n---\n' > tasks/stories/S1-01.md; printf -- '---\nid: S1-02\nusertest: ut/b.sh\n---\n' > tasks/stories/S1-02.md
git add -A; git commit -qm stories; echo x > src/g
check "gate plays the core story only" '[ "$(tools/user-test.sh --changed HEAD)" = "user test S1-01: PASS" ] && tools/gate.sh HEAD'
echo '# more' >> ut/b.sh; out=$(tools/gate.sh HEAD); rc=$?
check "gate red with the failed step of a changed script" '[ $rc = 1 ] && printf "%s" "$out" | grep -q "step 3 failed"'
check "stop hook leaves them out" 'echo "{}" | CLAUDE_PROJECT_DIR=$PWD bash .claude/hooks/gate.sh'
