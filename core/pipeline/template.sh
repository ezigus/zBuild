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
    for _stale_bl in "${!_TPL_STAGE_BLOCKING_@}" "${!_TPL_STAGE_FAIL_ON_@}" "${!_TPL_CYCLE_STOP_RUN_@}" "${!_TPL_STAGE_REQUIRES_@}" "${!_TPL_REQUIRES_ALL_@}" "${!_TPL_MAP_OF_@}"; do
        # Defensive: only unset well-formed identifier names ([A-Za-z0-9_]+),
        # never a name assembled from unvalidated input.
        [[ "$_stale_bl" =~ ^_TPL_(STAGE_BLOCKING|STAGE_FAIL_ON|CYCLE_STOP_RUN|STAGE_REQUIRES|REQUIRES_ALL|MAP_OF)_[A-Za-z0-9_]+$ ]] || continue
        unset "$_stale_bl"
    done

    _TPL_STAGES=()
    _TPL_ALWAYS_RUN=()
    _TPL_CYCLES=()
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
                # <cid>|<cstages>|<cmax>|<conmax>|<cdesc>
                # #831: cdesc is the optional operator-facing description.
                # #2508: a cycle has no scope_policy (ADR-030 §8) — build has no
                # file list to widen.
                local cid cstages cmax conmax cdesc
                IFS='|' read -r cid cstages cmax conmax cdesc <<< "$payload"
                [[ -z "$cid" ]] && continue
                _TPL_CYCLES+=("$cid")
                local safe="${cid//-/_}"
                printf -v "_TPL_CYCLE_STAGES_${safe}"        '%s' "$cstages"
                printf -v "_TPL_CYCLE_MAX_${safe}"           '%s' "$cmax"
                printf -v "_TPL_CYCLE_ON_MAX_${safe}"        '%s' "${conmax:-continue}"
                printf -v "_TPL_CYCLE_UNOWNED_${safe}"       '%s' ""
                printf -v "_TPL_CYCLE_DESCRIPTION_${safe}"          '%s' "${cdesc:-}"
                export "_TPL_CYCLE_STAGES_${safe}" "_TPL_CYCLE_MAX_${safe}" \
                       "_TPL_CYCLE_ON_MAX_${safe}" "_TPL_CYCLE_DESCRIPTION_${safe}"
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
            XP)
                # ADR-078 §6: stages at once are a map; the parallel group is gone.
                error "load_template: group '$payload' gives type: parallel, which is gone: a map runs stages at once (type: map, elements:)"
                return 1
                ;;
            IM)
                # Inline map group (ADR-047 §2, ADR-078 §5). Row: <gid>|<over>|
                # <elements_csv>|<max>|<onerr>|<as>|<roles>|<strategy>|<io…>|
                # <router…>; over/as/roles refused. The GROUP ID goes to _TPL_STAGES
                # so _tpl_build_dispatch_units emits a "map:<gid>" dispatch unit.
                local im_gid im_over im_elements im_max im_onerr im_as im_roles im_strat im_iod im_iot im_ior im_rt im_rmt im_rmi im_rre
                IFS='|' read -r im_gid im_over im_elements im_max im_onerr im_as im_roles im_strat im_iod im_iot im_ior im_rt im_rmt im_rmi im_rre <<< "$payload"
                [[ -z "$im_gid" ]] && continue
                # ADR-078 §5: a map lists the stages it runs; it maps no value
                # over its stages.
                if [[ -n "$im_over$im_as" ]]; then
                    error "load_template: map '$im_gid' gives ${im_over:+over:}${im_over:+${im_as:+ and }}${im_as}, which are gone: a map lists the stages it runs (elements:), each a stage with its own stage file"
                    return 1
                fi
                _TPL_MAP_GROUPS+=("$im_gid")
                local im_safe="${im_gid//-/_}"
                printf -v "_TPL_MAP_ELEMENTS_${im_safe}"  '%s' "$im_elements"
                printf -v "_TPL_MAP_MAX_${im_safe}"        '%s' "$im_max"
                printf -v "_TPL_MAP_ON_ERR_${im_safe}"    '%s' "${im_onerr:-continue}"
                printf -v "_TPL_STAGE_TYPE_${im_safe}"    '%s' "map"
                export "_TPL_MAP_ELEMENTS_${im_safe}" "_TPL_MAP_MAX_${im_safe}" "_TPL_MAP_ON_ERR_${im_safe}" \
                       "_TPL_STAGE_TYPE_${im_safe}"
                # The map registers per-group io/router vars so the runner can
                # resolve them via _TPL_STAGE_IO_DESTS_<safe> (same path as leaf
                # stages); its stages each run the code their stage file names.
                printf -v "_TPL_STAGE_IO_DESTS_${im_safe}"   '%s' "$im_iod"
                printf -v "_TPL_STAGE_IO_TAIL_${im_safe}"    '%s' "$im_iot"
                printf -v "_TPL_STAGE_ROUTER_TIMEOUT_${im_safe}"   '%s' "$im_rt"
                printf -v "_TPL_STAGE_ROUTER_MAX_TURNS_${im_safe}" '%s' "$im_rmt"
                export "_TPL_STAGE_IO_DESTS_${im_safe}" \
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
        if [[ -n "$roles" ]]; then
            error "load_template: stage '$stage_id' gives roles:, which are gone: a template names stages, and a stage's file names the code it runs (runs:)"
            return 1
        fi
        _TPL_STAGES+=("$stage_id")
        local safe_id="${stage_id//-/_}"
        printf -v "_TPL_STAGE_STRATEGY_${safe_id}" '%s' "$strategy"
        printf -v "_TPL_STAGE_IO_DESTS_${safe_id}" '%s' "$io_dests"
        printf -v "_TPL_STAGE_IO_TAIL_${safe_id}" '%s' "$io_tail"
        printf -v "_TPL_STAGE_IO_REDACT_${safe_id}" '%s' "$io_redact"
        printf -v "_TPL_STAGE_ROUTER_TIMEOUT_${safe_id}" '%s' "$router_timeout"
        printf -v "_TPL_STAGE_ROUTER_MAX_TURNS_${safe_id}" '%s' "$router_max_turns"
        export "_TPL_STAGE_STRATEGY_${safe_id}" \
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
        if [[ -n "$_ar_roles" ]]; then
            error "load_template: stage '$_ar_id' gives roles:, which are gone: a template names stages, and a stage's file names the code it runs (runs:)"
            return 1
        fi
        _TPL_ALWAYS_RUN+=("$_ar_id")
        _ar_safe="${_ar_id//-/_}"
        printf -v "_TPL_STAGE_ROUTER_TIMEOUT_${_ar_safe}" '%s' "$_ar_to"
        # ADR-015: an always-run stage's io: block is read like a flow stage's;
        # it was dropped, so release and persist recorded nothing.
        printf -v "_TPL_STAGE_IO_DESTS_${_ar_safe}"       '%s' "$_ar_iod"
        printf -v "_TPL_STAGE_IO_TAIL_${_ar_safe}"        '%s' "$_ar_iot"
        export "_TPL_STAGE_ROUTER_TIMEOUT_${_ar_safe}" \
               "_TPL_STAGE_IO_DESTS_${_ar_safe}" "_TPL_STAGE_IO_TAIL_${_ar_safe}"
    done < <(_tpl_parse_always_run "$template_file")

    _tpl_validate_stage_names && _tpl_map_stage_settings || return 1
    _tpl_validate_cycles || return 1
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
# shellcheck source=./template-new-shape.sh
source "$_ZBUILD_TEMPLATE_DIR/template-new-shape.sh"
# shellcheck source=./template-flow.sh
source "$_ZBUILD_TEMPLATE_DIR/template-flow.sh"
# shellcheck source=./template-accessors.sh
source "$_ZBUILD_TEMPLATE_DIR/template-accessors.sh"

# _tpl_translate_new_shape <file> — read an ADR-027 template and emit the same
# pipe-delimited row stream the old shape's parsers emit:
# <stage_rows>\037<defs_rows>. The awk program, in named steps, is in
# template-new-shape.sh.
_tpl_translate_new_shape() {
    if [[ -z "${_ZBUILD_TEMPLATE_NS_AWK:-}" ]]; then
        error "template.sh: the new-shape program is not loaded (template-new-shape.sh); cannot read $1"
        return 1
    fi
    awk -v US=$'\037' "$_ZBUILD_TEMPLATE_NS_AWK" "$1"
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
