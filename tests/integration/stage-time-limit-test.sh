#!/usr/bin/env bash
# tests/integration/stage-time-limit-test.sh — the engine stops a stage that
# runs past its time limit (ADR-054, ADR-021).
#
# Why: the per-call limit (router.timeout_s) bounds one model call, but nothing
# bounded a stage: a stage that loops, or a script that hangs, ran forever. The
# engine cannot trust a stage to stop itself (Eric, 2026-10-15). Each stage in
# the template may set `timeout_s:`; the default is 15 minutes.
#
# S1 [change] a stage past its limit is stopped, with everything it started,
#             and its outcome is timed_out. It reads no clock (#2525): its stage
#             waits on something that never comes, so only the limit can end it;
#             the limit, on the engine's timer and named `time-limit`, is fired
#             (ADR-012 §3), so no real limit runs out
# S2 [guard]  a stage inside its limit runs as before: no time-limit record
# S3 [change] the limit is the stage's `timeout_s:`, or 900 seconds when unset
# S4 [change] the shipped templates give the long stages room: build 3600,
#             test 2700, design 1500, test-author 2700 (#2460: one call per try; #2372: the acceptance
#             check runs inside test; ADR-069 §3: design is one call and its
#             coverage call per run)
#             (simple.yaml)
# S5 [change] the stage is told its whole-stage limit in its rules
# S6 [#2910] a stage whose stage file lists no model calls is stopped at its
#             limit, with no call's grace added; one that lists calls gains it
# S7 [#2910] a stage stopped at its limit in a loop says it ran out of time,
#             naming the loop, its round and the try, in its event and its log
# S8 [#2910] a try is stopped only at its template's limit; what a try needs
#             is the stage's longest try that ended, at most that limit (a try
#             stopped at its limit needs all of it), kept per stage and never
#             lowered by short tries
# S9 [#2910] a try the run has no time left to finish is not started: the
#             run stops as at its own limit, and says why; a stage whose tries
#             have been quick starts in the time they need
# S10 [#2910] an end-of-run stage runs whatever time the run has left
# S11 [#2910] a map member not started for want of time stops the run too
# S12 [#2910] the limit is the same whatever else is loaded: the library alone
#             gives a stage with model calls its grace
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
print_test_header "the engine stops a stage past its time limit"
setup_test_env "stage-time-limit"
# The kill under test comes at the limit: no call grace (#2517, ADR-021).
export ZBUILD_CALL_GRACE_S=0

export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR"

TPL="$TEST_TEMP_DIR/t.yaml"
cat > "$TPL" <<'YAML'
id: t
name: time limits
defaults:
  strategy: fanout
flow:
  - slow
  - quick
  - nocalls
  - withcalls
  - big
slow:
  timeout_s: 600
quick:
nocalls:
  timeout_s: 600
withcalls:
  timeout_s: 600
big:
  timeout_s: 3600
YAML
load_template "$TPL" >/dev/null 2>&1

P="$TEST_TEMP_DIR/plugins/agent/sleeper"; mkdir -p "$P"
cat > "$P/manifest.yaml" <<'MF'
id: sleeper
name: Sleeper
kind: agent
version: 0.0.1
hooks:
  run: sleeper_run
provides:
  role: sleeper
  output: 1
outputs:
  - id: sleeper_result
    path: ${artifact_dir}/sleeper-output.json
    type: json
    required: true
    primary: true
MF
cat > "$P/plugin.sh" <<'PL'
sleeper_run() {
    local art; art="$(dirname "$2")/artifacts"; mkdir -p "$art"
    [[ -z "${RAN_MARK:-}" ]] || : > "$RAN_MARK"
    if [[ -n "${BLOCK:-}" ]]; then
        # Waits on something that never comes: only the limit ends the stage.
        tail -f /dev/null &
        printf '%s' "$!" > "$art/child.pid"
        wait
    fi
    source "@RESULT_LIB@"
    stage_result_write "$art/sleeper-output.json" "${OUTCOME:-pass}" "slept"
    [[ "${OUTCOME:-pass}" == pass ]] || return 1
}
PL
sed -i.bak "s|@RESULT_LIB@|$REPO_ROOT/scripts/lib/stage-result.sh|" "$P/plugin.sh"

S="$TEST_TEMP_DIR/state"; mkdir -p "$S/artifacts"
printf '{"schema_version":1}' > "$S/pipeline-state.json"
export ZBUILD_STATE_DIR="$S"

# ── S1 ───────────────────────────────────────────────────────────────────────
# Each try (the stage has one retry) is stopped at its limit; the stage ends on
# the TERM, so its grace is never reached.
_rc=0; BLOCK=1 zb_test_run_firing "$S/artifacts/child.pid" time-limit,time-limit \
    plugin_hook_call "$P" run slow "$S/pipeline-state.json" >/dev/null 2>&1 || _rc=$?
assert_eq "[S1] the limit, fired, stops the stage (not the test's bound, 124, nor a missed fire, 125)" "yes" \
    "$([[ $_rc -ne 124 && $_rc -ne 125 ]] && echo yes || echo "no: $_rc")"
assert_eq "[S1] the dispatch does not report success" "yes" "$([[ $_rc -ne 0 ]] && echo yes || echo no)"
_child="$(cat "$S/artifacts/child.pid" 2>/dev/null)"
assert_eq "[S1] what the stage started is stopped too" "gone" \
    "$([[ -n "$_child" ]] && ! wait_for_gone "$_child" && echo alive || echo gone)"
assert_eq "[S1] its outcome is timed_out" "timed_out" \
    "$(runner_read_stage_disposition "$S" "$P/manifest.yaml" slow "$_rc" 2>/dev/null)"
assert_contains "[S1] the engine says so" "$(cat "$ZBUILD_EVENTS_JSONL")" '"stage.time_limit.reached"'

# ── S2 ───────────────────────────────────────────────────────────────────────
plugin_hook_call "$P" run quick "$S/pipeline-state.json" >/dev/null 2>&1; _rc=$?
assert_eq "[S2] a stage inside its limit succeeds" "0" "$_rc"
assert_eq "[S2] ...and its outcome is its own" "complete" \
    "$(runner_read_stage_disposition "$S" "$P/manifest.yaml" quick "$_rc" 2>/dev/null)"
plugin_hook_call "$P" run slow "$S/pipeline-state.json" >/dev/null 2>&1; _rc=$?
assert_eq "[S2] a stage that hit its limit before runs clean the next time" "complete" \
    "$(runner_read_stage_disposition "$S" "$P/manifest.yaml" slow "$_rc" 2>/dev/null)"

# ── S3 ───────────────────────────────────────────────────────────────────────
assert_eq "[S3] the limit is the stage's timeout_s" "600" "$(template_stage_time_limit slow)"
assert_eq "[S3] ...or 900 seconds when unset" "900" "$(template_stage_time_limit quick)"

# ── S6 ───────────────────────────────────────────────────────────────────────
# The limit it is stopped at, as the engine says it: with a call grace set, a
# stage file that lists no calls gets none; one that lists calls gets it.
_SR="$TEST_TEMP_DIR/stages"; mkdir -p "$_SR"
printf 'id: nocalls\nruns: sleeper\n' > "$_SR/nocalls.yaml"
printf 'id: withcalls\nruns: sleeper\ncalls:\n  main: [read-files]\n' > "$_SR/withcalls.yaml"
_s6() {   # <stage> — the seconds the engine stopped it at
    : > "$ZBUILD_EVENTS_JSONL"
    BLOCK=1 ZBUILD_CALL_GRACE_S=300 ZBUILD_STAGES_ROOT="$_SR" \
        zb_test_run_firing "$S/artifacts/child.pid" time-limit,time-limit \
        plugin_hook_call "$P" run "$1" "$S/pipeline-state.json" >/dev/null 2>&1 || true
    jq -r 'select(.type == "stage.time_limit.reached") | .data.seconds' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | sort -u | tr '\n' ' '
}
assert_eq "[S6] a stage with no model calls is stopped at its own limit" "600 " "$(_s6 nocalls)"
assert_eq "[S6] ...one with model calls gains the call grace" "900 " "$(_s6 withcalls)"

# ── S7 ───────────────────────────────────────────────────────────────────────
: > "$ZBUILD_EVENTS_JSONL"
_s7_rc="$TEST_TEMP_DIR/s7.rc"
_s7_log="$( _rc=0; BLOCK=1 ZBUILD_STAGES_ROOT="$_SR" ZBUILD_CYCLE_ID=build_test_cycle ZBUILD_CYCLE_ITER=2 ZBUILD_STAGE_TRY=1 \
    zb_test_run_firing "$S/artifacts/child.pid" time-limit,time-limit \
    plugin_hook_call "$P" run nocalls "$S/pipeline-state.json" 2>&1 >/dev/null || _rc=$?; printf '%s' "$_rc" > "$_s7_rc" )"
assert_eq "[S7] the run ends by the limits the test fires (not the test's bound, 124, nor a missed fire, 125)" "yes" \
    "$(_r="$(cat "$_s7_rc" 2>/dev/null)"; [[ $_r =~ ^[0-9]+$ && $_r -ne 124 && $_r -ne 125 ]] && echo yes || echo "no: ${_r:-no status}")"
# The stage has one retry: each try is stopped at its limit, the first named here.
assert_eq "[S7] the event names the loop, its round and the try" "build_test_cycle 2 1" \
    "$(jq -rn '[inputs | select(.type == "stage.time_limit.reached")][0] | "\(.data.loop) \(.data.round) \(.data.try)"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null)"
assert_contains "[S7] the log says it ran out of time" "$_s7_log" "nocalls ran out of time"
assert_contains "[S7] ...in its loop, round and try" "$_s7_log" "loop build_test_cycle, round 2, try 1"

# ── S8 ───────────────────────────────────────────────────────────────────────
_limit_of() {   # <stage> — the seconds the engine stops a blocked first try of it at
    : > "$ZBUILD_EVENTS_JSONL"
    # Each try (the stage has one retry) is stopped at its limit.
    BLOCK=1 zb_test_run_firing "$S/artifacts/child.pid" time-limit,time-limit \
        plugin_hook_call "$P" run "$1" "$S/pipeline-state.json" >/dev/null 2>&1 || true
    jq -rs '[.[] | select(.type == "stage.time_limit.reached") | .data.seconds][0] // empty' "$ZBUILD_EVENTS_JSONL" 2>/dev/null
}
_T8="$S/artifacts/stage-times"
_needed() { local v=""; stage_time_needed_v v "$1" "$_T8"; printf '%s' "$v"; }
_t8_reset() { local f; for f in "$_T8".*; do [[ ! -e "$f" ]] || rm -f "$f"; done; }
assert_eq "[S8] with no finished try, a try is stopped at the template's limit" "3600" "$(_limit_of big)"
_t8_reset; plugin_hook_call "$P" run big "$S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[S8] a learned time never stops a try: after a quick try, still the template's limit" "3600" "$(_limit_of big)"
assert_eq "[S8] a try stopped at its limit counts as needing the template's whole limit" "3600" "$(_needed big)"
_t8_reset; OUTCOME=fail plugin_hook_call "$P" run big "$S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[S8] a try that ended counts, passed or not" "yes" "$([[ -s "$_T8.big" ]] && echo yes || echo no)"
_t8_reset; stage_time_record big 700 "$_T8"; stage_time_record big 100 "$_T8"
assert_eq "[S8] what a try needs is the longest try, not the last" "700" "$(_needed big)"
stage_time_record big 5000 "$_T8"
assert_eq "[S8] ...never above the template's limit" "3600" "$(_needed big)"
_t8_reset; stage_time_record big 1500 "$_T8"
for _i in 1 2 3 4 5 6 7 8; do stage_time_record big 1 "$_T8"; done
assert_eq "[S8] ...and no run of short tries lowers it" "1500" "$(_needed big)"
# The eight lenses of a map finish together: each stage's times are its own
# file, so one stage's record never rewrites another's.
_t8_reset; stage_time_record big 700 "$_T8"; stage_time_record slow 90 "$_T8"
assert_eq "[S8] each stage's longest try is kept on its own" "700|90" "$(cat "$_T8.big" 2>/dev/null)|$(cat "$_T8.slow" 2>/dev/null)"

# ── S9 ───────────────────────────────────────────────────────────────────────
_t8_reset   # slow has ended no try yet: it needs its whole limit
_s9_ran="$TEST_TEMP_DIR/s9-ran"
_s9_err="$( RAN_MARK="$_s9_ran" ZBUILD_RUN_DEADLINE=$(( EPOCHSECONDS + 100 )) \
    plugin_hook_call "$P" run slow "$S/pipeline-state.json" 2>&1 >/dev/null )"; _rc=$?
assert_eq "[S9] a try the run cannot finish does not start" "no" "$([[ -e "$_s9_ran" ]] && echo yes || echo no)"
assert_eq "[S9] ...and does not report success" "yes" "$([[ $_rc -ne 0 ]] && echo yes || echo no)"
assert_contains "[S9] ...and says why" "$_s9_err" "not enough time left to finish slow"
assert_eq "[S9] ...and the run stops as at its own limit" "timed_out" "$(_zbuild_abort_reason 2>/dev/null)"
_sent="$(_zbuild_abort_sentinel_path 2>/dev/null)"; [[ -n "$_sent" ]] && rm -f "$_sent"; unset _ZB_ABORT_REASON
RAN_MARK="$_s9_ran" ZBUILD_RUN_DEADLINE=$(( EPOCHSECONDS + 5000 )) \
    plugin_hook_call "$P" run slow "$S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[S9] with time left, the try starts" "yes" "$([[ -e "$_s9_ran" ]] && echo yes || echo no)"
rm -f "$_s9_ran"; stage_time_record slow 50 "$_T8"
RAN_MARK="$_s9_ran" ZBUILD_RUN_DEADLINE=$(( EPOCHSECONDS + 100 )) \
    plugin_hook_call "$P" run slow "$S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[S9] a stage whose tries have been quick starts when the run has time for them" "yes" "$([[ -e "$_s9_ran" ]] && echo yes || echo no)"

# ── S11 ──────────────────────────────────────────────────────────────────────
# A member of a map runs in a script of its own, with only what that script
# loads: not started there, it still stops the run.
source "$REPO_ROOT/core/pipeline/strategies/common.sh"
_t8_reset
_s11_ran="$TEST_TEMP_DIR/s11-ran"
_s11_wu="$(_ZBUILD_ROOT="$REPO_ROOT" _strategy_make_work_unit "$P" slow "$S/pipeline-state.json")"
RAN_MARK="$_s11_ran" ZBUILD_RUN_DEADLINE=$(( EPOCHSECONDS + 100 )) bash "$_s11_wu" >/dev/null 2>&1 || true
assert_eq "[S11] (setup) a map member the run cannot finish does not start" "no" "$([[ -e "$_s11_ran" ]] && echo yes || echo no)"
assert_eq "[S11] ...and the run stops as at its own limit" "timed_out" "$(_zbuild_abort_reason 2>/dev/null)"
_sent="$(_zbuild_abort_sentinel_path 2>/dev/null)"; [[ -n "$_sent" ]] && rm -f "$_sent"; unset _ZB_ABORT_REASON

# ── S10 ──────────────────────────────────────────────────────────────────────
_s10_ran="$TEST_TEMP_DIR/s10-ran"
RAN_MARK="$_s10_ran" ZBUILD_TEARDOWN_SCOPE=release ZBUILD_RUN_DEADLINE="$EPOCHSECONDS" \
    plugin_hook_call "$P" run slow "$S/pipeline-state.json" >/dev/null 2>&1 || true
assert_eq "[S10] an end-of-run stage runs when the run has no time left" "yes" "$([[ -e "$_s10_ran" ]] && echo yes || echo no)"
assert_eq "[S10] ...and does not stop the run" "" "$(_zbuild_abort_reason 2>/dev/null)"

# ── S4 ───────────────────────────────────────────────────────────────────────
# shellcheck disable=SC2043  # one shipped template or stage since #2680
for _t in simple; do
    load_template "$REPO_ROOT/config/templates/$_t.yaml" >/dev/null 2>&1
    _pairs="build:3600 test:2700 test-author:2700 design:2700"
    for _pair in $_pairs; do
        assert_eq "[S4] $_t.yaml: ${_pair%%:*} has ${_pair#*:}s" "${_pair#*:}" "$(template_stage_time_limit "${_pair%%:*}")"
    done
done

# ── S5 ───────────────────────────────────────────────────────────────────────
load_template "$TPL" >/dev/null 2>&1
assert_contains "[S5] the stage is told its whole-stage limit" \
    "$(_stage_block_rules slow "$S" "$P/manifest.yaml")" "The whole stage has 600 seconds."
assert_contains "[S5] ...the default too" \
    "$(_stage_block_rules quick "$S" "$P/manifest.yaml")" "The whole stage has 900 seconds."

# ── S12 ──────────────────────────────────────────────────────────────────────
_s12="$(ZBUILD_CALL_GRACE_S=300 ZBUILD_STAGES_ROOT="$_SR" ZBUILD_CURRENT_STAGE=withcalls _TPL_SOURCE_FILE="" \
    bash -c 'set -u; source "$1/scripts/lib/stage-time-limit.sh"; stage_time_limit_v t withcalls; printf %s "$t"' _ "$REPO_ROOT" 2>/dev/null)"
assert_eq "[S12] the library alone gives a stage with model calls the default limit and its grace" "1200" "$_s12"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
