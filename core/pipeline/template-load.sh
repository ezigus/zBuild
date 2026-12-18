#!/usr/bin/env bash
# Part of: core/pipeline/template.sh
# core/pipeline/template-load.sh — load_template's steps, each a function of its
# own (#2743, ADR-065 §6). They run in load_template's scope and fill its local
# lists (stage_rows, defs_rows, stage_def_row, collected_*, stage_data_rows).
# Sourced library: inherits the caller's shell options; do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # load_template's lists, set and read across its steps

# _tpl_load_refuse_retired <file> — refuse a template that uses a retired form.
_tpl_load_refuse_retired() {
    local template_file="$1" _line _found=""
    # One read in bash, no process: a key that is retired or read by nothing.
    while IFS= read -r _line || [[ -n "$_line" ]]; do
        if [[ "$_line" =~ ^cycles:[[:space:]]*$ ]]; then _found=cycles; break
        elif [[ "$_line" =~ ^[[:space:]]+feedback:([[:space:]]|$) ]]; then _found=feedback; break
        elif [[ "$_line" =~ ^[[:space:]]+gate:([[:space:]]|$) ]]; then _found=gate; break
        fi
    done < "$template_file"
    case "$_found" in
        # ADR-021 v2 (#585): legacy top-level `cycles:` block is a hard-break.
        cycles)
            error "load_template: legacy 'cycles:' block detected in $template_file"
            error "  v2 template syntax inlines cycles as stage entries (type: cycle)"
            error "  with per-stage attributes hoisted into a top-level"
            error "  'stage_definitions:' map (see ADR-021 v2 / issue #585)."
            error "  Run: scripts/migrate-template-v2.sh '$template_file' --in-place"
            return 1 ;;
        # ADR-067 §1 (amended 2026-10-12): cycle `feedback:` wires are retired —
        # every stage gets every stage's latest output under Previous work.
        feedback)
            error "load_template: 'feedback:' is retired (ADR-067 §1) in $template_file"
            error "  every stage already gets every stage's latest output under Previous work"
            error "  (ADR-067 §1); remove the feedback: block from the cycle."
            return 1 ;;
        # ADR-027 §1: a stage's `gate:` is read by nothing.
        gate)
            error "load_template: 'gate:' is read by nothing (ADR-027 §1) in $template_file; remove it"
            return 1 ;;
    esac
    return 0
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
    return 0
}

# _tpl_load_scrub — clear what an earlier load left.
_tpl_load_scrub() {
    # Scrub ALL _TPL_STAGE_BLOCKING_<id> exports at load-entry, unconditionally.
    # A stale export — from a prior load_template, a stage absent from this
    # flow, or the process environment on a cold start — would otherwise
    # survive and mis-mark a stage (ADR-027, #952): cleared by prefix.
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
    return 0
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
    return 0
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
    return 0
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
    return 0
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
    # issue #1295 (ADR-054 §3): map group ids get _TPL_STAGE_TYPE_<gid>=map.
    # The group id itself is in _TPL_STAGES (set above to leaf); overwrite here.
    for _st_id in "${_TPL_MAP_GROUPS[@]}"; do
        _st_safe="${_st_id//-/_}"
        printf -v "_TPL_STAGE_TYPE_${_st_safe}" '%s' "map"
        export "_TPL_STAGE_TYPE_${_st_safe}"
    done
    return 0
}
