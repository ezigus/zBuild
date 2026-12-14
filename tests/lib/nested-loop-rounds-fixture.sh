#!/usr/bin/env bash
# tests/lib/nested-loop-rounds-fixture.sh — #2310: the shared setup for the
# nested-loop-rounds tests (#2271, ADR-068), split across two files so neither
# nears the per-file timeout under the parallel integration tier: the nested
# template, the stubbed dispatch, and the _run/_count helpers.
# Sourced by nested-loop-rounds-test.sh and nested-loop-rounds-build-test.sh
# AFTER setup_test_env.

# shellcheck disable=SC2046  # zb_test_turn's optional words, from $(...), are split on purpose
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

TPL="$TEST_TEMP_DIR/nested.yaml"
cat > "$TPL" <<'EOF'
id: nested-rounds
name: Nested loop rounds
defaults:
  strategy: fanout

flow:
  - intake
  - outer_loop

outer_loop:
  type: cycle
  flow:
    - design_loop
    - impact
    - build_loop
  max_iterations: 2
  on_max: halt

design_loop:
  type: cycle
  flow:
    - design
    - design_gate
  max_iterations: 2
  on_max: halt

build_loop:
  type: cycle
  flow:
    - build
    - test
  max_iterations: 3
  on_max: continue

intake:
design:
design_gate:
impact:
build:
test:
EOF

LOG="$TEST_TEMP_DIR/dispatch.log"
ART="$ZBUILD_STATE_DIR/artifacts"
# A loop ends by its records (audit C1), and a member runs when something
# waits on it (audit D): each stand-in takes its turn as a real stage's records
# show it (zb_test_turn) — design answers intake's requirement and makes its
# parts, the gate judges them, build makes a change, test judges it; one that
# fails keeps its finding open (for design, for build).
zb_test_hold_stage design_gate:DG:finding:design_gate
_m="$ZBUILD_PLUGINS_ROOT/fixture/design_gate/manifest.yaml"
awk '{ print } /^  creates:/ { print "  sees: [design-part]" }' "$_m" > "$_m.n" && mv -f "$_m.n" "$_m"
zb_test_stages "$ZBUILD_PLUGINS_ROOT"
OUTER_ROUND_FILE="$TEST_TEMP_DIR/outer-round"
# The stub: DESIGN_GATE=pass|fail|fail-first-round, TEST=pass|fail|broken|breaks
# (breaks: takes its turn, then its dispatch breaks — error, as a try that
# times out — every time).
# shellcheck disable=SC2329  # called by the orchestrator
cycle_dispatch_stage() {
    local stage="$1" iter="$2"
    printf '%s|iter=%s\n' "$stage" "$iter" >> "$LOG"
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"; _CYCLE_DISPATCH_REPORT="{}"
    _CYCLE_DISPATCH_DISPOSITION=""; _CYCLE_DISPATCH_REASON=""
    case "$stage" in
        design)
            # Count outer rounds by design's own round-1 dispatches.
            [[ "$iter" == "1" ]] && printf 'x' >> "$OUTER_ROUND_FILE"
            zb_test_turn "$ART" design $([[ -s "$ART/design-records.json" ]] || echo make design-part) ;;
        design_gate)
            case "${DESIGN_GATE:-pass}" in
                fail) _CYCLE_DISPATCH_VERDICT="fail" ;;
                fail-first-round)
                    [[ "$(wc -c < "$OUTER_ROUND_FILE" | tr -d ' ')" == "1" ]] && _CYCLE_DISPATCH_VERDICT="fail" ;;
            esac
            zb_test_turn "$ART" design_gate $([[ "$_CYCLE_DISPATCH_VERDICT" == fail ]] && echo open design-part) ;;
        build)
            zb_test_turn "$ART" build $([[ -s "$ART/build-records.json" ]] || echo make change) ;;
        test)
            if [[ "${TEST:-pass}" == "broken" ]]; then
                # ADR-068 §3 (amended 2026-10-26): a result that halts the run.
                _CYCLE_DISPATCH_VERDICT="fail"
                _CYCLE_DISPATCH_DISPOSITION="broken"
                _CYCLE_DISPATCH_REASON="test changed the repository: /repo/stray"
            elif [[ "${TEST:-pass}" == "fail" ]]; then
                _CYCLE_DISPATCH_VERDICT="fail"
                _CYCLE_DISPATCH_REPORT='{"tests":{"total":3,"failed":1}}'
            fi
            zb_test_turn "$ART" test $([[ "$_CYCLE_DISPATCH_VERDICT" == fail ]] && echo open change)
            if [[ "${TEST:-pass}" == "breaks" ]]; then
                _CYCLE_DISPATCH_VERDICT="error"; _CYCLE_DISPATCH_STATUS="failed"; return 1
            fi ;;
    esac
    return 0
}

_run() {   # _run → rc of the outer loop; the dispatch log is left in $LOG
    : > "$LOG"; : > "$OUTER_ROUND_FILE"; : > "$ZBUILD_EVENTS_JSONL"
    local sf="$ZBUILD_STATE_DIR/pipeline-state.json"
    rm -f "$sf" "$sf.bak" "$sf.lock"
    rm -rf "$ART"
    # Intake's requirement, as a run starts with it: it waits on design
    # (audit D: a member runs when something waits on it).
    local _rq=""; ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-nested}" ZBUILD_STAGE_TRY=1 zb_rec_new_v _rq "$ART/intake-records.json" intake requirement RQFLAG "the tool reads the flag once" > /dev/null
    # A test's own records before the loop, when it seeds any (_run_seed).
    if declare -F _run_seed >/dev/null; then _run_seed; fi
    jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$sf"
    _TPL_STAGES=(); _TPL_CYCLES=()
    load_template "$TPL" >/dev/null 2>&1 || { echo "load_template failed" >&2; return 99; }
    cycle_orchestrator_run outer_loop "$ZBUILD_STATE_DIR" "$sf" >/dev/null 2>&1
}
_count() { grep -c "^$1|iter=$2\$" "$LOG" || true; }
