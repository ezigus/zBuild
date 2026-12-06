#!/usr/bin/env bash
# plugins/agent/intake/lib/unclear.sh — what intake finds unclear in the issue
# (#2571, ADR-070 §1, ADR-069 §12): raised by its writing call in the one form,
# kept in intake's result (data.unclear), and judged each try by its check.
#
# The writing call is told the rule (ZB_UNCLEAR_RULES) and each line it writes
# is held to the one form against the issue (zb_unclear_check_v); a bad line is
# asked again with intake's re-ask, and left out — noted — if it is still bad.
# The check (the missing-requirements call) is shown the questions intake
# carried from its last result (zb_unclear_judge_block_v) and its answers are
# read by the shared reader (zb_unclear_answers_v): answered or not needed is
# dropped, open is kept, and a question it gives no usable answer for is asked
# again, then kept: only intake's own check retires intake's question.
#
# Sourced library (by requirements.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_UNCLEAR_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_UNCLEAR_LOADED=1
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"

# _ireq_unclear_reply <label> <reply> <issue> <problem_var> — the UNCLEAR lines
# of one answer. For the writing call (REQUIREMENT) each line it raised: the good
# ones into _IREQ_UQ_NEW, what is wrong with the rest into <problem_var>
# (_IREQ_UQ_BAD keeps the bad lines, for the note). For the check (MISSING) its
# answers to the carried questions: _IREQ_UQ_DROP (as zb_unclear_answers_v gives
# them) and <problem_var>.
_ireq_unclear_reply() {
    local -n _iur_p="$4"; local _iur_l _iur_w; local -a _iur_all=() _iur_k=()
    _iur_p=""
    if [[ "$1" == MISSING ]]; then
        _IREQ_UQ_DROP=()
        [[ -n "${_IREQ_UQ_CARRIED:-}" ]] || return 0
        zb_unclear_answers_v _iur_k _IREQ_UQ_DROP _iur_p "$2" "$_IREQ_UQ_CARRIED" "$3"
        return 0
    fi
    _IREQ_UQ_NEW=(); _IREQ_UQ_BAD=()
    zb_unclear_lines_text_v _iur_all "$2"
    for _iur_l in ${_iur_all[@]+"${_iur_all[@]}"}; do
        if zb_unclear_check_v _iur_w "$_iur_l" "$3"; then _IREQ_UQ_NEW+=("$_iur_l"); continue; fi
        _IREQ_UQ_BAD+=("$_iur_l")
        _iur_p+="${_iur_p:+; }the line \"${_iur_l:0:120}\" $_iur_w"
    done
    return 0
}

# _ireq_questions_result_v <uq-var> <dropped-var> <records_file> — intake's
# questions for its result, from its records (#2678): <uq-var> the open ones,
# each as an UNCLEAR line under its record's id (data.unclear); <dropped-var>
# those its check closed this try (data.unclear_dropped: id, verdict — answered
# or not needed —, why, quote, question).
_ireq_questions_result_v() {
    local -n _iqr_u="$1" _iqr_d="$2"; local _o
    _iqr_u="[]"; _iqr_d="[]"
    [[ -s "$3" ]] || return 0
    _o="$(jq -c --arg run "${ZBUILD_RUN_ID:-}" --argjson try "${ZBUILD_STAGE_TRY:-0}" '
        [.records[]? | select(.kind == "finding" and (.fields.type // "") == "question")] as $q
        | ([$q[] | select(.state == "open" or .state == "confirmed") | "UNCLEAR \(.id) | \(.text)"]),
          ([$q[] | select(.state == "closed") | (.history | last) as $h | select(($h.run // "") == $run and ($h.try // 0) == $try)
            | ($h.text // "") as $w
            | {id, verdict: (if ($w | ascii_downcase | startswith("not needed")) then "not needed" else "answered" end),
               why: ($w | sub("^(answered|not needed)\\s*:\\s*"; ""; "i")), quote: (.fields.quote // ""), question: "UNCLEAR \(.id) | \(.text)"}])' "$3" 2>/dev/null)" || return 0
    _iqr_u="${_o%%$'\n'*}"; _iqr_d="${_o#*$'\n'}"
    [[ "$_o" == *$'\n'* ]] || _iqr_d="[]"
}
