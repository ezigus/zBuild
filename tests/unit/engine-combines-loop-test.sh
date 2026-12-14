#!/usr/bin/env bash
# tests/unit/engine-combines-loop-test.sh — the engine combines a loop's
# members by the template's rule; gate-aggregator is retired (#2368, ADR-040).
#
# Why: gate-aggregator was a stage whose only job was to combine the other
# members' outcomes into one — the engine's job. The loop now ends by its
# records (audit C1, ADR-077): what is open for one of its stages holds it.
#
#   L1 [change] after each round the loop writes <loop>-summary.md: every
#               member, its outcome and its one-line reason
#   L3 [change] no shipped template has a gate-aggregator stage, and each
#               check is a stage of build_test_cycle
#   L4 [change] no manifest declares `convergence:`; gate-aggregator is gone
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the engine combines a loop's members (#2368)"
setup_test_env "engine-combines-loop"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR/artifacts"
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/template.sh"

STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$STATE_FILE"
SUMMARY="$ZBUILD_STATE_DIR/artifacts/build-test-cycle-summary.md"

cycle_dispatch_stage() {
    local stage="$1" v=pass r="checked it"
    [[ "$stage" == gate-a ]] && { v=fail; r="two problems found"; }
    _CYCLE_DISPATCH_VERDICT="$v"; _CYCLE_DISPATCH_REASON="$r"
    # gate-a finished and judged its work fail (audit C2: a stage that broke
    # leaves its round not done; this one did not break).
    _CYCLE_DISPATCH_STATUS="complete"
    return 0
}

load_template "$REPO_ROOT/tests/fixtures/templates/cycle-two-gates.yaml"
cycle_orchestrator_run "build-test-cycle" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1; rc=$?

print_test_section "L1: the loop's summary"
assert_file_exists "[L1] the loop writes its summary" "$SUMMARY"
_s="$(cat "$SUMMARY" 2>/dev/null)"
assert_contains "[L1] it names the loop and the round" "$_s" "build-test-cycle — round 1"
assert_contains "[L1] every member, its outcome and its reason" "$_s" "- gate-a: fail — two problems found"
assert_contains "[L1] ...each of them" "$_s" "- gate-b: pass — checked it"

print_test_section "L3: the shipped templates"
for _t in "$REPO_ROOT"/config/templates/*.yaml; do
    if grep -qE '^[[:space:]]*-[[:space:]]*gate-aggregator[[:space:]]*$|^gate-aggregator:' "$_t"; then
        assert_fail "[L3] ${_t##*/} has no gate-aggregator stage" "found"
    else
        assert_pass "[L3] ${_t##*/} has no gate-aggregator stage"
    fi
done
# Audit C1: what is open for one of the loop's stages holds it, so each check
# is a stage of build_test_cycle.
_TPL_STAGES=(); _TPL_CYCLES=(); load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1
_req=" "
_lv0=(); _tpl_flow_leaves_v _lv0 build_test_cycle; _req+="${_lv0[*]} "
for _m in test-author build test issue-acceptance; do
    assert_contains "[L3] simple: $_m is a stage of build_test_cycle" "$_req" " $_m "
done
# (C1 review) the leaves fill an array in the caller's shell, nested loops
# included, in flow order: a loop's start costs no process.
_lv=(); _tpl_flow_leaves_v _lv delivery_loop
assert_eq "[L3] delivery_loop's leaves, the inner loop's in its place (intake and issue-check first, audit D2/D3)" "intake issue-check design test-author build test issue-acceptance review_lenses" "${_lv[*]:-}"

print_test_section "L4: no stage declares its own convergence"
_conv="$(grep -l '^convergence:' "$REPO_ROOT"/plugins/*/*/manifest.yaml 2>/dev/null || true)"
assert_eq "[L4] no manifest declares convergence:" "" "$_conv"
assert_eq "[L4] gate-aggregator is gone" "no" "$([[ -e "$REPO_ROOT/plugins/tool/gate-aggregator" ]] && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
