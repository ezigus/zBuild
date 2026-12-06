#!/usr/bin/env bash
# plugins/agent/intake/lib/unclear.sh — what intake finds unclear in the issue
# (#2571, ADR-070 §1, ADR-069 §12): raised by its writing call in the one form,
# kept as a question finding in intake's records (#2678), and judged each try by
# its check, which closes it (check.sh).
#
# The writing call is told the rule (ZB_UNCLEAR_RULES) and each line it writes
# is held to the one form against the issue (zb_unclear_check_v); a bad line is
# asked again with intake's re-ask, and left out — noted — if it is still bad.
# Intake's result carries the open questions (data.unclear) and those its check
# closed this try (data.unclear_dropped), read from its records.
#
# Sourced library (by requirements.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_UNCLEAR_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_UNCLEAR_LOADED=1
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"

# _ireq_unclear_reply <label> <reply> <issue> <problem_var> — the UNCLEAR lines
# of the writing call's (REQUIREMENT) answer: the good ones into _IREQ_UQ_NEW,
# what is wrong with the rest into <problem_var> (_IREQ_UQ_BAD keeps the bad
# lines, for the note).
_ireq_unclear_reply() {
    local -n _iur_p="$4"; local _iur_l _iur_w; local -a _iur_all=() _iur_k=()
    _iur_p=""
    [[ "$1" == REQUIREMENT ]] || return 0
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
