#!/usr/bin/env bash
# core/pipeline/template-flow.sh — the new template shape's test, and a flow's leaves, order and reach
# Part of: core/pipeline/template.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# _tpl_is_new_shape — heuristic: top-level `flow:` key AND NO top-level
# `stages:` key indicates ADR-027 shape. The two never coexist; if both
# appear we treat as old shape (safer default — old-shape parser is mature).
_tpl_is_new_shape() {
    local file="$1"
    local has_flow=0 has_stages=0
    # Copilot P2: accept both block form `flow:\n  - x` AND inline list form
    # `flow: [a, b]`. Either matches.
    if awk 'BEGIN{rc=1} /^flow:[[:space:]]*$/ {rc=0; exit} /^flow:[[:space:]]*\[/ {rc=0; exit} END{exit rc}' "$file"; then
        has_flow=1
    fi
    if awk 'BEGIN{rc=1} /^stages:[[:space:]]*$/ {rc=0; exit} END{exit rc}' "$file"; then
        has_stages=1
    fi
    [[ $has_flow -eq 1 && $has_stages -eq 0 ]]
}

# _tpl_flow_leaves_v <array> <cycle_id> — appends to <array> the leaf stages of a loop in the order they
# run: inner loops and parallel groups expanded where they sit in its flow.
_tpl_flow_leaves_v() {
    local -n _tfl="$1"; local c="$2" v m c2 is_cyc; local -a ms2=()
    v="_TPL_CYCLE_STAGES_${c//-/_}"
    local -a ms=()
    IFS=',' read -r -a ms <<< "${!v:-}"
    for m in "${ms[@]}"; do
        [[ -n "$m" ]] || continue
        is_cyc=0
        for c2 in "${_TPL_CYCLES[@]}"; do [[ "$c2" == "$m" ]] && { is_cyc=1; break; }; done
        if [[ $is_cyc -eq 1 ]]; then
            _tpl_flow_leaves_v "$1" "$m"
            continue
        fi
        v="_TPL_PARALLEL_FLOW_${m//-/_}"
        if [[ -n "${!v:-}" ]]; then
            IFS=',' read -r -a ms2 <<< "${!v}"; _tfl+=("${ms2[@]}")
            continue
        fi
        _tfl+=("$m")
    done
}

# _tpl_order_by_flow <rows_array_name> — reorder, in place, each top-level
# loop's contiguous block of stage rows ("<id>|…") into flow order. Rows of
# stages outside any loop keep their place.
_tpl_order_by_flow() {
    local -n _rows="$1"
    [[ ${#_TPL_CYCLES[@]} -gt 0 && ${#_rows[@]} -gt 0 ]] || return 0
    local -A _rank=() _top=() _nested=()
    local c m i=0
    # A loop that is a member of another loop is not top-level.
    for c in "${_TPL_CYCLES[@]}"; do
        local v="_TPL_CYCLE_STAGES_${c//-/_}"
        for m in ${!v//,/ }; do _nested[$m]=1; done
    done
    for c in "${_TPL_CYCLES[@]}"; do
        [[ -n "${_nested[$c]:-}" ]] && continue
        i=0; local -a _cl=(); _tpl_flow_leaves_v _cl "$c"
        for m in "${_cl[@]}"; do
            [[ -z "${_top[$m]:-}" ]] || continue
            _top[$m]="$c"; _rank[$m]=$i; i=$((i + 1))
        done
    done
    local -a out=() block=()
    local row id cur="" r
    _tpl_flush_block() {
        [[ ${#block[@]} -gt 0 ]] || return 0
        while IFS= read -r r; do out+=("${r#*$'\t'}"); done < <(
            for r in "${block[@]}"; do printf '%s\t%s\n' "${_rank[${r%%|*}]:-0}" "$r"; done | sort -s -n -k1,1)
        block=()
    }
    for row in "${_rows[@]}"; do
        id="${row%%|*}"
        if [[ -n "${_top[$id]:-}" && "${_top[$id]}" == "$cur" ]]; then
            block+=("$row"); continue
        fi
        _tpl_flush_block
        cur="${_top[$id]:-}"
        if [[ -n "$cur" ]]; then block+=("$row"); else out+=("$row"); fi
    done
    _tpl_flush_block
    unset -f _tpl_flush_block
    _rows=("${out[@]}")
}

_tpl_validate_flow_acyclic() {
    [[ ${#_TPL_CYCLES[@]} -eq 0 ]] && return 0
    local cid
    for cid in "${_TPL_CYCLES[@]}"; do
        _TPL_FLOW_VISITED=()
        if _tpl_flow_reaches "$cid" "$cid"; then
            error "load_template: cycle '$cid' transitively includes itself in a descendant flow (reference cycle, ADR-027 forbids)"
            return 1
        fi
    done
    return 0
}

# _tpl_flow_reaches <start_cycle> <target_id>
# DFS through nested cycle flows. Returns 0 if target reachable from start,
# 1 otherwise. Uses module-level _TPL_FLOW_VISITED for the visited set.
_tpl_flow_reaches() {
    local start="$1" target="$2"
    local safe="${start//-/_}"
    local flow_var="_TPL_CYCLE_FLOW_${safe}"
    local flow="${!flow_var:-}"
    if [[ -z "$flow" ]]; then
        # Fall back to _TPL_CYCLE_STAGES_<id> (the legacy alias).
        flow_var="_TPL_CYCLE_STAGES_${safe}"
        flow="${!flow_var:-}"
    fi
    [[ -z "$flow" ]] && return 1
    local IFS_save="$IFS"; IFS=','
    # shellcheck disable=SC2206
    local -a members=($flow)
    IFS="$IFS_save"
    local m
    for m in "${members[@]}"; do
        [[ "$m" == "$target" ]] && return 0
        [[ -n "${_TPL_FLOW_VISITED[$m]:-}" ]] && continue
        _TPL_FLOW_VISITED[$m]=1
        local type_var="_TPL_STAGE_TYPE_${m//-/_}"
        if [[ "${!type_var:-}" == "cycle" ]]; then
            if _tpl_flow_reaches "$m" "$target"; then
                return 0
            fi
        fi
    done
    return 1
}
