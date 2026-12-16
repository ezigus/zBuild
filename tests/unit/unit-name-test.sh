#!/usr/bin/env bash
# tests/unit/unit-name-test.sh — every unit that runs has its own name, and two
# units with one name never start together (#1706, ADR-054 §3.1).
#
# Why: a `map:` group hands every member the group's stage name. #2032 run
# 37066151065: the correctness and red-team lenses both timed out, the router
# named its error record from the stage alone (`review_lenses-sync-error`), and
# the second lens's record overwrote the first — red-team's diagnosis was lost.
# Decision (2026-10-03): each member gets its own name at run time, everything a
# member writes or emits is named from it, and a check refuses two units with
# one name at the same time. The group id stays where template settings are
# looked up.
#
# ADR-078: a map lists stages and each runs as itself, so a map member's name
# is its own stage's; a member over platforms is still <stage>.<platform>.
#
# U1 [change] a map member is named by its own stage; a platform member is
#             <stage>.<platform>
# U2 [guard]  a dispatch outside a map is named by its stage alone
# U3 [change] the name lives for one dispatch: a stage dispatched from inside a
#             member is named by its own stage, and nothing is left set after
# U4 [change] an engine event emitted inside a member carries its unit name;
#             an event outside a map carries no `unit` key (envelope unchanged)
# U5 [change] two members' router error records have different file names
# U6 [change] a map whose members would share a name (a stage listed twice) is
#             refused before any member starts, and the refusal names the duplicate
# U7 [change] a map of two stages that run one plugin runs both, each under its
#             own stage's name
# U8 [change] a work unit takes the member's place in the run as its fifth
#             argument, and sets no map element
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every unit has its own name (#1706)"
setup_test_env "unit-name"
unset ZBUILD_CURRENT_STAGE ZBUILD_UNIT ZBUILD_MAP_ELEMENT ZBUILD_MAP_DIMENSION 2>/dev/null || true

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
export ZBUILD_STATE_ROOT="$TEST_TEMP_DIR/state-root"
export ZBUILD_RUN_ID="unit-name-test"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/pipeline/strategies/map.sh
source "$REPO_ROOT/core/pipeline/strategies/map.sh"

# A plugin that records the name it ran under, and can dispatch a nested stage.
SEEN="$TEST_TEMP_DIR/seen.txt"; : > "$SEEN"
P="$TEST_TEMP_DIR/plugins/tool/namer"; mkdir -p "$P"
printf 'id: namer\nkind: tool\nversion: 0.0.1\nhooks:\n  run: namer_run\n' > "$P/manifest.yaml"
for _st in namer plan inner build_matrix lens-correctness lens-red-team lens-security; do zb_test_stage_of "$P/manifest.yaml" "$_st"; done
{
    printf '_NM_SEEN=%q\n_NM_DIR=%q\n' "$SEEN" "$P"
    cat <<'PLUG'
namer_run() {
    printf '%s=%s\n' "${ZBUILD_CURRENT_STAGE:-}" "${ZBUILD_UNIT-<unset>}" >> "$_NM_SEEN"
    if [[ "${NAMER_NEST:-0}" == "1" && "${ZBUILD_CURRENT_STAGE:-}" != "inner" ]]; then
        NAMER_NEST=0 plugin_hook_call "$_NM_DIR" run inner "$2"
    fi
    return 0
}
PLUG
} > "$P/plugin.sh"
SF="$ZBUILD_STATE_DIR/pipeline-state.json"; printf '{}\n' > "$SF"

_unit_of() {   # _unit_of <stage> → the unit name the plugin saw for that stage
    grep -E "^$1=" "$SEEN" | tail -1 | cut -d= -f2-
}

print_test_section "U1: a map member is named by its own stage"
wu="$(_strategy_make_work_unit "$P" lens-correctness "$SF")"
bash "$wu" >/dev/null 2>&1; rm -f "$wu"
assert_eq "[U1] a lens member is its own stage, lens-correctness" "lens-correctness" "$(_unit_of lens-correctness)"
wu="$(_strategy_make_work_unit "$P" build_matrix "$SF" ios)"
bash "$wu" >/dev/null 2>&1; rm -f "$wu"
assert_eq "[U1] a platform member is build_matrix.ios" "build_matrix.ios" "$(_unit_of build_matrix)"

print_test_section "U2: outside a map, the stage name"
( plugin_hook_call "$P" run plan "$SF" ) >/dev/null 2>&1
assert_eq "[U2] a plain dispatch is named by its stage" "plan" "$(_unit_of plan)"

print_test_section "U3: the name lives for one dispatch"
wu="$(_strategy_make_work_unit "$P" build_matrix "$SF" node)"
NAMER_NEST=1 bash "$wu" >/dev/null 2>&1; rm -f "$wu"
assert_eq "[U3] the member is build_matrix.node" "build_matrix.node" "$(_unit_of build_matrix)"
assert_eq "[U3] a stage dispatched inside it is named by its own stage" "inner" "$(_unit_of inner)"
( plugin_hook_call "$P" run plan "$SF" >/dev/null 2>&1; printf '%s' "${ZBUILD_UNIT-<unset>}" ) > "$TEST_TEMP_DIR/after"
assert_eq "[U3] nothing is left set after the dispatch" "<unset>" "$(cat "$TEST_TEMP_DIR/after")"

print_test_section "U4: events carry the unit name"
: > "$ZBUILD_EVENTS_JSONL"
wu="$(_strategy_make_work_unit "$P" build_matrix "$SF" ios)"
bash "$wu" >/dev/null 2>&1; rm -f "$wu"
assert_eq "[U4] a platform member's plugin.run.start names its unit" "build_matrix.ios" \
    "$(jq -r 'select(.type=="plugin.run.start") | .unit // empty' "$ZBUILD_EVENTS_JSONL" | tail -1)"
assert_eq "[U4] ...and keeps its stage" "build_matrix" \
    "$(jq -r 'select(.type=="plugin.run.start") | .stage // empty' "$ZBUILD_EVENTS_JSONL" | tail -1)"
: > "$ZBUILD_EVENTS_JSONL"
wu="$(_strategy_make_work_unit "$P" lens-security "$SF")"
bash "$wu" >/dev/null 2>&1; rm -f "$wu"
assert_eq "[U4] a lens member's event is its own stage's, with no unit key" "lens-security|absent" \
    "$(jq -r 'select(.type=="plugin.run.start") | "\(.stage)|\(if has("unit") then "present" else "absent" end)"' "$ZBUILD_EVENTS_JSONL" | tail -1)"
: > "$ZBUILD_EVENTS_JSONL"
( plugin_hook_call "$P" run plan "$SF" ) >/dev/null 2>&1
assert_eq "[U4] an event outside a map has no unit key" "absent" \
    "$(jq -r 'select(.type=="plugin.run.start") | if has("unit") then "present" else "absent" end' "$ZBUILD_EVENTS_JSONL" | tail -1)"

print_test_section "U5: each member's router error record is its own file"
# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh" >/dev/null 2>&1 || true
_a="$(ZBUILD_CURRENT_STAGE=lens-correctness ZBUILD_UNIT=lens-correctness _route_sync_diag_base 2>/dev/null)"
_b="$(ZBUILD_CURRENT_STAGE=lens-red-team ZBUILD_UNIT=lens-red-team _route_sync_diag_base 2>/dev/null)"
assert_eq "[U5] the correctness lens's record" "lens-correctness-sync-error" "$_a"
if [[ -n "$_a" && "$_a" != "$_b" ]]; then
    assert_pass "[U5] two members' records never share a file"
else
    assert_fail "[U5] two members' records never share a file" "'$_a' vs '$_b'"
fi

print_test_section "U6: a duplicate name is refused before anything starts"
DISPATCHED="$TEST_TEMP_DIR/dispatched"; : > "$DISPATCHED"
# shellcheck disable=SC2329  # called by the strategy
orch_spawn()    { mkdir -p "${TMPDIR:-/tmp}/zbuild-pool-$1/results" "${TMPDIR:-/tmp}/zbuild-pool-$1/pids"; return 0; }
# shellcheck disable=SC2329
orch_dispatch() { printf '%s\n' "$2" >> "$DISPATCHED"; printf 'slot-001\n'; return 0; }
# shellcheck disable=SC2329
orch_collect()  { return 0; }
# shellcheck disable=SC2329
orch_shutdown() { return 0; }
: > "$ZBUILD_EVENTS_JSONL"
_strategy_run_map "pool-u6" review_lenses $'lens-correctness\nlens-security\nlens-correctness' "$SF" "$TEST_TEMP_DIR/plugins" >/dev/null 2>&1; _rc=$?
if [[ $_rc -ne 0 && $_rc -ne 3 ]]; then
    assert_pass "[U6] the map is refused (rc=$_rc)"
else
    assert_fail "[U6] the map is refused" "rc=$_rc"
fi
assert_eq "[U6] no member started" "0" "$(grep -c . "$DISPATCHED" || true)"
assert_contains "[U6] the refusal names the duplicate" \
    "$(cat "$ZBUILD_EVENTS_JSONL" 2>/dev/null)" "lens-correctness"

print_test_section "U7: a map of two stages runs both, each named by its stage"
# Dispatch for real, so each member reports the name it ran under.
# shellcheck disable=SC2329
orch_dispatch() { printf '%s\n' "$2" >> "$DISPATCHED"; bash "$2" >/dev/null 2>&1 || true; printf 'slot-001\n'; return 0; }
: > "$DISPATCHED"; : > "$SEEN"
_strategy_run_map "pool-u7" review_lenses $'lens-correctness\nlens-security' "$SF" "$TEST_TEMP_DIR/plugins" >/dev/null 2>&1; _rc=$?
assert_eq "[U7] the map runs" "0" "$_rc"
assert_eq "[U7] every stage it lists ran" "2" "$(grep -c . "$DISPATCHED" || true)"
assert_eq "[U7] each ran under its own stage's name" "lens-correctness=lens-correctness lens-security=lens-security " \
    "$(grep -E '^lens-' "$SEEN" | sort -u | tr '\n' ' ')"

print_test_section "U8: a work unit takes the member's place, and no map element"
wu="$(_strategy_make_work_unit "$P" lens-correctness "$SF" generic 3.2 2>/dev/null)"
assert_contains "[U8] the fifth argument is the member's place in the run" "$(cat "$wu" 2>/dev/null)" "ZBUILD_STAGE_IO_SEQ_LABEL='3.2'"
assert_eq "[U8] ...and it sets no map element" "0" "$(grep -c ZBUILD_MAP_ELEMENT "$wu" 2>/dev/null || true)"
rm -f "$wu"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
