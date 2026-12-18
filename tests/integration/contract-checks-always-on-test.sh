#!/usr/bin/env bash
# tests/integration/contract-checks-always-on-test.sh — audit F25 (#2745,
# decided with the user 2026-12-15): the engine's start-up checks have no
# switch. The id-prefix check, the inputs check, the leaf check and the
# startup preflight refuse a run whatever ZBUILD_CONTRACT_VALIDATOR says
# (ADR-054, ADR-077, ADR-067).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNNER="$REPO_ROOT/core/pipeline/runner.sh"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "the start-up checks are always on (audit F25)"
setup_test_env "contract-checks-always-on"

export ZBUILD_VISION_GATE=off ZBUILD_CYCLES_ENABLED=0
PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT"
fixture_link_personas "$PLUGINS_ROOT"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state" ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_STATE_DIR" "$ZBUILD_EVENTS_DIR"
mock_plugin_factory intake agent 0 >/dev/null
mock_plugin_factory build agent 0 >/dev/null
mock_plugin_factory persist tool 0 >/dev/null
mock_plugin_factory teardown tool 0 >/dev/null
_ISSUE="$(zb_test_issue)"
REPO="$(setup_git_temp_repo f25-repo)"
install_template_overlay "$REPO" runner-state-dir-minimal

# Two stages with the same prefix: the run is refused before any stage runs.
sed -i.bak 's/^id_prefix:.*/id_prefix: QQ/' "$ZBUILD_STAGES_ROOT/intake.yaml" "$ZBUILD_STAGES_ROOT/build.yaml"
for _mode in warn off; do
    set +e
    _out="$(cd "$REPO" && ZBUILD_CONTRACT_VALIDATOR="$_mode" bash "$RUNNER" --template runner-state-dir-minimal --issue "$_ISSUE" 2>&1)"; _rc=$?
    set -e
    assert_eq "[F25] a shared id prefix refuses the run, switch set to $_mode" "1" "$_rc"
    assert_contains "[F25] ...saying why ($_mode)" "$_out" "id prefix is missing or shared"
done

# The inputs check: a stage whose required input nothing makes.
source "$REPO_ROOT/core/pipeline/contract-validator.sh"
mkdir -p "$PLUGINS_ROOT/agent/consumer"
cat > "$PLUGINS_ROOT/agent/consumer/manifest.yaml" <<'EOF'
id: consumer
name: Consumer
kind: agent
version: 0.1.0
hooks:
  run: consumer_run
inputs:
  - id: phantom_artifact
    type: file
    source: stage:nonexistent
    required: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/agent/consumer/manifest.yaml"
for _mode in warn off; do
    set +e
    ZBUILD_CONTRACT_VALIDATOR="$_mode" _contract_validate_pipeline consumer "$PLUGINS_ROOT" "$TEST_TEMP_DIR/cv-state.json" >/dev/null 2>&1; _rc=$?
    set -e
    assert_eq "[F25] a manifest that breaks the contract refuses the run, switch set to $_mode" "1" "$_rc"
done

# The leaf check and the startup preflight.
source "$REPO_ROOT/core/pipeline/dispatch.sh"
source "$REPO_ROOT/core/pipeline/template.sh"
source "$REPO_ROOT/core/pipeline/runner.sh"
_leaves=(no-such-stage)
for _mode in warn off; do
    set +e
    ZBUILD_CONTRACT_VALIDATOR="$_mode" _runner_validate_leaf_resolvability _leaves "$PLUGINS_ROOT" >/dev/null 2>&1; _rc=$?
    set -e
    assert_eq "[F25] a stage no plugin runs refuses the run, switch set to $_mode" "no" "$([[ $_rc -eq 0 ]] && echo yes || echo no)"
    set +e
    ZBUILD_CONTRACT_VALIDATOR="$_mode" _runner_validate_startup_preflight "fixture" >/dev/null 2>&1; _rc=$?
    set -e
    assert_eq "[F25] a startup preflight problem refuses the run, switch set to $_mode" "1" "$_rc"
done

cleanup_test_env
print_test_results
