#!/usr/bin/env bash
# Tests: core/pipeline/dispatch.sh — stage→plugin resolver (issue #365, ADR-078 §1)
#
# dispatch.sh is safety-critical: it routes pipeline stages to plugin
# directories. A misroute = wrong plugin executes = downstream pipeline
# behaves unpredictably. The function under test is resolve_stage_plugin: a
# stage runs the plugin its stage file names (runs:), and nothing else.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "core/pipeline/dispatch — stage→plugin resolver (#365)"
setup_test_env "pipeline-dispatch"

# Use shared factory from test-helpers.sh (Wave 4)
_make_plugin() { mock_plugin_factory "$@"; }

# ─── Shared env — point dispatch at the test temp dir ───────────────────────
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$TEST_TEMP_DIR/events"

# Source the module under test. dispatch.sh self-sources registry.sh if
# yaml_get / discover_plugins aren't defined, so we test that path too by
# sourcing dispatch.sh WITHOUT pre-sourcing registry.sh.
# shellcheck source=../../core/pipeline/dispatch.sh
source "$REPO_ROOT/core/pipeline/dispatch.sh"

# ─── Test 1: function defined + self-sourcing of registry worked ─────────────
print_test_section "Section 1: load + self-source registry"

if declare -F resolve_stage_plugin >/dev/null 2>&1; then
    assert_pass "resolve_stage_plugin is defined after sourcing dispatch.sh"
else
    assert_fail "resolve_stage_plugin is defined after sourcing dispatch.sh"
fi
if declare -F yaml_get >/dev/null 2>&1; then
    assert_pass "dispatch.sh self-sources yaml_get from registry.sh"
else
    assert_fail "dispatch.sh self-sources yaml_get from registry.sh"
fi

# _rsp <stage> [plugins_root] — "<rc>|<dir>|<stderr>"
_rsp() {
    local out err rc
    err="$(mktemp "$TEST_TEMP_DIR/err.XXXXXX")"
    set +e; out="$(resolve_stage_plugin "$@" 2>"$err")"; rc=$?; set -e
    printf '%s|%s|%s' "$rc" "$out" "$(cat "$err")"
}
_stage() { mkdir -p "$ZBUILD_STAGES_ROOT"; printf 'id: %s\nruns: %s\n' "$1" "$2" > "$ZBUILD_STAGES_ROOT/$1.yaml"; }

# ─── Test 2: a stage runs the plugin its stage file names ───────────────────
print_test_section "Section 2: runs: names the plugin"

_make_plugin "intake"   >/dev/null
_make_plugin "build"    >/dev/null
_make_plugin "test"     "tool" >/dev/null
_r="$(_rsp intake)"
assert_eq "rc=0 when the stage file runs a plugin" "0" "${_r%%|*}"
assert_contains "returned dir is the plugin 'intake'" "$_r" "/intake|"
_r="$(_rsp test)"
assert_contains "returned dir is under tool/ for a tool-kind plugin" "$_r" "tool/test|"

# Two stages may run one plugin (ADR-078 §4); the stage's name is not the plugin's.
_stage lens-one build
_r="$(_rsp lens-one)"
assert_eq "rc=0 for a stage whose name is not its plugin's id" "0" "${_r%%|*}"
assert_contains "...it resolves to the plugin runs: names" "$_r" "/build|"

# ─── Test 3: a stage with no stage file, or whose runs: names no plugin ─────
print_test_section "Section 3: not-found returns rc=1 and says why"

_r="$(_rsp nonexistent-stage)"
assert_eq "rc=1 when the stage has no stage file" "1" "${_r%%|*}"
assert_contains "...and says so" "$_r" "nonexistent-stage has no stage file"
_stage orphan no-such-plugin
_r="$(_rsp orphan)"
assert_eq "rc=1 when runs: names no plugin" "1" "${_r%%|*}"
assert_contains "...and names what it runs" "$_r" "runs no-such-plugin, which is not a plugin"
printf 'id: bare\n' > "$ZBUILD_STAGES_ROOT/bare.yaml"
_r="$(_rsp bare)"
assert_eq "rc=1 when the stage file has no runs:" "1" "${_r%%|*}"
# A plugin with the stage's name is not enough: the stage file decides.
_make_plugin "loner" >/dev/null
unlink "$ZBUILD_STAGES_ROOT/loner.yaml" 2>/dev/null || true
_r="$(_rsp loner)"
assert_eq "rc=1 for a plugin with no stage file, though the ids match" "1" "${_r%%|*}"

# ─── Test 4: explicit plugins_root arg overrides ZBUILD_PLUGINS_ROOT ─────────
print_test_section "Section 4: explicit plugins_root arg wins over env"

alt_root="$TEST_TEMP_DIR/alt-plugins"
mkdir -p "$alt_root/agent/special"
cat > "$alt_root/agent/special/manifest.yaml" <<EOF
id: special
name: Special
kind: agent
version: 0.0.1
hooks:
  run: special_run
EOF
zb_test_stage_of "$alt_root/agent/special/manifest.yaml"
_stage special special
_r="$(_rsp special "$alt_root")"
assert_eq "rc=0 when runs: names a plugin in the explicit plugins_root" "0" "${_r%%|*}"
assert_contains "explicit plugins_root arg overrides env" "$_r" "alt-plugins/agent/special|"
_r="$(_rsp special)"
assert_eq "rc=1 when the plugin exists only outside the env plugins_root" "1" "${_r%%|*}"

# ─── Test 5: runs: is matched exactly ───────────────────────────────────────
print_test_section "Section 5: runs: matches a plugin id exactly"

_stage s-prefix intak
_stage s-super intakex
assert_eq "rc=1 for runs: intak (a prefix of intake)" "1" "$(_r="$(_rsp s-prefix)"; echo "${_r%%|*}")"
assert_eq "rc=1 for runs: intakex (longer than intake)" "1" "$(_r="$(_rsp s-super)"; echo "${_r%%|*}")"
# The shell reader the lints and the prompt use (scripts/lib/stages-root.sh) matches exactly too.
_cd=""; zb_manifest_code_dir_v _cd "$ZBUILD_STAGES_ROOT/s-prefix.yaml" || true
assert_eq "the stage file reader finds no plugin for runs: intak" "" "$_cd"

# ─── Teardown ────────────────────────────────────────────────────────────────
cleanup_test_env
print_test_results
