#!/usr/bin/env bash
# Tests (#2187): every stage's work is saved and pushed when the stage ends, so a
# run killed mid-way (a 6-hour job ceiling, a SIGKILL) leaves its work on origin
# for the next session — not only what the end-of-run persist stage pushes.
#
# #1849 run 35949629759: test-author and acceptance-gate failed and were never
# snapshotted ("a failed member has nothing worth carrying"); the state branch
# and the work branch were pushed once each, at the end of the run.
#
# SPEC-1 [change]: a cycle member that FAILED is snapshotted too.
# SPEC-2 [change]: a run that declares where its work goes (ZBUILD_WORKSPACE_BRANCH,
#   as the CI pipeline sets it) pushes each stage-end snapshot to origin at once.
# SPEC-3 [change]: …and pushes the run's commits to that work branch.
# SPEC-4 [guard] : a run that declares no work branch (every test, a plain local
#   run) pushes nothing at a stage end — the persist stage still does at the end.
# SPEC-5 [change]: an artifact that looks like it carries a credential is not
#   pushed: the push leaves that file out and saves the rest (every push path).
# SPEC-6 [change]: …but the run's code commits still go to the work branch — the
#   scan covers artifacts, not the working tree.
# SPEC-7 [change]: a credential scan that cannot load refuses the push.
# SPEC-8 [change]: no changes, no save. Before the run knows where its work
#   starts (intake has not recorded its baseline), a stage end pushes nothing:
#   a work branch on origin that holds earlier work is left exactly as it was.
#   #1801 run 38290215955: the end of hydrate force-pushed main over the
#   branch's six earlier commits, before intake had run.
# SPEC-9 [guard] : with the baseline recorded, a stage end that made no commits
#   past it pushes nothing either.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "every stage's work is saved and pushed at the stage end (#2187)"
setup_test_env "stage-work-saved"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"

# shellcheck source=../../core/pipeline/runner.sh
source "$REPO_ROOT/core/pipeline/runner.sh"
# shellcheck source=../../scripts/lib/run-status-render.sh
source "$REPO_ROOT/scripts/lib/run-status-render.sh"
set +e   # runner.sh turns errexit on; assertions must all run

_ID="$(zb_test_issue)"
REMOTE="$TEST_TEMP_DIR/remote.git"; REPO="$TEST_TEMP_DIR/repo"
git init -q --bare "$REMOTE"
mkdir -p "$REPO"
(
    cd "$REPO" || exit 1
    git init -q -b main .
    git config user.email t@e.st; git config user.name t
    git remote add origin "$REMOTE"
    : > f; git add f; git commit -q -m init
    git push -q -u origin main
) >/dev/null 2>&1
BASELINE="$(git -C "$REPO" rev-parse HEAD)"

STATE="$TEST_TEMP_DIR/state"; mkdir -p "$STATE/artifacts"
export ZBUILD_RUN_START_COMMIT="$BASELINE"
export ZBUILD_STATE_DIR="$STATE"
export ZBUILD_REPO_ROOT="$REPO"
_runner_issue="$_ID"
STATE_BRANCH="zbuild/state/issue-$_ID"

_on_origin() { git -C "$REPO" ls-remote --heads origin "refs/heads/$1" 2>/dev/null | awk '{print $1}'; }

# ─── SPEC-1/2: a FAILED member is snapshotted, and the snapshot is pushed ─────
print_test_section "SPEC-1/2: a failed member's work is snapshotted and pushed"
printf '{"verdict":"degraded","disposition":"interrupted"}\n' > "$STATE/artifacts/test-author-output.json"
( cd "$REPO" && ZBUILD_WORKSPACE_BRANCH="zbuild/issue-$_ID-ci" _CYCLE_TRAP_CYCLE_ID=c _CYCLE_TRAP_ITER=1 \
    _cycle_emit_member_dispatch_complete 1 "test-author" 1 "fail" "failed" ) >/dev/null 2>&1
assert_eq "[SPEC-1] the failed member's artifacts are on the local state branch" "1" \
    "$(git -C "$REPO" rev-parse -q --verify "refs/heads/$STATE_BRANCH" >/dev/null 2>&1 && echo 1 || echo 0)"
if [[ -n "$(_on_origin "$STATE_BRANCH")" ]]; then
    assert_pass "[SPEC-2] the state branch is on origin at the stage end"
else
    assert_fail "[SPEC-2] the state branch was not pushed at the stage end"
fi

# ─── SPEC-3: a configured work branch gets the run's commits ──────────────────
print_test_section "SPEC-3: the work branch is pushed at the stage end"
( cd "$REPO" && echo work > w.txt && git add w.txt && git commit -q -m "stage work" ) >/dev/null 2>&1
HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)"
printf 'more\n' >> "$STATE/artifacts/test-author-output.json"
( cd "$REPO" && ZBUILD_WORKSPACE_BRANCH="zbuild/issue-$_ID-ci" \
    _runner_snapshot_artifacts "$STATE" "build" ) >/dev/null 2>&1
assert_eq "[SPEC-3] the work branch on origin is the run's HEAD" "$HEAD_SHA" \
    "$(_on_origin "zbuild/issue-$_ID-ci")"

# ─── SPEC-4: no work branch declared → nothing pushed at the stage end ───────
print_test_section "SPEC-4: a run with no declared work branch pushes nothing at a stage end"
_state_before="$(_on_origin "$STATE_BRANCH")"
_ci_before="$(git -C "$REPO" ls-remote --heads origin 2>/dev/null | /usr/bin/grep -c -- '-ci$')"
printf 'again\n' >> "$STATE/artifacts/test-author-output.json"
( cd "$REPO" && unset ZBUILD_WORKSPACE_BRANCH && _runner_snapshot_artifacts "$STATE" "test" ) >/dev/null 2>&1
assert_eq "[SPEC-4] no work branch is pushed" "$_ci_before" \
    "$(git -C "$REPO" ls-remote --heads origin 2>/dev/null | /usr/bin/grep -c -- '-ci$')"
assert_eq "[SPEC-4] the state branch on origin did not move" "$_state_before" "$(_on_origin "$STATE_BRANCH")"
assert_eq "[SPEC-4] …but the snapshot was still taken locally" "0" \
    "$(git -C "$REPO" diff --quiet "refs/heads/$STATE_BRANCH" "$_state_before" -- 2>/dev/null && echo 1 || echo 0)"

# ─── SPEC-5: a credential-looking artifact is not pushed ─────────────────────
print_test_section "SPEC-5: an artifact that looks like it carries a credential is not pushed"
printf 'token=ghp_%s\n' "abcdefghijklmnopqrstuvwxyz0123456789" > "$STATE/artifacts/leak.txt"
# A line no earlier step wrote, so "the rest saved" is this push's own.
printf 'spec5\n' >> "$STATE/artifacts/test-author-output.json"
( cd "$REPO" && ZBUILD_WORKSPACE_BRANCH="zbuild/issue-$_ID-ci" _runner_snapshot_artifacts "$STATE" "build" ) >/dev/null 2>&1
git -C "$REPO" fetch -q origin "$STATE_BRANCH" 2>/dev/null
assert_eq "[SPEC-5] origin's state branch holds no leak.txt, and does hold the rest saved" "no|yes" \
    "$(git -C "$REPO" cat-file -e FETCH_HEAD:artifacts/leak.txt 2>/dev/null && echo yes || echo no)|$([[ "$(git -C "$REPO" show FETCH_HEAD:artifacts/test-author-output.json 2>/dev/null)" == *spec5 ]] && echo yes || echo no)"
# SPEC-6: the scan covers artifacts only — the run's code commits still go out.
( cd "$REPO" && echo more > w2.txt && git add w2.txt && git commit -q -m "more work" ) >/dev/null 2>&1
( cd "$REPO" && ZBUILD_WORKSPACE_BRANCH="zbuild/issue-$_ID-ci" _runner_snapshot_artifacts "$STATE" "build" ) >/dev/null 2>&1
assert_eq "[SPEC-6] a credential in artifacts does not hold back the run's commits" \
    "$(git -C "$REPO" rev-parse HEAD)" "$(_on_origin "zbuild/issue-$_ID-ci")"
assert_contains "[SPEC-5] the run's status names the file left out" \
    "$(rsc_render_body "$ZBUILD_EVENTS_JSONL" "$STATE" 2>/dev/null)" "artifacts/leak.txt (github_token)"
rm -f "$STATE/artifacts/leak.txt"
# The next stage end saves with the file gone: the status names only what the latest push left out.
printf 'spec5b\n' >> "$STATE/artifacts/test-author-output.json"
( cd "$REPO" && ZBUILD_WORKSPACE_BRANCH="zbuild/issue-$_ID-ci" _runner_snapshot_artifacts "$STATE" "build" ) >/dev/null 2>&1
assert_eq "[SPEC-5] a later stage end that saves clears the file from the status" "0" \
    "$(rsc_render_body "$ZBUILD_EVENTS_JSONL" "$STATE" 2>/dev/null | /usr/bin/grep -c 'leak.txt' || true)"

# ─── SPEC-7: a scanner that cannot load refuses, it does not pass ────────────
print_test_section "SPEC-7: the credential scan fails closed"
_iso="$TEST_TEMP_DIR/iso/core/state"; mkdir -p "$_iso"
cp "$REPO_ROOT/core/state/artifact-persist.sh" "$_iso/"
mkdir -p "$TEST_TEMP_DIR/clean-art"; printf 'nothing secret\n' > "$TEST_TEMP_DIR/clean-art/a.txt"
# _s7 <gone|here> <lib>: the scan of a clean tree, with the scanner unloaded or not.
_s7() { (
    [[ "$1" == gone ]] && unset -f zbuild_secret_rule_v zbuild_scan_secret_content
    unset _ZBUILD_ARTIFACT_PERSIST_LOADED
    # shellcheck source=/dev/null
    source "$2" 2>/dev/null
    _artifact_persist_find_secret "$(git -C "$REPO" rev-parse --absolute-git-dir)" "$(git -C "$REPO" mktree < /dev/null)"
    [[ $? -eq 1 ]] && echo "PASSED" || echo "REFUSED"
) }
assert_eq "[SPEC-7] with no scanner available the push is refused" "REFUSED" "$(_s7 gone "$_iso/artifact-persist.sh")"
assert_eq "[SPEC-7] ...while with it the same clean tree passes" "PASSED" "$(_s7 here "$REPO_ROOT/core/state/artifact-persist.sh")"

# ─── control: the harness snapshots a PASSING member (so SPEC-1 tests rc, not setup)
( cd "$REPO" && _CYCLE_TRAP_CYCLE_ID=c _CYCLE_TRAP_ITER=1 \
    _cycle_emit_member_dispatch_complete 1 "impact" 0 "pass" "complete" ) >/dev/null 2>&1
assert_eq "[control] a passing member is snapshotted in this harness" "1" \
    "$(git -C "$REPO" rev-parse -q --verify "refs/heads/$STATE_BRANCH" >/dev/null 2>&1 && echo 1 || echo 0)"

# ─── SPEC-8/9: no changes, no save ────────────────────────────────────────────
print_test_section "SPEC-8/9: a stage end with no changes of the run's own pushes nothing"
WB="zbuild/issue-$_ID-prior-ci"
# Earlier work on the branch, ahead of main.
( cd "$REPO" && git checkout -q -b prior main && echo earlier > e.txt && git add e.txt \
    && git commit -q -m "earlier run's work" && git push -q origin "prior:refs/heads/$WB" \
    && git checkout -q --detach main ) >/dev/null 2>&1
PRIOR="$(_on_origin "$WB")"
unset ZBUILD_RUN_START_COMMIT
STATE8="$TEST_TEMP_DIR/state8"; mkdir -p "$STATE8/artifacts"
printf 'x\n' > "$STATE8/artifacts/hydrate-output.json"
( cd "$REPO" && ZBUILD_STATE_DIR="$STATE8" ZBUILD_WORKSPACE_BRANCH="$WB" \
    _runner_snapshot_artifacts "$STATE8" "hydrate" ) >/dev/null 2>&1
assert_eq "[SPEC-8] the earlier work is on origin (fixture live)" "1" "$([[ -n "$PRIOR" ]] && echo 1 || echo 0)"
assert_eq "[SPEC-8] with no starting commit set, the work branch on origin is untouched" \
    "$PRIOR" "$(_on_origin "$WB")"
ZBUILD_RUN_START_COMMIT="$(git -C "$REPO" rev-parse HEAD)"; export ZBUILD_RUN_START_COMMIT
( cd "$REPO" && ZBUILD_STATE_DIR="$STATE8" ZBUILD_WORKSPACE_BRANCH="$WB" \
    _runner_snapshot_artifacts "$STATE8" "plan" ) >/dev/null 2>&1
assert_eq "[SPEC-9] no commits past the baseline, nothing pushed" "$PRIOR" "$(_on_origin "$WB")"

print_test_results
exit $((FAIL > 0))
