#!/usr/bin/env bash
# Integration (#1295; ADR-078): the map lists the lens stages in simple.yaml, and
# each listed stage is dispatched as itself.
#
# SPEC-1: review_lenses is a map member of delivery_loop that lists the 8 lens
#         stages, lens-<lens> (#2630 adds the tests lens, #2650 the rules lens).
# SPEC-2: _strategy_run_map dispatches exactly 8 work units, one per stage.
# SPEC-3: each work unit runs the plugin its stage file names (review-lens) as
#         that stage — the stage name, not the group's, reaches plugin_hook_call.
# SPEC-5: ZBUILD_PLATFORM stays "generic" for every stage (platform not hijacked).
# SPEC-6: review-lens's _review_lens_id() reads the lens from the stage's own
#         file (config.lens): the same lens-<lens>.json names as before.
# SPEC-9: the lens a stage is does not depend on its result file (#1840's v2
#         migration): a v2 result already on disk, naming another lens, changes nothing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "map operator — review_lenses dispatch + work-unit env contract (#1295)"
setup_test_env "map-review-lenses-dispatch"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
export ZBUILD_TEMPLATES_DIR=""   # use shipped templates

# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/strategies/map.sh
source "$REPO_ROOT/core/pipeline/strategies/map.sh"
# shellcheck source=../../core/pipeline/strategies/common.sh
source "$REPO_ROOT/core/pipeline/strategies/common.sh"

SIMPLE_TPL="$REPO_ROOT/config/templates/simple.yaml"
STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$STATE_FILE"

# ─── SPEC-1: template load ────────────────────────────────────────────────────
print_test_section "SPEC-1: review_lenses lists the lens stages in simple.yaml"

set +e; load_template "$SIMPLE_TPL"; _load_rc=$?; set -e
assert_eq "[SPEC-1] simple.yaml loads rc=0" "0" "$_load_rc"

_has_map_unit=0
# #2433: the lenses run inside delivery_loop — a map member of the loop, not a
# top-level unit of their own.
for _u in "${_TPL_DISPATCH_UNITS[@]}"; do
    [[ "$_u" == "map:review_lenses" ]] && { _has_map_unit=1; break; }
done
assert_eq "[SPEC-1] review_lenses is no top-level dispatch unit (#2433)" "0" "$_has_map_unit"
assert_contains "[SPEC-1] review_lenses is a member of delivery_loop (#2433)" \
    ",${_TPL_CYCLE_STAGES_delivery_loop:-}," ",review_lenses,"
assert_eq "[SPEC-1] review_lenses is a map member" "map" "${_TPL_STAGE_TYPE_review_lenses:-}"
_LENSES=(security performance red-team correctness tests scope sre rules)
_want=""; for _el in "${_LENSES[@]}"; do _want+="${_want:+,}lens-$_el"; done
assert_eq "[SPEC-1] the map lists the 8 lens stages" "$_want" "${_TPL_MAP_ELEMENTS_review_lenses:-MISSING}"

# ─── SPEC-2 / SPEC-3 / SPEC-5: work-unit dispatch ───────────────────────────
print_test_section "SPEC-2/3/5: one work unit per lens stage"

PLUGINS_ROOT="$REPO_ROOT/plugins"
WU_ENV_LOG="$TEST_TEMP_DIR/wu-env.log"
: > "$WU_ENV_LOG"

# The orch backend is replaced at its contract: each dispatched work unit is
# read for the plugin, the stage and the platform it runs, and not run.
orch_spawn()    { mkdir -p "${TMPDIR:-/tmp}/zbuild-map-pool-$1/results" "${TMPDIR:-/tmp}/zbuild-map-pool-$1/pids"; return 0; }
orch_dispatch() {
    local _wu="${2:-}" _call _plat
    _call="$(/usr/bin/grep -m1 "^plugin_hook_call " "$_wu" 2>/dev/null || true)"
    _plat="$(/usr/bin/grep -m1 "^export ZBUILD_PLATFORM=" "$_wu" 2>/dev/null || true)"
    _plat="${_plat#export ZBUILD_PLATFORM=\'}"; _plat="${_plat%\'}"
    printf '%s plat=[%s]\n' "$_call" "$_plat" >> "$WU_ENV_LOG"
    printf 'slot-001\n'
    return 0
}
orch_collect()  { return 0; }
orch_shutdown() { rm -rf "${TMPDIR:-/tmp}/zbuild-map-pool-$1" 2>/dev/null || true; return 0; }

set +e
_strategy_run_map "map-pool-spec2" "review_lenses" "${_TPL_MAP_ELEMENTS_review_lenses//,/$'\n'}" \
    "$STATE_FILE" "$PLUGINS_ROOT"
_map_rc=$?
set -e
assert_eq "[SPEC-2] _strategy_run_map exits 0" "0" "$_map_rc"

_dispatch_count=$(/usr/bin/grep -c "^plugin_hook_call " "$WU_ENV_LOG" 2>/dev/null) || _dispatch_count=0
assert_eq "[SPEC-2] exactly 8 work units dispatched" "8" "$_dispatch_count"

for _el in "${_LENSES[@]}"; do
    _found=$(/usr/bin/grep -cF "plugin_hook_call '$PLUGINS_ROOT/agent/review-lens' run 'lens-$_el' " "$WU_ENV_LOG" 2>/dev/null) || _found=0
    assert_eq "[SPEC-3] lens-$_el runs review-lens as itself, once" "1" "$_found"
done

_generic_count=$(/usr/bin/grep -c "plat=\[generic\]" "$WU_ENV_LOG" 2>/dev/null) || _generic_count=0
assert_eq "[SPEC-5] all 8 work units have platform=generic" "8" "$_generic_count"

# ─── SPEC-6: _review_lens_id() reads the stage's own file ───────────────────
print_test_section "SPEC-6: _review_lens_id() reads the lens from the stage file"

for _el in "${_LENSES[@]}"; do
    _resolved="$(ZBUILD_CURRENT_STAGE="lens-$_el" bash -c '
        source "$1/scripts/lib/helpers.sh"
        source "$1/plugins/agent/review-lens/plugin.sh"
        _review_lens_id' _ "$REPO_ROOT")"
    assert_eq "[SPEC-6] stage lens-$_el: _review_lens_id() is '$_el'" "$_el" "$_resolved"
done

# ─── SPEC-9 [guard/#1840]: the lens is the stage file's, not its result's ──
print_test_section "SPEC-9: a v2 result on disk does not change which lens a stage is"
_s9_art="$TEST_TEMP_DIR/s9-artifacts"; mkdir -p "$_s9_art"
for _el in "${_LENSES[@]}"; do
    printf '{"result_contract":3,"outcome":"pass","lens":"not-%s"}\n' "$_el" > "$_s9_art/lens-$_el.json"
    _id_v2="$(ZBUILD_CURRENT_STAGE="lens-$_el" ZBUILD_ARTIFACT_DIR="$_s9_art" bash -c '
        source "$1/scripts/lib/helpers.sh"
        source "$1/plugins/agent/review-lens/plugin.sh"
        _review_lens_id' _ "$REPO_ROOT")"
    assert_eq "[SPEC-9] stage lens-$_el is still lens '$_el' with a v2 result on disk" "$_el" "$_id_v2"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
