#!/usr/bin/env bash
# scripts/lib/quote-places.sh — the places a quote may name, the engine's
# closed list (config/quote-places.txt, ADR-077 §9), read once a shell with no
# process; and the words the prompt and every refusal show for each.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_QUOTE_PLACES_LOADED:-}" ]] && return 0
_ZB_QUOTE_PLACES_LOADED=1

declare -gA _ZB_QP_IN=() _ZB_QP_MATCH=() _ZB_QP_FILES=() _ZB_QP_SAYS=() _ZB_QP_NARROW=() _ZB_QP_HOW=()
_ZB_QP_ALL=""

# zb_quote_places_load — the list into _ZB_QP_*: where each place looks, how it
# matches, the files it holds, what the prompt shows after its label, and each
# narrowing's words and how it narrows (+, or the files it keeps) under
# <place>.<narrowing>. rc 1 when the list is unreadable.
zb_quote_places_load() {
    [[ -n "$_ZB_QP_ALL" ]] && return 0
    local _f="${ZB_QUOTE_PLACES_FILE:-${BASH_SOURCE[0]%/*}/../../config/quote-places.txt}" _p _in _m _fl _nw _says _n
    [[ -r "$_f" ]] || return 1
    while IFS=$'\t' read -r _p _in _m _fl _nw _says || [[ -n "$_p" ]]; do
        [[ -z "$_p" || "$_p" == \#* ]] && continue
        _ZB_QP_IN[$_p]="$_in" _ZB_QP_MATCH[$_p]="$_m" _ZB_QP_FILES[$_p]="$_fl" _ZB_QP_SAYS[$_p]="$_says"
        _ZB_QP_ALL+="${_ZB_QP_ALL:+ }$_p"
        [[ "$_nw" == - ]] && continue
        while [[ -n "$_nw" ]]; do
            _n="${_nw%%;*}"; _ZB_QP_NARROW[$_p.${_n%%:*}]="${_n#*:*:}"
            _n="${_n#*:}"; _ZB_QP_HOW[$_p.${_nw%%:*}]="${_n%%:*}"
            [[ "$_nw" == *\;* ]] && _nw="${_nw#*;}" || _nw=""
        done
    done < "$_f"
    [[ -n "$_ZB_QP_ALL" ]]
}

# zb_quote_place_problem_v <var> <entry> — empty when <entry> (place, or
# place.narrowing) is one the engine has; else what is wrong with it.
zb_quote_place_problem_v() {
    local -n _zqpp="$1"; local _e="$2"
    _zqpp=""
    zb_quote_places_load || { _zqpp="the engine's list of places (config/quote-places.txt) cannot be read"; return 0; }
    if [[ -z "${_ZB_QP_IN[${_e%%.*}]+x}" ]]; then
        _zqpp="${_e%%.*} is no place a quote may name; the places are ${_ZB_QP_ALL// /, }"
    elif [[ "$_e" == *.* && -z "${_ZB_QP_NARROW[$_e]+x}" ]]; then
        _zqpp="${_e%%.*} has no narrowing ${_e#*.}"
    fi
}

# zb_quote_place_says_v <var> <entry> — what the prompt shows for <entry>, and
# every refusal names: `code: <file> | <a line this change added>`.
zb_quote_place_says_v() {
    local -n _zqps="$1"; local _zqps_p="${2%%.*}" _zqps_s
    zb_quote_places_load
    _zqps_s="${_ZB_QP_SAYS[$_zqps_p]:-<words>}"
    [[ "$2" == *.* && -n "${_ZB_QP_NARROW[$2]:-}" ]] && _zqps_s="${_zqps_s%<*}<${_ZB_QP_NARROW[$2]}>"
    _zqps="$_zqps_p: $_zqps_s"
}

# zb_quote_places_say_v <var> <entries> — each of <entries>' forms, joined "; or ".
zb_quote_places_say_v() {
    local -n _zqpl="$1"; local _zqpl_e _zqpl_s
    _zqpl=""
    for _zqpl_e in $2; do zb_quote_place_says_v _zqpl_s "$_zqpl_e"; _zqpl+="${_zqpl:+; or }$_zqpl_s"; done
}
