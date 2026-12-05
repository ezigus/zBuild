#!/usr/bin/env bash
# plugins/agent/build/lib/steps-handoff.sh — build's answers to its own
# findings about the design steps, and a step it hands to another stage
# (#2574, ADR-072 §5). Split from steps.sh (under 500 lines); steps.sh sources
# it, and its functions run in _build_steps_check's scope.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_BUILD_STEPS_HANDOFF_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_STEPS_HANDOFF_LOADED=1

# _build_steps_handed <reply> <artifact_dir> — build's answers to its own
# findings about the steps (#2574, ADR-072 §5), in _build_steps_check's scope:
# fans[n], the answers to step n's findings; newho[n], a not mine that hands
# step n's finding to another stage — "<stages><US><answer><US><finding>". A
# finding is about the step its text starts with (`step N…`, `the check of step
# N…`), as this file writes them. #2677: its findings are its records
# (build-records.json); a not mine is handed to the stages of this run that
# take the findings of who it names (zb_stage_answer_word_v), the stages a
# record naming them is shown to.
_build_steps_handed() {
    local -a _bsh=(); local x k kd t n rcv w fx ids="" rec="$2/build-records.json"
    zb_answers_collect_v _bsh "$1"
    [[ ${#_bsh[@]} -gt 0 && -s "$rec" ]] || return 0
    for x in "${_bsh[@]}"; do
        k="${x%%:*}"; [[ "$k" == "${_BUILD_RCODE:-BUREC}"-* ]] && ids+="$k"$'\n'
    done
    [[ -n "$ids" ]] || return 0
    # The text of each of its records answered: one jq.
    local -A af=()
    while IFS=$'\x1f' read -r k t; do
        [[ -n "$k" ]] && af["$k"]="$t"
    done < <(jq -r --arg ids "$ids" '($ids | split("\n") | map(select(. != ""))) as $w
        | .records[]? | select(.id as $i | $w | index($i)) | "\(.id)\u001f\(.text | tostring | gsub("[\r\n]+"; "\u001e"))"' "$rec" 2>/dev/null)
    for x in "${_bsh[@]}"; do
        k="${x%%:*}"
        [[ -n "${af[$k]+x}" ]] || continue
        zb_answer_kind_v kd "$x"; [[ -n "$kd" ]] || continue
        t="${af[$k]}"
        [[ "$t" =~ ^(the check of )?step\ ([0-9]{1,6}(\.[0-9]{1,6})?)([^0-9]|$) ]] || continue
        _build_steps_index_v n "${BASH_REMATCH[2]}" || continue
        fans[$n]+="${fans[$n]:+; }${x#*: }"
        zb_stage_answer_word_v w fx "$x" || continue
        [[ "$w" == not-mine && -n "$fx" && "$fx" != code ]] || continue
        _judge_topic_receivers_v rcv "$_BUILD_STEPS_MANIFEST" "$fx-findings"
        # shellcheck disable=SC2034  # newho is _build_steps_check's
        [[ -n "$rcv" ]] && newho[$n]="$rcv"$'\x1f'"$x"$'\x1f'"$t"
    done
    return 0
}
