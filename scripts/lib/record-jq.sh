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
#   f_kinds           (a finding) the kinds that must change (fix: one or
#                     more words; a failing test names test and change)
#   rec_lastmove      the stamp of its latest change: every history entry is
#                     one — its making, a move, a field change, new words (audit
#                     A2, F3: there are no notes; the library reads it too)
#   rec_words         its words: the latest its history gives, else its own
#   f_claim           (a finding) the claim it makes (audit A2, F20/D10): its
#                     type, the record it is about, the kinds that must change
#                     (in any order)
#                     and its quoted line — never its words
#   f_same($recs)     (a finding) the record of $recs that makes the same
#                     claim; one the check overturned never is (F19: raised
#                     again, it is a new record)
#   rec_raise($have)  (a new finding op) the changes raising it makes, by its
#                     claim among $have: none when one stands, else the op
#                     itself — a closed or overturned finding is never
#                     raised again under its id (F19, D-3)
#   rec_answer_unseen($d)  (a finding) the stage answered it, and its check
#                     has not yet judged with that answer before it
#   rec_unseen_about($d; $cp)  the records the open findings of a check ($cp)
#                     with an unseen answer are about: each brings its check back
#   rec_found_by($d; $cp) an open finding of $d whose check starts with $cp
#                     is about it: that check judges it, removed or not
#                     (#2775, ADR-068 §6)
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
#   rec_findkind      the finding kind's name; rec_isfinding: a record of it
#   rec_live          a finding in a state its kind does not close
#   rec_closeto       the state its raiser closes a finding in: the first
#                     closed state no move leaves — a closed finding never
#                     comes back (D-3, ADR-068 §3)
# These read the finding kind and its states from the kinds' definitions in
# config/records (audit F27, A2), the standard the record writer checks every
# write against (ADR-077 §2): the kind whose about holds a record's id, its
# first state, its states not closed, and its closed states no move leaves.
# jq is given each definition as a named input, as the writer is
# given them: pass "${ZB_REC_RULES_ARGS[@]}" to every jq that uses them. One
# not given them stops, saying so. The list is made by globbing the folder:
# no process (ADR-065).
ZB_REC_RULES_ARGS=()
_zb_rec_rules_args() {
    local f k d="${ZBUILD_RECORD_RULES:-${BASH_SOURCE[0]%/*}/../../config/records}"
    [[ "$d" == /* ]] || d="$PWD/$d"   # kept whole, as the writer keeps its folder
    # The self-grading snapshot (ADR-057 §1) is a whole root: the definitions
    # are copied into it, records/ beside the libraries.
    [[ -n "${ZBUILD_RECORD_RULES:-}" || -d "$d" ]] || d="${d%/../../config/records}/records"
    # shellcheck disable=SC2034  # record-file.sh reads it
    ZB_REC_RULES_DIR="$d"
    for f in "$d"/*.json; do
        [[ -f "$f" ]] || continue
        k="${f##*/}"; ZB_REC_RULES_ARGS+=(--slurpfile "zbr_${k%.json}" "$f")
    done
}
_zb_rec_rules_args
# shellcheck disable=SC2016,SC2034  # jq, not shell
# The definitions are read once per jq program, bound to $__zbf (the
# finding kind: its name, first state, live states, the closed states no move leaves,
# and the words a check moves it with: the live state past its first — it
# stands — and the closed state a move still leaves — it was knocked down),
# never on each call: a reading runs for every record compared.
ZB_REC_NAMES_JQ='([$ARGS.named | to_entries[] | select(.key | startswith("zbr_")) | {key: (.key | ltrimstr("zbr_")), value: .value[0]}] | from_entries
  | if . == {} then error("record-jq: the kinds'"'"' definitions were not given to jq: pass ZB_REC_RULES_ARGS") else . end
  # No finding kind: nothing is a finding; the writer names the rules.
  | ([to_entries[] | select(.value.fields.about.holds == "id") | .key][0]) as $k | (if $k == null then {} else .[$k] end) as $f
  | {kind: $k, initial: $f.initial, live: (($f.states // []) - ($f.closed // [])),
     backs: [($f.closed // [])[] as $c | select(any(($f.moves // [])[]; (.from | index($c)) != null) | not) | $c]}
  | .stands = ((.live - [.initial])[0]) | .knocked = ((($f.closed // []) - .backs)[0])) as $__zbf
| def rec_findkind: $__zbf.kind;
def rec_isfinding: .kind == $__zbf.kind;
def rec_initial: $__zbf.initial;
def rec_live: .state as $s | $__zbf.live | index($s) != null;
# Who raised a finding (ADR-077 §5): a question or note its check, whatever it says; else raised (reply: its stage), check:, its stage.
def rec_raiser($by): ((.fields // {}) | objects) as $f | (if (($f.type // "") | IN("question", "note")) then "check" elif $f.raised == "reply" then $by else $f.raised // $f.check // $by end);
# Raised by its stage <by> itself: it closes it, never answers it; any other its check decides.
def rec_handed($by): rec_raiser($by) == $by;
def rec_closeto: $__zbf.backs[0];
def rec_standsto: $__zbf.stands;
def rec_knockedto: $__zbf.knocked;
def rec_checkwords: "\(rec_standsto), \(rec_knockedto) or \(rec_closeto)";'
# shellcheck disable=SC2016,SC2034  # jq, not shell; read by the files that source this one
ZB_REC_LASTMOVE_JQ='def rec_lastmove: ((.history // []) | last | .stamp) // .born;'
# shellcheck disable=SC2016,SC2034
ZB_REC_JQ="$ZB_REC_LASTMOVE_JQ$ZB_REC_NAMES_JQ"'def f_about: [.fields.about | strings | select(. != "")];
def f_kinds: [.fields.fix | strings | splits(" +") | select(. != "")];
def rec_qnorm: tostring | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "");
# A note is a finding its raiser does not hold against the change (audit C1):
# the same claim as the finding it was or becomes. A claim is one check:
# findings of two checks are never one raised again.
def f_claim: [(.fields.type // "" | if . == "note" then "finding" else . end), (.fields.about // ""), (f_kinds | unique | join(" ")), ((.fields.quote // "") | rec_qnorm), (.fields.check // "")];
# A closed finding is never reopened: a problem that comes back is a new
# record, under a new id (F19; D-3, decided with the user 2026-12-15).
def f_same($recs): f_claim as $k | first(($recs[]? | objects | select((.fields.about // "") == $k[1] and rec_isfinding and f_claim == $k and rec_live)), null);
def rec_raise($have): f_same($have) as $r | if $r == null then . else empty end;
def rec_words: (([.history[]? | .text // empty] | last) // .text);
def rec_answer_unseen($d): . as $f | ([$d.answers[]? | select(.id == $f.id and .by == $d.by)] | last) as $a
  | $a != null and ("\($a.state)|\($a.text)" != ($f.fields.answered // ""));
def rec_unseen_about($d; $cp): [$d.records[]? | select(rec_live
  and ((.fields.check // "") | startswith($cp)) and rec_answer_unseen($d)) | f_about[0] // empty];
def rec_found_by($d; $cp): . as $r | any($d.records[]?; rec_isfinding and rec_live
  and ((.fields.check // "") | startswith($cp)) and (f_about[0] // "") == $r.id);
def rec_held($d; $cp): . as $r | ($r | rec_lastmove) as $lm
  | any($d.answers[]?; .id == $r.id and .by == $d.by and .of == $r.born and .after == $lm and .state == "holds")
    or any($d.records[]?; (.fields.judged // "") == $lm and (f_about[0] // "") == $r.id
      and ((.fields.check // "") | startswith($cp)) and rec_live
      # ADR-067 §7: the stage answered the refusal and its check has not seen it.
      and (rec_answer_unseen($d) | not));'
