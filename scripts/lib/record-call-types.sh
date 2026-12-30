#!/usr/bin/env bash
# scripts/lib/record-call-types.sh — which of a stage's record types each of
# its calls writes, from one list in its stage file (ADR-067 §5): a type's
# `calls: [call, …]`; `[]` when only the stage's code writes it; none, every
# call. The prompt shows a call only the types it writes
# (zb_call_types_text_v, in the composer), and the one take every stage goes
# through refuses any other type a reply gives (zb_rec_call_types_hold), in one
# refusal. Both read the same list, so they cannot disagree. A type the stage's
# hold fills in is its code's, never the reply's, and is not judged here.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_REC_CALL_TYPES_LOADED:-}" ]] && return 0
_ZB_REC_CALL_TYPES_LOADED=1

# <by>|<kind>.<type>: " <call> … " or * (every call); <by>|: 1 when a type
# names its calls; <by>|kinds: the kinds it declares types of. Once a shell.
declare -gA _ZB_CT=()

_zb_ct_load() {
    [[ -n "${_ZB_CT[$1|]+x}" ]] && return 0
    local _m="" _f _k; local -A _d=()
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-index.sh"
    declare -F zb_manifest_records_decl_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/manifest-records.sh"
    _inputs_stage_manifest_v _m "$1" 2>/dev/null && zb_manifest_records_decl_v _d "$_m"
    _ZB_CT[$1|]="" _ZB_CT[$1|kinds]=""
    for _f in "${!_d[@]}"; do
        [[ "$_f" =~ ^type\.([a-z0-9-]+)\.([a-z0-9-]+)\.description$ ]] || continue
        _k="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"
        [[ " ${_ZB_CT[$1|kinds]} " == *" ${BASH_REMATCH[1]} "* ]] || _ZB_CT[$1|kinds]+=" ${BASH_REMATCH[1]}"
        if [[ -n "${_d[type.$_k.calls]+x}" ]]; then _ZB_CT[$1|$_k]=" ${_d[type.$_k.calls]} "; _ZB_CT[$1|]=1
        else _ZB_CT[$1|$_k]="*"; fi
    done
    return 0
}

# zb_call_type_ok <by> <kind> <type> <call> — rc 0 when <by> declares the type
# and <call> writes it.
zb_call_type_ok() {
    _zb_ct_load "$1"
    local _v="${_ZB_CT[$1|$2.$3]:-}"
    [[ "$_v" == "*" || "$_v" == *" $4 "* ]]
}

# zb_call_types_list_v <var> <by> <kind> <call> — the types of <kind> the call
# writes, as a reader says them: "a, b or c".
zb_call_types_list_v() {
    local -n _zctl="$1"; local _f _t; local -a _ts=()
    _zctl=""; _zb_ct_load "$2"
    for _f in "${!_ZB_CT[@]}"; do
        [[ "$_f" == "$2|$3."* ]] || continue
        _t="${_f#"$2|$3."}"; zb_call_type_ok "$2" "$3" "$_t" "$4" && _ts+=("$_t")
    done
    (( ${#_ts[@]} )) || return 0
    IFS=$'\n' read -r -d '' -a _ts < <(printf '%s\n' "${_ts[@]}" | LC_ALL=C sort) || true
    for _t in "${_ts[@]}"; do _zctl+="${_zctl:+, }$_t"; done
    (( ${#_ts[@]} > 1 )) && _zctl="${_zctl%, *} or ${_zctl##*, }"
    return 0
}

# zb_stage_hold_v <var> <by> <call> — the hold the stage file names for the
# call (holds:, ADR-054 §1), its file loaded when its function is not yet:
# the one place a stage's hold is named. rc 1 when it names none.
zb_stage_hold_v() {
    local -n _zsh="$1"; local _m="" _l _in=""; _zsh=""
    [[ "$3" =~ ^[a-z][a-z0-9-]*$ ]] || return 1   # a call's name, as stage files write it: matched as itself below
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-index.sh"
    _inputs_stage_manifest_v _m "$2" 2>/dev/null || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" == "holds:" ]]; then _in=1
        elif [[ -n "$_in" && "$_l" =~ ^\ \ $3:\ +([^ ]+)\ +([A-Za-z_]+) ]]; then
            local _hf="${BASH_REMATCH[1]}" _hn="${BASH_REMATCH[2]}"
            declare -F "$_hn" >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../$_hf" || return 1
            declare -F "$_hn" >/dev/null 2>&1 || return 1
            _zsh="$_hn"; return 0
        elif [[ -n "$_in" && "$_l" =~ ^[^\ #] ]]; then break; fi
    done < "$_m"
    return 1
}

# zb_call_sole_types_v <var> <by> — JSON {kind: type} of each kind the call
# (ZBUILD_ROUTE_CALL) writes in one type only: a record of it that names no
# type is of that one, nothing assumed; with more than one it is refused.
zb_call_sole_types_v() {
    local -n _zcs="$1"; local _k _f _t _n _one _j="" _c="${ZBUILD_ROUTE_CALL:-main}"; _zcs="{}"
    [[ -n "$2" ]] || return 0
    _zb_ct_load "$2"
    for _k in ${_ZB_CT[$2|kinds]}; do
        _n=0 _one=""
        for _f in "${!_ZB_CT[@]}"; do
            [[ "$_f" == "$2|$_k."* ]] || continue
            _t="${_f#"$2|$_k."}"; zb_call_type_ok "$2" "$_k" "$_t" "$_c" && { _n=$((_n + 1)); _one="$_t"; }
        done
        (( _n == 1 )) && _j+="${_j:+,}\"$_k\":\"$_one\""
    done
    _zcs="{$_j}"
}

# zb_call_types_text_v <var> <text> <by> <call> — <text> (Records) without the
# lines that describe a type of <by>'s that <call> does not write. As it is
# when no type of <by>'s names its calls: no work then.
zb_call_types_text_v() {
    local -n _zctt="$1"; local _tx="$2" _by="$3" _c="$4" _l _k="" _out=""
    _zctt="$_tx"
    [[ -n "$_by" && "$_tx" == *$'\n  - type '* ]] || return 0
    _zb_ct_load "$_by"; [[ -n "${_ZB_CT[$_by|]}" ]] || return 0
    while IFS= read -r _l; do
        if [[ "$_l" =~ ^-\ ([a-z-]+):\  ]]; then _k="${BASH_REMATCH[1]}"
        elif [[ "$_l" =~ ^\ \ -\ type\ ([a-z0-9-]+): && -n "${_ZB_CT[$_by|$_k.${BASH_REMATCH[1]}]+x}" ]] \
            && ! zb_call_type_ok "$_by" "$_k" "${BASH_REMATCH[1]}" "$_c"; then continue; fi
        _out+="$_l"$'\n'
    done <<< "$_tx"
    [[ "$_tx" == *$'\n' ]] || _out="${_out%$'\n'}"
    _zctt="$_out"
}

# zb_rec_call_types_hold <probs-var> <n-var> <by> — each new record the reader
# read (_ZB_REC_REPLY_NEWT) whose type its call (ZBUILD_ROUTE_CALL) does not
# write for its own kind costs its line: a problem on it, named with the types
# the call writes, and <n-var> set to 1. No type is assumed: a finding with
# none is refused the same way. No process of its own.
zb_rec_call_types_hold() {
    local -n _zcp="$1" _zcn="$2"; local _by="$3" _c="${ZBUILD_ROUTE_CALL:-main}" _e _l _cd _k _t _f _al _w
    [[ -n "${_ZB_REC_REPLY_NEWT:-}" ]] || return 0
    _zb_ct_load "$_by"
    while IFS=$'\x1f' read -r -d $'\x1e' _l _cd _k _t _f; do
        if [[ -z "$_t" ]]; then [[ -n "$_f" ]] || continue
        else zb_call_type_ok "$_by" "$_k" "$_t" "$_c" && continue; fi
        zb_call_types_list_v _al "$_by" "$_k" "$_c"
        if [[ -n "$_al" ]]; then _w="a $_k of yours here is of type $_al"; else _w="you write no $_k with a type here"; fi
        if [[ -z "$_t" ]]; then _e="names no type"; else _e="is of type $_t, which you do not write here"; fi
        _zcp+="${_zcp:+$'\n'}line $_l: $_cd $_e: $_w"; _zcn=1
    done <<< "$_ZB_REC_REPLY_NEWT"$'\x1e'
    return 0
}
