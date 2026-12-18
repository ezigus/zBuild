#!/usr/bin/env bash
# scripts/lib/stage-requires.sh — a stage runs only when the earlier stages it
# requires passed (#2611, ADR-021 §2). The template names them (`requires:`,
# template_stage_requires); the runner asks stage_requires_gate before each
# top-level unit. A stage whose requires were met is told so
# (ZBUILD_STAGE_REQUIRES_MET=yes): pr-open and merge refuse without it, so a PR
# never opens on a run that did not pass what its template asks (ADR-054).
#
# Sourced library: no set -euo pipefail.
[[ -n "${_ZBUILD_STAGE_REQUIRES_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_REQUIRES_LOADED=1
# The state writers' memo (state_helpers.sh), read here; declared when this
# library is loaded without them (the loop, D-3), contents kept when it is not.
declare -gA _ZB_STATE_MEMO

# The repo root, without a process (ADR-065), made absolute.
# Spelled as the runner spells it, so the plugins root keys the same memos.
_ZB_SRQ_ROOT="${BASH_SOURCE[0]}"; [[ "$_ZB_SRQ_ROOT" == /* ]] || _ZB_SRQ_ROOT="$PWD/$_ZB_SRQ_ROOT"
_ZB_SRQ_ROOT="${_ZB_SRQ_ROOT%/scripts/lib/*}"
# The records rule (loop-waits.sh) loads when first asked, never at source time:
# it sources the event bus, which the runner must source only after it has
# seen whether the events location was pinned (#887).
_srq_load() { declare -F zb_stage_failed >/dev/null 2>&1 || source "$_ZB_SRQ_ROOT/core/pipeline/loop-waits.sh"; }

# stage_requires_gate <state_file> <stage> — rc 0 when no stage <stage>
# requires failed, exporting ZBUILD_STAGE_REQUIRES_MET=yes when it requires
# any; rc 1 when one did, with _STAGE_REQUIRES_UNMET naming each
# (space-separated) and _STAGE_REQUIRES_WHY saying why ("<stage>: <why>; …").
# Failed is the one rule (zb_stage_failed, audit C2): it broke, or something
# open waits on it — never its pass or fail. A stage that requires nothing is
# never told it was met.
_STAGE_REQUIRES_UNMET=""; _STAGE_REQUIRES_WHY=""
# _stage_requires_unmet_v <var> <state_file> <names> — those of <names> that
# failed, why in _STAGE_REQUIRES_WHY; fail closed: no state, or one jq cannot
# read, meets nothing.
_stage_requires_unmet_v() {
    local -n _sru="$1"; local _n _st _vd _ask="" _row _sd="." _root="${ZBUILD_PLUGINS_ROOT:-$_ZB_SRQ_ROOT/plugins}"
    local -A _sts=() _vds=()
    _sru=""; _STAGE_REQUIRES_WHY=""; _srq_load
    [[ "$2" == */* ]] && _sd="${2%/*}"
    # A unit this shell recorded is read from memory (_ZB_STATE_MEMO, the state
    # writers'); only the rest are read from the file, in one jq.
    for _n in $3; do
        if [[ -n "${_ZB_STATE_MEMO["$2|$_n|s"]+x}" ]]; then
            _sts[$_n]="${_ZB_STATE_MEMO["$2|$_n|s"]}"; _vds[$_n]="${_ZB_STATE_MEMO["$2|$_n|v"]:-pass}"
        else _ask+="$_n "; fi
    done
    if [[ -n "$_ask" ]]; then
        local _rows=""
        if [[ -s "$2" ]] && _rows="$(jq -r --arg n "$_ask" '. as $s | ($n | split(" ") | map(select(length > 0)))[]
            | "\(.)\u001f\((($s.stage_statuses // {})[.] // ""))\u001f\((($s.stage_verdicts // {})[.] // "pass"))"' "$2" 2>/dev/null)"; then
            # A separator that is not whitespace: read keeps an empty status.
            while IFS=$'\x1f' read -r _n _st _vd; do [[ -n "$_n" ]] && { _sts[$_n]="$_st"; _vds[$_n]="$_vd"; }; done <<< "$_rows"
        fi
    fi
    # Every name in one ask: the records are read once (the performance review).
    local -a _q=(); local _fl=""
    for _n in $3; do
        if [[ -z "${_sts[$_n]+x}" ]]; then _sru+="${_sru:+ }$_n"; _STAGE_REQUIRES_WHY+="${_STAGE_REQUIRES_WHY:+; }$_n: its state cannot be read"
        else _q+=("$_n" "${_sts[$_n]}" "${_vds[$_n]}"); fi
    done
    (( ${#_q[@]} == 0 )) || zb_stages_failed_v _fl "$_root" "$_sd" "${_q[@]}"
    while IFS= read -r _row; do
        [[ -n "$_row" ]] || continue
        _sru+="${_sru:+ }${_row%% *}"; _STAGE_REQUIRES_WHY+="${_STAGE_REQUIRES_WHY:+; }${_row%% *}: ${_row#* }"
    done <<< "$_fl"
    return 0
}
# stage_resume_done <state_file> <unit> — rc 0 when resume passes over <unit>:
# it did not fail by the one rule (audit D4) — complete, its output usable,
# nothing waiting on it — never its saved status alone.
stage_resume_done() {
    local _srd=""
    _stage_requires_unmet_v _srd "$1" "$2"
    [[ -z "$_srd" ]]
}
stage_requires_gate() {
    local sf="$1" names v="_TPL_STAGE_REQUIRES_${2//-/_}"
    unset ZBUILD_STAGE_REQUIRES_MET
    _STAGE_REQUIRES_UNMET=""
    names="${!v:-}"   # template_stage_requires, without a process per unit
    local all="_TPL_REQUIRES_ALL_${2//-/_}" open=""
    [[ -n "${names// /}" || -n "${!all:-}" ]] || return 0
    _stage_requires_unmet_v _STAGE_REQUIRES_UNMET "$sf" "$names"
    # `requires: all` (audit C2): nothing open in the run either — a finding no
    # stage of the run can take waits on no stage, and still holds it.
    if [[ -n "${!all:-}" ]]; then
        _srq_load
        local sd="."; [[ "$sf" == */* ]] && sd="${sf%/*}"
        zb_run_open_v open "${ZBUILD_PLUGINS_ROOT:-$_ZB_SRQ_ROOT/plugins}" "$sd" || open="${_ZB_LOOP_WAITS_WHY:-the records of the run cannot be read}"
        [[ -z "$open" ]] || { _STAGE_REQUIRES_UNMET+="${_STAGE_REQUIRES_UNMET:+ }all"; _STAGE_REQUIRES_WHY+="${_STAGE_REQUIRES_WHY:+; }open in the run: ${open//$'\n'/; }"; }
    fi
    [[ -z "$_STAGE_REQUIRES_UNMET" ]] || return 1
    export ZBUILD_STAGE_REQUIRES_MET=yes
    return 0
}

# stage_requires_ahead <state_file> <next_index> — rc 1 when a unit from
# <next_index> on (in _TPL_DISPATCH_UNITS) requires a unit that has already run
# and did not pass: the run ends now, not after every unit between has run
# (#2611 review). _STAGE_REQUIRES_HELD names that unit, _STAGE_REQUIRES_UNMET
# what it requires. One jq per unit whose requires include a unit that ran.
_STAGE_REQUIRES_HELD=""
stage_requires_ahead() {
    local sf="$1" from="${2:-0}" j id v n done=" " ask
    _STAGE_REQUIRES_HELD=""; _STAGE_REQUIRES_UNMET=""
    for (( j = 0; j < from && j < ${#_TPL_DISPATCH_UNITS[@]}; j++ )); do done+="${_TPL_DISPATCH_UNITS[j]#*:} "; done
    [[ "$done" != " " ]] || return 0
    for (( j = from; j < ${#_TPL_DISPATCH_UNITS[@]}; j++ )); do
        id="${_TPL_DISPATCH_UNITS[j]#*:}"; v="_TPL_STAGE_REQUIRES_${id//-/_}"; ask=""
        for n in ${!v:-}; do [[ "$done" == *" $n "* ]] && ask+="$n "; done
        [[ -n "$ask" ]] || continue
        _stage_requires_unmet_v _STAGE_REQUIRES_UNMET "$sf" "${ask% }"
        if [[ -n "$_STAGE_REQUIRES_UNMET" ]]; then _STAGE_REQUIRES_HELD="$id"; return 1; fi
    done
    return 0
}
