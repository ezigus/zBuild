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

# zb_records_seen_v <var> <plugins_root> <stage…> — "kind:id,id kind:id": each
# kind some stage sees, kinds in name order, with the manifest ids of the stages
# that see it in the order given, each once. A stage no manifest serves (a
# loop's own name) adds nothing.
zb_records_seen_v() {
    local -n _zrs="$1"; local _proot="$2" _st _m _id _k _l _zrs_sees; shift 2
    local -A _by=() _done=()
    local -a _kinds=()
    _zrs=""
    for _st in "$@"; do
        _m=""; _inputs_stage_manifest_v _m "$_st" "$_proot" 2>/dev/null || continue
        [[ -r "$_m" ]] || continue
        _id=""
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _id="${BASH_REMATCH[1]}"; break; }
        done < "$_m"
        [[ -n "$_id" && -z "${_done[$_id]:-}" ]] || continue
        _done[$_id]=1
        zb_manifest_records_v _zrs_sees "$_m" sees 2>/dev/null || continue
        for _k in $_zrs_sees; do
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
    for _k in "${_kinds[@]}"; do _zrs+="${_zrs:+ }$_k:${_by[$_k]}"; done
    return 0
}

# zb_records_seen_run_v <var> — the run's: ZBUILD_RECORDS_SEEN when set; else
# from the template this process has loaded (the runner: its flow and always-run
# stages); else from the template file the runner names (_TPL_SOURCE_FILE),
# loaded here once (the status comment's own process). Either is kept in
# ZBUILD_RECORDS_SEEN for the next read. No template, or one that cannot be
# read: rc 1, nothing kept, so a reader takes nothing as done.
zb_records_seen_run_v() {
    local -n _zrr="$1"
    _zrr=""
    if [[ -n "${ZBUILD_RECORDS_SEEN+x}" ]]; then _zrr="$ZBUILD_RECORDS_SEEN"; return 0; fi
    if [[ -z "${_TPL_STAGES[0]+x}" ]]; then
        [[ -r "${_TPL_SOURCE_FILE:-}" ]] || return 1
        declare -F load_template >/dev/null 2>&1 \
            || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/template.sh" 2>/dev/null || return 1
        load_template "$_TPL_SOURCE_FILE" >/dev/null 2>&1 || return 1
    fi
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/input-resolve.sh" 2>/dev/null || return 1
    zb_records_seen_v _zrr "${ZBUILD_PLUGINS_ROOT:-${BASH_SOURCE[0]%/*}/../../plugins}" \
        ${_TPL_STAGES[@]+"${_TPL_STAGES[@]}"} ${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"} || true
    export ZBUILD_RECORDS_SEEN="$_zrr"
    return 0
}
