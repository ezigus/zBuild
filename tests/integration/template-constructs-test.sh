#!/usr/bin/env bash
# Integration (#978): template CONSTRUCT-TYPE coverage.
#
# The pipeline engine orchestrates three template construct types — a LEAF
# stage, a MAP (stages at once), and a CYCLE — plus any COMBINATION of them in one
# template. These tests prove the ENGINE handles each construct correctly,
# WITHOUT coupling to any shipped roster (simple.yaml / standard.yaml). That
# decoupling is the point: flipping the default template or retiring standard
# must not shatter these tests, because they assert on construct behavior via
# inline / standalone fixtures, never on a roster's stage list.
#
# Harness mirrors cycle-exit-when-success-test.sh: source template.sh +
# the orchestrators, load a fixture by direct file path, stub the dispatch
# hook, and assert on parsed structure + orchestrator events/state.
#
# Coverage boundary (reported to the team lead):
#   - LEAF     → PARSE level. There is no standalone leaf orchestrator; leaf
#                dispatch is reachable only via the full runner (needs an
#                installed/overlay template). We assert the parse structures a
#                leaf correctly (type=leaf, stage:<id> dispatch unit, no
#                cycle/map typing).
#   - CYCLE    → DISPATCH level via cycle_orchestrator_run + stub.
#   - MAP      → PARSE level here; its dispatch is in map-strategy-test.sh.
#   - COMBINED → PARSE (all three structured in one template) + DISPATCH (the
#                cycle within the combined template).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "template constructs — leaf / map / cycle / combined (#978)"
setup_test_env "template-constructs"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"

# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

FIXT="$REPO_ROOT/tests/fixtures/templates"
STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"

_seed() {
    : > "$ZBUILD_EVENTS_JSONL"
    rm -f "$STATE_FILE" "${STATE_FILE}.bak" "${STATE_FILE}.lock"
    jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$STATE_FILE"
}

# Reset ALL per-template module state before each load so a prior fixture's
# structure never leaks into the next assertion. Not just the arrays — also the
# per-stage/cycle/group scalar exports template.sh sets (_TPL_STAGE_TYPE_*,
# _TPL_CYCLE_*_<id>, _TPL_MAP_*, …); this test loads multiple
# fixtures in one process, so stale scalars would otherwise leak (Copilot #1276).
# ${!_TPL_@} expands to every set var named _TPL_*; the arrays are re-created below.
_reset_tpl() {
    unset "${!_TPL_@}" 2>/dev/null || true
    # Re-establish the ONE associative array the blanket unset stripped of its
    # `declare -A` attribute (template.sh:2075) — otherwise its string-key use in
    # _tpl_flow_reaches degrades to arithmetic indexing ("build: unbound variable").
    declare -gA _TPL_FLOW_VISITED=()
    _TPL_STAGES=()
    _TPL_CYCLES=()
    _TPL_MAP_GROUPS=()
}

# The stub mirrors the runner-registered dispatch hook: it sets _CYCLE_DISPATCH_*
# with a passing verdict so the orchestrator runs its happy path.
cycle_dispatch_stage() {
    local stage="$1"
    case "$stage" in
        test) _CYCLE_DISPATCH_VERDICT="pass" ;;
        *)    _CYCLE_DISPATCH_VERDICT="pass" ;;
    esac
    _CYCLE_DISPATCH_STATUS="complete"
    return 0
}

# ─── T1 [leaf] — PARSE level ─────────────────────────────────────────────────
# Reuse the existing leaf-only fixture (runner-state-dir-minimal.yaml: two leaf
# stages, no cycle, no map). Assert the parser structures leaves as leaves.
_seed
_reset_tpl
set +e; load_template "$FIXT/runner-state-dir-minimal.yaml"; rc=$?; set -e
assert_eq "T1a [leaf] template loads rc=0" "0" "$rc"
assert_eq "T1b [leaf] no cycles parsed" "0" "${#_TPL_CYCLES[@]}"
assert_eq "T1c [leaf] no maps parsed" "0" "${#_TPL_MAP_GROUPS[@]}"
assert_eq "T1d [leaf] intake stage type is leaf" "leaf" "${_TPL_STAGE_TYPE_intake:-MISSING}"
assert_eq "T1e [leaf] build stage type is leaf" "leaf" "${_TPL_STAGE_TYPE_build:-MISSING}"
# Dispatch units are plain stage:<id> — no cycle:/map: unit.
assert_eq "T1f [leaf] dispatch units are all stage:<id>" "stage:intake stage:build" "${_TPL_DISPATCH_UNITS[*]}"

# ─── T2 [cycle] — DISPATCH level ─────────────────────────────────────────────
# Load the cycle-only fixture and run it through cycle_orchestrator_run. Assert
# it iterates and CONVERGES via its until/exit predicate.
_seed
_reset_tpl
set +e; load_template "$FIXT/cycle-converges-iter2.yaml"; rc=$?; set -e
assert_eq "T2a [cycle] template loads rc=0" "0" "$rc"
assert_eq "T2b [cycle] one cycle parsed (build-test)" "build-test" "${_TPL_CYCLES[*]}"
assert_eq "T2c [cycle] build-test stage type is cycle" "cycle" "${_TPL_STAGE_TYPE_build_test:-MISSING}"

set +e; cycle_orchestrator_run "build-test" "$ZBUILD_STATE_DIR" "$STATE_FILE"; rc=$?; set -e
assert_eq "T2d [cycle] cycle_orchestrator_run converged rc=0" "0" "$rc"
assert_eq "T2e [cycle] terminated_reason=converged" "converged" "${_CYCLE_LAST_TERMINATED_REASON:-MISSING}"
iter_complete=$(jq -c 'select(.type=="cycle.iteration.complete" and .data.cycle_id=="build-test")' "$ZBUILD_EVENTS_JSONL" | wc -l | tr -d ' ')
assert_gt "T2f [cycle] cycle.iteration.complete fired for build-test" "$iter_complete" "0"
cyc_complete=$(jq -c 'select(.type=="cycle.complete" and .data.cycle_id=="build-test")' "$ZBUILD_EVENTS_JSONL" | wc -l | tr -d ' ')
assert_eq "T2g [cycle] cycle.complete fired once for build-test" "1" "$cyc_complete"

# ─── T4 [combined] — PARSE (all three) + DISPATCH (the cycle) ────────────────
# ONE template with a leaf, a cycle, AND a map (stages at once, ADR-078 §6).
# Prove the parser structures all three in a single load, then dispatch the
# cycle within it. A map's own dispatch is tested in map-strategy-test.sh.
_seed
_reset_tpl
set +e; load_template "$FIXT/all-constructs.yaml"; rc=$?; set -e
assert_eq "T4a [combined] template loads rc=0" "0" "$rc"
# All three dispatch units present, in flow order: leaf, cycle, map.
assert_eq "T4b [combined] dispatch units = leaf + cycle + map in flow order" \
    "stage:intake cycle:refine_cycle map:lens_group" "${_TPL_DISPATCH_UNITS[*]}"
assert_eq "T4c [combined] leaf typed leaf" "leaf" "${_TPL_STAGE_TYPE_intake:-MISSING}"
assert_eq "T4d [combined] cycle typed cycle" "cycle" "${_TPL_STAGE_TYPE_refine_cycle:-MISSING}"
assert_eq "T4e [combined] map typed map" "map" "${_TPL_STAGE_TYPE_lens_group:-MISSING}"
assert_eq "T4f [combined] cycle members structured" "build,test" "${_TPL_CYCLE_FLOW_refine_cycle:-MISSING}"

# Dispatch the CYCLE within the combined template → converges.
set +e; cycle_orchestrator_run "refine_cycle" "$ZBUILD_STATE_DIR" "$STATE_FILE"; rc=$?; set -e
assert_eq "T4i [combined] cycle member dispatches + converges rc=0" "0" "$rc"
assert_eq "T4j [combined] cycle terminated_reason=converged" "converged" "${_CYCLE_LAST_TERMINATED_REASON:-MISSING}"


print_test_results
