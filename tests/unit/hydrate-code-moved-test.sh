#!/usr/bin/env bash
# Tests: a run never works from saved outputs taken at other code (ADR-021 §6 §7,
# ADR-069 §1). Each save records the commit the code was at; a run whose branch
# is at any other commit puts no earlier output back and says why.
#
# CN1 [same code] the branch at the saved commit: the outputs are put back
# CN2 [newer code] the branch holds a commit past the saved one: nothing is put
#     back, the result and the event say it was saved at other code, and the saved
#     history is still adopted so the next save extends it
# CN3 [other history] the branch does not hold the saved commit (rebased,
#     amended, or a commit that never reached it): nothing is put back either —
#     saved work is used only at the commit it was saved at
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../plugins/tool/hydrate/plugin.sh
source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh"

print_test_header "a run never works from saved outputs older than its code"
setup_test_env "zb-hydrate-code-moved"

_ZB_ID="$(zb_test_issue)"
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch"
mkdir -p "$ZBUILD_STAGE_SCRATCH"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
mkdir -p "$ZBUILD_EVENTS_DIR"
# Hydrate reads the issue on every run: GitHub, faked.
# shellcheck source=../lib/gh-issue-fake.sh
source "$REPO_ROOT/tests/lib/gh-issue-fake.sh"; _set_gh_mock "an issue" "its body" 0

# Real repositories and a real bare remote: the subject is what git holds.
_REMOTE="$TEST_TEMP_DIR/remote.git"
_AUTHOR="$TEST_TEMP_DIR/author"
git init -q --bare "$_REMOTE" 2>/dev/null
mkdir -p "$_AUTHOR"
(
    cd "$_AUTHOR" || exit 1
    git init -q -b main .
    git config user.email t@e.st; git config user.name t
    git remote add origin "$_REMOTE"
    : > f; git add f; git commit -q -m init
    git push -q -u origin main
) >/dev/null 2>&1

# The author run saves its outputs, with the code at main's first commit.
_A_STATE="$TEST_TEMP_DIR/author-state"
mkdir -p "$_A_STATE/artifacts"
printf 'prior plan\n' > "$_A_STATE/artifacts/plan.json"
_seed_rc=0
( cd "$_AUTHOR" && ZBUILD_REPO_ROOT="$_AUTHOR" _artifact_persist_snapshot "$_A_STATE" "$_ZB_ID" \
    && _artifact_persist_push "$_ZB_ID" ) >"$TEST_TEMP_DIR/seed.log" 2>&1 || _seed_rc=$?
assert_exit_code "[SETUP] the author run saved and pushed" "0" "$_seed_rc"
[[ $_seed_rc -eq 0 ]] || cat "$TEST_TEMP_DIR/seed.log" >&2

_clone() {
    git clone -q --branch "${2:-main}" "$_REMOTE" "$1" 2>/dev/null
    git -C "$1" config user.email t@e.st
    git -C "$1" config user.name t
}
# _hydrate <clone> <state> — one run's hydrate, in the clone.
_hydrate() {
    mkdir -p "$2/artifacts"; : > "$ZBUILD_EVENTS_JSONL"
    ( cd "$1" && ZBUILD_REPO_ROOT="$1" ZBUILD_ISSUE_NUMBER="$_ZB_ID" ZBUILD_STATE_DIR="$2" \
        ZBUILD_ARTIFACT_DIR="$2/artifacts" hydrate_run hydrate "" ) >/dev/null 2>&1 || true
}
_reason() { jq -r '.reason' "$1/artifacts/hydrate-output.json" 2>/dev/null; }

# ─── CN1 ─────────────────────────────────────────────────────────────────────
print_test_section "CN1: the branch at the saved commit"
_clone "$TEST_TEMP_DIR/same"
_hydrate "$TEST_TEMP_DIR/same" "$TEST_TEMP_DIR/same-state"
assert_contains "[CN1] the saved outputs are put back" \
    "$(cat "$TEST_TEMP_DIR/same-state/artifacts/plan.json" 2>/dev/null)" "prior plan"

# ─── CN2 ─────────────────────────────────────────────────────────────────────
print_test_section "CN2: the branch holds a commit past the saved one"
( cd "$_AUTHOR" && printf 'newer\n' > g && git add g && git commit -q -m newer && git push -q origin main ) >/dev/null 2>&1
_clone "$TEST_TEMP_DIR/newer"
_hydrate "$TEST_TEMP_DIR/newer" "$TEST_TEMP_DIR/newer-state"
assert_file_not_exists "[CN2] no saved output is put back" "$TEST_TEMP_DIR/newer-state/artifacts/plan.json"
assert_contains "[CN2] the result says the saved work was taken at other code" \
    "$(_reason "$TEST_TEMP_DIR/newer-state")" "the saved work was taken at other code"
assert_contains "[CN2] ...and so does the event" "$(cat "$ZBUILD_EVENTS_JSONL" 2>/dev/null)" "code_moved"
assert_eq "[CN2] the saved history is still adopted, so the next save extends it" "yes" \
    "$(git -C "$TEST_TEMP_DIR/newer" rev-parse -q --verify "refs/heads/zbuild/state/issue-$_ZB_ID" >/dev/null 2>&1 && echo yes || echo no)"

# ─── CN3 ─────────────────────────────────────────────────────────────────────
print_test_section "CN3: the branch does not hold the saved commit"
# The saved commit is main's first; a branch with its own root does not hold it.
( cd "$_AUTHOR" && git checkout -q --orphan other && printf 'x\n' > h && git add h \
    && git commit -q -m other && git push -q origin other ) >/dev/null 2>&1
_clone "$TEST_TEMP_DIR/other" other
_hydrate "$TEST_TEMP_DIR/other" "$TEST_TEMP_DIR/other-state"
assert_file_not_exists "[CN3] no saved output is put back" "$TEST_TEMP_DIR/other-state/artifacts/plan.json"
assert_contains "[CN3] the result says the saved work was taken at other code" \
    "$(_reason "$TEST_TEMP_DIR/other-state")" "the saved work was taken at other code"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
