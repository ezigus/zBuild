#!/usr/bin/env bash
# scripts/lib/design-steps.sh — design's steps, read from its step records, and
# whether the design names a changed file (#2575, ADR-036; #2678: design keeps
# its design as records, design-records.sh loads them).
#
# A step is a design-part record of type step: what to do (its words), the code
# it touches (areas) and the SPECs it serves (serves, #2579). A file is named
# when the design names it anywhere (zb_design_named_v) — generous on purpose:
# what is named nowhere is taken out, so a miss would delete work.
#
# Source-only; no `set -e` at top level (would mutate caller options).

[[ -n "${_ZBUILD_DESIGN_STEPS_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_STEPS_LOADED=1
# shellcheck source=./design-records.sh
declare -F zb_design_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/design-records.sh"

# zb_design_step_areas_v <array> <design_records> — every area the steps name,
# one per entry, in order.
zb_design_step_areas_v() {
    local -n _dsa="$1"; local _dsa_s _dsa_a
    local -a _dsa_ar=()
    _dsa=()
    zb_design_load "${2:-}" || return 0
    for _dsa_s in ${_ZBD_STEP_AREAS[@]+"${_ZBD_STEP_AREAS[@]}"}; do
        IFS=',' read -ra _dsa_ar <<< "$_dsa_s"
        for _dsa_a in ${_dsa_ar[@]+"${_dsa_ar[@]}"}; do
            _dsa_a="${_dsa_a#"${_dsa_a%%[![:space:]]*}"}"; _dsa_a="${_dsa_a%"${_dsa_a##*[![:space:]]}"}"
            [[ -n "$_dsa_a" ]] && _dsa+=("$_dsa_a")
        done
    done
    return 0
}

# _zb_design_path_v <var> <word> — a word as a path, or empty when it names
# none: quotes and brackets around it, and what follows a path — :func, #func,
# (...), 's, trailing punctuation — taken off, and a leading ./. A `]` that
# closes a `[` in the word is kept (scripts/[ab].sh).
_zb_design_path_v() {
    local _dp="$2"
    _dp="${_dp#"${_dp%%[!\`\'\"(<]*}"}"
    _dp="${_dp%%(*}"; _dp="${_dp%%:*}"; _dp="${_dp%%#*}"
    _dp="${_dp%\'s}"; _dp="${_dp%’s}"
    while [[ -n "$_dp" ]]; do
        case "$_dp" in
            *\`|*\'|*\"|*\)|*,|*.|*\;|*\>) _dp="${_dp%?}" ;;
            *\]) [[ "$_dp" == *\[* ]] && break; _dp="${_dp%?}" ;;
            *) break ;;
        esac
    done
    _dp="${_dp#./}"
    # A path has a folder or an extension.
    [[ "$_dp" == */* || "$_dp" == ?*.?* ]] || _dp=""
    printf -v "$1" '%s' "$_dp"
}

# _zb_design_line_paths_v <array> <line> — the paths a line names. A markdown
# link's target is a word of its own.
_zb_design_line_paths_v() {
    local -n _dlp="$1"; local _dlp_w _dlp_p
    local -a _dlp_ws=()
    _dlp=()
    _dlp_w="${2//](/ }"
    read -ra _dlp_ws <<< "${_dlp_w//,/ }"
    for _dlp_w in ${_dlp_ws[@]+"${_dlp_ws[@]}"}; do
        _zb_design_path_v _dlp_p "$_dlp_w"
        [[ -n "$_dlp_p" ]] && _dlp+=("$_dlp_p")
    done
    return 0
}

# zb_design_named_v <steps_array> <words_assoc> <design_records> — every path
# the design names: each step's ("<step id><TAB><path>", from its words and
# its areas), and every path in any of design's records — their words and
# fields (<words_assoc>, which must be an associative array: rc 2 otherwise,
# nothing written). Sets _ZB_DESIGN_STEP_COUNT, the number of steps.
zb_design_named_v() {
    local -n _dqs="$1" _dqw="$2"
    # An empty array reads as unset under set -u, so its kind is read without it.
    local _dq_o="$-" _dq_k
    set +u; _dq_k="${_dqw@a}"; [[ "$_dq_o" == *u* ]] && set -u
    [[ "$_dq_k" == *A* ]] || return 2
    local _dq_p _dq_i _dq_c=""
    local -a _dq_ps=()
    _dqs=(); _dqw=(); _ZB_DESIGN_STEP_COUNT=0
    zb_design_load "${3:-}" || return 0
    _ZB_DESIGN_STEP_COUNT=${#_ZBD_STEP_TEXT[@]}
    for _dq_i in "${!_ZBD_STEP_TEXT[@]}"; do
        _zb_design_line_paths_v _dq_ps "${_ZBD_STEP_TEXT[_dq_i]} ${_ZBD_STEP_AREAS[_dq_i]}"
        for _dq_p in ${_dq_ps[@]+"${_dq_ps[@]}"}; do _dqs+=("${_ZBD_STEP_ID[_dq_i]}"$'\t'"$_dq_p"); done
    done
    # Every word of design's records: the file as loaded, its JSON marks aside.
    _dq_c="${_ZBD_CONTENT//[\"\{\}\[\]]/ }"
    _zb_design_line_paths_v _dq_ps "${_dq_c//\\n/ }"
    for _dq_p in ${_dq_ps[@]+"${_dq_ps[@]}"}; do _dqw["$_dq_p"]=1; done
    return 0
}

# _zb_design_path_names <file> <path> — rc 0 when <path>, as the design names
# it, is <file>: the same path or a path suffix of it on `/` boundaries (so a
# bare file name names every changed file of that name); a folder holding it;
# or a pattern matching it whose part before the first wildcard holds a name
# (so *, ** and *.sh match nothing).
_zb_design_path_names() {
    local _pf="${1#./}" _pp="$2" _pre
    if [[ "$_pp" == *[*?]* ]]; then
        _pre="${_pp%%[*?]*}"
        [[ -n "${_pre//[.\/]/}" ]] || return 1
        # shellcheck disable=SC2053  # the path is a pattern
        [[ "$_pf" == $_pp || "$_pf" == */$_pp ]]; return
    fi
    [[ "$_pf" == "$_pp" || "$_pf" == */"$_pp" ]] && return 0
    [[ "$_pp" == */* && -n "${_pp//\//}" && "$_pf" == "${_pp%/}/"* ]]
}

# zb_design_names_v <var> <file> <steps_array> <words_assoc> — "step:<n>" when
# step <n> names <file> (the first that does), "named" when only the rest of
# the design does, empty when it names it nowhere.
zb_design_names_v() {
    local -n _dnv="$1"; local _dn_f="$2" _dn_e _dn_w
    local -n _dn_s="$3" _dn_ws="$4"
    _dnv=""
    for _dn_e in ${_dn_s[@]+"${_dn_s[@]}"}; do
        _zb_design_path_names "$_dn_f" "${_dn_e#*$'\t'}" && { _dnv="step:${_dn_e%%$'\t'*}"; return 0; }
    done
    for _dn_w in "${!_dn_ws[@]}"; do
        _zb_design_path_names "$_dn_f" "$_dn_w" && { _dnv=named; return 0; }
    done
    return 0
}
