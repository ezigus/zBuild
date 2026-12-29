#!/usr/bin/env bash
# tests/unit/engine-combines-map-test.sh — the engine sums up a map group and
# tells later stages whether any member failed (#2368 part 2, ADR-069).
#
# Why: review-aggregator was a stage whose job was to combine the lenses'
# results into one report — the engine's job. Every later stage already sees
# each lens's own output; what is left for the engine is the group's summary
# and one word for the stages that act on it (pr-delivery's merge policy).
#
#   M1 [change] after a map group the engine writes <group>-summary.md: every
#               element, its outcome and its one-line reason
#   M2 [change] (#2611 R5) the group names every element that did not pass
#               (_ZB_MAP_UNFINISHED; audit C2); ZBUILD_RUN_FLAGGED is retired, never set
#   M5 [change] (#2611 R2) the elements whose result halts the run are named
#               apart (_ZB_MAP_HALTED): rate_limited, unavailable, misconfigured,
#               broken — not one that failed or did not finish
#   M6 [change] (#2611 R7) an element the group's wait stopped is timed_out,
#               not interrupted
#   M8 [change] (#2611 review) each member's own time limit is its own: one
#               member's limit marks only it timed_out, not a member stopped by
#               an outside signal; the marker is keyed on the member's stage
#   M7 [change] (#2611 R6) the group's wait is the stage limit plus the call
#               grace plus a margin, so the element's own limits stop it first
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the engine sums up a map group (#2368 part 2)"
setup_test_env "engine-combines-map"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR/artifacts"
STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
jq -n '{schema_version:1, stage_statuses:{}}' > "$STATE_FILE"
# shellcheck source=../../core/pipeline/strategies/map.sh
source "$REPO_ROOT/core/pipeline/strategies/map.sh"
# shellcheck source=../../core/pipeline/strategies/common.sh
source "$REPO_ROOT/core/pipeline/strategies/common.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"

PLUGINS_ROOT="$REPO_ROOT/plugins"
ART="$ZBUILD_STATE_DIR/artifacts"
# Each work unit "runs" its lens: `b` finds a problem, the others pass.
orch_spawn()    { return 0; }
orch_dispatch() {
    local _e; _e="$(sed -n "s/^plugin_hook_call '[^']*' run '\\([^']*\\)'.*/\\1/p" "$2")"
    if [[ "$_e" == b ]]; then stage_result_write "$ART/lens-$_e.json" fail "a high problem the change introduced"
    else stage_result_write "$ART/lens-$_e.json" pass "nothing found"; fi
    printf 'slot\n'
}
COLLECT_ARGS="$TEST_TEMP_DIR/collect-args"
orch_collect()  { printf '%s\n' "$*" > "$COLLECT_ARGS"; return 0; }
orch_shutdown() { return 0; }
_check_artifact_contract() { return 0; }

# ADR-054: a map lists stages; each member here is a stage of its own (a, b,
# c), running review-lens, whose result is lens-<stage>.json.
_run_map() {
    local _st _list=""
    for _st in "$@"; do
        printf 'id: %s\nruns: review-lens\noutputs:\n  - id: %s_result\n    path: "${artifact_dir}/lens-%s.json"\n    type: json\n    primary: true\n' \
            "$_st" "$_st" "$_st" > "$ZBUILD_STAGES_ROOT/$_st.yaml"
        _list+="$_st"$'\n'
    done
    unset ZBUILD_RUN_FLAGGED
    _strategy_run_map "pool-m" "review_lenses" "$_list" "$STATE_FILE" "$PLUGINS_ROOT" 4 continue >/dev/null 2>&1
}

print_test_section "M1: the group's summary"
_run_map a b c
S="$ART/review_lenses-summary.md"
assert_file_exists "[M1] the engine writes the group's summary" "$S"
assert_contains "[M1] each element, its outcome and its reason" "$(cat "$S" 2>/dev/null)" "- b: fail — a high problem the change introduced"
assert_contains "[M1] ...every one" "$(cat "$S" 2>/dev/null)" "- c: pass — nothing found"

print_test_section "M2: the engine's word for later stages"
assert_eq "[M2] ZBUILD_RUN_FLAGGED is retired: never set" "unset" "${ZBUILD_RUN_FLAGGED:-unset}"
# #1753 named every member that did not pass; audit C2 (ADR-077): a member's own
# fail is not read, so nothing names it — only one that did not finish is named.
assert_eq "[#1753/M3] a member that judged fail is not named for the runner" \
    "unset|" "${_ZB_MAP_NOT_PASSED-unset}|${_ZB_MAP_UNFINISHED:-}"
# Audit C2 (ADR-077): a member's own fail is not read — the group's word is
# failed only when a member failed by the one rule (its log line's; this
# fixture has no template, so the rule cannot read the run: MR10 of
# map-members-reported runs it whole), else pass.
assert_eq "[#1753/M4] every member finished, none failed by the one rule → the group reads pass" "pass" \
    "$(_ZB_MAP_UNFINISHED="" _ZB_MAP_FAILED="" _map_group_verdict)"
assert_eq "[#1753/M4] a member failed by the one rule → the group reads failed" "failed" \
    "$(_ZB_MAP_UNFINISHED="" _ZB_MAP_FAILED="b" _map_group_verdict)"
rm -f "$ART"/lens-*.json
_run_map a c
assert_eq "[#1753/M3] every member passed → nothing to name" "" "${_ZB_MAP_UNFINISHED-unset}"
assert_eq "[#1753/M4] a member that did not finish → the group reads incomplete, even when one failed" "incomplete" \
    "$(_ZB_MAP_UNFINISHED="1 of 2 lenses did not finish: a (timed_out)" _ZB_MAP_FAILED="b" _map_group_verdict)"

# A group's word is its own: an earlier group's members never colour it, even
# when this group ends before it sums its members up (an empty map).
_ZB_MAP_FAILED="old" _ZB_MAP_UNFINISHED="1 of 1 stages did not finish: old (timed_out)"
_strategy_run_map "pool-m" "review_lenses" "" "$STATE_FILE" "$PLUGINS_ROOT" 4 continue >/dev/null 2>&1
assert_eq "[#1753/M4] an empty group after a failed one reads pass, not the earlier group's word" "pass" "$(_map_group_verdict)"

print_test_section "#1753/SPEC-1: any non-pass outcome names the element"
# Requirement: _strategy_run_map names an element in _ZB_MAP_UNFINISHED when ANY member
# has an outcome that is not a finish (audit C2: was _ZB_MAP_NOT_PASSED, any non-pass). The old code only checked `outcome == fail`;
# unfinished outcomes (timed_out, out_of_turns, interrupted) were not flagged.
# New code: `outcome != pass` → flagged=yes.
#
# Three distinct non-pass outcomes are tested so that an implementation
# hard-coding one specific value (e.g. only timed_out) cannot pass all three.

# sub-test: timed_out — lens ran out of time
orch_dispatch() {
    local _e; _e="$(sed -n "s/^plugin_hook_call '[^']*' run '\\([^']*\\)'.*/\\1/p" "$2")"
    if [[ "$_e" == b ]]; then stage_result_write "$ART/lens-$_e.json" timed_out "lens ran out of time"
    else stage_result_write "$ART/lens-$_e.json" pass "nothing found"; fi
    printf 'slot\n'
}
rm -f "$ART"/lens-*.json
_run_map a b c
assert_contains "[#1753/SPEC-1] timed_out outcome → b did not pass" "${_ZB_MAP_UNFINISHED:-}" "b (timed_out)"

# sub-test: out_of_turns — lens exhausted its turn budget
orch_dispatch() {
    local _e; _e="$(sed -n "s/^plugin_hook_call '[^']*' run '\\([^']*\\)'.*/\\1/p" "$2")"
    if [[ "$_e" == b ]]; then stage_result_write "$ART/lens-$_e.json" out_of_turns "lens exhausted turn budget"
    else stage_result_write "$ART/lens-$_e.json" pass "nothing found"; fi
    printf 'slot\n'
}
rm -f "$ART"/lens-*.json
_run_map a b c
assert_contains "[#1753/SPEC-1] out_of_turns outcome → b did not pass" "${_ZB_MAP_UNFINISHED:-}" "b (out_of_turns)"

# sub-test: interrupted — lens was stopped by an outside signal
orch_dispatch() {
    local _e; _e="$(sed -n "s/^plugin_hook_call '[^']*' run '\\([^']*\\)'.*/\\1/p" "$2")"
    if [[ "$_e" == b ]]; then stage_result_write "$ART/lens-$_e.json" interrupted "lens was stopped by signal"
    else stage_result_write "$ART/lens-$_e.json" pass "nothing found"; fi
    printf 'slot\n'
}
rm -f "$ART"/lens-*.json
_run_map a b c
assert_contains "[#1753/SPEC-1] interrupted outcome → b did not pass" "${_ZB_MAP_UNFINISHED:-}" "b (interrupted)"

# sub-tests: remaining non-pass outcomes — prove the requirement is "any non-pass",
# not only the three unfinished cases already tested above. All 10 non-pass outcomes
# from outcome_vocabulary() are covered by [#1753/SPEC-1]: the three above plus
# fail, unusable, throttled, rate_limited, unavailable, misconfigured, broken here.
# No implementation can pass all assertions by hard-coding only a subset.
_spec1_outcome=""
orch_dispatch() {
    local _e; _e="$(sed -n "s/^plugin_hook_call '[^']*' run '\\([^']*\\)'.*/\\1/p" "$2")"
    if [[ "$_e" == b ]]; then stage_result_write "$ART/lens-$_e.json" "$_spec1_outcome" "test: $_spec1_outcome"
    else stage_result_write "$ART/lens-$_e.json" pass "nothing found"; fi
    printf 'slot\n'
}
# Audit C2: fail is a finish, never named (M3 above); the rest did not finish.
for _spec1_outcome in unusable throttled rate_limited unavailable misconfigured broken; do
    rm -f "$ART"/lens-*.json
    _run_map a b c
    assert_contains "[#1753/SPEC-1] $_spec1_outcome outcome → b did not pass" "${_ZB_MAP_UNFINISHED:-}" "b ($_spec1_outcome)"
done
unset _spec1_outcome

print_test_section "M5 (#2611 R2): the elements whose result halts the run"
for _spec1_outcome in rate_limited unavailable misconfigured broken; do
    rm -f "$ART"/lens-*.json; _run_map a b c
    assert_contains "[M5] $_spec1_outcome halts: b is named" "${_ZB_MAP_HALTED:-}" "b ($_spec1_outcome)"
done
for _spec1_outcome in fail timed_out interrupted out_of_turns unusable; do
    rm -f "$ART"/lens-*.json; _run_map a b c
    assert_eq "[M5] $_spec1_outcome does not halt" "" "${_ZB_MAP_HALTED-unset}"
done
unset _spec1_outcome

print_test_section "M6 (#2611 R7): the group's wait stopped it → timed_out"
orch_dispatch() {
    local _e; _e="$(sed -n "s/^plugin_hook_call '[^']*' run '\\([^']*\\)'.*/\\1/p" "$2")"
    if [[ "$_e" == b ]]; then stage_result_write "$ART/lens-$_e.json" interrupted "signal_interrupt"
    else stage_result_write "$ART/lens-$_e.json" pass "nothing found"; fi
    printf 'slot\n'
}
orch_collect() { printf '%s\n' "$*" > "$COLLECT_ARGS"; _ORCH_COLLECT_OUTCOME="timed_out"; return 1; }
rm -f "$ART"/lens-*.json; _run_map a b c
assert_contains "[M6] the summary says timed_out" "$(cat "$S" 2>/dev/null)" "- b: timed_out"
assert_contains "[M6] ...and so does the element not passed" "${_ZB_MAP_UNFINISHED:-}" "b (timed_out)"
assert_contains "[M6] ...and says the group's wait ran out" "$(cat "$S" 2>/dev/null)" "the group's wait for its members ran out"
orch_collect() { printf '%s\n' "$*" > "$COLLECT_ARGS"; _ORCH_COLLECT_OUTCOME="passed"; return 0; }
rm -f "$ART"/lens-*.json; _run_map a b c
assert_contains "[M6] an outside signal stays interrupted" "${_ZB_MAP_UNFINISHED:-}" "b (interrupted)"

print_test_section "M8 (#2611 review): a member's own limit marks only it"
orch_dispatch() {
    local _e; _e="$(sed -n "s/^plugin_hook_call '[^']*' run '\\([^']*\\)'.*/\\1/p" "$2")"
    case "$_e" in
        b|c) stage_result_write "$ART/lens-$_e.json" interrupted "signal_interrupt" ;;
        *)   stage_result_write "$ART/lens-$_e.json" pass "nothing found" ;;
    esac
    printf 'slot\n'
}
mkdir -p "$ZBUILD_STATE_DIR/runtime"
_m8_marker="$(stage_time_limit_marker_path "$STATE_FILE" b)"
: > "$_m8_marker"
rm -f "$ART"/lens-*.json; _run_map a b c
assert_eq "[M8] the marker is the member's own stage's" "$ZBUILD_STATE_DIR/runtime/stage-time-limit.b" "$_m8_marker"
assert_contains "[M8] b, stopped by its own limit, is timed_out" "${_ZB_MAP_UNFINISHED:-}" "b (timed_out)"
assert_contains "[M8] ...and says its own limit stopped it" "$(cat "$S" 2>/dev/null)" "its stage time limit stopped it"
assert_contains "[M8] c, stopped by an outside signal, stays interrupted" "${_ZB_MAP_UNFINISHED:-}" "c (interrupted)"
rm -f "$_m8_marker"

print_test_section "M7 (#2611 R6): the group's wait has the call grace"
ZBUILD_CALL_GRACE_S=300 _run_map a c
assert_contains "[M7] stage limit 900 + grace 300 + margin 30" "$(cat "$COLLECT_ARGS" 2>/dev/null)" "--timeout 1230"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
