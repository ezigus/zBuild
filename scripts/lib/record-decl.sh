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
# JSON, {prefix, creates, types: {<kind>: {<type>: {req, opt, new}}}}; rc 1, <var>
# the reason, when no stage file declares <by> (ADR-054: <stages root>/<by>.yaml).
_zb_rec_decl_v() {
    local -n _zrd="$1"; local _by="$2" _root="$3" _m="" _l _px="" _cr _k _t _f _req _opt _new _tj _kj _w
    local -a _ws=()
    _zrd="${_ZB_REC_DECLS[$_root|$_by]:-}"
    [[ -n "$_zrd" ]] && return 0
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-index.sh"
    _inputs_stage_manifest_v _m "$_by" || { _zrd="no file under config/stages declares $_by"; return 1; }
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ "$_l" =~ ^id_prefix:[[:space:]]*\"?([A-Z]{2})\"? ]] && { _px="${BASH_REMATCH[1]}"; break; }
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
            _t="${BASH_REMATCH[1]}"; _req=""; _opt=""; _new=""
            read -r -a _ws <<< "${_d[$_f]}"
            for _w in ${_ws[@]+"${_ws[@]}"}; do
                # field! is required of each record made new; one written before still holds.
                if [[ "$_w" == *\? ]]; then _opt+="${_opt:+,}\"${_w%\?}\""
                elif [[ "$_w" == *! ]]; then _new+="${_new:+,}\"${_w%!}\""
                else _req+="${_req:+,}\"$_w\""; fi
            done
            _tj+="${_tj:+,}\"$_t\":{\"req\":[$_req],\"opt\":[$_opt],\"new\":[$_new]}"
        done
        _kj+="${_kj:+,}\"$_k\":{$_tj}"
    done
    _cr="${_cr// /\",\"}"
    _zrd="{\"prefix\":\"$_px\",\"creates\":[${_cr:+\"$_cr\"}],\"types\":{$_kj}}"
    _ZB_REC_DECLS[$_root|$_by]="$_zrd"
}
