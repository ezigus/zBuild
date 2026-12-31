#!/usr/bin/env bash
# scripts/lib/record-reply.sh — one plain-line reply form for every stage, and
# one parser that turns it into changes to the stage's own records (#2676,
# #2677, ADR-067 §5).
#
# A model never writes JSON (ADR-067 §5): it writes these lines, and the engine
# writes the records.
#   <CODE>: <first state> — <text>   a new record of the stage's own (TELOCK:
#                                    open — …); the file gives the number
#   <ID>: <state> — <text>           on the stage's own record: a move, or a
#                                    note in its state now; on another stage's:
#                                    an answer, kept in the stage's own file
#   <field>: <value>                 a field of a new record (kind: names its
#                                    kind); under a move, fills an empty field
#                                    (a stage whose spec says edits: true
#                                    changes a set one); a field its kind marks
#                                    lines is given once an item, in order;
#                                    under any answer, why / accepted if /
#                                    quote are kept with it, and fix: (the
#                                    kind that must change) re-points it
# Every other line is text that carries on, starting "| "; a blank line ends the
# item; the stop word is the engine's (read as the router reads it); an empty
# reply is a problem. Anything else, an unknown id, a missed owed answer, or a
# change the rules refuse is a problem, named by its line; asked again once (ADR-067 §5–§8).
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_REPLY_LOADED:-}" ]] && return 0
_ZB_RECORD_REPLY_LOADED=1

# shellcheck source=./record-file.sh
source "${BASH_SOURCE[0]%/*}/record-file.sh"
# shellcheck source=./stage-prompt.sh
declare -F stage_prompt_reask >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-prompt.sh"

_ZB_REC_REPLY_JQ='
def typed($t; $v):
  if $t == "string" then {v: $v}
  elif $t == "boolean" then (if $v == "true" then {v: true} elif $v == "false" then {v: false} else null end)
  elif $t == "number" then ([$v | tonumber?] | if length == 1 and ((.[0] | isnan or isinfinite) | not) then {v: .[0]} else null end)
  elif $t == "array" then {v: ($v | gsub("(^|\\s)\\[[0-9]+\\]\\s"; ",") | split(",") | map(ws) | map(select(. != "")))}   # as shown: [1] a [2] b
  else ([$v | fromjson?] | if length == 1 and (.[0] | type) == "object" then {v: .[0]} else null end) end;
def notekeys: ["why", "accepted_if", "quote"];
# Text has a letter or digit that shows: format marks and blank fillers are not one.
# One character at a time: a global replace would cost the square of the text.
def hastext: (. // "") | explode | any(.[]; . as $c | ([$c] | implode | test("^[\\p{L}\\p{N}]$"))
  and ([4447, 4448, 12644, 65440] | index($c) | not) and (([$c] | implode | test("^\\p{Cf}$")) | not));
def allfields: [$rules[].fields | keys[]] | unique;
def lineitems: if test("^\\s*\\[1\\]\\s") then [splits("(^|\\s)\\[[0-9]+\\]\\s") | ws | select(. != "")] else [ws] end;   # a line, or its items as shown: [1] a [2] b
def strs: type == "array" and all(.[]; type == "string");
# A kind whose records are about another record (about holds an id): a finding.
def isfinding($K): ($K.fields.about.holds // null) == "id";
def fixkinds: [$fixk | splits(" +") | select(. != "")]; # what fix: may name (ADR-068 §4)
# A list of kinds is a list however it is written: spaces, commas or "or" between.
def kindlist: gsub("[\\s,]+((or|and)\\s+)?"; " ") | ws;
def fixsay: "\(fixkinds | sort | join(", ")) (a list: words, commas, \"or\" or \"and\" between); say why in your words";
# A field value checked as its kind types it: a problem, or {v}.
def fieldval($kn; $key; $v0):
  (if $key == "fix" and isfinding($rules[$kn]) then $v0 | kindlist else $v0 end) as $val | $rules[$kn].fields[$key] as $spec
  | if $spec == null then {p: "a \($kn) has no field \($key)"}
    # The reader marks what a writing call raised (ADR-077 §5): never a reply.
    elif $key == "raised" and isfinding($rules[$kn]) then {p: "raised: is set for you, never by a reply"}
    # A list its kind marks lines is one item a line (#2678): never split.
    else (if $spec.lines == true then {v: ($val | lineitems)} else typed($spec.type; $val) end) as $tv
    | if $tv != null and deep($tv.v) then {p: "\($key) is nested more than 64 levels"}
      elif $tv == null and $spec.type == "object" and ($val | test("^\\s*\\{")) then {p: "\($key) is not JSON, or is nested more than 64 levels"}
      elif $tv == null then {p: "\($key) takes a \($spec.type)"}
      elif $key == "fix" and isfinding($rules[$kn]) and any($tv.v | splits(" +") | select(. != ""); . as $w | fixkinds | index($w) | not) then {p: "each word of a finding'"'"'s fix is one of the run'"'"'s kinds: \(fixsay)"}
      elif fielderr($rules[$kn]; $kn; $key; $tv.v) != null then {p: fielderr($rules[$kn]; $kn; $key; $tv.v)}
      else $tv end end;
($st | try fromjson catch null) as $S
| ($mraw | try fromjson catch null) as $m
| if ($S | type) != "object" or ($S.by | type) != "string" or notstage($S.by) != null
     or ($S.prefix | type) != "string" or ($S.prefix | test("^[A-Z]{2}\\z") | not)
     or ($S.creates | strs | not) or ($S.creates | length) == 0 or any($S.creates[]; $rules[.] == null)
  then "STAGE"
  elif ($m | type) != "object" or ($m.carries | strs | not) or (($m.owes // []) | strs | not)
     or (msgok($m) | not)
  then "NOMSG"
  # The rules changed since the message was made: the setup, named.
  elif any($m.carries[]; $rules[$m.kinds[.]] == null)
  then "SETUP the rules have no kind \([$m.carries[] | $m.kinds[.] | select($rules[.] == null)][0]) (carried by the message): put the kind back in the rules"
  else (if $absent then {output: 1, by: $S.by, next: {}, records: [], answers: []} else store($zbraw) | if .by? == "" then .by = $S.by else . end end) as $own   # verdict only: the writer'"'"'s (#2754)
  | if $own == null then "BROKEN"
    elif $own.by != $S.by then "OTHER \($own.by)'"'"'s records, not \($S.by)'"'"'s"
    elif ($own | fprefix) != null and ($own | fprefix) != $S.prefix then "PREFIX its records start with \($own | fprefix), not \($S.prefix)"
    elif any($own.records[]; . as $r | $rules[$r.kind] != null and ($rules[$r.kind].states | index($r.state)) == null)
    then [$own.records[] | . as $r | select($rules[$r.kind] != null and ($rules[$r.kind].states | index($r.state)) == null)
          | "SETUP the rules have no state \(.state) for a \(.kind) (\(.id)): put the state back in the rules, or the record in one of its states (zb_rec_check names each)"][0]
    else
($own.records | map({key: .id, value: {kind, state, set: (.fields | keys), fields: rec_fields, words: rec_words, qw: rec_qwords}}) | from_entries) as $mine | def linesfields($op): [(if $op.op == "new" then ($op.kindline.kind // $S.creates[0]) else ($mine[$op.id].kind // empty) end) as $kn | ($rules[$kn].fields // {}) | to_entries[] | select(.value.lines == true) | .key] | unique;
  ($m.carries | map({key: ., value: true}) | from_entries) as $ctab
# CRLF is one line break; a bare carriage return, a vertical tab, a form feed
# and the Unicode line breaks end a line too (one pass, then a plain split).
| ($zbreply | explode as $c | [range(0; $c | length) as $i | $c[$i]
    | if . == 13 then (if ($c[$i + 1] // 0) == 10 then empty else 10 end)
      elif . == 11 or . == 12 or . == 133 or . == 8232 or . == 8233 then 10 else . end] | implode | split("\n") | to_entries) as $lines
| reduce $lines[] as $e ({ops: [], probs: [], cur: null, last: null, ans: {}, skip: false, given: {}, lf: {}, items: [], from: null};
    ($e.key + 1) as $k | ($e.value | ws) as $l | .from as $from0
    | ($l | zb_rec_h0) as $h0
    # A record line starts with an id, or with a code of the stage'"'"'s own prefix.
    | (if $h0 != null and ($h0.n != null or $h0.code[0:2] == $S.prefix) then $h0 else null end) as $hdr
    | ($l | zb_rec_reclike($S.prefix)) as $reclike
    # The outcome: no record line is ever folded into the item above and lost.
    # So a line is a record line, a field line, or text that carries on, which
    # starts with "| " (as the prompt draws it, §9): any other line is a problem.
    | ($l == "|" or ($l | startswith("| "))) as $cont
    | (if $hdr != null or $cont then null else [$l | capture("^(?<key>[A-Za-z][A-Za-z _]*[A-Za-z]|[A-Za-z]):\\s*(?<val>.*)$")?][0] end) as $fc
    | (($fc.key // "") | ascii_downcase | gsub(" "; "_")) as $fkey
    | (if $fc == null or $reclike then false
       elif (notekeys + allfields + ["kind"] | index($fkey)) != null then true
       else ($fc.key | test("^[a-z][a-z_]*$")) end) as $isfield
    | ($hdr == null and (notekeys + allfields + ["kind"] | index($fkey)) == null
      and ($l | test("^[A-Z][A-Z0-9]*(-[0-9]+)?:\\s*[a-z]+(-[a-z]+)*\\s*(—|–|--?)"))) as $nocode
    | def bad($why): .probs += ["line \($k): \($why)"] | .cur = null | .last = null | .skip = true;
    if $l == "" then .cur = null | .last = null | .skip = false
    # A reader splits on control characters: none reaches a record (a tab aside).
    elif $l | explode | any(.[]; (. < 32 and . != 9) or . == 127) then .skipans = false | bad("a control character: write the line without it")
    # The stop word, read as the router reads it (_route_has_done_sentinel).
    # One pass over the line: jq'"'"'s gsub costs the square of its matches.
    elif ($l | ascii_upcase | explode | map(select((. >= 65 and . <= 90) or (. >= 48 and . <= 57))) | implode) == "LOOPCOMPLETE" then .cur = null | .last = null | .skip = false
    elif $hdr == null and $reclike then .skipans = false | bad("a record line is <id or code>: <state> — <text>")
    # A record line whose code is no code (#2773): said so, and what a code is.
    elif $nocode then .skipans = false
      | ($l | split(":")[0] | .[:20]) as $c | bad(if $c | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}$") then "\($c) is not your code: a new record'"'"'s code starts with \($S.prefix); an answer names its record'"'"'s id, with its number (\($c)-<its number>)"
        else "\($c) is not a code: a code is \($S.prefix) and 3 or 4 more capital letters or digits, a letter first (\($S.prefix)LOCK). Leave the number off: it is added for you" end)
    elif $hdr != null and $hdr.n != null then
      ("\($hdr.code)-\($hdr.n)") as $id | .skip = false | .skipans = ($mine[$id] == null and $hdr.code[0:2] != $S.prefix)
      | if ($ctab[$id] | not) then bad("\($id) is not in this message")
        elif $mine[$id] == null and $hdr.code[0:2] == $S.prefix then bad("\($id) is your own record and your file no longer holds it: leave it out")
        elif .ans[$id] then bad(if $mine[$id] != null then "\($id) is moved once a reply" else "\($id) is answered once a reply" end)
        elif ($hdr.text | hastext | not) then bad(if $mine[$id] != null then "a move needs its text" else "an answer needs its text" end)
        elif $mine[$id] != null then $mine[$id] as $r | $rules[$r.kind] as $K
          # An answer word on its own record (ADR-077 §5): holds is what its check states; a finding its writing call answers or closes (#2863), one it raised itself closed by it; never a question, nor not-required (ADR-068 §4).
          | if (($K.answers // []) | index($hdr.state)) != null and ($K.states | index($hdr.state)) == null then
              (if isfinding($K) and ($r.fields.type // "") == "question"
                 then bad("\($id) is a question of yours: it is never answered fixed or wrong; close it, saying why") | .ans[$id] = true
               elif isfinding($K) and (($K.to_author // []) | index($hdr.state)) != null then bad("\($id) is a finding of yours: \($hdr.state) answers another'"'"'s finding") | .ans[$id] = true
               elif isfinding($K) and ($r | rec_handed($S.by))
                 then .ops += [{op: "move", id: $id, at: $r.state, to: rec_closeto, note: {text: "\($hdr.state) — \($hdr.text)"}, line: $k}]
                   | .ans[$id] = true | .cur = (.ops | length - 1) | .last = {at: "text"}
               elif (isfinding($K) | not) and ($S.closes != true)
                 then bad("holds is a check'"'"'s status: only your check states it, once it judges \($id)") | .ans[$id] = true
               elif isfinding($K) and $S.closes == true
                 then bad("\($id) is a finding of yours: your check closes it or keeps it, never answers it") | .ans[$id] = true
               else .ops += [{op: "answer", id: $id, kind: $r.kind, state: $hdr.state, seen: $r.state, of: $m.of[$id], after: $m.after[$id], text: $hdr.text, note: {}, line: $k}]
                 | .ans[$id] = true | .cur = (.ops | length - 1) | .last = {at: "text"} end)
            # Said again in the state it is in: new words are a change (no notes, F3).
            elif $hdr.state == $r.state then .ops += [{op: "reword", id: $id, at: $r.state, note: {text: $hdr.text}, line: $k}]
              | .ans[$id] = true | .cur = (.ops | length - 1) | .last = {at: "text"}
            elif ([$K.moves[] | select(.to == $hdr.state and (.from | index($r.state)) != null)] | length) == 0
              then bad("no move for \($id) from \($r.state) to \($hdr.state); \(movesfrom($K; $r.state))") | .ans[$id] = true
            else .ops += [{op: "move", id: $id, at: $r.state, to: $hdr.state, note: {text: $hdr.text}, line: $k}]
              | .ans[$id] = true | .cur = (.ops | length - 1) | .last = {at: "text"} end
        else $m.kinds[$id] as $kn | $rules[$kn] as $K | (if $m.nr[$id] then $K.answers else $K.answers - ($K.to_author // []) end) as $aw
          | if ($aw | index($hdr.state)) == null then bad(($aw | answered($kn; $hdr.state)) + (if ($K.answers | index([$hdr.state])) != null then " (\($hdr.state) answers only a finding drawn as one it may answer)" else "" end)) | .ans[$id] = true
            else .ops += [{op: "answer", id: $id, kind: $kn, state: $hdr.state, seen: $m.seen[$id], of: $m.of[$id], after: $m.after[$id], text: $hdr.text, note: {}, line: $k}]
              | .ans[$id] = true | .cur = (.ops | length - 1) | .last = {at: "text"} end end
    elif $hdr != null then
      .skip = false | .skipans = false
      | if ($hdr.text | hastext | not) then bad("a new record needs its text")
        else .ops += [{op: "new", code: $hdr.code, state: $hdr.state, text: $hdr.text, rawf: [], line: $k}]
          | .cur = (.ops | length - 1) | .last = {at: "text"} end
    # Under a record line that is wrong nothing joins, but every line is still
    # read for its form, so one retry can fix the whole reply.
    elif .skip then
      (if $cont then .
       elif $isfield then
         (if .skipans and (notekeys + ["fix"] | index($fkey)) == null then .probs += ["line \($k): under an answer to a record you did not make, only why, accepted if, quote and fix"]
          elif (notekeys + allfields + ["kind"] | index($fkey)) == null then .probs += ["line \($k): no kind has a field \($fkey)"]
          else . end)
       else .probs += ["line \($k): not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a \"| \" line carries on the one above; leave out any sentence of your own"] end)
    elif $isfield then
      .ops[.cur // 0] as $op
      | if .cur == null then .probs += ["line \($k): a field line under no record"] | .last = null
        elif .given["\(.cur)|\($fkey)"] and (linesfields($op) | index($fkey) | not) then .probs += ["line \($k): \($fkey) of \($op.id // $op.code) is given twice"] | .last = null
        else .given["\(.cur)|\($fkey)"] = true
        | if $op.op == "new" then
            if $fkey == "kind" then .ops[.cur].kindline = {kind: ($fc.val | ws), line: $k} | .last = {at: "word", key: "kind"}
            else .ops[.cur].rawf += [{key: $fkey, val: $fc.val, line: $k}] | .last = {at: "rawf", j: (.ops[.cur].rawf | length - 1)} end
          # Under a not-mine, fix: names the run kinds that must change (it re-points
          # the finding); an answer to its own check'"'"'s finding goes to that check alone.
          elif $op.op == "answer" and $fkey == "fix" and $mine[$op.id] != null then
            .probs += ["line \($k): \($op.id) is a finding of yours: An answer to a finding of yours has no fix: line"] | .last = null
          elif $op.op == "answer" and $fkey == "fix" then
            ($fc.val | kindlist) as $fx
            | if $fx == "" or any($fx | splits(" +"); . as $w | fixkinds | index($w) | not) then .probs += ["line \($k): each word of an answer'"'"'s fix is one of the run'"'"'s kinds: \(fixsay)"] | .last = null
              else .ops[.cur].note.fix = $fx | .last = null end
          # Under a move of the stage'"'"'s own record, a note key the kind has as an empty field fills it; under its own finding'"'"'s, when you may not set its fields, the move'"'"'s (#2660); a quote always goes with the words it is under (ADR-077 §9).
          elif (notekeys | index($fkey)) != null and ($fkey == "quote" or $op.op == "answer" or ($op.op == "move" and isfinding($rules[$mine[$op.id].kind]) and $S.closes != true and ($mine[$op.id].set | index($fkey)) == null) or $rules[$mine[$op.id].kind].fields[$fkey] == null
                  or (($mine[$op.id].set | index($fkey)) != null and ($S.edits != true) and ($mine[$op.id] | rec_anew($rules[$mine[$op.id].kind]; $fkey) | not)))
            then .ops[.cur].note[$fkey] = $fc.val | .last = {at: "note", key: $fkey}
          elif $op.op == "answer" then .probs += ["line \($k): under an answer to a record you did not make, only why, accepted if, quote and fix"] | .last = null
          # Kept raw and typed once the reply is read, as a new record'"'"'s are, so a
          # wrapped list or object joins first.
          # A finding'"'"'s fields are what its check counts on: the check'"'"'s alone.
          elif isfinding($rules[$mine[$op.id].kind]) and ($S.closes != true)
            then .probs += ["line \($k): \($fkey) of \($op.id) is a finding'"'"'s field: only your stage'"'"'s check changes it"] | .last = null
          # A lines field given again under the same move: one more item.
          elif (linesfields($op) | index($fkey)) != null and .lf["\(.cur)|\($fkey)"] != null then
            .lf["\(.cur)|\($fkey)"] as $j | .ops[$j].items += [$fc.val] | .last = {at: "item", i: $j}
          else .ops += [{op: "field", id: $op.id, field: $fkey, raw: $fc.val, items: [$fc.val], line: $k, ptext: ($op.note.text // null)}
                        + (if ($mine[$op.id].set | index($fkey)) == null then {fresh: true} elif $S.edits != true and ($mine[$op.id] | rec_anew($rules[$mine[$op.id].kind]; $fkey) | not) then {again: true} else {} end)]
            | .lf["\(.cur)|\($fkey)"] = (.ops | length - 1)
            | .last = {at: "op", i: (.ops | length - 1)} end end
    elif ($cont | not) then .probs += ["line \($k): not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a \"| \" line carries on the one above; leave out any sentence of your own"]
    elif .last == null or .last.at == "word" or (.last.at == "rawf" and .ops[.cur].rawf[.last.j].key == "type")
      or (.last.at == "op" and .ops[.last.i].field == "type") then
      .probs += ["line \($k): a \"| \" line carries on the line just above it, \(if .last == null then "and there is none" else "here \(.last.key // "type"):, which takes one word" end). A record'"'"'s words go on its record line, with its \"| \" lines right after it"]
    else ($l[2:] | ws) as $t
      | if $t == "" then .
        elif .last.at == "text" then (if .ops[.cur].op == "new" or .ops[.cur].op == "answer" then .ops[.cur].text += " " + $t else .ops[.cur].note.text += " " + $t end)
        elif .last.at == "note" then .ops[.cur].note[.last.key] += " " + $t
        elif .last.at == "rawf" then .ops[.cur].rawf[.last.j].val += " " + $t
        elif .last.at == "item" then .ops[.last.i].items[-1] += " " + $t
        else .ops[.last.i].raw += " " + $t | .ops[.last.i].items[-1] += " " + $t end end
    # The record each line is in, as this reader reads it: a record line its own, a
    # field or "| " line the record line above it, anything else none (#2798).
    | ($hdr != null or $reclike or $nocode) as $rl
    | .items += [if $l == "" then null elif $rl then $k elif $isfield or $cont then $from0 else null end]
    | .from = (if $l == "" then null elif $rl then $k else $from0 end))
# A new record: its kind (its kind: line, else the stage'"'"'s first), its first
# state, and its fields typed by that kind.
| reduce range(0; .ops | length) as $i (.;
    .ops[$i] as $o
    | if $o.op != "new" then . else
      ($o.kindline.kind // $S.creates[0]) as $kn | ($o.kindline.line // $o.line) as $kl
      # The kind line'"'"'s own words are never echoed: a model wrote them.
      | if ($S.creates | index($kn)) == null then .probs += ["line \($kl): you make \($S.creates | words), and this is no kind you make"]
        # A state its first state moves to is made, then moved (#2678).
        elif $o.state != $rules[$kn].initial and ([$rules[$kn].moves[] | select(.to == $o.state and (.from | index($rules[$kn].initial)) != null)] | length) == 0
          then .probs += ["line \($o.line): a new \($kn) starts \($rules[$kn].initial), not \($o.state)"]
        # A finding made closed was never open for its check to judge.
        elif isfinding($rules[$kn]) and ($rules[$kn].closed | index($o.state)) != null and ($S.closes != true)
          then .probs += ["line \($o.line): a new \($kn) is closed only by your check: raise it \($rules[$kn].initial)"]
        else reduce $o.rawf[] as $f (.ops[$i].fields = {};
            fieldval($kn; $f.key; $f.val) as $fv
            | if $fv.p != null then .probs += ["line \($f.line): \($fv.p)"]
              elif $rules[$kn].fields[$f.key].lines == true then .ops[$i].fields[$f.key] = ((.ops[$i].fields[$f.key] // []) + $fv.v)
              else .ops[$i].fields[$f.key] = $fv.v end)
          | .ops[$i].kind = $kn | if isfinding($rules[$kn]) and $S.closes == true then .ops[$i].fields.raised = (.ops[$i].fields.check // "check") else . end end
      | .ops[$i] |= ({op, kind, code, text, fields, line} + (if .state != $rules[$kn].initial then {to: .state} else {} end)) | if (.ops[$i].fields.type // "") == "" and $sole[$kn] != null then .ops[$i].fields.type = $sole[$kn] else . end
      | if .ops[$i].fields.type == "handed" then (.ops[$i] | rec_handed_bad(" \($S.creates | join(" ")) "; $m.kinds // {}; $mine)) as $hb | if $hb == null then . else .probs += ["line \($o.line): \($hb)"] end else . end end)
# A field of the stage'"'"'s own record, typed once its wrapped lines are joined; one owed a move (rejudge) takes anew a field its kind marks anew (#2660).
| reduce range(0; .ops | length) as $i (.;
    .ops[$i] as $o
    | if $o.op != "field" then . else
      ($rules[$mine[$o.id].kind].fields[$o.field]) as $fs
      | (if $fs.lines == true then {v: [$o.items[] | lineitems[]]} else fieldval($mine[$o.id].kind; $o.field; $o.raw) end) as $fv
      # The record as it will be, for the stage'"'"'s hold to check as a new one.
      | ((.acc[$o.id] // $mine[$o.id].fields) + {($o.field): $fv.v}) as $nf
      | if $fv.p != null then .probs += ["line \($o.line): \($fv.p)"]
        # A set field given again: its value as it is changes nothing; another is refused.
        elif $o.again then .ops[$i].op = "same" | (if $fv.v == $mine[$o.id].fields[$o.field] then . else .probs += ["line \($o.line): \($o.field) of \($o.id) is set already"] end)
        else .acc[$o.id] = $nf
        | .ops[$i] |= ({op, id, field, value: $fv.v, line} + (if .fresh then {fresh} else {} end)
            + {after: {kind: $mine[$o.id].kind, text: (.ptext // $mine[$o.id].words), fields: $nf}}) end end)
| .ops |= map(select(.op != "same")) | .ans as $answered
# An owed record no finding, the about of a new finding (zb_owes_said), is judged
# again on what the stage keeps (holdout; after a leave-out, the take), marked @ among the due ones (ADR-077 §6, #2800).
| (.ops | zb_owes_said) as $said
| [($m.owes // [])[] | select(. as $o | ($answered[$o] | not) and $said[$o] and (isfinding($rules[$m.kinds[$o]]) | not))] as $byf
| .probs += [($m.owes // [])[] | select(. as $o | $answered[$o] or ($byf | index([$o])) | not) | "\(.) is owed an answer and has none"]
# A record of a kind the stage sees, due its status (due, in the message; ADR-077):
# owed unless the reply names it (zb_owed_said). Those it does not answer go to the
# hold (DUE), checked again on what it keeps (holdout); a finding that does not yet
# say what it is about leaves them to the hold, or with none to the take (DUE *).
| [.ops[] | select(.op == "new" and (((.fields.type // "finding") | IN("question", "note")) | not))] as $fs
| (.ops | zb_owed_said) as $found
# A record of its own the reply moves or rewords that names a due one is its word on it.
| ([.ops[] | select((.id | type) == "string" and $mine[.id] != null) | ((.after | objects | .fields) // $mine[.id].fields)] | zb_owed_ids) as $ownsaid
| [($m.due // [])[] | select(. as $d | ($answered[$d] or $ownsaid[$d]) | not)] as $owed
| .due = ($owed + ($byf | map("@" + .))) | .defer = any($fs[]; (.fields.about | type) != "string")
| (if .defer then . else .probs += [$owed[] | select(. as $d | $found[$d] | not) | zb_owed_line] end)
| (if all($lines[]; .value | ws | . == "") then .probs += ["the reply is empty: write your records and answers, or LOOP_COMPLETE alone when there is nothing to raise"] else . end)
| (.probs | map(if length > 200 then .[:199] + "…" else . end)) as $p
| ($p | length) as $np
| (.ops | tojson), "BY \($S.by)", ("LINES " + (.ops | map(.line | tostring) | join(" "))), ("ITEMS " + (.items | tojson)), ("QUOTES " + (.ops | zb_rec_quotes($mine; $m))), ("DUE " + (if .defer then "* " else "" end) + ((.due // []) | join(" "))), ("NEWT " + ([.ops[] | select(.op == "new" and (.kind | type) == "string") | [.line, .code, .kind, (.fields.type // ""), (if isfinding($rules[.kind]) then "f" else "" end)] | map(tostring | gsub("[\n\u001f\u001e]"; " ")) | join("\u001f")] | join("\u001e"))), (if $np > 20 then $p[:20] + ["… and \($np - 20) more"] else $p end)[]
    end
  end'

# zb_rec_reply_ops_v <ops-var> <problems-var> <file> <message-json> <stage-json>
# <reply> — the reply's changes to the stage's own file (a JSON list, each with
# its line) and its problems (one a line); rc 1 when there is one, rc 2 when the
# file, the stage or the message is not one the model can be blamed for:
# _ZB_REC_LIB_RC then says which (2 a file that cannot be used, 3 the setup or jq,
# 0 the caller's stage or message). Writes nothing. _ZB_REC_REPLY_LINES holds
# each change's line, in order, and _ZB_REC_REPLY_BY the stage writing.
_ZB_REC_REPLY_LINES=""; _ZB_REC_REPLY_BY=""; _ZB_REC_REPLY_ITEMS="[]"; _ZB_REC_REPLY_QUOTES=""

zb_rec_reply_ops_v() {
    local -n _zro_ops="$1" _zro_probs="$2"
    local _file="$3" _raw=/dev/null _absent=true _res _rest
    _zro_ops="[]"; _zro_probs=""; _ZB_REC_REPLY_LINES=""; _ZB_REC_REPLY_ITEMS="[]"; _ZB_REC_REPLY_QUOTES=""; _ZB_REC_REPLY_DUE=""; _ZB_REC_REPLY_DEFER=""; _ZB_REC_REPLY_BY=""; _ZB_REC_REPLY_NEWT=""; _ZB_REC_LIB_RC=2
    [[ -d "$_file" ]] && { _zro_probs="$_file is a folder: move it aside, then $_ZB_REC_FIX"; return 2; }
    [[ -L "$_file" ]] && { _zro_probs="$_file is not a records file (it is a link: a records file is a plain file): zb_rec_check $_file names why; $_ZB_REC_FIX"; return 2; }
    [[ -e "$_file" && ! -f "$_file" ]] && { _zro_probs="$_file is not a plain file: move it aside, then $_ZB_REC_FIX"; return 2; }
    if [[ -e "$_file" ]]; then
        [[ -r "$_file" ]] || { _zro_probs="cannot read $_file: make $_file readable"; return 2; }
        [[ -s "$_file" ]] || { _zro_probs="$_file is not a records file (it is empty): zb_rec_check $_file names why; $_ZB_REC_FIX"; return 2; }
        _raw="$_file"; _absent=false
    fi
    local -a _rf=("${ZB_REC_RULES_FILES[@]}"); local _fk="" _sole="{}"; zb_run_fix_kinds_v _fk; [[ "$5" =~ \"by\":\"([a-z0-9-]+)\" ]] && zb_call_sole_types_v _sole "${BASH_REMATCH[1]}"
    [[ -f "${_rf[0]:-}" ]] || { _zro_probs="no record rules in $_ZB_REC_RULES"; _ZB_REC_LIB_RC=3; return 2; }
    _res="$(jq "${ZB_REC_RULES_ARGS[@]}" -n -r -c --rawfile zbraw "$_raw" --argjson absent "$_absent" --rawfile mraw /dev/fd/4 --arg st "$5" --arg fixk "$_fk" \
        --arg by "" --arg run "" --argjson try 0 --arg stamp "" --argjson sole "$_sole" --rawfile zbreply /dev/fd/3 \
        "$ZB_REC_JQ $_ZB_REC_JQ_RULES $_ZB_REC_JQ_DEFS $_ZB_REC_OWED_JQ $_ZB_REC_QUOTES_JQ $_ZB_REC_REPLY_JQ" "${_rf[@]}" 3<<< "$6" 4<<< "$4" 2>&1)" \
        || { _zro_probs="jq: ${_res//$'\n'/ }"; _ZB_REC_LIB_RC=3; return 2; }
    case "$_res" in
        STAGE) _zro_probs="the maker given is not {by, prefix, creates}: a name, its two-letter id_prefix and the kinds it creates"; _ZB_REC_LIB_RC=0; return 2 ;;
        NOMSG) _zro_probs="the message is not one zb_rec_message makes: make it with zb_rec_message"; _ZB_REC_LIB_RC=0; return 2 ;;
        "SETUP "*) _zro_probs="${_res#SETUP }"; _ZB_REC_LIB_RC=3; return 2 ;;
        BROKEN) _zro_probs="$_file is not a records file (not one JSON object of its shape): zb_rec_check $_file names why; $_ZB_REC_FIX"; return 2 ;;
        "OTHER "*) _zro_probs="$_file holds ${_res#OTHER }: records are written only to their own file (the caller passed another's file)"; _ZB_REC_LIB_RC=0; return 2 ;;
        "PREFIX "*) _zro_probs="$_file: ${_res#PREFIX }: the maker given is not this file's (the caller's)"; _ZB_REC_LIB_RC=0; return 2 ;;
    esac
    # The first line by read, the rest by its length: a pattern cut costs the square of the text.
    _ZB_REC_LIB_RC=0
    IFS= read -r _zro_ops <<< "$_res"
    _rest="${_res:${#_zro_ops}+1}"
    local _k _v
    for _k in BY LINES ITEMS QUOTES DUE NEWT; do
        IFS= read -r _v <<< "$_rest"; _rest="${_rest:${#_v}+1}"; printf -v "_ZB_REC_REPLY_$_k" '%s' "${_v#"$_k "}"
    done
    _zro_probs="$_rest"; _ZB_REC_REPLY_DEFER=""
    [[ "$_ZB_REC_REPLY_DUE" == "* "* ]] && { _ZB_REC_REPLY_DEFER=1; _ZB_REC_REPLY_DUE="${_ZB_REC_REPLY_DUE#\* }"; }
    [[ -z "$_zro_probs" ]]
}

# zb_rec_reply_take <file> <message-json> <stage-json> <ask-fn> <prompt>
# [hold-fn] — the one take every stage's model call goes through: ask the model
# (<ask-fn> <prompt> prints its reply), turn the reply into changes to the
# stage's own file and apply them in one write. [hold-fn] holds the changes to
# the stage's own rules: called with the changes (a JSON list, each with its
# line), it sets _ZB_REC_HOLD_OPS (the changes to write; the stage may change
# them), _ZB_REC_HOLD_HARD and _ZB_REC_HOLD_SOFT (problems, one a line), and
# _ZB_REC_HOLD_STALE, non-empty when it changed the ops (the owed status is checked again); rc 2
# when it cannot read the records it needs, saying why in _ZB_REC_HOLD_WHY. A reply with problems — the
# form's, the write's or hard ones of the hook — is asked again once, naming
# each (stage_prompt_reask); still wrong, the stage is unusable: rc 2, saying
# why. A problem on a line leaves out only the record it is on (#2798), never alone asked again (#2887); with
# only a status still owed, what read is held and written before rc 2, else
# nothing is. A soft problem is asked again once too, then the reply
# is kept and each soft problem is added to _ZB_REC_TAKE_NOTES. What the model
# cannot fix (the file, the stage given, the message, the hook) is rc 3; a
# model call that fails is the call's: rc 4 (ADR-067 §5), not asked again, its
# own rc in _ZB_REC_TAKE_ASK_RC — 130 when a signal landed during the call
# (stage_signal_begin's guard). Prints the changes' ids. After a take,
# _ZB_REC_TAKE_OPS holds what was written and _ZB_REC_TAKE_REPLY the reply it
# came from, _ZB_REC_HOLD_X its hook's own fields for that reply, and
# _ZB_REC_TAKE_WHY why one failed (what it says on stderr). A check's hook sets
# _ZB_REC_HOLD_RAISED (the findings it raised, JSON) and _ZB_REC_HOLD_UNSAID
# (the ids it gave no verdict on); after the take they are the kept reply's, so
# a refused reply asked again decides nothing (#2775).
# _ZB_REC_LIB_RC holds the records library's own rc for a refusal no
# line of the reply caused (2 a file that cannot be used, 3 the disk or the
# setup, else 0), which is what zb_rec_status_line takes; the take's rc is not.
_ZB_REC_LIB_RC=0 _ZB_REC_TAKE_NOTES="" _ZB_REC_TAKE_OPS="[]" _ZB_REC_TAKE_REPLY="" _ZB_REC_TAKE_ASK_RC=0 _ZB_REC_TAKE_WHY=""
_ZB_REC_HOLD_OPS="[]" _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT="" _ZB_REC_HOLD_WHY="" _ZB_REC_HOLD_LEFT=""
_ZB_REC_HOLD_RAISED="[]" _ZB_REC_HOLD_UNSAID=""
# shellcheck source=record-leave-out.sh
source "${BASH_SOURCE[0]%/*}/record-leave-out.sh"
# shellcheck source=record-quote-hold.sh
source "${BASH_SOURCE[0]%/*}/record-quote-hold.sh"
_ZB_REC_HOLD_X=()
# A hook's one jq ends with holdout([<its own fields>]): its ops (JSON), its hard
# problems and its soft ones (a line each), then its own fields, joined by a
# record separator; _zb_rec_hold_split sets them in the shell — one jq a hook,
# never one a field (ADR-065). A separator in model text is made a space.
# The line that asks a stage for a status it owes (the reader; the take after a hold).
# What a reply's ops say something about: what it answers, and each record a
# new record of its points at — a field (or list item) that is a record id whole,
# as a finding's about, a change's step, a SPEC's requirements; never an id
# inside a text (red-team review on D-1), nor a question's or a note's.
_ZB_REC_OWED_JQ='# One pass, no backtracking: a regex trim tries again from every blank inside
# the text, which costs the square of a long run of blanks.
def ws: explode as $c | [$c | to_entries[] | select(.value != 32 and .value != 9 and .value != 13) | .key] as $k
  | if ($k | length) == 0 then "" else $c[$k[0]:$k[-1] + 1] | implode end;
# What starts a record line, as the reader reads it.
def zb_rec_h0: [capture("^(?<code>[A-Z]{2}[A-Z][A-Z0-9]{2,3})(-(?<n>[0-9]+))?:\\s*(?<state>[a-z]+(-[a-z]+)*)\\s*((—|–|--?)\\s*(?<text>.*))?$")?][0];
def zb_rec_reclike($p): test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+:") or (startswith($p) and test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}(-[0-9]+)?:"));
def zb_owed_line: "\(.) is owed your status: \(.): holds — <why it holds>, or a finding of yours about it";
def zb_owed_ids: [.[] | objects | select(((.type // "finding") | IN("question", "note")) | not) | ((.about | strings | splits(" +")), .[])
    | (strings, (arrays | .[] | strings)) | select(test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]{1,15}$"))] | map({key: ., value: true}) | from_entries;
def zb_owed_said: ([.[] | select(.op == "new") | .fields] | zb_owed_ids) + ([.[] | select(.op == "answer") | {key: .id, value: true}] | from_entries);
# An owed answer: only a new finding born open, of a type (no question or note), by its about (#2800).
def zb_owes_said: [.[] | select(.op == "new" and .to == null and ((.fields.type // "") | IN("", "question", "note") | not)) | .fields.about | strings | splits(" +")] | map({key: ., value: true}) | from_entries;
# What of <due> the ops leave owed: a status (zb_owed_said), or an answer marked @ (zb_owes_said).
def zb_owed_left($due): [$due | splits(" +") | select(. != "")] as $d | if $d == [] then [] else zb_owed_said as $f | zb_owes_said as $o
    | [$d[] | if startswith("@") then .[1:] | select(. as $i | $o[$i] | not) | "\(.) is owed an answer and has none" else select(. as $i | $f[$i] | not) | zb_owed_line end] end;'
# holdout also asks again for each status the reply owes (ZB_REC_DUE, from
# the take) that its ops neither give nor excuse by a finding: in the jq the
# hook runs already, so no process of its own (ADR-065).
_ZB_REC_HOLD_JQ="$_ZB_REC_OWED_JQ"'def holdout($x): [(.ops // [] | tojson), (((.hard // []) + ((.ops // []) | zb_owed_left($ENV.ZB_REC_DUE // ""))) | join("\n")), ((.soft // []) | join("\n"))] + $x
    | map(tostring | gsub("\u001e"; " ")) | join("\u001e");'
_zb_rec_hold_split() {
    local _t="${1%$'\n'}"; local -a _f=()
    while [[ "$_t" == *$'\x1e'* ]]; do _f+=("${_t%%$'\x1e'*}"); _t="${_t#*$'\x1e'}"; done; _f+=("$_t")
    _ZB_REC_HOLD_OPS="${_f[0]:-[]}" _ZB_REC_HOLD_HARD="${_f[1]:-}" _ZB_REC_HOLD_SOFT="${_f[2]:-}"
    _ZB_REC_HOLD_X=("${_f[@]:3}")
}
zb_rec_reply_take() {
    local _file="$1" _msg="$2" _st="$3" _ask="$4" _prompt="$5" _hold="${6:-}" _p _reply _ops _probs _soft _left _left_new _held _txt _pass _out _try _n _by _keep="" _keep_soft="" _keep_by="" _keep_x=() _keep_r="[]" _keep_u=""
    _p="$_prompt"; _ZB_REC_HOLD_RAISED="[]" _ZB_REC_HOLD_UNSAID=""; _ZB_REC_LIB_RC=0; _ZB_REC_TAKE_NOTES=""; _ZB_REC_TAKE_OPS="[]"; _ZB_REC_TAKE_REPLY=""; _ZB_REC_TAKE_ASK_RC=0; _ZB_REC_TAKE_WHY=""
    # What the model cannot fix is said before it is asked: rc 3. A file that cannot
    # be used keeps the library's rc 2 for the status line. With no file yet and a
    # message that carries nothing, there is nothing to find broken: no jq (ADR-065).
    if [[ -e "$_file" || -L "$_file" || "$_msg" != *'"carries":[]'* ]]; then
        zb_rec_reply_ops_v _ops _probs "$_file" "$_msg" "$_st" ""
        (( $? == 2 )) && { _zb_rec_take_fail "$_probs; the model was not asked"; return 3; }
    fi
    for _try in 1 2; do
        # A failed call is the call's disposition, never the reply's form (ADR-067 §5).
        _reply="$("$_ask" "$_p")" || { _ZB_REC_TAKE_ASK_RC=$?; _zb_rec_take_fail "the model call failed (rc $_ZB_REC_TAKE_ASK_RC): the router's disposition, not the reply's form"; return 4; }
        # A signal that landed during the call ends the take: its stage is
        # stopping, so the model is asked no more and nothing is written (#2679).
        [[ "${_ZB_SIGNAL_FIRED:-0}" == 1 ]] && { _ZB_REC_TAKE_ASK_RC=130; _zb_rec_take_fail "a signal stopped this stage during the model call"; return 4; }
        _ZB_REC_TAKE_REPLY="$_reply"; _soft=""; _left="" _left_new=""; _txt="$_reply"; _pass=0
        # The model may have changed files: the lines a change added are read anew after each ask.
        _ZB_QC_ADDED=() _ZB_QC_SAVED=()
        # A problem on a line costs only the record it is on (#2798): its lines
        # are blanked and the rest read again, so all that is owed is judged on
        # what is kept; a refused write does the same. Bounded: each pass blanks
        # at least one more line.
        while (( ++_pass <= 25 )); do
            zb_rec_reply_ops_v _ops _probs "$_file" "$_msg" "$_st" "$_txt"; _n=$?
            _by="$_ZB_REC_REPLY_BY"; (( _n == 2 )) || zb_rec_call_types_hold _probs _n "$_by"   # a type its call does not write (ADR-067 §5)
            (( _n == 2 )) && { _zb_rec_take_fail "$_probs; the model is not asked again"; return 3; }
            if (( _n == 1 )) && [[ "$_probs" == *"line "[0-9]* ]]; then
                _zb_rec_take_blank_step; case $? in 0) continue ;; 2) return 3 ;; esac
            fi
            _soft="$_left_new"; _held=""; [[ -z "$_hold" ]] && _held=1   # a left-out line: a note, but a new record is asked about (#2887)
            zb_rec_quote_hold _ops _soft "$_by" "$_st"   # every quote, checked when given (ADR-077 §9)
            # Held with the reader's problems too: the ask again names all (#2660).
            if [[ -n "$_hold" ]] && { (( _n == 0 )) || [[ "$_ops" != "[]" ]]; }; then
                _ZB_REC_HOLD_OPS="$_ops" _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT="" _ZB_REC_HOLD_WHY="" _ZB_REC_HOLD_STALE="" _ZB_REC_HOLD_LEFT=""
                _ZB_REC_HOLD_RAISED="[]" _ZB_REC_HOLD_UNSAID="" _ZB_REC_HOLD_END=""
                ZB_REC_DUE="$_ZB_REC_REPLY_DUE" "$_hold" "$_ops" || { _zb_rec_take_fail "this stage could not hold the reply to its rules: ${_ZB_REC_HOLD_WHY:-it cannot read its own records}"; return 3; }
                [[ -z "$_ZB_REC_HOLD_END" ]] || { _probs="" _soft="" _n=0 _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT=""; }; _ops="$_ZB_REC_HOLD_OPS"; _zb_rec_lines_union _probs "$_ZB_REC_HOLD_HARD"; _held=1
                _zb_rec_lines_union _soft "$_ZB_REC_HOLD_SOFT"
                [[ -n "$_probs" ]] && _n=1
            fi
            # The owed statuses, checked here only when no hold checked them on
            # the ops it kept: a hold that changed its ops after its holdout says
            # so (_ZB_REC_HOLD_STALE); with no hold, when the reader left them.
            if (( _n == 0 )) && [[ -n "$_ZB_REC_REPLY_DUE" ]] \
                && { [[ -n "$_hold" && -n "${_ZB_REC_HOLD_STALE:-}" ]] || [[ -z "$_hold" && -n "$_ZB_REC_REPLY_DEFER$_ZB_QH_STALE" ]]; }; then
                _probs="$(jq -r --arg due "$_ZB_REC_REPLY_DUE" "$_ZB_REC_OWED_JQ"'zb_owed_left($due)[]' <<< "$_ops")" \
                    || { _zb_rec_take_fail "the owed statuses could not be read off the reply"; return 3; }
                [[ -n "$_probs" ]] && _n=1
            fi
            if (( _n == 0 )) && [[ -n "$_soft" && $_try -eq 1 ]]; then
                # Kept, should the reply asked again be worse (#2679 C7).
                _keep="$_ops" _keep_soft="$_soft" _keep_by="$_by" _keep_x=("${_ZB_REC_HOLD_X[@]}") _keep_r="$_ZB_REC_HOLD_RAISED" _keep_u="$_ZB_REC_HOLD_UNSAID"; _zb_rec_lines_union _keep_soft "$_left"
                _n=1; _probs="$_soft"
            elif (( _n == 0 )); then
                _zb_rec_lines_union _soft "$_left"; [[ -n "$_soft" ]] && _ZB_REC_TAKE_NOTES+="$_soft"$'\n'
                _ZB_REC_TAKE_OPS="$_ops"
                [[ "$_ops" == "[]" ]] && return 0
                # The ids go out as they come; the file's message is the library's
                # own (_ZB_REC_ERR): no subshell to read it (ADR-065).
                _ZB_REC_ERR=""
                if zb_rec_apply "$_file" "$_by" "$_ops" 2>/dev/null; then
                    return 0
                else _ZB_REC_LIB_RC=$?; fi
                _ZB_REC_TAKE_OPS="[]"
                _out="$_ZB_REC_ERR"
                if [[ "$_out" =~ ^change\ ([0-9]+):\ (.*)$ ]]; then
                    _ZB_REC_LIB_RC=0
                    # The change's own line: a hook may have dropped changes before it.
                    _probs="$(jq -r --argjson n "${BASH_REMATCH[1]}" '.[$n - 1].line // "?"' <<< "$_ops" 2>/dev/null)"
                    _probs="line ${_probs:-?}: ${BASH_REMATCH[2]}"
                    (( ${#_probs} > 200 )) && _probs="${_probs:0:199}…"
                    _n=1
                    _zb_rec_take_blank_step; case $? in 0) continue ;; 2) return 3 ;; esac
                else
                    _zb_rec_take_fail "the records file refused the write for its own reasons: $_out"; return 3
                fi
            fi
            break
        done
        (( _try == 2 )) && break
        # The lines left out are named too, beside a status still owed.
        _zb_rec_lines_union _probs "$_soft"; _zb_rec_lines_union _probs "$_left"; _zb_rec_quote_lines _p "$_probs" "$_reply"
        _p="$(stage_prompt_reask "$_prompt" $'\n'"$_p" "$_reply")"
    done
    # A soft problem never costs the reply: a first reply whose only problems
    # were soft stands when the one asked again cannot be used.
    if [[ -n "$_keep" ]]; then
        _ZB_REC_TAKE_NOTES+="$_keep_soft"$'\n'"the reply asked again could not be used (${_probs//$'\n'/; }), so the first was kept"$'\n'
        # What the hook read off the kept reply is what the stage reads after.
        _ZB_REC_TAKE_OPS="$_keep" _ZB_REC_HOLD_X=("${_keep_x[@]}") _ZB_REC_HOLD_RAISED="$_keep_r" _ZB_REC_HOLD_UNSAID="$_keep_u"
        [[ "$_keep" == "[]" ]] && return 0
        _ZB_REC_ERR=""
        zb_rec_apply "$_file" "$_keep_by" "$_keep" 2>/dev/null && return 0
        _ZB_REC_LIB_RC=$?; _ZB_REC_TAKE_OPS="[]"
        _zb_rec_take_fail "the records file refused the write for its own reasons: $_ZB_REC_ERR"; return 3
    fi
    _zb_rec_lines_union _soft "$_left"; _zb_rec_take_unusable "$_file" "$_by" "$_ops" "$_held" "$_probs" "$_soft"
    return 2
}
