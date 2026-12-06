#!/usr/bin/env bash
# scripts/lib/records-seen.sh — the stages of a run that see each record kind
# (#2677, ADR-077): what the done rule waits on (zb_rec_done_v). Read from the
# template's stages and their manifests' records: sees:, in this shell.
#
# Sourced library: no set -euo pipefail. Needs _inputs_stage_manifest_v
# (core/plugin-registry/manifest-index.sh, loaded with input-resolve.sh).

[[ -n "${_ZBUILD_RECORDS_SEEN_LOADED:-}" ]] && return 0
_ZBUILD_RECORDS_SEEN_LOADED=1
# shellcheck source=./manifest-records.sh
source "${BASH_SOURCE[0]%/*}/manifest-records.sh"

# _zb_records_map_v <var> <sees|creates> <prefixes 0|1> <plugins_root> <stage…>
# — "kind:id,id kind:id": each kind some stage sees (or creates), kinds in name
# order, with the manifest ids of those stages in the order given, each once;
# with <prefixes> 1, then each such stage's id prefix, "@PX:id", in that order,
# and each such stage whose manifest says stops_run: true, "!id" (#2677 step 4).
# A stage no manifest serves (a loop's own name) adds nothing. In this shell.
_zb_records_map_v() {
    local -n _zrs="$1"; local _key="$2" _wpx="$3" _proot="$4" _st _m _id _px _k _l _zrs_kinds _zrs_px="" _zrs_stop="" _sr; shift 4
    local -A _by=() _done=()
    local -a _kinds=()
    _zrs=""
    for _st in "$@"; do
        _m=""; _inputs_stage_manifest_v _m "$_st" "$_proot" 2>/dev/null || continue
        [[ -r "$_m" ]] || continue
        _id=""; _px=""; _sr=0
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && _id="${BASH_REMATCH[1]}"
            [[ "$_l" =~ ^id_prefix:[[:space:]]*\"?([A-Z]{2})\"? ]] && _px="${BASH_REMATCH[1]}"
            [[ "$_l" =~ ^[[:space:]]{2}stops_run:[[:space:]]*true[[:space:]]*$ ]] && _sr=1
        done < "$_m"
        [[ -n "$_id" && -z "${_done[$_id]:-}" ]] || continue
        _done[$_id]=1
        zb_manifest_records_v _zrs_kinds "$_m" "$_key" 2>/dev/null || continue
        [[ -n "$_zrs_kinds" && "$_wpx" == 1 && -n "$_px" ]] && _zrs_px+=" @$_px:$_id"
        [[ -n "$_zrs_kinds" && "$_wpx" == 1 && "$_sr" == 1 ]] && _zrs_stop+=" !$_id"
        for _k in $_zrs_kinds; do
            [[ -n "${_by[$_k]:-}" ]] || _kinds+=("$_k")
            _by[$_k]+="${_by[$_k]:+,}$_id"
        done
    done
    # Kinds in name order, sorted in this shell: a handful, no process.
    local _i _j _t
    for (( _i = 1; _i < ${#_kinds[@]}; _i++ )); do
        _t="${_kinds[_i]}"
        for (( _j = _i - 1; _j >= 0; _j-- )); do
            [[ "${_kinds[_j]}" > "$_t" ]] || break
            _kinds[_j + 1]="${_kinds[_j]}"
        done
        _kinds[_j + 1]="$_t"
    done
    for _k in ${_kinds[@]+"${_kinds[@]}"}; do _zrs+="${_zrs:+ }$_k:${_by[$_k]}"; done
    _zrs+="$_zrs_px$_zrs_stop"; _zrs="${_zrs# }"
    return 0
}

# zb_records_seen_v <var> <plugins_root> <stage…> — each kind the stages see,
# with those stages (manifest ids): "kind:id,id kind:id".
zb_records_seen_v() { _zb_records_map_v "$1" sees 0 "${@:2}"; }

# zb_records_makers_v <var> <plugins_root> <stage…> — each kind the stages
# create, with those stages, then each creating stage's id prefix:
# "kind:id,id … @PX:id …" (#2677 step 4: where a finding goes).
zb_records_makers_v() { _zb_records_map_v "$1" creates 1 "${@:2}"; }

# _zb_records_run_v <var> <env-name> <fn> — the run's, as zb_records_seen_run_v
# says.
_zb_records_run_v() {
    local -n _zrr="$1"; local _env="$2" _fn="$3"
    _zrr=""
    if [[ -n "${!_env+x}" ]]; then _zrr="${!_env}"; return 0; fi
    if [[ -z "${_TPL_STAGES[0]+x}" ]]; then
        [[ -r "${_TPL_SOURCE_FILE:-}" ]] || return 1
        declare -F load_template >/dev/null 2>&1 \
            || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/template.sh" 2>/dev/null || return 1
        load_template "$_TPL_SOURCE_FILE" >/dev/null 2>&1 || return 1
    fi
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/input-resolve.sh" 2>/dev/null || return 1
    "$_fn" _zrr "${ZBUILD_PLUGINS_ROOT:-${BASH_SOURCE[0]%/*}/../../plugins}" \
        ${_TPL_STAGES[@]+"${_TPL_STAGES[@]}"} ${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"} || true
    export "$_env=$_zrr"
    return 0
}

# zb_records_seen_run_v <var> — the run's: ZBUILD_RECORDS_SEEN when set; else
# from the template this process has loaded (the runner: its flow and always-run
# stages); else from the template file the runner names (_TPL_SOURCE_FILE),
# loaded here once (the status comment's own process). Either is kept in
# ZBUILD_RECORDS_SEEN for the next read. No template, or one that cannot be
# read: rc 1, nothing kept, so a reader takes nothing as done.
zb_records_seen_run_v() { _zb_records_run_v "$1" ZBUILD_RECORDS_SEEN zb_records_seen_v; }

# zb_records_makers_run_v <var> — the run's makers, the same way, kept in
# ZBUILD_RECORDS_MAKERS.
zb_records_makers_run_v() { _zb_records_run_v "$1" ZBUILD_RECORDS_MAKERS zb_records_makers_v; }
