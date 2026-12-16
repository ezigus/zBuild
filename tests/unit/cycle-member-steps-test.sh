#!/usr/bin/env bash
# tests/unit/cycle-member-steps-test.sh — how a loop's round goes on after each
# of its members' steps (#2743: _cycle_iter_dispatch split into named steps,
# ADR-076 §5). Each case puts a member after the one that ends the round, so a
# round that went on where it should have stopped shows: that member is weighed.
#
# MS1 [guard] a member whose requirement failed ends the round: the members
#     after it are not weighed (ADR-068 §3, #2640)
# MS2 [guard] a map group whose lens halts the run stops the round at once: the
#     members after it are not weighed (#2611)
# MS3 [guard] a map member with no map strategy loaded ends the loop in error,
#     saying so, and the members after it are not weighed
# MS4 [guard] on resume, a member already complete in the round being resumed
#     is not run again (#1805 DSCMBR-1)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "cycle-orchestrator — what a round does after each member's step (#2743)"
setup_test_env "cycle-member-steps"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
ART="$ZBUILD_STATE_DIR/artifacts"
RAN="$TEST_TEMP_DIR/ran"

_seed() {
    : > "$ZBUILD_EVENTS_JSONL"; : > "$RAN"
    rm -f "$STATE_FILE" "${STATE_FILE}.bak" "${STATE_FILE}.lock"
    rm -rf "$ART"
    jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}, updated_at:"seed"}' > "$STATE_FILE"
}
_load() {
    _TPL_STAGES=(); _TPL_CYCLES=(); _TPL_MAP_GROUPS=()
    unset ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN
    load_template "$1" >/dev/null 2>&1
}
# _weighed <member> <round> — the engine's events for <member> in <round>:
# dispatched, skipped or held back. 0 when the round never reached it.
_weighed() {
    jq -r --arg m "$1" --arg i "$2" 'select((.type == "cycle.member.dispatch.start" or .type == "cycle.member.skipped" or .type == "cycle.member.not_run") and .data.iter == $i and ((.data.member // .data.stage) == $m)) | 1' \
        "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c . || true
}
_dispatched() { grep -cx "$1" "$RAN" || true; }

# The stage hook: test-author fails when FAILS names it; every other stage passes.
cycle_dispatch_stage() {
    printf '%s\n' "$1" >> "$RAN"
    _CYCLE_DISPATCH_REASON=""; _CYCLE_DISPATCH_REPORT='{}'; _CYCLE_DISPATCH_DATA_KIND=""
    if [[ " ${FAILS:-} " == *" $1 "* ]]; then
        _CYCLE_DISPATCH_VERDICT="fail"; _CYCLE_DISPATCH_VERDICT_RAW="fail"
        _CYCLE_DISPATCH_STATUS="failed"; _CYCLE_DISPATCH_DISPOSITION="complete"
        return 1
    fi
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_VERDICT_RAW="pass"
    _CYCLE_DISPATCH_STATUS="complete"; _CYCLE_DISPATCH_DISPOSITION="complete"
    return 0
}
# The map group's run (the strategy's own is not under test): its lens halts the run.
map_group_run() {
    printf '%s\n' "$1" >> "$RAN"
    _ZB_MAP_UNFINISHED="1 of 2 lenses did not finish: scope (misconfigured)"
    _ZB_MAP_HALTED="scope (misconfigured): the issue's R2 contradicts R4"
    return 0
}

print_test_section "MS1: a member whose requirement failed ends the round"
TPL1="$TEST_TEMP_DIR/requires.yaml"
cat > "$TPL1" <<'EOF'
id: requires-steps
flow:
  - delivery_loop
delivery_loop:
  type: cycle
  flow:
    - test-author
    - build
    - test
  max_iterations: 1
  on_max: halt
test-author:
build:
  requires: [test-author]
test:
EOF
_load "$TPL1"
_seed
# test's finding waits on the stage that writes tests: test-author has work.
zb_test_hold_loop "$ART" test test open
FAILS="test-author" cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || true
assert_eq "[MS1] test-author ran in round 1" "1" "$(_dispatched test-author)"
assert_eq "[MS1] build, which requires it, is held back" "1" "$(_weighed build 1)"
assert_eq "[MS1] build is not run" "0" "$(_dispatched build)"
assert_eq "[MS1] the member after build is not weighed in round 1" "0" "$(_weighed test 1)"

print_test_section "MS2: a map group whose lens halts the run stops the round"
TPL2="$TEST_TEMP_DIR/map.yaml"
cat > "$TPL2" <<'EOF'
id: map-steps
defaults:
  strategy: fanout
flow:
  - delivery_loop
delivery_loop:
  type: cycle
  flow:
    - build
    - lenses
    - test
  max_iterations: 1
  on_max: halt
lenses:
  type: map
  elements: [lens-correctness, lens-scope]
  max_parallel: 2
  on_member_error: continue
build:
test:
EOF
_load "$TPL2"
_seed
# test's finding meant for build: build has work.
zb_test_hold_loop "$ART" test change open
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "[MS2] the lens group ran" "1" "$(_dispatched lenses)"
assert_eq "[MS2] the run stops" "1" "$(( rc != 0 ))"
assert_contains "[MS2] the stop is the lens group's" "${_CYCLE_LAST_TERMINATED_REASON:-}" "stage_stopped:lenses"
assert_eq "[MS2] the member after the group is not weighed" "0" "$(_weighed test 1)"

print_test_section "MS3: a map member with no map strategy loaded"
_load "$TPL2"
_seed
zb_test_hold_loop "$ART" test change open
eval "_ms3_saved_$(declare -f map_group_run)"
unset -f map_group_run
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
eval "$(declare -f _ms3_saved_map_group_run | sed '1s/^_ms3_saved_//')"
assert_eq "[MS3] the loop does not end well" "1" "$(( rc != 0 ))"
assert_eq "[MS3] the engine says the map strategy is not loaded" "1" \
    "$(jq -r 'select(.type == "cycle.config.invalid" and .data.reason == "no_map_strategy") | 1' "$ZBUILD_EVENTS_JSONL" | grep -c . || true)"
assert_eq "[MS3] the group is never started" "0" \
    "$(jq -r 'select(.type == "map.group.start") | 1' "$ZBUILD_EVENTS_JSONL" | grep -c . || true)"
assert_eq "[MS3] the member after the group is not weighed" "0" "$(_weighed test 1)"

print_test_section "MS4: on resume, a member already complete is not run again"
TPL4="$TEST_TEMP_DIR/resume.yaml"
cat > "$TPL4" <<'EOF'
id: resume-steps
flow:
  - delivery_loop
delivery_loop:
  type: cycle
  flow:
    - prep
    - build
  max_iterations: 1
  on_max: halt
prep:
build:
EOF
_load "$TPL4"
_seed
# The interrupted round: prep (a member that keeps no records, so never skipped
# as one nothing waits on) finished in it.
jq '.stage_statuses.prep = "complete" | .cycle_iterations.delivery_loop.current_iter = 1' "$STATE_FILE" > "$STATE_FILE.tmp" \
    && mv "$STATE_FILE.tmp" "$STATE_FILE"
_ZBUILD_RESUME_ACTIVE=true cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || true
assert_eq "[MS4] prep is not run again" "0" "$(_dispatched prep)"
assert_eq "[MS4] the round goes on to build" "1" "$(_weighed build 1)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
