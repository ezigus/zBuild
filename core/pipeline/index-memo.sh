#!/usr/bin/env bash
# core/pipeline/index-memo.sh — the producer index (input-resolve.sh), kept in a
# file for every shell after the one that built it (ADR-065 §5). Each model call
# runs in a fresh shell, where the in-shell memo is empty: without this, every
# call read every stage file again, line by line.
#
# The file is named by a checksum of the index's whole key (the plugins and stage
# folders, the state folder, the flow, the run id, the engine root, and the
# working folder a relative path is read from); its first line holds that key.
# It is taken only while nothing it was built from is newer than it: the plugins
# folder, the stages folder, and the code that builds it. It holds data only,
# read by the shell, never run.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_INDEX_MEMO_LOADED:-}" ]] && return 0
_ZBUILD_INDEX_MEMO_LOADED=1

declare -F zb_digest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/digest.sh"
declare -F zb_stages_root_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/stages-root.sh"

# _inputs_index_memo_v <var> <key> <state_dir> — the memo's file, and into
# _IIM_HEAD its first line without the length: the key, the run (its outputs'
# paths hold its id), the engine and the folder. Beside plugin discovery's memo:
# the test runner points both at one folder.
_inputs_index_memo_v() {
    local -n _iim="$1"; local _iim_n
    _IIM_HEAD="$2"$'\034'"${ZBUILD_RUN_ID:-}"$'\034'"${_ZBUILD_IR_ROOT:-}"$'\034'"$PWD"
    zb_digest_v _iim_n "$_IIM_HEAD"
    _iim="${ZBUILD_DISCOVERY_MEMO_DIR:-$3/runtime/discovery-memo}/index-$_iim_n"
}

# _inputs_index_memo_fresh <file> <plugins_root> — rc 0 when <file> is newer than
# all the index is built from: the stage files and their folder, each plugin's
# folder and manifest, and the code that builds it. Strictly newer: a file
# changed in the memo's own clock tick is read again. Tested in the shell,
# found by the shell's own globbing: no process.
_inputs_index_memo_fresh() {
    local _sr _c _e="$_ZBUILD_IR_ROOT"
    zb_stages_root_v _sr
    for _c in "$2" "$2"/*/ "$2"/*/*/ "$2"/*/*/manifest.yaml "$_sr" "$_sr"/*.yaml \
              "$_e"/core/pipeline/*.sh "$_e"/core/plugin-registry/*.sh "$_e"/scripts/lib/*.sh; do
        [[ "$1" -nt "$_c" ]] || return 1
    done
    return 0
}

# _inputs_index_memo_read <key> <state_dir> <plugins_root> — fill the index from
# its memo; rc 1 when there is none to take (the caller then builds it, which
# starts it empty). Its first line ends in the length of the rest, so a memo
# cut short while written is never taken.
_inputs_index_memo_read() {
    local LC_ALL=C _mf _body _t _id _st _p _fm _ty _rc
    _inputs_index_memo_v _mf "$1" "$2"
    [[ -s "$_mf" ]] || return 1
    IFS= read -r -d '' _body < "$_mf" || true
    _t="${_body#*$'\n'}"
    [[ "${_body%%$'\n'*}" == "$_IIM_HEAD"$'\034'"${#_t}" && "$_body" == *$'\n'* ]] || return 1
    _inputs_index_memo_fresh "$_mf" "$3" || return 1
    _IR_PRODUCER=(); _IR_PATHS=(); _IR_ORDER=(); _IR_FORMAT=(); _IR_TYPE=(); _IR_RECOUT=(); _IR_READERS=""; _IR_READERS_TSV=""
    while IFS=$'\x1f' read -r _t _id _st _p _fm _ty _rc; do
        if [[ "$_t" == o ]]; then
            _IR_PRODUCER["$_id"]="$_st"; _IR_PATHS["$_id"]="$_p"; _IR_FORMAT["$_id"]="$_fm"; _IR_TYPE["$_id"]="$_ty"
            [[ -n "$_rc" ]] && _IR_RECOUT["$_id"]=1
            _IR_ORDER+=("$_id")
        elif [[ "$_t" == r ]]; then
            [[ -f "$_st" ]] || return 1   # a reader gone since: build again
            _IR_READERS_TSV+="$_id"$'\t'"$_st"$'\n'; _IR_READERS+="${_IR_READERS:+$'\n'}$_id=$_st"
        fi
    done <<< "${_body#*$'\n'}"
    return 0
}

# _inputs_index_memo_write <key> <state_dir> — keep the index just built, with no
# process. A value that holds a newline or the field separator is never kept:
# the next shell builds it again.
_inputs_index_memo_write() {
    local LC_ALL=C _mf _out="" _id _k _p _v
    _inputs_index_memo_v _mf "$1" "$2"
    for _id in ${_IR_ORDER[@]+"${_IR_ORDER[@]}"}; do
        _v="$_id${_IR_PRODUCER[$_id]}${_IR_PATHS[$_id]}${_IR_FORMAT[$_id]:-}${_IR_TYPE[$_id]:-}"
        [[ "$_v" != *[$'\n\x1f']* ]] || return 0
        _out+="o"$'\x1f'"$_id"$'\x1f'"${_IR_PRODUCER[$_id]}"$'\x1f'"${_IR_PATHS[$_id]}"$'\x1f'"${_IR_FORMAT[$_id]:-}"$'\x1f'"${_IR_TYPE[$_id]:-}"$'\x1f'"${_IR_RECOUT[$_id]:-}"$'\n'
    done
    while IFS=$'\t' read -r _k _p; do
        [[ -n "$_k" ]] || continue
        [[ "$_k$_p" != *$'\x1f'* ]] || return 0
        _out+="r"$'\x1f'"$_k"$'\x1f'"$_p"$'\n'
    done <<< "$_IR_READERS_TSV"
    [[ -d "${_mf%/*}" ]] || mkdir -p "${_mf%/*}" 2>/dev/null || return 0
    { printf '%s\n%s' "$_IIM_HEAD"$'\034'"${#_out}" "$_out" > "$_mf"; } 2>/dev/null
    return 0
}
