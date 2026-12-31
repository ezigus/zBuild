#!/usr/bin/env bash
# tests/unit/old-code-tree-test.sh — one shared step lays out the code from
# before the change with the change's test-folder files on top, for every check
# that runs tests on the old code (ADR-078 §5).
#
# OT1 [change] the shared step: the merge-base, with every file the branch added
#     or changed in the test folders on top (helpers included), from the last
#     commit or from the working copy as the caller says; a file the caller
#     names stays as it was at the merge-base; a test file the branch deleted
#     is gone
# OT2 [change] the old-code check runs a test that sources a helper the branch
#     changed with that helper: a test that passes on the old code is a
#     tautology, never a pass because it crashed
# OT3 [change] the three checks make no worktree of their own: each lays out
#     the old code through the shared step
# OT4 [change] the per-file check runs the same test with the production file
#     put back: it passes there too, so putting the file back shows nothing
#     (none), never a flip for want of the helper
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-old-code-tree}" ZBUILD_STAGE_TRY=1
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
# shellcheck source=../../scripts/lib/acceptance-reachability.sh
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"
declare -F zb_old_code_tree >/dev/null 2>&1 || source "$REPO_ROOT/scripts/lib/old-code-tree.sh" 2>/dev/null

print_test_header "old-code tree — one shared step for every check (ADR-078 §5)"
setup_test_env "old-code-tree"
GIT="$(command -v git)"

# A repository on a branch: a production file and a helper changed, a test
# file added, one deleted, and a helper changed in the working copy only.
R="$(setup_git_temp_repo old-code-tree)"
zb_fixture_repo_tests "$R"
(
    cd "$R" || exit 1
    mkdir -p src tests/lib tests/unit
    printf 'old\n' > src/x.sh; printf 'h() { echo old; }\n' > tests/lib/h.sh; printf 'gone\n' > tests/unit/gone-test.sh
    "$GIT" add -A; "$GIT" commit -q -m base
    "$GIT" checkout -q -b feature
    printf 'new\n' > src/x.sh; printf 'h() { echo new; }\n' > tests/lib/h.sh; printf 'added\n' > tests/unit/a-test.sh
    "$GIT" rm -q tests/unit/gone-test.sh
    "$GIT" add -A; "$GIT" commit -q -m change
    printf 'h() { echo working; }\n' > tests/lib/h.sh
    printf 'n() { :; }\n' > tests/lib/new.sh
) > /dev/null 2>&1
BASE="$("$GIT" -C "$R" merge-base HEAD main 2>/dev/null || "$GIT" -C "$R" merge-base HEAD master)"

# ── OT1 ──────────────────────────────────────────────────────────────────────
W1="$TEST_TEMP_DIR/w1"; zb_old_code_tree "$R" "$BASE" "$W1" head "" > /dev/null 2>&1; _rc=$?
assert_eq "[OT1] from the last commit: the old production code, the branch's helper and test, the deleted test gone, nothing uncommitted" "0|old|h() { echo new; }|added|no|no" \
    "$_rc|$(cat "$W1/src/x.sh" 2>/dev/null)|$(cat "$W1/tests/lib/h.sh" 2>/dev/null)|$(cat "$W1/tests/unit/a-test.sh" 2>/dev/null)|$([[ -e "$W1/tests/unit/gone-test.sh" ]] && echo yes || echo no)|$([[ -e "$W1/tests/lib/new.sh" ]] && echo yes || echo no)"
W2="$TEST_TEMP_DIR/w2"; zb_old_code_tree "$R" "$BASE" "$W2" tree "" > /dev/null 2>&1
assert_eq "[OT1] from the working copy: the helper as it is now, and one not yet added to git" "old|h() { echo working; }|n() { :; }" \
    "$(cat "$W2/src/x.sh" 2>/dev/null)|$(cat "$W2/tests/lib/h.sh" 2>/dev/null)|$(cat "$W2/tests/lib/new.sh" 2>/dev/null)"
W3="$TEST_TEMP_DIR/w3"; zb_old_code_tree "$R" "$BASE" "$W3" head tests/lib/h.sh src/x.sh > /dev/null 2>&1
assert_eq "[OT1] a file the caller adds comes from the change; the one it names stays as it was" "new|h() { echo old; }" \
    "$(cat "$W3/src/x.sh" 2>/dev/null)|$(cat "$W3/tests/lib/h.sh" 2>/dev/null)"
W4="$TEST_TEMP_DIR/w4"; zb_old_code_tree "$R" "$BASE" "$W4" list "" src/x.sh tests/unit/a-test.sh > /dev/null 2>&1
assert_eq "[OT1] from the last commit, only the files the caller gives (its list already holds the branch's): the helper not given stays as it was" "new|added|h() { echo old; }" \
    "$(cat "$W4/src/x.sh" 2>/dev/null)|$(cat "$W4/tests/unit/a-test.sh" 2>/dev/null)|$(cat "$W4/tests/lib/h.sh" 2>/dev/null)"
zb_old_code_tree_remove "$R" "$W1"; zb_old_code_tree_remove "$R" "$W2"; zb_old_code_tree_remove "$R" "$W3"; zb_old_code_tree_remove "$R" "$W4"
assert_eq "[OT1] ...and each is removed after, leaving no worktree behind" "1" "$("$GIT" -C "$R" worktree list | wc -l | tr -d ' ')"

# ── OT2 ──────────────────────────────────────────────────────────────────────
# The test passes whatever the production code says, once its helper is there:
# on the old code it must pass too (a tautology), not crash for want of it.
R2="$(setup_git_temp_repo old-code-tree-negctl)"
zb_fixture_repo_tests "$R2"
(
    cd "$R2" || exit 1
    mkdir -p src tests/lib tests/unit
    printf 'old\n' > src/x.sh; "$GIT" add -A; "$GIT" commit -q -m base
    "$GIT" checkout -q -b feature
    printf 'new\n' > src/x.sh
    printf 'h_says_ok() { return 0; }\n' > tests/lib/h.sh
    cat > tests/unit/t-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-1] the helper says ok
source "$(cd "$(dirname "$0")/../lib" && pwd)/h.sh" || exit 2
h_says_ok || exit 1
exit 0
EOF
    chmod +x tests/unit/t-test.sh
    "$GIT" add -A; "$GIT" commit -q -m change
) > /dev/null 2>&1
DM="$TEST_TEMP_DIR/designs/r2/design-output.json"; mkdir -p "${DM%/*}"
zb_test_design "${DM%/*}" $'DSSPEC: proposed — the helper says ok\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the helper says ok\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null 2>&1
OUT="$(acceptance_negctl_check "$DM" "$R2" 2>/dev/null)"
assert_eq "[OT2] a test that passes on the old code once its helper is there is a tautology, not a pass" "NEGCTL FAIL DSSPEC-1 tautology" \
    "$(grep 'DSSPEC-1' <<< "$OUT")"

# ── OT4 ──────────────────────────────────────────────────────────────────────
OUT4="$(acceptance_reachability_check "$DM" "$R2" 2>/dev/null)"
assert_eq "[OT4] the per-file check, the production file put back: the test still passes with its helper, so nothing flips" \
    "REACHABILITY FAIL untested_change src/x.sh" "$(grep ' src/x.sh' <<< "$OUT4")"

# ── OT3 ──────────────────────────────────────────────────────────────────────
_own=""
for _f in scripts/lib/acceptance-negctl.sh scripts/lib/acceptance-reachability.sh plugins/agent/test-author/lib/before-run.sh; do
    grep -q 'worktree add' "$REPO_ROOT/$_f" && _own+=" $_f"
done
assert_eq "[OT3] no check builds its own copy of the old code" "" "${_own# }"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
