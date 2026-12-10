#!/usr/bin/env bash
# scripts/lib/stage-answers.sh — what a stage's answer to a finding says
# (ADR-068 §6): done, wrong, holds or not mine. The answers themselves are
# records (ADR-077, #2679); this reads the word.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_STAGE_ANSWERS_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_ANSWERS_LOADED=1

# zb_answer_kind_v <var> <answer> — what an answer says (ADR-068 §6): done (the
# stage changed something for it), wrong (it does not hold), not mine (the
# stage's job cannot fix it); empty when it is none of them, which is no answer.
zb_answer_kind_v() {
    local -n _zakv="$1"; local _zakv_re='^[^:]*:[[:space:]*_`]*(done|wrong|holds|not[[:space:]]+mine)([^A-Za-z]|$)'
    _zakv=""
    [[ "${2,,}" =~ $_zakv_re ]] || return 0
    _zakv="${BASH_REMATCH[1]}"; [[ "$_zakv" == not* ]] && _zakv="not mine"
    return 0
}
