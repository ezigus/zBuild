#!/usr/bin/env bash
# Integration test: simple.yaml build_test_cycle convergence (B6 #1138, ADR-040;
# #2368: gate-aggregator is retired; audit C1: the loop ends by its records).
#
# SPEC-1: simple.yaml gives build_test_cycle no exit condition of its own
# SPEC-2: the cycle roster is the decomposed gate set
# SPEC-3: cycle converges at iter 2 (issue-acceptance's finding: open in round 1, closed in round 2)
# SPEC-4: convergence is artifact-driven only — no model.route (LLM) events
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "simple.yaml build_test_cycle: convergence on its must-pass gates (#2368)"
setup_test_env "simple-yaml-build-test-convergence"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_RUN_ID="convergence-$$"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"

mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts"
: > "$ZBUILD_EVENTS_JSONL"
printf '{"schema_version":1,"status":"in_progress"}' > "$ZBUILD_STATE_FILE"

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
load_template "$REPO_ROOT/config/templates/simple.yaml"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"

ARTIFACTS_DIR="$ZBUILD_STATE_DIR/artifacts"

# ─── SPEC-1: no exit condition: the loop ends by its records (audit C1) ──────
print_test_section "SPEC-1: build_test_cycle has no exit condition of its own"
assert_eq "[SPEC-1] simple.yaml declares no exit_when, until or abort_when" "0" \
    "$(grep -cE '^[[:space:]]*(exit_when|until|abort_when):' "$REPO_ROOT/config/templates/simple.yaml" || true)"

# ─── SPEC-2: decomposed gate roster ──────────────────────────────────────────
print_test_section "SPEC-2: cycle roster is the decomposed mechanical gate set"

# #1129 Change C (ADR-012): lint/coverage/mutation dropped as cycle members.
assert_eq "[SPEC-2] _TPL_CYCLE_STAGES_build_test_cycle (design runs every round, ADR-068 §1)" \
    "design,test-author,build,test,issue-acceptance" \
    "${_TPL_CYCLE_STAGES_build_test_cycle:-}"

# ─── SPEC-3: fail→pass convergence at iter 2 ─────────────────────────────────
# Stub cycle_dispatch_stage: issue-acceptance's finding for build is open in
# round 1 and closed in round 2. The cycle must converge at iter 2, when
# nothing waits on its stages (not by hitting its rounds).
print_test_section "SPEC-3: open→closed convergence at iter 2 (the records)"

# shellcheck disable=SC2317
cycle_dispatch_stage() {
    local _st_stage="$1" _st_iter="$2" _st_state_file="$3"
    local _st_state_dir; _st_state_dir="$(dirname "$_st_state_file")"
    local _st_art="$_st_state_dir/artifacts"; mkdir -p "$_st_art"

    _CYCLE_DISPATCH_VERDICT="pass"
    _CYCLE_DISPATCH_VERDICT_RAW="pass"
    _CYCLE_DISPATCH_STATUS="complete"
    _CYCLE_DISPATCH_REASON=""

    case "$_st_stage" in
        build)
            # #2754: its turn, then its verdict ahead of the records, by the writer.
            zb_test_turn "$_st_art" build
            stage_result_write "$_st_art/build-output.json" pass built '{"schema_version":1,"iterations":1}' >/dev/null
            ;;
        test)
            stage_result_write "$_st_art/test-output.json" pass passed '{"schema_version":1,"exit_code":0}' >/dev/null
            ;;
        issue-acceptance)
            # Its finding, answered by build, raised again in round 1 and
            # closed in round 2 (D: each stand-in answers what waits on it).
            if [[ "$_st_iter" -le 1 ]]; then zb_test_turn "$_st_art" issue-acceptance open change
            else zb_test_turn "$_st_art" issue-acceptance; fi
            ;;
        *)
            # every other gate passes (defaults above).
            _CYCLE_DISPATCH_VERDICT_RAW="pass"
            ;;
    esac
    return 0
}

# issue-acceptance's finding meant for build, open before the loop: build has work.
zb_test_hold_loop "$ZBUILD_STATE_DIR/artifacts" issue-acceptance change open
set +e
cycle_orchestrator_run "build_test_cycle" "$ZBUILD_STATE_DIR" "$ZBUILD_STATE_FILE"
_ORC_RC=$?
set +e

assert_eq "[SPEC-3] cycle converged (rc=0, not max_iterations)" "0" "$_ORC_RC"
assert_eq "[SPEC-3] terminated reason is converged (not max_iterations)" \
    "converged" "${_CYCLE_LAST_TERMINATED_REASON:-}"
assert_eq "[SPEC-3] cycle ran exactly 2 iterations (fail then pass)" \
    "2" "${_CYCLE_LAST_ITERATIONS:-}"

# ─── SPEC-4: convergence is artifact-driven only (no LLM) ─────────────────────
# The loop's end reads only the members' records, never an LLM call (ADR-037 §3). NB: the flow's gates are
# LLM-free, but acceptance-gate is kind:agent / T1 (it shells negctl+reachability
# mechanically, no model call) — so "no model.route" is the precise invariant,
# not "every gate is a T0 tool".
print_test_section "SPEC-4: no model.route events — convergence uses artifacts only"

if grep -q '"model\.route"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_fail "[SPEC-4] no model.route events in events.jsonl — the loop ends by records only" \
        "LLM was consulted; LLM must not gate convergence"
else
    assert_pass "[SPEC-4] no model.route events in events.jsonl — the loop ends by records only"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
