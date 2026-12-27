#!/usr/bin/env bash
# tests/unit/test-author-commits-all-test.sh — every change test-author's call
# leaves in the test folders is committed by its script, whatever its kind;
# a commit that fails ends the stage broken, saying why (ADR-069 §4).
#
# CA1 [kinds] a new file, an edited one, one removed with rm, one removed with
#     git rm, and one renamed: after the stage the tree is clean, and its
#     commit holds each change
#     (a file it added, or renamed, then deleted leaves nothing more)
# CA3 [nothing] a call whose only test-folder change is a file added then
#     deleted: nothing to commit, no failure, and a non-test file it staged is
#     not committed
# CA2 [failed] its change cannot be staged, or cannot be committed: the stage
#     ends broken, with git's error in its reason
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "test-author commits every change its call leaves"
setup_test_env "test-author-commits-all"
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
export ZBUILD_CURRENT_STAGE=test-author ZBUILD_RUN_ID="commits-all-$$" ZBUILD_STAGE_TRY=1
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE
T1="$(acceptance_spec_tag DSEMPT-1)"

# The model, at its binary. The writing call makes one change of each kind in
# the test folders (and, with $ZB_T/lock, leaves the index locked); the checks
# say each test holds.
export ZB_T="$TEST_TEMP_DIR" ZB_RR="$REPO_ROOT" T1
mkdir -p "$TEST_TEMP_DIR/bin"
mock_binary claude 'p="$(cat)"; r="LOOP_COMPLETE"
source "$ZB_RR/tests/lib/test-helpers-repos.sh" >/dev/null 2>&1
if [[ "$p" == *"Your job: judge each test record"* || "$p" == *"carry no requirement'"'"'s tag"* || "$p" == *"judge every part of it against its test"* ]]; then
    r="$(zb_test_check_ok "$p")"
elif [[ ! -e "$ZB_T/wrote-$ZB_RUN" && "$ZB_RUN" == gone ]]; then
    : > "$ZB_T/wrote-$ZB_RUN"; zb_test_author_holds "$p"
    printf "#!/usr/bin/env bash\nprintf \"  ✗ %%s it holds\\\\n\" \"%s\"\nexit 1\n" "$T1" > tests/a-test.sh; git add tests/a-test.sh; git commit -qm own
    printf "# gone\n" > tests/gone-test.sh; git add tests/gone-test.sh; mv tests/gone-test.sh "$ZB_T/gone.$ZB_RUN"
    printf "x\n" > README; git add README
elif [[ ! -e "$ZB_T/wrote-$ZB_RUN" ]]; then
    : > "$ZB_T/wrote-$ZB_RUN"; zb_test_author_holds "$p"
    printf "#!/usr/bin/env bash\nprintf \"  ✗ %%s it holds\\\\n\" \"%s\"\nexit 1\n" "$T1" > tests/a-test.sh
    printf "# edited\n" >> tests/edit-test.sh
    mv tests/rm-test.sh "$ZB_T/rm-test.sh.$ZB_RUN"
    git rm -q tests/gitrm-test.sh
    git mv tests/old-name-test.sh tests/new-name-test.sh
    printf "# gone\n" > tests/gone-test.sh; git add tests/gone-test.sh; mv tests/gone-test.sh "$ZB_T/gone.$ZB_RUN"
    git mv tests/rd-test.sh tests/rd2-test.sh; mv tests/rd2-test.sh "$ZB_T/rd2.$ZB_RUN"
    ln -s fixtures/not-yet tests/link; git add tests/link
    [[ -e "$ZB_T/lock" ]] && : > .git/index.lock
    [[ -e "$ZB_T/nocommit" ]] && { git config user.useConfigOnly true; git config --unset user.email; git config --unset user.name; }
fi
jq -n --arg r "$r" "{result: \$r, usage: {input_tokens: 5, output_tokens: 5}}"'
export PATH="$TEST_TEMP_DIR/bin:$PATH"

DESIGN=$'DSEMPT: proposed — an empty input returns rc 1\ntype: spec\ntag: code\nrequirements: RQEMPT-1\nparts: When: the tool runs with no input\nparts: Then: it returns rc 1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
# _run <name> — a fresh run on a work branch of a repository whose test folder
# holds a file to edit, one to rm, one to git rm and one to rename.
_run() {
    local d="$TEST_TEMP_DIR/run-$1"; R="$d/repo"; A="$d/state/artifacts"; export ZB_RUN="$1"
    mkdir -p "$A" "$R/tests"
    ( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t
      printf 'seed\n' > README
      for f in edit rm gitrm old-name rd; do printf '# %s\n' "$f" > "tests/$f-test.sh"; done
      git add -A && git commit -q -m seed ) >/dev/null 2>&1
    zb_fixture_repo_tests "$R"
    ( cd "$R" && { git add -A; git commit -q -m tests; git checkout -q -b work; } ) >/dev/null 2>&1
    printf '{"schema_version":1}' > "$d/state/pipeline-state.json"
    zb_test_design "$A" "$DESIGN" > /dev/null || echo "fixture: design refused" >&2
    export ZBUILD_REPO_ROOT="$R" ZBUILD_EVENTS_JSONL="$d/events.jsonl"
    zb_test_dispatch test-author "$d/state" design   # its inputs and blocks, as the engine hands them on
    test_author_run test-author "$d/state/pipeline-state.json" >/dev/null 2>&1
}

# ── CA1 ──────────────────────────────────────────────────────────────────────
print_test_section "CA1: every kind of change is committed"
_run kinds
assert_eq "[CA1] setup: the call made its changes" "yes" "$([[ -e "$TEST_TEMP_DIR/wrote-kinds" ]] && echo yes)"
assert_eq "[CA1] after the stage the test folders hold no uncommitted change" "" "$(git -C "$R" status --porcelain -- tests)"
CH="$(git -C "$R" diff --name-status -M main HEAD -- tests | sort)"
assert_contains "[CA1] the commit holds the new file" "$CH" $'A\ttests/a-test.sh'
assert_contains "[CA1] ...the edited one" "$CH" $'M\ttests/edit-test.sh'
assert_contains "[CA1] ...the one removed with rm" "$CH" $'D\ttests/rm-test.sh'
assert_contains "[CA1] ...the one removed with git rm" "$CH" $'D\ttests/gitrm-test.sh'
assert_contains "[CA1] ...and the renamed one" "$CH" $'tests/old-name-test.sh\ttests/new-name-test.sh'
assert_contains "[CA1] ...and the one renamed then removed, as removed" "$CH" $'D\ttests/rd-test.sh'
assert_contains "[CA1] ...and a link it staged to a file not written yet" "$CH" $'A\ttests/link'
_r="$(jq -r .reason "$A/test-author-output.json" 2>/dev/null)"
if [[ "$_r" == "changed "[1-9]*" test file(s)"* ]]; then assert_pass "[CA1] ...and the stage says it changed them"
else assert_fail "[CA1] ...and the stage says it changed them" "$_r"; fi

# ── CA2 ──────────────────────────────────────────────────────────────────────
print_test_section "CA2: a commit that fails ends the stage broken"
: > "$TEST_TEMP_DIR/lock"
_run locked
assert_eq "[CA2] the stage ends broken" "broken" "$(jq -r .outcome "$A/test-author-output.json" 2>/dev/null)"
assert_contains "[CA2] ...its reason that its change could not be committed" "$(jq -r .reason "$A/test-author-output.json" 2>/dev/null)" "could not commit"
assert_contains "[CA2] ...with git's error" "$(jq -r .reason "$A/test-author-output.json" 2>/dev/null)" "index.lock"
mv "$TEST_TEMP_DIR/lock" "$TEST_TEMP_DIR/lock.used"; : > "$TEST_TEMP_DIR/nocommit"
_run nocommit
assert_eq "[CA2] staged, but the commit cannot be made: the stage ends broken" "broken" "$(jq -r .outcome "$A/test-author-output.json" 2>/dev/null)"
assert_contains "[CA2] ...with git's error" "$(jq -r .reason "$A/test-author-output.json" 2>/dev/null)" "no email was given"

# ── CA3 ──────────────────────────────────────────────────────────────────────
print_test_section "CA3: nothing left to commit"
_run gone
assert_eq "[CA3] setup: the call made its changes" "yes" "$([[ -e "$TEST_TEMP_DIR/wrote-gone" ]] && echo yes)"
if [[ "$(jq -r .outcome "$A/test-author-output.json" 2>/dev/null)" == broken ]]; then
    assert_fail "[CA3] a file added then deleted, the only change: no failure" "$(jq -r .reason "$A/test-author-output.json")"
else assert_pass "[CA3] a file added then deleted, the only change: no failure"; fi
assert_eq "[CA3] ...the test folders clean" "" "$(git -C "$R" status --porcelain -- tests)"
assert_eq "[CA3] ...and the non-test file it staged is not committed by it" "" "$(git -C "$R" log --format=%H -1 main..HEAD -- README 2>/dev/null)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
