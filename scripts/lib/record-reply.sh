#!/usr/bin/env bash
# scripts/lib/record-reply.sh — one plain-line reply form for every stage, and
# one parser that turns it into record changes (#2676 R1, ADR-077 §8).
#
# A model never writes JSON (ADR-060): it writes these lines, and the engine
# makes the records.
#   <CODE>: <first state> — <text>   a new record (FNLOCK: open — …); the
#                                    store gives the number (ADR-077 §4)
#   <ID>: <state> — <text>           an answer: the record moves to <state>
#   <field>: <value>                 a field of the record's kind; under an
#                                    answer, why / accepted if / quote are kept
#                                    with the move
# A line right under a header or field that is neither carries on its text; a
# blank line ends the item; the stop word is the engine's. Anything else, an
# unknown id, a missed owed answer, or a change the rules refuse is a problem,
# named by its line, and the stage asks again once (ADR-060 §6–§8).
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_REPLY_LOADED:-}" ]] && return 0
_ZB_RECORD_REPLY_LOADED=1

# shellcheck source=./record-store.sh
source "${BASH_SOURCE[0]%/*}/record-store.sh"
# shellcheck source=./stage-prompt.sh
declare -F stage_prompt_reask >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-prompt.sh"

_ZB_REC_REPLY_JQ='
# One pass, no backtracking: a regex trim tries again from every blank inside
# the text, which costs the square of a long run of blanks.
def ws: explode as $c | [$c | to_entries[] | select(.value != 32 and .value != 9 and .value != 13) | .key] as $k
  | if ($k | length) == 0 then "" else $c[$k[0]:$k[-1] + 1] | implode end;
def kindrec($st; $id): $st.ix[$id].kind;
def typed($t; $v):
  if $t == "string" then {v: $v}
  elif $t == "boolean" then (if $v == "true" then {v: true} elif $v == "false" then {v: false} else null end)
  elif $t == "number" then ([$v | tonumber?] | if length == 1 and ((.[0] | isnan or isinfinite) | not) then {v: .[0]} else null end)
  elif $t == "array" then {v: ($v | split(",") | map(ws) | map(select(. != "")))}
  else ([$v | fromjson?] | if length == 1 and (.[0] | type) == "object" then {v: .[0]} else null end) end;
def notekeys: ["why", "accepted_if", "quote"];
# Text has a letter or digit that shows: format marks and blank fillers are not one.
def hastext: (. // "") | gsub("[\\p{Cf}\\x{115F}\\x{1160}\\x{3164}\\x{FFA0}]"; "") | test("[\\p{L}\\p{N}]");
def opkind($st; $op): if $op.op == "new" then kindof($op.code) else kindrec($st; $op.id) end;
def allfields: [rules.kinds[].fields | keys[]] | unique;
def recby($st; $id): $st.ix[$id].by;
($mraw | fromjson) as $m
| (if $zbraw == "" then {records: []} else store($zbraw) end) as $st0
# A message carrying records says what it showed; without it, an answer could not
# be told from a move another stage made.
| ([$st0.records[]?.id] | map({key: ., value: true}) | from_entries) as $have
| [($m.carries // [])[] | select($have[.] | not)] as $gone
| if (($m.carries // []) | length) > 0 and $m.seen == null then "NOSEEN"
  elif $st0 == null then "BROKEN"
  elif ($gone | length) > 0 then "MISSING \($gone | join(" "))"
  else
($st0 | {ix: (.records | map({key: .id, value: {kind, by, state, set: (.fields | keys)}}) | from_entries)}) as $st
| ($m.carries // []) as $carried
| ($carried | map({key: ., value: true}) | from_entries) as $ctab
| ($m.seen // {}) as $seen
| ($zbreply | split("\n") | to_entries) as $lines
| reduce $lines[] as $e ({ops: [], probs: [], cur: null, last: null, ans: {}, skip: false, given: {}};
    ($e.key + 1) as $k | ($e.value | ws) as $l
    | ([$l | capture("^(?<code>[A-Z]{2}[A-Z][A-Z0-9]{2,3})(-(?<n>[0-9]+))?:\\s*(?<state>[a-z]+(-[a-z]+)*)\\s*((—|–|--?)\\s*(?<text>.*))?$")?][0]) as $hdr
    | (if $hdr != null then null else [$l | capture("^(?<key>[A-Za-z][A-Za-z _]*[A-Za-z]|[A-Za-z]):\\s*(?<val>.*)$")?][0] end) as $fc
    | (($fc.key // "") | ascii_downcase | gsub(" "; "_")) as $fkey
    | (if $fc == null then false
       elif (notekeys + allfields | index($fkey)) != null then true
       else ($fc.key | test("^[a-z][a-z_]*$")) end) as $isfield
    | if $l == "" then .cur = null | .last = null | .skip = false
      elif $l == "LOOP_COMPLETE" then .
      elif $hdr == null and ($isfield | not) and ($l | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}(-[0-9]+)?:")) and kindof($l) != null then
        .probs += ["line \($k): a record line is <id or code>: <state> — <text>"] | .cur = null | .last = null | .skip = true
      elif $hdr != null then
        $hdr as $h | .skip = false
        | if false then .
          elif $h.n != null then ("\($h.code)-\($h.n)") as $id
            | if kindrec($st; $id) == null then .probs += ["line \($k): no record \($id)"] | .cur = null | .last = null | .skip = true
              elif ($ctab[$id] | not) then .probs += ["line \($k): \($id) is not in this message"] | .cur = null | .last = null | .skip = true
              elif .ans[$id] then .probs += ["line \($k): \($id) is answered once a reply"] | .cur = null | .last = null | .skip = true
              elif $h.text | hastext | not then .probs += ["line \($k): an answer needs its text"] | .cur = null | .last = null | .skip = true
              elif $seen[$id] != null and $seen[$id] != $st.ix[$id].state then
                .probs += ["line \($k): \($id) is \($st.ix[$id].state) now, not \($seen[$id])"] | .ans[$id] = true | .cur = null | .last = null | .skip = true
              else ($seen[$id] // $st.ix[$id].state) as $rs | kindrec($st; $id) as $kn | rules.kinds[$kn] as $K
                # The rules, read here, so each refused line is named (the store names only its first).
                | (if $h.state == $rs then
                     (if $by != recby($st; $id)
                         and ([$K.moves[] | select((.from | index($rs)) != null and may($by; .by; recby($st; $id)))] | length) == 0
                         and ([$K.fields[] | select(may($by; .by; recby($st; $id)))] | length) == 0
                      then "\($by) may not note \($id): no move from \($rs) or field of a \($kn) is theirs" else null end)
                   elif ($K.states | index($h.state)) == null then "a \($kn) has no state \($h.state)"
                   else [$K.moves[] | select(.to == $h.state and (.from | index($rs)) != null)] as $ms
                     | if ($ms | length) == 0 then "no move for \($id) from \($rs) to \($h.state); \(movesfrom($K; $rs))"
                       elif ([$ms[] | select(may($by; .by; recby($st; $id)))] | length) == 0
                         then "\($by) may not move \($id) from \($rs) to \($h.state); \(movesfrom($K; $rs))"
                       else null end end) as $why
                | if $why != null then .probs += ["line \($k): \($why)"] | .ans[$id] = true | .cur = null | .last = null | .skip = true
                  else (if $h.state == $rs then {op: "note", id: $id, at: $rs, by: $by, note: {text: $h.text}, line: $k}
                     else {op: "move", id: $id, at: $rs, to: $h.state, by: $by, note: {text: $h.text}, line: $k} end) as $o
                  | .ops += [$o] | .ans[$id] = true | .cur = (.ops | length - 1) | .last = {at: "text"} end end
          else kindof($h.code) as $kd
            | if $kd == null then .probs += ["line \($k): no kind has the prefix \($h.code[0:2])"] | .cur = null | .last = null | .skip = true
              elif $h.state != rules.kinds[$kd].initial then .probs += ["line \($k): a new \($kd) starts \(rules.kinds[$kd].initial), not \($h.state)"] | .cur = null | .last = null | .skip = true
              elif $h.text | hastext | not then .probs += ["line \($k): a new record needs its text"] | .cur = null | .last = null | .skip = true
              else .ops += [{op: "new", code: $h.code, by: $by, text: $h.text, fields: {}, line: $k}]
                | .cur = (.ops | length - 1) | .last = {at: "text"} end end
      elif .skip then .
      elif $isfield then
        {val: $fc.val} as $f | $fkey as $key
        | if .cur == null then .probs += ["line \($k): a field line under no record"] | .last = null
          elif .given["\(.cur)|\($key)"] then .probs += ["line \($k): \($key) of \(.ops[.cur] | .id // .code) is given twice"] | .last = null
          else .given["\(.cur)|\($key)"] = true | .ops[.cur] as $op | opkind($st; $op) as $kd0
            | rules.kinds[$kd0].fields[$key] as $own
            | (($op.op == "move" or $op.op == "note") and ($key | IN("why", "accepted_if", "quote"))) as $notekey
            | ($notekey and $own != null and (may($by; $own.by; recby($st; $op.id)))) as $mine
            | if $notekey and $mine and ($st.ix[$op.id].set | index($key)) != null
                 and $m.seenset != null and (($m.seenset[$op.id] // []) | index($key)) == null
              then .probs += ["line \($k): \($key) of \($op.id) was set since it was read"] | .last = {at: "skip"}
              elif $notekey and (($mine | not) or ($st.ix[$op.id].set | index($key)) != null)
              then .ops[.cur].note[$key] = $f.val | .last = {at: "note", key: $key}
              else $kd0 as $kd
                | rules.kinds[$kd].fields[$key] as $spec
                | if $spec == null then .probs += ["line \($k): a \($kd) has no field \($key)"] | .last = null
                  else typed($spec.type; $f.val) as $tv
                    | if $op.op != "new" and (pfields(rules.kinds[$kd]; $op.id) | has($key)) then .probs += ["line \($k): \($key) follows the prefix of \($op.id): it is never set"] | .last = null
                      elif $op.op != "new" and ($st.ix[$op.id].set | index($key)) != null then .probs += ["line \($k): \($key) of \($op.id) " + (if $m.seenset != null and (($m.seenset[$op.id] // []) | index($key)) == null then "was set since it was read" else "is set already" end)] | .last = (if $m.seenset != null and (($m.seenset[$op.id] // []) | index($key)) == null then {at: "skip"} else null end)
                      elif $tv != null and deep($tv.v) then .probs += ["line \($k): \($key) is nested more than 64 levels"] | .last = null
                      elif $tv == null and $spec.type == "object" and ($f.val | test("^\\s*\\{")) then .probs += ["line \($k): \($key) is not JSON, or is nested more than 64 levels"] | .last = null
                      elif $tv == null then .probs += ["line \($k): \($key) takes a \($spec.type)"] | .last = null
                      elif $op.op == "new" and (pfields(rules.kinds[$kd]; $op.code) | has($key)) then .ops[.cur].fields[$key] = $tv.v | .last = null
                      elif fielderr(rules.kinds[$kd]; $kd; $key; $tv.v; $by; (if $op.op == "new" then $by else recby($st; $op.id) end)) != null
                        then .probs += ["line \($k): \(fielderr(rules.kinds[$kd]; $kd; $key; $tv.v; $by; (if $op.op == "new" then $by else recby($st; $op.id) end)))"] | .last = null
                      elif $op.op == "new" then .ops[.cur].fields[$key] = $tv.v | .last = (if $spec.type == "string" then {at: "field", key: $key} else null end)
                      else .ops += [{op: "field", id: $op.id, field: $key, value: $tv.v, by: $by, fresh: true, line: $k}]
                        | .last = (if $spec.type == "string" then {at: "op", i: (.ops | length - 1)} else null end) end end end end
      elif .last == null then .probs += ["line \($k): not in the form"]
      elif .last.at == "skip" then .
      elif .last.at == "text" then (if .ops[.cur].op == "new" then .ops[.cur].text += " " + $l else .ops[.cur].note.text += " " + $l end)
      elif .last.at == "note" then .ops[.cur].note[.last.key] += " " + $l
      elif .last.at == "field" then .ops[.cur].fields[.last.key] += " " + $l
      else .ops[.last.i].value += " " + $l end)
# A new record is checked by new() of the store itself, on an empty store: who may
# create it, and the fields its prefix fixes, in the words of the store.
| . as $r | .probs += [$r.ops[] | select(.op == "new") | . as $o
    | ({records: [], next: {}} | new($o.code; $o.by; $o.text; $o.fields)) | select(.error) | "line \($o.line): \(.error)"]
| .ans as $answered
| .probs += [$m.owes[]? | select(. as $o | $answered[$o] | not) | "\(.) is owed an answer and has none"]
# What changed in the store is never cut: only the problems of the reply itself are capped.
| ([.probs[] | select(test("^line [0-9]+: ([A-Z0-9-]+ is [a-z-]+ now, not |[a-z_]+ of [A-Z0-9-]+ was set since it was read$)"))]) as $moved
| ([.probs[] | select(test("^line [0-9]+: ([A-Z0-9-]+ is [a-z-]+ now, not |[a-z_]+ of [A-Z0-9-]+ was set since it was read$)") | not)]) as $own
| ($own | map(if length > 200 then .[:199] + "…" else . end)) as $own
| ($own | length) as $np
| (.ops | tojson), ($moved + (if $np > 20 then $own[:20] + ["… and \($np - 20) more"] else $own end))[]
end'

# The message with the states and set fields of the records it carries, as the
# store holds them (the first line), then each carried record that moved and
# each field set since the message's own (one a line); NOMSG or BROKEN alone.
_ZB_REC_REPLY_SEEN_JQ='
(try ($mraw | fromjson) catch null) as $m
| if ($m | type) != "object" then "NOMSG"
else (if $zbraw == "" then {records: []} else store($zbraw) end) as $s
  | if $s == null then "BROKEN"
    else (($m.carries // []) | map({key: ., value: true}) | from_entries) as $want
      | [$s.records[] | select($want[.id])] as $rs
      | ($rs | map({key: .id, value: true}) | from_entries) as $have
      | [($m.carries // [])[] | select($have[.] | not)] as $gone
      | if $keep and (($m.carries // []) | length) > 0 and $m.seen == null then "NOSEEN"
        elif ($gone | length) > 0 then "MISSING \($gone | join(" "))" else
        ($rs | map({key: .id, value: .state}) | from_entries) as $now
      | ($rs | map({key: .id, value: [.fields | to_entries[] | select(.value != null) | .key]}) | from_entries) as $nowset
      # The first reading keeps what the message showed, if it says.
      | (if $keep and $m.seen != null then {seen: $m.seen, seenset: ($m.seenset // {})} else {seen: $now, seenset: $nowset} end) as $base
      | ($m + $base | tojson),
        (if $m.seen == null then empty else
          ($rs[] | select($m.seen[.id] != null and $m.seen[.id] != .state) | "\(.id) is \(.state) now, not \($m.seen[.id])"),
          ($rs[] | .id as $i | ($nowset[$i] - ($m.seenset[$i] // []))[] | "\(.) of \($i) was set since it was read") end)
      end
    end end'

# What to do about an empty store, as the store itself says it: restore its
# copy if one is kept, else there is none.
_zb_rec_reply_kept() {
    if [[ -s "$1.bak" ]]; then printf 'zb_rec_restore %s puts its copy back' "$1"
    elif [[ -e "$1" && -e "$1.bak" ]]; then printf 'no earlier store is kept: move %s and %s aside to start a new store' "$1" "$1.bak"
    elif [[ -e "$1" ]]; then printf 'no earlier store is kept: move %s aside to start a new store' "$1"
    else printf 'its only copy, %s, is empty: move %s aside to start a new store' "$1.bak" "$1.bak"; fi
}

# zb_rec_reply_ops_v <ops-var> <problems-var> <store> <message-json> <by> <reply>
# — the reply's record changes (a JSON list, each with its line) and its
# problems (one a line); rc 1 when there is one, rc 2 when the store (or jq)
# fails, which is not the reply's fault. Writes nothing.
zb_rec_reply_ops_v() {
    local -n _zro_ops="$1" _zro_probs="$2"
    local _store="$3" _raw="/dev/null" _res
    _zro_ops="[]"; _zro_probs=""
    [[ -e "$_store" ]] && _raw="$_store"
    # A store it cannot read is not the reply's fault: rc 2, said so.
    if [[ ! -e "$_store" && -e "$_store.bak" ]]; then
        _zro_probs="the record store $_store is gone: $(_zb_rec_reply_kept "$_store")"; return 2
    elif [[ -e "$_store" && ! -s "$_store" ]]; then
        # Empty is broken, as the store itself reads it; only a store not there is new.
        _zro_probs="the record store $_store is empty: $(_zb_rec_reply_kept "$_store")"; return 2
    fi
    _res="$(jq -n -r -c --slurpfile rules "$_ZB_REC_RULES" --rawfile zbraw "$_raw" --rawfile mraw /dev/fd/4 --arg by "$5" --arg run "" --argjson try 0 \
        --rawfile zbreply /dev/fd/3 "$_ZB_REC_JQ_DEFS $_ZB_REC_REPLY_JQ" 3<<< "$6" 4<<< "$4" 2>&1)" \
        || { [[ "$_res" == *"Could not open $_store: "* ]] && _zro_probs="the record store $_store cannot be read: zb_rec_check $_store names why" \
                 || _zro_probs="jq: ${_res//$'\n'/ }"; return 2; }
    if [[ "$_res" == NOSEEN ]]; then
        _zro_probs="the message carries records but not what it showed of them (seen): make it with zb_rec_message"; return 2
    elif [[ "$_res" == BROKEN ]]; then
        _zro_probs="the record store $_store cannot be read: zb_rec_check $_store names why"; return 2
    elif [[ "$_res" == "MISSING "* ]]; then
        _zro_probs="the record store $_store does not hold: ${_res#MISSING } (carried by the message; zb_rec_check $_store names what it holds)"; return 2
    fi
    # The first line by read and the rest by its length: a pattern cut costs the
    # square of the text, which is long for a long reply.
    IFS= read -r _zro_ops <<< "$_res"
    _zro_probs="${_res:${#_zro_ops}+1}"
    [[ -z "$_zro_probs" ]]
}

# _zb_rec_reply_seen <msg-var> <changed-var> <message-json> <store> <first> — the
# message with what its records are now, and what changed since (one jq); a
# message that is not one, or a store that cannot be read, is said and rc 1.
_zb_rec_reply_seen() {
    local -n _zrs_m="$1" _zrs_c="$2"
    local _res _raw=/dev/null _asked="the model was not asked" _keep=false
    [[ "$5" == 1 ]] && _keep=true || _asked="the model is not asked again"
    if [[ ! -e "$4" && -e "$4.bak" ]]; then
        _zb_rec_fail "the record store $4 is gone: $(_zb_rec_reply_kept "$4"); $_asked"; return 1
    elif [[ -e "$4" && ! -s "$4" ]]; then
        _zb_rec_fail "the record store $4 is empty: $(_zb_rec_reply_kept "$4"); $_asked"; return 1
    fi
    [[ -e "$4" ]] && _raw="$4"
    # The message reaches jq on a descriptor: with every carried record's state
    # in it, it can be longer than one argument may be.
    _res="$(jq -n -r --rawfile zbraw "$_raw" --rawfile mraw /dev/fd/4 --argjson keep "$_keep" "$_ZB_REC_JQ_BASE $_ZB_REC_REPLY_SEEN_JQ" 4<<< "$3" 2>&1)" \
        || { [[ "$_res" == *"Could not open $4: "* ]] && _res=BROKEN || { _zb_rec_fail "jq could not run: ${_res//$'\n'/ }; $_asked"; return 1; }; }
    if [[ "$_res" == NOSEEN ]]; then
        _zb_rec_fail "the message carries records but not what it showed of them (seen): make it with zb_rec_message; $_asked"; return 1
    elif [[ "$_res" == "MISSING "* ]]; then
        # The message was made from another store, or this one lost them: not the model's.
        _zb_rec_fail "the record store $4 does not hold: ${_res#MISSING } (carried by the message; zb_rec_check $4 names what it holds); $_asked"; return 1
    elif [[ "$_res" == NOMSG ]]; then
        _zb_rec_fail "the caller's message is not a message (a JSON object): $_asked"; return 1
    elif [[ "$_res" == BROKEN ]]; then
        _zb_rec_fail "the record store $4 cannot be read: zb_rec_check $4 names why; $_asked"; return 1
    fi
    IFS= read -r _zrs_m <<< "$_res"
    _zrs_c="${_res:${#_zrs_m}+1}"
    return 0
}

# zb_rec_reply_take <store> <message-json> <by> <ask-fn> <prompt> — ask the
# model (<ask-fn> <prompt> prints its reply), turn the reply into record
# changes and apply them in one write. A reply with problems is asked again
# once, naming each wrong line (stage_prompt_reask); still wrong, the stage is
# unusable: rc 2, saying why, nothing written. A store that cannot be read or
# written is not the model's fault: rc 3, saying so, the model not asked again;
# a model call that fails is the call's: rc 4 (ADR-060 §8), not asked again.
# Prints the changes' ids.
zb_rec_reply_take() {
    local _store="$1" _msg="$2" _by="$3" _ask="$4" _prompt="$5" _p _reply _ops _probs _out _try _n _ln _seen _changed _other _pl _first
    local -A _have=()
    _p="$_prompt"
    # What the model cannot fix is said before it is asked: rc 3.
    if [[ ! "$_by" =~ ^[a-z][a-z0-9_-]*$ || "$_by" == raiser || "$_by" == any ]]; then
        _zb_rec_fail "the caller named no stage as who writes (${_by@Q}): the model was not asked"; return 3
    fi
    # The states the model is shown are the ones its answers are read against:
    # a record moved during the call is refused, never moved back unseen.
    _zb_rec_reply_seen _seen _changed "$_msg" "$_store" 1 || return 3
    for _try in 1 2; do
        # A failed call is the call's disposition, never the reply's form (ADR-060 §8).
        _reply="$("$_ask" "$_p")" || { _n=$?; _zb_rec_fail "the model call failed (rc $_n): the router's disposition, not the reply's form"; return 4; }
        zb_rec_reply_ops_v _ops _probs "$_store" "$_seen" "$_by" "$_reply"; _n=$?
        (( _n == 2 )) && { _zb_rec_fail "$_probs; the model is not asked again"; return 3; }
        if (( _n == 0 )); then
            # The ids go out as they come; the store's messages are kept apart.
            if { _out="$(zb_rec_apply "$_store" "$_ops" 2>&1 1>&4 4>&-)"; } 4>&1; then
                [[ -z "$_out" ]] || printf '%s\n' "$_out" >&2
                return 0
            fi
            _out="${_out#record-store: }"
            if [[ "$_out" =~ ^change\ ([0-9]+):\ (.*)$ ]]; then
                _n="${BASH_REMATCH[1]}"; _ln="$(jq -r --argjson n "$_n" '.[$n - 1].line' <<< "$_ops")"
                _probs="line $_ln: ${BASH_REMATCH[2]}"
                (( ${#_probs} > 200 )) && _probs="${_probs:0:199}…"
            else
                _zb_rec_fail "the record store refused the write for its own reasons: $_out"; return 3
            fi
        fi
        if (( _try == 2 )); then
            # On the last ask, a store that changed under the stage, and nothing
            # else, is not the reply's fault.
            # A carried record the store no longer holds is the store's too: carried
            # ids are the keys of seen, written "ID":"state" (no cut of the message,
            # which costs the square of its length).
            _other=0
            while IFS= read -r _pl; do
                [[ "$_pl" =~ ^line\ [0-9]+:\ ([A-Z0-9-]+\ is\ [a-z-]+\ now,\ not\ |[a-z_]+\ of\ [A-Z0-9-]+\ was\ set\ since\ it\ was\ read$) ]] && continue
                [[ "$_pl" =~ ^line\ [0-9]+:\ no\ record\ ([A-Z0-9-]+)$ && "$_seen" == *"\"${BASH_REMATCH[1]}\":\""* ]] && continue
                _other=1
            done <<< "$_probs"
            (( _other )) || { _zb_rec_fail "the record store changed under the stage while it was asked: ${_probs//$'\n'/; }"; return 3; }
            break
        fi
        # Every carried record that moved, and every field set, since the model
        # was shown them is named, then read against the store as it is now.
        _zb_rec_reply_seen _seen _changed "$_seen" "$_store" 0 || return 3
        _have=(); _first=""
        while IFS= read -r _pl; do
            [[ "$_pl" =~ ^line\ [0-9]+:\ (.+)$ ]] && _have["${BASH_REMATCH[1]}"]=1
        done <<< "$_probs"
        while IFS= read -r _pl; do
            [[ -n "$_pl" && -z "${_have[$_pl]:-}" ]] && _first+="$_pl"$'\n'
        done <<< "$_changed"
        _probs="$_first$_probs"
        _p="$(stage_prompt_reask "$_prompt" $'\n'"$_probs" "$_reply")"
    done
    _zb_rec_fail "unusable: ${_probs//$'\n'/; }"
    return 2
}
