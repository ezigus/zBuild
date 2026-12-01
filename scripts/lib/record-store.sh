#!/usr/bin/env bash
# scripts/lib/record-store.sh — the shared record: one record for every
# statement a run makes, with its state, kept as JSON (#2675, ADR-077).
#
# A record is {id, kind, text, by, state, fields, history}. Its kind, states,
# moves and fields come from config/records.json and from nowhere else: this
# library is the one place they are enforced. A store is one JSON file,
# {schema, next, records}; `next` holds each prefix's next number, so an id is
# never reused, a removed record's included. Every write is made under
# <store>.lock, checked before it lands, and written to a temporary file beside
# the store and moved: a refused change leaves the store as it was. History
# entries carry the run (ZBUILD_RUN_ID) and the try (ZBUILD_STAGE_TRY); no clock.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_STORE_LOADED:-}" ]] && return 0
_ZB_RECORD_STORE_LOADED=1

_ZB_REC_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZB_REC_RULES="${ZBUILD_RECORD_RULES:-$_ZB_REC_DIR/../../config/records.json}"
# shellcheck source=./compat.sh
declare -F zbuild_has_flock >/dev/null 2>&1 || source "$_ZB_REC_DIR/compat.sh"

_zb_rec_fail() { printf 'record-store: %s\n' "$1" >&2; return 1; }

# The rules and the helpers every program shares.
_ZB_REC_JQ_DEFS='
def rules: $rules[0];
def kind($k): rules.kinds[$k];
def at($id): (.records | map(.id == $id) | index(true));
def hist($s; $b): {state: $s, by: $b, run: $run, try: $try};
def may($b; $allowed; $raiser):
  ($allowed | index($b)) != null
  or (($allowed | index("any")) != null)
  or (($allowed | index("raiser")) != null and $b == $raiser);
def notstage($b): if $b == "raiser" or $b == "any" then "\($b) is not a stage: name who writes" else null end;
def nextnum($K): ([.records[] | select(.id | startswith($K.prefix + "-")) | .id | split("-")[1] | tonumber] | max // 0) as $hi
  | [(.next[$K.prefix] // 1), $hi + 1] | max;
def fielderr($K; $kname; $f; $v; $b; $raiser):
  $K.fields[$f] as $spec
  | if $spec == null then "a \($kname) has no field \($f)"
    elif ($v | type) != $spec.type then "\($kname) field \($f) takes a \($spec.type), not a \($v | type)"
    elif may($b; $spec.by; $raiser) | not then "\($b) may not set \($f) on a \($kname)"
    else null end;
'

# _zb_rec_update <store> <program> [jq args…] — run <program> over the store
# ({schema, next, records}, made empty when absent) under <store>.lock. The
# program yields {store, out} or {error}; an error is said and nothing is
# written. _ZB_REC_OUT holds `out`.
_ZB_REC_OUT=""
_zb_rec_update() {
    local _store="$1" _dir="."
    [[ "$_store" == */* ]] && _dir="${_store%/*}"
    # flock is required software (#2688): without it two writers could mint one id.
    zbuild_has_flock || { _zb_rec_fail "flock is required to write $_store (two writers could mint one id); install it"; return 1; }
    mkdir -p "$_dir" 2>/dev/null || { _zb_rec_fail "could not make $_dir"; return 1; }
    { : >> "$_store.lock"; } 2>/dev/null || { _zb_rec_fail "could not write $_store.lock"; return 1; }
    {
        flock -w 30 9 || { _zb_rec_fail "could not lock $_store"; return 1; }
        _zb_rec_update_locked "$@"
    } 9>> "$_store.lock"
}

_zb_rec_update_locked() {
    local _store="$1" _prog="$2" _cur _res _err _try="${ZBUILD_STAGE_TRY:-0}"
    shift 2
    [[ "$_try" =~ ^[0-9]+$ ]] || _try=0
    _cur='{"schema":1,"next":{},"records":[]}'
    # A file that is there but empty was cut short: never start it again.
    [[ -e "$_store" && ! -s "$_store" ]] && { _zb_rec_fail "$_store is empty, not a record store"; return 1; }
    if [[ -s "$_store" ]]; then
        _cur="$(<"$_store")"
        jq -e 'type == "object" and (.records | type) == "array"' >/dev/null 2>&1 <<< "$_cur" \
            || { _zb_rec_fail "$_store is not a record store"; return 1; }
    fi
    _res="$(jq -c --slurpfile rules "$_ZB_REC_RULES" --arg run "${ZBUILD_RUN_ID:-}" --argjson try "$_try" \
        "$@" "$_ZB_REC_JQ_DEFS $_prog" <<< "$_cur" 2>&1)" || { _zb_rec_fail "jq: $_res"; return 1; }
    _err="$(jq -r '.error // empty' <<< "$_res")"
    [[ -z "$_err" ]] || { _zb_rec_fail "$_err"; return 1; }
    _ZB_REC_OUT="$(jq -r '.out // empty' <<< "$_res")"
    local _tmp="$_store.$BASHPID.tmp"
    if ! jq '.store' <<< "$_res" > "$_tmp" 2>/dev/null || ! mv -f "$_tmp" "$_store" 2>/dev/null; then
        rm -f "$_tmp" 2>/dev/null
        _zb_rec_fail "could not write $_store"
        return 1
    fi
}

# zb_rec_new_v <var> <store> <kind> <by> <text> [fields-json] — a new record in
# its kind's first state; <var> gets its id.
zb_rec_new_v() {
    local -n _zrn_out="$1"
    _zrn_out=""
    _zb_rec_update "$2" '
      kind($k) as $K
      | if $K == null then {error: "unknown kind \($k)"}
        elif $text == "" then {error: "a record needs its text"}
        elif $by == "" then {error: "a record needs who wrote it"}
        elif notstage($by) != null then {error: notstage($by)}
        elif ((($K.create // []) | index($by)) == null and (($K.create // []) | index("any")) == null)
          then {error: "\($by) may not create a \($k)"}
        elif ($fields | type) != "object" then {error: "fields must be an object"}
        else
          ([ $fields | to_entries[] | fielderr($K; $k; .key; .value; $by; $by) | select(. != null) ][0]) as $e
          | if $e != null then {error: $e}
            else nextnum($K) as $n | "\($K.prefix)-\($n)" as $id
              | {out: $id,
                 store: (.next[$K.prefix] = $n + 1
                   | .records += [{id: $id, kind: $k, text: $text, by: $by, state: $K.initial,
                                   fields: $fields, history: [hist($K.initial; $by)]}])}
            end
        end' --arg k "$3" --arg by "$4" --arg text "$5" --argjson fields "${6:-{\}}" || return 1
    _zrn_out="$_ZB_REC_OUT"
}

# zb_rec_move <store> <id> <state> <by> — change a record's state, if its kind
# has the move and the move names <by>; the change joins its history.
zb_rec_move() {
    _zb_rec_update "$1" '
      at($id) as $i
      | if notstage($by) != null then {error: notstage($by)}
        elif $i == null then {error: "no record \($id)"}
        else .records[$i] as $r | kind($r.kind) as $K
          | if ($K.states | index($to)) == null then {error: "a \($r.kind) has no state \($to)"}
            else [ $K.moves[] | select(.to == $to and (.from | index($r.state)) != null) ] as $ms
              | if ($ms | length) == 0 then {error: "no move for \($id) from \($r.state) to \($to)"}
                elif ([ $ms[] | select(may($by; .by; $r.by)) ] | length) == 0
                  then {error: "\($by) may not move \($id) from \($r.state) to \($to)"}
                else {out: $id, store: (.records[$i].state = $to | .records[$i].history += [hist($to; $by)])}
                end
            end
        end' --arg id "$2" --arg to "$3" --arg by "$4"
}

# zb_rec_field <store> <id> <field> <json-value> <by> — set one of the kind's
# fields, if <by> may set it and the value has its type.
zb_rec_field() {
    jq . >/dev/null 2>&1 <<< "$4" || { _zb_rec_fail "the value of $3 is not JSON: $4"; return 1; }
    _zb_rec_update "$1" '
      at($id) as $i
      | if notstage($by) != null then {error: notstage($by)}
        elif $i == null then {error: "no record \($id)"}
        else .records[$i] as $r
          | fielderr(kind($r.kind); $r.kind; $f; $v; $by; $r.by) as $e
          | if $e != null then {error: $e}
            else {out: $id, store: (.records[$i].fields[$f] = $v)} end
        end' --arg id "$2" --arg f "$3" --argjson v "$4" --arg by "$5"
}

# zb_rec_get <store> <id> — the record as JSON; rc 1 when there is none.
zb_rec_get() {
    [[ -s "$1" ]] || { _zb_rec_fail "no record $2"; return 1; }
    jq -ce --arg id "$2" '.records[] | select(.id == $id)' "$1" 2>/dev/null || { _zb_rec_fail "no record $2"; return 1; }
}

# zb_rec_list <store> [kind] [state] — the records, as a JSON array.
zb_rec_list() {
    [[ -s "$1" ]] || { printf '[]\n'; return 0; }
    jq -c --arg k "${2:-}" --arg s "${3:-}" \
        '[.records[] | select(($k == "" or .kind == $k) and ($s == "" or .state == $s))]' "$1"
}

# zb_rec_message <store> <from> <to> <carries> <owes> — a message from one stage
# to another: the records it carries, and those its reply owes an answer for
# (space-separated ids; owed ones must be carried). An unknown id is refused.
zb_rec_message() {
    local _store="$1" _id _known=" "
    local -a _c=() _o=()
    # Split on any white space, never globbed: an id is taken as written.
    read -r -d '' -a _c <<< "$4" || true
    read -r -d '' -a _o <<< "$5" || true
    if [[ -s "$_store" ]]; then _known+="$(jq -r '[.records[].id] | join(" ")' "$_store") "; fi
    for _id in "${_c[@]+"${_c[@]}"}"; do [[ "$_known" == *" $_id "* ]] || { _zb_rec_fail "a message carries no unknown record: $_id"; return 1; }; done
    for _id in "${_o[@]+"${_o[@]}"}"; do [[ " ${_c[*]-} " == *" $_id "* ]] || { _zb_rec_fail "a reply may owe only what the message carries: $_id"; return 1; }; done
    local _cj _oj
    _cj="$(jq -cn '$ARGS.positional' --args "${_c[@]+"${_c[@]}"}")"
    _oj="$(jq -cn '$ARGS.positional' --args "${_o[@]+"${_o[@]}"}")"
    jq -cn --arg from "$2" --arg to "$3" --argjson c "$_cj" --argjson o "$_oj" '{from: $from, to: $to, carries: $c, owes: $o}'
}

# zb_rec_unanswered <message> <reply> — the owed ids the reply ({answers:[{id}]})
# leaves unanswered, in the message's order, space-separated.
_ZB_REC_REPLY_OK='type == "object" and (.answers | type) == "array" and all(.answers[]; type == "object" and (.id | type) == "string")'
zb_rec_unanswered() {
    if ! jq -e "$_ZB_REC_REPLY_OK" >/dev/null 2>&1 <<< "$2"; then
        jq -r '.owes | join(" ")' <<< "$1"
        _zb_rec_fail "a reply it cannot read answers nothing: every owed record stays unanswered"
        return 1
    fi
    jq -rn --argjson m "$1" --argjson r "$2" \
        '([$r.answers[]?.id]) as $a | [$m.owes[] | . as $o | select(($a | index($o)) == null)] | join(" ")'
}

# zb_rec_unowed <message> <reply> — ids the reply answers that the message does
# not owe, space-separated.
zb_rec_unowed() {
    jq -e "$_ZB_REC_REPLY_OK" >/dev/null 2>&1 <<< "$2" || { _zb_rec_fail "a reply it cannot read"; return 1; }
    jq -rn --argjson m "$1" --argjson r "$2" \
        '[$r.answers[]?.id | . as $o | select(($m.owes | index($o)) == null)] | unique | join(" ")'
}

# zb_rec_issue_changed <store> <old-issue-text> <new-issue-text> <part…> — the
# issue's text changed from <old> to <new> in <part…>: every requirement taken
# from one of those parts of <old> goes to rejudge, by the engine, where its
# kind allows it; prints their ids. With no part, nothing moves.
zb_rec_issue_changed() {
    local _store="$1" _old="$2" _new="$3"; shift 3
    (( $# )) || return 0
    local _parts; _parts="$(jq -cn '$ARGS.positional' --args "$@")"
    _zb_rec_update "$_store" '
      if (at($old) == null or .records[at($old)].kind != "issue-text") then {error: "no issue text \($old)"}
      elif (at($new) == null or .records[at($new)].kind != "issue-text") then {error: "no issue text \($new)"}
      else kind("requirement") as $K
        | [ .records | to_entries[]
            | select(.value.kind == "requirement" and (.value.fields.source.issue_text // null) == $old)
            | select((.value.fields.source.part // null) as $p | ($parts | index($p)) != null)
            | select(.value.state as $s | [$K.moves[] | select(.to == "rejudge" and (.from | index($s)) != null)] | length > 0)
            | .key ] as $ix
        | {out: ([$ix[] as $x | .records[$x].id] | join(" ")),
           store: (reduce $ix[] as $x (.; .records[$x].state = "rejudge" | .records[$x].history += [hist("rejudge"; "engine")]))}
      end' --arg old "$_old" --arg new "$_new" --argjson parts "$_parts" || return 1
    printf '%s\n' "$_ZB_REC_OUT"
}

# zb_rec_check <store> — the store against the rules: JSON, known kinds and
# states, ids unique, each id its kind's prefix and below its counter, known
# fields. Prints each problem; rc 1 when there is one.
zb_rec_check() {
    local _out
    jq -e 'type == "object" and (.records | type) == "array"' "$1" >/dev/null 2>&1 \
        || { printf 'record-store: %s is not a record store\n' "$1"; return 1; }
    _out="$(jq -r --slurpfile rules "$_ZB_REC_RULES" "$_ZB_REC_JQ_DEFS"'
      . as $st
      | ([.records[].id] | group_by(.) | map(select(length > 1) | "\(.[0]): a duplicate id")[]),
        (.records[] | . as $r | kind($r.kind) as $K
          | if $K == null then "\($r.id): unknown kind \($r.kind)"
            elif ($K.states | index($r.state)) == null then "\($r.id): a \($r.kind) has no state \($r.state)"
            elif ($r.id | test("^" + $K.prefix + "-[0-9]+$") | not) then "\($r.id): not a \($r.kind) id"
            elif ($r.id | split("-")[1] | tonumber) >= ($st.next[$K.prefix] // 1) then "\($r.id): at or above its counter, so it could be minted again"
            else ([ $r.fields | keys[] | select($K.fields[.] == null) | "\($r.id): a \($r.kind) has no field \(.)" ][]) end)' "$1" 2>&1)" \
        || { printf 'record-store: %s: %s\n' "$1" "$_out"; return 1; }
    [[ -z "$_out" ]] && return 0
    printf 'record-store: %s\n' "${_out//$'\n'/$'\n'record-store: }"
    return 1
}

# zb_rec_rules_check — the rules are consistent: each kind's prefix is unique,
# its first state and every move's states are its own, every move and field
# names who may make it, and field types are JSON's.
zb_rec_rules_check() {
    local _out
    _out="$(jq -r '
      (.kinds | to_entries | map(.value.prefix) | group_by(.) | map(select(length > 1) | "prefix \(.[0]) used twice")[]),
      (.kinds | to_entries[] | .key as $k | .value as $K
        | (if ($K.states | index($K.initial)) == null then "\($k): first state \($K.initial) is not one of its states" else empty end),
          ($K.moves[] | (.from + [.to])[] | . as $s | select(($K.states | index($s)) == null) | "\($k): a move names unknown state \($s)"),
          ($K.moves[] | select((.by | length) == 0) | "\($k): a move to \(.to) names no one"),
          (if (($K.create // []) | length) == 0 then "\($k): names no one who may create it" else empty end),
          ($K.fields | to_entries[] | select((.value.by | length) == 0 or ([.value.type] | inside(["string","number","boolean","array","object"]) | not))
            | "\($k): field \(.key) needs a JSON type and who may set it"))' "$_ZB_REC_RULES" 2>&1)" \
        || { printf 'record-store: %s: %s\n' "$_ZB_REC_RULES" "$_out"; return 1; }
    [[ -z "$_out" ]] && return 0
    printf 'record-store: %s\n' "${_out//$'\n'/$'\n'record-store: }"
    return 1
}
