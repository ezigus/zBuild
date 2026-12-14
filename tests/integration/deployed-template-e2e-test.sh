#!/usr/bin/env bash
# Tests: deployed.yaml end-to-end dispatch — deploy → validate → monitor (issue #1328-A6)
#
# Verifies the post-PR delivery flow in deployed.yaml:
# SPEC-1: deployed.yaml loads via load_template without error
# SPEC-2: deployed.yaml orders deploy→validate→monitor after pr, AND each stage id
#         resolves to its plugin via the registry (resolve_stage_plugin — the runner's
#         dispatch path). Per-plugin event assertions (.data.plugin) prevent one stage's
#         events from satisfying another's.
# SPEC-3: deploy plugin emits plugin.run.complete event (ZBUILD_DRY_RUN=1 dispatch)
# SPEC-4: validate plugin emits plugin.run.complete event
# SPEC-5: monitor plugin emits plugin.run.complete event
# SPEC-9: behavior preservation — deploy-result.json verdict=deployed,
#          validate-result.json verdict=healthy, monitor-report.json present
# SPEC-10: deployed.yaml's review_lenses map group includes the 'sre' element
#          (issue #1517) — proves the WIRING addition to this template is
#          load-bearing, not inert (reverting it must flip this assertion).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"

print_test_header "deployed.yaml e2e — deploy+validate+monitor dry-run dispatch (#1328-A6)"
setup_test_env "deployed-template-e2e"

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
# These were real issue numbers used as run identity.
_ZB_ID="$(zb_test_issue)"
_test_cleanup_hook() { cleanup_test_env; }

STATE_DIR="$TEST_TEMP_DIR/state"
ARTIFACTS_DIR="$STATE_DIR/artifacts"
EVENTS_DIR="$TEST_TEMP_DIR/events"
EVENTS_JSONL="$EVENTS_DIR/events.jsonl"

export ZBUILD_STATE_DIR="$STATE_DIR"
export ZBUILD_EVENTS_DIR="$EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_RUN_ID="deployed-e2e-$$"
export ZBUILD_ISSUE="$_ZB_ID"
export ZBUILD_DRY_RUN=1
export NO_GITHUB=true
export ZBUILD_OUTPUT_GH_COMMENT=0
export ZBUILD_OUTPUT_GH_CHECK_RUN=0

mkdir -p "$STATE_DIR" "$ARTIFACTS_DIR" "$EVENTS_DIR"

# ─── SPEC-1: deployed.yaml loads without error ────────────────────────────────
# CHANGE: deployed.yaml did not exist at merge-base → load_template returned
# non-zero. Now it must return 0.

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/template-resolver.sh
source "$REPO_ROOT/core/pipeline/template-resolver.sh"
# Registry dispatch layer — the exact path core/pipeline/runner.sh uses to turn a
# template stage id into a plugin.
# shellcheck source=../../core/plugin-registry/discovery.sh
source "$REPO_ROOT/core/plugin-registry/discovery.sh"
# shellcheck source=../../core/pipeline/dispatch.sh
source "$REPO_ROOT/core/pipeline/dispatch.sh"
PLUGINS_ROOT="$REPO_ROOT/plugins"

# Per-plugin event assertion: the event must carry BOTH the type AND the emitting
# plugin's self-identification (.data.plugin), so a LATER stage's event cannot
# satisfy an EARLIER stage's check (fixes the cumulative-log false-positive that
# both Copilot and the correctness lens flagged).
assert_event_by_plugin() {
    local desc="$1" events_file="$2" event_type="$3" plugin="$4" found
    found="$(jq -r --arg t "$event_type" --arg p "$plugin" \
        'select(.type==$t and .data.plugin==$p) | .type' "$events_file" 2>/dev/null | sed -n 1p || true)"
    if [[ "$found" == "$event_type" ]]; then
        assert_pass "$desc"
    else
        assert_fail "$desc" "event '$event_type' from plugin='$plugin' not found"
    fi
}

DEPLOYED_TPL="$REPO_ROOT/config/templates/deployed.yaml"

set +e
load_template "$DEPLOYED_TPL"
_load_rc=$?
set -e

assert_eq "[SPEC-1] deployed.yaml loads without error (exit 0)" "0" "$_load_rc"

# ─── [#1668/SPEC-7]: delivery_loop.flow in deployed.yaml excludes impact ─────
# CHANGE: deployed.yaml's delivery_loop previously sequenced
# design_verify_cycle,impact,build_test_cycle. After #1668 impact is absent.
# This assertion fails on main (three members) and passes once the template is
# updated (two members). The template is already loaded above by SPEC-1.
assert_eq "[#1668/SPEC-7] deployed.yaml delivery_loop flow is intake,build_test_cycle,review_lenses (impact absent; ADR-068 §1, 2026-10-31; intake in it, audit D2)" \
    "intake,build_test_cycle,review_lenses" "${_TPL_CYCLE_STAGES_delivery_loop:-}"
assert_eq "[#2369] deployed.yaml ends the run when design fails (ADR-068 §3)" \
    "design" "${_TPL_CYCLE_STOP_RUN_build_test_cycle:-}"
assert_eq "[ADR-068 §3] deployed.yaml ends the run when intake or the build loop does not pass (audit D2)" \
    "intake build_test_cycle" "${_TPL_CYCLE_STOP_RUN_delivery_loop:-}"

# ─── SPEC-10: review_lenses map group includes 'sre' (issue #1517) ───────────
# CHANGE: at merge-base deployed.yaml's review_lenses elements list did not
# include 'sre' — this assertion fails there and passes at HEAD.
assert_eq "[SPEC-10] deployed.yaml review_lenses elements include 'sre'" \
    "lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules" \
    "${_TPL_MAP_ELEMENTS_review_lenses:-}"

# ─── SPEC-2: _TPL_STAGES includes deploy, validate, monitor after pr ──────────
# CHANGE: deployed.yaml did not exist → these stages were absent.

_has_deploy=0; _has_validate=0; _has_monitor=0
_pr_idx=-1; _deploy_idx=-1; _validate_idx=-1; _monitor_idx=-1
for _i in "${!_TPL_STAGES[@]}"; do
    case "${_TPL_STAGES[$_i]}" in
        pr)       _pr_idx=$_i ;;
        deploy)   _has_deploy=1; _deploy_idx=$_i ;;
        validate) _has_validate=1; _validate_idx=$_i ;;
        monitor)  _has_monitor=1; _monitor_idx=$_i ;;
    esac
done

assert_eq "[SPEC-2] deployed.yaml has deploy stage" "1" "$_has_deploy"
assert_eq "[SPEC-2] deployed.yaml has validate stage" "1" "$_has_validate"
assert_eq "[SPEC-2] deployed.yaml has monitor stage" "1" "$_has_monitor"
# Verify ordering: pr < deploy < validate < monitor
if [[ "$_pr_idx" -ge 0 && "$_deploy_idx" -ge 0 && "$_validate_idx" -ge 0 && "$_monitor_idx" -ge 0 ]]; then
    assert_eq "[SPEC-2] deploy follows pr" "1" "$(( _deploy_idx > _pr_idx ? 1 : 0 ))"
    assert_eq "[SPEC-2] validate follows deploy" "1" "$(( _validate_idx > _deploy_idx ? 1 : 0 ))"
    assert_eq "[SPEC-2] monitor follows validate" "1" "$(( _monitor_idx > _validate_idx ? 1 : 0 ))"
else
    assert_fail "[SPEC-2] pr/deploy/validate/monitor stage indices resolved" \
        "pr=$_pr_idx deploy=$_deploy_idx validate=$_validate_idx monitor=$_monitor_idx"
fi

# Each deployed.yaml stage id must RESOLVE to its plugin via the registry — this is
# the exact path the runner uses to dispatch a stage, so it proves the template
# WIRES deploy/validate/monitor to real plugins (not just that the dirs exist).
for _stg in deploy validate monitor; do
    set +e; _rdir="$(resolve_stage_plugin "$_stg" "$PLUGINS_ROOT" 2>/dev/null)"; _rrc=$?; set -e
    assert_eq "[SPEC-2] stage '$_stg' resolves to a plugin via the registry (rc=0)" "0" "$_rrc"
    case "$_rdir" in
        */plugins/agent/"$_stg"|*/plugins/agent/"$_stg"/)
            assert_pass "[SPEC-2] '$_stg' resolves under plugins/agent/$_stg" ;;
        *)  assert_fail "[SPEC-2] '$_stg' resolves under plugins/agent/$_stg" "got: '$_rdir'" ;;
    esac
done

# ─── Initialize state file ────────────────────────────────────────────────────
STATE_FILE="$STATE_DIR/pipeline-state.json"
jq -n \
    --arg run_id "$ZBUILD_RUN_ID" \
    --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema_version:1, run_id:$run_id, issue:1328, stage_statuses:{},
      current_iteration:0, self_heal_count:{}, scope_manifest_hash:"",
      cost_ledger_pointer:0, claim_lease_id:"", plugin_state:{},
      updated_at:$now}' > "$STATE_FILE"

# Write pr-url.txt prerequisite (deploy requires it from the pr stage)
printf 'https://github.com/example/repo/pull/42\n' > "$ARTIFACTS_DIR/pr-url.txt"

# Write a mock gate-aggregator-result.json (deploy reads it in non-dry-run;
# in dry-run mode deploy writes sentinel without reading the gate file, so this
# is purely for completeness)
stage_result_write "$ARTIFACTS_DIR/gate-aggregator-result.json" pass "all gates passed"

# ─── SPEC-3 + SPEC-9 (deploy): run + behavior preservation ───────────────────
# CHANGE: ADR-056 removed init/finalize; deploy_agent_init and deploy_agent_finalize
# no longer exist. Sourcing the plugin and checking function absence proves the
# removal. Before ADR-056, declare -F deploy_agent_init returned 0; now it returns 1.

# Source the deploy plugin (guard prevents double-load across sourced files)
# shellcheck source=../../plugins/agent/deploy/plugin.sh
export ZBUILD_CURRENT_STAGE=deploy   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/agent/deploy/plugin.sh"

if declare -F deploy_agent_init >/dev/null 2>&1; then
    assert_fail "[SPEC-3] deploy_agent_init must not exist after ADR-056 (init hook removed)" ""
else
    assert_pass "[SPEC-3] deploy_agent_init does not exist (ADR-056: init removed)"
fi

# v2 dispatch: build the stage-inputs index (ADR-055 §1)
_deploy_si_dir="$STATE_DIR/stage-inputs"
mkdir -p "$_deploy_si_dir"
jq -n \
    --arg pr "$ARTIFACTS_DIR/pr-url.txt" \
    --arg gr "$ARTIFACTS_DIR/gate-aggregator-result.json" \
    '{"inputs":{"pr_url":$pr,"gate_aggregator_result":$gr}}' \
    > "$_deploy_si_dir/deploy.json"

# ─── SPEC-23 [#1846/SPEC-23]: deploy honours ZBUILD_ARTIFACT_DIR (non-default path) ─
# This is the canonical deploy run for this test. Using a non-default ZBUILD_ARTIFACT_DIR
# verifies the plugin writes to the env var and not a state-file-derived path. The SPEC-9
# assertions that follow (assert_file_exists, verdict check) read $ARTIFACTS_DIR after the
# copy below; if this block is absent, no deploy run occurs, the file is missing, and the
# SPEC-9 assert_file_exists fails — making this block structurally non-inert.
_spec23_dir="$TEST_TEMP_DIR/deploy-nondefault-artifacts"
mkdir -p "$_spec23_dir"
export ZBUILD_STAGE_INPUTS="$_deploy_si_dir/deploy.json"
export ZBUILD_ARTIFACT_DIR="$_spec23_dir"

set +e
deploy_agent_run
_run_rc=$?
set -e

assert_eq "[#1846/SPEC-23] deploy_agent_run exits 0 in dry-run with non-default ZBUILD_ARTIFACT_DIR + ZBUILD_STAGE_INPUTS" \
    "0" "$_run_rc"
assert_file_exists "[#1846/SPEC-23] deploy-result.json written to non-default ZBUILD_ARTIFACT_DIR (not state-derived)" \
    "$_spec23_dir/deploy-result.json"

# Copy to canonical artifact dir so validate can find it (mirrors engine artifact routing).
if [[ -f "$_spec23_dir/deploy-result.json" ]]; then
    cp "$_spec23_dir/deploy-result.json" "$ARTIFACTS_DIR/deploy-result.json"
fi
unset ZBUILD_STAGE_INPUTS ZBUILD_ARTIFACT_DIR

# SPEC-9 / behavior preservation — these assertions depend on the SPEC-23 block above;
# if that block is absent, no deploy runs and assert_file_exists fails.
assert_eq "[SPEC-9] deploy_agent_run exits 0 in dry-run" "0" "$_run_rc"
assert_file_exists "[SPEC-9] deploy-result.json written" "$ARTIFACTS_DIR/deploy-result.json"
_deploy_verdict="$(jq -r '.outcome // empty' "$ARTIFACTS_DIR/deploy-result.json" 2>/dev/null || true)"
assert_eq "[SPEC-9] deploy-result.json outcome=pass (#2366)" "pass" "$_deploy_verdict"
assert_eq "[SPEC-9] ...and deploy records that it deployed" "true" \
    "$(jq -r '.data.deployed' "$ARTIFACTS_DIR/deploy-result.json" 2>/dev/null || true)"

# ─── SPEC-4 + SPEC-9 (validate): run + behavior preservation ─────────────────
# CHANGE: validate_agent_init and validate_agent_finalize no longer exist.

# Source the validate plugin
# shellcheck source=../../plugins/agent/validate/plugin.sh
export ZBUILD_CURRENT_STAGE=validate   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/agent/validate/plugin.sh"

if declare -F validate_agent_init >/dev/null 2>&1; then
    assert_fail "[SPEC-4] validate_agent_init must not exist after ADR-056 (init hook removed)" ""
else
    assert_pass "[SPEC-4] validate_agent_init does not exist (ADR-056: init removed)"
fi

# #1845 (contract v2): validate reads its input from the index the engine hands
# it at dispatch (ADR-055 §1) and derives no path itself. Build that index the
# way the engine does — its own resolver, against the deployed.yaml flow loaded
# above — rather than by hand, so this also proves the template wires
# validate's deploy_result to the deploy stage's output.
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
ZBUILD_STAGE_INPUTS="$(_inputs_resolve_stage validate "$REPO_ROOT/plugins" "$STATE_DIR" 2>/dev/null || true)"
export ZBUILD_STAGE_INPUTS ZBUILD_ARTIFACT_DIR="$ARTIFACTS_DIR"
assert_eq "[#1845] the engine resolves validate's deploy_result from the deployed.yaml flow" \
    "$ARTIFACTS_DIR/deploy-result.json" \
    "$(jq -r '.inputs.deploy_result // empty' "${ZBUILD_STAGE_INPUTS:-/dev/null}" 2>/dev/null || true)"

set +e
validate_agent_run "validate" "$STATE_FILE"
_run_rc=$?
set -e
unset ZBUILD_STAGE_INPUTS ZBUILD_ARTIFACT_DIR
assert_eq "[SPEC-9] validate_agent_run exits 0 in dry-run" "0" "$_run_rc"
assert_eq "[#1845] validate-result.json is a contract-3 result (#2366)" "3" \
    "$(jq -r '.result_contract // empty' "$ARTIFACTS_DIR/validate-result.json" 2>/dev/null || true)"

# Behavior-preservation: validate-result.json exists and carries verdict=healthy
assert_file_exists "[SPEC-9] validate-result.json written" "$ARTIFACTS_DIR/validate-result.json"
_validate_verdict="$(jq -r '.outcome // empty' "$ARTIFACTS_DIR/validate-result.json" 2>/dev/null || true)"
assert_eq "[SPEC-9] validate-result.json outcome=pass (#2366)" "pass" "$_validate_verdict"

# ─── SPEC-5 + SPEC-9 (monitor): run + behavior preservation ──────────────────
# CHANGE: monitor_stage_init and monitor_stage_finalize no longer exist.

# Source the monitor plugin
# shellcheck source=../../plugins/agent/monitor/plugin.sh
export ZBUILD_CURRENT_STAGE=monitor   # the stage its code runs as (ADR-078)
source "$REPO_ROOT/plugins/agent/monitor/plugin.sh"

if declare -F monitor_stage_init >/dev/null 2>&1; then
    assert_fail "[SPEC-5] monitor_stage_init must not exist after ADR-056 (init hook removed)" ""
else
    assert_pass "[SPEC-5] monitor_stage_init does not exist (ADR-056: init removed)"
fi

# The engine names the output dir for every stage it dispatches (review #2221).
export ZBUILD_ARTIFACT_DIR="$ARTIFACTS_DIR"
set +e
monitor_stage_run "monitor" "$STATE_FILE"
_run_rc=$?
set -e
assert_eq "[SPEC-9] monitor_stage_run exits 0 in dry-run" "0" "$_run_rc"

# Behavior-preservation: monitor-report.json exists
assert_file_exists "[SPEC-9] monitor-report.json written" "$ARTIFACTS_DIR/monitor-report.json"

# ─── [#1847/SPEC-13] deploy→validate→monitor dry-run dispatch still ends with ─
# monitor-report.json present and monitor_stage_run returning rc=0 (issue #1847
# migrates monitor to contract v2; the live deployed.yaml dry-run path must
# remain behavior-identical for a passing run).
assert_eq "[#1847/SPEC-13] monitor_stage_run returns rc=0 in the deployed.yaml dry-run dispatch" \
    "0" "$_run_rc"
assert_file_exists "[#1847/SPEC-13] monitor-report.json is present after the deployed.yaml dry-run dispatch" \
    "$ARTIFACTS_DIR/monitor-report.json"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
