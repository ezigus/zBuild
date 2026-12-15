#!/usr/bin/env bash
# Tests: plugins/agent/validate — validate stage agent unit tests (issues #757, #1845)
#
# Covers: SPEC-8..13 (validate plugin contract v1 guards)
#         SPEC-14..25 (v2 contract migration acceptance)
# SPEC-8:  validate plugin exists with validate_agent_run function
# SPEC-9:  ZBUILD_DRY_RUN=1 writes validate-result.json with verdict=healthy
# SPEC-10: missing deploy-result.json → validate_agent_run rc!=0
# SPEC-11: successful health probe (health_check_run rc=0) → verdict=healthy
# SPEC-12: failed health probe (health_check_run rc!=0) → verdict=error
# SPEC-13: validate plugin has legacy-citation in header comment
# SPEC-14: every terminal exit path writes a v2 result (result_contract=2,
#          verdict, disposition, reason)
# SPEC-15: manifest provides block carries result_contract: 3 (#2366)
# SPEC-16: plugin.sh resolves deploy_result from ZBUILD_STAGE_INPUTS — no
#          hardcoded $artifacts_dir/deploy-result.json path construction
# SPEC-17: failed health probe causes validate_agent_run to return non-zero
#          (fail-closed invariant preserved under v2)
# SPEC-18: all non-zero exits use rc=1 (no exit path returns rc=2 or higher)
# SPEC-19: manifest valid_verdicts=[healthy,error,skipped]; test covers each
#          (skipped since #1845's follow-up: nothing deployed → nothing validated;
#          validate-deploy-target-unit-test.sh D1 drives it)
# SPEC-20: manifest has no config.router block; manifest_router_knob returns ""
# SPEC-21: dry-run writes result_contract=2, verdict=healthy, disposition=complete,
#          reason present, data={}; schema_version absent
# SPEC-22: manifest outputs validate_result with primary: true
# SPEC-23: the validate stage runs the validate plugin (was provides.role: validate_agent; ADR-078)
# SPEC-24: manifest provides.events declares exactly validate.input.missing
#          and validate.probe.failed
# SPEC-25: manifest hooks block declares only run (no cleanup hook)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "plugin: validate agent (kind:agent, ADR-018 P1, issues #757 #1845)"

setup_test_env "plugin-validate"

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
_ZB_ID="$(zb_test_issue)"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

export ZBUILD_RUN_ID="validate-test-$$"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_ISSUE="$_ZB_ID"
# A probe target, so the probing paths probe (the mock answers). #1845: none
# configured is `misconfigured` — validate-close-unit-test.sh close-4.
export ZBUILD_HEALTH_CHECK_URL="http://127.0.0.1:9/health"

PLUGIN_FILE="$REPO_ROOT/plugins/agent/validate/plugin.sh"
_MANIFEST="$REPO_ROOT/config/stages/validate.yaml"

# Source the validate agent plugin
# shellcheck source=../../../../plugins/agent/validate/plugin.sh
source "$PLUGIN_FILE"

# Source manifest-router-budget.sh for manifest_router_knob (SPEC-20)
# shellcheck source=../../../../core/plugin-registry/manifest-router-budget.sh
source "$REPO_ROOT/core/plugin-registry/manifest-router-budget.sh"

# ─── Mocks ───────────────────────────────────────────────────────────────────

# Override emit_event to no-op so tests don't require a real event-bus backend
emit_event() { return 0; }

# The deploy result is made with the writer deploy uses (#2366).
# shellcheck source=../../../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"

# Override apply_scope_redaction as a passthrough
apply_scope_redaction() {
    local _in="$1" _out="$2"
    cp "$_in" "$_out"
    return 0
}

# ─── Helper: make a minimal state file ───────────────────────────────────────
# Sets ZBUILD_STAGE_INPUTS (the engine's input index naming deploy-result.json
# in the artifacts dir) and ZBUILD_ARTIFACT_DIR, and leaves the state file's
# path in _MS_SF. Called in THIS shell, never as $( ): an export inside a
# command substitution never reaches the test, which is how PR #2213's tests
# passed only through a path the plugin guessed for itself.
_make_state() {
    local dir="$1"
    mkdir -p "$dir/artifacts" "$dir/stage-inputs"
    jq -n --arg iss "$_ZB_ID" --arg run "$ZBUILD_RUN_ID" '{issue:$iss, run_id:$run}' > "$dir/state.json"
    zb_test_stage_index "$dir/stage-inputs/validate.json" "$dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$dir/stage-inputs/validate.json"
    export ZBUILD_ARTIFACT_DIR="$dir/artifacts"
    _MS_SF="$dir/state.json"
}

# ─── Shared: mock health_check_run via load guard ────────────────────────────
# Set the load guard so the real health-check plugin.sh is never sourced.
# We define the mock here; _validate_agent_run_inner will find the type check
# passing because health_check_run is already defined.
_ZBUILD_HEALTH_CHECK_LOADED=1
_MOCK_HC_RC=0
health_check_run() {
    printf 'HTTP/1.1 200 OK\n'
    return "$_MOCK_HC_RC"
}

# ---------------------------------------------------------------------------
# SPEC-8: validate plugin exists with validate_agent_run function
# ---------------------------------------------------------------------------
if [[ -f "$PLUGIN_FILE" ]]; then
    assert_pass "validate plugin.sh exists at expected path"
else
    assert_fail "validate plugin.sh exists at expected path" \
        "not found: $PLUGIN_FILE"
fi

if type validate_agent_run >/dev/null 2>&1; then
    assert_pass "validate_agent_run function defined after source"
else
    assert_fail "validate_agent_run function defined after source" \
        "function not found"
fi

# ---------------------------------------------------------------------------
# SPEC-9: ZBUILD_DRY_RUN=1 writes validate-result.json with verdict=healthy
# ---------------------------------------------------------------------------
_run9="$TEST_TEMP_DIR/run9"
_make_state "$_run9"; _sf9="$_MS_SF"
# Review on #2213: the helper wrote the literal text "$_ZB_ID" (single quotes).
assert_eq "[helper] state.json carries the test issue id, not the literal \$_ZB_ID" \
    "$_ZB_ID" "$(jq -r '.issue' "$_sf9" 2>/dev/null || true)"
stage_result_write "$_run9/artifacts/deploy-result.json" pass "dry run" '{"deployed":true,"mode":"dry_run"}'
zb_test_stage_index "$_run9/stage-inputs/validate.json" "$_run9/artifacts"   # indexed at dispatch, after the outputs

ZBUILD_DRY_RUN=1 _validate_agent_run_inner "$_sf9"
_v9="$(jq -r '.outcome' "$_run9/artifacts/validate-result.json" 2>/dev/null || echo MISSING)"
assert_eq "dry-run writes outcome=pass" "pass" "$_v9"

# ---------------------------------------------------------------------------
# SPEC-10: missing deploy-result.json → validate_agent_run rc!=0
# ---------------------------------------------------------------------------
_run10="$TEST_TEMP_DIR/run10"
_make_state "$_run10"; _sf10="$_MS_SF"
# Do NOT create deploy-result.json

_rc10=0
_validate_agent_run_inner "$_sf10" || _rc10=$?
assert_gt "missing deploy-result.json → rc != 0" "$_rc10" "0"

_v10="$(jq -r '.outcome' "$_run10/artifacts/validate-result.json" 2>/dev/null || echo MISSING)"
assert_eq "missing deploy-result.json → outcome=broken in output" "broken" "$_v10"

# ---------------------------------------------------------------------------
# SPEC-11: successful health probe (rc=0) → verdict=healthy in validate-result.json
# ---------------------------------------------------------------------------
_run11="$TEST_TEMP_DIR/run11"
_make_state "$_run11"; _sf11="$_MS_SF"
stage_result_write "$_run11/artifacts/deploy-result.json" pass "deployed" '{"deployed":true}'
zb_test_stage_index "$_run11/stage-inputs/validate.json" "$_run11/artifacts"   # indexed at dispatch, after the outputs

_MOCK_HC_RC=0  # probe succeeds
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_sf11"
_v11="$(jq -r '.outcome' "$_run11/artifacts/validate-result.json" 2>/dev/null || echo MISSING)"
assert_eq "healthy probe → outcome=pass" "pass" "$_v11"

# ---------------------------------------------------------------------------
# SPEC-12: failed health probe (rc!=0) → verdict=error in validate-result.json
# ---------------------------------------------------------------------------
_run12="$TEST_TEMP_DIR/run12"
_make_state "$_run12"; _sf12="$_MS_SF"
stage_result_write "$_run12/artifacts/deploy-result.json" pass "deployed" '{"deployed":true}'
zb_test_stage_index "$_run12/stage-inputs/validate.json" "$_run12/artifacts"   # indexed at dispatch, after the outputs

_MOCK_HC_RC=1  # probe fails
_rc12=0
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_sf12" || _rc12=$?
_v12="$(jq -r '.outcome' "$_run12/artifacts/validate-result.json" 2>/dev/null || echo MISSING)"
assert_eq "failed probe → outcome=fail" "fail" "$_v12"
# #757 review fix: a failed probe must PROPAGATE a non-zero rc (was unconditional 0).
assert_gt "failed probe → rc propagated (rc != 0)" "$_rc12" "0"
_MOCK_HC_RC=0  # reset

# ---------------------------------------------------------------------------
# SPEC-13: validate plugin has legacy-citation in header comment
# ---------------------------------------------------------------------------
if grep -q "legacy-citation" "$PLUGIN_FILE"; then
    assert_pass "validate plugin has legacy-citation in header"
else
    assert_fail "validate plugin has legacy-citation in header" \
        "legacy-citation not found in $PLUGIN_FILE"
fi

# Verify the specific cited file
if grep -q "pipeline-stages-monitor.sh" "$PLUGIN_FILE"; then
    assert_pass "legacy-citation references pipeline-stages-monitor.sh"
else
    assert_fail "legacy-citation references pipeline-stages-monitor.sh" \
        "pipeline-stages-monitor.sh not found in legacy-citation"
fi

# ===========================================================================
# v2 contract acceptance assertions (issue #1845)
# ===========================================================================

# ─── v2 result key helper ────────────────────────────────────────────────────
# Assert the contract-3 shape (#2366): result_contract 3, an outcome, a reason,
# and no verdict or disposition field.
_v2_keys_ok() {
    local lbl="$1" f="$2"
    local _rc _oc _old _rs
    _rc="$(jq -r '.result_contract // empty' "$f" 2>/dev/null || true)"
    _oc="$(jq -r '.outcome // empty' "$f" 2>/dev/null || true)"
    _old="$(jq -r 'has("verdict") or has("disposition")' "$f" 2>/dev/null || true)"
    _rs="$(jq -r '.reason // ""' "$f" 2>/dev/null || true)"
    assert_eq "$lbl result_contract=3" "3" "$_rc"
    if [[ -n "$_oc" ]]; then
        assert_pass "$lbl outcome key present"
    else
        assert_fail "$lbl outcome key must be present" "absent"
    fi
    assert_eq "$lbl no verdict or disposition key" "false" "$_old"
    if [[ -n "$_rs" ]]; then
        assert_pass "$lbl reason key present and non-empty"
    else
        assert_fail "$lbl reason key must be present and non-empty" "absent or empty"
    fi
}

# ─── v2 run setup helper ─────────────────────────────────────────────────────
# Create a run dir, optionally write deploy-result.json, set ZBUILD_STAGE_INPUTS
# and ZBUILD_ARTIFACT_DIR, create a minimal state.json. Prints the run dir.
# Leaves the run dir in _V2_DIR; called in THIS shell (see _make_state).
_v2_run() {
    local name="$1" make_dr="${2:-1}"
    local dir="$TEST_TEMP_DIR/$name"
    mkdir -p "$dir/artifacts" "$dir/stage-inputs"
    [[ "$make_dr" == "1" ]] && zb_test_deploy_output "$dir/artifacts" pass "deployed" "" "" true >/dev/null
    zb_test_stage_index "$dir/stage-inputs/validate.json" "$dir/artifacts"
    export ZBUILD_STAGE_INPUTS="$dir/stage-inputs/validate.json"
    export ZBUILD_ARTIFACT_DIR="$dir/artifacts"
    printf '{"run_id":"%s"}\n' "$ZBUILD_RUN_ID" > "$dir/state.json"
    _V2_DIR="$dir"
}

# ---------------------------------------------------------------------------
# SPEC-15: manifest provides block carries result_contract: 3 (#2366)
# ---------------------------------------------------------------------------
_s15_provides="$(awk '/^provides:/{f=1;next} f && /^[^[:space:]]/{exit} f{print}' \
    "$REPO_ROOT/plugins/agent/validate/manifest.yaml" 2>/dev/null || true)"
if grep -q 'result_contract:.*3' <<< "$_s15_provides"; then
    assert_pass "[SPEC-15] manifest provides block carries result_contract: 3 (#2366)"
else
    assert_fail "[SPEC-15] manifest provides block must carry result_contract: 3" \
        "${_s15_provides:-absent}"
fi

# ---------------------------------------------------------------------------
# SPEC-16: plugin.sh resolves deploy_result from ZBUILD_STAGE_INPUTS — no
#          hardcoded $artifacts_dir/deploy-result.json path construction
# ---------------------------------------------------------------------------
if grep -q 'artifacts_dir/deploy-result\.json' "$PLUGIN_FILE"; then
    assert_fail "[SPEC-16] plugin.sh must not have hardcoded \$artifacts_dir/deploy-result.json" \
        "found hardcoded path in plugin.sh"
else
    assert_pass "[SPEC-16] plugin.sh has no hardcoded \$artifacts_dir/deploy-result.json"
fi

# #2364: the deploy result is found by what it says (whether anything was
# deployed), whatever the index calls it and wherever it sits.
_v2_run run16 0; _run16="$_V2_DIR"
_E16="$_run16/elsewhere/artifacts"; mkdir -p "$_E16"; printf '{"result_contract":3,"outcome":"pass","reason":"other","data":{"pr_url":"x"}}\n' > "$_E16/pr-result.json"
zb_test_deploy_output "$_E16" pass "deployed" "" "" true >/dev/null
zb_test_stage_index "$_run16/stage-inputs/validate.json" "pr_result=$_E16/pr-result.json" "deploy_result=$_E16/deploy-result.json"
_MOCK_HC_RC=0
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run16/state.json" >/dev/null 2>&1 || true
assert_eq "[SPEC-16] the deploy result is found by what it says, among the earlier outputs" "pass" \
    "$(jq -r '.outcome // empty' "$_run16/artifacts/validate-result.json" 2>/dev/null)"
_E16b="$_run16/other/artifacts"; mkdir -p "$_E16b"; cp "$_E16/pr-result.json" "$_E16b/"; zb_test_stage_index "$_run16/stage-inputs/validate.json" "pr_result=$_E16b/pr-result.json"
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run16/state.json" >/dev/null 2>&1 || true
assert_eq "[SPEC-16] an output that is not a deploy result is not taken for one" "broken" \
    "$(jq -r '.outcome // empty' "$_run16/artifacts/validate-result.json" 2>/dev/null)"
assert_eq "[SPEC-16] plugin.sh reads no input by a stage's id for it" "0" \
    "$(grep -cE '\.inputs\.[a-z_]+' "$PLUGIN_FILE" || true)"

# ---------------------------------------------------------------------------
# SPEC-19: manifest valid_verdicts declares exactly [healthy, error];
#          test suite covers both via passing assertions
# ---------------------------------------------------------------------------
# #2366: a contract-3 stage declares no verdict words.
assert_eq "[SPEC-19] manifest declares no valid_verdicts (#2366)" "0" \
    "$(grep -v '^#' "$_MANIFEST" | grep -c 'valid_verdicts' || true)"

# SPEC-19 healthy coverage: a passing assertion with verdict=healthy
_v2_run run19h 1; _run19h="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run19h/state.json"
_MOCK_HC_RC=0
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run19h/state.json"
_s19h_v="$(jq -r '.outcome // empty' "$_run19h/artifacts/validate-result.json" 2>/dev/null || true)"
assert_eq "[SPEC-19] healthy probe → outcome=pass" \
    "pass" "$_s19h_v"

# SPEC-19 error coverage: a passing assertion with verdict=error
_v2_run run19e 1; _run19e="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run19e/state.json"
_MOCK_HC_RC=1
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run19e/state.json" || true
_s19e_v="$(jq -r '.outcome // empty' "$_run19e/artifacts/validate-result.json" 2>/dev/null || true)"
assert_eq "[SPEC-19] failed probe → outcome=fail" \
    "fail" "$_s19e_v"
_MOCK_HC_RC=0

# ---------------------------------------------------------------------------
# SPEC-20: manifest has no config.router block — manifest_router_knob returns
#          empty string for timeout_s and max_turns (ADR-017)
# ---------------------------------------------------------------------------
_s20_timeout="$(manifest_router_knob "$_MANIFEST" timeout_s)"
_s20_maxturns="$(manifest_router_knob "$_MANIFEST" max_turns)"
assert_eq "[SPEC-20] manifest_router_knob timeout_s returns empty (no config.router)" \
    "" "$_s20_timeout"
assert_eq "[SPEC-20] manifest_router_knob max_turns returns empty (no config.router)" \
    "" "$_s20_maxturns"

# ---------------------------------------------------------------------------
# SPEC-22: manifest outputs array declares validate_result with primary: true
# ---------------------------------------------------------------------------
_s22_stanza="$(awk \
    '/id: validate_result/{f=1} f{print} f && /^[[:space:]]*-[[:space:]]*id:/ && !/validate_result/{exit}' \
    "$_MANIFEST" 2>/dev/null || true)"
if grep -q 'primary: true' <<< "$_s22_stanza"; then
    assert_pass "[SPEC-22] manifest outputs validate_result declares primary: true"
else
    assert_fail "[SPEC-22] manifest outputs validate_result must declare primary: true" \
        "${_s22_stanza:-absent}"
fi


# SPEC-23: the validate stage runs the validate plugin (was provides.role; roles are gone, ADR-078)
assert_eq "[SPEC-23] the validate stage's file runs the validate plugin" "validate" "$(awk '/^runs:/{print $2; exit}' "$REPO_ROOT/config/stages/validate.yaml")"

# ---------------------------------------------------------------------------
# SPEC-24: manifest provides.events declares exactly validate.input.missing
#          and validate.probe.failed (#1717)
# ---------------------------------------------------------------------------
_s24_events="$(awk \
    '/events:/{f=1;next} f && /^[[:space:]]*-/{print;next} f && /^[^[:space:]-]/{exit}' \
    "$REPO_ROOT/plugins/agent/validate/manifest.yaml" 2>/dev/null || true)"
if grep -q 'validate\.input\.missing' <<< "$_s24_events" && \
   grep -q 'validate\.probe\.failed' <<< "$_s24_events"; then
    assert_pass "[SPEC-24] manifest provides.events declares validate.input.missing and validate.probe.failed"
else
    assert_fail "[SPEC-24] manifest provides.events must declare both required events" \
        "${_s24_events:-absent}"
fi
_s24_count="$(grep -c 'validate\.' <<< "$_s24_events" 2>/dev/null || true)"
assert_eq "[SPEC-24] manifest provides.events declares exactly 2 events" "2" "$_s24_count"
_s24_total="$(grep -c '^[[:space:]]*-' <<< "$_s24_events" 2>/dev/null || true)"
assert_eq "[SPEC-24] manifest provides.events total list length is exactly 2" "2" "$_s24_total"

# ---------------------------------------------------------------------------
# SPEC-25: manifest hooks block declares only run — no cleanup hook (#1829)
# ---------------------------------------------------------------------------
_s25_hooks="$(awk '/^hooks:/{f=1;next} f && /^[^[:space:]]/{exit} f{print}' \
    "$REPO_ROOT/plugins/agent/validate/manifest.yaml" 2>/dev/null || true)"
if grep -q 'run:' <<< "$_s25_hooks"; then
    assert_pass "[SPEC-25] manifest hooks block declares run hook"
else
    assert_fail "[SPEC-25] manifest hooks block must declare run hook" "absent"
fi
if grep -q 'cleanup:' <<< "$_s25_hooks"; then
    assert_fail "[SPEC-25] manifest hooks block must not declare cleanup hook (plugin holds no resources)" \
        "cleanup hook found"
else
    assert_pass "[SPEC-25] manifest hooks block has no cleanup hook"
fi
_s25_hook_count="$(grep -cE '^[[:space:]]+[a-z_]+:' <<< "$_s25_hooks" 2>/dev/null || true)"
assert_eq "[SPEC-25] manifest hooks block declares exactly one hook (run only)" "1" "$_s25_hook_count"

# ---------------------------------------------------------------------------
# SPEC-21: dry-run writes result_contract=2, verdict=healthy, disposition=complete,
#          reason present, data={}; schema_version key absent
# ---------------------------------------------------------------------------
_v2_run run21 1; _run21="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run21/state.json"
ZBUILD_DRY_RUN=1 _validate_agent_run_inner "$_run21/state.json"
_s21_out="$_run21/artifacts/validate-result.json"

assert_eq "[SPEC-21] dry-run writes result_contract=3" \
    "3" "$(jq -r '.result_contract // empty' "$_s21_out" 2>/dev/null || printf MISSING)"
assert_eq "[SPEC-21] dry-run writes outcome=pass" \
    "pass" "$(jq -r '.outcome // empty' "$_s21_out" 2>/dev/null || printf MISSING)"
_s21_reason="$(jq -r '.reason // ""' "$_s21_out" 2>/dev/null || true)"
if [[ -n "$_s21_reason" ]]; then
    assert_pass "[SPEC-21] dry-run writes non-empty reason"
else
    assert_fail "[SPEC-21] dry-run result must have non-empty reason" "empty or absent"
fi
_s21_data="$(jq -c '.data // {}' "$_s21_out" 2>/dev/null || printf MISSING)"
assert_eq "[SPEC-21] dry-run carries no data" "{}" "$_s21_data"
_s21_sv="$(jq -r '.schema_version // "ABSENT"' "$_s21_out" 2>/dev/null || printf MISSING)"
assert_eq "[SPEC-21] dry-run result must not have schema_version key" "ABSENT" "$_s21_sv"

# ---------------------------------------------------------------------------
# SPEC-14: every terminal exit path of _validate_agent_run_inner writes a
#          result file containing all four mandatory v2 keys
# ---------------------------------------------------------------------------

# Path 1 — missing deploy-result (broken disposition)
_v2_run run14a 0; _run14a="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run14a/state.json"
_validate_agent_run_inner "$_run14a/state.json" || true
_v2_keys_ok "[SPEC-14] missing-input exit path:" "$_run14a/artifacts/validate-result.json"

# Path 2 — dry-run (complete disposition)
_v2_run run14b 1; _run14b="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run14b/state.json"
ZBUILD_DRY_RUN=1 _validate_agent_run_inner "$_run14b/state.json"
_v2_keys_ok "[SPEC-14] dry-run exit path:" "$_run14b/artifacts/validate-result.json"

# Path 3 — successful health probe (complete disposition)
_v2_run run14c 1; _run14c="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run14c/state.json"
_MOCK_HC_RC=0
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run14c/state.json"
_v2_keys_ok "[SPEC-14] healthy-probe exit path:" "$_run14c/artifacts/validate-result.json"

# Path 4 — failed health probe (complete disposition, non-zero rc)
_v2_run run14d 1; _run14d="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run14d/state.json"
_MOCK_HC_RC=1
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run14d/state.json" || true
_v2_keys_ok "[SPEC-14] failed-probe exit path:" "$_run14d/artifacts/validate-result.json"
_MOCK_HC_RC=0

# Path 5 — health-check plugin file absent (broken disposition)
_v2_run run14e 1; _run14e="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run14e/state.json"
_saved_vr="$_VALIDATE_ROOT"
_VALIDATE_ROOT="$TEST_TEMP_DIR/no-hc-plugins"
mkdir -p "$TEST_TEMP_DIR/no-hc-plugins"
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run14e/state.json" || true
_v2_keys_ok "[SPEC-14] missing-hc-plugin exit path:" "$_run14e/artifacts/validate-result.json"
_VALIDATE_ROOT="$_saved_vr"

# ---------------------------------------------------------------------------
# SPEC-17: a failed health probe causes validate_agent_run to return non-zero
#          (the #757 fail-closed invariant preserved under v2)
# ---------------------------------------------------------------------------
_v2_run run17 1; _run17="$_V2_DIR"
_MOCK_HC_RC=1
_rc17=0
ZBUILD_DRY_RUN=0 validate_agent_run "run" "$_run17/state.json" || _rc17=$?
assert_gt "[SPEC-17] failed health probe causes validate_agent_run to return non-zero" \
    "$_rc17" "0"
_MOCK_HC_RC=0

# ---------------------------------------------------------------------------
# SPEC-18: all non-zero exits from plugin.sh use rc=1 — no exit path returns
#          rc=2 or higher
# ---------------------------------------------------------------------------

# Missing deploy-result → must be rc=1 (was rc=2 in v1)
_v2_run run18a 0; _run18a="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run18a/state.json"
_rc18a=0
_validate_agent_run_inner "$_run18a/state.json" || _rc18a=$?
assert_eq "[SPEC-18] missing deploy-result exits with rc=1 (not rc=2)" "1" "$_rc18a"

# Failed probe with rc=5 → must be clamped to rc=1 (was $hc_rc in v1)
_v2_run run18b 1; _run18b="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run18b/state.json"
_MOCK_HC_RC=5
_rc18b=0
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run18b/state.json" || _rc18b=$?
assert_eq "[SPEC-18] failed probe with rc=5 exits with rc=1 (clamped, not rc=5)" "1" "$_rc18b"
_MOCK_HC_RC=0

# Missing hc-plugin → must be rc=1 (was rc=2 in v1)
_v2_run run18e 1; _run18e="$_V2_DIR"
printf '{"run_id":"test"}\n' > "$_run18e/state.json"
_saved_vr2="$_VALIDATE_ROOT"
_VALIDATE_ROOT="$TEST_TEMP_DIR/no-hc-plugins"
_rc18e=0
ZBUILD_DRY_RUN=0 _validate_agent_run_inner "$_run18e/state.json" || _rc18e=$?
assert_eq "[SPEC-18] missing hc-plugin exits with rc=1 (not rc=2)" "1" "$_rc18e"
_VALIDATE_ROOT="$_saved_vr2"

# Universal static check: no non-comment code path in plugin.sh exits with rc>=2
_s18_nc="$(grep -v '^[[:space:]]*#' "$PLUGIN_FILE" 2>/dev/null || true)"
_s18_high="$(grep -E '\b(exit|return)[[:space:]]+[2-9]' <<< "$_s18_nc" 2>/dev/null || true)"
if [[ -z "$_s18_high" ]]; then
    assert_pass "[SPEC-18] plugin.sh has no non-comment exit/return with rc>=2"
else
    assert_fail "[SPEC-18] plugin.sh must not exit/return with rc>=2 on any code path" \
        "$_s18_high"
fi

# ─── Cleanup ─────────────────────────────────────────────────────────────────
_test_cleanup_hook() { cleanup_test_env; }

print_test_results
exit $((FAIL > 0))
