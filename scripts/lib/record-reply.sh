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
def ws: gsub("^[ \t]+|[ \t\r]+$"; "");
def kindrec($st; $id): ([$st.records[] | select(.id == $id)][0].kind);
def typed($t; $v):
  if $t == "string" then {v: $v}
  elif $t == "boolean" then (if $v == "true" then {v: true} elif $v == "false" then {v: false} else null end)
  elif $t == "number" then (($v | tonumber?) as $n | if $n == null then null else {v: $n} end)
  elif $t == "array" then {v: ($v | split(",") | map(ws) | map(select(. != "")))}
  else (($v | fromjson?) as $o | if ($o | type) == "object" then {v: $o} else null end) end;
store($zbraw) as $st
| ($zbreply | split("\n") | to_entries) as $lines
| reduce $lines[] as $e ({ops: [], probs: [], cur: null, last: null};
    ($e.key + 1) as $k | ($e.value | ws) as $l
    | if $l == "" then .cur = null | .last = null
      elif $l == "LOOP_COMPLETE" then .
      elif ($l | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}(-[0-9]+)?:")) then
        ($l | capture("^(?<code>[A-Z]{2}[A-Z][A-Z0-9]{2,3})(-(?<n>[0-9]+))?:\\s*(?<state>[a-z][a-z-]*)?\\s*((—|–|--?)\\s*(?<text>.*))?$") // null) as $h
        | if $h == null or $h.state == null then .probs += ["line \($k): a record line is <id or code>: <state> — <text>"] | .cur = null | .last = null
          elif $h.n != null then ("\($h.code)-\($h.n)") as $id
            | if kindrec($st; $id) == null then .probs += ["line \($k): no record \($id)"] | .cur = null | .last = null
              else .ops += [{op: "move", id: $id, to: $h.state, by: $by, note: (if ($h.text // "") != "" then {text: $h.text} else {} end), line: $k}]
                | .cur = (.ops | length - 1) | .last = {at: "text"} end
          else kindof($h.code) as $kd
            | if $kd == null then .probs += ["line \($k): no kind has the prefix \($h.code[0:2])"] | .cur = null | .last = null
              elif $h.state != rules.kinds[$kd].initial then .probs += ["line \($k): a new \($kd) starts \(rules.kinds[$kd].initial), not \($h.state)"] | .cur = null | .last = null
              elif ($h.text // "") == "" then .probs += ["line \($k): a new record needs its text"] | .cur = null | .last = null
              else .ops += [{op: "new", code: $h.code, by: $by, text: $h.text, fields: {}, line: $k}]
                | .cur = (.ops | length - 1) | .last = {at: "text"} end end
      elif ($l | test("^[a-z][a-z ]*[a-z]:|^[a-z]:")) then
        ($l | capture("^(?<key>[a-z][a-z ]*[a-z]|[a-z]):\\s*(?<val>.*)$")) as $f | ($f.key | gsub(" "; "_")) as $key
        | if .cur == null then .probs += ["line \($k): a field line under no record"] | .last = null
          else .ops[.cur] as $op
            | if $op.op == "move" and ($key | IN("why", "accepted_if", "quote")) then .ops[.cur].note[$key] = $f.val | .last = {at: "note", key: $key}
              else (if $op.op == "new" then kindof($op.code) else kindrec($st; $op.id) end) as $kd
                | rules.kinds[$kd].fields[$key] as $spec
                | if $spec == null then .probs += ["line \($k): a \($kd) has no field \($key)"] | .last = null
                  else typed($spec.type; $f.val) as $tv
                    | if $tv == null then .probs += ["line \($k): \($key) takes a \($spec.type)"] | .last = null
                      elif $op.op == "new" then .ops[.cur].fields[$key] = $tv.v | .last = (if $spec.type == "string" then {at: "field", key: $key} else null end)
                      else .ops += [{op: "field", id: $op.id, field: $key, value: $tv.v, by: $by, line: $k}]
                        | .last = (if $spec.type == "string" then {at: "op", i: (.ops | length - 1)} else null end) end end end end
      elif .last == null then .probs += ["line \($k): not in the form"]
      elif .last.at == "text" then (if .ops[.cur].op == "new" then .ops[.cur].text += " " + $l else .ops[.cur].note.text = (((.ops[.cur].note.text // "") + " " + $l) | ws) end)
      elif .last.at == "note" then .ops[.cur].note[.last.key] += " " + $l
      elif .last.at == "field" then .ops[.cur].fields[.last.key] += " " + $l
      else .ops[.last.i].value += " " + $l end)
| [.ops[] | select(.op != "new") | .id] as $answered
| .probs += [$m.owes[]? | select(. as $o | $answered | index($o) | not) | "\(.) is owed an answer and has none"]
| {ops, probs}'

# zb_rec_reply_ops_v <ops-var> <problems-var> <store> <message-json> <by> <reply>
# — the reply's record changes (a JSON list, each with its line) and its
# problems (one a line); rc 1 when there is one. Writes nothing.
zb_rec_reply_ops_v() {
    local -n _zro_ops="$1" _zro_probs="$2"
    local _store="$3" _raw="/dev/null" _res
    _zro_ops="[]"; _zro_probs=""
    [[ -e "$_store" ]] && _raw="$_store"
    _res="$(jq -n -c --slurpfile rules "$_ZB_REC_RULES" --rawfile zbraw "$_raw" --argjson m "$4" --arg by "$5" \
        --rawfile zbreply /dev/fd/3 "$_ZB_REC_JQ_DEFS $_ZB_REC_REPLY_JQ" 3<<< "$6" 2>&1)" \
        || { _zro_probs="the reply could not be read: ${_res//$'\n'/ }"; return 1; }
    _zro_ops="$(jq -c '.ops' <<< "$_res")"
    _zro_probs="$(jq -r '.probs[]' <<< "$_res")"
    [[ -z "$_zro_probs" ]]
}

# zb_rec_reply_take <store> <message-json> <by> <ask-fn> <prompt> — ask the
# model (<ask-fn> <prompt> prints its reply), turn the reply into record
# changes and apply them in one write. A reply with problems is asked again
# once, naming each wrong line (stage_prompt_reask); still wrong, the stage is
# unusable: rc 2, saying why, nothing written. Prints the changes' ids.
zb_rec_reply_take() {
    local _store="$1" _msg="$2" _by="$3" _ask="$4" _prompt="$5" _p _reply _ops _probs _out _try _n _ln
    _p="$_prompt"
    for _try in 1 2; do
        _reply="$("$_ask" "$_p")" || { _zb_rec_fail "unusable: the model was not asked (rc $?)"; return 2; }
        if zb_rec_reply_ops_v _ops _probs "$_store" "$_msg" "$_by" "$_reply"; then
            if _out="$(zb_rec_apply "$_store" "$_ops" 2>&1)"; then
                [[ -z "$_out" ]] || printf '%s\n' "$_out"
                return 0
            fi
            _out="${_out#record-store: }"
            if [[ "$_out" =~ ^change\ ([0-9]+):\ (.*)$ ]]; then
                _n="${BASH_REMATCH[1]}"; _ln="$(jq -r --argjson n "$_n" '.[$n - 1].line' <<< "$_ops")"
                _probs="line $_ln: ${BASH_REMATCH[2]}"
            else
                _probs="$_out"
            fi
        fi
        (( _try == 1 )) && _p="$(stage_prompt_reask "$_prompt" $'\n'"$_probs" "$_reply")"
    done
    _zb_rec_fail "unusable: ${_probs//$'\n'/; }"
    return 2
}
