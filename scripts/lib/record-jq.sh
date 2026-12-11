#!/usr/bin/env bash
# scripts/lib/record-jq.sh — the shared readings of a record, for every stage's
# jq and every reader of records (#2678, ADR-077): one meaning each, never
# written again in a stage. Put before a program: jq "$ZB_REC_JQ"'<program>'.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_RECORD_JQ_LOADED:-}" ]] && return 0
_ZB_RECORD_JQ_LOADED=1

#   f_about           (a finding) the record it is about, as a list of its one
#                     id (none when it names none; audit A2: each id a finding
#                     names is its own finding)
#   f_kinds           (a finding) the kind that must change (fix), as a list
#   rec_lastmove      the stamp of its latest change: every history entry is
#                     one — its making, a move, a field change, new words (audit
#                     A2, F3: there are no notes; the library reads it too)
#   rec_words         its words: the latest its history gives, else its own
#   f_claim           (a finding) the claim it makes (audit A2, F20/D10): its
#                     type, the record it is about, the kind that must change
#                     and its quoted line — never its words
#   f_same($recs)     (a finding) the record of $recs that makes the same
#                     claim; one the check overturned never is (F19: raised
#                     again, it is a new record)
#   rec_raise($have)  (a new finding op) the changes raising it makes, by its
#                     claim among $have: none when one stands, a move back to
#                     open when one is closed, else the op itself (F19: one
#                     overturned is never raised again under its id)
#   rec_answer_unseen($d)  (a finding) the stage answered it, and its check
#                     has not yet judged with that answer before it
#   rec_unseen_about($d; $cp)  the records the open findings of a check ($cp)
#                     with an unseen answer are about: each brings its check back
#   rec_held($d; $cp) judged since its latest change: its stage's own status
#                     on it (a holds answer in $d, a records file, that judged
#                     that change), or an open finding of $d whose check starts
#                     with $cp, about it, that judged that change (its judged
#                     field: the stamp of it). A stamp is no time: it is
#                     compared for sameness, never for order. A refusal the
#                     stage answered counts only once its check has seen the
#                     answer (its answered field: the answer's word and text —
#                     what it says, never its run and try, which start again on
#                     each dispatch).
# shellcheck disable=SC2016,SC2034  # jq, not shell; read by the files that source this one
ZB_REC_LASTMOVE_JQ='def rec_lastmove: ((.history // []) | last | .stamp) // .born;'
# shellcheck disable=SC2016,SC2034
ZB_REC_JQ="$ZB_REC_LASTMOVE_JQ"'def f_about: [.fields.about | strings | select(. != "")];
def f_claim: [(.fields.type // ""), (.fields.about // ""), (.fields.fix // ""),
  ((.fields.quote // "") | tostring | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; ""))];
def f_same($recs): f_claim as $k | [$recs[]? | objects | select(.kind == "finding" and .state != "overturned" and f_claim == $k)][0];
def rec_raise($have): f_same($have) as $r
  | if $r == null then . elif $r.state == "closed" then {op: "move", id: $r.id, at: "closed", to: "open"} else empty end;
def f_kinds: [.fields.fix | strings | select(. != "")];
def rec_words: (([.history[]? | .text // empty] | last) // .text);
def rec_answer_unseen($d): . as $f | ([$d.answers[]? | select(.id == $f.id and .by == $d.by)] | last) as $a
  | $a != null and ("\($a.state)|\($a.text)" != ($f.fields.answered // ""));
def rec_unseen_about($d; $cp): [$d.records[]? | select((.state == "open" or .state == "confirmed")
  and ((.fields.check // "") | startswith($cp)) and rec_answer_unseen($d)) | f_about[0] // empty];
def rec_held($d; $cp): . as $r | ($r | rec_lastmove) as $lm
  | any($d.answers[]?; .id == $r.id and .by == $d.by and .of == $r.born and .after == $lm and .state == "holds")
    or any($d.records[]?; (.state == "open" or .state == "confirmed")
      and ((.fields.check // "") | startswith($cp)) and (f_about[0] // "") == $r.id and (.fields.judged // "") == $lm
      # ADR-072 §5: the stage answered the refusal and its check has not seen it.
      and (rec_answer_unseen($d) | not));'
