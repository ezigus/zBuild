#!/usr/bin/env bash
# plugins/agent/build/lib/steps-specs.sh — design's steps as build and its step
# check read them: design's step records, each with the SPECs it serves (#2579,
# ADR-067 §6; #2678: read from design's records by their fields). steps.sh
# sources it.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_BUILD_STEPS_SPECS_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_STEPS_SPECS_LOADED=1
# shellcheck source=../../../../scripts/lib/acceptance-block.sh
declare -F acceptance_spec_render_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/acceptance-block.sh"

# _build_steps_load <design_records> — design's steps, in order, into
# _BUILD_STEP_DESC, _BUILD_STEP_AREAS and _BUILD_STEP_SPECS (each SPEC the step
# serves, "- <id>: <its words>", "[done] " before a done one's words, its
# parts under it, each capped at 1000 characters). _BSL[<n>] is entry <n>'s
# step id, _BSI[<id>] the entry, and _BUILD_STEP_IDS " <id> <id> ". None when
# design has no step. _BUILD_STEP_VER: each step's version — its latest change
# and each served SPEC's (#2579 R2);
# _BUILD_STEP_WAS: its words before its latest change, when that changed them.
_BUILD_STEP_DESC=() _BUILD_STEP_AREAS=() _BUILD_STEP_SPECS=() _BUILD_STEP_IDS=" " _BUILD_STEP_VER=() _BUILD_STEP_WAS=()
declare -gA _BSL=() _BSI=()
_build_steps_load() {
    _BUILD_STEP_DESC=() _BUILD_STEP_AREAS=() _BUILD_STEP_SPECS=() _BUILD_STEP_VER=() _BUILD_STEP_WAS=(); _BSL=(); _BSI=(); _BUILD_STEP_IDS=" "; _BUILD_DESIGN_REC="${1:-}"
    zb_design_load "${1:-}" || return 0
    # Each step's version and its words before, as design's reader gives them:
    # no jq of its own (ADR-065).
    local i id t s out
    for i in "${!_ZBD_STEP_ID[@]}"; do
        id="${_ZBD_STEP_ID[i]}"
        _BUILD_STEP_DESC+=("${_ZBD_STEP_TEXT[i]}"); _BUILD_STEP_AREAS+=("${_ZBD_STEP_AREAS[i]//,/ }")
        out=""
        for s in ${_ZBD_STEP_SERVES[i]}; do
            t=""; _ACC_SPEC_STATUS=""; acceptance_spec_render_v t "$1" "$s" 2>/dev/null || t=""
            if [[ -z "$t" ]]; then t="(the design has no such SPEC)"; elif [[ "$_ACC_SPEC_STATUS" == "done" ]]; then t="[done] $t"; fi
            (( ${#t} > 1000 )) && t="${t:0:1000}…"
            out+="${out:+$'\n'}- $s: $t"
        done
        _BUILD_STEP_SPECS+=("$out"); _BUILD_STEP_VER+=("${_ZBD_STEP_VER[i]:-}"); _BUILD_STEP_WAS+=("${_ZBD_STEP_WAS[i]:-}")
        _BSL[$(( i + 1 ))]="$id"; _BSI[$id]=$(( i + 1 )); _BUILD_STEP_IDS+="$id "
    done
}

# _build_steps_changed_v <var> <art> — the steps (" <n> ") whose version is not
# the one build's change record was last judged against (#2579 R3).
_build_steps_changed_v() {
    local -n _bsc="$1"; local rec="${2%/}/build-output.json" sid v n
    _bsc=" "
    [[ -s "$rec" ]] || return 0
    while IFS=$'\x1f' read -r sid v; do
        n="${_BSI[$sid]:-}"; [[ -n "$n" && -n "$v" && "$v" != "${_BUILD_STEP_VER[n-1]:-}" ]] && _bsc+="$n "
    done < <(jq -r '.records[]? | select(.kind == "change" and (.fields.step // "") != "" and (.fields.digest // "" | contains(" step:")))
        | "\(.fields.step)\u001f\(.fields.digest | split(" step:") | last)"' "$rec" 2>/dev/null)
}

# _build_step_serves_v <var> <step-specs> — the SPECs a step serves, by id: the
# requirements show their words (ADR-067 §2). One no requirement shows (done, or
# not in the design) keeps its words and parts, on lines of its own.
_build_step_serves_v() {
    local -n _bss="$1"; local _ln _id _t _ids="" _more="" _keep=0
    _bss=""
    while IFS= read -r _ln; do
        if [[ "$_ln" != "- "* ]]; then
            # A kept SPEC's parts, under it.
            (( _keep )) && _more+=$'\n'"     $_ln"
            continue
        fi
        _id="${_ln#- }"; _id="${_id%%: *}"; _t="${_ln#*: }"; _keep=0
        if [[ "$_t" == "[done] "* || "$_t" == "(the design has no such SPEC)" ]]; then
            _more+=$'\n'"     - $_id: $_t"; _keep=1
        else
            _ids+="${_ids:+,} $_id"
        fi
    done <<< "$2"
    _bss="$_ids$_more"
}

# _build_steps_list_v <var> [art] — design's steps as build's prompt shows them:
# one line per step, `<its id>: <words>`, then its areas (#2590) and the SPECs
# it serves; a step changed since its answer was judged, with its words before
# (#2579 R3). The id is the one build's change record names (step:) and the
# check judges by.
_build_steps_list_v() {
    local -n _bsl_out="$1"; local n a chg=" "
    _bsl_out=""
    [[ -n "${2:-}" ]] && _build_steps_changed_v chg "$2"
    for (( n = 1; n <= ${#_BUILD_STEP_DESC[@]}; n++ )); do
        _bsl_out+="${_BSL[$n]}: ${_BUILD_STEP_DESC[n-1]}"$'\n'
        [[ "$chg" == *" $n "* ]] && _bsl_out+="   changed since your answer was judged — your answer must do it as it is now; it was: ${_BUILD_STEP_WAS[n-1]:-(the same words; a SPEC it serves changed)}"$'\n'
        a="${_BUILD_STEP_AREAS[n-1]:-}"
        [[ -n "$a" ]] && _bsl_out+="   areas: $a"$'\n'
        _build_step_serves_v a "${_BUILD_STEP_SPECS[n-1]:-}"
        [[ -n "$a" ]] && _bsl_out+="   serves:$a"$'\n'
    done
}
