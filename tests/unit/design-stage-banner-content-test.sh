#!/usr/bin/env bash
# Tests: the run log shows the design design's call wrote — its records, as a
# person reads them — not claude's stdout summary (#825; ADR-018 Pattern 2
# amended in #820: the canonical artifact is the file; #2678: the file is
# design's records). The model call's own block shows its reply; design then
# shows its records, in a block of its own, once a try.
#
# T1 the log shows design's records, not the stdout summary, exactly once
# T3 records that fail design's checks are shown too, then checked
# T4 the whole rendering reaches the log (stage-io trims it downstream)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design: banner OUTPUT shows design.md content (#825)"
setup_test_env "design-banner-content-825"

# Init a git fixture per test (same pattern as design-stray test).
_init_git_fixture() {
    local dir="$1"
    rm -rf "$dir"
    mkdir -p "$dir"
    git -C "$dir" init --quiet >/dev/null 2>&1
    git -C "$dir" config user.email 'test@example.com' >/dev/null
    git -C "$dir" config user.name  'test' >/dev/null
}

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
export ZBUILD_RUN_ID="design-stage-banner" ZBUILD_STAGE_TRY=1
# Source plugin FIRST so its source statements load; then override.
# shellcheck disable=SC1091
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"

# Captures the blocks design shows in the run log (kind computed): the output
# of the last one, and how many there were.
_CAPTURED_BANNER_OUTPUT="$TEST_TEMP_DIR/captured-banner.txt"
_CLOSE_CALL_COUNT_FILE="$TEST_TEMP_DIR/close-call-count"
echo 0 > "$_CLOSE_CALL_COUNT_FILE"
stage_io_begin() { _STAGE_IO_LAST_SEQ=7; return 0; }
stage_io_end() {
    local kind="" output=""
    while [[ $# -gt 0 ]]; do
        case "$1" in --kind) kind="$2"; shift 2 ;; --output) output="$2"; shift 2 ;; *) shift 2 ;; esac
    done
    [[ "$kind" == computed ]] || return 0
    printf '%s' "$output" > "$_CAPTURED_BANNER_OUTPUT"
    echo "$(( $(cat "$_CLOSE_CALL_COUNT_FILE") + 1 ))" > "$_CLOSE_CALL_COUNT_FILE"
    return 0
}

# The model call: it writes MOCK_DESIGN_BODY to its reply file and replies
# with a stdout summary, as claude does; the validator answers that it holds.
route_to_model() {
    if [[ "$2" == *"You are checking whether a DESIGN"* ]]; then
        printf 'RQWORK-1: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n'; return 0
    fi
    local _t; _t="$(grep -m1 -oE '/[^ ]*design-reply\.txt' <<< "$2")"
    printf '%s\n' "$MOCK_DESIGN_BODY" > "$_t"
    printf '%s\n' "${MOCK_LLM_STDOUT_SUMMARY:-Design document written. It covers Decision/Scope/Contracts.}"
    return 0
}

_setup_test_fixture() {
    local test_id="$1"
    FIXTURE_DIR="$TEST_TEMP_DIR/$test_id"
    _init_git_fixture "$FIXTURE_DIR"
    local state_dir="$FIXTURE_DIR/state"
    ARTIFACT_DIR="$state_dir/artifacts"
    mkdir -p "$ARTIFACT_DIR"
    SCOPE_MANIFEST="$state_dir/scope-manifest.md"
    printf 'scope: all\n' > "$SCOPE_MANIFEST"
    zb_test_stage_index "$state_dir/stage-inputs.json" "intake_records=$(zb_test_requirements "$FIXTURE_DIR/req/artifacts" '{"requirements":[{"id":"RQWORK-1","text":"It works."}]}')"
    export ZBUILD_STAGE_INPUTS="$state_dir/stage-inputs.json"
    export ZBUILD_REPO_ROOT="$FIXTURE_DIR"
    export ZBUILD_EVENTS_JSONL="$state_dir/events.jsonl"
    export ZBUILD_EVENTS_DIR="$state_dir"
    : > "$ZBUILD_EVENTS_JSONL"
    : > "$_CAPTURED_BANNER_OUTPUT"
    echo 0 > "$_CLOSE_CALL_COUNT_FILE"
}

GOOD=$'DSWORK: proposed — the migration works by pattern X\ntype: spec\ntag: no-code\nrequirements: RQWORK-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

# ─── T1: the log shows design's records, not the stdout summary ─────────────
_setup_test_fixture t1
MOCK_DESIGN_BODY="$GOOD"
MOCK_LLM_STDOUT_SUMMARY="Design document written. It covers Decision/Scope."
_design_stage_run_inner "$SCOPE_MANIFEST" "$ARTIFACT_DIR" >/dev/null 2>&1; rc=$?
assert_eq "T1: happy path rc=0" "0" "$rc"
assert_contains "T1: the log shows design's records" "$(cat "$_CAPTURED_BANNER_OUTPUT" 2>/dev/null)" "the migration works by pattern X"
if grep -q 'Design document written' "$_CAPTURED_BANNER_OUTPUT" 2>/dev/null; then
    assert_fail "T1: the log does not show the stdout summary" "got: $(head -c 120 "$_CAPTURED_BANNER_OUTPUT")"
else
    assert_pass "T1: the log does not show the stdout summary"
fi
assert_eq "T1: design shows its records exactly once" "1" "$(cat "$_CLOSE_CALL_COUNT_FILE")"

# ─── T3: records that fail design's checks are shown, then checked ──────────
_setup_test_fixture t3
MOCK_DESIGN_BODY=$'DSDECI: proposed — Just prose, no SPEC.\ntype: decision'
_design_stage_run_inner "$SCOPE_MANIFEST" "$ARTIFACT_DIR" >/dev/null 2>&1; rc=$?
assert_eq "T3: records that fail their checks return rc=1" "1" "$rc"
assert_eq "T3: ...with outcome unusable" "unusable" "$(jq -r '.outcome // "MISSING"' "$ARTIFACT_DIR/design-verdict.json" 2>/dev/null || echo MISSING)"
assert_contains "T3: the log shows the records the call wrote" "$(cat "$_CAPTURED_BANNER_OUTPUT" 2>/dev/null)" "Just prose, no SPEC."

# ─── T4: the whole rendering reaches the log ────────────────────────────────
_setup_test_fixture t4
MOCK_DESIGN_BODY="$GOOD"
for n in $(seq 1 60); do MOCK_DESIGN_BODY+=$'\n\n'"DSDECI: proposed — decision $n: use the iterative loop pattern, line $n"$'\ntype: decision'; done
_design_stage_run_inner "$SCOPE_MANIFEST" "$ARTIFACT_DIR" >/dev/null 2>&1; rc=$?
assert_contains "T4: the first decision reaches the log" "$(cat "$_CAPTURED_BANNER_OUTPUT" 2>/dev/null)" "decision 1: use the iterative loop pattern"
assert_contains "T4: ...and the last (stage-io trims downstream)" "$(cat "$_CAPTURED_BANNER_OUTPUT" 2>/dev/null)" "decision 60: use the iterative loop pattern"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
