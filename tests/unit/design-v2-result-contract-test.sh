#!/usr/bin/env bash
# Tests: design plugin result contract (issue #1834; contract 3 since #2366;
# #2678: design keeps its design as records, written by its one take).
# SPEC-1 [change]: success path writes design-verdict.json with result_contract:3,
#                  outcome=pass, no verdict field
# SPEC-2 [change]: error path (the model writes no records) writes
#                  design-verdict.json with result_contract:3, outcome=unusable
# SPEC-3 [guard]:  timeout path writes the disposition as the outcome
# SPEC-4 [change]: manifest declares provides.result_contract:3 and no
#                  config.valid_verdicts
# SPEC-5 [change]: design_stage_run reads the scope manifest from the
#                  ZBUILD_STAGE_INPUTS index when the env var is set
# SPEC-6..8: every other exit path writes a v2 result and design-summary.md
#   SPEC-6  nothing written: unusable — an empty reply, asked again once
#   SPEC-7  a reply its rules refuse, even when asked again: unusable
#   SPEC-8  records that fail design's checks (no SPEC): unusable, the finding
#           kept as design's open record
# SPEC-9 [guard]: a tracked design.md at the repository's root is left
#                  untouched (#1834; #2678: design writes no design.md at all)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "design: the v2 result on every exit path (#1834, #2366)"
setup_test_env "design-v2-result-contract"
export ZBUILD_RUN_ID="design-v2-result" ZBUILD_STAGE_TRY=1
# Source the design plugin so real dependencies load, then override mocks.
# shellcheck source=../../plugins/agent/design/plugin.sh
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

# _MOCK_ROUTER_RC: what the one design call returns (124: out of time).
# _MOCK_REPLY: what the design call answers (empty: nothing). The validator
# answers that every requirement and part holds.
_MOCK_ROUTER_RC=0
GOOD=$'DSWORK: proposed — works\ntype: spec\ntag: no-code\nrequirements: RQWORK-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
_MOCK_REPLY="$GOOD"
route_to_model() {
    if [[ "$2" == *"You are checking whether a DESIGN"* ]]; then
        printf 'RQWORK-1: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n'; return 0
    fi
    printf '%s' "$_MOCK_REPLY"
    return "$_MOCK_ROUTER_RC"
}

_setup_fixture() {
    local dir="$TEST_TEMP_DIR/$1"
    mkdir -p "$dir/state/artifacts"
    git -C "$dir" init --quiet >/dev/null 2>&1
    _F_DIR="$dir" _F_STATE="$dir/state" _F_ARTIFACTS="$dir/state/artifacts"
    _F_SCOPE="$dir/state/scope-manifest.md" _F_SIDECAR="$dir/state/artifacts/design-verdict.json"
    printf 'scope: all\n' > "$_F_SCOPE"
    zb_test_stage_index "$_F_STATE/stage-inputs.json" "intake_records=$(zb_test_requirements "$dir/req/artifacts" '{"requirements":[{"id":"RQWORK-1","text":"It works."}]}')"
    export ZBUILD_REPO_ROOT="$dir" ZBUILD_STAGE_INPUTS="$_F_STATE/stage-inputs.json"
    export ZBUILD_EVENTS_JSONL="$_F_STATE/events.jsonl" ZBUILD_EVENTS_DIR="$_F_STATE"
    : > "$ZBUILD_EVENTS_JSONL"
}
_sc() { jq -r "$1 // \"MISSING\"" "$_F_SIDECAR" 2>/dev/null || echo MISSING; }

# ─── SPEC-1: success ─────────────────────────────────────────────────────────
_setup_fixture t1
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"; _rc=$?
assert_eq "[SPEC-1] success → rc=0" "0" "$_rc"
assert_eq "[SPEC-1] success → design-verdict.json result_contract=3" "3" "$(_sc .result_contract)"
assert_eq "[SPEC-1] success → design-verdict.json has no verdict field (#2366)" "MISSING" "$(_sc .verdict)"
assert_eq "[SPEC-1] success → design-verdict.json outcome=pass" "pass" "$(_sc .outcome)"

# ─── SPEC-2 / SPEC-6: the model writes nothing ───────────────────────────────
_assert_error_path() {   # <spec> <label> <reason> [outcome]
    local spec="$1" label="$2" want_reason="$3" want_disp="${4:-unusable}"
    assert_eq "[$spec] $label → rc=1" "1" "$_rc"
    assert_eq "[$spec] $label → result_contract=3" "3" "$(_sc .result_contract)"
    assert_eq "[$spec] $label → no verdict field (#2366)" "MISSING" "$(_sc .verdict)"
    assert_eq "[$spec] $label → outcome=$want_disp" "$want_disp" "$(_sc .outcome)"
    assert_contains "[$spec] $label → reason" "$(_sc .reason)" "$want_reason"
    if [[ -s "$_F_ARTIFACTS/design-summary.md" ]]; then
        assert_pass "[$spec] $label → design-summary.md written (required:true)"
    else
        assert_fail "[$spec] $label → design-summary.md written (required:true)" "missing or empty: $_F_ARTIFACTS/design-summary.md"
    fi
}
_setup_fixture t2; _MOCK_REPLY=""
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"; _rc=$?
_assert_error_path "SPEC-2" "no records written" "the reply is empty"
_assert_error_path "SPEC-6" "nothing written, asked again once" "the reply is empty"

# ─── SPEC-9 [guard]: a tracked repo-root design.md is left untouched ─────────
_setup_fixture t9; _MOCK_REPLY="$GOOD"
printf '# the project'"'"'s own design notes\n' > "$_F_DIR/design.md"
git -C "$_F_DIR" add design.md >/dev/null 2>&1; git -C "$_F_DIR" -c user.email=t@t -c user.name=t commit -q -m notes >/dev/null 2>&1
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"; _rc=$?
assert_eq "[SPEC-9] the tracked repo-root design.md is left untouched" "0|# the project's own design notes|" \
    "$_rc|$(cat "$_F_DIR/design.md")|$(git -C "$_F_DIR" status --porcelain -- design.md)"

# ─── SPEC-3 [guard]: timeout ─────────────────────────────────────────────────
_setup_fixture t3; _MOCK_REPLY=""; _MOCK_ROUTER_RC=124
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"; _rc=$?
assert_eq "[SPEC-3] timeout → no verdict field (#2366)" "MISSING" "$(_sc .verdict)"
assert_eq "[SPEC-3] timeout → outcome=timed_out (#2187)" "timed_out" "$(_sc .outcome)"
assert_eq "[SPEC-3] timeout → result_contract=3 (guard)" "3" "$(_sc .result_contract)"
_MOCK_ROUTER_RC=0

# ─── SPEC-4 [change]: manifest ───────────────────────────────────────────────
_DM="$REPO_ROOT/plugins/agent/design/manifest.yaml"
assert_eq "[SPEC-4] manifest provides.result_contract=3 (#2366)" "3" "$(grep -m1 'result_contract:' "$_DM" | awk '{print $2}' || true)"
if grep -q 'valid_verdicts' "$_DM" 2>/dev/null; then assert_fail "[SPEC-4] a contract-3 manifest declares no valid_verdicts" "found"
else assert_pass "[SPEC-4] a contract-3 manifest declares no valid_verdicts"; fi

# ─── SPEC-5 [change]: design_stage_run reads its inputs from the index ───────
_setup_fixture t5; _MOCK_REPLY="$GOOD"
# Another run's folder, its scope manifest and inputs where that run keeps them.
_T5="$TEST_TEMP_DIR/t5-run"; mkdir -p "$_T5/artifacts"; cp -R "$_F_ARTIFACTS/." "$_T5/artifacts/"
printf '+ custom/\n' > "$_T5/scope-manifest.md"
zb_test_stage_index "$_F_STATE/stage-inputs.json" "$_T5/artifacts"
mv "$_F_SCOPE" "$TEST_TEMP_DIR/t5-default-scope.md"   # only the index's path can succeed
printf '{}' > "$_F_STATE/pipeline-state.json"
design_stage_run "design" "$_F_STATE/pipeline-state.json"; _rc5=$?
assert_eq "[SPEC-5] design_stage_run uses the index's inputs (rc=0)" "0" "$_rc5"
assert_eq "[SPEC-5] ...and keeps its records" "DSWORK-1" "$(jq -r '[.records[] | select(.fields.type == "spec") | .id] | join(" ")' "$_F_ARTIFACTS/design-records.json" 2>/dev/null)"

# ─── SPEC-7: a reply its rules refuse ────────────────────────────────────────
_setup_fixture t7; _MOCK_REPLY=$'```acceptance\nDSWORK-1[no-code]: works\n```'
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"; _rc=$?
_assert_error_path "SPEC-7" "a reply in the old form" "design's reply could not be used"

# ─── SPEC-8: records that fail design's checks ───────────────────────────────
_setup_fixture t8; _MOCK_REPLY=$'DSDECI: proposed — Minimal.\ntype: decision'
_design_stage_run_inner "$_F_SCOPE" "$_F_ARTIFACTS"; _rc=$?
_assert_error_path "SPEC-8" "no SPEC" "fails"
assert_contains "[SPEC-8] the finding is design's open record" \
    "$(jq -r '.records[] | select(.kind == "finding" and .state == "open") | .text' "$_F_ARTIFACTS/design-records.json" 2>/dev/null)" "the design has no SPEC"

_test_cleanup_hook() { cleanup_test_env; }
print_test_results
exit $((FAIL > 0))
