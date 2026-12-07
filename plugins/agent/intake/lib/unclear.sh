#!/usr/bin/env bash
# plugins/agent/intake/lib/unclear.sh — what intake finds unclear in the issue
# (#2571, ADR-070 §1, ADR-069 §12): a question finding in intake's records
# (#2678), which its calls write in the reply form (reply.sh) and its check
# closes. Intake's result carries the open questions (data.unclear) and those
# its check closed this try (data.unclear_dropped), read from its records.
#
# Sourced library (by requirements.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_UNCLEAR_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_UNCLEAR_LOADED=1
# The shared question rule and its quote check (zb_question_record_rules_v,
# _zb_unclear_words_hold).
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"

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
        # The one form people read (scripts/lib/unclear.sh), from the record:
        # its quote, its readings and the reading it took.
        | def line: (.text | capture("^(?<r>.*?)[;,]?\\s*ASSUMED:\\s*(?<a>.*)$"; "i") // {r: .text, a: ""}) as $p
            | "UNCLEAR \(.id) | \"\(.fields.quote // "")\" | \($p.r) | ASSUMED: \($p.a)";
        ([$q[] | select(.state == "open" or .state == "confirmed") | line]),
          ([$q[] | select(.state == "closed") | (.history | last) as $h | select(($h.run // "") == $run and ($h.try // 0) == $try)
            | ($h.text // "") as $w
            | {id, verdict: (if ($w | ascii_downcase | startswith("not needed")) then "not needed" else "answered" end),
               why: ($w | sub("^(answered|not needed)\\s*:\\s*"; ""; "i")), quote: (.fields.quote // ""), question: line}])' "$3" 2>/dev/null)" || return 0
    _iqr_u="${_o%%$'\n'*}"; _iqr_d="${_o#*$'\n'}"
    [[ "$_o" == *$'\n'* ]] || _iqr_d="[]"
}
