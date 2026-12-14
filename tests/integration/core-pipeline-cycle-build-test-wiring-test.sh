#!/usr/bin/env bash
# Integration test: #511 F2 — concrete build/test cycle wiring.
#
# Verifies (without invoking the real build agent / LLM):
#   1) simple.yaml declares cycle:build_test_cycle and the runner enters
#      cycle-aware dispatch when ZBUILD_CYCLES_ENABLED is unset (auto-enable).
#      (#979: re-pointed from the retired standard.yaml to the shipped default
#      simple.yaml, which carries the same inner build_test_cycle.)
#   2) The test plugin emits test-failures-summary.md on EVERY terminal verdict
#      — pass, fail and error alike (ADR-055 §9, amended #1988). "Ran and found
#      nothing" and "published nothing" are different facts, so absence is a
#      contract violation, not the old #511 F2 "missing == empty" signal.
#   3) _cycle_apply_feedback resolves the from-path through the test plugin's
#      manifest (Pin 2 — manifest-driven, not legacy stage/output path).
#   4) (retired, #2124) the build plugin's bespoke feedback reader — findings
#      reach build as the router's STAGE SUMMARIES block (ADR-055 §9).
#   5) (retired with 4)
#   6) (retired with Pin 14, #1805)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "cycle build/test wiring — integration (#511 F2)"
setup_test_env "cycle-build-test-wiring"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"

# ─── T1: simple.yaml template parsed; cycle declared + auto-detected ────────
# #979: standard.yaml retired. simple.yaml (the shipped default) declares 2
# cycles — design_verify_cycle (ADR-046) and the inner build_test_cycle (this
# test's focus). Its build_test_cycle converges on gate-aggregator and wires the
# consolidated gate feedback (gate-aggregator:gate_feedback → build) — the
# composable-gate successor to standard's test_assessment feedback edge.
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/template.sh"
load_template "$REPO_ROOT/config/templates/simple.yaml"
# #2271: delivery_loop (top level) holding design and build_test_cycle;
# #2369 retired design_verify_cycle, so 2 cycles.
assert_eq "T1: simple.yaml declares 2 cycles (delivery_loop + build_test)" \
    "2" "${#_TPL_CYCLES[@]}"
has_inner=0
for c in "${_TPL_CYCLES[@]}"; do
    [[ "$c" == "build_test_cycle" ]] && has_inner=1
done
assert_eq "T1: inner build_test_cycle is registered" "1" "$has_inner"
# #2271: delivery_loop is the top-level dispatch unit; both inner loops sit in
# it, design first.
has_outer=0
for u in "${_TPL_DISPATCH_UNITS[@]}"; do
    [[ "$u" == "cycle:delivery_loop" ]] && has_outer=1
done
assert_eq "T1: dispatch units include cycle:delivery_loop" "1" "$has_outer"
# Audit D2/D3 (decided with the user 2026-12-14): intake and issue-check run
# in delivery_loop too, each only when something waits on it.
assert_eq "T1: [#1668/SPEC-3] delivery_loop runs intake and issue-check, then build_test_cycle (design first in it), then the lenses (ADR-068 §1)" \
    "intake,issue-check,build_test_cycle,review_lenses" "${_TPL_CYCLE_STAGES_delivery_loop:-}"
# ADR-040 (#1138): the inner cycle's feedback edge is now the consolidated
# gate-aggregator payload (gate-aggregator:gate_feedback → build:gate_feedback)
# — the composable-gate successor to standard's test_assessment feedback.
fb_var="_TPL_CYCLE_FEEDBACK_build_test_cycle"
fb_value="${!fb_var:-}"
# #1979: the wire is retired — gate-feedback.md reaches build as an
# engine-collected summary (#1976). The invariant is now that the producer
# DECLARES it as its summary, which is what makes the engine deliver it.
assert_eq "T1: build_test_cycle declares no feedback edge" "" "$fb_value"
# shellcheck source=../../scripts/lib/manifest-graph.sh
source "$REPO_ROOT/scripts/lib/manifest-graph.sh"
# #1988: the aggregator no longer renders gate detail — each gate publishes its
# own. The invariant is that the GATES declare summaries, which is what makes
# the engine deliver their findings.
for _g in lint-gate coverage-gate mutation-gate; do
    _gm="$REPO_ROOT/config/stages/$_g.yaml"
    _has=0
    while IFS= read -r _r; do
        [[ -n "$_r" ]] || continue
        [[ "$(manifest_graph_output_summary "$_gm" "${_r%%|*}")" == "true" ]] && _has=1
    done < <(manifest_graph_get_outputs "$_gm")
    assert_eq "T1: $_g declares its own summary" "1" "$_has"
done

# ─── T2: test plugin publishes its summary on EVERY terminal verdict ────────
# ADR-055 §9 (amended #1988): a summary states what the stage DID, not what went
# wrong, and is written on pass, fail and skip alike. "This gate ran and found
# nothing" and "this gate published nothing" are different facts; if absence
# were legitimate the pipeline could not tell them apart.
# shellcheck disable=SC1090
export ZBUILD_CURRENT_STAGE=test   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
ART_DIR="$TEST_TEMP_DIR/artifacts-t2"; mkdir -p "$ART_DIR"
SUM="$ART_DIR/test-failures-summary.md"

# T2a: verdict=pass → file PRESENT, stating what the stage did (ADR-055 §9)
rm -f "$SUM"
_test_emit_failures_summary "$SUM" "pass" "0" "0" "all good" "42"
if [[ -s "$SUM" ]]; then
    assert_pass "T2a: pass verdict → summary file PRESENT (ADR-055 §9)"
else
    assert_fail "T2a: pass verdict → summary must still be published" "missing or empty $SUM"
fi
assert_contains "T2a: pass summary records the verdict" "$(cat "$SUM")" "verdict: pass"
assert_contains "T2a: pass summary states no failing assertions" "$(cat "$SUM")" "no failing assertions"

# T2b: verdict=fail with FAIL line → file present, non-empty
rm -f "$SUM"
_test_emit_failures_summary "$SUM" "fail" "3" "1" "FAIL: some test
Expected: foo
Got: bar"
if [[ -s "$SUM" ]]; then
    assert_pass "T2b: fail verdict → summary file present and non-empty"
else
    assert_fail "T2b: fail verdict → summary should exist with content" "missing or empty"
fi
assert_contains "T2b: contains failing line" "$(cat "$SUM")" "FAIL: some test"

# T2c: verdict=error with empty raw output → file PRESENT, and says so.
# The old contract made this ABSENT to avoid an empty-but-present file. §9
# inverts it: absence is what is forbidden now, so the file must exist AND name
# the condition rather than being empty — otherwise "ran, produced nothing
# readable" is indistinguishable from "never ran".
rm -f "$SUM"
_test_emit_failures_summary "$SUM" "error" "0" "2" ""
if [[ -s "$SUM" ]]; then
    assert_pass "T2c: error+empty raw → summary file PRESENT and non-empty"
else
    assert_fail "T2c: error+empty raw must still publish a summary" "missing or empty $SUM"
fi
assert_contains "T2c: error summary records the verdict" "$(cat "$SUM")" "verdict: error"
assert_contains "T2c: error summary names the no-output condition" "$(cat "$SUM")" "no readable test output"

# ─── T3 (#2124): retired — _build_read_prior_assessment is gone; findings reach
# build as the router's STAGE SUMMARIES block (ADR-055 §9). build/plugin.sh is
# still sourced here for T5+.
# shellcheck disable=SC1090
export ZBUILD_CURRENT_STAGE=build   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/agent/build/plugin.sh"

# ─── T4: _cycle_apply_feedback resolves via manifest (Pin 2) ─────────────────
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
T4_STATE_DIR="$TEST_TEMP_DIR/t4-state"
T4_ART_DIR="$T4_STATE_DIR/artifacts"
mkdir -p "$T4_ART_DIR"
# Test plugin manifest declares path: ${artifact_dir}/test-failures-summary.md
# (FLAT — no `test/` subdir). The legacy resolver used artifacts/<stage>/<out>;
# Pin 2 must resolve via the real manifest path.
printf '# real failures summary\n- failed: 7\n' \
    > "$T4_ART_DIR/test-failures-summary.md"
_CYCLE_TRAP_CYCLE_ID="build_test_cycle"
# required=true: the edge resolves only if the manifest's FLAT path is found —
# the legacy artifacts/test/<out> shape would be missing and fail loud.
_CYCLE_FEEDBACK=("test:test_failures_summary|build:prior_test_failures:true")
set +e
_cycle_apply_feedback 2 "$T4_STATE_DIR"
t4_rc=$?
set -e
assert_eq "T4: manifest-driven feedback resolution rc=0" "0" "$t4_rc"
# ADR-068 §8: the edge is checked, never copied.
if [[ -e "$T4_STATE_DIR/cycle-build_test_cycle/iter-2/feedback" ]]; then
    assert_fail "T4: no feedback copy is made (ADR-068 §8)" "copy dir exists"
else
    assert_pass "T4: no feedback copy is made (ADR-068 §8)"
fi

# NB (#1805): the former T5 asserted that `--from-stage build` was refused
# (#511 Pin 14). ADR-021, amended 2026-11-13, retired that refusal: a stage
# inside or after a cycle is a valid --from-stage target, and every cycle the
# run enters starts at round 1. tests/integration/from-stage-in-cycle-test.sh
# checks it.

# NB (#979): the former T6 asserted that the retired standard.yaml's outer
# build_review_cycle dispatched its `review` member on an unconverged inner
# cycle (ADR-026 / Wave 18-B #707). simple.yaml has no build_review_cycle and no
# `review` stage (its post-cycle review is the ADVISORY review_lenses group +
# review-aggregator, never a merge-blocking container). That review-on-unconverged
# container semantic no longer exists, so T6 was removed with the lattice.

# ─── T6 (#1757): a MIXED gate failure reaches build across the real seam ─────
# This walks the chain the #1831 run walked and found broken end-to-end: each
# failing gate's own detail on disk → the prompt build gets. Before #1757 it
# produced an EMPTY body whenever any gate declared a fault. (#2368: the
# gate-aggregator hop is retired; each gate publishes its own detail.)

T6_STATE_DIR="$TEST_TEMP_DIR/t6-state"
T6_ART_DIR="$T6_STATE_DIR/artifacts"
mkdir -p "$T6_ART_DIR"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
for _g in test-results acceptance-gate-result lint-result \
          coverage-result mutation-result; do
    stage_result_write "$T6_ART_DIR/$_g.json" pass "ok"
done
# Two failing gates (#2556: the shape floor is gone).
printf '{"severity":"recoverable","failures":["tautology:SPEC-1"]}\n' > "$T6_ART_DIR/acceptance-gate-result.json"
stage_result_add "$T6_ART_DIR/acceptance-gate-result.json" fail "tautology"
printf '{"test_output":"FAIL tests/unit/sigpipe-antipattern-guard-test.sh"}\n' > "$T6_ART_DIR/test-results.json"
stage_result_add "$T6_ART_DIR/test-results.json" fail "1 test failed"

# #1988: the last hop is the engine's summary collector reading each GATE's own
# detail, not the aggregator's rendering. Re-pointed rather than deleted: this is
# the only proof the payload actually arrives, and the #1831 regression it guards
# — a routing signal producing an EMPTY body — is just as possible here, where it
# would mean a gate published nothing.
#
# The fixture writes the detail artifacts the gate plugins write, so the chain
# under test is still "gate output on disk -> prompt body".
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"

stage_summary_write "$T6_ART_DIR/test-failures-summary.md" "suite" "fail" \
    "FAIL tests/unit/sigpipe-antipattern-guard-test.sh"
# #2677 (ADR-077): test's failures reach later stages as its records, written
# by test's own writer; build sees findings (its manifest's records: sees:).
_test_write_result "$T6_ART_DIR/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/sigpipe-antipattern-guard-test.sh", "reason": "x", "points_at": [],
       "checks": [{"check": "all tiers free of the forbidden-pipe antipattern", "detail": "found 1 occurrence(s)"}]}]' >/dev/null 2>&1
# Build's change record, as a run has before test: what test's findings are
# about (audit D5/F22).
zb_test_change_record "$T6_ART_DIR" scripts/lib/helpers.sh > /dev/null
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=("tests/unit/big-test.sh is a test file far slower than the rest")
ZBUILD_RUN_ID=t6 ZBUILD_STAGE_TRY=1 _test_records_write test "$T6_ART_DIR" "$T6_ART_DIR/test-results.json"
_TEST_SLOW_FINDINGS=()

printf '{"schema_version":1,"stage_statuses":{"test":"failed"},"stage_verdicts":{"test":"fail"}}\n' \
    > "$T6_STATE_DIR/pipeline-state.json"
_TPL_STAGES=(test build)   # #2677 step 4: build creates the changes a failing check is about
T6_BODY="$(zb_test_previous_work "$T6_STATE_DIR/pipeline-state.json" \
    "$REPO_ROOT/plugins" build 2>/dev/null || true)"


assert_gt "T6: build receives a NON-EMPTY gate summary (the #1831 regression)" \
    "${#T6_BODY}" "0"
assert_contains "T6: body carries the failing suite" \
    "$T6_BODY" "sigpipe-antipattern-guard-test.sh"
assert_contains "T6: body carries the failing check build must fix" \
    "$T6_BODY" "all tiers free of the forbidden-pipe antipattern — found 1 occurrence(s)"
assert_contains "T6: the second finding is present too" \
    "$T6_BODY" "a test file far slower than the rest"

print_test_results
