#!/usr/bin/env bash
# scripts/lib/record-jq.sh — the shared readings of a record, for every stage's
# jq and every reader of records (#2678, ADR-077): one meaning each, never
# written again in a stage. Put before a program: jq "$ZB_REC_JQ"'<program>'.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_RECORD_JQ_LOADED:-}" ]] && return 0
_ZB_RECORD_JQ_LOADED=1

#   rec_lastmove      the stamp of its latest move or field change (a note is none)
#   rec_status        a history entry that is a status (a holds note), not words
#   rec_words         its words: its latest text that is not a status
#   rec_held($d; $cp) judged since its latest change: a holds note after it in its
#                     history, or an open finding of $d (a records file) whose
#                     check starts with $cp, about it, that judged that change
#                     (its judged field: the stamp of it). A stamp is no time:
#                     it is compared for sameness, never for order.
# shellcheck disable=SC2016,SC2034  # jq, not shell; read by the files that source this one
ZB_REC_JQ='def rec_lastmove: ([.history[] | select(.noted != true)] | last | .stamp) // .born;
def rec_status: .noted == true and ((.text // "") | test("^\\s*holds\\b"; "i"));
def rec_words: (([.history[]? | select(rec_status | not) | .text // empty] | last) // .text);
def rec_held($d; $cp): . as $r | ($r | rec_lastmove) as $lm
  | ([.history | to_entries[] | select(.value.noted != true) | .key] | last // -1) as $li
  | ([.history | to_entries[] | select(.value | rec_status) | .key] | last // -1) as $hi
  | ($hi > $li) or any($d.records[]?; .kind == "finding" and (.state == "open" or .state == "confirmed")
      and ((.fields.check // "") | startswith($cp)) and (.fields.about[0] // "") == $r.id and (.fields.judged // "") == $lm);'
