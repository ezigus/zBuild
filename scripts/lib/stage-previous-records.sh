#!/usr/bin/env bash
# scripts/lib/stage-previous-records.sh — the records a stage is shown in
# Previous work (#2677, ADR-077, ADR-067 §8): those of the kinds its manifest
# sees (records: sees:), from each earlier stage's records file (an output of
# type records.json@2), one line each. Split from stage-previous-work.sh, which
# is near 500 lines.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_SP_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_SP_RECORDS_LOADED=1
# shellcheck source=./manifest-records.sh
source "${BASH_SOURCE[0]%/*}/manifest-records.sh"

# _sp_records_v <out-assoc> <self-manifest> <plugins_root> <state_dir> <order-arr> <outs-assoc> <outpath-assoc> <stage>
# — <out-assoc>[stage] = the lines of that stage's records this stage is shown,
# `- <id> (opened by <stage>): <text>` (the line its answers name, until it
# moves to the reply form; decided 2026-12-04), or, when the records cannot be
# read, one line saying so and why. A record of a kind its manifest sees, and a
# finding meant for it (#2677 step 4): one it raised, or one whose targets name
# it (zb_rec_render_lines_v, from the run's makers); when the run's makers
# cannot be worked out, every finding. Nothing when no earlier stage keeps
# records. One jq for all the files.
_sp_records_v() {
    local -n _spr="$1" _spo="$5" _spout="$6" _sppath="$7"
    local _man="$2" _proot="$3" _sd="$4" _me="${8:-}" _sees="" _s _m _ids _id _p _out="" _err="" _by _l _tg _self="" _mk="" _all=0
    local -a _files=() _fst=()
    _spr=()
    zb_manifest_records_v _sees "$_man" sees 2>/dev/null || return 0
    # A finding goes to its raiser and the creators it targets: a stage that
    # sees no kind and creates none is shown nothing.
    local _cr=""; zb_manifest_records_v _cr "$_man" creates 2>/dev/null || true
    [[ -n "$_sees$_cr" ]] || return 0
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _self="${BASH_REMATCH[1]}"; break; }
    done < "$_man"
    declare -F zb_records_makers_run_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/records-seen.sh"
    zb_records_makers_run_v _mk || _all=1
    for _s in ${_spo[@]+"${_spo[@]}"}; do
        [[ -n "${_spout[$_s]:-}" ]] || continue
        _m=""; _inputs_stage_manifest_v _m "$_s" "$_proot" 2>/dev/null || continue
        zb_manifest_records_outputs_v _ids "$_m" 2>/dev/null || continue
        for _id in $_ids; do
            [[ " ${_spout[$_s]} " == *" $_id "* ]] || continue
            _p="${_sppath[$_id]:-}"; [[ -n "$_p" && "$_p" != *$'\n'* && -e "$_p" ]] || continue
            _files+=("$_p"); _fst+=("$_s")
        done
    done
    (( ${#_files[@]} )) || return 0
    declare -F zb_rec_render_lines_v >/dev/null 2>&1 || {
        # shellcheck source=./record-file.sh
        source "${BASH_SOURCE[0]%/*}/record-file.sh"
        # shellcheck source=./record-render.sh
        source "${BASH_SOURCE[0]%/*}/record-render.sh"
    }
    # One error file a stage, written over each time: two stages' prompts built
    # at once never read each other's, and none piles up.
    local _ef="$_sd/runtime/previous-records-${_me:-stage}.err"
    [[ -d "$_sd/runtime" ]] || mkdir -p "$_sd/runtime" 2>/dev/null || true
    if zb_rec_render_lines_v _out "finding $_sees" "$_mk" "${_files[@]}" 2> "$_ef"; then
        # US between the parts: never two read as one, as two tabs would be.
        while IFS=$'\x1f' read -r _by _tg _l; do
            [[ -n "$_by" ]] || continue
            # A finding (it has targets) is shown to its raiser and its targets.
            [[ -z "$_tg" || "$_all" == 1 || "$_by" == "$_self" || " $_tg " == *" $_self "* ]] || continue
            _spr[$_by]+="${_spr[$_by]:+$'\n'}$_l"
        done <<< "$_out"
    else
        IFS= read -r _err < "$_ef" || true
        for _s in "${_fst[@]}"; do _spr[$_s]="${_s}'s records could not be read: ${_err#record-file: }"; done
        # Said where people look too, not only in the prompt.
        declare -F emit_event >/dev/null 2>&1 \
            && emit_event "stage.records.unreadable" "stage=$_me" "why=${_err#record-file: }" 2>/dev/null || true
    fi
    return 0
}
