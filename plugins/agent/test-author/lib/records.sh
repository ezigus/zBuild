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
# The file each before-run finding is about, by its text (before-run.sh).
declare -gA _TA_REC_FILE=()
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
# (_TA_REC_LINES, each `<who fixes> US <text>`; a before-run one names its file
# in _TA_REC_FILE[<text>]) and its answers (_TA_ANSWERS, each `<id>: <answer>`)
# set against <artifact_dir>/test-author-records.json in one write. Its records
# take their own code (<prefix>REC), never the one its routed outputs number
# from. A finding no record holds is new (matched by its text, a before-run
# one without the log tail it ends with); one held keeps
# its id, a closed one is reopened. `all`: its checks ran to the end, so each
# open record it did not find again is closed — a before-run one only when its
# file was run this try (_TA_BEFORE_RAN) or is no longer a test file of the
# contract (_TA_BEFORE_LISTED); `add`: none is closed; `none`: its
# own records are left as they are. An answer is written only when it is one
# (done, wrong, not mine: zb_answer_kind_v), to a record its prompt showed
# (_ZB_ANS_FINDING) that another stage's records file holds; a "not mine"
# naming test-author itself names no one. Rc of the write; a try with nothing
# to change writes nothing.
_ta_records_write() {
    local art="${1%/}" scope="${2:-none}" rec="${1%/}/test-author-records.json" ids="" a id why t w k ans="" l lines="" ran=""
    local -a files=() cur=(--arg cur '')
    local code="${_TA_FCODE:-TAFND}"; code="${code:0:2}REC"
    if [[ -e "$rec" && ( ! -f "$rec" || ! -r "$rec" || ! -s "$rec" ) ]]; then
        zb_rec_apply "$rec" test-author "[]" > /dev/null; return
    fi
    [[ -s "$rec" ]] && cur=(--rawfile cur "$rec")
    for a in "$art"/*-records.json; do [[ -f "$a" && "$a" != "$rec" ]] && files+=("$a"); done
    for a in ${_TA_ANSWERS[@]+"${_TA_ANSWERS[@]}"}; do
        id="${a%%:*}"
        [[ -n "$id" && "$id" != "${code:0:2}"* && "$id" =~ ^[A-Z][A-Z0-9]+-[0-9]+$ ]] || continue
        [[ -n "${_ZB_ANS_FINDING[$id]+x}" ]] || continue
        zb_answer_kind_v k "$a"
        case "$k" in done|wrong) w=answered ;; "not mine") w=not-mine ;; *) continue ;; esac
        _ta_is_record "$art" "$id" || continue
        t=""
        if [[ "$w" == not-mine ]] && zb_answer_not_mine_v why "$a"; then
            zb_not_mine_target_v t "$why"; [[ "$t" == test ]] && t=""
        fi
        l="${a#*:}"; l="${l# }"
        ans+="$id"$'\x1f'"$w"$'\x1f'"$t"$'\x1f'"${l//$'\n'/ }"$'\n'
        [[ " $ids " == *" $id "* ]] || ids+="${ids:+ }$id"
    done
    local msg='{}'
    if [[ -n "$ids" ]]; then
        msg="$(zb_rec_message engine test-author "$ids" "" "${files[@]}")" || return
    fi
    for l in ${_TA_REC_LINES[@]+"${_TA_REC_LINES[@]}"}; do
        k="${l#*$'\x1f'}"; lines+="$l"$'\x1f'"${_TA_REC_FILE[$k]:-}"$'\x1e'
    done
    for a in ${_TA_BEFORE_RAN[@]+"${_TA_BEFORE_RAN[@]}"}; do ran+="$a"$'\x1f'; done
    local listed=""; for a in ${_TA_BEFORE_LISTED[@]+"${_TA_BEFORE_LISTED[@]}"}; do listed+="$a"$'\x1f'; done
    local ops
    ops="$(jq -nrc --arg code "$code" --arg scope "$scope" --arg lines "$lines" --arg ans "$ans" --arg ran "$ran" --arg listed "$listed" --argjson m "$msg" "${cur[@]}" '
      (if $cur == "" then {records: []} else ($cur | fromjson? // null) end) as $doc
      | (($doc | type) == "object" and ($doc.records | type) == "array") as $ok
      | (if $ok then [$doc.records[] | objects] else [] end) as $have
      | ($ran | split("\u001f") | map(select(. != ""))) as $ranl
      | ($listed | split("\u001f") | map(select(. != ""))) as $listl
      # A before-run finding is its text without the log tail it may end with
      # (which changes each run): what it found, in its file, for its SPEC.
      | def key: if ((.fields.check // .check // "") == "before-run") then .text | sub("(?<k>before this change): .*$"; "\(.k)") else .text end;
      (reduce ($lines | split("\u001e")[] | select(. != "") | split("\u001f") | select(length >= 3)
                 | {fix: .[0], text: (.[1:-1] | join(" ")), file: .[-1]}
                 | . + (if .file != "" then {check: "before-run", about: [.file]} else {} end)) as $w
          ({k: {}, l: []}; ($w | key) as $kk | if .k[$kk] then . else .k[$kk] = true | .l += [$w] end)) as $want
      | ($have | map({key: key, value: .}) | from_entries) as $by
      | (if $scope == "none" then [] else
          [ ($want.l[] | . as $w | $by[$w | key] as $r
              | if $r == null then {op: "new", kind: "finding", code: $code, text: .text,
                                    fields: ({fix: [.fix]} + (if .check then {check: .check, about: .about} else {} end))}
                else (if $r.state == "closed" or $r.state == "overturned" then {op: "move", id: $r.id, to: "open", at: $r.state} else empty end),
                     (if ($r.fields.fix // null) != [$w.fix] then {op: "field", id: $r.id, field: "fix", value: [$w.fix]} else empty end) end),
            (if $scope == "all" then ($have[] | select(.state != "closed" and .state != "overturned") | select($want.k[key] | not)
              # A before-run one: only when its file ran, or is no longer a
              # test file of the contract (nothing will run it again).
              | select(((.fields.check // "") != "before-run")
                  or ((.fields.about // [""])[0] as $f | ($ranl | index($f)) != null or ($listl | index($f)) == null))
              | {op: "move", id: .id, to: "closed", at: .state}) else empty end) ] end) as $own
      | [ $ans | split("\n")[] | select(. != "") | split("\u001f")
          | {op: "answer", id: .[0], kind: $m.kinds[.[0]], state: .[1], seen: $m.seen[.[0]], of: $m.of[.[0]], after: $m.after[.[0]],
             text: (.[3:] | join(" ")), note: (if .[2] != "" then {fix: .[2]} else {} end)} ] as $answers
      | if ($doc != null and ($ok | not)) then "BAD []" else ($own + $answers | tojson) end')" || return 3
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" test-author "$ops" > /dev/null
}

# _ta_records_open_files_v <var> <artifact_dir> — the files its open before-run
# records are about, one a line: each is run again though the try left it as
# it was (an open finding is not closed by silence). Read by one jq.
_ta_records_open_files_v() {
    local -n _tof="$1"; _tof=""
    [[ -s "${2%/}/test-author-records.json" ]] || return 0
    _tof="$(jq -r '[.records[]? | select(.state == "open" and .fields.check == "before-run") | .fields.about[0] // empty] | unique | .[]' \
        "${2%/}/test-author-records.json" 2>/dev/null)"$'\n'
}

# _ta_records_set <artifact_dir> <all|add|none> [who-fixes] [findings] — the
# findings (one a line) all named for <who-fixes>, then _ta_records_write. A
# write that fails sets _TA_REC_FAIL to what the status line says
# (zb_rec_status_line, with the library's words), rc 1.
_ta_records_set() {
    local _l _rc=0 _msg="" _err
    _TA_REC_LINES=(); _TA_REC_FAIL=""
    while IFS= read -r _l; do
        [[ -n "$_l" ]] || continue
        # A finding written on several lines (joined by RS) is kept on them.
        _l="${_l//$'\x1e'/$'\n'}"; _l="${_l%$'\n'}"
        _TA_REC_LINES+=("${3:-test}"$'\x1f'"$_l")
    done <<< "${4:-}"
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
