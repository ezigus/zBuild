#!/usr/bin/env bash
# scripts/lib/record-rules.sh — where each record kind's rules are (ADR-077 §2):
# the engine's one kind, finding, in config/records; every other kind beside the
# stage file of the stage that makes it, which names the file, relative to
# itself (records: kinds: <kind>: rules: <stage>/<kind>.json), in its own
# folder. Each file is named for its kind. Read by the shell, with no process.
# Where they are read from, first match: a folder a test hands
# (ZBUILD_RECORD_RULES); a snapshot of the libraries' own records/ beside this
# file (ADR-057 §1); else config/records and the stages root's stage files.
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZB_RECORD_RULES_LOADED:-}" ]] && return 0
_ZB_RECORD_RULES_LOADED=1
_ZB_RR_LIB="${BASH_SOURCE[0]%/*}"
[[ "$_ZB_RR_LIB" == /* ]] || _ZB_RR_LIB="$PWD/$_ZB_RR_LIB"

# A ref the stage-file check refuses is skipped here (zb_manifest_records_check).
zb_record_rules_files_v() {
    local -n _zrf="$1"; local _sd="${2:-}" _rd="${3:-}" _f _m _k _p _id _cr _t; local -A _seen=() _dv=()
    _zrf=()
    if [[ -z "$_rd" ]]; then
        if [[ -n "${ZBUILD_RECORD_RULES:-}" ]]; then _rd="$ZBUILD_RECORD_RULES"; _sd=""
        elif [[ -d "$_ZB_RR_LIB/records" ]]; then _rd="$_ZB_RR_LIB/records"; _sd=""
        else
            _rd="$_ZB_RR_LIB/../../config/records"
            declare -F zb_stages_root_v >/dev/null 2>&1 || source "$_ZB_RR_LIB/stages-root.sh"
            zb_stages_root_v _sd
        fi
    fi
    for _f in "$_rd"/*.json; do
        [[ -f "$_f" ]] || continue
        _k="${_f##*/}"; _seen[${_k%.json}]=1; _zrf+=("$_f")
    done
    [[ -n "$_sd" ]] || return 0
    declare -F zb_manifest_records_decl_v >/dev/null 2>&1 || source "$_ZB_RR_LIB/manifest-records.sh"
    for _m in "$_sd"/*.yaml; do
        [[ -f "$_m" ]] || continue
        # Parsed only when it names rules at all: most stage files do not.
        _t=""; IFS= read -r -d '' _t < "$_m" || true
        [[ "$_t" == *"rules:"* ]] || continue
        _dv=(); zb_manifest_records_decl_v _dv "$_m" || continue
        _id="${_m##*/}"; _id="${_id%.yaml}"; _cr=""; zb_manifest_records_v _cr "$_m" creates
        for _k in "${!_dv[@]}"; do
            [[ "$_k" =~ ^kind\.([a-z-]+)\.rules$ ]] || continue
            _p="${_dv[$_k]}"; _k="${BASH_REMATCH[1]}"
            # Only the stage that creates the kind defines it, in its own folder.
            [[ -z "${_seen[$_k]:-}" && " $_cr " == *" $_k "* && "$_p" == "$_id/"* && "/$_p/" != *"/../"* \
                && "${_p##*/}" == "$_k.json" && -f "$_sd/$_p" ]] || continue
            _seen[$_k]=1; _zrf+=("$_sd/$_p")
        done
    done
    return 0
}
