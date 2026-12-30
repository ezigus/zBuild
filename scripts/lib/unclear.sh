#!/usr/bin/env bash
# scripts/lib/unclear.sh — what a stage finds unclear in the issue (#2508,
# #2571, ADR-069 §3, ADR-064 §3). A question is a record (#2678–#2680): a
# finding of type question, with the issue's words quoted under it; no reply is
# read for UNCLEAR lines (#2681).
#
# The API:
#   zb_question_record_rules_v             the rule a stage that reads the issue is told
#   ZB_UNCLEAR_NOT_YOURS                   the rule a stage that works from the design is told
#   zb_unclear_from_records_v              a stage's question records → its lines, open and closed this try
#   zb_unclear_parse_v                     such a line → id, quote, readings, assumed
#   zb_unclear_records_markdown_v / _text_v   the reports' questions section, from the records
# Only the raising stage retires its question: its own check judges it. A
# question closed this run is shown as retired, with its WHY and QUOTE, so no
# retirement is silent. The reports' side is in unclear-report.sh.
#
# Sourced library: no set -euo pipefail. Nothing here forks: the run-status
# comment renders the questions on every tick.
[[ -n "${_ZBUILD_UNCLEAR_LOADED:-}" ]] && return 0
_ZBUILD_UNCLEAR_LOADED=1
# #2567 (ADR-077, ADR-069 §3): text a model wrote is read in whole units.
declare -F zb_reply_join_v >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/reply-units.sh"
# shellcheck source=judge-quotes.sh
declare -F judge_quote_check_v >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/judge-quotes.sh"
# The finding kind and its states, from the kind files (audit F27, A2).
# shellcheck source=record-jq.sh
source "${BASH_SOURCE[0]%/*}/record-jq.sh"

# A reader takes at most _ZB_UNCLEAR_READ_MAX lines of at most
# _ZB_UNCLEAR_LINE_MAX characters, from a records file of at most
# _ZB_UNCLEAR_FILE_MAX characters.
_ZB_UNCLEAR_READ_MAX=50 _ZB_UNCLEAR_LINE_MAX=500 _ZB_UNCLEAR_FILE_MAX=1048576
# _zb_question_quote_v <var> <by> — the quote: line of <by>'s question, from its
# stage file, in the words the check's refusal names (ADR-077 §9).
_zb_question_quote_v() {
    local -n _zqq="$1"
    declare -F zb_quote_form_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-quote-hold.sh"
    zb_quote_form_v _zqq "${2:-${ZBUILD_CURRENT_STAGE:-}}" finding.question
    [[ -n "$_zqq" ]] || { zb_quote_place_says_v _zqq issue; _zqq="quote: $_zqq"; }
}

# zb_question_record_rules_v <var> <prefix> [by] — the rule a stage that writes its
# records in the reply form is told about what is unclear in the issue (#2678;
# decided with the user 2026-12-06: every rebuilt stage in the new shape): a
# question is a finding of its own, with the issue's words quoted under it.
zb_question_record_rules_v() {
    local -n _zqr="$1"; local _qq=""; _zb_question_quote_v _qq "${3:-}"
    _zqr="When the issue's words could mean either of two things, do not guess in
silence, and do not leave it undecided. Write a question, a record of its own:
${2}ASKQ: open — <the readings you see>; ASSUMED: <the reading you act on>
kind: finding
type: question
$_qq
The quote is the issue's own words: it is checked against the issue. Pick one
reading and act on it: work as if it were the answer. A question is about what
the issue means, never about how to make it, and it never takes the place of a
decision you can make yourself. It is shown to the people who can answer it."
}

# zb_question_close_form_v <var> [by] — how a question is closed, in the one form
# its reader holds it to (#2660: the writing call was shown another and refused).
zb_question_close_form_v() {
    local -n _zqc="$1"; local _qq=""; _zb_question_quote_v _qq "${2:-}"
    _zqc="A question is closed saying answered: <how the issue answers it>, or not needed: <why>; for answered, quote the issue's own words that answer it under it:
  <its id>: closed — answered: <how the issue answers it>
  $_qq
  <its id>: closed — not needed: <why>
A quote is the issue's own words: it is checked against the issue."
}

# What a stage that works from the design parts is told instead (#2571 R5): it asks
# the issue's owner nothing, and works to the reading a question took.
# shellcheck disable=SC2034  # read by build's and test-author's prompts
ZB_UNCLEAR_NOT_YOURS="What is unclear to you about what the issue or the design parts mean is for the design parts to settle, never you. Never decide the issue's meaning yourself.
Work to the design parts. Work to the reading taken in a question under Records, and never override one in silence. When the design parts leave something unclear, or a reading taken looks wrong to you, answer the finding it bears on, in your records:
    <its id>: not-mine — the design parts must settle <what is unclear>: <why>
    fix: design-part"

# The one form's head: group 1 the id, 2 the rest.
_ZB_UNCLEAR_ONE_RE='^[[:space:]]*UNCLEAR[[:space:]]+([^|:[:space:]]+)[[:space:]]*\|(.*)$'
# The assumption, the last ASSUMED: after a `|` or a space, in any case.
_ZB_UNCLEAR_ASSUMED_RE='^(.*)(\||[[:space:]])[[:space:]]*[Aa][Ss][Ss][Uu][Mm][Ee][Dd][[:space:]]*:(.*)$'

_zb_unclear_trim_v() {
    local -n _zut="$1"; _zut="${2#"${2%%[![:space:]]*}"}"; _zut="${_zut%"${_zut##*[![:space:]]}"}"
}

# _zb_unclear_split_v <array_var> <fields> — <fields> split on tabs, an empty
# field kept (read would fold two tabs into one).
_zb_unclear_split_v() {
    local -n _zsp="$1"; local _zsp_s="$2"
    _zsp=()
    while [[ "$_zsp_s" == *$'\t'* ]]; do _zsp+=("${_zsp_s%%$'\t'*}"); _zsp_s="${_zsp_s#*$'\t'}"; done
    _zsp+=("$_zsp_s")
}

# zb_unclear_parse_v <var> <line> — rc 0 when <line>, as zb_unclear_from_records_v
# draws a question record, is a readable question:
# "<id><TAB><quote><TAB><readings><TAB><assumed><TAB>one" into <var>. A question
# with no assumption is none.
zb_unclear_parse_v() {
    local -n _zup="$1"; local _zup_id _zup_r _zup_q _zup_rd _zup_a
    _zup=""
    [[ "$2" =~ $_ZB_UNCLEAR_ONE_RE ]] || return 1
    _zup_id="${BASH_REMATCH[1]}"; _zup_r="${BASH_REMATCH[2]}"
    [[ "$_zup_r" =~ $_ZB_UNCLEAR_ASSUMED_RE ]] || return 1
    _zup_r="${BASH_REMATCH[1]}"; _zb_unclear_trim_v _zup_a "${BASH_REMATCH[3]}"
    [[ "$_zup_r" == *"|"* ]] || return 1
    _zb_unclear_trim_v _zup_q "${_zup_r%%|*}"; _zb_unclear_trim_v _zup_rd "${_zup_r#*|}"
    _zup_rd="${_zup_rd%|}"; _zb_unclear_trim_v _zup_rd "$_zup_rd"
    _zup_q="${_zup_q#[\"“]}"; _zup_q="${_zup_q%[\"”]}"; _zb_unclear_trim_v _zup_q "$_zup_q"
    [[ -n "$_zup_q" && -n "$_zup_rd" && -n "$_zup_a" ]] || return 1
    _zup="$_zup_id"$'\t'"$_zup_q"$'\t'"$_zup_rd"$'\t'"$_zup_a"$'\t'one
}

# The reports' side — the questions section every report shows, from the
# stages' records — is in unclear-report.sh.
# shellcheck source=unclear-report.sh
source "${BASH_SOURCE[0]%/*}/unclear-report.sh"

# zb_unclear_from_records_v <uq-var> <dropped-var> <records_file> — a stage's
# questions, from its records (#2678; intake's, and since #2679 every stage's
# that keeps them — one shape): <uq-var> the open ones, a JSON array of
# UNCLEAR lines under each record's id; <dropped-var> those its check closed
# this try (id, verdict — answered or not needed —, why, quote, question).
zb_unclear_from_records_v() {
    local -n _iqr_u="$1" _iqr_d="$2"; local _o
    _iqr_u="[]"; _iqr_d="[]"
    [[ -s "$3" ]] || return 0
    _o="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --arg run "${ZBUILD_RUN_ID:-}" --argjson try "${ZBUILD_STAGE_TRY:-0}" "$ZB_REC_JQ"'
        [.records[]? | select(rec_isfinding and (.fields.type // "") == "question")] as $q
        # The one form people read (scripts/lib/unclear.sh), from the record:
        # its quote, its readings and the reading it took.
        # Its words and their quote ($s, from rec_said): its latest while open;
        # closed, those before the close gave its answer.
        | def line($s): ($s.text | sub("\\s+—\\s+ACCEPTED IF:.*$"; "") | capture("^(?<r>.*?)[;,]?\\s*ASSUMED:\\s*(?<a>.*)$"; "i") // {r: $s.text, a: ""}) as $p
            | "UNCLEAR \(.id) | \"\($s.quote)\" | \($p.r) | ASSUMED: \($p.a)";
          def line: line(rec_said[-1]);
        ([$q[] | select(rec_live) | line]),
          ([$q[] | select(.state == rec_closeto) | (.history | last) as $h | select(($h.run // "") == $run and ($h.try // 0) == $try)
            | ($h.text // "") as $w
            | {id, verdict: (if ($w | ascii_downcase | startswith("not needed")) then "not needed" else "answered" end),
               why: ($w | sub("^(answered|not needed)\\s*:\\s*"; ""; "i")), quote: rec_quote, question: line(rec_said | if $h.text != null and length > 1 then .[-2] else .[-1] end)}])' "$3" 2>/dev/null)" || return 0
    _iqr_u="${_o%%$'\n'*}"; _iqr_d="${_o#*$'\n'}"
    [[ "$_o" == *$'\n'* ]] || _iqr_d="[]"
}
