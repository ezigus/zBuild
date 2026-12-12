#!/usr/bin/env bash
# plugins/agent/test-author/lib/records.sh — what test-author raises, and its
# answers to other stages' records, kept in its own records file (#2677,
# ADR-077; decided with the user 2026-12-04).
#
# Each finding of its own is a record naming the kind that must change (#2677
# step 4: test, or design-part for what only design can change); test-author
# alone closes it, on a try whose checks ran to the end and no longer found it.
# "done" and "not mine" alike are answers on the record they answer, "not mine"
# re-pointing it to the kind it names when it says, so that kind's creators are
# shown the finding (Previous work).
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
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"
# #2678: its calls' records, through the one take.
# shellcheck source=reply.sh
source "${BASH_SOURCE[0]%/*}/reply.sh"

# _ta_is_record <artifact_dir> <id> — rc 0 when another stage's records file
# there holds <id> (zb_stage_is_record).
_ta_is_record() { zb_stage_is_record "$1" test-author "$2"; }

# _ta_records_write <artifact_dir> <all|add|none> — the try's own findings
# (_TA_REC_LINES, each `<who fixes> US <text>`; a before-run one names its file
# in _TA_REC_FILE[<text>])
# set against <artifact_dir>/test-author-records.json in one write. Its records
# take their own code (<prefix>REC), never the one its routed outputs number
# from. A finding no record holds is new (matched by its text, a before-run
# one without the log tail it ends with); one held keeps
# its id, a closed one is reopened, one overturned is never raised again. `all`: its checks ran to the end, so each
# open record it did not find again is closed — a before-run one only when its
# file was run this try (_TA_BEFORE_RAN) or is no longer a test file of the
# contract (_TA_BEFORE_LISTED); `add`: none is closed; `none`: its
# own records are left as they are. An answer is written only when it is one
# (fixed, wrong, not-mine), to a record its prompt showed
# that another stage's records file holds; a "not mine"
# naming test-author itself names no one. Rc of the write; a try with nothing
# to change writes nothing.
_ta_records_write() {
    local art="${1%/}" scope="${2:-none}" rec="${1%/}/test-author-records.json" a k l lines="" ran=""
    local -a cur=(--arg cur '')
    local code="${_TA_FCODE:-TAFND}"; code="${code:0:2}REC"
    if [[ -e "$rec" && ( ! -f "$rec" || ! -r "$rec" || ! -s "$rec" ) ]]; then
        zb_rec_apply "$rec" test-author "[]" > /dev/null; return
    fi
    [[ -s "$rec" ]] && cur=(--rawfile cur "$rec")
    # #2678: its answers are written by its take (reply.sh), not here.
    local answers="[]"
    for l in ${_TA_REC_LINES[@]+"${_TA_REC_LINES[@]}"}; do
        k="${l#*$'\x1f'}"; lines+="$l"$'\x1f'"${_TA_REC_FILE[$k]:-}"$'\x1e'
    done
    for a in ${_TA_BEFORE_RAN[@]+"${_TA_BEFORE_RAN[@]}"}; do ran+="$a"$'\x1f'; done
    local listed=""; for a in ${_TA_BEFORE_LISTED[@]+"${_TA_BEFORE_LISTED[@]}"}; do listed+="$a"$'\x1f'; done
    # #2677 step 7: a test record for each test file of the contract.
    local tests=""; [[ "$scope" != none ]] && _ta_test_items_v tests "$art"
    local ops
    ops="$(jq -nrc --arg code "$code" --arg scope "$scope" --arg lines "$lines" --arg ran "$ran" --arg listed "$listed" --arg tests "$tests" --argjson answers "$answers" --arg specs "${_TA_SPEC_IDS:- }" "${cur[@]}" "$_ZB_FIX_KINDS_JQ"'
      (if $cur == "" then {records: []} else ($cur | fromjson? // null) end) as $doc
      | (($doc | type) == "object" and ($doc.records | type) == "array") as $ok
      # The findings of its check are closed by that validator, never by this writer (ADR-077).
      | (if $ok then [$doc.records[] | objects | select(.kind != "test" and ((.fields.check // "") | startswith("validator:") | not))] else [] end) as $have
      | (if $ok then [$doc.records[] | objects | select(.kind == "test")] else [] end) as $tst
      # Each test file of the contract: a test record, matched by its file.
      | [$tests | split("\u001e")[] | select(. != "") | split("\u001f") | {file: .[0], reqs: ((.[1] // "") | split(" ") | map(select(. != ""))), digest: (.[2] // "")}] as $tw
      | ($code[0:2] + "TEST") as $tc
      | ([$tw[] | . as $w | ([$tst[] | select(.state == "written" and .fields.file == $w.file)][0]) as $r
          | if $r == null then {op: "new", kind: "test", code: $tc, text: "the test file \($w.file)", fields: ({type: "test-file", file: $w.file, requirements: $w.reqs} + (if $w.digest != "" then {digest: $w.digest} else {} end))}
            else (if ($r.fields.requirements // []) != $w.reqs then {op: "field", id: $r.id, field: "requirements", value: $w.reqs} else empty end),
                 # Its file changed: its digest moves it, so its status is stated again.
                 (if $w.digest != "" and ($r.fields.digest // "") != $w.digest then {op: "field", id: $r.id, field: "digest", value: $w.digest} else empty end) end]
         + (if $scope == "all" then [$tst[] | select(.state == "written") | . as $r | select(any($tw[]; .file == $r.fields.file) | not)
            | {op: "move", id: .id, to: "removed", at: "written"}] else [] end)) as $tops
      | ($ran | split("\u001f") | map(select(. != ""))) as $ranl
      | ($listed | split("\u001f") | map(select(. != ""))) as $listl
      # A before-run finding is its text without the log tail it may end with
      # (which changes each run): what it found, in its file, for its SPEC.
      | def key: if ((.fields.check // .check // "") == "before-run") then .text | sub("(?<k>before this change): .*$"; "\(.k)") else .text end;
      (reduce ($lines | split("\u001e")[] | select(. != "") | split("\u001f") | select(length >= 3)
                 | {fix: .[0], text: (.[1:-1] | join(" ")), file: .[-1]}
                 | . + (if .file != "" then {check: "before-run", files: [.file]} else {} end)) as $w
          ({k: {}, l: []}; ($w | key) as $kk | if .k[$kk] then . else .k[$kk] = true | .l += [$w] end)) as $want
      | ([$have[] | select(.state != "overturned")] | map({key: key, value: .}) | from_entries) as $by
      | (if $scope == "none" then [] else
          [ ($want.l[] | . as $w | $by[$w | key] as $r
              # What it is about (audit D5/F22, A2: one record): the test record
              # of its file, else the SPEC its text names first, else the first.
              | ($specs | split(" ") | map(select(. != ""))) as $sl
              | (([$tst[] | select(.state == "written" and .fields.file == ($w.file // "") and $w.file != "") | .id][0])
                 // ([$w.text | scan("[A-Z][A-Z0-9]*-[0-9]+") | select(. as $i | $sl | index($i))][0]) // $sl[0]) as $ab
              | (([.fix] | fixkinds)[0] // "test") as $fx
              | if $r == null then {op: "new", kind: "finding", code: $code, text: .text,
                                    fields: ({type: "own-check", fix: $fx} + (if $ab then {about: $ab} else {} end) + (if .check then {check: .check, files: .files} else {} end))}
                # A closed one reopens; one overturned is never raised again under its id (F19).
                else (if $r.state == "closed" then {op: "move", id: $r.id, to: "open", at: "closed"} else empty end),
                     (if ($r.fields.fix // null) != $fx then {op: "field", id: $r.id, field: "fix", value: $fx} else empty end),
                     (if $ab and ($r.fields.about // null) != $ab then {op: "field", id: $r.id, field: "about", value: $ab} else empty end) end),
            (if $scope == "all" then ($have[] | select(.state != "closed" and .state != "overturned") | select($want.k[key] | not)
              # A before-run one: only when its file ran, or is no longer a
              # test file of the contract (nothing will run it again).
              | select(((.fields.check // "") != "before-run")
                  or ((.fields.files // [""])[0] as $f | ($ranl | index($f)) != null or ($listl | index($f)) == null))
              | {op: "move", id: .id, to: "closed", at: .state}) else empty end) ] end) as $own
      | if ($doc != null and ($ok | not)) then "BAD []" else ($own + $tops + $answers | tojson) end')" || return 3
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" test-author "$ops" > /dev/null
}

# _ta_test_items_v <var> <artifact_dir> — each test file of the acceptance
# contract (acceptance_spec_files_v: the files that carry a SPEC's tag) with
# the SPECs it proves, "<file>" US "<SPEC> <SPEC>", RS between files; empty with
# no contract (#2677 step 7).
_ta_test_items_v() {
    local -n _tti="$1"; local d id f
    local -A m=() byf=()
    _tti=""
    declare -F earlier_acceptance_contract >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/earlier-output.sh" 2>/dev/null || return 0
    declare -F acceptance_spec_files_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/acceptance-block.sh" 2>/dev/null || return 0
    # Found once a try and kept for the result's own (_ta_write_result).
    if [[ "${_TA_CONTRACT_DIR:-}" != "$2" ]]; then
        _TA_CONTRACT="$(earlier_acceptance_contract "$2" 2>/dev/null || true)"; _TA_CONTRACT_DIR="$2"
    fi
    d="$_TA_CONTRACT"
    [[ -s "$d" ]] || return 0
    _ta_spec_files_v m "$d" "${ZBUILD_REPO_ROOT:-$PWD}"
    for id in "${!m[@]}"; do for f in ${m[$id]}; do byf[$f]+="${byf[$f]:+ }$id"; done; done
    # Every test file this branch changes is a test record, a SPEC's tag in it
    # or not: its check judges each of its lines (#2575 A6).
    if declare -F _ta_unasked_lines_v >/dev/null 2>&1; then
        local -a _tti_ul=(); local _e
        _ta_unasked_lines_v _tti_ul "$d" "${ZBUILD_REPO_ROOT:-$PWD}" 2>/dev/null || _tti_ul=()
        for _e in ${_tti_ul[@]+"${_tti_ul[@]}"}; do f="${_e%% line *}"; [[ -n "${byf[$f]+x}" ]] || byf[$f]=""; done
    fi
    # Files, and each file's SPECs, in name order: the same order each try.
    local fs="${!byf[*]}"; _acceptance_sort_words_v fs "$fs"
    # Each file's digest (#2579 R3, #2477): its content, the version of each SPEC
    # it proves, and the content of the files the design wires — what its
    # judgement depends on, opened or not. One git call, one jq.
    local -a _tf=() _dg=() _wf=(); local _i=0 _w="" _wd="" _sv=""
    read -ra _tf <<< "$fs"
    zb_design_load "$d" 2>/dev/null || true
    # Every wired file, each a path inside the repository (as acceptance_list_wiring reads them).
    for _w in ${_ZBD_WIRING[@]+"${_ZBD_WIRING[@]}"}; do
        [[ "$_w" == none || "$_w" == /* || "/$_w/" == *"/../"* ]] && continue
        [[ -f "${ZBUILD_REPO_ROOT:-$PWD}/$_w" ]] && _wf+=("$_w")
    done
    (( ${#_tf[@]} )) && mapfile -t _dg < <(git -C "${ZBUILD_REPO_ROOT:-$PWD}" hash-object -- "${_tf[@]}" ${_wf[@]+"${_wf[@]}"} 2>/dev/null || true)
    _wd="${_dg[*]:${#_tf[@]}}"
    local -A _svv=()
    while IFS=$'\x1f' read -r _w _sv; do [[ -n "$_w" ]] && _svv[$_w]="$_sv"; done < <(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ$ZB_DESIGN_PART_JQ"'.records[]? | select(dp) | "\(.id)\u001f\(rec_lastmove)"' "$d" 2>/dev/null)
    for f in "${_tf[@]}"; do
        _acceptance_sort_words_v id "${byf[$f]}"
        _sv=""; for _w in $id; do _sv+=" $_w@${_svv[$_w]:-}"; done
        _tti+="$f"$'\x1f'"$id"$'\x1f'"${_dg[_i]:-}${_sv}${_wd:+ wires:$_wd}"$'\x1e'; _i=$((_i + 1))
    done
    return 0
}

# _ta_records_open_files_v <var> <artifact_dir> — the files its open before-run
# records are about, one a line: each is run again though the try left it as
# it was (an open finding is not closed by silence). Read by one jq.
_ta_records_open_files_v() {
    local -n _tof="$1"; _tof=""
    [[ -s "${2%/}/test-author-records.json" ]] || return 0
    _tof="$(jq -r '[.records[]? | select(.state == "open" and .fields.check == "before-run") | .fields.files[0] // empty] | unique | .[]' \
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
