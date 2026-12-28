#!/usr/bin/env bash
# Tests: ADR-021 G2 abandon REMOVED (#1208) — a repeated router timeout is NEVER
# fatal and NEVER abandons the cycle.
#
# History: ADR-021 G2 used to abandon the cycle (rc=4, reason=timeout_abandoned)
# on the 2nd consecutive router_timeout member dispatch. Issue #1208 reverses
# that: the ONLY fatal condition is the cycle exhausting max_iterations without a
# clean, passing convergence. A timed-out attempt simply consumes an iteration
# and the cycle retries; the by-severity cascade routes the EXHAUSTION outcome
# (tests failing → outcome failed, a halt; tests passing → outcome unconverged
# →review; both rc=1 since #1850, ADR-054 §4 — they were rc=8 / rc=2). The
# per-member timeout counter + G3 max_turns escalation are retained (see
# cycle-g3-maxturns-escalation-test.sh); only the abandon is gone.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "cycle G2 abandon removed — timeouts never abandon (#1208)"
setup_test_env "cycle-g2-timeout-abandon"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"

# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/template.sh"

FIXT="$REPO_ROOT/tests/fixtures/templates"
STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"

_seed() {
    : > "$ZBUILD_EVENTS_JSONL"
    rm -f "$STATE_FILE" "${STATE_FILE}.bak" "${STATE_FILE}.lock"
    rm -rf "$ZBUILD_STATE_DIR/artifacts"
    # test's finding meant for build, open before the loop: build has work.
    zb_test_hold_loop "$ZBUILD_STATE_DIR/artifacts" test change open
    jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$STATE_FILE"
}

# Mock dispatch driven by a per-stage csv plan. Verdicts:
#   pass | fail | timeout (verdict=error reason=router_timeout, rc=124)
cycle_dispatch_stage() {
    local stage="$1" iter="$2"
    local IFS_save="$IFS"; IFS=';'
    # shellcheck disable=SC2206
    local -a parts=($MOCK_PLAN); IFS="$IFS_save"
    local p sname vlist v="pass"
    for p in "${parts[@]}"; do
        sname="${p%%:*}"; vlist="${p#*:}"
        if [[ "$sname" == "$stage" ]]; then
            IFS=','; # shellcheck disable=SC2206
            local -a vs=($vlist); IFS="$IFS_save"
            local idx=$(( iter - 1 ))
            [[ $idx -ge ${#vs[@]} ]] && idx=$(( ${#vs[@]} - 1 ))
            v="${vs[$idx]}"
            break
        fi
    done
    # A failing test keeps a finding for build open; a pass closes it (audit
    # C1: the loop ends by its records).
    # Each stand-in answers what waits on it, as its records would (D: a
    # member nothing waits on is skipped); one that timed out answers nothing.
    if [[ "$stage" == test && "$v" == fail ]]; then zb_test_turn "$ZBUILD_STATE_DIR/artifacts" test open change
    elif [[ "$v" != timeout ]]; then zb_test_turn "$ZBUILD_STATE_DIR/artifacts" "$stage"; fi
    case "$v" in
        timeout)
            _CYCLE_DISPATCH_VERDICT="error"; _CYCLE_DISPATCH_VERDICT_RAW="error"
            _CYCLE_DISPATCH_STATUS="failed"; _CYCLE_DISPATCH_REASON="router_timeout"
            return 124 ;;
        fail)
            _CYCLE_DISPATCH_VERDICT="fail"; _CYCLE_DISPATCH_VERDICT_RAW="fail"
            _CYCLE_DISPATCH_STATUS="failed"; _CYCLE_DISPATCH_REASON=""
            return 1 ;;
        *)
            _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_VERDICT_RAW="pass"
            _CYCLE_DISPATCH_STATUS="complete"; _CYCLE_DISPATCH_REASON=""
            return 0 ;;
    esac
}
# #2189: the stub plays the test stage, which reports a test count.
# shellcheck source=../lib/cycle-report-stub.sh
source "$REPO_ROOT/tests/lib/cycle-report-stub.sh"
zb_stub_reports_tests test

# ─── T1: repeated timeouts do NOT abandon — run until a round repeats ───────
_seed
load_template "$FIXT/cycle-max-iter.yaml"
MOCK_PLAN="build:timeout,timeout,timeout;test:fail,fail,fail"
set +e; cycle_orchestrator_run "build-test" "$ZBUILD_STATE_DIR" "$STATE_FILE"; rc=$?; set -e
assert_eq "T1: NO abandon; exhausted with failing tests → rc=1, outcome unconverged (a finding still open)" \
    "1 unconverged" "$rc ${_CYCLE_LAST_OUTCOME:-unset}"
if [[ "$_CYCLE_LAST_TERMINATED_REASON" == "timeout_abandoned" ]]; then
    assert_fail "T1: reason is NOT timeout_abandoned (G2 removed)" "$_CYCLE_LAST_TERMINATED_REASON"
else
    assert_pass "T1: reason is not timeout_abandoned (got $_CYCLE_LAST_TERMINATED_REASON)"
fi
ev_ab="$(grep -c '"type":"cycle.member.timeout_abandoned"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; true)"
assert_eq "T1: no cycle.member.timeout_abandoned event (G2 abandon removed)" "0" "$ev_ab"
# Round 2 ran under the raised limit; round 3 would get round 2's input (the
# same records, commit and limit), so the loop stops there (ADR-021 §4, #2888).
n_iter="$(jq -r '.cycle_iterations["build-test"].iter | length' "$STATE_FILE")"
assert_eq "T1: round 2 ran under the raised limit, then no progress: the same input again" "2|no_progress" "$n_iter|$_CYCLE_LAST_TERMINATED_REASON"
# The per-member timeout counter still increments (feeds G3) — event still emits.
ev_to="$(grep -c '"type":"cycle.member.timeout"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; true)"
[[ "$ev_to" -ge 1 ]] \
    && assert_pass "T1: cycle.member.timeout still emitted (counter retained for G3), count=$ev_to" \
    || assert_fail "T1: expected cycle.member.timeout for G3 accounting"

# ─── T2: timeouts but tests pass → never abandoned; out of rounds (audit C2) ──
_seed
load_template "$FIXT/cycle-max-iter.yaml"
MOCK_PLAN="build:timeout,timeout,timeout;test:pass,pass,pass"
set +e; cycle_orchestrator_run "build-test" "$ZBUILD_STATE_DIR" "$STATE_FILE"; rc=$?; set -e
# Audit C2 (ADR-077): a build that timed out in every round broke in every
# round, so no round was done (rc 1), never abandoning early; round 3 would
# get round 2's input, so it stops no_progress (ADR-021 §4, #2888).
assert_eq "T2: timeouts never abandon — rounds run until one would repeat (rc 1), not abandon(4)/halt(8)" \
    "1|2|no_progress" "$rc|$(jq -r '.cycle_iterations["build-test"].iter | length' "$STATE_FILE")|$_CYCLE_LAST_TERMINATED_REASON"
ev_ab="$(grep -c '"type":"cycle.member.timeout_abandoned"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; true)"
assert_eq "T2: still no timeout_abandoned" "0" "$ev_ab"

# ─── T3: no timeouts at all → clean converge ─────────────────────────────────
_seed
load_template "$FIXT/cycle-converges-iter2.yaml"
MOCK_PLAN="build:pass;test:pass"
set +e; cycle_orchestrator_run "build-test" "$ZBUILD_STATE_DIR" "$STATE_FILE"; rc=$?; set -e
assert_eq "T3: clean run → rc=0 (converged)" "0" "$rc"
ev_to="$(grep -c '"type":"cycle.member.timeout"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; true)"
assert_eq "T3: clean run emits no timeout events" "0" "$ev_to"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
