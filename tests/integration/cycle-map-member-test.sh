#!/usr/bin/env bash
# Integration: a map group (the review lenses) as a loop member (#2433, ADR-040).
#
# The lenses run inside the loop, after the build; what they find sends the
# loop round again, to the stages that can fix it.
#   M0 [change]: a template with a map group in a loop's flow loads, and the
#                group folds under the loop's dispatch unit
#   M1 [change] (R5): a lens fails in round 1 and passes in round 2 — the loop
#                converges on round 2
#   M2 [change] (R6): a lens fails in both rounds — the loop stops after round 2,
#                not converged
#   M3 [change] (#2611 R1, ADR-068 §3): a lens that did not finish only does
#                not pass — the loop goes round, as the template says
#   M5 [guard] (#2611 R2, R3): a lens whose result halts the run (the issue
#                itself is wrong) stops it at once, and the stop says so in the
#                lens group's words — not "out of tries"
#   M6 [change] (#2611 R2): a lens unfinished in both rounds — the loop's
#                on_max decides, after round 2
#   M4 [change]: the group's verdict is recorded like any member's
#   [C2] M7 [change] (audit C2): a round in which a member broke is not done,
#                though nothing is open: the loop goes round
#   [C2] [change] (audit C2, ADR-077): the group failed only when a lens broke
#                (did not finish): every lens finished, it is complete
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "cycle-orchestrator — map group as member (#2433)"
assert_not_contains_x() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi; }
setup_test_env "cycle-map-member"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"

# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"

STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
_seed() {
    : > "$ZBUILD_EVENTS_JSONL"
    rm -f "$STATE_FILE" "${STATE_FILE}.bak" "${STATE_FILE}.lock"
    rm -rf "$ZBUILD_STATE_DIR/artifacts"
    jq -n '{schema_version:1, stage_statuses:{}, stage_verdicts:{}, updated_at:"seed"}' > "$STATE_FILE"
}

TPL="$TEST_TEMP_DIR/cycle-map.yaml"
cat > "$TPL" <<'EOF'
id: cycle-map
name: Cycle With Map Member
defaults:
  strategy: fanout

flow:
  - delivery_loop

delivery_loop:
  type: cycle
  flow:
    - build
    - lenses
  max_iterations: 2
  on_max: halt

lenses:
  type: map
  elements: [lens-correctness, lens-scope]
  max_parallel: 2
  on_member_error: continue

build:
EOF

# The stages keep records (audit C1: a loop ends by its records): a lens's
# finding for build holds the loop open until the lens closes it. Each lens is
# a stage that runs the fixture lens, with its own records file and id prefix
# (ADR-078).
zb_test_hold_stage lens:LN:finding
for _s in lens-correctness:LC lens-scope:LS; do
    sed -e "s|/lens-records.json|/${_s%:*}-records.json|" -e "s|^id_prefix: LN|id_prefix: ${_s#*:}|" \
        "$ZBUILD_PLUGINS_ROOT/fixture/lens/manifest.yaml" > "$TEST_TEMP_DIR/${_s%:*}.manifest"
    zb_test_stage_of "$TEST_TEMP_DIR/${_s%:*}.manifest" "${_s%:*}"
done
unset ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN
ART="$ZBUILD_STATE_DIR/artifacts"
# _hold <open|close> — the correctness lens's finding for build.
_hold() {
    local _id=""
    [[ -s "$ART/lens-correctness-records.json" ]] && _id="$(jq -r '[.records[] | select(.state == "open") | .id][0] // ""' "$ART/lens-correctness-records.json")"
    if [[ "$1" == open && -z "$_id" ]]; then
        mkdir -p "$ART"; zb_rec_new_v _id "$ART/lens-correctness-records.json" lens-correctness finding LCHOLD "a test holds the loop open" '{"fix": "change"}' > /dev/null
    elif [[ "$1" == close && -n "$_id" ]]; then
        zb_rec_move "$ART/lens-correctness-records.json" lens-correctness "$_id" closed > /dev/null
    fi
}
RAN="$TEST_TEMP_DIR/ran"
# The leaf member always passes.
cycle_dispatch_stage() {
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_VERDICT_RAW="pass"; _CYCLE_DISPATCH_STATUS="complete"
    _CYCLE_DISPATCH_REASON=""; _CYCLE_DISPATCH_DISPOSITION="complete"; _CYCLE_DISPATCH_REPORT='{}'
    _CYCLE_DISPATCH_DATA_KIND=""
    return 0
}
# The map group's run: how each round ends is $SCENARIO's word for that round
# (pass | fail | unfinished | halted), set the way _map_write_summary sets it;
# any word but pass leaves the lens's finding open.
map_group_run() {
    local round="${ZBUILD_CYCLE_ITER:-1}" word
    printf '%s\n' "$1" >> "$RAN"
    word="$(cut -d, -f"$round" <<< "$SCENARIO")"
    _hold "$([[ "$word" == pass || "$word" == broke ]] && echo close || echo open)"
    _ZB_MAP_UNFINISHED=""; _ZB_MAP_HALTED=""
    case "$word" in
        fail)       : ;;   # a lens that judged fail finished: nothing named (audit C2)
        broke)      _ZB_MAP_UNFINISHED="1 of 2 lenses did not finish: red-team (timed_out)" ;;
        unfinished) _ZB_MAP_UNFINISHED="1 of 2 lenses did not finish: scope (timed_out)" ;;
        halted)     _ZB_MAP_UNFINISHED="1 of 2 lenses did not finish: scope (misconfigured)"
                    _ZB_MAP_HALTED="scope (misconfigured): the issue's R2 contradicts R4" ;;
    esac
    return 0
}
_runs() { [[ -f "$RAN" ]] && wc -l < "$RAN" | tr -d ' ' || printf '0'; }

_TPL_STAGES=(); _TPL_CYCLES=(); _TPL_MAP_GROUPS=()

print_test_section "M0: load + folding"
_seed
rc=0; load_template "$TPL" >/dev/null 2>&1 || rc=$?
assert_eq "M0: the template loads" "0" "$rc"
assert_eq "M0: one dispatch unit, the loop" "cycle:delivery_loop" "${_TPL_DISPATCH_UNITS[*]:-}"
assert_eq "M0: the group is a map member" "map" "${_TPL_STAGE_TYPE_lenses:-}"

print_test_section "M1 (R5): fail, then pass — converges on round 2"
_seed; rm -f "$RAN"; SCENARIO="fail,pass"
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "M1: the loop ends well" "0" "$rc"
assert_eq "M1: converged" "converged" "${_CYCLE_LAST_TERMINATED_REASON:-}"
assert_eq "M1: on round 2" "2" "${_CYCLE_LAST_ITERATIONS:-}"
assert_eq "M1: the lenses ran each round" "2" "$(_runs)"

print_test_section "M4: the group's verdict is recorded"
assert_eq "M4: stage_verdicts.lenses" "pass" "$(jq -r '.stage_verdicts.lenses // "missing"' "$STATE_FILE")"
# Stages at once in a loop (was a parallel group, ADR-039; a map now, ADR-078 §6):
# the group is recorded in the run's state like any member.
assert_eq "[SPEC-11] a group of stages in a loop is recorded in stage_statuses" "complete" "$(jq -r '.stage_statuses.lenses // "missing"' "$STATE_FILE")"
assert_eq "[SPEC-12] a group of stages in a loop is recorded in stage_verdicts" "pass" "$(jq -r '.stage_verdicts.lenses // "missing"' "$STATE_FILE")"

print_test_section "M2 (R6): fail both rounds — stops after round 2"
_seed; rm -f "$RAN"; SCENARIO="fail,fail"
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "M2: the loop does not end well" "1" "$(( rc != 0 ))"
assert_eq "M2: after 2 rounds" "2" "$(_runs)"
if [[ "${_CYCLE_LAST_TERMINATED_REASON:-}" == converged ]]; then
    assert_fail "M2: not converged" "converged"
else
    assert_pass "M2: not converged"
fi
# Audit C2: the lenses' own pass or fail is not read, even as the group's word —
# what they found is their records (it was: the group recorded "fail").
assert_eq "[C2] M2: the group's word is not taken from its lenses' fail" "pass" "$(jq -r '.stage_verdicts.lenses // "missing"' "$STATE_FILE")"
# Audit C2 (ADR-077): every lens finished — the group did not break; what the
# lenses found is records, and keeps the loop going by itself.
assert_eq "[C2] M2: ...yet every lens finished: the group is complete, not failed" "complete" "$(jq -r '.stage_statuses.lenses // "missing"' "$STATE_FILE")"

print_test_section "M3 (#2611 R1): a lens that did not finish only does not pass"
_seed; rm -f "$RAN"; SCENARIO="unfinished,pass"
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "M3: the loop ends well" "0" "$rc"
assert_eq "M3: it went round" "2" "$(_runs)"
assert_eq "M3: converged on round 2" "converged" "${_CYCLE_LAST_TERMINATED_REASON:-}"
_seed; rm -f "$RAN"; SCENARIO="unfinished,unfinished"
cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || true
assert_eq "[C2] M3: a lens that did not finish breaks the group: recorded error" "error|failed" \
    "$(jq -r '"\(.stage_verdicts.lenses // "missing")|\(.stage_statuses.lenses // "missing")"' "$STATE_FILE")"

print_test_section "[C2] M7: a lens that broke and left nothing open still sends the loop round"
_seed; rm -f "$RAN"; SCENARIO="broke,pass"
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "[C2] M7: it went round — a round a member broke in is not done" "2" "$(_runs)"
assert_eq "[C2] M7: ...and converged on round 2" "0|converged" "$rc|${_CYCLE_LAST_TERMINATED_REASON:-}"
_seed; rm -f "$RAN"; SCENARIO="broke,broke"
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "[C2] M7: broke every round — not converged" "1" "$(( rc != 0 ))"
assert_contains "[C2] M7: ...the loop says the lenses broke" "${_CYCLE_LAST_WAITS:-}" "lenses"

print_test_section "M5 (#2611 R2, R3): a lens whose result halts the run stops it at once"
_seed; rm -f "$RAN"; SCENARIO="halted,pass"
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "M5: the run stops" "1" "$(( rc != 0 ))"
assert_eq "M5: no second round" "1" "$(_runs)"
assert_contains "M5: the stop is the lens group's, in its words" "${_CYCLE_LAST_TERMINATED_REASON:-}" \
    "stage_stopped:lenses:scope (misconfigured)"
assert_not_contains_x "M5: not out of tries" "${_CYCLE_LAST_TERMINATED_REASON:-}" "out_of_tries"

print_test_section "M6 (#2611 R2): unfinished in both rounds — on_max decides"
_seed; rm -f "$RAN"; SCENARIO="unfinished,unfinished"
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "M6: the loop does not end well" "1" "$(( rc != 0 ))"
assert_eq "M6: after 2 rounds" "2" "$(_runs)"
assert_not_contains_x "M6: not out of tries" "${_CYCLE_LAST_TERMINATED_REASON:-}" "out_of_tries"


print_test_section "MS2/MS3 (#2743): a member after the group is not weighed when the group stops the round"
TPL_AFTER="$TEST_TEMP_DIR/cycle-map-after.yaml"
sed 's/^    - lenses$/    - lenses\n    - test/; s/^build:$/build:\ntest:/' "$TPL" > "$TPL_AFTER"
_TPL_STAGES=(); _TPL_CYCLES=(); _TPL_MAP_GROUPS=()
load_template "$TPL_AFTER" >/dev/null 2>&1
_after() { jq -r 'select((.type == "cycle.member.dispatch.start" or .type == "cycle.member.skipped") and ((.data.member // .data.stage) == "test")) | 1' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c . || true; }
assert_eq "MS2: the loop's flow has a member after the group" "build,lenses,test" "${_TPL_CYCLE_STAGES_delivery_loop:-}"
_seed; rm -f "$RAN"; SCENARIO="halted"
cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || true
assert_eq "[MS2] the group halted the run" "1" "$(_runs)"
assert_eq "[MS2] the member after it is not weighed" "0" "$(_after)"
_seed; rm -f "$RAN"; SCENARIO="pass"
eval "_ms3_saved_$(declare -f map_group_run)"
unset -f map_group_run
rc=0; cycle_orchestrator_run "delivery_loop" "$ZBUILD_STATE_DIR" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
eval "$(declare -f _ms3_saved_map_group_run | sed '1s/^_ms3_saved_//')"
assert_eq "[MS3] no map strategy loaded: the loop does not end well" "1" "$(( rc != 0 ))"
assert_eq "[MS3] ...the engine says so" "1" \
    "$(jq -r 'select(.type == "cycle.config.invalid" and .data.reason == "no_map_strategy") | 1' "$ZBUILD_EVENTS_JSONL" | grep -c . || true)"
assert_eq "[MS3] ...the group is never started" "0" \
    "$(jq -r 'select(.type == "map.group.start") | 1' "$ZBUILD_EVENTS_JSONL" | grep -c . || true)"
assert_eq "[MS3] ...and the member after it is not weighed" "0" "$(_after)"
cleanup_test_env
print_test_results
exit $((FAIL > 0))
