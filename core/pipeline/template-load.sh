#!/usr/bin/env bash
# Part of: core/pipeline/template.sh
# core/pipeline/template-load.sh — load_template's steps, each a function of its
# own (#2743, ADR-076 §5). They run in load_template's scope and fill its local
# lists (stage_rows, defs_rows, stage_def_row, collected_*, stage_data_rows).
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# _tpl_load_refuse_retired <file> — refuse a template that uses a retired form.
_tpl_load_refuse_retired() {
    local template_file="$1"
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
}

# _tpl_load_settings <file> — the template's run-wide settings.
_tpl_load_settings() {
    local template_file="$1"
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
}

# _tpl_load_scrub — clear what an earlier load left.
_tpl_load_scrub() {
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
}

# _tpl_load_rows <file> — read the template into load_template's stage_rows and
# defs_rows, by its shape.
_tpl_load_rows() {
    local template_file="$1"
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
    if [[ "$_tpl_shape" == "new" ]]; then
        local _translated; _translated="$(_tpl_translate_new_shape "$template_file")" || return 1
        stage_rows="${_translated%%$'\037'*}"
        defs_rows="${_translated#*$'\037'}"
    else
        stage_rows="$(_tpl_parse_stages_v2 "$template_file")"
        defs_rows="$(_tpl_parse_stage_definitions "$template_file")"
    fi
    # The old-shape parsers' status was never acted on (#2743 moved this, no change).
    return 0
}

# _tpl_load_defs — load_template's stage_def_row: each defined stage's settings.
_tpl_load_defs() {
    # Build map: stage id → "S|<id>|<roles>|<strategy>|<io...>|<router...>"
    # First load defs into the map; then non-cycle stage rows from `stages:`
    # also feed the map (regular stages declare their own attrs inline).
    local row sid rest
    while IFS= read -r row; do
        [[ -z "$row" ]] && continue
        sid="${row%%|*}"
        rest="${row#*|}"
        stage_def_row["$sid"]="$rest"
    done <<< "$defs_rows"
}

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
}

# _tpl_load_populate — _TPL_STAGES and each stage's settings, from stage_data_rows.
_tpl_load_populate() {
    # Populate per-stage state (flat _TPL_STAGES[] + per-id env vars).
    local row stage_id roles strategy io_dests io_tail io_redact router_timeout router_max_turns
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
}

# _tpl_load_always_run <file> — the stages that run at the end whatever happens.
_tpl_load_always_run() {
    local template_file="$1"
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
}

# _tpl_load_types — each stage's type: leaf, cycle or map.
_tpl_load_types() {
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
}
