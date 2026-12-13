#!/usr/bin/env bash
# core/pipeline/template.sh — Template loading and stage resolution (issue #208)
# ADR-009 (platform-aware modularity), ADR-013 (canonical stage sequence)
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

# ADR-047 §5 (#1299): stage membership + order are NOT an engine-owned hardcoded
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
# ADR-039 (#1130): list of parallel group ids declared in template (in
# declaration order). Sibling of _TPL_CYCLES — a `type: parallel` group folds
# to one "parallel:<gid>" dispatch unit. Template-layer parse/validate only;
# execution lands in a later issue.
_TPL_PARALLEL_GROUPS=()
# issue #1295 (ADR-047 §2): list of map group ids declared in template (in
# declaration order). A `type: map` group folds to one "map:<gid>" dispatch unit.
_TPL_MAP_GROUPS=()

# ADR-015 v1 (#438): recognized io.destination tokens. Unknown tokens fail at
# template load time with an actionable error listing the valid set.
readonly _ZBUILD_IO_DESTINATIONS_VALID=(file stdout gh_comment)

load_template() {
    local template_file="$1"
    if [[ ! -f "$template_file" ]]; then
        error "load_template: file not found: $template_file"
        return 1
    fi
    # ADR-036 #1188: remember the source path so lightweight per-stage getters
    # (e.g. template_stage_negctl_timeout) can read additive scalar knobs without
    # threading them through the pipe-delimited row shape.
    _TPL_SOURCE_FILE="$template_file"; export _TPL_SOURCE_FILE
    # Every stage's time limit, read now in the runner's shell so each dispatch
    # inherits it (ADR-065 §5); forced, as the file may have changed since.
    declare -F template_stage_time_limits_reload >/dev/null 2>&1 && template_stage_time_limits_reload

    # ADR-021 v2 (#585): legacy top-level `cycles:` block is a hard-break.
    # Detect and refuse with a pointer to the migration helper.
    if awk 'BEGIN{rc=1} /^cycles:[[:space:]]*$/ {rc=0; exit} END{exit rc}' "$template_file"; then
        error "load_template: legacy 'cycles:' block detected in $template_file"
        error "  v2 template syntax inlines cycles as stage entries (type: cycle)"
        error "  with per-stage attributes hoisted into a top-level"
        error "  'stage_definitions:' map (see ADR-021 v2 / issue #585)."
        error "  Run: scripts/migrate-template-v2.sh '$template_file' --in-place"
        return 1
    fi
    # ADR-055 §4 (amended 2026-10-12): cycle `feedback:` wires are retired —
    # every stage gets every stage's latest output under Previous work
    # (ADR-068 §8), so a wire would promise a delivery nothing makes.
    if awk 'BEGIN{rc=1} /^[[:space:]]+feedback:([[:space:]]|$)/ {rc=0; exit} END{exit rc}' "$template_file"; then
        error "load_template: 'feedback:' is retired (ADR-055 §4) in $template_file"
        error "  every stage already gets every stage's latest output under Previous work"
        error "  (ADR-068 §8); remove the feedback: block from the cycle."
        return 1
    fi

    _TPL_DEFAULT_STRATEGY="$(yaml_get "$template_file" "defaults.strategy")"
    [[ -z "$_TPL_DEFAULT_STRATEGY" ]] && _TPL_DEFAULT_STRATEGY="fanout"

    local _raw_merge_policy
    _raw_merge_policy="$(yaml_get "$template_file" "merge_policy")"
    if [[ -z "$_raw_merge_policy" ]]; then
        _TPL_MERGE_POLICY="auto_unless_flagged"
    elif [[ "$_raw_merge_policy" == "auto_unless_flagged" || "$_raw_merge_policy" == "auto" || "$_raw_merge_policy" == "manual" ]]; then
        _TPL_MERGE_POLICY="$_raw_merge_policy"
    else
        error "load_template: invalid merge_policy '${_raw_merge_policy}' (valid: auto_unless_flagged | auto | manual)"
        return 1
    fi
    export _TPL_MERGE_POLICY

    # #2367: the run's branch name; {key} is the run's identity (issue-<n>).
    _TPL_BRANCH="$(yaml_get "$template_file" "branch")"
    [[ -n "$_TPL_BRANCH" ]] || _TPL_BRANCH="zbuild/{key}"
    export _TPL_BRANCH

    local _raw_pr_draft
    _raw_pr_draft="$(yaml_get "$template_file" "pr_draft")"
    if [[ -z "$_raw_pr_draft" ]]; then
        _TPL_PR_DRAFT="false"
    elif [[ "$_raw_pr_draft" == "true" || "$_raw_pr_draft" == "false" ]]; then
        _TPL_PR_DRAFT="$_raw_pr_draft"
    else
        error "load_template: invalid pr_draft '${_raw_pr_draft}' (valid: true | false)"
        return 1
    fi
    export _TPL_PR_DRAFT

    # Scrub ALL _TPL_STAGE_BLOCKING_<id> exports at load-entry, unconditionally.
    # A stale export — from a prior load_template, a stage absent from this
    # flow, or the process environment on a cold start — would otherwise
    # survive and mis-mark a stage (ADR-013, #952): cleared by prefix.
    local _stale_bl
    for _stale_bl in "${!_TPL_STAGE_BLOCKING_@}" "${!_TPL_STAGE_FAIL_ON_@}" "${!_TPL_CYCLE_STOP_RUN_@}" "${!_TPL_STAGE_REQUIRES_@}" "${!_TPL_REQUIRES_ALL_@}"; do
        # Defensive: only unset well-formed identifier names ([A-Za-z0-9_]+),
        # never a name assembled from unvalidated input.
        [[ "$_stale_bl" =~ ^_TPL_(STAGE_BLOCKING|STAGE_FAIL_ON|CYCLE_STOP_RUN|STAGE_REQUIRES|REQUIRES_ALL)_[A-Za-z0-9_]+$ ]] || continue
        unset "$_stale_bl"
    done

    _TPL_STAGES=()
    _TPL_ALWAYS_RUN=()
    _TPL_CYCLES=()
    _TPL_PARALLEL_GROUPS=()
    _TPL_MAP_GROUPS=()
    # ADR-027 (Wave 17-B #703): shape detector. The new shape uses `flow:` at
    # top level + per-stage top-level sections discriminated by `type:`. The
    # old shape (Wave 15-D era) uses `stages:` + `stage_definitions:`. Detect
    # which we're loading; old shape routes through the legacy parsers
    # unchanged AND fires `template.deprecated_shape` so operators can find
    # stragglers before the shim removal (one release window).
    local _tpl_shape="old"
    if _tpl_is_new_shape "$template_file"; then
        _tpl_shape="new"
    else
        # Emit the deprecation event with run_id cleared so it does not enter
        # any C6-style "last-event-for-this-run" precondition chain (template
        # load is a process-level concern, not a pipeline-run event). The
        # event still appears in events.jsonl for ops-dashboard visibility.
        (
            unset ZBUILD_RUN_ID
            eb_emit_event "template.deprecated_shape" \
                "template_file=$template_file" "shape=pre_adr_027" \
                2>/dev/null || true
        )
    fi

    # ADR-021 v2 parser: scan `stages:` block, emitting interleaved S|/IC|
    # rows. Inline cycle entries (IC|) reference cycle member stages by id;
    # per-stage attrs for those members come from `stage_definitions:` (parsed
    # separately below).
    # ADR-027 (Wave 17-B): new-shape templates are translated by
    # _tpl_translate_new_shape into the same pipe-delimited row format the
    # legacy pipeline downstream code already consumes — single internal
    # representation; the shim is purely upstream.
    local stage_rows defs_rows
    if [[ "$_tpl_shape" == "new" ]]; then
        local _translated; _translated="$(_tpl_translate_new_shape "$template_file")" || return 1
        stage_rows="${_translated%%$'\037'*}"
        defs_rows="${_translated#*$'\037'}"
    else
        stage_rows="$(_tpl_parse_stages_v2 "$template_file")"
        defs_rows="$(_tpl_parse_stage_definitions "$template_file")"
    fi

    # Build map: stage id → "S|<id>|<roles>|<strategy>|<io...>|<router...>"
    # First load defs into the map; then non-cycle stage rows from `stages:`
    # also feed the map (regular stages declare their own attrs inline).
    local -A stage_def_row=()
    local row sid rest
    while IFS= read -r row; do
        [[ -z "$row" ]] && continue
        sid="${row%%|*}"
        rest="${row#*|}"
        stage_def_row["$sid"]="$rest"
    done <<< "$defs_rows"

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

    while IFS= read -r row; do
        [[ -z "$row" ]] && continue
        local tag="${row%%|*}"
        local payload="${row#*|}"
        case "$tag" in
            S)
                # Inline regular stage row from `stages:` — full attr payload.
                # Format: <id>|<roles>|<strategy>|<io_dests>|<io_tail>|<io_redact>|<rt>|<rmt>|<rmi>|<rretries>
                local s_id s_roles s_strat s_iod s_iot s_ior s_rt s_rmt s_rmi s_rre
                IFS='|' read -r s_id s_roles s_strat s_iod s_iot s_ior s_rt s_rmt s_rmi s_rre <<< "$payload"
                [[ -z "$s_id" ]] && continue
                # Also drop into defs map so cycle members can declare attrs
                # inline if templates choose to (forward-compat).
                stage_def_row["$s_id"]="$s_roles|$s_strat|$s_iod|$s_iot|$s_ior|$s_rt|$s_rmt|$s_rmi|$s_rre"
                collected_ids+=("$s_id")
                collected_io_dests+=("$s_iod")
                collected_io_tail+=("$s_iot")
                collected_io_redact+=("$s_ior")
                collected_router_timeout+=("$s_rt")
                collected_router_max_turns+=("$s_rmt")
                collected_router_max_iterations+=("$s_rmi")
                collected_router_retries+=("$s_rre")
                stage_data_rows+=("$s_id|$s_roles|$s_strat|$s_iod|$s_iot|$s_ior|$s_rt|$s_rmt|$s_rmi|$s_rre")
                ;;
            IC)
                # Inline cycle entry. Format:
                # <cid>|<cstages>|<cmax>|<conmax>|<cplateau>|<cdiverg>|<cvelopl>|<cdesc>
                # #831: cdesc is the optional operator-facing description.
                # #2508: a cycle has no scope_policy (ADR-030 §8) — build has no
                # file list to widen.
                local cid cstages cmax conmax cplateau cdiverg cvelopl cdesc
                IFS='|' read -r cid cstages cmax conmax cplateau cdiverg cvelopl cdesc <<< "$payload"
                [[ -z "$cid" ]] && continue
                _TPL_CYCLES+=("$cid")
                local safe="${cid//-/_}"
                printf -v "_TPL_CYCLE_STAGES_${safe}"        '%s' "$cstages"
                printf -v "_TPL_CYCLE_MAX_${safe}"           '%s' "$cmax"
                printf -v "_TPL_CYCLE_ON_MAX_${safe}"        '%s' "${conmax:-continue}"
                printf -v "_TPL_CYCLE_UNOWNED_${safe}"       '%s' ""
                printf -v "_TPL_CYCLE_PLATEAU_W_${safe}"            '%s' "$cplateau"
                printf -v "_TPL_CYCLE_DIVERGENCE_W_${safe}"         '%s' "$cdiverg"
                printf -v "_TPL_CYCLE_VELOCITY_PLATEAU_W_${safe}"   '%s' "$cvelopl"
                printf -v "_TPL_CYCLE_DESCRIPTION_${safe}"          '%s' "${cdesc:-}"
                export "_TPL_CYCLE_STAGES_${safe}" "_TPL_CYCLE_MAX_${safe}" \
                       "_TPL_CYCLE_ON_MAX_${safe}" "_TPL_CYCLE_PLATEAU_W_${safe}" \
                       "_TPL_CYCLE_DIVERGENCE_W_${safe}" "_TPL_CYCLE_VELOCITY_PLATEAU_W_${safe}" \
                       "_TPL_CYCLE_DESCRIPTION_${safe}"
                # Expand cycle members in order into the flat stage list.
                local IFS_save="$IFS"; IFS=','
                # shellcheck disable=SC2206
                local -a members=($cstages)
                IFS="$IFS_save"
                local m m_row m_roles m_strat m_iod m_iot m_ior m_rt m_rmt m_rmi m_rre
                # Dedupe set: stage ids already added to _TPL_STAGES via a
                # prior IC| row in the same template (nested-cycle case).
                # Without this a parent cycle re-adds its descendant cycle's
                # members and breaks the canonical-order validator.
                for m in "${members[@]}"; do
                    # ADR-027 (Wave 17-B): cycle-as-member. If `m` is itself
                    # a known cycle (registered by an earlier IC| row from
                    # the translator topo pre-pass), recursively expand its
                    # member list into the flat _TPL_STAGES[] view rather
                    # than treating `m` as a leaf stage id (cycle ids are
                    # not canonical and would fail validation).
                    local _m_is_cycle=0 _cyc
                    for _cyc in "${_TPL_CYCLES[@]}"; do
                        [[ "$_cyc" == "$m" ]] && _m_is_cycle=1 && break
                    done
                    if [[ $_m_is_cycle -eq 1 ]]; then
                        local _inner_safe="${m//-/_}"
                        local _inner_stages_var="_TPL_CYCLE_STAGES_${_inner_safe}"
                        local _inner_csv="${!_inner_stages_var:-}"
                        local IFS_save2="$IFS"; IFS=','
                        # shellcheck disable=SC2206
                        local -a _inner_members=($_inner_csv)
                        IFS="$IFS_save2"
                        local _im
                        for _im in "${_inner_members[@]}"; do
                            # Dedupe — already added via descendant IC|.
                            local _already=0 _ex
                            for _ex in "${collected_ids[@]}"; do
                                [[ "$_ex" == "$_im" ]] && _already=1 && break
                            done
                            [[ $_already -eq 1 ]] && continue
                            m_row="${stage_def_row[$_im]:-}"
                            if [[ -z "$m_row" ]]; then
                                error "load_template: nested cycle '$m' references stage '$_im' but no top-level section exists"
                                return 1
                            fi
                            IFS='|' read -r m_roles m_strat m_iod m_iot m_ior m_rt m_rmt m_rmi m_rre <<< "$m_row"
                            collected_ids+=("$_im")
                            collected_io_dests+=("$m_iod")
                            collected_io_tail+=("$m_iot")
                            collected_io_redact+=("$m_ior")
                            collected_router_timeout+=("$m_rt")
                            collected_router_max_turns+=("$m_rmt")
                            collected_router_max_iterations+=("$m_rmi")
                            collected_router_retries+=("$m_rre")
                            stage_data_rows+=("$_im|$m_roles|$m_strat|$m_iod|$m_iot|$m_ior|$m_rt|$m_rmt|$m_rmi|$m_rre")
                        done
                        continue
                    fi
                    # ADR-039 (#1132): parallel-group cycle member. If `m` is a
                    # known parallel group (registered by the IP| row the
                    # translator emits BEFORE this IC| row), its leaf members are
                    # already in the flat list (the IP| handler expanded them).
                    # Skip re-adding `m` itself — the group id is not a leaf and
                    # would fail the stage_def lookup below. Any not-yet-collected
                    # member is expanded dedupe-safely (mirrors the cycle branch).
                    local _m_is_parallel=0 _pg
                    for _pg in "${_TPL_PARALLEL_GROUPS[@]}"; do
                        [[ "$_pg" == "$m" ]] && _m_is_parallel=1 && break
                    done
                    if [[ $_m_is_parallel -eq 1 ]]; then
                        local _pg_safe="${m//-/_}"
                        local _pg_flow_var="_TPL_PARALLEL_FLOW_${_pg_safe}"
                        local _pg_csv="${!_pg_flow_var:-}"
                        local IFS_save3="$IFS"; IFS=','
                        # shellcheck disable=SC2206
                        local -a _pg_members=($_pg_csv)
                        IFS="$IFS_save3"
                        local _pm
                        for _pm in "${_pg_members[@]}"; do
                            [[ -z "$_pm" ]] && continue
                            local _palready=0 _pex
                            for _pex in "${collected_ids[@]}"; do
                                [[ "$_pex" == "$_pm" ]] && _palready=1 && break
                            done
                            [[ $_palready -eq 1 ]] && continue
                            m_row="${stage_def_row[$_pm]:-}"
                            if [[ -z "$m_row" ]]; then
                                error "load_template: parallel group '$m' references stage '$_pm' but no top-level section exists"
                                return 1
                            fi
                            IFS='|' read -r m_roles m_strat m_iod m_iot m_ior m_rt m_rmt m_rmi m_rre <<< "$m_row"
                            collected_ids+=("$_pm")
                            collected_io_dests+=("$m_iod")
                            collected_io_tail+=("$m_iot")
                            collected_io_redact+=("$m_ior")
                            collected_router_timeout+=("$m_rt")
                            collected_router_max_turns+=("$m_rmt")
                            collected_router_max_iterations+=("$m_rmi")
                            collected_router_retries+=("$m_rre")
                            stage_data_rows+=("$_pm|$m_roles|$m_strat|$m_iod|$m_iot|$m_ior|$m_rt|$m_rmt|$m_rmi|$m_rre")
                            local _pm_safe="${_pm//-/_}"
                            printf -v "_TPL_PARALLEL_MEMBER_OF_${_pm_safe}" '%s' "$m"
                            export "_TPL_PARALLEL_MEMBER_OF_${_pm_safe}"
                        done
                        continue
                    fi
                    # Dedupe leaf member too (in case a descendant cycle
                    # already added this id).
                    local _already=0 _ex
                    for _ex in "${collected_ids[@]}"; do
                        [[ "$_ex" == "$m" ]] && _already=1 && break
                    done
                    if [[ $_already -eq 1 ]]; then
                        continue
                    fi
                    m_row="${stage_def_row[$m]:-}"
                    if [[ -z "$m_row" ]]; then
                        error "load_template: cycle '$cid' references stage '$m' but no 'stage_definitions.$m' entry exists"
                        return 1
                    fi
                    IFS='|' read -r m_roles m_strat m_iod m_iot m_ior m_rt m_rmt m_rmi m_rre <<< "$m_row"
                    collected_ids+=("$m")
                    collected_io_dests+=("$m_iod")
                    collected_io_tail+=("$m_iot")
                    collected_io_redact+=("$m_ior")
                    collected_router_timeout+=("$m_rt")
                    collected_router_max_turns+=("$m_rmt")
                    collected_router_max_iterations+=("$m_rmi")
                    collected_router_retries+=("$m_rre")
                    stage_data_rows+=("$m|$m_roles|$m_strat|$m_iod|$m_iot|$m_ior|$m_rt|$m_rmt|$m_rmi|$m_rre")
                done
                ;;
            IP)
                # ADR-039 (#1130): inline parallel group entry. Format:
                # <gid>|<members_csv>|<max_parallel>|<on_member_error>|<aggregate>
                # Mirrors IC| (cycle). Members are leaf stages expanded into the
                # flat _TPL_STAGES[] with per-stage attr vars (from the defs map),
                # exactly like cycle members. Phase 1 (ADR-040 §3): the 5th field is
                # the `aggregate:` declaration — exported as _TPL_PARALLEL_AGGREGATE_<id>
                # so the preflight contract validator can bind the group to its typed
                # aggregator (empty when the group declares no aggregate).
                local pid pmembers pmax ponerr pagg
                IFS='|' read -r pid pmembers pmax ponerr pagg <<< "$payload"
                [[ -z "$pid" ]] && continue
                _TPL_PARALLEL_GROUPS+=("$pid")
                local psafe="${pid//-/_}"
                printf -v "_TPL_PARALLEL_FLOW_${psafe}"   '%s' "$pmembers"
                printf -v "_TPL_PARALLEL_MAX_${psafe}"    '%s' "$pmax"
                printf -v "_TPL_PARALLEL_ON_ERR_${psafe}" '%s' "${ponerr:-continue}"
                printf -v "_TPL_PARALLEL_AGGREGATE_${psafe}" '%s' "$pagg"
                export "_TPL_PARALLEL_FLOW_${psafe}" "_TPL_PARALLEL_MAX_${psafe}" \
                       "_TPL_PARALLEL_ON_ERR_${psafe}" "_TPL_PARALLEL_AGGREGATE_${psafe}"
                # Expand parallel members in declaration order into the flat
                # stage list (per-stage attrs come from stage_def_row, like
                # cycle members).
                local p_IFS_save="$IFS"; IFS=','
                # shellcheck disable=SC2206
                local -a pmembers_arr=($pmembers)
                IFS="$p_IFS_save"
                local pm pm_row pm_roles pm_strat pm_iod pm_iot pm_ior pm_rt pm_rmt pm_rmi pm_rre
                for pm in "${pmembers_arr[@]}"; do
                    [[ -z "$pm" ]] && continue
                    # Dedupe — a member already added (defensive; validator
                    # rejects cross-group overlap separately).
                    local _p_already=0 _p_ex
                    for _p_ex in "${collected_ids[@]}"; do
                        [[ "$_p_ex" == "$pm" ]] && _p_already=1 && break
                    done
                    [[ $_p_already -eq 1 ]] && continue
                    pm_row="${stage_def_row[$pm]:-}"
                    if [[ -z "$pm_row" ]]; then
                        error "load_template: parallel group '$pid' references stage '$pm' but no top-level section / 'stage_definitions.$pm' entry exists"
                        return 1
                    fi
                    IFS='|' read -r pm_roles pm_strat pm_iod pm_iot pm_ior pm_rt pm_rmt pm_rmi pm_rre <<< "$pm_row"
                    collected_ids+=("$pm")
                    collected_io_dests+=("$pm_iod")
                    collected_io_tail+=("$pm_iot")
                    collected_io_redact+=("$pm_ior")
                    collected_router_timeout+=("$pm_rt")
                    collected_router_max_turns+=("$pm_rmt")
                    collected_router_max_iterations+=("$pm_rmi")
                    collected_router_retries+=("$pm_rre")
                    stage_data_rows+=("$pm|$pm_roles|$pm_strat|$pm_iod|$pm_iot|$pm_ior|$pm_rt|$pm_rmt|$pm_rmi|$pm_rre")
                    local pm_safe="${pm//-/_}"
                    printf -v "_TPL_PARALLEL_MEMBER_OF_${pm_safe}" '%s' "$pid"
                    export "_TPL_PARALLEL_MEMBER_OF_${pm_safe}"
                done
                ;;
            IM)
                # issue #1295 (ADR-047 §2): inline map group entry.
                # Row: <gid>|<over>|<elements_csv>|<max>|<onerr>|<agg>|<as>|<roles>|<strategy>|<io_dests>|<io_tail>|<io_redact>|<rt>|<rmt>|<rmi>|<rre>
                # sec_payload contributes roles|strategy|io_dests|io_tail|io_redact|rt|rmt|rmi|rre
                # (strategy is unused for map groups but must be consumed to keep field offsets correct).
                # <as> names an env var to populate with each element (generic
                # dimension→env mapping; empty when omitted).
                # Unlike parallel groups, map groups add the GROUP ID itself (not
                # individual elements) to _TPL_STAGES so _tpl_build_dispatch_units
                # can detect it and emit a "map:<gid>" dispatch unit.
                local im_gid im_over im_elements im_max im_onerr im_agg im_as im_roles im_strat im_iod im_iot im_ior im_rt im_rmt im_rmi im_rre
                IFS='|' read -r im_gid im_over im_elements im_max im_onerr im_agg im_as im_roles im_strat im_iod im_iot im_ior im_rt im_rmt im_rmi im_rre <<< "$payload"
                [[ -z "$im_gid" ]] && continue
                _TPL_MAP_GROUPS+=("$im_gid")
                local im_safe="${im_gid//-/_}"
                printf -v "_TPL_MAP_OVER_${im_safe}"      '%s' "$im_over"
                printf -v "_TPL_MAP_ELEMENTS_${im_safe}"  '%s' "$im_elements"
                printf -v "_TPL_MAP_MAX_${im_safe}"        '%s' "$im_max"
                printf -v "_TPL_MAP_ON_ERR_${im_safe}"    '%s' "${im_onerr:-continue}"
                printf -v "_TPL_MAP_AGGREGATE_${im_safe}" '%s' "$im_agg"
                printf -v "_TPL_MAP_AS_${im_safe}"        '%s' "$im_as"
                printf -v "_TPL_MAP_ROLES_${im_safe}"     '%s' "$im_roles"
                printf -v "_TPL_STAGE_TYPE_${im_safe}"    '%s' "map"
                export "_TPL_MAP_OVER_${im_safe}" "_TPL_MAP_ELEMENTS_${im_safe}" \
                       "_TPL_MAP_MAX_${im_safe}" "_TPL_MAP_ON_ERR_${im_safe}" \
                       "_TPL_MAP_AGGREGATE_${im_safe}" "_TPL_MAP_AS_${im_safe}" \
                       "_TPL_MAP_ROLES_${im_safe}" \
                       "_TPL_STAGE_TYPE_${im_safe}"
                # The map group registers per-group io/router vars so the runner
                # can resolve them via _TPL_STAGE_IO_DESTS_<safe> (same path as
                # leaf stages); roles var drives plugin resolution at dispatch.
                printf -v "_TPL_STAGE_ROLES_${im_safe}"      '%s' "$im_roles"
                printf -v "_TPL_STAGE_IO_DESTS_${im_safe}"   '%s' "$im_iod"
                printf -v "_TPL_STAGE_IO_TAIL_${im_safe}"    '%s' "$im_iot"
                printf -v "_TPL_STAGE_ROUTER_TIMEOUT_${im_safe}"   '%s' "$im_rt"
                printf -v "_TPL_STAGE_ROUTER_MAX_TURNS_${im_safe}" '%s' "$im_rmt"
                export "_TPL_STAGE_ROLES_${im_safe}" "_TPL_STAGE_IO_DESTS_${im_safe}" \
                       "_TPL_STAGE_IO_TAIL_${im_safe}" \
                       "_TPL_STAGE_ROUTER_TIMEOUT_${im_safe}" "_TPL_STAGE_ROUTER_MAX_TURNS_${im_safe}"
                # Add the group id to _TPL_STAGES. stage_data_rows drives the
                # _TPL_STAGES[] population loop; collected_* parallel arrays feed
                # the validators — all must stay in lockstep.
                stage_data_rows+=("$im_gid|$im_roles|$im_strat|$im_iod|$im_iot|$im_ior|$im_rt|$im_rmt|$im_rmi|$im_rre")
                collected_ids+=("$im_gid")
                collected_io_dests+=("$im_iod")
                collected_io_tail+=("$im_iot")
                collected_io_redact+=("$im_ior")
                collected_router_timeout+=("$im_rt")
                collected_router_max_turns+=("$im_rmt")
                collected_router_max_iterations+=("$im_rmi")
                collected_router_retries+=("$im_rre")
                ;;
            XW)
                # Audit C1 (ADR-077): a loop ends when nothing open waits on a
                # stage in it. Refused, not ignored: a template relying on its
                # own exit condition would otherwise run without it silently.
                error "load_template: loop '${payload%%|*}' declares ${payload#*|}, which was removed (audit C1, ADR-077): a loop ends when nothing open waits on a stage in it — delete it"
                return 1
                ;;
            RB)
                # #2271 (ADR-068): the backward jump is gone. Refused, not ignored:
                # a template relying on it would otherwise run without it silently.
                error "load_template: cycle '${payload%%|*}' declares route_back, which was removed (#2271): nested loops replace it — put the loops inside one outer loop"
                return 1
                ;;
            UO)
                # ADR-068 §8 (amended 2026-10-11): the engine keeps no record of
                # answers, so there is nothing to count. Refused, not ignored.
                error "load_template: cycle '${payload%%|*}' declares unowned, which was removed (ADR-068 §8): a loop goes round until it passes or its rounds run out — delete the line"
                return 1
                ;;
            SR)
                # ADR-068 §3: the loop members whose failure ends the run.
                local sr_id sr_val
                IFS='|' read -r sr_id sr_val <<< "$payload"
                [[ "$sr_val" =~ ^[A-Za-z0-9_\ -]+$ ]] || continue
                printf -v "_TPL_CYCLE_STOP_RUN_${sr_id//-/_}" '%s' "$sr_val"
                export "_TPL_CYCLE_STOP_RUN_${sr_id//-/_}"
                ;;
            FO)
                # #2368: a stage's fail rule, space-separated severities.
                local fo_id fo_val
                IFS='|' read -r fo_id fo_val <<< "$payload"
                [[ "$fo_val" =~ ^[a-z\ ]+$ ]] || continue
                printf -v "_TPL_STAGE_FAIL_ON_${fo_id//-/_}" '%s' "$fo_val"
                export "_TPL_STAGE_FAIL_ON_${fo_id//-/_}"
                ;;
            RQ)
                # #2611 (ADR-068 §3): the earlier stages this one requires passed.
                local rq_id rq_val
                IFS='|' read -r rq_id rq_val <<< "$payload"
                if [[ ! "$rq_val" =~ ^[A-Za-z0-9_\ -]+$ ]]; then
                    error "stage '$rq_id': requires: must be a flow list of stage names, e.g. requires: [intake, delivery_loop], or requires: all (got: $rq_val)"
                    return 1
                fi
                printf -v "_TPL_STAGE_REQUIRES_${rq_id//-/_}" '%s' "$rq_val"
                export "_TPL_STAGE_REQUIRES_${rq_id//-/_}"
                ;;
            BL)
                # ADR-013 blocking attribute (CQ-3 / issue #863).
                # Format: <stage_id>|true
                local bl_id bl_val
                IFS='|' read -r bl_id bl_val <<< "$payload"
                # #1798: `false` is recorded too — it is how a template marks a
                # leaf advisory, so its failing verdict does not end the run.
                [[ "$bl_val" == "true" || "$bl_val" == "false" ]] || continue
                local bl_safe="${bl_id//-/_}"
                printf -v "_TPL_STAGE_BLOCKING_${bl_safe}" '%s' "$bl_val"
                export "_TPL_STAGE_BLOCKING_${bl_safe}"
                ;;
        esac
    done <<< "$stage_rows"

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

    # Populate per-stage state (flat _TPL_STAGES[] + per-id env vars).
    local stage_id roles strategy io_dests io_tail io_redact router_timeout router_max_turns
    for row in "${stage_data_rows[@]}"; do
        IFS='|' read -r stage_id roles strategy io_dests io_tail io_redact router_timeout router_max_turns _ _ <<< "$row"
        [[ -z "$stage_id" ]] && continue
        _TPL_STAGES+=("$stage_id")
        local safe_id="${stage_id//-/_}"
        printf -v "_TPL_STAGE_ROLES_${safe_id}" '%s' "$roles"
        printf -v "_TPL_STAGE_STRATEGY_${safe_id}" '%s' "$strategy"
        printf -v "_TPL_STAGE_IO_DESTS_${safe_id}" '%s' "$io_dests"
        printf -v "_TPL_STAGE_IO_TAIL_${safe_id}" '%s' "$io_tail"
        printf -v "_TPL_STAGE_IO_REDACT_${safe_id}" '%s' "$io_redact"
        printf -v "_TPL_STAGE_ROUTER_TIMEOUT_${safe_id}" '%s' "$router_timeout"
        printf -v "_TPL_STAGE_ROUTER_MAX_TURNS_${safe_id}" '%s' "$router_max_turns"
        export "_TPL_STAGE_ROLES_${safe_id}" \
               "_TPL_STAGE_STRATEGY_${safe_id}" \
               "_TPL_STAGE_IO_DESTS_${safe_id}" \
               "_TPL_STAGE_IO_TAIL_${safe_id}" \
               "_TPL_STAGE_IO_REDACT_${safe_id}" \
               "_TPL_STAGE_ROUTER_TIMEOUT_${safe_id}" \
               "_TPL_STAGE_ROUTER_MAX_TURNS_${safe_id}"
    done

    # ── #1831: always-run stages ──────────────────────────────────────────────
    # Parsed from the FILE, not from either shape's row stream, because
    # `always_run:` is a top-level key in BOTH shapes and its members are
    # top-level sections in both. Routing it through the new-shape translator —
    # which is what the first cut of this did — silently dropped it for every
    # old-shape template, and the parity fixture (old shape, `extends: simple`)
    # lost its teardown entirely. The golden caught it; nothing else would have.
    #
    # These stages are NOT in _TPL_STAGES[] and must never be: they have no
    # place in the flow's data dependencies and must not affect convergence,
    # verdicts, or the run's exit status.
    #
    # Fail CLOSED on a member with no section. An always-run stage that silently
    # does not exist is the failure this attribute was built to remove (#1878 —
    # "the snapshot was never called"), so a typo must refuse the template
    # rather than degrade to running nothing.
    local _ar_line _ar_id _ar_roles _ar_to _ar_safe _ar_iod _ar_iot
    while IFS='|' read -r _ar_id _ar_roles _ar_to _ar_iod _ar_iot; do
        [[ -z "$_ar_id" ]] && continue
        if [[ "$_ar_roles" == "__MISSING__" ]]; then
            error "load_template: always_run names '$_ar_id' but no top-level section defines it"
            return 1
        fi
        if [[ -z "$_ar_roles" ]]; then
            error "load_template: always_run stage '$_ar_id' declares no roles: — the runner resolves it by role"
            return 1
        fi
        _TPL_ALWAYS_RUN+=("$_ar_id")
        _ar_safe="${_ar_id//-/_}"
        printf -v "_TPL_STAGE_ROLES_${_ar_safe}"          '%s' "$_ar_roles"
        printf -v "_TPL_STAGE_ROUTER_TIMEOUT_${_ar_safe}" '%s' "$_ar_to"
        # ADR-015: an always-run stage's io: block is read like a flow stage's;
        # it was dropped, so release and persist recorded nothing.
        printf -v "_TPL_STAGE_IO_DESTS_${_ar_safe}"       '%s' "$_ar_iod"
        printf -v "_TPL_STAGE_IO_TAIL_${_ar_safe}"        '%s' "$_ar_iot"
        export "_TPL_STAGE_ROLES_${_ar_safe}" "_TPL_STAGE_ROUTER_TIMEOUT_${_ar_safe}" \
               "_TPL_STAGE_IO_DESTS_${_ar_safe}" "_TPL_STAGE_IO_TAIL_${_ar_safe}"
    done < <(_tpl_parse_always_run "$template_file")

    _tpl_validate_cycles || return 1
    _tpl_validate_parallel || return 1
    _tpl_build_dispatch_units || return 1

    # ADR-027 (Wave 17-B #703): stage-type discriminator. Every stage in
    # _TPL_STAGES[] is `leaf` by default; cycle ids get `cycle`. The
    # orchestrator reads `_TPL_STAGE_TYPE_<id>` at dispatch time to decide
    # whether to recurse (cycle-as-member) or invoke the leaf path.
    local _st_id _st_safe
    for _st_id in "${_TPL_STAGES[@]}"; do
        _st_safe="${_st_id//-/_}"
        # Default: leaf. Cycle ids are overwritten below.
        printf -v "_TPL_STAGE_TYPE_${_st_safe}" '%s' "leaf"
        export "_TPL_STAGE_TYPE_${_st_safe}"
    done
    for _st_id in "${_TPL_CYCLES[@]}"; do
        _st_safe="${_st_id//-/_}"
        printf -v "_TPL_STAGE_TYPE_${_st_safe}" '%s' "cycle"
        export "_TPL_STAGE_TYPE_${_st_safe}"
        # ADR-027 lexicon parity: _TPL_CYCLE_FLOW_<id> aliases the existing
        # _TPL_CYCLE_STAGES_<id> so callers using ADR-027 names work.
        local _cf_src="_TPL_CYCLE_STAGES_${_st_safe}"
        printf -v "_TPL_CYCLE_FLOW_${_st_safe}" '%s' "${!_cf_src:-}"
        export "_TPL_CYCLE_FLOW_${_st_safe}"
    done
    # ADR-039 (#1130): parallel group ids get _TPL_STAGE_TYPE_<gid>=parallel
    # (sibling of the cycle discriminator). Members remain leaf (set above).
    for _st_id in "${_TPL_PARALLEL_GROUPS[@]}"; do
        _st_safe="${_st_id//-/_}"
        printf -v "_TPL_STAGE_TYPE_${_st_safe}" '%s' "parallel"
        export "_TPL_STAGE_TYPE_${_st_safe}"
    done
    # issue #1295 (ADR-047 §2): map group ids get _TPL_STAGE_TYPE_<gid>=map.
    # The group id itself is in _TPL_STAGES (set above to leaf); overwrite here.
    for _st_id in "${_TPL_MAP_GROUPS[@]}"; do
        _st_safe="${_st_id//-/_}"
        printf -v "_TPL_STAGE_TYPE_${_st_safe}" '%s' "map"
        export "_TPL_STAGE_TYPE_${_st_safe}"
    done

    # ADR-027 contract validator (Wave 17-B #703): reference-graph acyclicity.
    # If any cycle's flow transitively includes itself, refuse to load.
    _tpl_validate_flow_acyclic || return 1
}

# Groups of this file's functions live in the files below, moved whole (no behaviour
# change, 2026-12-13) so each file stays under 500 lines (ADR-076).
# shellcheck source=./template-parse.sh
source "$_ZBUILD_TEMPLATE_DIR/template-parse.sh"
# shellcheck source=./template-validate.sh
source "$_ZBUILD_TEMPLATE_DIR/template-validate.sh"
# shellcheck source=./template-dispatch-units.sh
source "$_ZBUILD_TEMPLATE_DIR/template-dispatch-units.sh"
# shellcheck source=./template-flow.sh
source "$_ZBUILD_TEMPLATE_DIR/template-flow.sh"
# shellcheck source=./template-accessors.sh
source "$_ZBUILD_TEMPLATE_DIR/template-accessors.sh"

# _tpl_translate_new_shape — read an ADR-027 template and emit the same
# pipe-delimited row stream that _tpl_parse_stages_v2 + _tpl_parse_stage_definitions
# emit for the old shape. Output is two streams separated by an ASCII Unit
# Separator (\037): <stage_rows>\037<defs_rows>.
#
# Strategy: a single AWK pass walks the file in two phases:
#   1. Read top-level `flow:` block → ordered list of stage IDs.
#   2. Read every top-level stage section (key at column 0, not in the
#      reserved set {id, name, extends, defaults, flow, _comment}). For each
#      section emit either:
#        - a defs-style row (always — gives downstream the attr payload), AND
#        - a stage row in flow-order:
#            * leaf  → S| row in the position determined by the top-level
#                      flow index
#            * cycle → IC| row at that position
# Keeping the existing pipe schema means downstream consumers (validators,
# orchestrator, runner) need zero changes.
_tpl_translate_new_shape() {
    local file="$1"
    awk -v US=$'\037' '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    function strip_inline_list(line,    s) {
        s = line; sub(/^[^[]*\[/, "", s); sub(/\].*$/, "", s)
        gsub(/[[:space:]]/, "", s); return s
    }
    function is_reserved(k) {
        # Template-level metadata keys (not stage sections). merge_policy is an
        # ADR-037 §4 per-template knob; reserving it stops the new-shape
        # translator from emitting it as a phantom stage definition (#968 review).
        return (k == "id" || k == "name" || k == "extends" || k == "defaults" \
                || k == "flow" || k == "_comment" || k == "merge_policy" \
                || k == "always_run" || k == "branch")
    }
    BEGIN {
        in_flow = 0
        flow_n = 0
        cur_key = ""
        cur_indent_unit = 2
        # per-section accumulators
        sec_type = "leaf"
        sec_roles = ""; sec_strategy = ""; sec_io_dests = ""; sec_io_tail = ""
        sec_io_redact = ""; sec_rt = ""; sec_rmt = ""; sec_rmi = ""; sec_rre = ""; sec_blocking = ""; sec_fail_on = ""; sec_requires = ""
        # cycle accumulators
        cyc_flow = ""; cyc_max = ""; cyc_on_max = "continue"
        cyc_gone = ""
        # #2271: a backward-jump key is refused at load (cyc_rb_declared).
        cyc_rb_declared = 0
        cyc_plateau = ""; cyc_diverg = ""; cyc_velopl = ""
        cyc_desc = ""
        cyc_unowned = ""; cyc_stop = ""
        # ADR-039 (#1130): parallel-group accumulators.
        par_flow = ""; par_max = ""; par_onerr = "continue"; par_agg = ""; in_pflow = 0
        # issue #1295 (ADR-047 §2): map-group accumulators.
        map_over = ""; map_elements = ""; map_max = ""; map_onerr = "continue"; map_agg = ""; map_as = ""; in_map_elems = 0
        nfb = 0
        in_roles = 0; in_io_block = 0; in_io_dests = 0; in_router_block = 0
        in_cflow = 0; in_gone = 0
        in_plateau = 0; in_diverg = 0; in_velopl = 0
    }
    function reset_section(    i) {
        sec_type = "leaf"
        sec_roles = ""; sec_strategy = ""; sec_io_dests = ""; sec_io_tail = ""
        sec_io_redact = ""; sec_rt = ""; sec_rmt = ""; sec_rmi = ""; sec_rre = ""; sec_blocking = ""; sec_fail_on = ""; sec_requires = ""
        cyc_flow = ""; cyc_max = ""; cyc_on_max = "continue"
        cyc_gone = ""
        # #2271: a backward-jump key is refused at load (cyc_rb_declared).
        cyc_rb_declared = 0
        cyc_plateau = ""; cyc_diverg = ""; cyc_velopl = ""
        cyc_desc = ""
        cyc_unowned = ""; cyc_stop = ""
        # ADR-039 (#1130): parallel-group accumulators.
        par_flow = ""; par_max = ""; par_onerr = "continue"; par_agg = ""; in_pflow = 0
        # issue #1295 (ADR-047 §2): map-group accumulators.
        map_over = ""; map_elements = ""; map_max = ""; map_onerr = "continue"; map_agg = ""; map_as = ""; in_map_elems = 0
        nfb = 0
        in_roles = 0; in_io_block = 0; in_io_dests = 0; in_router_block = 0
        in_cflow = 0; in_gone = 0
        in_plateau = 0; in_diverg = 0; in_velopl = 0
    }
    function flush_section(   k) {
        if (cur_key == "" || is_reserved(cur_key)) return
        # Always emit a defs-style row carrying the attr payload — downstream
        # code already merges this into stage_def_row[].
        defs_out = defs_out cur_key "|" sec_roles "|" sec_strategy "|" \
                   sec_io_dests "|" sec_io_tail "|" sec_io_redact "|" \
                   sec_rt "|" sec_rmt "|" sec_rmi "|" sec_rre "\n"
        # Stash per-key so we can also emit per-stage rows in flow order.
        sec_kind[cur_key] = sec_type
        sec_payload[cur_key] = sec_roles "|" sec_strategy "|" sec_io_dests "|" \
                               sec_io_tail "|" sec_io_redact "|" sec_rt "|" sec_rmt "|" sec_rmi "|" sec_rre
        # ADR-013 (CQ-3 / issue #863): stash blocking attribute for BL| row emission.
        sec_blocking_val[cur_key] = sec_blocking
        # #2368: the fail rule of a stage — the severities that make it fail.
        sec_fail_on_val[cur_key] = sec_fail_on
        sec_requires_val[cur_key] = sec_requires
        if (sec_type == "cycle") {
            cyc_data[cur_key] = cyc_flow "|" cyc_max "|" cyc_on_max "|" \
                                cyc_plateau "|" cyc_diverg "|" cyc_velopl "|" cyc_desc
            if (cyc_gone != "") cyc_gone_v[cur_key] = cyc_gone
            if (cyc_unowned != "") cyc_unowned_v[cur_key] = cyc_unowned
            if (cyc_stop != "") cyc_stop_v[cur_key] = cyc_stop
            if (cyc_rb_declared) cyc_rb_seen[cur_key] = 1
        }
        # ADR-039 (#1130): stash parallel-group data for IP| emission.
        # Phase 1 (ADR-040 §3): par_agg carries the `aggregate:` declaration so the
        # loader can export _TPL_PARALLEL_AGGREGATE_<id> (preflight reads it to bind
        # the group to its typed aggregator). Always 4 fields; empty when omitted.
        if (sec_type == "parallel") {
            par_data[cur_key] = par_flow "|" par_max "|" par_onerr "|" par_agg
        }
        # issue #1295 (ADR-047 §2): stash map-group data for IM| emission.
        # map_data carries: over|elements_csv|max|onerr|agg|as — the loader wires
        # these into _TPL_MAP_* vars and the runner dispatches via _strategy_run_map.
        # (The full IM| row prepends <gid> and appends the shared sec_payload —
        # roles|io_dests|io_tail|router…; see the IM| print site for the schema.)
        if (sec_type == "map") {
            map_data[cur_key] = map_over "|" map_elements "|" map_max "|" map_onerr "|" map_agg "|" map_as
        }
    }

    # ── Top-level flow: list ──────────────────────────────────────────────────
    # Block form: `flow:` then `- a` / `- b` items.
    /^flow:[[:space:]]*$/ {
        flush_section(); reset_section(); cur_key = ""
        in_flow = 1; next
    }
    # Copilot P2: inline-list form: `flow: [a, b, c]` on a single line.
    /^flow:[[:space:]]*\[/ {
        flush_section(); reset_section(); cur_key = ""
        line = $0
        sub(/^[^[]*\[/, "", line); sub(/\].*$/, "", line)
        gsub(/[[:space:]]/, "", line)
        n = split(line, items, /,/)
        for (i = 1; i <= n; i++) {
            if (items[i] != "") { flow_n++; flow[flow_n] = items[i] }
        }
        in_flow = 0
        next
    }
    in_flow && /^[[:space:]]+-[[:space:]]/ {
        item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
        if (item != "") { flow_n++; flow[flow_n] = item }
        next
    }

    # Top-level non-indented line — end any current scope.
    /^[a-zA-Z_]/ {
        in_flow = 0
        flush_section(); reset_section()
        line = $0
        cur_key = line; sub(/:.*$/, "", cur_key); cur_key = trim(cur_key)
        next
    }

    # ── Within a stage section ────────────────────────────────────────────────
    cur_key != "" && !is_reserved(cur_key) {
        # type:
        if ($0 ~ /^[[:space:]]+type:[[:space:]]*cycle[[:space:]]*$/) {
            sec_type = "cycle"; next
        }
        # ADR-039 (#1130): parallel group discriminator (sibling of cycle).
        if ($0 ~ /^[[:space:]]+type:[[:space:]]*parallel[[:space:]]*$/) {
            sec_type = "parallel"; next
        }
        # issue #1295 (ADR-047 §2): map group discriminator.
        if ($0 ~ /^[[:space:]]+type:[[:space:]]*map[[:space:]]*$/) {
            sec_type = "map"; next
        }
        # roles:
        if ($0 ~ /^[[:space:]]+roles:/) {
            in_roles = 0
            line = $0
            if (line ~ /\[/) {
                sub(/^[^[]*\[/, "", line); sub(/\].*$/, "", line)
                gsub(/[[:space:]]/, "", line); sec_roles = line
            } else { in_roles = 1 }
            next
        }
        if (in_roles && $0 ~ /^[[:space:]]+-[[:space:]]/) {
            item = $0; gsub(/^[[:space:]]+-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
            if (item != "") sec_roles = (sec_roles == "" ? item : sec_roles "," item)
            next
        }
        if (in_roles) { in_roles = 0 }
        # strategy:
        if ($0 ~ /^[[:space:]]+strategy:/) {
            v = $0; sub(/^[[:space:]]+strategy:[[:space:]]*/, "", v); sec_strategy = trim(v); next
        }
        # io block
        if ($0 ~ /^[[:space:]]+io:[[:space:]]*$/) {
            in_io_block = 1; in_router_block = 0; next
        }
        if ($0 ~ /^[[:space:]]+router:[[:space:]]*$/) {
            in_io_block = 0; in_router_block = 1; next
        }
        if (in_io_block && $0 ~ /^[[:space:]]+destinations:/) {
            line = $0
            if (line ~ /\[/) {
                sub(/^[^[]*\[/, "", line); sub(/\].*$/, "", line)
                gsub(/[[:space:]]/, "", line); sec_io_dests = line; in_io_dests = 0
            } else { in_io_dests = 1 }
            next
        }
        if (in_io_dests && $0 ~ /^[[:space:]]+-[[:space:]]/) {
            item = $0; gsub(/^[[:space:]]+-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
            if (item != "") sec_io_dests = (sec_io_dests == "" ? item : sec_io_dests "," item)
            next
        }
        if (in_io_block && $0 ~ /^[[:space:]]+tail_lines:/) {
            v = $0; sub(/^[[:space:]]+tail_lines:[[:space:]]*/, "", v); sec_io_tail = trim(v); next
        }
        if (in_io_block && $0 ~ /^[[:space:]]+redact:/) {
            v = $0; sub(/^[[:space:]]+redact:[[:space:]]*/, "", v); sec_io_redact = trim(v); next
        }
        if (in_router_block && $0 ~ /^[[:space:]]+timeout_s:/) {
            v = $0; sub(/^[[:space:]]+timeout_s:[[:space:]]*/, "", v); sec_rt = trim(v); next
        }
        if (in_router_block && $0 ~ /^[[:space:]]+max_turns:/) {
            v = $0; sub(/^[[:space:]]+max_turns:[[:space:]]*/, "", v); sec_rmt = trim(v); next
        }
        if (in_router_block && $0 ~ /^[[:space:]]+max_iterations:/) {
            # router.max_iterations vs cycle.max_iterations distinguished by context.
            if (sec_type == "cycle") {
                v = $0; sub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); cyc_max = trim(v)
            } else {
                v = $0; sub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); sec_rmi = trim(v)
            }
            next
        }
        if (in_router_block && $0 ~ /^[[:space:]]+retries:/) {
            v = $0; sub(/^[[:space:]]+retries:[[:space:]]*/, "", v); sec_rre = trim(v); next
        }
        # blocking: (ADR-013 / CQ-3 #863) — leaf stage attribute; ignored for cycles.
        if ($0 ~ /^[[:space:]]+blocking:/) {
            v = $0; sub(/^[[:space:]]+blocking:[[:space:]]*/, "", v); sec_blocking = trim(v); next
        }
        # requires: (#2611, ADR-068 §3) — earlier stages that must have passed, a flow list.
        if ($0 ~ /^[[:space:]]+requires:/) {
            v = $0; sub(/^[[:space:]]+requires:[[:space:]]*/, "", v)
            gsub(/[\[\],]/, " ", v); gsub(/[[:space:]]+/, " ", v); sec_requires = trim(v)
            # A block list (the names on the lines below) is not read: say so.
            if (sec_requires == "") sec_requires = "<not a flow list>"
            next
        }
        # fail_on: (#2368) — the severities that make the stage fail, a flow list.
        if ($0 ~ /^[[:space:]]+fail_on:/) {
            v = $0; sub(/^[[:space:]]+fail_on:[[:space:]]*/, "", v)
            gsub(/[\[\],]/, " ", v); gsub(/[[:space:]]+/, " ", v); sec_fail_on = trim(v); next
        }

        # ── cycle-only ─────────────────────────────────────────────────────────
        if (sec_type == "cycle") {
            if ($0 ~ /^[[:space:]]+flow:/) {
                in_cflow = 0
                if ($0 ~ /\[/) {
                    cyc_flow = strip_inline_list($0); in_cflow = 0
                } else { in_cflow = 1 }
                in_gone = 0; in_plateau = 0; in_diverg = 0; in_velopl = 0
                next
            }
            if (in_cflow && $0 ~ /^[[:space:]]+-[[:space:]]/) {
                item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
                if (item != "") cyc_flow = (cyc_flow == "" ? item : cyc_flow "," item)
                next
            }
            if (in_cflow && $0 ~ /^[[:space:]]+[a-z_]+:/) { in_cflow = 0 }
            if ($0 ~ /^[[:space:]]+max_iterations:/) {
                v = $0; sub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); cyc_max = trim(v); next
            }
            if ($0 ~ /^[[:space:]]+on_max:/) {
                v = $0; sub(/^[[:space:]]+on_max:[[:space:]]*/, "", v); cyc_on_max = trim(v); next
            }
            # ADR-068 §3: the members whose failure ends the run, a flow list.
            if ($0 ~ /^[[:space:]]+stop_run_on_fail:/) {
                v = $0; sub(/^[[:space:]]+stop_run_on_fail:[[:space:]]*/, "", v)
                gsub(/[\[\],]/, " ", v); gsub(/[[:space:]]+/, " ", v); cyc_stop = trim(v); next
            }
            # ADR-068 §8 (amended 2026-10-11): read only so the loader can
            # refuse it (UO row) — the key was removed.
            if ($0 ~ /^[[:space:]]+unowned:/) {
                v = $0; sub(/^[[:space:]]+unowned:[[:space:]]*/, "", v); cyc_unowned = trim(v); next
            }
            # #831: optional operator-facing description. Strip a single
            # layer of surrounding "..." or single-quotes; never used in
            # control flow.
            if ($0 ~ /^[[:space:]]+description:[[:space:]]*/) {
                v = $0; sub(/^[[:space:]]+description:[[:space:]]*/, "", v); v = trim(v)
                gsub(/^"|"$/, "", v); gsub(/^'\''|'\''$/, "", v)
                cyc_desc = v; next
            }
            if ($0 ~ /^[[:space:]]+plateau:[[:space:]]*$/) {
                in_plateau = 1; in_gone = 0; in_cflow = 0; in_velopl = 0; next
            }
            if (in_plateau && $0 ~ /^[[:space:]]+window:/) {
                v = $0; sub(/^[[:space:]]+window:[[:space:]]*/, "", v); cyc_plateau = trim(v); next
            }
            if ($0 ~ /^[[:space:]]+divergence:[[:space:]]*$/) {
                in_diverg = 1; in_gone = 0; in_cflow = 0; in_plateau = 0; in_velopl = 0; next
            }
            if (in_diverg && $0 ~ /^[[:space:]]+window:/) {
                v = $0; sub(/^[[:space:]]+window:[[:space:]]*/, "", v); cyc_diverg = trim(v); next
            }
            if ($0 ~ /^[[:space:]]+velocity_plateau:[[:space:]]*$/) {
                in_velopl = 1; in_gone = 0; in_cflow = 0; in_plateau = 0; in_diverg = 0; next
            }
            if (in_velopl && $0 ~ /^[[:space:]]+window:/) {
                v = $0; sub(/^[[:space:]]+window:[[:space:]]*/, "", v); cyc_velopl = trim(v); next
            }
            # #2271 (ADR-068): the key is refused at load — nested loops replace it.
            if ($0 ~ /^[[:space:]]+route_back:/) { cyc_rb_declared = 1; next }   # #2271 refusal
            # Audit C1 (ADR-077): a loop ends by the records; its own exit
            # condition is refused at load (XW row), its lines skipped.
            if ($0 ~ /^[[:space:]]+(exit_when|until|abort_when):/) {
                v = $0; sub(/^[[:space:]]+/, "", v); sub(/:.*$/, "", v)
                if (cyc_gone == "") cyc_gone = v
                in_gone = 1; in_cflow = 0; in_plateau = 0; in_diverg = 0; in_velopl = 0; next
            }
            if (in_gone && $0 ~ /^[[:space:]]+(-|stage:|field:|op:|value:|all:|any:)/) next
            in_gone = 0
        }

        # ── parallel-only (ADR-039 #1130) ────────────────────────────────────
        # Generalizes the cycle nested-`flow:` parser to the parallel group:
        # members come from a nested `flow:` list; max_parallel / on_member_error
        # are the only other knobs.
        if (sec_type == "parallel") {
            if ($0 ~ /^[[:space:]]+flow:/) {
                in_pflow = 0
                if ($0 ~ /\[/) {
                    par_flow = strip_inline_list($0); in_pflow = 0
                } else { in_pflow = 1 }
                next
            }
            if (in_pflow && $0 ~ /^[[:space:]]+-[[:space:]]/) {
                item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
                if (item != "") par_flow = (par_flow == "" ? item : par_flow "," item)
                next
            }
            if (in_pflow && $0 ~ /^[[:space:]]+[a-z_]+:/) { in_pflow = 0 }
            if ($0 ~ /^[[:space:]]+max_parallel:/) {
                v = $0; sub(/^[[:space:]]+max_parallel:[[:space:]]*/, "", v); par_max = trim(v); next
            }
            if ($0 ~ /^[[:space:]]+on_member_error:/) {
                v = $0; sub(/^[[:space:]]+on_member_error:[[:space:]]*/, "", v); par_onerr = trim(v); next
            }
            # Phase 1 (ADR-040 §3 / ADR-039): the group typed-aggregator binding.
            if ($0 ~ /^[[:space:]]+aggregate:/) {
                v = $0; sub(/^[[:space:]]+aggregate:[[:space:]]*/, "", v); par_agg = trim(v); next
            }
        }

        # ── map-only (issue #1295, ADR-047 §2) ───────────────────────────────
        # `type: map` group: over: <dim>, elements: [e1, e2, ...], roles:, io:,
        # router:, max_parallel:, on_member_error:, aggregate:. The roles/io/router
        # knobs are shared by all elements and live in the standard sec_* fields.
        if (sec_type == "map") {
            if ($0 ~ /^[[:space:]]+over:/) {
                v = $0; sub(/^[[:space:]]+over:[[:space:]]*/, "", v); map_over = trim(v); next
            }
            if ($0 ~ /^[[:space:]]+elements:/) {
                in_map_elems = 0
                if ($0 ~ /\[/) {
                    map_elements = strip_inline_list($0); in_map_elems = 0
                } else { in_map_elems = 1; match($0, /^ */); elems_ind = RLENGTH }
                next
            }
            # An element is a plain name (`- security`) or carries its own
            # settings like a stage does (`- id: sec` then `persona: security`,
            # ADR-051 §2); the list holds its id, its keys are read where used.
            if (in_map_elems && $0 ~ /^[[:space:]]+-[[:space:]]/) {
                item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
                if (item ~ /^id:/) { sub(/^id:[[:space:]]*/, "", item); item = trim(item) }
                if (item != "") map_elements = (map_elements == "" ? item : map_elements "," item)
                next
            }
            if (in_map_elems && $0 ~ /^[[:space:]]+[a-z_]+:/) {
                match($0, /^ */)
                if (RLENGTH > elems_ind) next
                in_map_elems = 0
            }
            if ($0 ~ /^[[:space:]]+max_parallel:/) {
                v = $0; sub(/^[[:space:]]+max_parallel:[[:space:]]*/, "", v); map_max = trim(v); next
            }
            if ($0 ~ /^[[:space:]]+on_member_error:/) {
                v = $0; sub(/^[[:space:]]+on_member_error:[[:space:]]*/, "", v); map_onerr = trim(v); next
            }
            if ($0 ~ /^[[:space:]]+aggregate:/) {
                v = $0; sub(/^[[:space:]]+aggregate:[[:space:]]*/, "", v); map_agg = trim(v); next
            }
            # issue #1295 (ADR-047 §2): `as:` names an env var to receive the
            # current element per work unit — a generic dimension→env mapping.
            # The strategy stays element-name-agnostic; the template names the var.
            if ($0 ~ /^[[:space:]]+as:/) {
                v = $0; sub(/^[[:space:]]+as:[[:space:]]*/, "", v); map_as = trim(v); next
            }
        }
        next
    }

    END {
        flush_section()

        # ADR-027 (Wave 17-B): emit rows in top-level flow order. For each
        # cycle in the flow, first DFS-emit descendant cycles (innermost
        # first) so the loader registers nested cycles before their parents.
        # The loader IC handler then sees a parent cycle whose members may
        # include already-registered cycle ids, and expands them into the
        # flat _TPL_STAGES[] view recursively.
        for (i = 1; i <= flow_n; i++) {
            k = flow[i]
            kind = sec_kind[k]
            if (kind == "") kind = "leaf"
            if (kind == "cycle") {
                emit_cycle_dfs(k)
            } else if (kind == "parallel") {
                # ADR-039 (#1130): one IP| row at the group flow position.
                # Members are leaves declared as their own top-level sections;
                # the loader expands them from the defs stream (like cycles).
                print "IP|" k "|" par_data[k]
            } else if (kind == "map") {
                # issue #1295 (ADR-047 §2): one IM| row at the group flow position.
                # Format: <gid>|<over>|<elements_csv>|<max>|<onerr>|<agg>|<as>|<roles>|<strategy>|<io_dests>|<io_tail>|<io_redact>|<rt>|<rmt>|<rmi>|<rre>
                # roles/strategy/io/router come from sec_payload (shared across all elements).
                # #1312: added strategy, io_redact, router_max_iterations (rmi), router_retries (rre).
                print "IM|" k "|" map_data[k] "|" sec_payload[k]
            } else {
                p = sec_payload[k]
                print "S|" k "|" p
            }
        }
        # ADR-013 (CQ-3 / issue #863): BL| rows for blocking leaf stages.
        for (k in cyc_stop_v) print "SR|" k "|" cyc_stop_v[k]
        for (k in sec_fail_on_val) {
            if (sec_fail_on_val[k] != "") print "FO|" k "|" sec_fail_on_val[k]
        }
        for (k in sec_requires_val) {
            if (sec_requires_val[k] != "") print "RQ|" k "|" sec_requires_val[k]
        }
        for (k in sec_blocking_val) {
            if (sec_blocking_val[k] == "true" || sec_blocking_val[k] == "false") print "BL|" k "|" sec_blocking_val[k]
        }
        # Now defs stream (separator US, second half)
        printf "%s", US
        for (k in sec_payload) {
            print k "|" sec_payload[k]
        }
    }

    function emit_cycle_dfs(k,    j, mems, m, n) {
        if (emitted[k]) return
        emitted[k] = 1
        # Recurse into descendant cycles first.
        n = split(cyc_flow_per[k] ? cyc_flow_per[k] : extract_cyc_flow(k), mems, /,/)
        for (j = 1; j <= n; j++) {
            m = mems[j]
            if (sec_kind[m] == "cycle") {
                emit_cycle_dfs(m)
            } else if (sec_kind[m] == "parallel" && !emitted[m]) {
                # ADR-039 (#1132): a parallel-group cycle member must be
                # registered (IP| row) BEFORE the enclosing cycle IC| row so the
                # loader cycle expander sees _TPL_PARALLEL_GROUPS populated and
                # recurses into the group members. Guarded by emitted[] (same as
                # cycles) so a group never double-emits.
                emitted[m] = 1
                print "IP|" m "|" par_data[m]
            } else if (sec_kind[m] == "map" && !emitted[m]) {
                # #2433: a map group in a loop (the review lenses) is
                # registered (IM| row) before the loop, like a parallel group,
                # so it runs as a map member — not as one plain stage.
                emitted[m] = 1
                print "IM|" m "|" map_data[m] "|" sec_payload[m]
            }
        }
        d = cyc_data[k]
        print "IC|" k "|" d
        if (cyc_rb_seen[k]) print "RB|" k   # #2271 refusal
        if (cyc_gone_v[k] != "") print "XW|" k "|" cyc_gone_v[k]   # audit C1 refusal
        # A removed key, emitted so the loader refuses it.
        if (cyc_unowned_v[k] != "") print "UO|" k "|" cyc_unowned_v[k]
    }
    function extract_cyc_flow(k,    d) {
        # cyc_data[k] = cyc_flow|cmax|conmax|cplateau|cdiverg|cyc_velopl|cdesc
        d = cyc_data[k]
        sub(/\|.*$/, "", d)
        return d
    }
    ' "$file"
}

# _tpl_validate_flow_acyclic (template-flow.sh) — ADR-027 reference-graph acyclicity.
# Detects when a cycle id appears in any of its descendants flows. For each
# cycle, walks the transitive _TPL_CYCLE_FLOW_* graph and refuses to load if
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
