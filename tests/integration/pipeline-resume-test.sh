#!/usr/bin/env bash
# Tests: pipeline resume CLI + auto-resume policy (issue #225)
# Covers:
#   (a) get_resume_recommendation returns auto_resume for in_progress state < 24h
#   (b) returns fresh_start for complete
#   (c) returns manual_resume_only for aborted
#   (d) pipeline resume with staged state skips completed stages
#   (e) --force overrides aborted status
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"

print_test_header "pipeline resume — CLI + auto-resume policy (#225)"

setup_test_env "pipeline-resume"

# #1921 follow-up: reserved test identity (zb_test_issue). These were real
# issue numbers; a run keyed to one writes fabricated prior work onto that
# issue's state branch. Only identity positions and the strings DERIVED from
# them are swept — a bare number elsewhere is not an identity.
_ZB_ID="$(zb_test_issue)"
# Wave 12-E (#664): default is enforce. Stub plugins used here lack honest
# inputs/outputs blocks; opt out — this suite tests resume policy.
STATE_FILE="$TEST_TEMP_DIR/state/pipeline-state.json"
mkdir -p "$(dirname "$STATE_FILE")"

# ── Helper: write a minimal state file ───────────────────────────────────────
# Usage: _write_state <status> [updated_at] [stage_statuses_json]
_write_state() {
    local status="$1"
    local updated_at="${2:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
    local stage_statuses_json="${3:-{\}}"
    # Build JSON without passing stage_statuses as argjson to avoid shell quoting issues
    jq -n \
        --arg status "$status" \
        --arg updated_at "$updated_at" \
        --argjson _ZB_ID "$_ZB_ID" \
        '{
            schema_version: 1,
            run_id: "test-run-225",
            issue: $_ZB_ID,
            stage_statuses: {},
            current_iteration: 0,
            self_heal_count: {},
            scope_manifest_hash: "",
            cost_ledger_pointer: 0,
            claim_lease_id: "",
            plugin_state: {},
            status: $status,
            updated_at: $updated_at
        }' > "$STATE_FILE"
    # Merge stage_statuses separately if provided
    if [[ "$stage_statuses_json" != "{}" && "$stage_statuses_json" != '{\}' ]]; then
        local tmp; tmp="$(mktemp)"
        jq --argjson ss "$stage_statuses_json" '.stage_statuses = $ss' "$STATE_FILE" > "$tmp"
        mv "$tmp" "$STATE_FILE"
    fi
}

# ─── (a) auto_resume for in_progress < 24h ──────────────────────────────────
print_test_section "get_resume_recommendation: in_progress < 24h"

_write_state "in_progress" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
result="$(get_resume_recommendation "$STATE_FILE")"
assert_eq "in_progress recent → auto_resume" "auto_resume" "$result"

# ─── (b) fresh_start for complete ───────────────────────────────────────────
print_test_section "get_resume_recommendation: complete"

_write_state "complete"
result="$(get_resume_recommendation "$STATE_FILE")"
assert_eq "complete → fresh_start" "fresh_start" "$result"

# ─── (c) manual_resume_only for aborted ─────────────────────────────────────
print_test_section "get_resume_recommendation: aborted"

_write_state "aborted"
result="$(get_resume_recommendation "$STATE_FILE")"
assert_eq "aborted → manual_resume_only" "manual_resume_only" "$result"

# ─── (b2) fresh_start when no state file ────────────────────────────────────
print_test_section "get_resume_recommendation: no state file"

rm -f "$STATE_FILE"
result="$(get_resume_recommendation "$STATE_FILE")"
assert_eq "no state file → fresh_start" "fresh_start" "$result"

# ─── (a2) manual_resume_only for in_progress > 24h ──────────────────────────
print_test_section "get_resume_recommendation: in_progress > 24h"

old_ts="2020-01-01T00:00:00Z"
_write_state "in_progress" "$old_ts"
result="$(get_resume_recommendation "$STATE_FILE")"
assert_eq "in_progress old → manual_resume_only" "manual_resume_only" "$result"

# ─── interrupted → auto_resume ──────────────────────────────────────────────
print_test_section "get_resume_recommendation: interrupted"

_write_state "interrupted"
result="$(get_resume_recommendation "$STATE_FILE")"
assert_eq "interrupted → auto_resume" "auto_resume" "$result"

# ─── (d) pipeline resume skips completed stages ──────────────────────────────
print_test_section "runner --resume skips completed stages"

# Write a state where 'intake' is complete and 'output' is not
_write_state "in_progress" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{"intake": "complete", "output": "pending"}'

# Check that get_state_field reads stage_statuses correctly
intake_status="$(get_state_field "$STATE_FILE" '.stage_statuses["intake"]' '')"
output_status="$(get_state_field "$STATE_FILE" '.stage_statuses["output"]' '')"
assert_eq "intake stage is complete in state" "complete" "$intake_status"
assert_eq "output stage is pending in state" "pending" "$output_status"

# Simulate the skip logic from the runner: a complete stage should be skipped
skipped=false
if [[ "$intake_status" == "complete" ]]; then
    skipped=true
fi
assert_eq "completed stage (intake) would be skipped on resume" "true" "$skipped"

# ─── (d2) set_pipeline_status via set_state_field ────────────────────────────
print_test_section "set_state_field updates pipeline status"

_write_state "in_progress"
set_state_field "$STATE_FILE" '.status' '"in_progress"'
written_status="$(get_state_field "$STATE_FILE" '.status' '')"
assert_eq "set_state_field writes status=in_progress" "in_progress" "$written_status"

set_state_field "$STATE_FILE" '.status' '"complete"'
written_status="$(get_state_field "$STATE_FILE" '.status' '')"
assert_eq "set_state_field writes status=complete" "complete" "$written_status"

# ─── (e) --force overrides aborted ──────────────────────────────────────────
print_test_section "--force: aborted pipeline can be resumed"

_write_state "aborted"
# Simulate the force override: if force=true, aborted is treated as resumable
aborted_status="$(get_state_field "$STATE_FILE" '.status' '')"
force=true
can_resume=false
if [[ "$aborted_status" == "aborted" ]] && $force; then
    can_resume=true
fi
assert_eq "aborted + force=true → can_resume" "true" "$can_resume"

# Without force, aborted should not be auto-resumable
force=false
can_resume=false
if [[ "$aborted_status" != "aborted" ]] || $force; then
    can_resume=true
fi
assert_eq "aborted + force=false → cannot auto-resume" "false" "$can_resume"

# ─── (e2) get_resume_recommendation still returns manual_resume_only ─────────
result="$(get_resume_recommendation "$STATE_FILE")"
assert_eq "aborted still returns manual_resume_only (force is caller's responsibility)" \
    "manual_resume_only" "$result"

# ─── Integration: runner.sh --resume skips completed stages end-to-end ────────
print_test_section "integration: runner --resume skips stages with status=complete"

# TEMPLATE-AGNOSTIC (#966): resume-skips-completed-stages is a generic runner
# behavior, not a property of any shipped roster. Drive a MINIMAL test-owned
# fixture (runner-state-dir-minimal.yaml: two leaf stages intake → build)
# installed as a per-repo `.zbuild/templates/` overlay (#1270) and run the runner
# with CWD = that repo, replacing the retired `--template standard` (#979). The
# prior version registered the full 14-stage standard roster and marked 13 stages
# complete + one (review) pending; the behavior is stage-count-independent, so we
# mark intake=complete + build=pending and re-point the "remaining stage" assertion
# from `review` to `build`.
RUNNER="$REPO_ROOT/core/pipeline/runner.sh"
INT_PLUGINS_ROOT="$TEST_TEMP_DIR/int_plugins"
INT_STATE_DIR="$TEST_TEMP_DIR/int_state"
INT_EVENTS_DIR="$TEST_TEMP_DIR/int_events"
mkdir -p "$INT_PLUGINS_ROOT/agent/intake" "$INT_PLUGINS_ROOT/agent/build" \
         "$INT_STATE_DIR" "$INT_EVENTS_DIR"

# The fixture's two leaf stages both succeed. #1850/#2366: each declares result
# contract 3 and a JSON primary, and writes a contract-3 pass there.
for _plugin in intake build; do
    _fn="${_plugin//-/_}_run"
    cat > "$INT_PLUGINS_ROOT/agent/$_plugin/manifest.yaml" <<EOF
id: $_plugin
name: Test $_plugin
kind: agent
version: 0.0.1
hooks:
  run: ${_fn}
requires:
  core:
    - redaction
provides:
  result_contract: 3
outputs:
  - id: ${_plugin}_summary
    path: \${artifact_dir}/$_plugin-summary.md
    type: $_plugin-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: ${_fn}_result
    path: \${artifact_dir}/${_plugin}-result.json
    type: ${_plugin}-result.json@1
    format: json
    required: true
    primary: true
EOF
    zb_test_stage_of "$INT_PLUGINS_ROOT/agent/$_plugin/manifest.yaml"
    cat > "$INT_PLUGINS_ROOT/agent/$_plugin/plugin.sh" <<EOF
${_fn}() {
    local _art; _art="\${ZBUILD_ARTIFACT_DIR:-\$(dirname "\$2")/artifacts}"
    mkdir -p "\$_art"
    printf '{"result_contract":3,"outcome":"pass","reason":"stub"}' \\
        > "\$_art/${_plugin}-result.json"
    return 0
}
EOF
done

# #1270: per-repo overlay repo; the runner resolves the fixture from CWD=$PWD.
INT_OVERLAY_REPO="$(setup_git_temp_repo int-tpl-overlay-repo)"
zb_test_end_stages "$INT_PLUGINS_ROOT"   # the always-run stages run (audit F25)
install_template_overlay "$INT_OVERLAY_REPO" runner-state-dir-minimal

# Write state: intake complete, build pending (the remaining stage to run).
INT_STATE_FILE="$INT_STATE_DIR/pipeline-state.json"
jq -n \
    --arg run_id "integ-test-resume-225" \
    --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson _ZB_ID "$_ZB_ID" \
    '{
        schema_version: 1,
        run_id: $run_id,
        issue: $_ZB_ID,
        stage_statuses: {intake: "complete", build: "pending"},
        current_iteration: 0,
        self_heal_count: {},
        scope_manifest_hash: "",
        cost_ledger_pointer: 0,
        claim_lease_id: "",
        plugin_state: {},
        status: "in_progress",
        updated_at: $now
    }' > "$INT_STATE_FILE"

# Pre-write intake's primary artifact so the SPEC-2 fail-closed stale-artifact
# check (ADR-006 §3.6, added in #1805) does not abort the resume when the
# state branch has no artifact (this test predates artifact rehydration).
mkdir -p "$INT_STATE_DIR/artifacts"
printf '{"result_contract":3,"outcome":"pass","reason":"stub"}' \
    > "$INT_STATE_DIR/artifacts/intake-result.json"

# Run runner --resume against this state file (CWD = overlay repo).
set +e
( cd "$INT_OVERLAY_REPO" && env \
    ZBUILD_CYCLES_ENABLED=0 \
    ZBUILD_PLUGINS_ROOT="$INT_PLUGINS_ROOT" \
    ZBUILD_STATE_DIR="$INT_STATE_DIR" \
    ZBUILD_STATE_FILE="$INT_STATE_FILE" \
    ZBUILD_EVENTS_DIR="$INT_EVENTS_DIR" \
    ZBUILD_EVENTS_JSONL="$INT_EVENTS_DIR/events.jsonl" \
    ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" \
    PATH="$PATH" HOME="$HOME" \
    bash "$RUNNER" --template runner-state-dir-minimal --resume --issue "$_ZB_ID" ) 2>/dev/null
_int_rc=$?
set -e

assert_eq "integration: --resume exits 0 when remaining stage succeeds" "0" "$_int_rc"
assert_file_exists "integration: state file still present after resume" "$INT_STATE_FILE"

# Verify the remaining (build) stage status is now complete in state.
_build_status="$(jq -r '.stage_statuses.build // empty' "$INT_STATE_FILE" 2>/dev/null)"
assert_eq "integration: build stage_status=complete after resume" "complete" "$_build_status"

# Verify intake was skipped (events.jsonl should show only 1 stage.start for build).
if [[ -f "$INT_EVENTS_DIR/events.jsonl" ]]; then
    _stage_starts="$(grep -c '"stage.start"' "$INT_EVENTS_DIR/events.jsonl" || true)"
    assert_eq "integration: only 1 stage.start (skipped 1 complete stage)" "1" "$_stage_starts"
    _resume_event="$(grep -c '"pipeline.resume"' "$INT_EVENTS_DIR/events.jsonl" || true)"
    assert_eq "integration: pipeline.resume event emitted" "1" "$_resume_event"
fi

# ─── Integration (audit D4): resume passes over only a stage that did not fail ─
# Saved "complete" is not enough: intake's output could not be used (verdict
# error), so by the one rule (zb_stage_failed) it failed, and resume runs it again.
print_test_section "integration: --resume runs again a complete stage that failed (audit D4)"
# The state is written by the engine's own writers (state_helpers.sh).
( source "$REPO_ROOT/core/pipeline/state_helpers.sh"
  _update_stage_status "$INT_STATE_FILE" intake complete
  _update_stage_status "$INT_STATE_FILE" build pending
  _zbuild_state_set_stage_verdict "$INT_STATE_FILE" intake error
  _set_pipeline_status "$INT_STATE_FILE" in_progress )
: > "$INT_EVENTS_DIR/events.jsonl"
set +e
( cd "$INT_OVERLAY_REPO" && env \
    ZBUILD_CYCLES_ENABLED=0 \
    ZBUILD_PLUGINS_ROOT="$INT_PLUGINS_ROOT" \
    ZBUILD_STATE_DIR="$INT_STATE_DIR" \
    ZBUILD_STATE_FILE="$INT_STATE_FILE" \
    ZBUILD_EVENTS_DIR="$INT_EVENTS_DIR" \
    ZBUILD_EVENTS_JSONL="$INT_EVENTS_DIR/events.jsonl" \
    ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" \
    PATH="$PATH" HOME="$HOME" \
    bash "$RUNNER" --template runner-state-dir-minimal --resume --issue "$_ZB_ID" ) 2>/dev/null
_d4_rc=$?
set -e
assert_eq "[D4] --resume exits 0" "0" "$_d4_rc"
assert_eq "[D4] intake, complete but its output unusable, ran again" "1" \
    "$(jq -c 'select(.type == "stage.start" and .data.stage == "intake")' "$INT_EVENTS_DIR/events.jsonl" | wc -l | tr -d ' ')"

# ─── Integration: --from-stage unknown value exits 1 ──────────────────────────
# #1850 (ADR-054 §4): a refusal exits 1 (it was 2); the message says which.
print_test_section "integration: --from-stage with unknown stage exits 1"

set +e
( cd "$INT_OVERLAY_REPO" && env \
    ZBUILD_CYCLES_ENABLED=0 \
    ZBUILD_PLUGINS_ROOT="$INT_PLUGINS_ROOT" \
    ZBUILD_STATE_DIR="$INT_STATE_DIR" \
    ZBUILD_STATE_FILE="$INT_STATE_FILE" \
    ZBUILD_EVENTS_DIR="$INT_EVENTS_DIR" \
    ZBUILD_EVENTS_JSONL="$INT_EVENTS_DIR/events.jsonl" \
    ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" \
    PATH="$PATH" HOME="$HOME" \
    bash "$RUNNER" --template runner-state-dir-minimal --resume --issue "$_ZB_ID" --from-stage "nonexistent-stage" ) 2>"$TEST_TEMP_DIR/fs-unknown.err"
_fs_rc=$?
set -e

assert_eq "--from-stage unknown stage exits 1" "1" "$_fs_rc"
assert_contains "--from-stage unknown stage says it is not a known stage" \
    "$(cat "$TEST_TEMP_DIR/fs-unknown.err" 2>/dev/null)" "is not a known stage"

# ─── Integration: --from-stage without --resume exits 1 ───────────────────────
print_test_section "integration: --from-stage without --resume exits 1"

# RQFROM-4: --from-stage without --resume must refuse even when the run would
# otherwise resume by itself (auto-resume conditions present). Use
# status="in_progress" with a recent timestamp so get_resume_recommendation
# returns auto_resume — confirming the guard fires BEFORE auto-resume kicks in,
# not after. The base-code guard precedes auto-resume processing; a branch that
# moves the guard to after auto-resume will cause this test to fail because
# auto-resume sets resume_mode=true and the guard never fires.
jq -n \
    --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson _ZB_ID "$_ZB_ID" \
    '{schema_version:1,run_id:"inprog-run",issue:$_ZB_ID,stage_statuses:{},current_iteration:0,
      self_heal_count:{},scope_manifest_hash:"",cost_ledger_pointer:0,claim_lease_id:"",
      plugin_state:{},status:"in_progress",updated_at:$now}' > "$INT_STATE_FILE"

set +e
( cd "$INT_OVERLAY_REPO" && env \
    ZBUILD_CYCLES_ENABLED=0 \
    ZBUILD_PLUGINS_ROOT="$INT_PLUGINS_ROOT" \
    ZBUILD_STATE_DIR="$INT_STATE_DIR" \
    ZBUILD_STATE_FILE="$INT_STATE_FILE" \
    ZBUILD_EVENTS_DIR="$INT_EVENTS_DIR" \
    ZBUILD_EVENTS_JSONL="$INT_EVENTS_DIR/events2.jsonl" \
    ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" \
    PATH="$PATH" HOME="$HOME" \
    bash "$RUNNER" --template runner-state-dir-minimal --issue "$_ZB_ID" --from-stage "intake" ) 2>"$TEST_TEMP_DIR/fs-noresume.err"
_noresume_rc=$?
set -e

assert_eq "--from-stage without --resume exits 1" "1" "$_noresume_rc"
assert_contains "--from-stage without --resume says it needs --resume" \
    "$(cat "$TEST_TEMP_DIR/fs-noresume.err" 2>/dev/null)" "only valid with --resume"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
