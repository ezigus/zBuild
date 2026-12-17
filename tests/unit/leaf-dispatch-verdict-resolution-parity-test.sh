#!/usr/bin/env bash
# Tests: runner.sh leaf dispatch reads a stage's verdict by its stage file (#1770, ADR-078).
#
# The leaf dispatch rc==0 verdict-resolution block once called
# _find_plugin_for_stage (id-only), which silently missed stages whose plugin id
# ≠ stage name. ADR-078: a stage's outputs are in its stage file, so the verdict
# is read through the stage file, whatever plugin it runs.
#
# SPEC-1 (change): a stage whose name is not its plugin's id gets a real verdict.
# SPEC-2 (change): runner.sh's leaf verdict reads the stage's file.
# SPEC-3 (guard): the same-name leaf stages resolve too.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "leaf dispatch verdict resolution — resolve_stage_plugin parity (#1770)"
setup_test_env "leaf-dispatch-verdict-parity"
# shellcheck source=../../tests/lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"
# runner.sh with main's steps read back in at their calls (#2743): main's code
# is read as it runs.
_RUNNER_MAIN_SRC="$TEST_TEMP_DIR/runner-main.sh"
zb_test_runner_main_src "$REPO_ROOT" > "$_RUNNER_MAIN_SRC"

_test_cleanup_hook() { cleanup_test_env; }

# ─── Events setup (required by verdict.sh / eb_emit_event) ──────────────────
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/pipeline/dispatch.sh
source "$REPO_ROOT/core/pipeline/dispatch.sh"
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"

REAL_PLUGINS_ROOT="$REPO_ROOT/plugins"

# ─── Fixture: a stage whose name is not its plugin's id ─────────────────────
# Stage 'my-stage' runs plugin 'my-impl-plugin'; its stage file declares the output.
_tt="$TEST_TEMP_DIR"; while [[ "$_tt" == *//* ]]; do _tt="${_tt//\/\//\/}"; done   # the index spells paths with one slash
FIXTURE_PLUGIN_DIR="$_tt/plugins/my-impl-plugin"
STATE_DIR="$TEST_TEMP_DIR/state"
ART_DIR="$STATE_DIR/artifacts"
mkdir -p "$FIXTURE_PLUGIN_DIR" "$ART_DIR"

cat > "$FIXTURE_PLUGIN_DIR/manifest.yaml" <<'EOF'
id: my-impl-plugin
name: My Impl Plugin
kind: tool
version: 0.0.1
hooks:
  run: my_impl_plugin_run
requires:
  core: [event-bus]
provides:
  result_contract: 3
EOF
cat > "$ZBUILD_STAGES_ROOT/my-stage.yaml" <<'EOF'
id: my-stage
runs: my-impl-plugin
outputs:
  - id: my_result
    path: ${artifact_dir}/my-result.json
    type: json
    required: true
    primary: true
EOF

# Write a passing verdict artifact so runner_read_stage_verdict returns 'pass'.
printf '%s' '{"result_contract":3,"outcome":"pass","reason":"fixture"}' > "$ART_DIR/my-result.json"

FIXTURE_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"

# ─── SPEC-1: a stage whose name is not its plugin's id gets a real verdict ───
print_test_section "[SPEC-1] divergent-id verdict via the stage file"

# No manifest at rc 0 is a contract violation (#1850, ADR-054 §5): `error`.
_old_verdict="$(runner_read_stage_verdict "$STATE_DIR" "" "my-stage" 0)"
assert_eq "[SPEC-1] no manifest is 'error' (#1850; was unknown)" "error" "$_old_verdict"

_new_dir="$(resolve_stage_plugin "my-stage" "$FIXTURE_PLUGINS_ROOT" 2>/dev/null || true)"
assert_eq "[SPEC-1] resolve_stage_plugin returns the plugin its stage file runs" \
    "$FIXTURE_PLUGIN_DIR" "$_new_dir"

_new_manifest=""; _inputs_stage_manifest_v _new_manifest "my-stage" || _new_manifest=""
_new_verdict="$(runner_read_stage_verdict "$STATE_DIR" "$_new_manifest" "my-stage" 0)"
assert_eq "[SPEC-1] the verdict read by the stage file is 'pass' (not 'unknown')" \
    "pass" "$_new_verdict"

# ─── SPEC-2: runner.sh's leaf verdict reads the stage's file ────────────────
print_test_section "[SPEC-2] runner.sh verdict-resolution block reads the stage file"

_good_assign="$(grep '_inputs_stage_manifest_v _verdict_manifest "\$stage"' \
    "$_RUNNER_MAIN_SRC" || true)"
assert_contains "[SPEC-2] runner.sh reads _verdict_manifest from the stage's file" \
    "$_good_assign" "_inputs_stage_manifest_v"

# ─── SPEC-3: the same-name leaf stages resolve too ──────────────────────────
print_test_section "[SPEC-3] same-id leaf stages resolve correctly (regression guard)"

for _stage in intake pr; do   # #2680: deploy, validate and monitor removed
    _resolved_dir="$(ZBUILD_STAGES_ROOT="$REPO_ROOT/config/stages" resolve_stage_plugin "$_stage" "$REAL_PLUGINS_ROOT" 2>/dev/null || true)"
    # Guard the empty case FIRST: an empty resolution would build "/manifest.yaml".
    if [[ -z "$_resolved_dir" ]]; then
        assert_fail "[SPEC-3] resolve_stage_plugin($_stage) returns a plugin dir" \
            "resolution returned empty — no stage file or no plugin under $REAL_PLUGINS_ROOT"
        continue
    fi
    assert_pass "[SPEC-3] resolve_stage_plugin($_stage) returns a plugin dir"
    assert_file_exists \
        "[SPEC-3] resolve_stage_plugin($_stage) resolves to a dir with manifest.yaml" \
        "$_resolved_dir/manifest.yaml"
done

# ─── Results ─────────────────────────────────────────────────────────────────
print_test_results
