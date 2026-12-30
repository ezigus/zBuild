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
#   rec_said          each of its words in turn, with the quote given with them
#   rec_quote         the quote of its latest words ("" when none was given)
#   rec_fields        its fields, its quote that of its latest words
#   rec_was($by)      (in a view) changed since <by> last answered it: its
#                     words then ("" unknown); else null (a commit alone is no change)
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
#                     field: the stamp of it), compared for sameness here
#                     (only the waits read a stamp's time). A refusal the
#                     stage answered counts only once its check has seen the
#                     answer (its answered field: the answer's word and text —
#                     what it says, never its run and try, which start again on
#                     each dispatch).
#   rec_findkind      the finding kind's name; rec_isfinding: a record of it
#   rec_live          a finding in a state its kind does not close
#   rec_closeto       the state its raiser closes a finding in: the first
#                     closed state no move leaves — a closed finding never
#                     comes back (D-3, ADR-068 §3)
# These read the finding kind and its states from the kinds' definitions
# (record-rules.sh: finding in config/records, each other kind beside the stage
# file that names it; audit F27, A2), the standard the record writer checks
# every write against (ADR-077 §2): the kind whose about holds a record's id,
# its first state, its states not closed, and its closed states no move leaves.
# jq is given each definition as a named input, as the writer is
# given them: pass "${ZB_REC_RULES_ARGS[@]}" to every jq that uses them. One
# not given them stops, saying so. The files, each named for its kind, are
# ZB_REC_RULES_FILES; listed by the shell, with no process (ADR-065).
ZB_REC_RULES_ARGS=() ZB_REC_RULES_FILES=()
_zb_rec_rules_args() {
    local f k
    declare -F zb_record_rules_files_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-rules.sh"
    zb_record_rules_files_v ZB_REC_RULES_FILES
    for f in "${ZB_REC_RULES_FILES[@]}"; do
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
# A record waiting on its raiser (raiser_owes) takes anew a field its kind marks anew (ADR-077 §8).
def rec_anew($K; $k): .state as $s | ((($K.raiser_owes // []) | index($s)) != null and $K.fields[$k].anew == true);
def rec_raiser($by): ((.fields // {}) | objects) as $f | (if (($f.type // "") | IN("question", "note")) then "check" elif $f.raised == "reply" then $by else $f.raised // $f.check // $by end);
# Raised by its stage <by> itself, no check: nothing but the stage reads an answer to it, so it is closed, never answered.
def rec_handed($by): rec_raiser($by) == $by;
def rec_closeto: $__zbf.backs[0];
def rec_standsto: $__zbf.stands;
def rec_knockedto: $__zbf.knocked;
def rec_checkwords: "\(rec_standsto), \(rec_knockedto) or \(rec_closeto)";'
# shellcheck disable=SC2016,SC2034  # jq, not shell; read by the files that source this one
# A status given by a stage that answers the change names the branch's commit too,
# "<stamp>@<commit>" (rec_at_commit), and stands only at that commit; with no
# commit known it stands (ADR-077 §5). An answer: rec_current(<its record's lastmove>).
ZB_REC_LASTMOVE_JQ='def rec_lastmove: ((.history // []) | last | .stamp) // .born;
def rec_at_commit: . + (($ENV.ZBUILD_BRANCH_COMMIT // "") | if . == "" then "" else "@" + . end);
def rec_current($lm): (.after | tostring) as $a | ($a | index("@")) as $i
  | if $i == null then $a == $lm
    else $a[:$i] == $lm and (($ENV.ZBUILD_BRANCH_COMMIT // "") as $c | $c == "" or $a[$i + 1:] == $c) end;'
# shellcheck disable=SC2016,SC2034  # jq, not shell; also read alone, with no kinds given
ZB_REC_SAID_JQ='# A quote belongs to the words it was given with (ADR-077 §9): each note that
# gives a record words gives their quote, or none; a note with a quote and no
# words quotes the words it is under. A file saved before keeps the quote in
# the field: the quote of the words it was saved with.
def rec_said: (if (.fields | type) == "object" then .fields.quote // "" else "" end | tostring) as $fq
  | reduce ((.history // [])[] | objects) as $h ([{text: .text, quote: $fq}];
      if $h.text != null then . + [{text: $h.text, quote: (($h.quote // "") | tostring)}]
      elif $h.quote != null then .[-1].quote = ($h.quote | tostring)
      elif $h.field == "quote" then .[-1].quote = $fq else . end);
def rec_quote: rec_said[-1].quote;
# A quote without the label of its place (code:, test:, …; ADR-077 §9): <file> | <line> as read.
def rec_qplain: tostring | sub("^[a-z]+(-[a-z]+)*:\\s+(?=[^|]*[^\\s|]\\s+\\|)"; "");
# Its fields as they stand: its quote that of its latest words.
def rec_fields: rec_quote as $q | (.fields | objects) | if $q == "" then del(.quote) else .quote = $q end;
'
# shellcheck disable=SC2016,SC2034
ZB_REC_JQ="$ZB_REC_LASTMOVE_JQ$ZB_REC_NAMES_JQ$ZB_REC_SAID_JQ"'def f_about: [.fields.about | strings | select(. != "")];
def f_kinds: [.fields.fix | strings | splits(" +") | select(. != "")];
# A problem with a record the stage was shown (type handed), judged by what it
# says, one rule for every stage, in the shared reader: about a record the call
# was shown ($shown, or its own, $mine: id -> its record), naming a kind the
# stage does not make (" <kinds> "). Its problem, or null.
def rec_handed_bad($own; $shown; $mine): [f_kinds[] | select(. as $k | $own | contains(" \($k) "))] as $m | (f_about[0] // "") as $a
  | if $a == "" then "\(.code) is about nothing: about: <the id of the record it is about>"
    elif $shown[$a] == null and $mine[$a] == null then "\(.code) is about \($a), which you were not shown: about: <the id of a record you were shown>"
    elif (f_kinds | length) == 0 then "\(.code) names no kind to change: fix: <the kind that must change>"
    elif ($m | length) > 0 then "\(.code) names \($m | join(", ")), a kind you make: fix your own records yourself, and name on fix: the kind that must change"
    else null end;
def rec_qnorm: tostring | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "");
# A note is a finding its raiser does not hold against the change (audit C1):
# the same claim as the finding it was or becomes. A claim is one check:
# findings of two checks are never one raised again.
def f_claim: [(.fields.type // "" | if . == "note" then "finding" else . end), (.fields.about // ""), (f_kinds | unique | join(" ")), (rec_quote | rec_qnorm), (.fields.check // "")];
# A closed finding is never reopened: a problem that comes back is a new
# record, under a new id (F19; D-3, decided with the user 2026-12-15).
def f_same($recs): f_claim as $k | first(($recs[]? | objects | select((.fields.about // "") == $k[1] and rec_isfinding and f_claim == $k and rec_live)), null);
def rec_raise($have): f_same($have) as $r | if $r == null then . else empty end;
def rec_words: (([.history[]? | .text // empty] | last) // .text);
# What a quote of the record may copy (ADR-077 §9): its latest words and the words of its fields.
def rec_qwords: [rec_words, ((.fields // {}) | del(.quote) | [.. | strings][])] | join(" ");
def rec_was($by): ((.answers // []) | map(select(.by == $by)) | last | .after // null) as $a
  | if $a == null then null else ($a | tostring | split("@")[0]) as $at
    | if $at == rec_lastmove or any((.statuses // [])[]; .by == $by) then null
      else ([(.history // []) as $h | range(0; $h | length) | select($h[.].stamp == $at)] | first) as $i
        | if $i == null then "" else (([.history[0:$i + 1][] | .text // empty] | last) // .text0 // "") end end end;
def rec_answer_unseen($d): . as $f | ([$d.answers[]? | select(.id == $f.id and .by == $d.by)] | last) as $a
  | $a != null and ("\($a.state)|\($a.text)" != ($f.fields.answered // ""));
def rec_unseen_about($d; $cp): [$d.records[]? | select(rec_live
  and ((.fields.check // "") | startswith($cp)) and rec_answer_unseen($d)) | f_about[0] // empty];
def rec_found_by($d; $cp): . as $r | any($d.records[]?; rec_isfinding and rec_live
  and ((.fields.check // "") | startswith($cp)) and (f_about[0] // "") == $r.id);
def rec_held($d; $cp): . as $r | ($r | rec_lastmove) as $lm
  | any($d.answers[]?; .id == $r.id and .by == $d.by and .of == $r.born and rec_current($lm) and .state == "holds")
    or any($d.records[]?; (.fields.judged // "") == $lm and (f_about[0] // "") == $r.id
      and ((.fields.check // "") | startswith($cp)) and rec_live
      # ADR-067 §7: the stage answered the refusal and its check has not seen it.
      and (rec_answer_unseen($d) | not));'
