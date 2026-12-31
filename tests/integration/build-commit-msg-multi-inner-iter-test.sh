#!/usr/bin/env bash
# Integration test (#1329): the per-build commit message reflects ALL inner
# route_to_model_loop iterations, composed from the router's summaries-only
# accumulator (_ROUTE_LOOP_ITER_SUMMARIES, newline-separated) + iteration count.
#
# Scenario: 3 inner iterations, each emitting a distinct COMMIT_SUMMARY.
# Expected: exactly one commit whose subject = plan title (the whole-build
# descriptor) and whose body bullets all three per-iteration summaries.
#
# SPEC-1 (CHANGE): commit subject = plan title (cumulative descriptor), not the
#                  last inner iteration's incremental summary.
# SPEC-2 (CHANGE): commit body contains a "- <summary>" bullet per iteration.
# SPEC-3 (GUARD):  exactly one commit created (existing behavior preserved).
# SPEC-4 (CHANGE): commit body contains all 3 iteration summary bullets.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build #1329: multi-inner-iter cumulative COMMIT_SUMMARY"
setup_test_env "build-1329-multi-inner-iter"

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
# These were real issue numbers used as run identity.
_ZB_ID="$(zb_test_issue)"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_RUN_ID="build-1329-$$"
export ZBUILD_ISSUE="$_ZB_ID"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts"

export HOME="$TEST_TEMP_DIR/home"
mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build

# ─── Real git repo ───────────────────────────────────────────────────────────
REPO="$TEST_TEMP_DIR/repo"
mkdir -p "$REPO"
(
    cd "$REPO"
    git init -q
    git config user.email t@t
    git config user.name t
    echo seed > seed.txt
    git add seed.txt
    git -c commit.gpgsign=false commit -q -m "M0 seed"
) >/dev/null

BASELINE="$(git -C "$REPO" rev-parse HEAD)"
export ZBUILD_RUN_START_COMMIT="$BASELINE"
PRE_HEAD="$BASELINE"

ART="$ZBUILD_STATE_DIR/artifacts"
mkdir -p "$ART"

# ─── Stubs ───────────────────────────────────────────────────────────────────
# shellcheck disable=SC2317
_route_loop_close_final_banner() { return 0; }
# shellcheck disable=SC2317
_route_resolve_max_iterations() { echo 1; }
# shellcheck disable=SC2317
apply_scope_redaction() {
    [[ -n "${1:-}" && -n "${2:-}" && -f "$1" ]] && cp -f "$1" "$2"
    return 0
}

# ─── Plan and scope ──────────────────────────────────────────────────────────
# Design's records (#2678): its title, a SPEC and a step, by design's own reply path.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-cmi}" ZBUILD_STAGE_TRY=1 zb_test_design "$ART" $'DSTITL: proposed — cumulative inner-loop commit message test\ntype: title\n\nDSTGT: proposed — the target file is written\ntype: spec\ntag: code\nrequirements: RQTGT-1\nparts: When: build runs\nparts: Then: the target file is written\n\nDSSTEP: proposed — write the target file\ntype: step\nareas: target-file.txt\nserves: DSTGT-1\nwork: the change — serves DSTGT-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null

SCOPE_MANIFEST="$ZBUILD_STATE_DIR/scope-manifest.md"
printf '+ target-file.txt\n' > "$SCOPE_MANIFEST"

DIFF_PATCH="$ART/diff.patch"
SUMMARY_JSON="$ART/build-output.json"

# ─── Stub route_to_model_loop: simulate 3 inner iterations ──────────────────
# Each iteration emits a distinct COMMIT_SUMMARY. Mirroring the real router
# (#1329), the stub sets _ROUTE_LOOP_ITER_SUMMARIES to the newline-separated
# parsed per-iteration summaries plus the iteration count.
ITER3_RESP=$'did iter3 work\nCOMMIT_SUMMARY: polish third item\nLOOP_COMPLETE'
ITER_SUMMARIES=$'add first feature\nfix second bug\npolish third item'

# shellcheck disable=SC2317
route_to_model_loop() {
    local _repo="$3"
    # Simulate the agent writing a file (so a commit is created).
    printf 'implementation\n' > "$_repo/target-file.txt"
    _ROUTE_LOOP_ITERATIONS=3
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_INPUT_TOKENS=15
    _ROUTE_LOOP_OUTPUT_TOKENS=9
    _ROUTE_LOOP_LAST_RESPONSE="$ITER3_RESP"
    _ROUTE_LOOP_ITER_SUMMARIES="$ITER_SUMMARIES"
    return 0
}

# ─── Run build ───────────────────────────────────────────────────────────────
(
    cd "$REPO"
    ZBUILD_CYCLE_ITER=1 _build_stage_run_inner \
        "$SCOPE_MANIFEST" "$ART/design-output.json" \
        "$DIFF_PATCH" "$SUMMARY_JSON" "$ART"
) >/dev/null 2>&1 || true

# ─── Assertions ──────────────────────────────────────────────────────────────

# [SPEC-3] GUARD: exactly one commit created beyond baseline.
POST_HEAD="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo 'no-head')"
if [[ "$POST_HEAD" != "$PRE_HEAD" ]]; then
    assert_pass "[SPEC-3] commit created (HEAD advanced beyond baseline)"
else
    assert_fail "[SPEC-3] commit created" "HEAD unchanged: $PRE_HEAD"
fi
new_commit_count="$(git -C "$REPO" rev-list "${PRE_HEAD}..HEAD" --count 2>/dev/null || echo 0)"
if [[ "$new_commit_count" -eq 1 ]]; then
    assert_pass "[SPEC-3] exactly one new commit (count=$new_commit_count)"
else
    assert_fail "[SPEC-3] exactly one new commit" "got $new_commit_count commits"
fi

COMMIT_SUBJECT="$(git -C "$REPO" log -1 --format='%s' 2>/dev/null || echo '')"
COMMIT_BODY="$(git -C "$REPO" log -1 --format='%b' 2>/dev/null || echo '')"

# [SPEC-1] CHANGE: commit subject = plan title (cumulative), not "polish third item".
assert_eq "[SPEC-1] commit subject = plan title (cumulative descriptor)" \
    "cumulative inner-loop commit message test" "$COMMIT_SUBJECT"

# [SPEC-2] CHANGE: commit body contains a bullet for iter 2's summary.
if grep -q -- '- fix second bug' <<< "$COMMIT_BODY"; then
    assert_pass "[SPEC-2] commit body contains bullet for iter 2 summary"
else
    assert_fail "[SPEC-2] commit body contains bullet for iter 2 summary" \
        "body: $(head -10 <<< "$COMMIT_BODY")"
fi

# [SPEC-4] CHANGE: commit body contains bullets for all 3 iteration summaries.
bullet_count="$(grep -c '^- ' <<< "$COMMIT_BODY" 2>/dev/null || true)"
if [[ "$bullet_count" -eq 3 ]]; then
    assert_pass "[SPEC-4] commit body has 3 bullet lines (one per inner iter)"
else
    assert_fail "[SPEC-4] commit body has 3 bullet lines" \
        "got $bullet_count; body: $COMMIT_BODY"
fi

AUTHOR="$(git -C "$REPO" log -1 --format='%an <%ae>' 2>/dev/null || echo '')"
assert_eq "commit author is zbuild-pipeline" "zbuild-pipeline <pipeline@local>" "$AUTHOR"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
