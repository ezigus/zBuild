#!/usr/bin/env bash
# scripts/lib/record-check.sh — the records checks (ADR-077 §2, §5):
# zb_rec_check checks a stage's file against the rules, zb_rec_rules_check the
# rules themselves. Loaded by record-file.sh, whose shapes and helpers it uses.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

# The problems of one records file, read: $st | rec_problems — one line each,
# none when it meets the record standard (ADR-077 §2, §5). Needs the rules'
# kind() (_ZB_REC_JQ_RULES). One definition for zb_rec_check and the engine's
# check of every output after a stage (core/plugin-registry/output-format.sh).
# The problems of a stage's verdict, the first part of its one output file
# (#2754, ADR-054 §5): $o | vrd_problems — one line each, none when it is
# sound. The engine's result reader judges the words themselves.
_ZB_VRD_JQ_CHECK='def vrd_problems: . as $o
  | if type != "object" then "it is not one JSON object" else
      (if .output != 1 then "its output version is not 1" else empty end),
      (if (.outcome | type) != "string" or .outcome == "" then "it has no verdict (outcome)" else empty end),
      (if (.reason | type) != "string" or .reason == "" then "its verdict has no reason" else empty end),
      (if has("data") and (.data | type) != "object" then "its data is not an object" else empty end),
      ((keys_unsorted) as $k | ($k | index("outcome")) as $vo
        | ([$k[] | select(IN("by", "next", "records", "answers"))] | map(. as $x | $k | index($x)) | min) as $ro
        | if $vo != null and $ro != null and $ro < $vo then "its records come before its verdict" else empty end)
    end;'
_ZB_REC_JQ_CHECK="$_ZB_REC_JQ_ITEMS"'def rec_problems: . as $st
  | $st
      | (if .output != 1 then "its output version is not 1" else empty end),
        (if (.by | type) != "string" then "it names no stage (by)" elif (.by | test("^[a-z][a-z0-9_-]*\\z") | not) then "its by is not a stage name" else empty end),
        (if (.records | type) != "array" then "its records must be a list" else empty end),
        (if (.answers | type) != "array" then "its answers must be a list" else empty end),
        (if ((.next // {}) | type) != "object" then "the counters (next) must be an object" else empty end),
        ((.next // {}) | objects | to_entries[] | select(.value | (type == "number" and . == floor and . >= 0 and . <= 1e15) | not)
          | "counter \(.key) is not a whole number of at most 10^15"),
        ((.next // {}) | objects | keys[] | select(test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}\\z") | not) | "a counter'"'"'s name is not a code"),
        ([.records | arrays | .[] | objects | .id | strings] | group_by(.) | map(select(length > 1) | "\(.[0]): a duplicate id")[]),
        (([.records | arrays | .[] | objects | .id | strings | .[0:2]] | .[0]) as $p
        | .records | arrays | .[] | . as $r
          | if ($r | type) != "object" or ($r.id | type) != "string" or ($r.kind | type) != "string" or ($r.fields | type) != "object" or ($r.history | type) != "array"
              then "\(($r | objects | .id | strings) // "a record"): its fields must be an object and its history a list, with a text id and kind"
            elif ($r.born | type) != "string" or $r.born == "" then "\($r.id): it carries no stamp (born)"
            elif ($r.text | type) != "string" or any($r.history[]; type != "object")
              then "\($r.id): its text must be text and each history entry an object"
            elif ($r.state | type) != "string" or any($r.history[]; (.state | type) != "string") then "\($r.id): its state must be text, in its history too"
            elif any($r.history[]; (.stamp | type) != "string" or .stamp == "")
              then "\($r.id): each history entry carries a text stamp"
            else kind($r.kind) as $K
          | if $K == null then "\($r.id): unknown kind \($r.kind)"
            elif ($K.states | index($r.state)) == null then "\($r.id): a \($r.kind) has no state \($r.state)"
            elif ($r.id | test("^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]{1,15}\\z") | not) then "\($r.id): not an id of the form (TELOCK-1)"
            elif $r.id[0:2] != $p then "\($r.id): this file'"'"'s records start with \($p)"
            elif ($r.id | split("-")) as [$c, $nn] | ($nn | tonumber?) as $n | $n != null and $n >= ((($st.next // {}) | objects | .[$c]) // 1)
              then "\($r.id): at or above its counter, so it could be given again"
            else ([$r.fields | keys[] | select($K.fields[.] == null) | "\($r.id): a \($r.kind) has no field \(.)"][]),
              ([$r.fields | to_entries[] | select($K.fields[.key] != null) | itemserr($K.fields[.key]; $r.kind; .key; .value) | select(. != null) | "\($r.id): \(.)"][]) end end),
        (.answers | arrays | .[] | . as $a
          | if ($a | type) != "object" or ($a.id | type) != "string" then "an answer: it must be an object with a text id"
            elif $a.by != $st.by then "an answer to \($a.id): by \($a.by), not this file'"'"'s \($st.by)"
            elif ($a.of | type) != "string" or ($a.after | type) != "string" then "an answer to \($a.id): it names no record it answered (of, after)"
            else (if ($a.kind | type) == "string" then kind($a.kind) else null end) as $K
            | if $K == null then "an answer to \($a.id): unknown kind \($a.kind)"
              elif ($a.state | type) != "string" or ($a.seen | type) != "string" then "an answer to \($a.id): its state and seen must be text"
              elif ($K.states | index($a.seen)) == null then "an answer to \($a.id): seen \($a.seen) is no state of a \($a.kind)"
              elif ($K.answers | index($a.state)) == null then "an answer to \($a.id): \($K.answers | answered($a.kind; $a.state))"
              else empty end end);'

# zb_rec_check <file> — a stage's file against the rules: its shape, known
# kinds, states and fields, one prefix, ids unique and below their counters,
# answers in their kinds' words. Prints each problem; rc 1 when there is one.
zb_rec_check() {
    local _out
    [[ -L "$1" ]] && { printf 'record-file: %s is a link: a records file is a plain file\n' "$1"; return 1; }
    [[ -e "$1" && ! -f "$1" ]] && { printf 'record-file: %s is not a plain file\n' "$1"; return 1; }
    [[ -r "$1" ]] || { printf 'record-file: cannot read %s\n' "$1"; return 1; }
    [[ -s "$1" ]] || { printf 'record-file: %s is empty\n' "$1"; return 1; }
    # One JSON object, or nothing else can be named; jq -e exits 1 for false.
    _out="$(jq -n -e --rawfile zbraw "$1" "$_ZB_REC_JQ_BASE parsed(\$zbraw) | length == 1 and (.[0] | type == \"object\")" 2>&1)"
    case $? in
        0) ;;
        1) printf 'record-file: %s is not a records file (not one JSON object)\n' "$1"; return 1 ;;
        *) printf 'record-file: jq: %s\n' "${_out//$'\n'/ }"; return 1 ;;
    esac
    _out="$(jq -n -r --rawfile zbraw "$1" "$_ZB_REC_JQ_RULES $_ZB_REC_JQ_BASE $_ZB_REC_JQ_CHECK"'
      ($zbraw | fromjson) | rec_problems' "${ZB_REC_RULES_FILES[@]}" 2>&1)" \
        || { printf 'record-file: %s: %s\n' "$1" "${_out//$'\n'/ }"; return 1; }
    [[ -z "$_out" ]] && return 0
    # What it names comes from the file: no control character of it is printed.
    local LC_ALL=C
    _out="${_out//[$'\001'-$'\011'$'\013'-$'\037'$'\177']/?}"; _out="${_out//$'\302'[$'\200'-$'\237']/?}"
    printf 'record-file: %s\n' "${_out//$'\n'/$'\n'record-file: }"
    return 1
}

# zb_rec_rules_check [file…] — each kind's rules file (each named for its kind;
# default: the files record-jq.sh lists) is consistent: one JSON
# object holding only the rules' own keys (none names a stage), its first,
# closed and every move's states its own, its answers a list of words none
# given twice, each field's type JSON's.
zb_rec_rules_check() {
    local _out _f _k _i=0
    local -a _args=() _files=("$@")
    (( $# )) || _files=("${ZB_REC_RULES_FILES[@]}")
    for _f in ${_files[@]+"${_files[@]}"}; do
        [[ -f "$_f" ]] || continue
        _k="${_f##*/}"; _args+=(--rawfile "r$_i" "$_f" --arg "k$_i" "${_k%.json}"); _i=$((_i + 1))
    done
    (( _i )) || { printf 'record-file: no record rules in %s\n' "$_ZB_REC_RULES"; return 1; }
    # One jq for every kind's file.
    _out="$(jq -n -r --argjson n "$_i" "${_args[@]}" "$_ZB_REC_JQ_BASE"'
      # One form for every word of the rules, the one a reply line carries (ADR-067 §5):
      # a state or answer, lower-case letters joined by -; a field name, as a field line
      # gives it (letters and _, a letter at each end).
      def isword: type == "string" and test("^[a-z]+(-[a-z]+)*\\z");
      def words: type == "array" and all(.[]; isword);
      # kind is not a field: a kind line in a reply names the kind of the record.
      def isfield: test("^[a-z]([a-z_]*[a-z])?\\z") and . != "kind";
      range(0; $n) as $i | $ARGS.named["k\($i)"] as $k | parsed($ARGS.named["r\($i)"]) as $p
          | if ($p | length) != 1 or ($p[0] | type) != "object" then "\($k): the rules file is not one JSON object"
            else $p[0] as $K
            | ($K | keys[] | select(IN("_doc", "description", "words", "initial", "states", "closed", "gone", "moves", "answers", "repoints", "to_author", "raiser_owes", "fields", "every_type", "reported", "no_status", "the_change", "measured") | not) | "\($k): \(.) is not a key of the rules"),
              # the_change (optional): true when its records are the change the branch commits: a stage that answers it answers at the commit (ADR-077 §5).
              (if ($K | has("the_change")) and ($K.the_change | type) != "boolean" then "\($k): the_change is true or false" else empty end),
              # reported (optional): the types of a finding that wait on no one (audit C1).
              # no_status (optional): the types of the kind no stage states a status on (ADR-077 §6).
              (if ($K | has("no_status")) and (($K.no_status | type) != "array" or any($K.no_status[]; type != "string")) then "\($k): no_status is a list of type names" else empty end),
              (if ($K | has("reported")) and (($K.reported | type) != "array" or any($K.reported[]; type != "string")) then "\($k): reported is a list of type names" else empty end),
              # repoints (optional): the answer words that re-point a finding, never answer it (2026-12-14); to_author
              # (optional): those that, once the check that raised a finding closes it, leave it to the author of the issue (ADR-068 §4).
              (("repoints", "to_author") as $ak | if ($K | has($ak)) then ($K[$ak] | if type != "array" then "\($k): \($ak) is a list of answer words"
                 else .[] as $w | select(($w | type) != "string" or (($K.answers // []) | index([$w]) == null)) | "\($k): \($ak) names \($w), not an answer" end) else empty end),
              # raiser_owes (optional): the states in which a record waits on its raiser (audit D2/D3).
              (if ($K | has("raiser_owes")) then ($K.raiser_owes | if type != "array" then "\($k): raiser_owes is a list of states"
                 else .[] as $s | select(($s | type) != "string" or (($K.states // []) | index([$s]) == null)) | "\($k): raiser_owes names \($s), not a state" end) else empty end),
              # measured (optional): fields a check measures again on every run, no input to a round (ADR-021 §4).
              (if ($K | has("measured")) and (($K.fields | type) == "object") then ($K.measured | if type != "array" then "\($k): measured is a list of fields"
                 else .[] | select((type != "string") or ($K.fields[.] == null)) | "\($k): measured names \(.), not a field" end) else empty end),
              # every_type (optional): fields any type of the kind may carry (audit F16).
              (if ($K | has("every_type")) and (($K.fields | type) == "object") then ($K.every_type | if type != "array" then "\($k): every_type is a list of fields"
                 else .[] | select((type != "string") or ($K.fields[.] == null)) | "\($k): every_type names \(.), not a field" end) else empty end),
              # Every key the code reads is there (a list may be empty): no reader needs a default.
              (("initial", "states", "closed", "gone", "moves", "answers", "fields") | select(. as $x | $K | has($x) | not) | "\($k): it has no \(.)"),
              (if ($K.states | words | not) or ($K.states | length) == 0 then "\($k): its states must be a list of words (lower-case letters, joined by -)"
               else
                (if ($K.initial | isword | not) or ($K.states | index($K.initial)) == null then "\($k): first state \($K.initial | if type == "string" then . else tojson end) is not one of its states" else empty end),
                ($K.closed | if words | not then "\($k): its closed states must be a list of words"
                 else .[] | . as $s | select(($K.states | index($s)) == null) | "\($k): closed state \($s) is not one of its states" end),
                # gone (audit F30): the closed states that mean the record is gone, never brought back.
                ($K.gone | if words | not then "\($k): its gone states must be a list of words"
                 else .[] | . as $s | select(($K.closed | index($s)) == null) | "\($k): gone state \($s) is not one of its closed states" end),
                ($K.moves | if type == "array" then .[] | objects | ((.from | arrays) // []) + [.to] | .[] | select(isword) else empty end
                  | . as $s | select(($K.states | index($s)) == null) | "\($k): a move names unknown state \($s)")
               end),
              (if ($K.moves | type) != "array" or any($K.moves[]; type != "object" or (.from | words | not) or (.to | isword | not))
               then "\($k): its moves must be a list of {from: [states], to: state}" else empty end),
              ($K.moves | if type == "array" then .[] | objects | keys[] | select(IN("from", "to") | not) | "\($k): a move holds \(.), not a key of the rules" else empty end),
              (if $K.answers | words | not then "\($k): its answers must be a list of words (lower-case letters, joined by -)"
               else $K.answers | group_by(.)[] | select(length > 1) | "\($k): answer \(.[0]) is given twice" end),
              ($K.fields | if type != "object" or any(.[]; type != "object") then "\($k): its fields must be an object of {type}"
               else (keys[] | select(isfield | not) | "\($k): field \(.) is not a word"),
                 (to_entries[] | (.value | keys[] | select(IN("type", "lines", "holds", "anew", "within") | not)) as $x | "\($k): field \(.key) holds \($x), not a key of the rules"),
                 # What a text field holds (audit A2): the id of one record, or a kind of the rules.
                 (to_entries[] | select(.value | has("holds")) as $e
                  | if $e.value.type != "string" then "\($k): field \($e.key) says what it holds, and only a text (string) field does"
                    elif ($e.value.holds | IN("id", "kind") | not) then "\($k): field \($e.key) holds \($e.value.holds | tostring): it holds an id or a kind"
                    else empty end),
                 # A list written one item a line (#2678): on a list field, and only true.
                 (to_entries[] | select(.value | has("lines")) | select(.value.lines != true or .value.type != "array")
                  | "\($k): field \(.key) is marked lines, and only a list (array) field is"),
                 # Pieces of work, each serving records the record holds in another list field (ADR-077 §2).
                 (. as $fs | to_entries[] | select(.value | has("within")) | select(.value.lines != true or ((($fs[.value.within | strings] // {}).type | IN("array", "string")) | not))
                  | "\($k): field \(.key) is marked within, and only a lines list is, naming another list or text field of the kind"),
                 # Given anew while its record waits on its raiser (#2660, ADR-077 §8): only true.
                 (to_entries[] | select(.value | has("anew")) | select(.value.anew != true) | "\($k): field \(.key) is marked anew, and only true"),
                 (to_entries[] | select(.value.type | IN("string", "number", "boolean", "array", "object") | not) | "\($k): field \(.key) needs a JSON type") end)
            end' 2>&1)" || { printf 'record-file: jq could not read the rules (%s)\n' "${_files[*]}"; return 1; }
    [[ -z "$_out" ]] && return 0
    # What it names comes from the file: no control character of it is printed.
    local LC_ALL=C
    _out="${_out//[$'\001'-$'\011'$'\013'-$'\037'$'\177']/?}"; _out="${_out//$'\302'[$'\200'-$'\237']/?}"
    printf 'record-file: %s\n' "${_out//$'\n'/$'\n'record-file: }"
    return 1
}
