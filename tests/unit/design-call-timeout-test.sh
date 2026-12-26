#!/usr/bin/env bash
# Tests: design's one model call runs out of time, or dies (#945, #2186,
# ADR-067 §1 amended).
#
# design makes ONE route_to_model call per run (ADR-067 §1). The call returns
# rc=124 when its time runs out (core/router/route.sh, the verbatim-124 path)
# and rc=137 when it is killed. What design does next depends only on what the
# call left in its reply file (#2186: never a fabricated design; #2678: design's
# records, written to its reply file as it goes):
#   - nothing → no records to take: design's records stay as they were, and the
#     result says why, so the engine runs design again (the template's retry:).
#   - records written before the cut-off → they count: taken and checked.
#
# SPEC coverage:
#   SPEC-1[change]: timeout, nothing written → design's records are kept as they
#                   were and design does not pass
#   SPEC-2[change]: ...→ returns rc=1, and the result is timed_out, which the
#                   engine re-runs (contract 3)
#   SPEC-3[guard]:  ...→ plugin.result emitted with reason=router_timeout
#   SPEC-4[change]: ...→ the summary says design ran out of time before writing
#                   its records, without blaming the infrastructure
#   SPEC-5[guard]:  rc=137 (OOM) → returns rc=1
#   SPEC-6[guard]:  rc=137 (OOM) → plugin.result emitted with reason=router_oom_kill
#   SPEC-7[guard]:  rc=137 (OOM) with no earlier design → no records written
#   SPEC-8[guard]:  rc=0 with a valid design → returns rc=0, outcome pass
#   SPEC-11[guard]: the engine's readers see timed_out / router_timeout
#   SPEC-12[guard]: timeout AFTER the call wrote its records → they are taken,
#                   checked and, passing, the design passes
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design: its one model call runs out of time or dies (ADR-067 §1)"
setup_test_env "design-call-timeout"

# ─── Mock setup ──────────────────────────────────────────────────────────────

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-call-timeout" ZBUILD_STAGE_TRY=1
# Source design plugin first so real route.sh/redaction get loaded, then
# override with mocks.
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=design

# _MOCK_ROUTER_RC: what the call returns (124 = out of time, 137 = killed).
# _MOCK_WRITE: 1 = the model writes a complete design to its reply file before
# it returns, 0 = it writes nothing. The validator answers that it holds.
_MOCK_ROUTER_RC=0
_MOCK_WRITE=0
route_to_model() {
    if [[ "$2" == *"You are checking whether a PLAN"* ]]; then
        printf 'RQWORK-1: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n'; return 0
    fi
    local _t; _t="$(grep -m1 -oE '/[^ ]*design-reply\.txt' <<< "$2")"
    [[ "$_MOCK_WRITE" == 1 && -n "$_t" ]] && printf '%s\n' 'DSWORK: proposed — works' 'type: spec' 'tag: no-code' 'requirements: RQWORK-1' '' \
        'DSWIRE: proposed — none' 'type: wiring' 'files: none' > "$_t"
    return "$_MOCK_ROUTER_RC"
}

# ─── Per-test fixture helper ──────────────────────────────────────────────────
_setup_fixture() {
    local test_id="$1"
    local dir="$TEST_TEMP_DIR/$test_id"
    rm -rf "$dir"
    mkdir -p "$dir"
    git -C "$dir" init --quiet >/dev/null 2>&1
    git -C "$dir" config user.email 'test@example.com' >/dev/null 2>&1
    git -C "$dir" config user.name  'test' >/dev/null 2>&1
    local state_dir="$dir/state"
    local artifact_dir="$state_dir/artifacts"
    mkdir -p "$artifact_dir"
    printf 'scope: all\n' > "$state_dir/scope-manifest.md"
    zb_test_stage_index "$state_dir/stage-inputs.json" "intake_records=$(zb_test_requirements "$dir/req/artifacts" '{"requirements":[{"id":"RQWORK-1","text":"It works."}]}')"
    export ZBUILD_STAGE_INPUTS="$state_dir/stage-inputs.json"
    export ZBUILD_REPO_ROOT="$dir"
    export ZBUILD_EVENTS_JSONL="$state_dir/events.jsonl"
    export ZBUILD_EVENTS_DIR="$state_dir"
    : > "$ZBUILD_EVENTS_JSONL"
    _F_DIR="$dir"
    _F_STATE="$state_dir"
    _F_ARTIFACTS="$artifact_dir"
    _F_SCOPE="$state_dir/scope-manifest.md"
    _F_DESIGN="$artifact_dir/design-output.json"
}

# _run_design_gate — design's own outcome for this call.
_run_design_gate() {
    jq -r '.outcome // "MISSING"' "$_F_ARTIFACTS/design-output.json" 2>/dev/null || echo "MISSING"
}

# ─── SPEC-1..4: out of time, nothing written ─────────────────────────────────
_setup_fixture t1
zb_test_design "$_F_ARTIFACTS" $'DSDECI: proposed — the last design\ntype: decision' > /dev/null
# #2754: its records part; the verdict before it is each try's own.
_recpart() { jq -c '{by, next, records, answers}' "$_F_DESIGN" 2>/dev/null; }
LAST_GOOD="$(_recpart)"
_MOCK_ROUTER_RC=124; _MOCK_WRITE=0
set +e
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"
_rc=$?
set +e

assert_eq "[SPEC-1] timeout, nothing written → design's records are kept as they were" \
    "$LAST_GOOD" "$(_recpart)"
if [[ "$(_run_design_gate)" != "pass" ]]; then
    assert_pass "[SPEC-1b] design does not pass without a new design"
else
    assert_fail "[SPEC-1b] design passed with no new design"
fi
assert_eq "[SPEC-2] → returns rc=1" "1" "$_rc"
_sidecar="$_F_ARTIFACTS/design-output.json"
assert_eq "[SPEC-2] → the result is output version 1 (#2754)" "1" "$(jq -r '.output // "MISSING"' "$_sidecar" 2>/dev/null)"
assert_eq "[SPEC-2] → its outcome is timed_out (the engine re-runs it)" "timed_out" "$(_run_design_gate)"

_ev_to="$(grep '"plugin.result"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)"
if grep -q '"reason":"router_timeout"' <<< "$_ev_to"; then
    assert_pass "[SPEC-3] → plugin.result emitted with reason=router_timeout"
else
    assert_fail "[SPEC-3] → plugin.result reason=router_timeout missing" \
        "events: $(cat "$ZBUILD_EVENTS_JSONL")"
fi

_summ="$(cat "$_F_ARTIFACTS/design-summary.md" 2>/dev/null)"
assert_contains "[SPEC-4] the summary says the call ran out of time before writing the plan's records (#2866: no stage named)" "$_summ" \
    "the call ran out of time before writing the plan's records"
assert_contains "[SPEC-4] ...and that its records are as they were" "$_summ" \
    "The plan's records are as they were."
# shellcheck source=../lib/stage-named.sh
source "$REPO_ROOT/tests/lib/stage-named.sh"
assert_eq "[#2866/DN2] a timed-out try's summary names no stage, under its heading" "" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "$(tail -n +2 "$_F_ARTIFACTS/design-summary.md" 2>/dev/null)")"
if grep -qi "infrastructure" <<< "$_summ"; then
    assert_fail "[SPEC-4] the summary does not blame the infrastructure" "$_summ"
else
    assert_pass "[SPEC-4] the summary does not blame the infrastructure"
fi

# SPEC-11 (#1261, #2366): the engine's readers see that design did not finish.
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"
_dm="$REPO_ROOT/config/stages/design.yaml"
assert_eq "[SPEC-11] runner_read_stage_disposition(design) reads timed_out" \
    "timed_out" "$(runner_read_stage_disposition "$_F_STATE" "$_dm" "design" 1)"
_raw="$(runner_read_stage_verdict_raw "$_F_STATE" "$_dm" "design" 1)"
if [[ -n "$_raw" && "$_raw" != pass ]]; then
    assert_pass "[SPEC-11] runner_read_stage_verdict_raw(design): not a pass ($_raw)"
else
    assert_fail "[SPEC-11] runner_read_stage_verdict_raw(design): not a pass" "got: ${_raw:-<empty>}"
fi
assert_eq "[SPEC-11b] ...with reason router_timeout" \
    "router_timeout" "$(runner_read_stage_reason "$_F_STATE" "$_dm" "design" 1)"

# ─── SPEC-5,6,7: rc=137 (OOM) ────────────────────────────────────────────────
_setup_fixture t2
_MOCK_ROUTER_RC=137; _MOCK_WRITE=0
set +e
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"
_rc=$?
set +e
assert_eq "[SPEC-5] rc=137 → returns rc=1" "1" "$_rc"
if grep -q '"reason":"router_oom_kill"' <<< "$(grep '"plugin.result"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)"; then
    assert_pass "[SPEC-6] rc=137 → plugin.result emitted with reason=router_oom_kill"
else
    assert_fail "[SPEC-6] rc=137 → plugin.result reason=router_oom_kill missing" \
        "events: $(cat "$ZBUILD_EVENTS_JSONL")"
fi
[[ "$(jq -r '(.records // []) | length' "$_F_DESIGN" 2>/dev/null || echo 0)" == 0 ]] \
    && assert_pass "[SPEC-7] rc=137 → no records written (its verdict only, #2754)" \
    || assert_fail "[SPEC-7] rc=137 → records unexpectedly written"

# ─── SPEC-8: rc=0 with a valid design ────────────────────────────────────────
_setup_fixture t3
_MOCK_ROUTER_RC=0; _MOCK_WRITE=1
set +e
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"
_rc=$?
set +e
assert_eq "[SPEC-8] rc=0 with a valid design → returns rc=0" "0" "$_rc"
assert_eq "[SPEC-8] → outcome pass" "pass" "$(_run_design_gate)"

# ─── SPEC-12: out of time AFTER the call wrote a new design ──────────────────
_setup_fixture t5
_MOCK_ROUTER_RC=124; _MOCK_WRITE=1     # the model wrote its design, then was cut off
set +e
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"
_rc=$?
set +e
assert_eq "[SPEC-12] timeout after its records were written → returns rc=0" "0" "$_rc"
assert_eq "[SPEC-12] the records this call wrote are taken" "DSWORK-1" \
    "$(jq -r '[.records[] | select(.fields.type == "spec") | .id] | join(" ")' "$_F_DESIGN" 2>/dev/null)"
assert_eq "[SPEC-12] design checked it (it is complete → pass)" "pass" "$(_run_design_gate)"
_MOCK_ROUTER_RC=0; _MOCK_WRITE=0

_test_cleanup_hook() { cleanup_test_env; }

print_test_results
exit $((FAIL > 0))
