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
# _BUILD_STEP_DESC, _BUILD_STEP_AREAS and _BUILD_STEP_SERVES (the ids of the
# SPECs the step serves). _BSL[<n>] is entry <n>'s
# step id, _BSI[<id>] the entry, and _BUILD_STEP_IDS " <id> <id> ". None when
# design has no step. _BUILD_STEP_VER: each step's version — its latest change
# and each served SPEC's (#2579 R2);
_BUILD_STEP_DESC=() _BUILD_STEP_AREAS=() _BUILD_STEP_SERVES=() _BUILD_STEP_IDS=" " _BUILD_STEP_VER=()
declare -gA _BSL=() _BSI=()
_build_steps_load() {
    _BUILD_STEP_DESC=() _BUILD_STEP_AREAS=() _BUILD_STEP_SERVES=() _BUILD_STEP_VER=(); _BSL=(); _BSI=(); _BUILD_STEP_IDS=" "; _BUILD_DESIGN_REC="${1:-}"
    zb_design_load "${1:-}" || return 0
    # Each step's version and its words before, as design's reader gives them:
    # no jq of its own (ADR-065).
    local i id
    for i in "${!_ZBD_STEP_ID[@]}"; do
        id="${_ZBD_STEP_ID[i]}"
        _BUILD_STEP_DESC+=("${_ZBD_STEP_TEXT[i]}"); _BUILD_STEP_AREAS+=("${_ZBD_STEP_AREAS[i]//,/ }")
        _BUILD_STEP_SERVES+=("${_ZBD_STEP_SERVES[i]}"); _BUILD_STEP_VER+=("${_ZBD_STEP_VER[i]:-}")
        _BSL[$(( i + 1 ))]="$id"; _BSI[$id]=$(( i + 1 )); _BUILD_STEP_IDS+="$id "
    done
}
