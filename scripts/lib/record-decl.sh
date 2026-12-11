#!/usr/bin/env bash
# scripts/lib/record-decl.sh — what a stage's manifest lets it write in its
# records file (audit 2026-12-10 F6, F16/D11; ADR-077): its id prefix, the
# kinds it creates, and each type it declares with its fields, required or
# optional (`field?`). Read in this shell, no process, once per stage.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_DECL_LOADED:-}" ]] && return 0
_ZB_RECORD_DECL_LOADED=1
# shellcheck source=manifest-records.sh
source "${BASH_SOURCE[0]%/*}/manifest-records.sh"

declare -gA _ZB_REC_DECLS=()

# _zb_rec_decl_v <var> <by> <plugins_root> — <var> gets the declaration as
# JSON, {prefix, creates, types: {<kind>: {<type>: {req, opt}}}}; rc 1, <var>
# the reason, when no manifest declares <by>. A map stage's element (<id>-<el>)
# writes under its manifest's id_prefixes.<el>.
_zb_rec_decl_v() {
    local -n _zrd="$1"; local _by="$2" _root="$3" _p _el="" _m="" _l _in=0 _px="" _cr _k _t _f _req _opt _tj _kj _w
    local -a _ms=() _ws=()
    _zrd="${_ZB_REC_DECLS[$_root|$_by]:-}"
    [[ -n "$_zrd" ]] && return 0
    _p="$_by"
    while :; do
        _ms=("$_root"/*/"$_p"/manifest.yaml)
        [[ -f "${_ms[0]}" ]] && { _m="${_ms[0]}"; break; }
        [[ "$_p" == *-* ]] || break
        _p="${_p%-*}"; _el="${_by#"$_p"-}"
    done
    [[ -n "$_m" ]] || { _zrd="no manifest under $_root declares the stage $_by"; return 1; }
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ -z "$_el" && "$_l" =~ ^id_prefix:[[:space:]]*\"?([A-Z]{2})\"? ]]; then _px="${BASH_REMATCH[1]}"; fi
        if [[ "$_l" == "id_prefixes:"* ]]; then _in=1; continue; fi
        (( _in )) || continue
        [[ "$_l" =~ ^[[:space:]] ]] || { _in=0; continue; }
        [[ -n "$_el" && "$_l" =~ ^[[:space:]]+${_el}:[[:space:]]*\"?([A-Z]{2})\"? ]] && _px="${BASH_REMATCH[1]}"
    done < "$_m"
    [[ -n "$_px" ]] || { _zrd="${_m} declares no id prefix for $_by"; return 1; }
    zb_manifest_records_v _cr "$_m" creates
    local -A _d=()
    zb_manifest_records_decl_v _d "$_m"
    _kj=""
    for _k in $_cr; do
        _tj=""
        for _f in "${!_d[@]}"; do
            [[ "$_f" =~ ^type\.${_k}\.([a-z0-9-]+)\.fields$ ]] || continue
            _t="${BASH_REMATCH[1]}"; _req=""; _opt=""
            read -r -a _ws <<< "${_d[$_f]}"
            for _w in ${_ws[@]+"${_ws[@]}"}; do
                if [[ "$_w" == *\? ]]; then _opt+="${_opt:+,}\"${_w%\?}\""; else _req+="${_req:+,}\"$_w\""; fi
            done
            _tj+="${_tj:+,}\"$_t\":{\"req\":[$_req],\"opt\":[$_opt]}"
        done
        _kj+="${_kj:+,}\"$_k\":{$_tj}"
    done
    _cr="${_cr// /\",\"}"
    _zrd="{\"prefix\":\"$_px\",\"creates\":[${_cr:+\"$_cr\"}],\"types\":{$_kj}}"
    _ZB_REC_DECLS[$_root|$_by]="$_zrd"
}
