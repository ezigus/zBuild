#!/usr/bin/env bash
# scripts/lib/record-store.sh — the shared record: one record for every
# statement a run makes, with its state, kept as JSON (#2675, ADR-077).
#
# A record is {id, kind, text, by, state, fields, history}. Its kind, states,
# moves and fields come from config/records.json and from nowhere else: this
# library is the one place they are enforced. A store is one JSON file,
# {schema, next, records}; `next` holds each code's next number, so an id is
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

_zb_rec_wait() { _ZB_REC_WAIT="${ZBUILD_RECORD_LOCK_WAIT:-30}"; [[ "$_ZB_REC_WAIT" =~ ^[0-9]+$ ]] || _ZB_REC_WAIT=30; }
_zb_rec_fail() { printf 'record-store: %s\n' "$1" >&2; return 1; }

# The rules, and the changes every write is made of. A change is applied to a
# store (.) and yields {store, out} or {error}.
_ZB_REC_JQ_BASE='
def sound: type == "object" and (.records | type) == "array" and ((.next // {}) | type) == "object"
  and all((.next // {})[]; type == "number" and . == floor and . >= 0 and . <= 1e15)
  and all(.records[]; type == "object" and (.id | type) == "string" and (.kind | type) == "string" and (.fields | type) == "object"
    and (.history | type) == "array")
  and ([.records[].id] | length == (unique | length));
def parsed($raw): [$raw | try fromjson catch empty];
def store($raw): parsed($raw) | if length == 1 and (.[0] | sound) then .[0] else null end;
'
_ZB_REC_JQ_DEFS="$_ZB_REC_JQ_BASE"'
def rules: $rules[0];
def kind($k): rules.kinds[$k];
def at($id): (.records | map(.id == $id) | index(true));
def hist($s; $b): {state: $s, by: $b, run: $run, try: $try};
def may($b; $allowed; $raiser):
  ($allowed | index($b)) != null
  or (($allowed | index("any")) != null)
  or (($allowed | index("raiser")) != null and $b == $raiser);
def notstage($b): if $b == "raiser" or $b == "any" then "\($b) is not a stage: name who writes"
  elif ($b | test("^[a-z][a-z0-9_-]*$") | not) or ($b | contains("\n")) then "\($b | tojson) is not a stage name" else null end;
def nextnum($code): .next[$code] // 1;
# An id is the two-letter prefix of a kind, a code of 3 or 4 capital letters
# or digits describing the item, a dash and a number (RQFSTG-1, #2676): the
# model names the prefix and code, the store gives the number.
def codeok($c): ($c | type) == "string" and ($c | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}$")) and ($c | contains("\n") | not);
# A field the prefix of an id fixes (LM: a limit), by the kind rules.
def pfields($K; $id): ($K.prefix_fields // {})[$id[0:2]] // {};
def kindof($c): [rules.kinds | to_entries[] | select(.value.prefixes | index($c[0:2])) | .key][0];
def fixnext: reduce ([.records[].id | split("-") | select(length == 2)] | group_by(.[0])[]
    | {p: .[0][0], n: ([.[][1] | select(length <= 15) | . as $d | tonumber? | select(tostring == $d and . == floor and . >= 0)] | max // 0)}) as $h (.next |= (. // {}); .next[$h.p] = ([.next[$h.p] // 1, $h.n + 1] | max));
# A value sits a few levels deeper in the store than on its own; jq reads no
# JSON past 256 levels, so a value is kept far below that.
def deep($v): ([$v | paths | length] | max // 0) > 64;
def fielderr($K; $kname; $f; $v; $b; $raiser):
  $K.fields[$f] as $spec
  | if $spec == null then "a \($kname) has no field \($f)"
    elif deep($v) then "\($kname) field \($f) is nested more than 64 levels"
    elif any($v | ..; type == "object" and has("id") and has("kind"))
      then "\($kname) field \($f) holds an object with an id and a kind, the shape of a record"
    elif any($v | ..; type == "number" and (isnan or isinfinite)) then "\($kname) field \($f) holds a number JSON cannot keep (NaN or infinite)"
    elif ($v | type) != $spec.type then "\($kname) field \($f) takes a \($spec.type), not a \($v | type)"
    elif may($b; $spec.by; $raiser) | not then "\($b) may not set \($f) on a \($kname)"
    else null end;
def movesfrom($K; $s): "moves from \($s): " + ([$K.moves[] | select(.from | index($s)) | "\(.to) (\(.by | join(", ")))"] | join(", "));
def new($code; $by; $text; $fields0):
  if codeok($code) | not then {error: "a code is the two-letter prefix of a kind and 3 or 4 capital letters or digits, a letter first (RQFSTG): \($code | tojson) is not one"}
  elif kindof($code) == null then {error: "no kind has the prefix \($code[0:2])"}
  else kindof($code) as $k | kind($k) as $K
  | pfields($K; $code) as $pf
  | ([ $pf | to_entries[] | . as $e | select(($fields0 | type) == "object" and ($fields0 | has($e.key)) and $fields0[$e.key] != $e.value)
       | "\(.key) follows the prefix \($code[0:2]): it is \(.value | tojson)" ][0]) as $pferr
  | (if ($fields0 | type) == "object" then $fields0 + $pf else $fields0 end) as $fields
  | if $pferr != null then {error: $pferr}
    elif $text == "" then {error: "a record needs its text"}
    elif $by == "" then {error: "a record needs who wrote it"}
    elif notstage($by) != null then {error: notstage($by)}
    elif ((($K.create // []) | index($by)) == null and (($K.create // []) | index("any")) == null)
      then {error: "\($by) may not create a \($k)"}
    elif ($fields | type) != "object" then {error: "fields must be an object"}
    else
      ([ $fields | to_entries[] | . as $fe | select(($pf | has($fe.key)) | not) | fielderr($K; $k; .key; .value; $by; $by) | select(. != null) ][0]) as $e
      | if $e != null then {error: $e}
        else nextnum($code) as $n
          | if $n >= 1e15 then {error: "\($code) ids are used up (15 digits)"} else "\($code)-\($n)" as $id
          | {out: $id, store: (.next[$code] = $n + 1
              | .records += [{id: $id, kind: $k, text: $text, by: $by, state: $K.initial,
                              fields: $fields, history: [hist($K.initial; $by)]}])}
          end
        end
    end
  end;
def move($id; $to; $by):
  at($id) as $i
  | if notstage($by) != null then {error: notstage($by)}
    elif $i == null then {error: "no record \($id)"}
    else .records[$i] as $r | kind($r.kind) as $K
      | if ($K.states | index($to)) == null then {error: "a \($r.kind) has no state \($to)"}
        else [ $K.moves[] | select(.to == $to and (.from | index($r.state)) != null) ] as $ms
          | if ($ms | length) == 0 then {error: "no move for \($id) from \($r.state) to \($to); \(movesfrom($K; $r.state))"}
            elif ([ $ms[] | select(may($by; .by; $r.by)) ] | length) == 0
              then {error: "\($by) may not move \($id) from \($r.state) to \($to); \(movesfrom($K; $r.state))"}
            else {out: $id, store: (.records[$i].state = $to | .records[$i].history += [hist($to; $by)])}
            end
        end
    end;
def field($id; $f; $v; $by):
  at($id) as $i
  | if notstage($by) != null then {error: notstage($by)}
    elif $i == null then {error: "no record \($id)"}
    elif (pfields(kind(.records[$i].kind); $id) | has($f)) then {error: "\($f) follows the prefix of \($id): it is never set"}
    else .records[$i] as $r
      | fielderr(kind($r.kind); $r.kind; $f; $v; $by; $r.by) as $e
      | if $e != null then {error: $e} else {out: $id, store: (.records[$i].fields[$f] = $v)} end
    end;
def badname($o): [("op", "code", "by", "text", "id", "to", "field") as $k
  | select(($o | has($k)) and ($o[$k] | type) != "string") | $k][0];
def change($o):
  if ($o | type) != "object" then {error: "not a change"}
  elif badname($o) != null then {error: "its \(badname($o)) must be text"}
  elif $o.op == "new" then new($o.code // ""; $o.by // ""; $o.text // ""; $o.fields // {})
  elif $o.op == "move" then move($o.id // ""; $o.to // ""; $o.by // "")
  elif $o.op == "field" then field($o.id // ""; $o.field // ""; $o.value; $o.by // "")
  else {error: "no change \($o.op)"} end;
def changes($ops):
  if ($ops | type) != "array" then {error: "the changes are not a JSON list"}
  else reduce range(0; $ops | length) as $n ({store: ., outs: []};
      if .error then . else
        (.store | change($ops[$n])) as $r
        | if $r.error then {error: "change \($n + 1): \($r.error)"} else {store: $r.store, outs: (.outs + [$r.out])} end
      end)
    | if .error then . else {store, out: (.outs | join(" "))} end
  end;
'

# _zb_rec_update <store> <program> [jq args…] — run <program> (a change: it
# yields {store, out} or {error}) over the store under <store>.lock. One jq does
# the reading, the checking and the change; a copy of the new store is kept in
# <store>.bak, and the new store written beside it and moved: flock, jq and mv are
# the only programs a write runs. A refused change writes nothing. Long values
# reach jq on file descriptors 3 and 4, never as arguments. _ZB_REC_OUT holds
# `out`.
_ZB_REC_OUT=""
_zb_rec_update() {
    local _store="$1" _dir="."
    [[ "$_store" == */* ]] && _dir="${_store%/*}"
    # flock is required software (#2688): without it two writers could mint one id.
    zbuild_has_flock || { _zb_rec_fail "flock is required to write $_store (two writers could mint one id); install it"; return 1; }
    [[ -d "$_dir" ]] || mkdir -p "$_dir" 2>/dev/null || { _zb_rec_fail "could not make $_dir"; return 1; }
    { : >> "$_store.lock"; } 2>/dev/null || { _zb_rec_fail "could not write $_store.lock"; return 1; }
    _zb_rec_wait
    {
        flock -w "$_ZB_REC_WAIT" 9 || { _zb_rec_fail "could not lock $_store within $_ZB_REC_WAIT s: another writer holds $_store.lock"; return 1; }
        _zb_rec_update_locked "$@"
    } 9>> "$_store.lock"
}

# _zb_rec_plain <store> <path> — <path> beside the store may be written: absent,
# or a plain file that is neither a link nor another name for the store.
_zb_rec_plain() {
    if [[ -L "$2" || ( -e "$2" && ! -f "$2" ) || "$2" -ef "$1" ]]; then
        _zb_rec_fail "$2 is a link, a folder or another name for $1: move it aside; nothing written"
        return 1
    fi
}

# _zb_rec_rebak <store> — the copy mirrors the store: rebuild it from the store
# (sound and untouched) after a failed write cut it short.
_zb_rec_rebak() {
    local _cur=""
    IFS= read -r -d '' _cur < "$1" || true
    { printf '%s' "$_cur" > "$1.bak"; } 2>/dev/null \
        || _zb_rec_fail "$1.bak could not be rewritten from $1: if it was cut short, it holds no good copy until the next write"
}

_zb_rec_broken() {
    local _hint="no earlier store is kept"
    [[ -s "$1.bak" ]] && _hint="a copy of the last store written is kept in $1.bak; zb_rec_restore $1 puts it back"
    _zb_rec_fail "$1 is not a record store ($2); $_hint"
}

_zb_rec_update_locked() {
    local _store="$1" _prog="$2" _res _head _try="${ZBUILD_STAGE_TRY:-0}"
    local _in=/dev/null _absent=true
    shift 2
    [[ "$_try" =~ ^[0-9]+$ ]] || _try=0
    # A store gone while its copy is there was lost, not new: never start it again.
    if [[ ! -e "$_store" && -e "$_store.bak" ]]; then
        [[ -s "$_store.bak" ]] || { _zb_rec_fail "$_store is gone and $_store.bak, its only copy, is empty: move $_store.bak aside to start a new store"; return 1; }
        _zb_rec_broken "$_store" "it is gone"; return 1
    fi
    if [[ -e "$_store" ]]; then
        # A file that is there but empty was cut short: never start it again.
        [[ -s "$_store" ]] || { _zb_rec_broken "$_store" "it is empty"; return 1; }
        _in="$_store"; _absent=false
    fi
    # The store is read whole (--rawfile; -R would split a character across its
    # buffers) and parsed here once: a file that is null, empty or holds two
    # values is broken; a jq error after that is the change's.
    _res="$(jq -n -rc --rawfile zbraw "$_in" --slurpfile rules "$_ZB_REC_RULES" --arg run "${ZBUILD_RUN_ID:-}" --argjson try "$_try" \
        --argjson absent "$_absent" "$_ZB_REC_JQ_DEFS
        (if \$absent then {schema: 1, next: {}, records: []} else store(\$zbraw) end)
        | if . == null then {broken: true} else (fixnext | $_prog) end
        | if .broken then \"BROKEN\" elif .error then \"ERR \" + (.error | tostring | gsub(\"\\n\"; \" \"))
          else (\"OK \" + (.out // \"\" | tostring | gsub(\"\\n\"; \" \"))), (.store | tojson) end" "$@" 2>&1)" \
        || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 1; }
    _head="${_res%%$'\n'*}"
    case "$_head" in
        BROKEN) _zb_rec_broken "$_store" "it is not a sound record store; zb_rec_check $_store names why"; return 1 ;;
        "ERR "*) _zb_rec_fail "${_head#ERR }"; return 1 ;;
        "OK "*) _ZB_REC_OUT="${_head#OK }" ;;
        *) _zb_rec_fail "jq: $_res"; return 1 ;;
    esac
    local _tmp="$_store.tmp" _new="${_res#*$'\n'}"
    _zb_rec_plain "$_store" "$_tmp" && _zb_rec_plain "$_store" "$_store.bak" || return 1
    # The copy is kept first (a restore then loses no write and mints no id
    # again; a write whose copy cannot be kept writes nothing), except for a
    # new store: its copy comes after, so a reader never finds a copy without it.
    if [[ "$_absent" == false ]]; then
        # A copy that cannot be opened is left as it is: say why, promise nothing.
        if [[ -e "$_store.bak" && ! -w "$_store.bak" ]]; then
            _zb_rec_fail "$_store.bak is not writable: nothing written; make it writable"
            return 1
        fi
        if ! { printf '%s\n' "$_new" > "$_store.bak"; } 2>/dev/null; then
            _zb_rec_fail "could not keep $_store.bak (a full disk?): nothing written"
            _zb_rec_rebak "$_store"
            return 1
        fi
    fi
    if ! { printf '%s\n' "$_new" > "$_tmp"; } 2>/dev/null || ! mv -f "$_tmp" "$_store" 2>/dev/null; then
        # The store is as it was: so is its copy.
        [[ "$_absent" == false ]] && _zb_rec_rebak "$_store"
        _zb_rec_fail "could not write $_store"
        return 1
    fi
    if [[ "$_absent" == true ]]; then
        { printf '%s\n' "$_new" > "$_store.bak"; } 2>/dev/null || _zb_rec_fail "wrote $_store but could not keep its copy in $_store.bak"
    fi
    return 0
}

# zb_rec_new_v <var> <store> <code> <by> <text> [fields-json] — a new record,
# its kind the code's prefix (RQFSTG: a requirement), in that kind's first
# state; <var> gets its id, the code and the next number (RQFSTG-1).
zb_rec_new_v() {
    local -n _zrn_out="$1"
    _zrn_out=""
    _zb_rec_update "$2" '(parsed($fraw[:-1])) as $f
      | if ($f | length) != 1 then {error: "the fields are not JSON"} else new($code; $by; $text[:-1]; $f[0]) end' \
        --arg code "$3" --arg by "$4" --rawfile text /dev/fd/3 --rawfile fraw /dev/fd/4 3<<< "$5" 4<<< "${6:-{\}}" || return 1
    _zrn_out="$_ZB_REC_OUT"
}

# zb_rec_move <store> <id> <state> <by> — change a record's state, if its kind
# has the move and the move names <by>; the change joins its history.
zb_rec_move() {
    _zb_rec_update "$1" 'move($id; $to; $by)' --arg id "$2" --arg to "$3" --arg by "$4"
}

# zb_rec_field <store> <id> <field> <json-value> <by> — set one of the kind's
# fields, if <by> may set it and the value has its type.
zb_rec_field() {
    _zb_rec_update "$1" '(parsed($vraw[:-1])) as $v
      | if ($v | length) != 1 then {error: "the value of \($f) is not JSON"} else field($id; $f; $v[0]; $by) end' \
        --arg id "$2" --arg f "$3" --arg by "$5" --rawfile vraw /dev/fd/3 3<<< "$4"
}

# zb_rec_apply <store> <changes-json> — several changes in one write, all or
# none: a list of {op: "new", code, by, text, fields} | {op: "move", id, to,
# by} | {op: "field", id, field, value, by}. Prints each change's id, one a line.
zb_rec_apply() {
    _zb_rec_update "$1" '(parsed($ops[:-1])) as $o
      | if ($o | length) != 1 then {error: "the changes are not a JSON list"} else changes($o[0]) end' \
        --rawfile ops /dev/fd/3 3<<< "$2" || return 1
    [[ -z "$_ZB_REC_OUT" ]] || printf '%s\n' ${_ZB_REC_OUT}
}

# zb_rec_restore <store> — when the store is broken, put back the one kept
# before the last write, keeping the broken one as <store>.bad. Each counter is
# moved past every id the broken file still shows, so no id is minted again. A
# sound store, or a kept one that is broken too, is refused.
zb_rec_restore() {
    local _store="$1" _res _tmp="$1.tmp" _broken=/dev/null
    zbuild_has_flock || { _zb_rec_fail "flock is required to write $_store; install it"; return 1; }
    _zb_rec_wait
    {
        flock -w "$_ZB_REC_WAIT" 9 || { _zb_rec_fail "could not lock $_store within $_ZB_REC_WAIT s"; return 1; }
        [[ -e "$_store" && ! -r "$_store" ]] && { _zb_rec_fail "cannot read $_store: nothing put back"; return 1; }
        _zb_rec_plain "$_store" "$_tmp" || return 1
        [[ -e "$_store" ]] && _broken="$_store"
        [[ -e "$_store.bak" ]] || { _zb_rec_fail "no $_store.bak is kept: nothing put back"; return 1; }
        [[ -r "$_store.bak" ]] || { _zb_rec_fail "cannot read $_store.bak: nothing put back"; return 1; }
        _res="$(jq -n -rc --rawfile broken "$_broken" --rawfile bak "$_store.bak" "$_ZB_REC_JQ_BASE
          if store(\$broken) != null then \"SOUND\"
          else store(\$bak) as \$b
            | if \$b == null then \"BAD\"
              else \$b | reduce (\$broken | scan(\"\\\"id\\\":\\\"([A-Z]{3}[A-Z0-9]{2,3})-([0-9]{1,15})\\\",\\\"kind\\\":\\\"\")) as \$m (.;
                .next[\$m[0]] = ([.next[\$m[0]] // 1, (\$m[1] | tonumber) + 1] | max)) | tojson
              end
          end" 2>&1)" || { _zb_rec_fail "jq: ${_res//$'\n'/ }: nothing put back"; return 1; }
        case "$_res" in
            SOUND) _zb_rec_fail "$_store is sound: nothing to put back"; return 1 ;;
            BAD) _zb_rec_fail "$_store.bak is not a record store either: nothing put back (move $_store.bak aside to start a new store)"; return 1 ;;
        esac
        { printf '%s\n' "$_res" > "$_tmp"; } 2>/dev/null || { _zb_rec_fail "could not write $_tmp"; return 1; }
        # The broken one is copied aside byte for byte, never moved (a reader
        # never finds the store gone), and an earlier copy is kept.
        if [[ -e "$_store" ]]; then
            local _bad="$_store.bad" _k=2
            while [[ -e "$_bad" || -L "$_bad" ]]; do _bad="$_store.bad.$_k"; _k=$((_k + 1)); done
            cp "$_store" "$_bad" 2>/dev/null || { _zb_rec_fail "could not keep $_bad"; return 1; }
        fi
        mv -f "$_tmp" "$_store" || { _zb_rec_fail "could not write $_store"; return 1; }
    } 9>> "$_store.lock"
}

# _zb_rec_read <store> <program> [jq args…] — a read over a store: rc 2 when it
# is not a record store, said so, never a missing record or an empty list.
_zb_rec_read() {
    local _store="$1" _prog="$2" _res
    shift 2
    if [[ -e "$_store" && ! -r "$_store" ]]; then
        _zb_rec_fail "cannot read $_store"; return 2
    elif [[ ! -e "$_store" ]]; then
        [[ -e "$_store.bak" ]] && { _zb_rec_broken "$_store" "it is gone"; return 2; }
        _res="$(jq -nrc "$_ZB_REC_JQ_BASE {schema: 1, next: {}, records: []} | $_prog" "$@")" || return 1
    else
        # store() itself never fails on a broken file: a jq failure here is jq's.
        _res="$(jq -n -rc --rawfile zbraw "$_store" "$_ZB_REC_JQ_BASE store(\$zbraw) as \$zbst | if \$zbst == null then \"BROKEN\" else (\$zbst | $_prog) end" "$@" 2>&1)" \
            || { _zb_rec_fail "jq: ${_res//$'\n'/ }"; return 1; }
        [[ -n "$_res" ]] || _res=BROKEN
    fi
    case "$_res" in
        BROKEN) _zb_rec_broken "$_store" "it is not a sound record store; zb_rec_check $_store names why"; return 2 ;;
        "ERR "*) _zb_rec_fail "${_res#ERR }"; return 1 ;;
    esac
    printf '%s\n' "$_res"
}

# zb_rec_get <store> <id> — the record as JSON; rc 1 when there is none, rc 2
# when the store is broken.
zb_rec_get() {
    _zb_rec_read "$1" '([.records[] | select(.id == $id)][0]) // "ERR no record \($id)"' --arg id "$2"
}

# zb_rec_list <store> [kind] [state] — the records, as a JSON array.
zb_rec_list() {
    _zb_rec_read "$1" '[.records[] | select(($k == "" or .kind == $k) and ($s == "" or .state == $s))]' \
        --arg k "${2:-}" --arg s "${3:-}"
}

# zb_rec_message <store> <from> <to> <carries> <owes> — a message from one stage
# to another: the records it carries, and those its reply owes an answer for
# (ids split on white space, never globbed; owed ones must be carried). An
# unknown id is refused.
zb_rec_message() {
    local -a _c=() _o=()
    read -r -d '' -a _c <<< "$4" || true
    read -r -d '' -a _o <<< "$5" || true
    _zb_rec_read "$1" '$ARGS.positional[:$nc] as $c | $ARGS.positional[$nc:] as $o | [.records[].id] as $known
      | ([$c[] | select(. as $i | $known | index($i) | not)][0]) as $u
      | ([$o[] | select(. as $i | $c | index($i) | not)][0]) as $x
      | if $u != null then "ERR a message carries no unknown record: \($u)"
        elif $x != null then "ERR a reply may owe only what the message carries: \($x)"
        else {from: $from, to: $to, carries: $c, owes: $o} end' \
        --arg from "$2" --arg to "$3" --argjson nc "${#_c[@]}" --args "${_c[@]+"${_c[@]}"}" "${_o[@]+"${_o[@]}"}"
}

# zb_rec_unanswered <message> <reply> — the owed ids the reply ({answers:[{id}]})
# leaves unanswered, in the message's order, space-separated. A reply it cannot
# read answers nothing: every owed id is printed, and rc is 1.
_ZB_REC_REPLY='def reply($r): parsed($r) | if length == 1 and (.[0] | type == "object" and (.answers | type) == "array"
    and all(.answers[]; type == "object" and (.id | type) == "string")) then .[0] else null end;'
zb_rec_unanswered() {
    local _res
    _res="$(jq -rn --argjson m "$1" --arg r "$2" "$_ZB_REC_JQ_BASE $_ZB_REC_REPLY"'
      reply($r) as $p
      | if $p == null then "BAD " + ($m.owes | join(" "))
        else "OK " + ([$p.answers[].id] as $a | [$m.owes[] | . as $o | select(($a | index($o)) == null)] | join(" ")) end')" || return 1
    printf '%s\n' "${_res#* }"
    [[ "$_res" == "OK "* ]] && return 0
    _zb_rec_fail "a reply it cannot read answers nothing: every owed record stays unanswered"
}

# zb_rec_unowed <message> <reply> — ids the reply answers that the message does
# not owe, space-separated; rc 1 on a reply it cannot read.
zb_rec_unowed() {
    local _res
    _res="$(jq -rn --argjson m "$1" --arg r "$2" "$_ZB_REC_JQ_BASE $_ZB_REC_REPLY"'
      reply($r) as $p
      | if $p == null then "BAD"
        else "OK " + ([$p.answers[].id | . as $o | select(($m.owes | index($o)) == null)] | unique | join(" ")) end')" || return 1
    [[ "$_res" == "OK "* ]] || { _zb_rec_fail "a reply it cannot read"; return 1; }
    printf '%s\n' "${_res#OK }"
}

# zb_rec_issue_changed <store> <old-issue-text> <new-issue-text> <part…> — the
# issue's text changed from <old> to <new> in <part…>: every requirement taken
# from one of those parts of <old> goes to rejudge, by the engine, where its
# kind allows it; prints their ids. With no part, nothing moves.
zb_rec_issue_changed() {
    local _store="$1" _old="$2" _new="$3"; shift 3
    (( $# )) || return 0
    _zb_rec_update "$_store" '
      $ARGS.positional as $parts
      | if (at($old) == null or .records[at($old)].kind != "issue-text") then {error: "no issue text \($old)"}
      elif (at($new) == null or .records[at($new)].kind != "issue-text") then {error: "no issue text \($new)"}
      else kind("requirement") as $K
        | [ .records | to_entries[]
            | select(.value.kind == "requirement" and (.value.fields.source.issue_text // null) == $old)
            | select((.value.fields.source.part // null) as $p | ($parts | index($p)) != null)
            | select(.value as $r | [$K.moves[] | select(.to == "rejudge" and (.from | index($r.state)) != null
                and may("engine"; .by; $r.by))] | length > 0)
            | .key ] as $ix
        | {out: ([$ix[] as $x | .records[$x].id] | join(" ")),
           store: (reduce $ix[] as $x (.; .records[$x].state = "rejudge" | .records[$x].history += [hist("rejudge"; "engine")]))}
      end' --arg old "$_old" --arg new "$_new" --args "$@" || return 1
    printf '%s\n' "$_ZB_REC_OUT"
}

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
          ($K.moves[] | (.from + [.to])[] | . as $s | select(($K.states | index($s)) == null) | "\($k): a move names unknown state \($s)"),
          ($K.moves[] | select((.by | length) == 0) | "\($k): a move to \(.to) names no one"),
          (if (($K.create // []) | length) == 0 then "\($k): names no one who may create it" else empty end),
          ($K.fields | to_entries[] | select((.value.by | length) == 0 or ([.value.type] | inside(["string","number","boolean","array","object"]) | not))
            | "\($k): field \(.key) needs a JSON type and who may set it")) end' 2>&1)" \
        || { printf 'record-store: %s: %s\n' "$_ZB_REC_RULES" "$_out"; return 1; }
    [[ -z "$_out" ]] && return 0
    printf 'record-store: %s\n' "${_out//$'\n'/$'\n'record-store: }"
    return 1
}
