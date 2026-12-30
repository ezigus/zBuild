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

# zb_rec_call_types_hold <probs-var> <n-var> <ops> <by> — a new record whose
# type the reply gives and the call (ZBUILD_ROUTE_CALL) does not write costs
# its line: a problem on it, named with the types the call writes, and <n-var>
# set to 1. No process unless the reply names a type the call writes under no
# kind; then one jq finds each record that does.
zb_rec_call_types_hold() {
    local -n _zcp="$1" _zcn="$2"; local _ops="$3" _by="$4" _c="${ZBUILD_ROUTE_CALL:-main}" _r _t _k _ok _l _cd _al _w
    [[ "$_ops" == *'"type":"'* ]] || return 0
    _zb_ct_load "$_by"
    _r="$_ops" _ok=1
    while [[ "$_r" == *'"type":"'* && -n "$_ok" ]]; do
        _r="${_r#*'"type":"'}"; _t="${_r%%\"*}"; _ok=""
        for _k in ${_ZB_CT[$_by|kinds]}; do zb_call_type_ok "$_by" "$_k" "$_t" "$_c" && { _ok=1; break; }; done
    done
    [[ -n "$_ok" ]] && return 0
    _r="$(jq -r '.[] | select(.op == "new" and (.fields.type | type) == "string")
        | [(.line // "?" | tostring), (.code // .id // ""), (.kind // ""), .fields.type] | map(tostring | gsub("[\n\u001f]"; " ")) | join("\u001f")' <<< "$_ops" 2>/dev/null)" || return 0
    while IFS=$'\x1f' read -r _l _cd _k _t; do
        [[ -n "$_l" ]] || continue
        zb_call_type_ok "$_by" "$_k" "$_t" "$_c" && continue
        zb_call_types_list_v _al "$_by" "$_k" "$_c"
        if [[ -n "$_al" ]]; then _w="a $_k of yours here is of type $_al"; else _w="you write no $_k with a type here"; fi
        _zcp+="${_zcp:+$'\n'}line $_l: $_cd is of type $_t, which you do not write here: $_w"; _zcn=1
    done <<< "$_r"
    return 0
}
