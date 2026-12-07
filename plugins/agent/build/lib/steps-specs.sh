#!/usr/bin/env bash
# plugins/agent/build/lib/steps-specs.sh — design's steps as build and its step
# check read them: design's step records, each with the SPECs it serves (#2579,
# ADR-072 §3; #2678: read from design's records by their fields). steps.sh
# sources it.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_BUILD_STEPS_SPECS_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_STEPS_SPECS_LOADED=1
# shellcheck source=../../../../scripts/lib/acceptance-block.sh
declare -F acceptance_spec_render_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/acceptance-block.sh"

# _build_steps_load <design_records> — design's steps, in order, into
# _BUILD_STEP_DESC, _BUILD_STEP_AREAS and _BUILD_STEP_SPECS (each SPEC the step
# serves, "- <id>: <its words>", its parts under it, each capped at 1000
# characters). _BSL[<n>] is entry <n>'s step id, _BSI[<id>] the entry, and
# _BUILD_STEP_IDS " <id> <id> ". None when design has no step.
_BUILD_STEP_DESC=() _BUILD_STEP_AREAS=() _BUILD_STEP_SPECS=() _BUILD_STEP_IDS=" "
declare -gA _BSL=() _BSI=()
_build_steps_load() {
    _BUILD_STEP_DESC=() _BUILD_STEP_AREAS=() _BUILD_STEP_SPECS=(); _BSL=(); _BSI=(); _BUILD_STEP_IDS=" "; _BUILD_DESIGN_REC="${1:-}"
    zb_design_load "${1:-}" || return 0
    local i id t s out
    for i in "${!_ZBD_STEP_ID[@]}"; do
        id="${_ZBD_STEP_ID[i]}"
        _BUILD_STEP_DESC+=("${_ZBD_STEP_TEXT[i]}"); _BUILD_STEP_AREAS+=("${_ZBD_STEP_AREAS[i]//,/ }")
        out=""
        for s in ${_ZBD_STEP_SERVES[i]}; do
            t=""; acceptance_spec_render_v t "$1" "$s" 2>/dev/null || t=""
            [[ -n "$t" ]] || t="(the design has no such SPEC)"
            (( ${#t} > 1000 )) && t="${t:0:1000}…"
            out+="${out:+$'\n'}- $s: $t"
        done
        _BUILD_STEP_SPECS+=("$out")
        _BSL[$(( i + 1 ))]="$id"; _BSI[$id]=$(( i + 1 )); _BUILD_STEP_IDS+="$id "
    done
}

# _build_steps_list_v <var> — design's steps as build's prompt shows them: one
# line per step, `<its id>: <words>`, then its areas (#2590). The id is the one
# build's change record names (step:) and the check judges by.
_build_steps_list_v() {
    local -n _bsl_out="$1"; local n a
    _bsl_out=""
    for (( n = 1; n <= ${#_BUILD_STEP_DESC[@]}; n++ )); do
        _bsl_out+="${_BSL[$n]}: ${_BUILD_STEP_DESC[n-1]}"$'\n'
        a="${_BUILD_STEP_AREAS[n-1]:-}"
        [[ -n "$a" ]] && _bsl_out+="   areas: $a"$'\n'
    done
}
