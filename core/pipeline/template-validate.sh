#!/usr/bin/env bash
# core/pipeline/template-validate.sh — checking a template's loops, parallel groups and io settings
# Part of: core/pipeline/template.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# _tpl_validate_stage_names — ADR-078 §3: a template names each stage once, by
# a stage name. A name becomes part of variable names (_TPL_*_<stage>), so it
# is checked before any is made; a stage listed twice (the flow, a map,
# always_run) would take one place's settings over the other's.
_tpl_validate_stage_names() {
    local _vn_g _vn_s _vn_v; local -a _vn_all=() _vn_el=(); local -A _vn_seen=()
    _vn_all=(${_TPL_STAGES[@]+"${_TPL_STAGES[@]}"} ${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"})
    for _vn_g in ${_TPL_MAP_GROUPS[@]+"${_TPL_MAP_GROUPS[@]}"}; do
        _vn_v="_TPL_MAP_ELEMENTS_${_vn_g//-/_}"
        IFS=, read -r -a _vn_el <<< "${!_vn_v:-}"
        _vn_all+=(${_vn_el[@]+"${_vn_el[@]}"})
    done
    for _vn_s in ${_vn_all[@]+"${_vn_all[@]}"}; do
        if [[ ! "$_vn_s" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then
            error "load_template: '$_vn_s' is not a stage name (letters, digits, - and _)"; return 1
        fi
        if [[ -n "${_vn_seen[$_vn_s]:-}" ]]; then
            error "load_template: stage '$_vn_s' is listed more than once: a template names each stage once (the flow, a map or always_run)"; return 1
        fi
        _vn_seen[$_vn_s]=1
    done
}

# ─── _tpl_validate_cycles — enforce ADR-021 invariants ───────────────────────
# - stages[] is contiguous subsequence of canonical (_TPL_STAGES) order
# - max_iterations integer 1..10 (REQUIRED)
# - cycles MUST NOT overlap each other
_tpl_validate_cycles() {
    [[ ${#_TPL_CYCLES[@]} -eq 0 ]] && return 0
    local cid prev_end=-1
    local -A seen_stage=()
    for cid in "${_TPL_CYCLES[@]}"; do
        local safe="${cid//-/_}"
        local stages_var="_TPL_CYCLE_STAGES_${safe}"
        local stages_csv="${!stages_var:-}"
        if [[ -z "$stages_csv" ]]; then
            error "cycle '$cid': no stages declared"
            return 1
        fi
        local IFS_save="$IFS"; IFS=','
        # shellcheck disable=SC2206
        local -a cs=($stages_csv)
        IFS="$IFS_save"

        # #2369: every name in stop_run_on_fail is a member of this loop — a
        # typo would otherwise silently stop nothing (review on PR #2393).
        local _sr_v="_TPL_CYCLE_STOP_RUN_${safe}" _sr_n
        for _sr_n in ${!_sr_v:-}; do
            if [[ ",${stages_csv}," != *",${_sr_n},"* ]]; then
                error "cycle '$cid': stop_run_on_fail names '$_sr_n', which is not a member of the loop"
                return 1
            fi
        done

        # Every stage of the loop — its inner loops and parallel groups expanded
        # where they sit (#2271: an outer loop's own stages may sit between its
        # inner loops) — must be a known _TPL_STAGES entry, contiguous and in
        # order. A stage belongs DIRECTLY to at most one loop.
        local s _c _is_cyc _is_par _pg
        for s in "${cs[@]}"; do
            _is_cyc=0; _is_par=0
            for _c in "${_TPL_CYCLES[@]}"; do [[ "$_c" == "$s" ]] && { _is_cyc=1; break; }; done
            for _pg in "${_TPL_PARALLEL_GROUPS[@]}"; do [[ "$_pg" == "$s" ]] && { _is_par=1; break; }; done
            [[ $_is_cyc -eq 1 || $_is_par -eq 1 ]] && continue
            if [[ -n "${seen_stage[$s]:-}" ]]; then
                error "cycle '$cid': stage '$s' is in another cycle (cycles must not overlap)"
                return 1
            fi
            seen_stage[$s]=1
        done
        local first_pos=-1 last_pos=-1 pos i
        local -a _cl=(); _tpl_flow_leaves_v _cl "$cid"
        for s in "${_cl[@]}"; do
            pos=-1
            for i in "${!_TPL_STAGES[@]}"; do
                [[ "${_TPL_STAGES[$i]}" == "$s" ]] && { pos=$i; break; }
            done
            if [[ $pos -eq -1 ]]; then
                error "cycle '$cid': stage '$s' not in template stages[]"
                return 1
            fi
            if [[ $first_pos -ne -1 && $pos -ne $((last_pos + 1)) ]]; then
                error "cycle '$cid': stages must be a contiguous subsequence of template stages[]"
                return 1
            fi
            [[ $first_pos -eq -1 ]] && first_pos=$pos
            last_pos=$pos
        done

        # Top-level loops must not overlap each other; a nested loop lies inside
        # its outer loop's range by construction.
        local _nested_in=0 _oc _ov
        for _oc in "${_TPL_CYCLES[@]}"; do
            _ov="_TPL_CYCLE_STAGES_${_oc//-/_}"
            [[ ",${!_ov:-}," == *",$cid,"* ]] && { _nested_in=1; break; }
        done
        if [[ $_nested_in -eq 0 && $first_pos -ne -1 ]]; then
            if [[ $first_pos -le $prev_end ]]; then
                error "cycle '$cid': overlaps a previously declared cycle"
                return 1
            fi
            prev_end=$last_pos
        fi

        # max_iterations required + bounded
        local max_var="_TPL_CYCLE_MAX_${safe}"
        local max="${!max_var:-}"
        if [[ -z "$max" ]] || ! [[ "$max" =~ ^[0-9]+$ ]] || [[ "$max" -lt 1 ]] || [[ "$max" -gt 10 ]]; then
            error "cycle '$cid': max_iterations required integer in 1..10, got: ${max:-<unset>}"
            return 1
        fi
    done
    return 0
}

# ─── _tpl_validate_parallel — enforce ADR-039 invariants ─────────────────────
# - each group has >=1 member
# - members disjoint from cycle members and from other parallel groups
# - max_parallel is empty or a positive integer
# - on_member_error ∈ {continue, collect}
_tpl_validate_parallel() {
    [[ ${#_TPL_PARALLEL_GROUPS[@]} -eq 0 ]] && return 0

    # Build the set of all cycle members for disjointness checks.
    local -A cycle_member=()
    local cid
    for cid in "${_TPL_CYCLES[@]}"; do
        local c_safe="${cid//-/_}"
        local c_var="_TPL_CYCLE_STAGES_${c_safe}"
        local c_csv="${!c_var:-}"
        local c_IFS_save="$IFS"; IFS=','
        # shellcheck disable=SC2206
        local -a cms=($c_csv)
        IFS="$c_IFS_save"
        local cm
        for cm in "${cms[@]}"; do
            [[ -n "$cm" ]] && cycle_member[$cm]=1
        done
    done

    local gid
    local -A seen_member=()
    for gid in "${_TPL_PARALLEL_GROUPS[@]}"; do
        local safe="${gid//-/_}"
        local flow_var="_TPL_PARALLEL_FLOW_${safe}"
        local flow_csv="${!flow_var:-}"
        local g_IFS_save="$IFS"; IFS=','
        # shellcheck disable=SC2206
        local -a ms=($flow_csv)
        IFS="$g_IFS_save"

        # >=1 member
        local member_count=0 m
        for m in "${ms[@]}"; do
            [[ -n "$m" ]] && member_count=$((member_count + 1))
        done
        if [[ $member_count -eq 0 ]]; then
            error "parallel group '$gid': no members declared (>=1 required)"
            return 1
        fi

        for m in "${ms[@]}"; do
            [[ -z "$m" ]] && continue
            if [[ -n "${cycle_member[$m]:-}" ]]; then
                error "parallel group '$gid': member '$m' is also a cycle member (parallel members must be disjoint from cycles)"
                return 1
            fi
            if [[ -n "${seen_member[$m]:-}" ]]; then
                error "parallel group '$gid': member '$m' is in another parallel group (parallel groups must not overlap)"
                return 1
            fi
            seen_member[$m]=1
        done

        # max_parallel: empty (unbounded) or a positive integer.
        local max_var="_TPL_PARALLEL_MAX_${safe}"
        local max="${!max_var:-}"
        if [[ -n "$max" ]]; then
            if ! [[ "$max" =~ ^[0-9]+$ ]] || [[ "$max" -lt 1 ]]; then
                error "parallel group '$gid': max_parallel must be empty or a positive integer, got: $max"
                return 1
            fi
        fi

        # on_member_error: closed vocabulary (the template names behavior).
        local onerr_var="_TPL_PARALLEL_ON_ERR_${safe}"
        local onerr="${!onerr_var:-continue}"
        case "$onerr" in
            continue|collect) : ;;
            *) error "parallel group '$gid': on_member_error must be continue|collect, got: $onerr"; return 1 ;;
        esac
    done
    return 0
}

# ADR-015 v3 (#440): validate tail_lines (integer 1..10000) and redact (true|false)
# ADR-017 (#455): also validate router.timeout_s (integer 1..3600)
# ADR-018 (#466): also validate router.max_turns (integer 1..200)
# #2439 (ADR-054 §6a): router.max_iterations and router.retries are refused —
# a stage makes one model call per try, and `retry:` says how many tries.
# Uses Bash 5+ namerefs for safer array-by-name passing (no eval indirection).
_tpl_validate_io_knobs() {
    local -n ids_ref="$1"
    local -n tails_ref="$2"
    local -n redacts_ref="$3"
    local -n rtimeouts_ref="$4"
    local -n rmaxturns_ref="$5"
    local -n rmaxiters_ref="$6"
    local -n rretries_ref="$7"
    local i n=${#ids_ref[@]}
    for (( i=0; i<n; i++ )); do
        local stage="${ids_ref[$i]}"
        local tail="${tails_ref[$i]}"
        local redact="${redacts_ref[$i]}"
        local rt="${rtimeouts_ref[$i]}"
        local rmt="${rmaxturns_ref[$i]}"
        local rmi="${rmaxiters_ref[$i]}"
        local rre="${rretries_ref[$i]}"
        if [[ -n "$tail" ]]; then
            if ! [[ "$tail" =~ ^[0-9]+$ ]] || [[ "$tail" -lt 1 ]] || [[ "$tail" -gt 10000 ]]; then
                error "template: io.tail_lines for stage '$stage' must be integer in 1..10000, got: $tail"
                return 1
            fi
        fi
        if [[ -n "$redact" ]]; then
            if [[ "$redact" != "true" && "$redact" != "false" ]]; then
                error "template: io.redact for stage '$stage' must be 'true' or 'false', got: $redact"
                return 1
            fi
        fi
        if [[ -n "$rt" ]]; then
            if ! [[ "$rt" =~ ^[0-9]+$ ]] || [[ "$rt" -lt 1 ]] || [[ "$rt" -gt 3600 ]]; then
                error "template: router.timeout_s for stage '$stage' must be integer in 1..3600, got: $rt"
                return 1
            fi
        fi
        if [[ -n "$rmt" ]]; then
            # ADR-018 Amendment N (#762): max_turns=0 is a sentinel meaning
            # "omit --max-turns flag from claude argv". Negatives and >200
            # remain invalid.
            if ! [[ "$rmt" =~ ^[0-9]+$ ]] || [[ "$rmt" -gt 200 ]]; then
                error "template: router.max_turns for stage '$stage' must be integer in 0..200, got: $rmt"
                return 1
            fi
        fi
        if [[ -n "$rmi" ]]; then
            error "template: router.max_iterations for stage '$stage' was removed (#2439): a stage makes one model call per try; the stage's retry: says how many tries"
            return 1
        fi
        if [[ -n "$rre" ]]; then
            error "template: router.retries for stage '$stage' was removed (#2439): a model call is not repeated inside a stage; the stage's retry: says how many tries"
            return 1
        fi
    done
    return 0
}

# _tpl_validate_io_dests <ids_arr_name> <dests_arr_name>
# Validates io.destinations tokens (v1 set: file, stdout, gh_comment).
# Bash 3.2 compat: pass array names; iterate via eval-style indirection.
_tpl_validate_io_dests() {
    local ids_var="$1" dests_var="$2"
    local valid_list="${_ZBUILD_IO_DESTINATIONS_VALID[*]}"
    # shellcheck disable=SC1087,SC2154
    # _n / _stage / _dests are assigned via the eval lines below; shellcheck
    # can't see through eval so it warns SC2154 ("referenced but not assigned").
    # Pre-declare them as locals so the disable comments don't need to repeat.
    local _n="" _stage="" _dests=""
    eval "_n=\${#${ids_var}[@]}"
    local i
    for (( i=0; i<_n; i++ )); do
        eval "_stage=\${${ids_var}[$i]}"
        eval "_dests=\${${dests_var}[$i]}"
        [[ -z "$_dests" ]] && continue
        local token
        local IFS_save="$IFS"
        IFS=','
        # shellcheck disable=SC2086
        set -- $_dests
        IFS="$IFS_save"
        for token in "$@"; do
            [[ -z "$token" ]] && continue
            local found=0
            local v
            for v in "${_ZBUILD_IO_DESTINATIONS_VALID[@]}"; do
                [[ "$v" == "$token" ]] && { found=1; break; }
            done
            if [[ $found -eq 0 ]]; then
                error "template: unknown io.destination '$token' for stage '$_stage' (valid: $valid_list)"
                return 1
            fi
        done
    done
    return 0
}
