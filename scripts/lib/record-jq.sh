#!/usr/bin/env bash
# scripts/lib/record-jq.sh — the shared readings of a record, for every stage's
# jq and every reader of records (#2678, ADR-077): one meaning each, never
# written again in a stage. Put before a program: jq "$ZB_REC_JQ"'<program>'.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_RECORD_JQ_LOADED:-}" ]] && return 0
_ZB_RECORD_JQ_LOADED=1

#   f_about           (a finding) the records its entries are about, each once,
#                     in order (audit D5/F22: a finding holds back only these)
#   f_kinds           (a finding) the kinds its entries say must change
#   rec_chg           its latest change: {i: its place in the history, s: its stamp}
#                     — a move, a field change, or a note that changes its words
#                     (a note that leaves them as they are, or a status, is none)
#   rec_lastmove      the stamp of its latest change
#   rec_status        a history entry that is a status (a holds note), not words
#   rec_words         its words: its latest text that is not a status
#   rec_answer_unseen($d)  (a finding) the stage answered it, and its check
#                     has not yet judged with that answer before it
#   rec_unseen_about($d; $cp)  the records the open findings of a check ($cp)
#                     with an unseen answer are about: each brings its check back
#   rec_held($d; $cp) judged since its latest change: a holds note after it in its
#                     history, or an open finding of $d (a records file) whose
#                     check starts with $cp, about it, that judged that change
#                     (its judged field: the stamp of it). A stamp is no time:
#                     it is compared for sameness, never for order. A refusal
#                     the stage answered counts only once its check has seen
#                     the answer (its answered field: the answer's word and
#                     text — what it says, never its run and try, which start
#                     again on each dispatch).
# shellcheck disable=SC2016,SC2034  # jq, not shell; read by the files that source this one
ZB_REC_JQ='def f_about: reduce ((.fields.kinds // [])[]? | objects | (.about // [])[]?) as $i ([]; if index([$i]) then . else . + [$i] end);
def f_kinds: reduce ((.fields.kinds // [])[]? | objects | .kind | strings) as $k ([]; if index([$k]) then . else . + [$k] end);
def rec_status: .noted == true and ((.text // "") | test("^\\s*holds\\b"; "i"));
def rec_chg: . as $r | reduce (.history // [] | to_entries[]) as $e ({w: $r.text, i: -1, s: null};
    $e.value as $h
    | if $h.noted != true then .i = $e.key | .s = $h.stamp | (if ($h.text // null) != null then .w = $h.text else . end)
      elif ($h | rec_status) then .
      elif ($h.text // null) != null and $h.text != .w then .i = $e.key | .s = $h.stamp | .w = $h.text
      else . end);
def rec_lastmove: (rec_chg | .s) // .born;
def rec_words: (([.history[]? | select(rec_status | not) | .text // empty] | last) // .text);
def rec_answer_unseen($d): . as $f | ([$d.answers[]? | select(.id == $f.id and .by == $d.by)] | last) as $a
  | $a != null and ("\($a.state)|\($a.text)" != ($f.fields.answered // ""));
def rec_unseen_about($d; $cp): [$d.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed")
  and ((.fields.check // "") | startswith($cp)) and rec_answer_unseen($d)) | f_about[0] // empty];
def rec_held($d; $cp): . as $r | ($r | rec_chg) as $c | ($c.s // $r.born) as $lm
  | ([.history // [] | to_entries[] | select(.value | rec_status) | .key] | last // -1) as $hi
  | ($hi > $c.i) or any($d.records[]?; .kind == "finding" and (.state == "open" or .state == "confirmed")
      and ((.fields.check // "") | startswith($cp)) and (f_about[0] // "") == $r.id and (.fields.judged // "") == $lm
      # ADR-072 §5: the stage answered the refusal and its check has not seen it.
      and (rec_answer_unseen($d) | not));'
