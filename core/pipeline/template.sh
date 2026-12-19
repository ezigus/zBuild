#!/usr/bin/env bash
# core/pipeline/template.sh — Template loading and stage resolution (issue #208)
# ADR-011 (platform-aware modularity), ADR-027 (canonical stage sequence)
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail here.

[[ -n "${_ZBUILD_TEMPLATE_LOADED:-}" ]] && return 0
_ZBUILD_TEMPLATE_LOADED=1

_ZBUILD_TEMPLATE_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZBUILD_ROOT="$(cd "$_ZBUILD_TEMPLATE_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$_ZBUILD_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../plugin-registry/registry.sh
source "$_ZBUILD_ROOT/core/plugin-registry/registry.sh"
# ADR-027 (Wave 17-B #703): template.deprecated_shape event on old-shape load.
# Defensive source — event-bus is a no-op when ZBUILD_EVENTS_JSONL is unset.
if ! declare -F eb_emit_event >/dev/null 2>&1; then
    # shellcheck source=../event-bus/event-bus.sh
    source "$_ZBUILD_ROOT/core/event-bus/event-bus.sh" 2>/dev/null || true
fi

# ADR-027 §1 (#1299): stage membership + order are NOT an engine-owned hardcoded
# roster. Membership is enforced by the manifest-derived resolvability preflight
# (_runner_validate_leaf_resolvability, runner-preflight.sh — every leaf must resolve to a
# plugin) and order by the upstream-input data-dependency DAG (contract-validator.sh).
# The retired _ZBUILD_CANONICAL_STAGES array + ZBUILD_LEGACY_STAGE_VALIDATION
# kill-switch (the strangler escape hatch) are deleted; the preflight + DAG are the
# sole enforcement.

# Module-level state — populated by load_template
_TPL_DEFAULT_STRATEGY="fanout"
_TPL_MERGE_POLICY="auto_unless_flagged"
_TPL_STAGES=()
# #1831: ordered stage ids that run on EVERY exit path (success, non-zero rc,
# SIGINT, SIGTERM, timeout). Declared by the template's top-level `always_run:`
# list, NOT part of _TPL_STAGES[] — an always-run stage is not in the flow.
_TPL_ALWAYS_RUN=()
# ADR-021 (#512): list of dispatch units in template order. Each entry is
# "stage:<id>" or "cycle:<id>". Empty `cycles:` block → every unit is "stage:<id>"
# (backwards-compat — runner behavior identical to today).
_TPL_DISPATCH_UNITS=()
# ADR-021: list of cycle ids declared in template (in declaration order).
_TPL_CYCLES=()
# issue #1295 (ADR-054 §3): list of map group ids declared in template (in
# declaration order). A `type: map` group folds to one "map:<gid>" dispatch unit.
_TPL_MAP_GROUPS=()

# ADR-015 v1 (#438): recognized io.destination tokens. Unknown tokens fail at
# template load time with an actionable error listing the valid set.
readonly _ZBUILD_IO_DESTINATIONS_VALID=(file stdout gh_comment)

# shellcheck disable=SC2034  # its lists are filled and read by the steps in template-load.sh
load_template() {
    local template_file="$1"
    if [[ ! -f "$template_file" ]]; then
        error "load_template: file not found: $template_file"
        return 1
    fi
    # ADR-069 #1188: remember the source path so lightweight per-stage getters
    # (e.g. template_stage_negctl_timeout) can read additive scalar knobs without
    # threading them through the pipe-delimited row shape.
    _TPL_SOURCE_FILE="$template_file"; export _TPL_SOURCE_FILE
    # Every stage's time limit, read now in the runner's shell so each dispatch
    # inherits it (ADR-065 §5); forced, as the file may have changed since.
    declare -F template_stage_time_limits_reload >/dev/null 2>&1 && template_stage_time_limits_reload

    _tpl_load_refuse_retired "$template_file" || return 1
    _tpl_load_settings "$template_file" || return 1
    _tpl_load_scrub
    local stage_rows defs_rows
    _tpl_load_rows "$template_file" || return 1
    local -A stage_def_row=()
    _tpl_load_defs
    # Phase 1: collect ids in execution order + extract cycle metadata.
    local -a collected_ids=()
    local -a collected_io_dests=()
    local -a collected_io_tail=()
    local -a collected_io_redact=()
    local -a collected_router_timeout=()
    local -a collected_router_max_turns=()
    local -a collected_router_max_iterations=()
    local -a collected_router_retries=()
    local -a stage_data_rows=()

    _tpl_load_collect || return 1
    # ADR-027 §1: a loop that includes itself is refused before anything walks
    # the loops (#2782: every walk below recursed without end and crashed bash).
    _tpl_validate_flow_acyclic || return 1

    # Validate io/router before mutating per-stage state. Stage membership + order
    # are enforced downstream: the manifest-derived resolvability preflight
    # (runner.sh) + the data-dependency DAG (contract-validator.sh) — not here.
    _tpl_validate_io_dests collected_ids collected_io_dests || return 1
    _tpl_validate_io_knobs collected_ids collected_io_tail collected_io_redact \
        collected_router_timeout collected_router_max_turns \
        collected_router_max_iterations collected_router_retries || return 1

    # #2271: a loop's stages are collected as each loop's definition arrives —
    # inner loops first — so a direct member between two inner loops (impact,
    # between the design and build loops) would land last. Put each top-level
    # loop's stages back in the order they run.
    _tpl_order_by_flow stage_data_rows

    _tpl_load_populate || return 1
    _tpl_load_always_run "$template_file" || return 1
    _tpl_validate_stage_names && _tpl_map_stage_settings || return 1
    _tpl_validate_cycles || return 1
    _tpl_build_dispatch_units || return 1

    _tpl_load_types
}

# Groups of this file's functions live in the files below, moved whole (no behaviour
# change, 2026-12-13) so each file stays under 500 lines (ADR-065).
# shellcheck source=./template-parse.sh
source "$_ZBUILD_TEMPLATE_DIR/template-parse.sh"
# shellcheck source=./template-validate.sh
source "$_ZBUILD_TEMPLATE_DIR/template-validate.sh"
# shellcheck source=./template-dispatch-units.sh
source "$_ZBUILD_TEMPLATE_DIR/template-dispatch-units.sh"
# shellcheck source=./template-new-shape.sh
source "$_ZBUILD_TEMPLATE_DIR/template-new-shape.sh"
# shellcheck source=./template-load.sh
source "$_ZBUILD_TEMPLATE_DIR/template-load.sh"
# shellcheck source=./template-load-rows.sh
source "$_ZBUILD_TEMPLATE_DIR/template-load-rows.sh"
# shellcheck source=./template-flow.sh
source "$_ZBUILD_TEMPLATE_DIR/template-flow.sh"
# shellcheck source=./template-accessors.sh
source "$_ZBUILD_TEMPLATE_DIR/template-accessors.sh"

# _tpl_translate_new_shape <file> — read an ADR-027 template and emit the same
# pipe-delimited row stream the old shape's parsers emit:
# <stage_rows>\037<defs_rows>. The awk program, in named steps, is in
# template-new-shape.sh.
_tpl_translate_new_shape() {
    awk -v US=$'\037' "$_ZBUILD_TEMPLATE_NS_AWK" "$1"
}

# _tpl_validate_flow_acyclic (template-flow.sh) — ADR-027 reference-graph acyclicity.
# Detects when a cycle id appears in any of its descendants flows. For each
# cycle, walks the transitive _TPL_CYCLE_STAGES_* graph and refuses to load if
# the cycle's own id is reachable from itself. Uses a module-level visited
# map (_TPL_FLOW_VISITED) so the recursive helper does not need a nameref
# (avoids Bash circular-nameref warnings on common names like `_vis`).
declare -gA _TPL_FLOW_VISITED=()

# Per-stage `timeout_s:` (the whole-stage limit): template_stage_time_limit in
# scripts/lib/stage-time-limit.sh, which plugin_hook_call loads too.
# shellcheck source=../../scripts/lib/stage-time-limit.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-time-limit.sh"

# #2187 / #2439: per-stage `retry:` — template_stage_retry in
# scripts/lib/stage-retry.sh, which plugin_hook_call loads too.
# shellcheck source=../../scripts/lib/stage-retry.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-retry.sh"
