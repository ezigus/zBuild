#!/usr/bin/env bash
# Part of: core/pipeline/template.sh
# core/pipeline/template-load-rows.sh — load_template's row step: each row of the
# template's flow read into load_template's lists, one function per kind of row
# (#2743, ADR-076 §5). Runs in load_template's scope.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # load_template's lists, set and read across its steps

# _tpl_collect_add <id> <roles> <strategy> <io_dests> <io_tail> <io_redact>
# <router_timeout> <router_max_turns> <router_max_iterations> <router_retries>
# — one stage onto load_template's lists, which stay in lockstep.
_tpl_collect_add() {
    collected_ids+=("$1")
    collected_io_dests+=("$4")
    collected_io_tail+=("$5")
    collected_io_redact+=("$6")
    collected_router_timeout+=("$7")
    collected_router_max_turns+=("$8")
    collected_router_max_iterations+=("$9")
    collected_router_retries+=("${10}")
    stage_data_rows+=("$1|$2|$3|$4|$5|$6|$7|$8|$9|${10}")
    return 0
}

# _tpl_load_collect — read each row in flow order into load_template's lists.
_tpl_load_collect() {
    local row
    while IFS= read -r row; do
        [[ -z "$row" ]] && continue
        local tag="${row%%|*}"
        local payload="${row#*|}"
        case "$tag" in
            S)  _tpl_row_stage "$payload" || return 1 ;;
            IC) _tpl_row_cycle "$payload" || return 1 ;;
            IM) _tpl_row_map "$payload" || return 1 ;;
            SR|FO|RQ|BL) _tpl_row_setting "$tag" "$payload" || return 1 ;;
            XP)
                # ADR-078 §6: stages at once are a map; the parallel group is gone.
                error "load_template: group '$payload' gives type: parallel, which is gone: a map runs stages at once (type: map, elements:)"
                return 1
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
        esac
    done <<< "$stage_rows"
    return 0
}

# _tpl_row_stage <payload> — an S| row: a stage of the flow, with its settings.
_tpl_row_stage() {
    local payload="$1"
    # Inline regular stage row from `stages:` — full attr payload.
    # Format: <id>|<roles>|<strategy>|<io_dests>|<io_tail>|<io_redact>|<rt>|<rmt>|<rmi>|<rretries>
    local s_id s_roles s_strat s_iod s_iot s_ior s_rt s_rmt s_rmi s_rre
    IFS='|' read -r s_id s_roles s_strat s_iod s_iot s_ior s_rt s_rmt s_rmi s_rre <<< "$payload"
    [[ -z "$s_id" ]] && return 0
    # Also drop into defs map so cycle members can declare attrs
    # inline if templates choose to (forward-compat).
    stage_def_row["$s_id"]="$s_roles|$s_strat|$s_iod|$s_iot|$s_ior|$s_rt|$s_rmt|$s_rmi|$s_rre"
    _tpl_collect_add "$s_id" "$s_roles" "$s_strat" "$s_iod" "$s_iot" "$s_ior" "$s_rt" "$s_rmt" "$s_rmi" "$s_rre"
    return 0
}

# _tpl_row_cycle <payload> — an IC| row: a loop, its members expanded into the
# flat stage list in order (a member that is itself a loop brings its own).
_tpl_row_cycle() {
    local payload="$1"
    # Inline cycle entry. Format:
    # <cid>|<cstages>|<cmax>|<conmax>|<cdesc>
    # #831: cdesc is the optional operator-facing description.
    # #2508: a cycle has no scope_policy (ADR-030 §8) — build has no
    # file list to widen.
    local cid cstages cmax conmax cdesc
    IFS='|' read -r cid cstages cmax conmax cdesc <<< "$payload"
    [[ -z "$cid" ]] && return 0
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
                _tpl_collect_add "$_im" "$m_roles" "$m_strat" "$m_iod" "$m_iot" "$m_ior" "$m_rt" "$m_rmt" "$m_rmi" "$m_rre"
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
        _tpl_collect_add "$m" "$m_roles" "$m_strat" "$m_iod" "$m_iot" "$m_ior" "$m_rt" "$m_rmt" "$m_rmi" "$m_rre"
    done
    return 0
}

# _tpl_row_map <payload> — an IM| row: a map group; its id joins the stage list.
_tpl_row_map() {
    local payload="$1"
    # Inline map group (ADR-047 §2, ADR-078 §5). Row: <gid>|<over>|
    # <elements_csv>|<max>|<onerr>|<as>|<roles>|<strategy>|<io…>|
    # <router…>; over/as/roles refused. The GROUP ID goes to _TPL_STAGES
    # so _tpl_build_dispatch_units emits a "map:<gid>" dispatch unit.
    local im_gid im_over im_elements im_max im_onerr im_as im_roles im_strat im_iod im_iot im_ior im_rt im_rmt im_rmi im_rre
    IFS='|' read -r im_gid im_over im_elements im_max im_onerr im_as im_roles im_strat im_iod im_iot im_ior im_rt im_rmt im_rmi im_rre <<< "$payload"
    [[ -z "$im_gid" ]] && return 0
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
    _tpl_collect_add "$im_gid" "$im_roles" "$im_strat" "$im_iod" "$im_iot" "$im_ior" "$im_rt" "$im_rmt" "$im_rmi" "$im_rre"
    return 0
}

# _tpl_row_setting <tag> <payload> — an SR|, FO|, RQ| or BL| row: one setting of
# one stage, kept as _TPL_<setting>_<stage>.
_tpl_row_setting() {
    local payload="$2"
    case "$1" in
        SR)
            # ADR-068 §3: the loop members whose failure ends the run.
            local sr_id sr_val
            IFS='|' read -r sr_id sr_val <<< "$payload"
            [[ "$sr_val" =~ ^[A-Za-z0-9_\ -]+$ ]] || return 0
            printf -v "_TPL_CYCLE_STOP_RUN_${sr_id//-/_}" '%s' "$sr_val"
            export "_TPL_CYCLE_STOP_RUN_${sr_id//-/_}"
            ;;
        FO)
            # #2368: a stage's fail rule, space-separated severities.
            local fo_id fo_val
            IFS='|' read -r fo_id fo_val <<< "$payload"
            [[ "$fo_val" =~ ^[a-z\ ]+$ ]] || return 0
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
            [[ "$bl_val" == "true" || "$bl_val" == "false" ]] || return 0
            local bl_safe="${bl_id//-/_}"
            printf -v "_TPL_STAGE_BLOCKING_${bl_safe}" '%s' "$bl_val"
            export "_TPL_STAGE_BLOCKING_${bl_safe}"
            ;;
    esac
    return 0
}
