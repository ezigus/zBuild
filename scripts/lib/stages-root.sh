#!/usr/bin/env bash
# scripts/lib/stages-root.sh — where the stage files are (ADR-054):
# config/stages, or ZBUILD_STAGES_ROOT; and the run's stages in flow order.
# Needs nothing else, so any library that reads a stage file can source it.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_STAGES_ROOT_LOADED:-}" ]] && return 0
_ZB_STAGES_ROOT_LOADED=1
# The engine's folder from this file's path, made absolute without a process.
_ZB_STAGES_ENGINE_ROOT="${BASH_SOURCE[0]%/*}/../.."
[[ "$_ZB_STAGES_ENGINE_ROOT" == /* ]] || _ZB_STAGES_ENGINE_ROOT="$PWD/$_ZB_STAGES_ENGINE_ROOT"
# zb_stages_root_v <var>
zb_stages_root_v() { printf -v "$1" '%s' "${ZBUILD_STAGES_ROOT:-$_ZB_STAGES_ENGINE_ROOT/config/stages}"; }

# zb_manifest_code_dir_v <var> <file> [plugins_root] — the folder of the code a
# stage file or plugin manifest stands for: a plugin manifest's own folder, or
# the folder of the plugin a stage file runs (runs:). rc 1 when there is none.
# Read in this shell, with no index, so a snapshot of scripts/lib has it too.
zb_manifest_code_dir_v() {
    local -n _zmcd="$1"; _zmcd=""
    local _l _r="" _root _m _id
    [[ "$2" == */manifest.yaml ]] && { _zmcd="${2%/manifest.yaml}"; return 0; }
    [[ -r "$2" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ "$_l" =~ ^runs:[[:space:]]*\"?([A-Za-z0-9_.-]+)\"?[[:space:]]*$ ]] && { _r="${BASH_REMATCH[1]}"; break; }
    done < "$2"
    [[ -n "$_r" ]] || return 1
    _root="${3:-${ZBUILD_PLUGINS_ROOT:-$_ZB_STAGES_ENGINE_ROOT/plugins}}"
    _root="${_root//\/\//\/}"; _root="${_root%/}"
    # Its folder is mostly named for it; else the manifest whose id it is.
    for _m in "$_root"/*/"$_r"/manifest.yaml "$_root"/*/*/manifest.yaml; do
        [[ -f "$_m" ]] || continue
        _id=""
        while IFS= read -r _l; do
            [[ "$_l" =~ ^id:[[:space:]]*\"?([A-Za-z0-9_.-]+) ]] && { _id="${BASH_REMATCH[1]}"; break; }
        done < "$_m"
        [[ "$_id" == "$_r" ]] && { _zmcd="${_m%/manifest.yaml}"; return 0; }
    done
    return 1
}

# template_flow_stages_v <array-var> — the run's stages in flow order, each
# once: a map stands for the stages it lists (ADR-054: a map is a mechanism).
template_flow_stages_v() {
    local -n _tfs="$1"; _tfs=()
    local _tfs_s _tfs_v; local -a _tfs_e=()
    for _tfs_s in ${_TPL_STAGES[@]+"${_TPL_STAGES[@]}"}; do
        _tfs_v="_TPL_MAP_ELEMENTS_${_tfs_s//-/_}"
        if [[ -n "${!_tfs_v:-}" ]]; then
            IFS=, read -r -a _tfs_e <<< "${!_tfs_v}"; _tfs+=("${_tfs_e[@]}")
        else
            _tfs+=("$_tfs_s")
        fi
    done
}
