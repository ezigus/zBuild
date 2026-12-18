#!/usr/bin/env bash
# Tests: a run started for an issue can be found again (ADR-021 §6, ADR-059 §1).
# Such a run lives at ~/.zbuild/repos/<owner>/<repo>/issues/<N>/runs/<run_id>/,
# beside the state root ~/.zbuild/state, not under it. Looking it up by id and
# resuming it by itself through ~/.zbuild/state/latest must both find it.
#
# The default layout is used on purpose: with ZBUILD_STATE_ROOT set the data root
# IS the state root, every run sits under it, and the bug cannot show.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "an issue's run is found by id and by the latest link (ADR-021 §6)"
setup_test_env "resume-issue-run-lookup"

export HOME="$TEST_TEMP_DIR/home"; mkdir -p "$HOME"
unset ZBUILD_STATE_ROOT ZBUILD_DATA_ROOT ZBUILD_STATE_DIR ZBUILD_STATE_FILE 2>/dev/null || true
REPO="$(setup_git_temp_repo resume-lookup)"
cd "$REPO" || exit 1

# shellcheck source=../../scripts/lib/identity.sh
source "$REPO_ROOT/scripts/lib/identity.sh"
# shellcheck source=../../core/state/layout.sh
source "$REPO_ROOT/core/state/layout.sh"
# shellcheck source=../../core/state/atomic.sh
source "$REPO_ROOT/core/state/atomic.sh"
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"

# _issue_run <issue> <run_id> — a run laid out and initialised by the engine's own writers.
_issue_run() {
    local d; d="$(zbuild_layout_run_state_dir "$(zbuild_run_key "$1" "")" "$2")"
    init_state "$d/pipeline-state.json" "$2" "$1" >/dev/null 2>&1
    printf '%s' "$d"
}
RID="20261218120000-4242"
RUN_DIR="$(_issue_run 90000001 "$RID")"
STATE_ROOT="$(zbuild_layout_state_root)"
case "$RUN_DIR" in
    "$STATE_ROOT"/*) assert_fail "[L0] the fixture is the default layout" "run dir $RUN_DIR is under $STATE_ROOT" ;;
    *)               assert_pass "[L0] the fixture is the default layout: the run is outside the state root" ;;
esac

print_test_section "L1: by id"
_out="$(bash "$REPO_ROOT/scripts/zbuild" pipeline status --run-id "$RID" 2>&1)"; _rc=$?
assert_eq "[L1] pipeline status --run-id finds an issue's run (rc 0)" "0" "$_rc"
assert_contains "[L1] ...and reads its state" "$_out" "$RUN_DIR/pipeline-state.json"

print_test_section "L2: by the latest link, and only into this run's own folder"
# shellcheck source=../../core/pipeline/runner-worktree.sh
source "$REPO_ROOT/core/pipeline/runner-worktree.sh"
_own() { zbuild_layout_key_root "$(zbuild_run_key "$1" "$2")"; }
mkdir -p "$STATE_ROOT"; ln -sfn "$RUN_DIR" "$STATE_ROOT/latest"
_got=""; _runner_latest_run_dir_v _got "$STATE_ROOT" 2>/dev/null
assert_eq "[L2] the latest link to this repository's run resolves" "$(cd "$RUN_DIR" && pwd -P)" "$_got"
_got=""; _runner_latest_run_dir_v _got "$STATE_ROOT" "$(_own 90000001 "")" 2>/dev/null
assert_eq "[L2] ...for that issue" "$(cd "$RUN_DIR" && pwd -P)" "$_got"
_got="x"; _runner_latest_run_dir_v _got "$STATE_ROOT" "$(_own 90000002 "")" 2>/dev/null
assert_eq "[L2] ...and not for another issue: its run is never taken over" "" "$_got"
# A goal run's issue is 0, as is every goal's: only its own folder tells goals apart.
GA="$(zbuild_layout_run_state_dir "$(zbuild_run_key "" "goal A")" g-a-run)"
init_state "$GA/pipeline-state.json" g-a-run 0 >/dev/null 2>&1
ln -sfn "$GA" "$STATE_ROOT/latest"
_got="x"; _runner_latest_run_dir_v _got "$STATE_ROOT" "$(_own "" "goal B")" 2>/dev/null
assert_eq "[L2] goal B never takes over goal A's run" "" "$_got"
_got=""; _runner_latest_run_dir_v _got "$STATE_ROOT" "$(_own "" "goal A")" 2>/dev/null
assert_eq "[L2] ...while goal A finds its own" "$(cd "$GA" && pwd -P)" "$_got"
# Issue numbers belong to a repository: another repository's issue 90000001 is not this one's.
OTHER="$HOME/.zbuild/repos/someone/other-repo/issues/90000001/runs/$RID"; mkdir -p "$OTHER"
cp "$RUN_DIR/pipeline-state.json" "$OTHER/"; ln -sfn "$OTHER" "$STATE_ROOT/latest"
_got="x"; _runner_latest_run_dir_v _got "$STATE_ROOT" "$(_own 90000001 "")" 2>/dev/null
assert_eq "[L2] another repository's run of the same issue number is never taken over" "" "$_got"
_got="x"; _runner_latest_run_dir_v _got "$STATE_ROOT" 2>/dev/null
assert_eq "[L2] ...nor found when no issue is named" "" "$_got"

print_test_section "L3: a link out of zbuild's folders is still refused"
OUT="$TEST_TEMP_DIR/elsewhere/runs/$RID"; mkdir -p "$OUT"; cp "$RUN_DIR/pipeline-state.json" "$OUT/"
ln -sfn "$OUT" "$STATE_ROOT/latest"
_got="x"; _runner_latest_run_dir_v _got "$STATE_ROOT" 2>/dev/null
assert_eq "[L3] a latest link outside ~/.zbuild resolves to nothing" "" "$_got"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
