#!/usr/bin/env bash
# tests/lib/cycle-stall-break-fixture.sh — #2191: the shared setup and the stubbed
# dispatch for the build_test_cycle stall-break tests, split across two files so
# neither exceeds the per-file timeout under a loaded CI runner.
# Sourced by core-pipeline-cycle-stall-break-test.sh and
# core-pipeline-cycle-reuse-and-route-back-test.sh AFTER print_test_header.


# shellcheck disable=SC2046  # zb_test_turn's optional words, from $(...), are split on purpose
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"


export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
: > "$ZBUILD_EVENTS_JSONL"

# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
load_template "$REPO_ROOT/config/templates/simple.yaml"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# #2189: the stub below hands over reports through the engine's own extraction —
# sourced explicitly rather than relied on to arrive transitively.
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"
# #2366: results are made with the engine's writer.
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"


# ─── SPEC-3 / SPEC-4 (stall-break vs converge) ───────────────────────────────
# Drive the REAL cycle_orchestrator_run with a stubbed dispatch hook. build always
# emits empty_diff; every member passes but issue-acceptance, whose verdict
# is parameterized; a failing one keeps a finding for build open (audit C1:
# the loop ends by its records). Each stand-in keeps its records as a stage
# does (D, #2738: a member runs when something waits on it): design makes a
# part, test-author a test, build a change in round 1 — and again each round
# under _BUILD_CHANGES; build answers the findings meant for it only in round
# 1 or under _BUILD_ANSWERS (fixed, having changed nothing; _BUILD_ANSWERS=wrong:
# wrong — not reproduced, as #2183's build answered).
_GATE_VERDICT="fail"
# shellcheck disable=SC2317
cycle_dispatch_stage() {
    local _st_stage="$1" _st_iter="$2" _st_state_file="$3"
    local _st_dir; _st_dir="$(dirname "$_st_state_file")"
    local _art="$_st_dir/artifacts"; mkdir -p "$_art"
    _CYCLE_DISPATCH_VERDICT="pass"
    _CYCLE_DISPATCH_VERDICT_RAW="pass"
    _CYCLE_DISPATCH_STATUS="complete"
    _CYCLE_DISPATCH_REASON=""
    case "$_st_stage" in
        design|test-author)
            zb_test_turn "$_art" "$_st_stage" $([[ -s "$_art/$_st_stage-output.json" ]] || { [[ $_st_stage == design ]] && echo make design-part || echo make test; })
            ;;
        build)
            if [[ "$_st_iter" == 1 || -n "${_BUILD_CHANGES:-}" ]]; then zb_test_turn "$_art" build make change
            elif [[ "${_BUILD_ANSWERS:-}" == wrong ]]; then zb_test_turn "$_art" build answer wrong
            elif [[ -n "${_BUILD_ANSWERS:-}" ]]; then zb_test_turn "$_art" build; fi
            # ADR-054/#2366: outcome=pass + data.build_kind=empty_diff
            # #2754: its verdict, ahead of the records its turn wrote.
            stage_result_write "$_art/build-output.json" pass "done_sentinel" \
                '{"schema_version":1,"build_kind":"empty_diff","iterations":1,"terminated_reason":"done_sentinel","files_changed":[]}'
            _CYCLE_DISPATCH_VERDICT="pass"
            _CYCLE_DISPATCH_VERDICT_RAW="pass"
            _CYCLE_DISPATCH_DISPOSITION="complete"
            _CYCLE_DISPATCH_DATA_KIND="empty_diff"
            # #2189: a real dispatch hands the cycle the member's report.
            _CYCLE_DISPATCH_REPORT="$(_verdict_report_from_file "$_art/build-output.json")"
            ;;
        test)
            # _TEST_BREAKS_IN: the rounds its dispatch breaks in (error), else _TEST_VERDICT.
            local _tv="${_TEST_VERDICT:-pass}"; [[ " ${_TEST_BREAKS_IN:-} " == *" $_st_iter "* ]] && _tv=error
            stage_result_write "$_art/test-output.json" "$_tv" mock \
                '{"exit_code":0,"passed":1,"failed":0}'
            _CYCLE_DISPATCH_VERDICT="$_tv"
            _CYCLE_DISPATCH_VERDICT_RAW="$_tv"
            zb_test_turn "$_art" test
            zb_test_hold_loop "$_art" test change "${_TEST_HOLD:-$([[ "${_TEST_VERDICT:-pass}" == fail ]] && echo open || echo close)}"
            # a failing suite is outcome=fail with rc 0 (rc 1 = broken).
            ;;
        acceptance-gate)
            _CYCLE_DISPATCH_VERDICT="${_AG_VERDICT:-pass}"
            _CYCLE_DISPATCH_VERDICT_RAW="${_AG_VERDICT:-pass}"
            ;;
        issue-acceptance)
            stage_result_write "$_art/issue-acceptance-output.json" "$_GATE_VERDICT" x
            zb_test_turn "$_art" issue-acceptance
            _CYCLE_DISPATCH_VERDICT="$_GATE_VERDICT"
            _CYCLE_DISPATCH_VERDICT_RAW="$_GATE_VERDICT"
            zb_test_hold_loop "$_art" issue-acceptance change "$([[ "$_GATE_VERDICT" == fail ]] && echo open || echo close)"
            ;;
        *)
            # shape-floor and the rest: pass (verdict defaults set above).
            :
            ;;
    esac
    return 0
}
# #2189: the stub plays the test stage, which reports a test count.
# shellcheck source=cycle-report-stub.sh
source "$REPO_ROOT/tests/lib/cycle-report-stub.sh"
zb_stub_reports_tests test

_run_cycle() {
    local _label="$1"
    local _sd="$TEST_TEMP_DIR/run-$_label/state"
    mkdir -p "$_sd/artifacts"
    printf '{"schema_version":1,"status":"in_progress"}' > "$_sd/pipeline-state.json"
    # Intake's requirement, as the run starts with it.
    local _rq=""; ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-stall}" zb_rec_new_v _rq "$_sd/artifacts/intake-output.json" intake requirement RQFLAG "the tool reads the flag once" > /dev/null
    : > "$ZBUILD_EVENTS_JSONL"
    set +e
    cycle_orchestrator_run "build_test_cycle" "$_sd" "$_sd/pipeline-state.json"
    _RUN_RC=$?
    set -e
}

# #1208: the #1117 empty-diff STALL-BREAK was REMOVED. "Run all tries": an
# empty_diff that never converges no longer terminates early — the cycle uses ALL
# its iterations (each cheap: build self-yields on an empty diff) and then
# terminates by-severity. Here the mock's `test` stage passes (issue-acceptance
# fails), so exhaustion routes to rc=1, outcome unconverged (→review, reason
# max_iterations), NOT the old reason=stalled / ≤2-iter early break.
