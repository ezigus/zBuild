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
# CN4 [unknown code] a save that records no commit (one made before saves
#     recorded it): nothing is put back, and the result says why
# CN5 [backstop] a save made from outside the run's worktree (CI's backstop
#     save, from the main checkout) records the commit of the run's worktree
# CN6 [resumed] a resume puts back only its own run's save: a save another run
#     made, or one that names no run, is not laid down, the run's own is; a
#     save's run is read only from a plain file, never through a link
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
# The runner's own worktree record and resume (CN5, CN6).
# shellcheck source=../../scripts/lib/worktree.sh
source "$REPO_ROOT/scripts/lib/worktree.sh"
# shellcheck source=../../core/pipeline/runner-worktree.sh
source "$REPO_ROOT/core/pipeline/runner-worktree.sh"

print_test_header "a new run never works from saved outputs taken at other code"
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
# _hydrate <clone> <state> [issue] — one run's hydrate, in the clone.
_hydrate() {
    mkdir -p "$2/artifacts"; : > "$ZBUILD_EVENTS_JSONL"
    ( cd "$1" && ZBUILD_REPO_ROOT="$1" ZBUILD_ISSUE_NUMBER="${3:-$_ZB_ID}" ZBUILD_STATE_DIR="$2" \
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

# ─── CN4 ─────────────────────────────────────────────────────────────────────
print_test_section "CN4: a save that records no commit"
# Saved by the writer where no commit can be read, as every save before saves
# recorded one: its tree holds the outputs and no code-commit.
_ZB_ID2="$(zb_test_issue)"
_B_STATE="$TEST_TEMP_DIR/nocommit-state"; _NOGIT="$TEST_TEMP_DIR/nogit"
mkdir -p "$_B_STATE/artifacts" "$_NOGIT"
printf 'unstamped plan\n' > "$_B_STATE/artifacts/plan.json"
( cd "$_AUTHOR" && git checkout -q main \
    && ZBUILD_REPO_ROOT="$_NOGIT" _artifact_persist_snapshot "$_B_STATE" "$_ZB_ID2" \
    && _artifact_persist_push "$_ZB_ID2" ) >"$TEST_TEMP_DIR/seed2.log" 2>&1 || true
assert_eq "[CN4] (setup) the save holds the outputs and no commit" "plan|none" \
    "$(git -C "$_REMOTE" cat-file -e "zbuild/state/issue-$_ZB_ID2:artifacts/plan.json" 2>/dev/null && echo plan)|$(git -C "$_REMOTE" cat-file -e "zbuild/state/issue-$_ZB_ID2:code-commit" 2>/dev/null && echo stamped || echo none)"
_clone "$TEST_TEMP_DIR/unknown"
_hydrate "$TEST_TEMP_DIR/unknown" "$TEST_TEMP_DIR/unknown-state" "$_ZB_ID2"
assert_file_not_exists "[CN4] no saved output is put back" "$TEST_TEMP_DIR/unknown-state/artifacts/plan.json"
assert_contains "[CN4] the result says the saved work was taken at code it did not record" \
    "$(_reason "$TEST_TEMP_DIR/unknown-state")" "the saved work records no commit"

# ─── CN5 ─────────────────────────────────────────────────────────────────────
print_test_section "CN5: a save made from the main checkout records the run's worktree commit"
_ZB_ID3="$(zb_test_issue)"
_MAIN="$TEST_TEMP_DIR/main5"; _clone "$_MAIN"
_C_STATE="$TEST_TEMP_DIR/backstop-state"; mkdir -p "$_C_STATE/artifacts"
# The runner enters the run's worktree and records it, as a run does.
( cd "$_MAIN" && unset ZBUILD_REPO_ROOT ZBUILD_MAIN_REPO_ROOT \
    && ZBUILD_WORKTREE_ROOT="$TEST_TEMP_DIR/wts" _runner_enter_worktree "$_C_STATE" run5 "issue-$_ZB_ID3" ) >/dev/null 2>&1 || true
_WT5=""; [[ -s "$_C_STATE/run-worktree.txt" ]] && IFS= read -r _WT5 < "$_C_STATE/run-worktree.txt"
assert_file_exists "[CN5] (setup) the runner recorded the run's worktree" "${_WT5:-$TEST_TEMP_DIR/none}/f"
( cd "$_WT5" && git config user.email t@e.st && git config user.name t \
    && printf 'work\n' > w && git add w && git commit -q -m work ) >/dev/null 2>&1 || true
printf 'backstop plan\n' > "$_C_STATE/artifacts/plan.json"
( cd "$_MAIN" && unset ZBUILD_REPO_ROOT && _artifact_persist_snapshot "$_C_STATE" "$_ZB_ID3" ) >/dev/null 2>&1 || true
assert_eq "[CN5] the save records the run's worktree commit, not the main checkout's" \
    "$(git -C "$_WT5" rev-parse HEAD 2>/dev/null)" \
    "$(git -C "$_MAIN" show "zbuild/state/issue-$_ZB_ID3:code-commit" 2>/dev/null)"

# ─── CN6 ─────────────────────────────────────────────────────────────────────
print_test_section "CN6: a resume puts back only its own run's save"
_ZB_ID4="$(zb_test_issue)"
_R_REPO="$TEST_TEMP_DIR/resume6"; _clone "$_R_REPO"
_X_STATE="$TEST_TEMP_DIR/run-x-state"; mkdir -p "$_X_STATE/artifacts"
printf 'run x plan\n' > "$_X_STATE/artifacts/plan.json"
( cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" ZBUILD_RUN_ID=run-x _artifact_persist_snapshot "$_X_STATE" "$_ZB_ID4" ) >/dev/null 2>&1 || true
_resume() {
    mkdir -p "$2/artifacts"
    ( cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" ZBUILD_RUN_ID="$1" _runner_resume_rehydrate "$_ZB_ID4" "$2" "$1" ) >/dev/null 2>&1 || true
}
_resume run-y "$TEST_TEMP_DIR/run-y-state"
assert_file_not_exists "[CN6] a resume of another run lays none of run x's save down" "$TEST_TEMP_DIR/run-y-state/artifacts/plan.json"
# A save made by no named run (as before saves named one).
_N_STATE="$TEST_TEMP_DIR/unnamed-state"; mkdir -p "$_N_STATE/artifacts"
printf 'unnamed plan\n' > "$_N_STATE/artifacts/plan.json"
( cd "$_R_REPO" && unset ZBUILD_RUN_ID && ZBUILD_REPO_ROOT="$_R_REPO" _artifact_persist_snapshot "$_N_STATE" "$_ZB_ID4" ) >/dev/null 2>&1 || true
: > "$ZBUILD_EVENTS_JSONL"
_resume run-x "$TEST_TEMP_DIR/run-x-unnamed"
assert_file_not_exists "[CN6] a save that names no run is not laid down" "$TEST_TEMP_DIR/run-x-unnamed/artifacts/plan.json"
assert_contains "[CN6] ...and an event says so" "$(cat "$ZBUILD_EVENTS_JSONL" 2>/dev/null)" '"pipeline.resume.not_put_back"'
# Run x saves again, so its own save is the last.
( cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" ZBUILD_RUN_ID=run-x _artifact_persist_snapshot "$_X_STATE" "$_ZB_ID4" ) >/dev/null 2>&1 || true
_resume run-x "$TEST_TEMP_DIR/run-x-resumed"
assert_eq "[CN6] a resume of run x carries on with its own save" "run x plan" \
    "$(cat "$TEST_TEMP_DIR/run-x-resumed/artifacts/plan.json" 2>/dev/null)"

# A save with no outputs leaves the saved ones standing, run named or not.
_E_STATE="$TEST_TEMP_DIR/empty-state"; mkdir -p "$_E_STATE/artifacts"
( cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" ZBUILD_RUN_ID=run-x _artifact_persist_snapshot "$_E_STATE" "$_ZB_ID4" ) >/dev/null 2>&1 || true
assert_eq "[CN6] a save with no outputs keeps the saved outputs on the branch" "run x plan" \
    "$(git -C "$_R_REPO" show "zbuild/state/issue-$_ZB_ID4:artifacts/plan.json" 2>/dev/null)"

# A state branch whose run-id is a link (only a hand-pushed branch holds one):
# the file it points at is neither read as the run nor shown.
_ZB_ID5="$(zb_test_issue)"
_L="$TEST_TEMP_DIR/link6"; mkdir -p "$_L/artifacts"
printf 'linked plan\n' > "$_L/artifacts/plan.json"
printf 'run-secret\n' > "$TEST_TEMP_DIR/secret6"
ln -s "$TEST_TEMP_DIR/secret6" "$_L/run-id"
(
    cd "$_R_REPO" || exit 1
    export GIT_INDEX_FILE="$TEST_TEMP_DIR/link6.idx"
    git --work-tree="$_L" add -A && _t="$(git write-tree)" && _c="$(git commit-tree "$_t" -m link)" \
        && git update-ref "refs/heads/zbuild/state/issue-$_ZB_ID5" "$_c"
) >/dev/null 2>&1
( mkdir -p "$TEST_TEMP_DIR/link-state/artifacts"
  cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" _runner_resume_rehydrate "$_ZB_ID5" "$TEST_TEMP_DIR/link-state" run-secret ) >/dev/null 2>&1
assert_file_not_exists "[CN6] a linked run-id is not read as the run" "$TEST_TEMP_DIR/link-state/artifacts/plan.json"
_L_ERR="$( mkdir -p "$TEST_TEMP_DIR/link-state-y/artifacts"
            cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" _runner_resume_rehydrate "$_ZB_ID5" "$TEST_TEMP_DIR/link-state-y" run-y 2>&1 >/dev/null )"
assert_not_contains_text() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "$2"; else assert_pass "$1"; fi; }
assert_not_contains_text "[CN6] ...nor is what it points at shown" "$_L_ERR" "run-secret"
_L_ERR="$( mkdir -p "$TEST_TEMP_DIR/link-state-z/artifacts"
            cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" _runner_resume_rehydrate "$_ZB_ID5" "$TEST_TEMP_DIR/link-state-z" "" 2>&1 >/dev/null )"
assert_contains "[CN6] a resume with no run id of its own is told the saved work is not put back" "$_L_ERR" "not put back"
assert_not_contains_text "[CN6] ...with no empty run id shown" "$_L_ERR" "()"

# A run-id with no final newline (a hand-written branch): the resume goes on.
_ZB_ID6="$(zb_test_issue)"
_M="$TEST_TEMP_DIR/nonl6"; mkdir -p "$_M/artifacts"
printf 'nonl plan\n' > "$_M/artifacts/plan.json"; printf 'run-nonl' > "$_M/run-id"
(
    cd "$_R_REPO" || exit 1
    export GIT_INDEX_FILE="$TEST_TEMP_DIR/nonl6.idx"
    git --work-tree="$_M" add -A && _t="$(git write-tree)" && _c="$(git commit-tree "$_t" -m nonl)" \
        && git update-ref "refs/heads/zbuild/state/issue-$_ZB_ID6" "$_c"
) >/dev/null 2>&1
# Its own shell, as the runner runs: errexit on, and not ignored by a caller.
mkdir -p "$TEST_TEMP_DIR/nonl-state/artifacts"
_nl_out="$( cd "$_R_REPO" && ZBUILD_REPO_ROOT="$_R_REPO" bash -c 'set -euo pipefail
    source "$1/scripts/lib/helpers.sh"; source "$1/core/state/artifact-persist.sh"
    source "$1/scripts/lib/worktree.sh"; source "$1/core/pipeline/runner-worktree.sh"
    _runner_resume_rehydrate "$2" "$3" run-nonl >/dev/null 2>&1; echo went-on' _ \
    "$REPO_ROOT" "$_ZB_ID6" "$TEST_TEMP_DIR/nonl-state" 2>/dev/null )" || true
assert_eq "[CN6] a run-id with no final newline does not stop the resume" "went-on" "$_nl_out"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
