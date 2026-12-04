#!/usr/bin/env bash
# plugins/agent/test-author/lib/records.sh — what test-author raises, and its
# answers to other stages' records, kept in its own records file (#2677,
# ADR-077; decided with the user 2026-12-04).
#
# Each finding of its own is a record naming who fixes it (fix: test, or
# design for what only design can change); test-author alone closes it, on a
# try whose checks ran to the end and no longer found it. "done" and "not mine"
# alike are answers on the record they answer, "not mine" naming who fixes it
# when it says, so that stage is shown the finding (Previous work). Until build
# and the lenses move, the model answers every finding with ANSWER lines: one
# to a finding no records file holds stays in its result, as before.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TA_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_TA_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-file.sh"
# shellcheck source=../../../../scripts/lib/record-view.sh
declare -F zb_rec_message >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-view.sh"
# shellcheck source=../../../../scripts/lib/stage-answers.sh
declare -F zb_answer_not_mine_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-answers.sh"

# _ta_is_record <artifact_dir> <id> — rc 0 when another stage's records file
# there holds <id> (read by the shell; the library writes them compact).
_ta_is_record() {
    local f c
    for f in "${1%/}"/*-records.json; do
        [[ -f "$f" && "${f##*/}" != test-author-records.json ]] || continue
        c=""; IFS= read -r -d '' c < "$f" || true
        [[ "$c" == *"\"id\":\"$2\""* ]] && return 0
    done
    return 1
}

# _ta_records_write <artifact_dir> <all|add|none> — the try's own findings
# (_TA_REC_LINES, each `<who fixes> US <text>`) and its answers (_TA_ANSWERS,
# each `<id>: <answer>`) set against <artifact_dir>/test-author-records.json in
# one write. A finding no record holds (by its text) is new; one held keeps
# its id, a closed one is reopened. `all`: its checks ran to the end, so each
# open record it did not find again is closed; `add`: they did not, none is
# closed; `none`: its own records are left as they are. An answer is written
# only for a record another stage's records file holds. Rc of the write; a try
# with nothing to change writes nothing.
_ta_records_write() {
    local art="${1%/}" scope="${2:-none}" rec="${1%/}/test-author-records.json" f ids="" a id why t w ans="" l lines=""
    local -a files=() cur=(--arg cur '')
    local code="${_TA_FCODE:-TAFND}"
    # A records file it cannot read as one is the library's to name: given to
    # the write as it is, which refuses it.
    if [[ -e "$rec" && ( ! -f "$rec" || ! -r "$rec" || ! -s "$rec" ) ]]; then
        zb_rec_apply "$rec" test-author "[]" > /dev/null; return
    fi
    [[ -s "$rec" ]] && cur=(--rawfile cur "$rec")
    # The records other stages keep, read by the shell: an answer is written
    # only for an id one of them holds (one written compact by the library).
    for f in "$art"/*-records.json; do
        [[ -f "$f" && "$f" != "$rec" ]] || continue
        files+=("$f")
    done
    for a in ${_TA_ANSWERS[@]+"${_TA_ANSWERS[@]}"}; do
        id="${a%%:*}"
        [[ -n "$id" && "$id" != "${code:0:2}"* && "$id" =~ ^[A-Z][A-Z0-9]+-[0-9]+$ ]] || continue
        _ta_is_record "$art" "$id" || continue
        why=""; t=""
        if zb_answer_not_mine_v why "$a"; then zb_not_mine_target_v t "$why"; w=not-mine; else w=answered; fi
        l="${a#*:}"; l="${l# }"
        ans+="$id"$'\x1f'"$w"$'\x1f'"$t"$'\x1f'"${l//$'\n'/ }"$'\n'
        [[ " $ids " == *" $id "* ]] || ids+="${ids:+ }$id"
    done
    local msg='{}'
    if [[ -n "$ids" ]]; then
        msg="$(zb_rec_message engine test-author "$ids" "" "${files[@]}")" || return
    fi
    for l in ${_TA_REC_LINES[@]+"${_TA_REC_LINES[@]}"}; do lines+="$l"$'\n'; done
    local ops
    ops="$(jq -nrc --arg code "$code" --arg scope "$scope" --arg lines "$lines" --arg ans "$ans" --argjson m "$msg" "${cur[@]}" '
      (if $cur == "" then {records: []} else ($cur | fromjson? // null) end) as $doc
      | (($doc | type) == "object" and ($doc.records | type) == "array") as $ok
      | (if $ok then [$doc.records[] | objects] else [] end) as $have
      | (reduce ($lines | split("\n")[] | select(. != "") | split("\u001f") | select(length >= 2)
                 | {fix: .[0], text: (.[1:] | join(" "))}) as $w
          ({k: {}, l: []}; if .k[$w.text] then . else .k[$w.text] = true | .l += [$w] end)) as $want
      | ($have | map({key: .text, value: .}) | from_entries) as $by
      | (if $scope == "none" then [] else
          [ ($want.l[] | . as $w | $by[.text] as $r
              | if $r == null then {op: "new", kind: "finding", code: $code, text: .text, fields: {fix: [.fix]}}
                else (if $r.state == "closed" or $r.state == "overturned" then {op: "move", id: $r.id, to: "open", at: $r.state} else empty end),
                     (if ($r.fields.fix // null) != [$w.fix] then {op: "field", id: $r.id, field: "fix", value: [$w.fix]} else empty end) end),
            (if $scope == "all" then ($have[] | select(.state != "closed" and .state != "overturned") | select($want.k[.text] | not)
              | {op: "move", id: .id, to: "closed", at: .state}) else empty end) ] end) as $own
      | [ $ans | split("\n")[] | select(. != "") | split("\u001f")
          | {op: "answer", id: .[0], kind: $m.kinds[.[0]], state: .[1], seen: $m.seen[.[0]], of: $m.of[.[0]], after: $m.after[.[0]],
             text: (.[3:] | join(" ")), note: (if .[2] != "" then {fix: .[2]} else {} end)} ] as $answers
      | if ($doc != null and ($ok | not)) then "BAD []" else ($own + $answers | tojson) end')" || return 3
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" test-author "$ops" > /dev/null
}

# _ta_records_set <artifact_dir> <all|add|none> [who-fixes] [findings] — the
# findings (one a line) all named for <who-fixes>, then _ta_records_write. A
# write that fails sets _TA_REC_FAIL to what the status line says
# (zb_rec_status_line, with the library's words), rc 1.
_ta_records_set() {
    local _l _rc=0 _msg="" _err
    _TA_REC_LINES=(); _TA_REC_FAIL=""
    while IFS= read -r _l; do [[ -n "$_l" ]] && _TA_REC_LINES+=("${3:-test}"$'\x1f'"$_l"); done <<< "${4:-}"
    # What the library says goes to the run's runtime folder, not the outputs.
    _err="${1%/}"; _err="${_err%/*}/runtime/test-author-records.err"
    [[ -d "${_err%/*}" ]] || mkdir -p "${_err%/*}" 2>/dev/null || _err=/dev/null
    _ta_records_write "$1" "$2" 2> "$_err" || _rc=$?
    (( _rc == 0 )) && return 0
    [[ -r "$_err" ]] && { IFS= read -r -d '' _msg < "$_err" || true; }
    declare -F zb_rec_status_line >/dev/null 2>&1 || {
        # shellcheck source=../../../../scripts/lib/record-render.sh
        source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
    }
    _TA_REC_FAIL="$(zb_rec_status_line "$_rc" "${1%/}/test-author-records.json" test-author "$_msg")"
    return 1
}
