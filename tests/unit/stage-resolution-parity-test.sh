#!/usr/bin/env bash
# Tests: core/pipeline/dispatch.sh resolve_stage_plugin (ADR-042, ADR-078)
# Uniform stage→plugin resolution across leaf/cycle/map dispatch paths.
#
# Invariant under test: a stage resolves to its plugin by the SAME rule
# everywhere. ADR-078: a stage is its stage file (config/stages/<stage>.yaml),
# and its `runs:` names the plugin, by the plugin's id; a stage's name need not
# equal its plugin's id (every lens-* stage runs review-lens). There are no roles.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "core/pipeline/dispatch.sh — resolve_stage_plugin by stage file (ADR-042, ADR-078)"
setup_test_env "stage-resolution-parity"

_test_cleanup_hook() { cleanup_test_env; }

# ─── Source under test ───────────────────────────────────────────────────────
# dispatch.sh provides resolve_stage_plugin (and sources the registry).
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/dispatch.sh
source "$REPO_ROOT/core/pipeline/dispatch.sh"

PLUGINS_ROOT="$REPO_ROOT/plugins"
SIMPLE_TPL="$REPO_ROOT/config/templates/simple.yaml"

# Load the shipped template, as the engine does before any dispatch.
set +e
load_template "$SIMPLE_TPL"
_load_rc=$?
set -e
assert_eq "[SETUP] simple.yaml loads without error" "0" "$_load_rc"

# Helper: basename of resolve_stage_plugin output (empty on miss). Guard the
# empty case explicitly — `basename ""` prints "." on some implementations.
_resolve() { local _p; _p="$(resolve_stage_plugin "$1" "$PLUGINS_ROOT" 2>/dev/null || true)"; [[ -n "$_p" ]] && basename "$_p" || true; }
_resolve_raw() { resolve_stage_plugin "$1" "$PLUGINS_ROOT" 2>/dev/null || true; }

# ─── SPEC-1: a map is no stage — the group name resolves to nothing ─────────
# ADR-078: a map lists stages, each dispatched as itself; review_lenses has no
# stage file, so it runs no plugin.
assert_eq "[SPEC-1] the map review_lenses is no stage: it resolves to nothing" "" "$(_resolve review_lenses)"

# ─── SPEC-2: a stage whose name is not its plugin's id resolves by runs: ─────
assert_eq "[SPEC-2] lens-security → review-lens (its runs:)" "review-lens" "$(_resolve lens-security)"
assert_eq "[SPEC-2] release → teardown (its runs:)" "teardown" "$(_resolve release)"
assert_file_exists "[SPEC-2] the resolved plugin dir has a manifest" "$(_resolve_raw lens-security)/manifest.yaml"

# ─── SPEC-3: the cycle members resolve to the plugin their stage file runs ───
assert_eq "[SPEC-3] test → test"                         "test"             "$(_resolve test)"
assert_eq "[SPEC-3] issue-acceptance → issue-acceptance" "issue-acceptance" "$(_resolve issue-acceptance)"
assert_eq "[SPEC-3] build → build"                       "build"            "$(_resolve build)"

# ─── SPEC-4: a stage with no stage file resolves to nothing ─────────────────
# Assert BOTH the empty stdout and the non-zero return code (rc=1 on a miss),
# so a regression that returns rc=0 with empty output is caught.
assert_eq "[SPEC-4] unknown stage resolves to EMPTY stdout" "" "$(_resolve nonexistent-stage-xyz)"
set +e
resolve_stage_plugin nonexistent-stage-xyz "$PLUGINS_ROOT" >/dev/null 2>&1
_miss_rc=$?
set -e
assert_eq "[SPEC-4] unknown stage returns rc=1 (miss)" "1" "$_miss_rc"

# ─── SPEC-5: fail-closed — runs: names no plugin → rc=1, saying so ─────────
# Nothing falls back to a plugin of the stage's name: build's stage file
# running a plugin that does not exist resolves to nothing.
_ST5="$TEST_TEMP_DIR/stages5"; mkdir -p "$_ST5"
printf 'id: build\nruns: ghost-plugin-spec5-xyz\n' > "$_ST5/build.yaml"
set +e
_spec5_err="$(ZBUILD_STAGES_ROOT="$_ST5" resolve_stage_plugin "build" "$PLUGINS_ROOT" 2>&1 >/dev/null)"
_spec5_rc=$?
set -e
assert_eq "[SPEC-5] fail-closed: runs: names no plugin → rc=1 (no plugin of the stage's name)" "1" "$_spec5_rc"
assert_contains "[SPEC-5] ...and says which plugin is missing" "$_spec5_err" "ghost-plugin-spec5-xyz"

# ─── SPEC-7: pr stage resolves to pr-delivery, not pr-open ──────────────────
# pr-open's plugin id is `pr`; the pr stage's file runs pr-delivery, and the
# stage file is what decides (ADR-078).
assert_eq "[SPEC-7] pr stage resolves to pr-delivery (its runs:, not the plugin with id pr)" \
    "pr-delivery" "$(_resolve pr)"

# ─── Results ─────────────────────────────────────────────────────────────────
print_test_results
