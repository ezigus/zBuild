#!/usr/bin/env bash
# scripts/lib/record-file.sh — each stage's own records, by the engine's
# standards (#2675, #2677, ADR-077).
#
# A record is {id, kind, text, by, state, fields, history, born}. A stage keeps its
# records in its own file — its one output file, after its verdict (#2754):
# {output: 1, outcome, reason, data, by, next, records, answers} — which no
# other stage writes; it answers other stages' records in it. A kind's states,
# moves, answer words and fields come from its rules file (record-rules.sh
# lists them), which names no stage: a record's raiser makes every move and
# sets every field, and any other stage answers. `next` holds each code's next
# number, so an id is never given twice. Every write is checked, written to <file>.tmp and moved: a
# refused change leaves the file as it was. History entries and answers carry
# the run (ZBUILD_RUN_ID) and the try (ZBUILD_STAGE_TRY); no clock.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_FILE_LOADED:-}" ]] && return 0
_ZB_RECORD_FILE_LOADED=1
# The shared readings of a record, for every stage's jq (#2678).
# shellcheck source=record-jq.sh
source "${BASH_SOURCE[0]%/*}/record-jq.sh"
# What each stage's manifest lets it write (audit F6, F16).
# shellcheck source=record-decl.sh
source "${BASH_SOURCE[0]%/*}/record-decl.sh"

# Its own folder, made absolute by the shell: no subshell each time it loads
# (ADR-065; every stage that keeps records loads it).
_ZB_REC_DIR="${BASH_SOURCE[0]%/*}"; [[ "$_ZB_REC_DIR" == "${BASH_SOURCE[0]}" ]] && _ZB_REC_DIR=.
[[ "$_ZB_REC_DIR" == /* ]] || _ZB_REC_DIR="$PWD/$_ZB_REC_DIR"
# Where the definitions are, for a message: record-jq.sh lists them
# (ZB_REC_RULES_FILES, one rule for both).
_ZB_REC_RULES="${ZBUILD_RECORD_RULES:-config/records and config/stages}"

# The message is kept too (_ZB_REC_ERR), for a caller that would otherwise
# start a subshell to read it (ADR-065).
_ZB_REC_ERR=""
_zb_rec_fail() { _ZB_REC_ERR="$1"; printf 'record-file: %s\n' "$1" >&2; return 1; }
# What to do about a file that cannot be used: never start it again.
_ZB_REC_FIX="put back its saved copy (the run's state branch) once zb_rec_check finds it sound: never start it again, which would give its ids again (with no saved copy yet, no id of it has reached people: move it aside to start it again)"
_zb_rec_broken() { _zb_rec_fail "$1 is not a records file ($2): zb_rec_check $1 names why; $_ZB_REC_FIX"; }

# The shape of a records file, with no rules: a file not of it cannot be used.
_ZB_REC_JQ_BASE="$ZB_REC_LASTMOVE_JQ"'
def sound: type == "object" and .output == 1 and (.by | type) == "string" and (.by | test("^[a-z][a-z0-9_-]*\\z"))
  and (.records | type) == "array" and (.answers | type) == "array" and ((.next // {}) | type) == "object"
  and all((.next // {})[]; type == "number" and . == floor and . >= 0 and . <= 1e15)
  and all((.next // {}) | keys[]; test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}\\z"))
  and all(.records[]; type == "object" and (.id | type) == "string" and (.id | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]{1,15}\\z")) and (.kind | type) == "string"
    and (.text | type) == "string" and (.born | type) == "string" and .born != "" and (.state | type) == "string" and (.fields | type) == "object" and all(.fields | keys[]; test("^[a-z][a-z_]*\\z")) and (.history | type) == "array"
    and all(.history[]; type == "object" and (.stamp | type) == "string" and .stamp != "" and (.state | type) == "string"))
  and (.by as $fb
    | all(.answers[]; type == "object" and (.id | type) == "string" and (.kind | type) == "string" and .by == $fb
      and (.of | type) == "string" and (.after | type) == "string" and (.state | type) == "string" and (.seen | type) == "string"))
  and ([.records[].id] | length == (unique | length));
def parsed($raw): [$raw | try fromjson catch empty];
# #2754: the one output file of a stage, holding only its verdict (a try that
# wrote no records), holds no records: read as an empty records part.
def vonly: type == "object" and .output == 1 and has("outcome") and (has("by") or has("next") or has("records") or has("answers") | not);
def store($raw): parsed($raw) | if length == 1 and (.[0] | vonly) then .[0] + {by: "", next: {}, records: [], answers: []}
  elif length == 1 and (.[0] | sound) then .[0] else null end;
# What names the record an answer answered, beyond its id (which a file put
# back from its saved copy may give again): the stamp it was made with, a short
# mark of the writing process and a random number, so no other record shares it.
def birth: .born;
# The stamp of its latest change (its making counts as one): the shared
# reading every stage uses (rec_lastmove, audit A2: one definition).
def lastmove: rec_lastmove;
def idok($i): ($i | type) == "string" and ($i | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]{1,15}\\z"));
# The prefix of a file: the first it was written with.
def fprefix: (.records[0].id // first((.next // {}) | keys_unsorted[]) // null) | if . == null then null else .[0:2] end;
def words: if length < 2 then join("") else (.[:-1] | join(", ")) + " or " + .[-1] end;
# A kind'"'"'s answer words, said when a word is not one: whoever finds a record
# wrong raises a finding about it (there are no verdicts).
def answered($k; $w): "a \($k) is answered \(words), not \($w): raise a finding to say it is wrong";
'
# A file whose record holds a field its kind
# has not (the form before audit A2, a kinds field), cannot be used either: it
# is read and written by the rules (D-3, decided with the user 2026-12-15).
_ZB_REC_JQ_KNOWN='def zbrules: [$ARGS.named | to_entries[] | select(.key | startswith("zbr_")) | {key: (.key | ltrimstr("zbr_")), value: .value[0]}] | from_entries;
def known: zbrules as $R | if $R == {} then true else all(.records[]; $R[.kind] as $K | $K == null or all(.fields | keys[]; ($K.fields // {})[.] != null)) end;
'
# The kinds' rules, read as inputs (each file its kind's name), then the changes
# every write is made of: a change applied to a file (.) yields {store, out} or {error}.
_ZB_REC_JQ_RULES='(reduce inputs as $r ({}; .[input_filename | split("/") | last | rtrimstr(".json")] = $r)) as $rules
| def kind($k): $rules[$k];'
# What a text field holds, as its kind's rules say (holds; audit A2,
# 2026-12-11): the id of one record (id) or kinds of the rules, one or more
# words (kind; a failing test: test change, decided with the user). Needs
# the rules' kind(); used by every write and by the check.
_ZB_REC_JQ_ITEMS='
def itemserr($spec; $kname; $f; $v):
  if $spec.holds == "id" and (($v | type) != "string" or (idok($v) | not)) then "a \($kname)'"'"'s \($f) is the id of one record"
  elif $spec.holds == "kind" and (($v | type) != "string" or ([$v | splits(" +") | select(. != "")] | length == 0 or any(.[]; kind(.) == null)))
  then "a \($kname)'"'"'s \($f) names kinds of the rules, as words"
  else null end;'
_ZB_REC_JQ_DEFS="$_ZB_REC_JQ_BASE$_ZB_REC_JQ_ITEMS"'
# What a file asks of its readers: its records as they stand — each one'"'"'s id,
# kind, state, fields and words — its findings and its answers aside (#2678).
# "asked" is the stamp of the write that last changed it.
# What is asked: every record but those about another record (findings), by the kind file.
def askview: [.records[] | select((kind(.kind).fields.about.holds // null) != "id") | {id, kind, state, fields, w: rec_words}];
def at($id): (.records | map(.id == $id) | index(true));
def hist($s): {state: $s, by: $by, run: $run, try: $try};
def hist($s; $st): hist($s) + {stamp: $st};
def notstage($b): if ($b | IN("raiser", "any", "engine")) or ($b | test("^[a-z][a-z0-9_-]*$") | not) or ($b | contains("\n"))
  then "\($b | tojson) is not a name in config/stages: give the name of this stage" else null end;
def codeok($c): ($c | type) == "string" and ($c | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}$")) and ($c | contains("\n") | not);
def fixnext: reduce ([.records[].id | split("-") | select(length == 2)] | group_by(.[0])[]
    | {p: .[0][0], n: ([.[][1] | select(length <= 15) | . as $d | tonumber? | select(tostring == $d and . == floor and . >= 0)] | max // 0)}) as $h (.next |= (. // {}); .next[$h.p] = ([.next[$h.p] // 1, $h.n + 1] | max));
# A value sits a few levels deeper in a file than on its own; jq reads no JSON
# past 256 levels, so a value is kept far below that.
def deep($v): ([$v | paths | length] | max // 0) > 64;
# A list field marked within <field> holds pieces of work, each written
# "<what it does> — serves <ids>", every id one the record holds in <field> (a list, or one id)
# (ADR-077 §2): a piece nothing serves, or one that serves another record, is refused.
def recids: [scan("(?<![A-Za-z0-9-])[A-Z]{2}[A-Z][A-Z0-9]{2,3}(?:-[0-9]+)?(?![A-Za-z0-9-])")];
def withinerr($K; $fl):
  first(($K.fields // {}) | to_entries[] | select(.value.within != null) | .value.within as $w
    | ([$fl[$w] // [] | if type == "array" then .[] else . end | tostring] | join(" ") | recids) as $sv
    | ($fl[.key] // []) | to_entries[] | (.key + 1) as $n | (.value | tostring) as $p
    | ((($p | capture("^(?<does>.*?\\S)\\s*(?:—|–|--?)\\s*serves:?\\s+(?<ids>.+)$"; "i")) // null)) as $c
    | if $c == null or ($c.ids | recids | length) == 0 then "piece \($n) (\($p)) serves nothing: write it <what it does> — serves <the records it serves, from \($w)>"
      else [$c.ids | recids[] | . as $i | select($sv | any(. as $s | $s == $i or ($s | startswith($i + "-"))) | not)] as $out
        | if ($out | length) > 0 then "piece \($n) (\($c.does)) serves \($out | join(", ")), which the record does not serve: its \($w) are \($sv | join(", "))" else empty end end) // null;
def fielderr($K; $kname; $f; $v):
  $K.fields[$f] as $spec
  | if $K == null then "the rules have no kind \($kname)"
    elif $spec == null then "a \($kname) has no field \($f)"
    elif itemserr($spec; $kname; $f; $v) != null then itemserr($spec; $kname; $f; $v)
    elif deep($v) then "\($kname) field \($f) is nested more than 64 levels"
    elif any($v | ..; type == "object" and has("id") and has("kind")) then "\($kname) field \($f) holds an object with an id and a kind, the shape of a record"
    elif any($v | ..; type == "number" and (isnan or isinfinite)) then "\($kname) field \($f) holds a number JSON cannot keep (NaN or infinite)"
    elif ($v | type) != $spec.type then "\($kname) field \($f) takes a \($spec.type), not a \($v | type)"
    else null end;
def movesfrom($K; $s): "moves from \($s): " + ([$K.moves[] | select(.from | index($s)) | .to] | if length == 0 then "none" else join(", ") end);
# A not-mine answer re-points its finding by kind (#2677 step 4; audit D1):
# to the kind that must change (fix).
def noteerr($n; $what): if ($n | type) != "object" then "\($what) must be an object"
  elif any($n | keys[]; IN("text", "why", "accepted_if", "quote", "fix") | not) then "\($what) keeps only text, why, accepted_if, quote and fix"
  elif any($n | to_entries[] | select(.key != "fix") | .value; type != "string") then "\($what) keeps text only"
  elif $n | has("fix") and (($n.fix | type) != "string" or ([$n.fix | splits(" +") | select(. != "")] | length == 0 or any(.[]; kind(.) == null))) then "each word of an answer'"'"'s fix is a kind of the rules"
  else null end;
# $num: the number a raiser that numbers its own ids gives (#2678): exactly the
# next one; null takes the next. The next comes from this file only (audit F5):
# nothing elsewhere sets a number.
# What the manifest of the stage does not let it write ($d from _zb_rec_decl_v):
# another prefix, a kind it does not create, a type it does not declare, a
# missing required field, a field its type does not list: {id, msg}, or null.
def declerr($d):
  first(.records[] as $r
    | (if $r.id[0:2] != $d.prefix then "\($r.id): ids here start with \($d.prefix)"
       elif ($d.creates | index($r.kind)) == null then "\($r.id): \($r.kind) is no kind this file holds; it holds \($d.creates | join(", "))"
       else ($d.types[$r.kind] // {}) as $T | ($r.fields.type // null) as $t
         | if $t == null then null
           elif $T[$t] == null then "\($r.id): \($t) is no \($r.kind) type this file holds"
           else (($r.fields | keys - ["type"]) + (if ($r.history[0].quote // "") != "" then ["quote"] else [] end) | unique) as $have
             # A field! is required of a record this write makes new (born under its stamp).
             | ($T[$t].req + (if ($r.born // "") | startswith($stamp + ".") then $T[$t].new // [] else [] end)) as $rq
             | [$rq[] | . as $f | select(($have | index($f)) == null)] as $miss
             | [$have[] | . as $f | select((($T[$t].req + $T[$t].opt + ($T[$t].new // []) + (kind($r.kind).every_type // [])) | index($f)) == null)] as $extra
             | if ($miss | length) > 0 then "\($r.id): a \($t) needs \($miss | join(", "))"
               elif ($extra | length) > 0 then "\($r.id): a \($t) has no field \($extra | join(", "))"
               else null end end end)
    | select(. != null) | {id: $r.id, msg: .}) // null;
def new($k; $code; $text; $fields; $num):
  kind($k) as $K | fprefix as $fp
  | if $K == null then {error: "no kind \($k)"}
    elif codeok($code) | not then {error: "a code is two capital letters and 3 or 4 capital letters or digits, a letter first (TELOCK): \($code | tojson) is not one"}
    elif $fp != null and $code[0:2] != $fp then {error: "\($code): this file'"'"'s records start with \($fp)"}
    elif $text == "" then {error: "a record needs its text"}
    elif ($fields | type) != "object" then {error: "fields must be an object"}
    else (([$fields | to_entries[] | fielderr($K; $k; .key; .value) | select(. != null)][0]) // withinerr($K; $fields)) as $e
      | if $e != null then {error: $e}
        # Never an id the file holds an answer to (a file put back from an older copy).
        else ([.next[$code] // 1, ([.answers[].id | select(startswith($code + "-")) | ltrimstr($code + "-") | tonumber? | select(. == floor)] | max // 0) + 1] | max) as $nx
          | (if $num == null then $nx else $num end) as $n
          | if $nx >= 1e15 then {error: "\($code) ids are used up (15 digits)"}
          # Exactly the next number, a JSON number that jq prints as digits (6.0 is no id).
          elif $num != null and (($num | type) != "number" or ($num | tostring) != ($nx | tostring))
            then {error: "\($code)-\($num | tostring) is not the next id: give \($code)-\($nx), its number as a JSON number, one more than the highest this code has had"}
          else "\($code)-\($n)" as $id
          | {out: $id, store: (.next[$code] = $n + 1
              | "\($stamp).\(.records | length)" as $b
              # A finding names its raiser (ADR-077 §5), read as rec_raiser reads an old one.
              | (if ($K.fields.about.holds // null) == "id" and ($fields | has("raised") | not)
                 then $fields + {raised: ({fields: $fields} | rec_raiser($by))} else $fields end) as $fields
              # Its quote goes on its making note, with its words (ADR-077 §9).
              | ($fields.quote // "") as $nq
              | .records += [{id: $id, kind: $k, text: $text, by: $by, state: $K.initial, fields: ($fields | del(.quote)),
                              history: [hist($K.initial; $b) + (if $nq == "" then {} else {quote: $nq} end)], born: $b}])} end end end;
def new($k; $code; $text; $fields): new($k; $code; $text; $fields; null);
def move($id; $to; $note):
  at($id) as $i
  | if noteerr($note; "a move note") != null then {error: noteerr($note; "a move note")}
    elif $i == null then {error: "no record \($id)"}
    else .records[$i] as $r | kind($r.kind) as $K
      | if $K == null then {error: "the rules have no kind \($r.kind)"}
        elif ($K.states | index($r.state)) == null then {error: "the rules have no state \($r.state) for a \($r.kind)"}
        elif ($K.states | index($to)) == null then {error: "a \($r.kind) has no state \($to)"}
        elif ([$K.moves[] | select(.to == $to and (.from | index($r.state)) != null)] | length) == 0
          then {error: "no move for \($id) from \($r.state) to \($to); \(movesfrom($K; $r.state))"}
        else {out: $id, store: (.records[$i].state = $to
          | .records[$i].history += [hist($to; "\($stamp).\($i).\(.records[$i].history | length)") + $note])} end end;
# A record said again in the state it is in (audit A2, F3: there are no notes):
# new words are a change — they join its history and start it over; the same
# words change nothing.
def reword($id; $at; $note):
  at($id) as $i
  | if noteerr($note; "a rewording") != null then {error: noteerr($note; "a rewording")}
    elif $i == null then {error: "no record \($id)"}
    elif ($note.text // "") == "" then {error: "a rewording needs its text"}
    elif $at != .records[$i].state then {error: "\($id) is \(.records[$i].state) now, not \($at | tostring)"}
    # The same words change nothing, unless they come with another quote (ADR-077 §9).
    elif $note.text == (.records[$i] | rec_words) and (($note.quote // null) == null or $note.quote == (.records[$i] | rec_quote)) then {out: $id, store: .}
    else {out: $id, store: (.records[$i].history += [hist(.records[$i].state; "\($stamp).\($i).\(.records[$i].history | length)") + $note])} end;
def field($id; $f; $v):
  at($id) as $i
  | if $i == null then {error: "no record \($id)"}
    # A quote is given with words, never alone (ADR-077 §9).
    elif $f == "quote" then {error: "a quote goes with the words it is given with: write it under the record'"'"'s words, never as a field change"}
    # null removes the field (a note held again drops its reason, audit D6).
    else .records[$i] as $r | (if $v == null then null else fielderr(kind($r.kind); $r.kind; $f; $v) end) as $e
      # A field changes what the record says: like a move, it voids the statuses given before it;
      # one its kind measures again on every run is written over, no change (ADR-077 §5.4).
      | if $e != null then {error: $e} elif $r.fields[$f] == $v then {out: $id, store: .}
        else {out: $id, store: ((if $v == null then del(.records[$i].fields[$f]) else .records[$i].fields[$f] = $v end)
          | if ((kind($r.kind).measured // []) | index([$f])) != null then .
            else .records[$i].history += [hist($r.state; "\($stamp).\($i).\(.records[$i].history | length)") + {field: $f}] end)} end end;
# An answer to a record, kept here: it never changes the record. It starts
# with its stage, so no answer reads as a record ({"id":…,"kind":…}), and names
# the record it answered ($of, birth above) besides its id. A stage answers its
# own record too (audit A2): the status its check states, or its answer to a
# finding its check raised; never one it raised itself (rec_handed): no check
# reads that answer, so the reader makes it a close (ADR-077 §5); nor one of
# its prefix its file no longer holds.
def answer($id; $k; $w; $seen; $of; $af; $text; $note):
  kind($k) as $K | at($id) as $i
  | if idok($id) | not then {error: "\($id | tojson) is not an id"}
    elif $i != null and (kind(.records[$i].kind).fields.about.holds // null) == "id" and (.records[$i] | rec_handed($by))
      then {error: "\($id) is a finding this file raised itself, with no check to read an answer: it is closed, never answered"}
    elif $i == null and $id[0:2] == fprefix
      then {error: "\($id) is a record of this file, and the file no longer holds it"}
    elif $K == null then {error: "no kind \($k)"}
    elif ($seen // "") == "" then {error: "an answer names the state it saw"}
    elif ($K.states | index($seen)) == null then {error: "a \($k) has no state \($seen)"}
    elif ($of | type) != "string" or $of == "" or ($af | type) != "string" or $af == "" then {error: "an answer names the record it answered: make it from zb_rec_message'"'"'s message"}
    elif ($K.answers | index($w)) == null then {error: ($K.answers | answered($k; $w))}
    elif $text == "" then {error: "an answer needs its text"}
    elif noteerr($note; "an answer") != null then {error: noteerr($note; "an answer")}
    else {out: $id, store: (.answers += [{by: $by, id: $id, kind: $k, state: $w, seen: $seen, of: $of, after: $af, text: $text, run: $run, try: $try} + ($note | del(.text))])} end;
# A message is what zb_rec_message makes: its carried ids, their states, kinds
# and the records they name.
def msgok($m): ($m | type) == "object" and ($m.carries | type) == "array" and all($m.carries[]; type == "string")
  and all(("seen", "kinds", "of", "after") as $f | $m[$f]; type == "object")
  and all($m.carries[] as $c | ($m.seen[$c], $m.kinds[$c], $m.of[$c], $m.after[$c]); type == "string");
def badname($o): [("op", "kind", "code", "text", "id", "to", "at", "field", "state", "seen", "of") as $x
  | select(($o | has($x)) and ($o[$x] | type) != "string") | $x][0];
def change($o):
  if ($o | type) != "object" then {error: "not a change"}
  elif badname($o) != null then {error: "its \(badname($o)) must be text"}
  # A new record made in a state its first state moves to (#2678): made, then
  # moved, in the same change.
  elif $o.op == "new" then new($o.kind // ""; $o.code // ""; $o.text // ""; $o.fields // {}; $o.num) as $r
    | if $r.error or (($o.to // "") == "") then $r
      else ($r.store | move($r.out; $o.to; {})) as $m | if $m.error then $m else {out: $r.out, store: $m.store} end end
  elif $o.op == "move" then (at($o.id // "") as $i
    | if ($o | has("at")) and $i != null and .records[$i].state != $o.at then {error: "\($o.id) is \(.records[$i].state) now, not \($o.at)"}
      else move($o.id // ""; $o.to // ""; $o.note // {}) end)
  elif $o.op == "reword" then reword($o.id // ""; $o.at; $o.note // {})
  elif $o.op == "field" then (at($o.id // "") as $i
    # A field from a reply only fills an empty one.
    | if $o.fresh == true and $i != null and (.records[$i].fields | has($o.field // "")) then {error: "\($o.field) of \($o.id) is set already"}
      else field($o.id // ""; $o.field // ""; $o.value) end)
  # An answer'"'"'s state is its answer word (met, passing…), not the record'"'"'s state.
  elif $o.op == "answer" then answer($o.id // ""; $o.kind // ""; $o.state // ""; $o.seen // ""; $o.of // ""; $o.after // ""; $o.text // ""; $o.note // {})
  else {error: "no change \($o.op)"} end;
def changes($ops):
  if ($ops | type) != "array" then {error: "the changes are not a JSON list"}
  else reduce range(0; $ops | length) as $n ({store: ., outs: []};
      # The same move twice in one write (two findings of one claim raised
      # together, audit A2) is one move.
      if .error then . elif (($ops[$n] | type) == "object" and $ops[$n].op == "move") and any($ops[0:$n][] | objects; .op == "move"
          and .id == $ops[$n].id and .to == $ops[$n].to and .at == $ops[$n].at) then .
      else (.store | change($ops[$n])) as $r
        | if $r.error then {error: "change \($n + 1): \($r.error)"} else {store: $r.store, outs: (.outs + [$r.out])} end end)
    | if .error then . else .store as $st
      # Named by the first change that set a field of the record, as every refused change is, so a take asks again.
      | (first([range(0; $ops | length) as $n | $ops[$n] | objects | select(.op == "field") | {id, n: ($n + 1)}] | unique_by(.id)[] as $c
          | $st.records[] | select(.id == $c.id) | withinerr(kind(.kind); .fields) // empty | "change \($c.n): \($c.id): \(.)") // null) as $we
      | if $we != null then {error: $we} else {store, out: (.outs | join(" "))} end end end;
'

# _zb_rec_update <file> <by> <program> [jq args…] — run <program> (a change: it
# yields {store, out} or {error}) over the file as <by>. One jq reads, checks
# and changes; the new file is written to <file>.tmp and moved. A refused change
# writes nothing (rc 1); a file that cannot be used is rc 2; what the disk or
# the setup refuses (no rules, a folder it cannot make, a write that fails) is
# rc 3, with its reason. Long values reach
# jq on descriptors 3 and 4. _ZB_REC_OUT holds `out`.
_ZB_REC_OUT=""
_zb_rec_update() {
    local _file="$1" _by="$2" _prog="$3" _dir="." _in=/dev/null _absent=true _res _head _try="${ZBUILD_STAGE_TRY:-0}"
    shift 3
    [[ "$_try" =~ ^[0-9]+$ ]] || _try=0
    [[ "$_file" == */* ]] && _dir="${_file%/*}"
    # A file that cannot be used is rc 2, never a refused change (rc 1).
    if [[ -d "$_file" ]]; then _zb_rec_fail "$_file is a folder: move it aside, then $_ZB_REC_FIX"; return 2; fi
    if [[ -L "$_file" ]]; then _zb_rec_broken "$_file" "it is a link: a records file is a plain file"; return 2; fi
    if [[ -e "$_file" && ! -f "$_file" ]]; then _zb_rec_fail "$_file is not a plain file: move it aside, then $_ZB_REC_FIX"; return 2; fi
    if [[ -e "$_file" ]]; then
        [[ -r "$_file" ]] || { _zb_rec_fail "cannot read $_file: make $_file readable"; return 2; }
        [[ -s "$_file" ]] || { _zb_rec_broken "$_file" "it is empty"; return 2; }
        _in="$_file"; _absent=false
    fi
    # #2754 (ADR-067 §1): a verdict older than the stage's latest dispatch is an
    # earlier try's; this write leaves it out, so a try that dies before its own
    # verdict is never read as that try's. The mark is the engine's
    # (stage_dispatch_mark), beside the artifacts, keyed by the stage.
    local _stale=false _mk="${_dir%/*}/runtime/dispatched/${_by//[^A-Za-z0-9._-]/_}"
    [[ "$_absent" == false && -e "$_mk" && "$_mk" -nt "$_file" ]] && _stale=true
    # What the disk or the setup refuses is rc 3, with its reason: never a
    # refused change, never a file to put back.
    if [[ -L "$_file.tmp" || ( -e "$_file.tmp" && ! -f "$_file.tmp" ) || "$_file.tmp" -ef "$_file" ]]; then
        _zb_rec_fail "$_file.tmp is a link, a folder or another name for $_file: move it aside; nothing written"; return 3
    fi
    # What its manifest lets the stage write; with none, the reason, said after
    # the name itself is checked.
    local _decl _dwhy=""
    _zb_rec_decl_v _decl "$_by" "${ZBUILD_PLUGINS_ROOT:-$_ZB_REC_DIR/../../plugins}" || { _dwhy="$_decl: nothing written"; _decl=null; }
    local -a _rf=("${ZB_REC_RULES_FILES[@]}")
    [[ -f "${_rf[0]:-}" ]] || { _zb_rec_fail "no record rules in $_ZB_REC_RULES: nothing written"; return 3; }
    [[ -d "$_dir" ]] || { _res="$(mkdir -p "$_dir" 2>&1)" || { _zb_rec_fail "could not make $_dir: ${_res//$'\n'/ }"; return 3; }; }
    # The file is read whole (--rawfile; -R would split a character across its
    # buffers) and parsed once; the rules are read as inputs. A write's stamp
    # starts with its time in microseconds: which of two changes came first.
    _res="$(jq "${ZB_REC_RULES_ARGS[@]}" -n -rc --rawfile zbraw "$_in" --arg by "$_by" --arg file "$_file" --arg run "${ZBUILD_RUN_ID:-}" --argjson try "$_try" \
        --arg stamp "${EPOCHREALTIME/[.,]/}.$$.$BASHPID.$RANDOM$RANDOM$RANDOM" \
        --argjson absent "$_absent" --argjson stale "$_stale" --argjson decl "$_decl" --arg dwhy "$_dwhy" "$ZB_REC_JQ $_ZB_REC_JQ_RULES $_ZB_REC_JQ_DEFS $_ZB_REC_JQ_KNOWN
        (if \$absent then {output: 1} else parsed(\$zbraw) | if length == 1 and (.[0] | type) == \"object\" and .[0].output == 1 and (.[0] | has(\"by\") or has(\"records\") | not) then .[0] else null end end) as \$zbv
        # #2754: a file with only its verdict gets its records part after it.
        | (if \$zbv != null then \$zbv + {by: \$by, next: {}, records: [], answers: []} else store(\$zbraw) end)
        | if . == null or (known | not) then {broken: true}
          elif notstage(\$by) != null then {error: notstage(\$by)}
          elif \$decl == null then {error: \$dwhy}
          elif .by != \$by then {error: \"\(\$file) holds \(.by)'s records, not \(\$by)'s: a stage writes only its own\"}
          else (. as \$old | fixnext | $_prog
              | if .store == null then . elif (.store | askview) != (\$old | askview) then .store.asked = \$stamp
                elif \$old.asked != null then .store.asked = \$old.asked else . end) end
        # A change never leaves the file one that cannot be used.
        | if .store != null and ((.store | sound) | not) then {error: \"the change would leave the file unusable; nothing written\"} else . end
        # Named by the change that wrote the record (its id is that change's
        # out), as every refusal of a change is, so a take asks again.
        | if .store == null then . else (.store | declerr(\$decl)) as \$de
            | if \$de == null then . else ((.out // \"\" | tostring | split(\" \") | index(\$de.id)) as \$n
                | {error: (if \$n != null then \"change \\(\$n + 1): \\(\$de.msg)\" else \$de.msg end)}) end end
        | if .broken then \"BROKEN\" elif .error then \"ERR \" + (.error | tostring | gsub(\"\\n\"; \" \"))
          else (\"OK \" + (.out // \"\" | tostring | gsub(\"\\n\"; \" \"))), (.store | if \$stale then del(.outcome, .reason, .data) else . end | tojson) end" "$@" "${_rf[@]}" 2>&1)" \
        || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 3; }
    _head="${_res%%$'\n'*}"
    case "$_head" in
        BROKEN) _zb_rec_broken "$_file" "not one JSON object of its shape"; return 2 ;;
        "ERR "*) _zb_rec_fail "${_head#ERR }"; return 1 ;;
        "OK "*) _ZB_REC_OUT="${_head#OK }" ;;
        *) _zb_rec_fail "jq: $_res"; return 1 ;;
    esac
    # No subshell on the way: the reason is asked for only when a step fails.
    local _why
    if ! { printf '%s\n' "${_res#*$'\n'}" > "$_file.tmp"; } 2>/dev/null; then
        _why="$( { : > "$_file.tmp"; } 2>&1)"; _zb_rec_fail "could not write $_file.tmp: ${_why:-the disk may be full}"; return 3
    fi
    # The move is never run twice: a second try that lands would read as failed.
    if ! mv -f "$_file.tmp" "$_file" 2>/dev/null; then
        _zb_rec_fail "could not move $_file.tmp over $_file (the folder's permissions, or a full disk): $_file is as it was"; return 3
    fi
}

# zb_rec_new_v <var> <file> <by> <kind> <code> <text> [fields-json] — a new
# record of <kind> in <by>'s file, in the kind's first state; <var> gets its id,
# the code and the next number (TELOCK-1).
zb_rec_new_v() {
    local -n _zrn_out="$1"
    _zrn_out=""
    _zb_rec_update "$2" "$3" '(parsed($fraw[:-1])) as $f
      | if ($f | length) != 1 then {error: "the fields are not JSON"} else new($kind; $code; $text[:-1]; $f[0]) end' \
        --arg kind "$4" --arg code "$5" --rawfile text /dev/fd/3 --rawfile fraw /dev/fd/4 3<<< "$6" 4<<< "${7:-{\}}" || return
    _zrn_out="$_ZB_REC_OUT"
}

# zb_rec_move <file> <by> <id> <state> [note-json] — move one of <by>'s records
# along its kind's moves; the move, with what was said, joins its history.
zb_rec_move() {
    _zb_rec_update "$1" "$2" '(parsed($nraw[:-1])) as $n
      | if ($n | length) != 1 then {error: "the move note is not JSON"} else move($id; $to; $n[0]) end' \
        --arg id "$3" --arg to "$4" --rawfile nraw /dev/fd/3 3<<< "${5:-{\}}"
}

# zb_rec_field <file> <by> <id> <field> <json-value> — set a field of one of
# <by>'s records, if its kind has it and the value has its type.
zb_rec_field() {
    _zb_rec_update "$1" "$2" '(parsed($vraw[:-1])) as $v
      | if ($v | length) != 1 then {error: "the value of \($f) is not JSON"} else field($id; $f; $v[0]) end' \
        --arg id "$3" --arg f "$4" --rawfile vraw /dev/fd/3 3<<< "$5"
}

# zb_rec_answer <file> <by> <message> <id> <word> <text> [note-json] — <by>
# answers another stage's record, in <by>'s own file: the message (made by
# zb_rec_message) carries it and says its kind, the state <by> was shown and
# the record it names.
zb_rec_answer() {
    _zb_rec_update "$1" "$2" '(parsed($nraw[:-1])) as $n | (parsed($mraw[:-1])) as $mm
      | if ($n | length) != 1 then {error: "the answer note is not JSON"}
        elif ($mm | length) != 1 or (msgok($mm[0]) | not) then {error: "the message is not one zb_rec_message makes: make it with zb_rec_message"}
        else $mm[0] as $m
        | if ($m.carries | index($id)) == null then {error: "\($id) is not in the message"}
          else answer($id; $m.kinds[$id]; $w; $m.seen[$id]; $m.of[$id]; $m.after[$id]; $text[:-1]; $n[0]) end end' \
        --arg id "$4" --arg w "$5" --rawfile mraw /dev/fd/5 --rawfile text /dev/fd/3 --rawfile nraw /dev/fd/4 \
        3<<< "$6" 4<<< "${7:-{\}}" 5<<< "$3"
}

# zb_rec_apply <file> <by> <changes-json> — several changes in one write, all or
# none: a list of {op: "new", kind, code, text, fields, num (the number, given
# by a raiser that numbers its own ids)} | {op: "move", id, to,
# note} | {op: "reword", id, at, note} | {op: "field", id, field, value} |
# {op: "answer", id, kind, state, seen, text, note}. Prints each change's id.
zb_rec_apply() {
    _zb_rec_update "$1" "$2" '(parsed($ops[:-1])) as $o
      | if ($o | length) != 1 then {error: "the changes are not a JSON list"} else changes($o[0]) end' \
        --rawfile ops /dev/fd/3 3<<< "$3" || return
    local -a _ids=()
    read -r -a _ids <<< "$_ZB_REC_OUT"
    (( ${#_ids[@]} )) && printf '%s\n' "${_ids[@]}"
    return 0
}

# _zb_rec_read <file> <program> [jq args…] — a read of one stage's own file: rc 2
# when it cannot be used, said so, never a missing record or an empty list; rc 3
# when jq fails.
_zb_rec_read() {
    local _file="$1" _prog="$2" _res
    shift 2
    if [[ -d "$_file" ]]; then _zb_rec_fail "$_file is a folder: move it aside, then $_ZB_REC_FIX"; return 2
    elif [[ -L "$_file" ]]; then _zb_rec_broken "$_file" "it is a link: a records file is a plain file"; return 2
    elif [[ -e "$_file" && ! -f "$_file" ]]; then _zb_rec_fail "$_file is not a plain file: move it aside, then $_ZB_REC_FIX"; return 2
    elif [[ -e "$_file" && ! -r "$_file" ]]; then _zb_rec_fail "cannot read $_file: make $_file readable"; return 2
    elif [[ -e "$_file" && ! -s "$_file" ]]; then _zb_rec_broken "$_file" "it is empty"; return 2
    elif [[ ! -e "$_file" ]]; then
        _res="$(jq -nrc "$_ZB_REC_JQ_BASE {output: 1, by: \"\", next: {}, records: [], answers: []} | $_prog" "$@" 2>&1)" \
            || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 3; }
    else
        _res="$(jq "${ZB_REC_RULES_ARGS[@]}" -n -rc --rawfile zbraw "$_file" "$_ZB_REC_JQ_BASE $_ZB_REC_JQ_KNOWN store(\$zbraw) as \$zbst | if \$zbst == null or (\$zbst | known | not) then \"BROKEN\" else (\$zbst | $_prog) end" "$@" 2>&1)" \
            || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 3; }
    fi
    case "$_res" in
        BROKEN) _zb_rec_broken "$_file" "not one JSON object of its shape"; return 2 ;;
        "ERR "*) _zb_rec_fail "${_res#ERR }"; return 1 ;;
    esac
    printf '%s\n' "$_res"
}

# zb_rec_get <file> <id> — one of the file's records as JSON; rc 1 when there
# is none, rc 2 when the file cannot be used.
zb_rec_get() {
    _zb_rec_read "$1" '([.records[] | select(.id == $id)][0]) // "ERR no record \($id)"' --arg id "$2"
}

# zb_rec_list <file> [kind] [state] — the file's records, as a JSON array.
zb_rec_list() {
    _zb_rec_read "$1" '[.records[] | select(($k == "" or .kind == $k) and ($s == "" or .state == $s))]' --arg k "${2:-}" --arg s "${3:-}"
}

# zb_rec_keep_kinds <file> <kind>... — drops the file's records of any other
# kind, keeping the file and its numbering (`next`), so no id is given twice
# (D-3: a restored file of a maker that no longer creates a kind). Rc 1 when
# the file cannot be read or written; unchanged then.
zb_rec_keep_kinds() {
    local _f="$1" _o; shift
    _o="$(jq -c "$_ZB_REC_JQ_DEFS"'fixnext | .records |= map(select(.kind | IN($ARGS.positional[])))' "$_f" --args "$@" 2>/dev/null)" \
        && [[ -n "$_o" ]] && printf '%s\n' "$_o" > "$_f.keep.$$" && mv -f "$_f.keep.$$" "$_f"
}

# zb_rec_keep_numbering <file> [dest] — the file with its numbering (`next`) alone:
# no record, answer or result, for a run that starts from nothing, so no id is
# given twice (ADR-077 §4). Rc 1: not a records file; rc 2: read, not written.
zb_rec_keep_numbering() {
    local _f="$1" _to="${2:-$1.keep.$$}" _o
    _o="$(jq -c "$_ZB_REC_JQ_DEFS"'if (.by | type) == "string" and (.records | type) == "array" then fixnext | {output: 1, by, next, records: [], answers: []} else error("not a records file") end' "$_f" 2>/dev/null)" && [[ -n "$_o" ]] || return 1
    { printf '%s\n' "$_o" > "$_to"; } 2>/dev/null || return 2   # 2: read, but not written
    [[ -n "${2:-}" ]] || mv -f "$_to" "$_f"
}

# The view and messages, and the checks, live beside this file (each kept under
# 500 lines, ADR-065); they use the shapes and helpers above.
# shellcheck source=./record-view.sh
source "$_ZB_REC_DIR/record-view.sh"
# shellcheck source=./record-check.sh
source "$_ZB_REC_DIR/record-check.sh"
