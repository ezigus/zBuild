#!/usr/bin/env bash
# scripts/lib/record-check.sh — the shared record's checks (ADR-077 §5):
# zb_rec_check checks a store against the rules, zb_rec_rules_check checks the
# rules themselves. Loaded by record-store.sh, whose rules and jq helpers they
# use; split from it to keep each file under 500 lines (ADR-076).
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

# zb_rec_check <store> — the store against the rules: JSON, known kinds and
# states, ids unique, each id of its kind's form and below its code's counter, known
# fields. Prints each problem; rc 1 when there is one.
zb_rec_check() {
    local _out
    [[ -r "$1" ]] || { printf 'record-store: cannot read %s\n' "$1"; return 1; }
    # Only the shape is required here; what is wrong inside is named below.
    # jq -e exits 1 for "false"; any other failure is jq's own.
    _out="$(jq -n -e --rawfile zbraw "$1" "$_ZB_REC_JQ_BASE parsed(\$zbraw) | length == 1 and (.[0] | type == \"object\" and (.records | type) == \"array\")" 2>&1)"
    case $? in
        0) ;;
        1) printf 'record-store: %s is not a record store\n' "$1"; return 1 ;;
        *) printf 'record-store: jq: %s\n' "${_out//$'\n'/ }"; return 1 ;;
    esac
    _out="$(jq -r --slurpfile rules "$_ZB_REC_RULES" "$_ZB_REC_JQ_DEFS"'
      . as $st
      | ([.records[] | objects | .id | strings] | group_by(.) | map(select(length > 1) | "\(.[0]): a duplicate id")[]),
        (if ((.next // {}) | type) != "object" then "the counters (next) must be an object" else empty end),
        ((.next // {}) | objects | to_entries[] | select(.value | (type == "number" and . == floor and . >= 0 and . <= 1e15) | not)
          | "counter \(.key) is not a whole number of at most 10^15"),
        (.records[] | . as $r
          | if ($r | type) != "object" or ($r.id | type) != "string" or ($r.kind | type) != "string" or ($r.fields | type) != "object" or ($r.history | type) != "array"
              then "\(($r | objects | .id | strings) // "a record"): its fields must be an object and its history a list, with a text id and kind"
            else kind($r.kind) as $K
          | if $K == null then "\($r.id): unknown kind \($r.kind)"
            elif ($K.states | index($r.state)) == null then "\($r.id): a \($r.kind) has no state \($r.state)"
            elif ($r.id | test("^(" + ($K.prefixes | join("|")) + ")[A-Z][A-Z0-9]{2,3}-[0-9]+$") | not) then "\($r.id): not a \($r.kind) id"
            elif ($r.id | split("-")) as [$c, $nn] | ($nn | tonumber?) as $n | $n != null and $n >= ((($st.next // {}) | objects | .[$c]) // 1)
              then "\($r.id): at or above its counter, so it could be minted again"
            elif ([ pfields($K; $r.id) | to_entries[] | . as $e | select($r.fields[$e.key] != $e.value) ] | length) > 0
              then "\($r.id): \([pfields($K; $r.id) | to_entries[] | . as $e | select($r.fields[$e.key] != $e.value) | .key] | join(", ")) follows the prefix \($r.id[0:2])"
            else ([ $r.fields | keys[] | select($K.fields[.] == null) | "\($r.id): a \($r.kind) has no field \(.)" ][]) end end)' "$1" 2>&1)" \
        || { printf 'record-store: %s: %s\n' "$1" "$_out"; return 1; }
    [[ -z "$_out" ]] && return 0
    printf 'record-store: %s\n' "${_out//$'\n'/$'\n'record-store: }"
    return 1
}

# zb_rec_rules_check — the rules are consistent: each kind's prefixes are two
# capital letters, none shared,
# its first state and every move's states are its own, every move and field
# names who may make it, and field types are JSON's.
zb_rec_rules_check() {
    local _out
    # One JSON object with kinds, or it is no rules file: an empty file passes no check.
    _out="$(jq -n -r --slurpfile zbr "$_ZB_REC_RULES" '
      if ($zbr | length) != 1 or (($zbr[0].kinds | type) != "object") or (($zbr[0].kinds | length) == 0)
      then "the rules file is not one JSON object with its kinds" else $zbr[0] |
      (.kinds | [.[].prefixes // [] | .[]] | group_by(.) | map(select(length > 1) | "prefix \(.[0]) used twice")[]),
      (.kinds | to_entries[] | select((.value.prefixes | type) != "array" or (.value.prefixes | length) == 0
          or any(.value.prefixes[]; test("^[A-Z]{2}$") | not)) | "\(.key): its prefixes must be two capital letters each"),
      (.kinds | to_entries[] | .key as $k | .value as $K
        | (if ($K.states | index($K.initial)) == null then "\($k): first state \($K.initial) is not one of its states" else empty end),
          (($K.closed // [])[] | . as $s | select(($K.states | index($s)) == null) | "\($k): closed state \($s) is not one of its states"),
          ($K.moves[] | (.from + [.to])[] | . as $s | select(($K.states | index($s)) == null) | "\($k): a move names unknown state \($s)"),
          ($K.moves[] | select((.by | length) == 0) | "\($k): a move to \(.to) names no one"),
          (if ($K.create | type) != "array" or any($K.create[]?; type != "string") then "\($k): create must be a list of stage names"
           elif ($K.create | length) == 0 then "\($k): names no one who may create it" else empty end),
          ([($K.prefix_fields // {})[] | keys[]] | unique) as $fixed
          | ($K.fields | to_entries[] | . as $fd
            | select(((.value.by | length) == 0 and ($fixed | index($fd.key) | not)) or ([.value.type] | inside(["string","number","boolean","array","object"]) | not))
            | "\($k): field \(.key) needs a JSON type and who may set it"),
          ($K.fields | to_entries[] | select((.value.by | length) == 0) | .key as $fk
            | ([$K.prefixes // [] | .[] | select((($K.prefix_fields // {})[.] // {}) | has($fk) | not)][0]) as $miss
            | select($miss != null and ($fixed | index($fk)) != null)
            | "\($k): field \($fk) is set by no stage, so every prefix must fix it; \($miss) does not"),
          (($K.prefix_fields // {}) | to_entries[] | . as $pe
            | if ($K.prefixes // [] | index($pe.key)) == null then "\($k): prefix_fields names \($pe.key), not one of its prefixes"
              else ($pe.value | to_entries[]
                | if $K.fields[.key] == null then "\($k): prefix_fields for \($pe.key) sets \(.key), not one of its fields"
                  elif (.value | type) != $K.fields[.key].type then "\($k): prefix_fields for \($pe.key) sets \(.key) to a \(.value | type), not a \($K.fields[.key].type)"
                  else empty end) end)) end' 2>&1)" \
        || { printf 'record-store: %s: %s\n' "$_ZB_REC_RULES" "$_out"; return 1; }
    [[ -z "$_out" ]] && return 0
    printf 'record-store: %s\n' "${_out//$'\n'/$'\n'record-store: }"
    return 1
}
