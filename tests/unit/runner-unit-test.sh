#!/usr/bin/env bash
# Tests: core/pipeline/runner.sh — flag parsing, --resume, state export, ZBUILD_STATE_FILE
# cross-check; issue #368.
#
# Strategy: test runner.sh by executing it as a subprocess with mocked dependencies
# so we can exercise argument parsing and early-exit paths without requiring a full
# live environment. For state-export tests we source just the flag-parsing layer
# using a thin wrapper approach.
set -euo pipefail

SCRIPT_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "core/pipeline/runner — flag parsing + state export (#368)"

setup_test_env "core-pipeline-runner"

# #1921 follow-up: reserved test identity (zb_test_issue). These were real
# issue numbers; a run keyed to one writes fabricated prior work onto that
# issue's state branch. Only identity positions and the strings DERIVED from
# them are swept — a bare number elsewhere is not an identity.
_ZB_ID1="$(zb_test_issue)"
_ZB_ID2="$(zb_test_issue)"

# ── Environment shared by all subprocess tests ────────────────────────────────
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODEL_TIER="${ZBUILD_MODEL_TIER:-T1}"
export NO_GITHUB=true
export GIT_TERMINAL_PROMPT=0
mkdir -p "$ZBUILD_STATE_DIR" "$ZBUILD_PLUGINS_ROOT" "$TEST_TEMP_DIR/events"

# #978: sections 10-11 drive a real template. They used to pin --template
# standard (retired in #979); convert them to a MINIMAL fixture the test owns.
# The runner resolves a template by id from $PWD/.zbuild/templates (the #1270
# overlay seam), so the overlay-aware helpers below run with CWD = a temp repo
# carrying the fixture. The template-agnostic flag-parsing sections (1-9, 12-14)
# keep the plain helpers — they exit before template resolution.
OVERLAY_REPO="$(setup_git_temp_repo tpl-overlay-repo)"
install_template_overlay "$OVERLAY_REPO" runner-state-dir-minimal

# Helper: run runner.sh with CWD = the overlay repo (so a fixture template id
# resolves) and capture stdout+stderr.
_run_runner_in_overlay() {
    ( cd "$OVERLAY_REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" "$@" ) 2>&1 || true
}

# Helper: run runner.sh with CWD = the overlay repo and capture only exit code.
_run_runner_rc_in_overlay() {
    local rc=0
    ( cd "$OVERLAY_REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" "$@" ) >/dev/null 2>&1 || rc=$?
    echo "$rc"
}

# Helper: run runner.sh in subprocess and capture only exit code
_run_runner_rc() {
    local rc=0
    bash "$REPO_ROOT/core/pipeline/runner.sh" "$@" >/dev/null 2>&1 || rc=$?
    echo "$rc"
}

# Helper: run runner.sh with an extra env var set in the subprocess
_run_runner_rc_env() {
    local envvar="$1"; shift
    local rc=0
    env "$envvar" bash "$REPO_ROOT/core/pipeline/runner.sh" "$@" >/dev/null 2>&1 || rc=$?
    echo "$rc"
}

# #1850 (ADR-054 §4): a usage error exits 1 (it was 2); the message says what.
# ─── Section 1: missing required argument → exit 1 ───────────────────────────
print_test_section "Section 1: missing --issue and --goal → exit 1"

rc="$(_run_runner_rc)"
assert_eq "no args → exit 1" "1" "$rc"

# ─── Section 2: --help exits 0 ───────────────────────────────────────────────
print_test_section "Section 2: --help → exit 0"

rc="$(_run_runner_rc --help)"
assert_eq "--help → exit 0" "0" "$rc"

# ─── Section 3: -h exits 0 ───────────────────────────────────────────────────
rc="$(_run_runner_rc -h)"
assert_eq "-h → exit 0" "0" "$rc"

# ─── Section 4: unknown argument → exit 1 ────────────────────────────────────
print_test_section "Section 4: unknown argument → exit 1"

rc="$(_run_runner_rc --bogus-flag)"
assert_eq "unknown arg → exit 1" "1" "$rc"

# ─── Section 5: --issue missing value → exit 1 ───────────────────────────────
print_test_section "Section 5: --issue with no value → exit 1"

rc="$(_run_runner_rc --issue)"
assert_eq "--issue with no value → exit 1" "1" "$rc"

# ─── Section 6: --goal missing value → exit 1 ────────────────────────────────
print_test_section "Section 6: --goal with no value → exit 1"

rc="$(_run_runner_rc --goal)"
assert_eq "--goal with no value → exit 1" "1" "$rc"

# ─── Section 7: --template missing value → exit 1 ────────────────────────────
print_test_section "Section 7: --template with no value → exit 1"

rc="$(_run_runner_rc --template)"
assert_eq "--template with no value → exit 1" "1" "$rc"

# ─── Section 8: --from-stage without --resume → exit 1 ──────────────────────
print_test_section "Section 8: --from-stage without --resume → exit 1"

rc="$(_run_runner_rc --issue "$_ZB_ID1" --from-stage intake)"
assert_eq "--from-stage without --resume → exit 1" "1" "$rc"

# ─── Section 9: --from-stage with no value → exit 1 ─────────────────────────
print_test_section "Section 9: --from-stage with no value → exit 1"

rc="$(_run_runner_rc --issue "$_ZB_ID1" --resume --from-stage)"
assert_eq "--from-stage with no value → exit 1" "1" "$rc"

# ─── Section 10: --resume with no existing state file → exit 1 ───────────────
print_test_section "Section 10: --resume with no state file → exit 1"

unset ZBUILD_STATE_FILE
rm -f "$ZBUILD_STATE_DIR/pipeline-state.json"
rc="$(_run_runner_rc_in_overlay --template runner-state-dir-minimal --issue "$_ZB_ID1" --resume)"
assert_eq "--resume + no state file → exit 1" "1" "$rc"

# ─── Section 11: --dry-run prints plan, exits 0 ──────────────────────────────
print_test_section "Section 11: --dry-run exits 0 with plan output"

out="$(_run_runner_in_overlay --template runner-state-dir-minimal --issue "$_ZB_ID2" --dry-run 2>&1)" || true
rc="$(_run_runner_rc_in_overlay --template runner-state-dir-minimal --issue "$_ZB_ID2" --dry-run)"
assert_eq "--dry-run → exit 0" "0" "$rc"
assert_contains "--dry-run output mentions 'dry-run'" "$out" "dry-run"

# ─── Section 11b: a map stands for its stages (ADR-078 §5) ──────────────────
# The plan and the pre-run contract check see the stages a map lists, not the map.
print_test_section "Section 11b: --dry-run and the contract check see a map's stages"
printf 'id: map-dry\nname: Map dry\nextends: simple\ndefaults:\n  strategy: fanout\nflow:\n  - intake\n  - lenses\nlenses:\n  type: map\n  elements:\n    - lens-security\n    - lens-sre\n' \
    > "$OVERLAY_REPO/.zbuild/templates/map-dry.yaml"
out="$(_run_runner_in_overlay --template map-dry --issue "$_ZB_ID2" --dry-run)"
assert_contains "--dry-run lists a map's stage" "$out" "stage: lens-sre"
assert_eq "...not the map as a stage" "no" "$([[ "$out" == *"stage lenses has no stage file"* ]] && echo yes || echo no)"
_sr11="$TEST_TEMP_DIR/stages-11b"; cp -R "$REPO_ROOT/config/stages" "$_sr11"
sed -i.bak 's/  - id: lens_sre_result/  - id: lens_security_result/' "$_sr11/lens-sre.yaml"
out="$(ZBUILD_STAGES_ROOT="$_sr11" ZBUILD_CONTRACT_VALIDATOR=enforce _run_runner_in_overlay --template map-dry --issue "$_ZB_ID2" --dry-run)"
assert_contains "the contract check reads a map's stages: an output id two of them declare is refused" "$out" "lens_security_result"

# ─── Section 12: ZBUILD_STATE_FILE issue mismatch → exit 1 ───────────────────
print_test_section "Section 12: ZBUILD_STATE_FILE with wrong issue → exit 1"

MISMATCH_STATE="$TEST_TEMP_DIR/state/mismatch-state.json"
# issue:7 is deliberately NOT the id the run is started with — this fixture
# exists to trip the mismatch guard, so it must stay different.
jq -n '{schema_version:1,run_id:"r1",issue:7,stage_statuses:{},
         current_iteration:0,self_heal_count:{},
         scope_manifest_hash:"",cost_ledger_pointer:0,
         claim_lease_id:"",plugin_state:{},
         status:"in_progress",
         updated_at:"2026-01-01T00:00:00Z"}' > "$MISMATCH_STATE"

rc="$(_run_runner_rc_env "ZBUILD_STATE_FILE=$MISMATCH_STATE" --issue "$_ZB_ID1")"
assert_eq "ZBUILD_STATE_FILE issue mismatch → exit 1" "1" "$rc"
_mm_out="$(env "ZBUILD_STATE_FILE=$MISMATCH_STATE" bash "$REPO_ROOT/core/pipeline/runner.sh" --issue "$_ZB_ID1" 2>&1)" || true
assert_contains "ZBUILD_STATE_FILE issue mismatch → says so" "$_mm_out" "(mismatch)"

# ─── Section 13: ZBUILD_STATE_FILE with corrupt JSON → exit 1 ────────────────
print_test_section "Section 13: ZBUILD_STATE_FILE with corrupt JSON → exit 1"

CORRUPT_STATE="$TEST_TEMP_DIR/state/corrupt-state.json"
printf 'not valid json {{{\n' > "$CORRUPT_STATE"
rc="$(_run_runner_rc_env "ZBUILD_STATE_FILE=$CORRUPT_STATE" --issue "$_ZB_ID1")"
assert_eq "ZBUILD_STATE_FILE corrupt JSON → exit 1" "1" "$rc"

# ─── Section 14: ZBUILD_STATE_FILE matching issue passes the cross-check ──────
print_test_section "Section 14: ZBUILD_STATE_FILE with matching issue passes cross-check"

MATCH_STATE="$TEST_TEMP_DIR/state/match-state.json"
jq -n --argjson issue "$_ZB_ID1" '{schema_version:1,run_id:"r2",issue:$issue,stage_statuses:{},
         current_iteration:0,self_heal_count:{},
         scope_manifest_hash:"",cost_ledger_pointer:0,
         claim_lease_id:"",plugin_state:{},
         status:"in_progress",
         updated_at:"2026-01-01T00:00:00Z"}' > "$MATCH_STATE"

# The cross-check only fires; the run still fails downstream (no plugin). Since
# #1850 every failure is rc 1, so the guard is told apart by what it prints.
out_check="$(env "ZBUILD_STATE_FILE=$MATCH_STATE" bash "$REPO_ROOT/core/pipeline/runner.sh" --issue "$_ZB_ID1" 2>&1)" || true
if grep -q "(mismatch)" <<< "$out_check"; then
    assert_fail "ZBUILD_STATE_FILE matching issue should not trigger mismatch guard"
else
    assert_pass "ZBUILD_STATE_FILE matching issue does not trigger mismatch guard"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
