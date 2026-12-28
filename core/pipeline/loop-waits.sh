#!/usr/bin/env bash
# core/pipeline/loop-waits.sh — what keeps a loop going (audit C1, ADR-077;
# decided with the user 2026-12-12): a loop ends when nothing open waits on a
# stage in it — no open finding meant for one of its stages, and no record
# waiting for one of its stages to state its status. Read from the records, by
# the done rule (zb_rec_done_v), never from a verdict.
#
# Sourced library: no set -euo pipefail.
[[ -n "${_ZBUILD_LOOP_WAITS_LOADED:-}" ]] && return 0
_ZBUILD_LOOP_WAITS_LOADED=1
_ZB_LW_ROOT="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"
declare -F _inputs_build_producer_index >/dev/null 2>&1 || source "$_ZB_LW_ROOT/core/pipeline/input-resolve.sh"
declare -F zb_records_seen_run_v >/dev/null 2>&1 || source "$_ZB_LW_ROOT/scripts/lib/records-seen.sh"
# record-file.sh loads record-view.sh and the shapes and helpers it uses.
declare -F zb_rec_done_v >/dev/null 2>&1 || source "$_ZB_LW_ROOT/scripts/lib/record-file.sh"

# zb_run_records_files_v <array-var> <plugins_root> <state_dir> — the run's
# records files: the one output file (stage-output.json@1) of each stage of the
# run that creates records, as the input index lists them, that are there —
# never a file found by its name (audit C2; #2754). None when the run's stages are unknown.
zb_run_records_files_v() {
    local -n _zrf="$1"; local _zrf_id _zrf_p
    _zrf=()
    # No records file at all: nothing to list, and no index built (no process).
    local -a _zrf_any=("$3"/artifacts/*-output.json)
    [[ -e "${_zrf_any[0]}" ]] || return 0
    # Read after the runner exits (a workflow's closing comment), no stage list
    # is given: the run's stages are the ones its state names (D-2 review).
    local ZBUILD_INPUTS_FLOW="${ZBUILD_INPUTS_FLOW:-}"
    if [[ -z "$ZBUILD_INPUTS_FLOW" ]] && ! { declare -p _TPL_STAGES >/dev/null 2>&1 && (( ${#_TPL_STAGES[@]} > 0 )); }; then
        ZBUILD_INPUTS_FLOW="$(jq -r '.stage_statuses // {} | keys | join(" ")' "$3/pipeline-state.json" 2>/dev/null)" || ZBUILD_INPUTS_FLOW=""
    fi
    _inputs_build_producer_index "$2" "$3"
    # The flow's order (the index's, nearest stage first, walked back), never a
    # hash's: the same on every bash.
    local _zrf_i
    for (( _zrf_i = ${#_IR_ORDER[@]} - 1; _zrf_i >= 0; _zrf_i-- )); do
        _zrf_id="${_IR_ORDER[_zrf_i]}"
        [[ -n "${_IR_RECOUT[$_zrf_id]:-}" ]] || continue
        while IFS= read -r _zrf_p; do [[ -n "$_zrf_p" && -e "$_zrf_p" ]] && ! _inputs_verdict_only "$_zrf_p" && _zrf+=("$_zrf_p"); done <<< "${_IR_PATHS[$_zrf_id]:-}"
    done
    return 0
}

# _zb_lw_done <plugins_root> <state_dir> — the done rule over the run's
# records files: _ZB_LW_WAITS, a line for each open record that waits on a
# stage, "<id> <stage> <stage>…" (an open finding: the stages it is meant for),
# and _ZB_LW_NOBODY, a line for each open finding no stage of the run can take,
# "<id> <kind,kind>"; _ZB_LW_OPEN_N and _ZB_LW_ALL_N, how many are open (not
# done) of all (audit C4). The records files are the one output files of the
# run's stages that create records (#2754), as the input index lists them. Rc 1, why in
# _ZB_LOOP_WAITS_WHY, when the run's stages are unknown (no template) or a file
# cannot be read — never taken as nothing open.
_zb_lw_done() {
    local _zld_root="$1" _zld_sd="$2" _zld_p _zld_seen="" _zld_mk="" _zld_done
    _ZB_LW_WAITS=""; _ZB_LW_NOBODY=""; _ZB_LOOP_WAITS_WHY=""; _ZB_LW_OPEN_N=0; _ZB_LW_ALL_N=0; _ZB_LW_SAID=""
    # The run's stages first: with none known, nothing is taken as done.
    if ! zb_records_seen_run_v _zld_seen || ! zb_records_makers_run_v _zld_mk; then
        _ZB_LOOP_WAITS_WHY="the run's stages cannot be read (no template)"; return 1
    fi
    local -a _zld_files=()
    zb_run_records_files_v _zld_files "$_zld_root" "$_zld_sd"
    (( ${#_zld_files[@]} )) || return 0
    # The same records as the last read (the run's end right after its last
    # loop's check): its answer, no jq (ADR-065). Read by the shell, no process.
    # Every byte, NULs included (each piece apart), and never a link: the
    # view refuses both, so neither may come from the memo.
    local _zld_key="$_zld_seen|$_zld_mk"; local -a _zld_c=()
    for _zld_p in "${_zld_files[@]}"; do
        [[ -L "$_zld_p" ]] && { _zld_key=""; break; }
        mapfile -d '' _zld_c < "$_zld_p"; _zld_key+=$'\x1f'"$_zld_p"$'\x1f'"${#_zld_c[@]}"$'\x1f'"${_zld_c[*]}"
    done
    if [[ -n "$_zld_key" && "$_zld_key" == "${_ZB_LW_MEMO_KEY:-}" ]]; then
        _ZB_LW_WAITS="$_ZB_LW_MEMO_WAITS"; _ZB_LW_NOBODY="$_ZB_LW_MEMO_NOBODY"
        _ZB_LW_OPEN_N="$_ZB_LW_MEMO_OPEN"; _ZB_LW_ALL_N="$_ZB_LW_MEMO_ALL"; _ZB_LW_SAID="$_ZB_LW_MEMO_SAID"; return 0
    fi
    if ! zb_rec_done_v _zld_done _ZB_LW_WAITS _ZB_LW_NOBODY "$_zld_seen" "$_zld_mk" "${_zld_files[@]}" 2>/dev/null; then
        _ZB_LW_WAITS=""; _ZB_LW_NOBODY=""
        for _zld_p in "${_zld_files[@]}"; do
            jq -e 'type == "object"' "$_zld_p" >/dev/null 2>&1 || { _ZB_LOOP_WAITS_WHY="the records file ${_zld_p##*/} cannot be read"; return 1; }
        done
        _ZB_LOOP_WAITS_WHY="the run's records files cannot be read together"; return 1
    fi
    _ZB_LW_OPEN_N="$_ZB_REC_OPEN_N"; _ZB_LW_ALL_N="$_ZB_REC_ALL_N"; _ZB_LW_SAID="$_ZB_REC_SAID"; _ZB_LW_MEMO_SAID="$_ZB_LW_SAID"
    _ZB_LW_MEMO_KEY="$_zld_key"; _ZB_LW_MEMO_WAITS="$_ZB_LW_WAITS"; _ZB_LW_MEMO_NOBODY="$_ZB_LW_NOBODY"
    _ZB_LW_MEMO_OPEN="$_ZB_LW_OPEN_N"; _ZB_LW_MEMO_ALL="$_ZB_LW_ALL_N"
    return 0
}

# zb_loop_waits_v <var> <plugins_root> <state_dir> <stage…> — one line for each
# open record that waits on one of the <stage>s (a loop's leaf stages), "<id>
# <stage> <stage>…" naming those it waits on; empty when nothing does: the loop
# is done. Rc as _zb_lw_done's.
# _zb_lw_ids_v <var> <plugins_root> <stage…> — " <id> <id> … ": the stages by
# their manifest ids, the names the done rule uses. No process.
_zb_lw_ids_v() {
    local -n _zli="$1"; local _zli_root="$2" _zli_st _zli_m _zli_l _zli_e
    shift 2; _zli=" "
    # A map stands for the stages it lists (ADR-021 §1).
    local -a _zli_all=() _zli_el=()
    for _zli_st in "$@"; do
        _zli_e="_TPL_MAP_ELEMENTS_${_zli_st//-/_}"
        if [[ -n "${!_zli_e:-}" ]]; then IFS=, read -r -a _zli_el <<< "${!_zli_e}"; _zli_all+=("${_zli_el[@]}")
        else _zli_all+=("$_zli_st"); fi
    done
    for _zli_st in ${_zli_all[@]+"${_zli_all[@]}"}; do
        _zli_m=""; _inputs_stage_manifest_v _zli_m "$_zli_st" "$_zli_root" 2>/dev/null || continue
        while IFS= read -r _zli_l || [[ -n "$_zli_l" ]]; do
            [[ "$_zli_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _zli+="${BASH_REMATCH[1]} "; break; }
        done < "$_zli_m"
    done
}
zb_loop_waits_v() {
    local -n _zlw="$1"; local _zlw_root="$2" _zlw_sd="$3" _zlw_l _zlw_w _zlw_hit
    shift 3
    _zlw=""
    _zb_lw_done "$_zlw_root" "$_zlw_sd" || return 1
    [[ -n "$_ZB_LW_WAITS" ]] || return 0
    local _zlw_ids; _zb_lw_ids_v _zlw_ids "$_zlw_root" "$@"
    while IFS= read -r _zlw_l; do
        [[ -n "$_zlw_l" ]] || continue
        _zlw_hit=""
        for _zlw_w in ${_zlw_l#* }; do [[ "$_zlw_ids" == *" $_zlw_w "* ]] && _zlw_hit+=" $_zlw_w"; done
        [[ -n "$_zlw_hit" ]] && _zlw+="${_zlw:+$'\n'}${_zlw_l%% *}$_zlw_hit"
    done <<< "$_ZB_LW_WAITS"
    return 0
}

# zb_run_records_count_v <var> <plugins_root> <state_dir> — "<open> of <all>
# records open" (audit C4: what a banner or a running row counts, never a
# verdict); empty when the run keeps none. Rc as _zb_lw_done's.
zb_run_records_count_v() {
    local -n _zrc="$1"; _zrc=""
    _zb_lw_done "$2" "$3" || return 1
    (( _ZB_LW_ALL_N > 0 )) && _zrc="$_ZB_LW_OPEN_N of $_ZB_LW_ALL_N records open"
    return 0
}

# zb_run_open_v <var> <plugins_root> <state_dir> — what is open at the run's
# end, a line each: "<id> waits on <stage>, <stage>", or for a finding no stage
# of the run can take, "<id> needs <kind> or <kind>, which no stage in this run
# creates". Empty: every record is done. Rc as _zb_lw_done's.
zb_run_open_v() {
    local -n _zro="$1"; local _zro_l _zro_w
    _zro=""
    _zb_lw_done "$2" "$3" || return 1
    while IFS= read -r _zro_l; do
        [[ -n "$_zro_l" ]] || continue
        _zro_w="${_zro_l#* }"
        _zro+="${_zro:+$'\n'}${_zro_l%% *} waits on ${_zro_w// /, }"
    done <<< "$_ZB_LW_WAITS"
    while IFS= read -r _zro_l; do
        [[ -n "$_zro_l" ]] || continue
        _zro_w="${_zro_l#* }"
        _zro+="${_zro:+$'\n'}${_zro_l%% *} needs ${_zro_w//,/ or }, and no stage in this run will change it"
    done <<< "$_ZB_LW_NOBODY"
    return 0
}

# zb_stops_run_id <stage id> — rc 0 when that stage's stage file says
# stops_run (audit C3, ADR-077): what still waits on it after its turn only the
# issue's author can fix. Read from the run's makers ("!<stage id>").
zb_stops_run_id() {
    local _zsi_mk=""
    zb_records_makers_run_v _zsi_mk 2>/dev/null || return 1
    [[ " $_zsi_mk " == *" !$1 "* ]]
}
# zb_stage_stops_run <plugins_root> <stage> — the same, for a template stage.
zb_stage_stops_run() {
    local _zsr_ids _zsr_i
    [[ " ${ZBUILD_RECORDS_MAKERS-! }" == *" !"* ]] || return 1   # none in the run: no manifest read
    _zb_lw_ids_v _zsr_ids "$1" "$2"
    for _zsr_i in $_zsr_ids; do zb_stops_run_id "$_zsr_i" && return 0; done
    return 1
}

# zb_stage_failed <plugins_root> <state_dir> <status> <verdict> <stage…> — rc 0
# when the stage failed (audit C2, decided with the user 2026-12-12): it broke
# — it did not finish (<status> not complete) or its output could not be used
# (<verdict> error, the verdict reader's one word for it) — or something open waits
# on it, or on a stage in it when it is a loop. Its pass or fail is never
# read. Why in _ZB_STAGE_FAILED_WHY; rc 1, empty, when it did not fail. One
# rule for requires:, a stage outside any loop and stop_run_on_fail.
zb_stage_failed() {
    local _zsf_root="$1" _zsf_sd="$2" _zsf_st="$3" _zsf_v="$4" _zsf_s _zsf_w=""
    shift 4
    _ZB_STAGE_FAILED_WHY=""
    if [[ "$_zsf_st" != complete ]]; then
        _ZB_STAGE_FAILED_WHY="it did not finish${_zsf_st:+ ($_zsf_st)}"; return 0
    fi
    if [[ "$_zsf_v" == error ]]; then
        _ZB_STAGE_FAILED_WHY="its output could not be used ($_zsf_v)"; return 0
    fi
    local -a _zsf_leaves=()
    for _zsf_s in "$@"; do
        local -a _zsf_l=()
        declare -F _tpl_flow_leaves_v >/dev/null 2>&1 && _tpl_flow_leaves_v _zsf_l "$_zsf_s"
        (( ${#_zsf_l[@]} )) && _zsf_leaves+=("${_zsf_l[@]}") || _zsf_leaves+=("$_zsf_s")
    done
    if ! zb_loop_waits_v _zsf_w "$_zsf_root" "$_zsf_sd" "${_zsf_leaves[@]}"; then
        _ZB_STAGE_FAILED_WHY="${_ZB_LOOP_WAITS_WHY:-its records cannot be read}"; return 0
    fi
    [[ -n "$_zsf_w" ]] || return 1
    _ZB_STAGE_FAILED_WHY="still waiting on it: ${_zsf_w//$'\n'/; }"
    return 0
}

# zb_stages_failed_v <var> <plugins_root> <state_dir> <stage> <status> <verdict>
# [<stage> <status> <verdict>…] — zb_stage_failed for several stages, the
# records read once (each read is every records file): a line "<stage> <why>"
# for each that failed; empty when none did. A gate asks about many stages.
zb_stages_failed_v() {
    local -n _zsv="$1"; local _zsv_root="$2" _zsv_sd="$3" _zsv_w="" _zsv_ok=1 _zsv_s _zsv_t _zsv_line _zsv_hit _i
    shift 3; _zsv=""
    local -a _zsv_q=("$@") _zsv_all=() _zsv_l=(); local -A _zsv_lv=()
    for (( _i = 0; _i + 2 < ${#_zsv_q[@]}; _i += 3 )); do
        [[ "${_zsv_q[_i+1]}" == complete && "${_zsv_q[_i+2]}" != error ]] || continue
        _zsv_s="${_zsv_q[_i]}"; _zsv_l=()
        declare -F _tpl_flow_leaves_v >/dev/null 2>&1 && _tpl_flow_leaves_v _zsv_l "$_zsv_s"
        (( ${#_zsv_l[@]} )) || _zsv_l=("$_zsv_s")
        _zb_lw_ids_v "_zsv_lv[$_zsv_s]" "$_zsv_root" "${_zsv_l[@]}"; _zsv_all+=("${_zsv_l[@]}")
    done
    (( ${#_zsv_all[@]} == 0 )) || zb_loop_waits_v _zsv_w "$_zsv_root" "$_zsv_sd" "${_zsv_all[@]}" || _zsv_ok=0
    for (( _i = 0; _i + 2 < ${#_zsv_q[@]}; _i += 3 )); do
        _zsv_s="${_zsv_q[_i]}"; _zsv_hit=""
        if [[ "${_zsv_q[_i+1]}" != complete ]]; then _zsv_hit="it did not finish${_zsv_q[_i+1]:+ (${_zsv_q[_i+1]})}"
        elif [[ "${_zsv_q[_i+2]}" == error ]]; then _zsv_hit="its output could not be used (error)"
        elif (( ! _zsv_ok )); then _zsv_hit="${_ZB_LOOP_WAITS_WHY:-its records cannot be read}"
        else
            # A waiting record's line, cut to the stages (manifest ids) that are this one's.
            while IFS= read -r _zsv_line; do
                [[ -n "$_zsv_line" ]] || continue
                local _zsv_m=""
                for _zsv_t in ${_zsv_line#* }; do [[ "${_zsv_lv[$_zsv_s]}" == *" $_zsv_t "* ]] && _zsv_m+=" $_zsv_t"; done
                [[ -z "$_zsv_m" ]] || _zsv_hit+="${_zsv_hit:+; }${_zsv_line%% *}$_zsv_m"
            done <<< "$_zsv_w"
            [[ -z "$_zsv_hit" ]] || _zsv_hit="still waiting on it: $_zsv_hit"
        fi
        [[ -z "$_zsv_hit" ]] || _zsv+="${_zsv:+$'\n'}$_zsv_s $_zsv_hit"
    done
    return 0
}
