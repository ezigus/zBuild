#!/usr/bin/env bash
# plugins/agent/build/lib/records.sh — what build raises, and its answers to
# other stages' records, kept in its own records file (#2677, ADR-077; decided
# with the user 2026-12-04).
#
# Each finding of its own (a design step refused, a changed file no step asks
# for, a change put back, a test still failing after "done", a secret in the
# change, a step waiting for another stage) is a record naming who fixes it:
# the code, or the stage a step waits for. Build alone closes it, on a try
# whose check that found it ran to the end and no longer found it. Build
# answering its own finding "not mine", naming who fixes it, hands it to them:
# a record naming them holds the finding and the answer, so that stage is shown
# both — a design step's finding and an untraced file only through their
# hand-offs (steps-handoff.sh, steps-trace.sh), which wait for that stage and
# end the round, so build is never left failing on a finding it is no longer
# shown. Its answers to other stages' records are kept with them, in one write
# (zb_stage_answer_ops_v).
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_BUILD_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"
# The code build's own records take: never the one its routed outputs number
# from (_BUILD_FCODE).
_BUILD_RCODE="${_BUILD_FCODE:-BUFND}"; _BUILD_RCODE="${_BUILD_RCODE:0:2}REC"

# _build_records_write <artifact_dir> <all|add> <items-json> [check] — build's
# own findings this try (<items-json>: [{fix, text}]) and its answers
# (_BUILD_ANSWERS) set against <artifact_dir>/build-records.json in one write.
# A finding no record holds is new (matched by its text); one held keeps its id
# and takes the item's fix; a closed one is reopened. Each of its own records
# it answered not mine, naming who fixes it, is handed to them: a record naming
# them holds the finding and the answer (not a design step's or an untraced
# file's: those wait through their hand-offs). `all`: the check ran to the end,
# so each open record of it not found again is closed; `add`: none is closed.
# [check]: the findings of that one check (the secret check), kept apart — its
# write closes only its own records, and carries no answers; the try's write
# closes none of them. Rc of the write; a try with nothing to change writes
# nothing, and one with no findings, no answers and no records file runs
# nothing (ADR-065).
_build_records_write() {
    local art="${1%/}" scope="$2" items="${3:-[]}" grp="${4:-}" rec="${1%/}/build-records.json" a w t id handed="" pre="${_BUILD_RCODE:0:2}"
    local -a cur=(--arg cur '')
    if [[ -e "$rec" && ( ! -f "$rec" || ! -r "$rec" || ! -s "$rec" ) ]]; then
        zb_rec_apply "$rec" build "[]" > /dev/null; return
    fi
    local answers="[]"
    if [[ -z "$grp" ]]; then
        zb_stage_answer_ops_v answers "$art" build code _BUILD_ANSWERS || return
        # Its own findings it answered not mine, naming who fixes them.
        for a in ${_BUILD_ANSWERS[@]+"${_BUILD_ANSWERS[@]}"}; do
            id="${a%%:*}"
            [[ "$id" == "$_BUILD_RCODE"-* ]] || continue
            zb_stage_answer_word_v w t "$a" || continue
            a="${a#*:}"; a="${a# }"; a="${a//$'\n'/ }"
            [[ "$w" == not-mine && -n "$t" && "$t" != code ]] && handed+="$id"$'\x1f'"$t"$'\x1f'"$a"$'\x1e'
        done
    fi
    [[ "$items" == "[]" && "$answers" == "[]" && -z "$handed" && ! -s "$rec" ]] && return 0
    [[ -s "$rec" ]] && cur=(--rawfile cur "$rec")
    local ops
    ops="$(jq -nrc --arg code "$_BUILD_RCODE" --arg pre "$pre" --arg scope "$scope" --argjson items "$items" --arg grp "$grp" \
            --arg handed "$handed" --arg tro "${_BUILD_TRACE_OWN:-traces to no design step}" --argjson answers "$answers" "${cur[@]}" '
      (if $cur == "" then {records: []} else ($cur | fromjson? // null) end) as $doc
      | (($doc | type) == "object" and ($doc.records | type) == "array") as $ok
      | (if $ok then [$doc.records[] | objects | select((.id // "") | startswith($pre))] else [] end) as $have
      | ($have | map({key: .id, value: .}) | from_entries) as $byid
      # Each of its own records handed on: the finding and the answer, for who
      # the answer names.
      | [ $handed | split("\u001e")[] | select(. != "") | split("\u001f") | {id: .[0], fix: .[1], a: (.[2:] | join(" "))}
          | $byid[.id] as $r | select($r != null)
          | select(($r.text | test("^(the check of )?step [0-9]") | not) and ($r.text | contains($tro) | not))
          | {fix: .fix, text: "\($r.text) — build answered: \(.a)"} ] as $hand
      | (reduce (($items + $hand)[] | select((.text // "") != "")) as $w ({k: {}, l: []};
            if .k[$w.text] then . else .k[$w.text] = true | .l += [$w] end)) as $want
      | ($have | map({key: .text, value: .}) | from_entries) as $by
      | [ ($want.l[] | . as $w | $by[$w.text] as $r
            | if $r == null then {op: "new", kind: "finding", code: $code, text: .text,
                                  fields: ({fix: [.fix]} + (if $grp != "" then {check: $grp} else {} end))}
              else (if $r.state == "closed" or $r.state == "overturned" then {op: "move", id: $r.id, to: "open", at: $r.state} else empty end),
                   (if ($r.fields.fix // null) != [$w.fix] then {op: "field", id: $r.id, field: "fix", value: [$w.fix]} else empty end) end),
          (if $scope == "all" then ($have[] | select(.state != "closed" and .state != "overturned")
            | select((.fields.check // "") == $grp) | select($want.k[.text] | not)
            | {op: "move", id: .id, to: "closed", at: .state}) else empty end) ] as $mine
      | if ($doc != null and ($ok | not)) then "BAD []" else ($mine + $answers | tojson) end')" || return 3
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" build "$ops" > /dev/null
}

# _build_own_record_text_v <var> <id> <artifact_dir> — the text of build's own
# record <id>, read only when an answer names one its prompt did not show.
_build_own_record_text_v() {
    local -n _bort="$1"
    _bort=""
    [[ -s "${3%/}/build-records.json" ]] || return 0
    _bort="$(jq -r --arg i "$2" '[.records[]? | select(.id == $i) | .text][0] // ""' "${3%/}/build-records.json" 2>/dev/null)" || _bort=""
    return 0
}

# _build_records_set <artifact_dir> <all|add> <items-json> [check] — _build_records_write;
# one that fails sets _BUILD_REC_FAIL to what the status line says
# (zb_rec_status_line, in the library's words), rc 1.
_build_records_set() {
    local art="${1%/}" rc=0 msg="" err
    _BUILD_REC_FAIL=""
    [[ -n "$art" ]] || return 0
    err="${art%/*}/runtime/build-records.err"
    # The run's runtime folder (the engine makes it); none, no message kept —
    # no mkdir on every try (ADR-065).
    [[ -d "${err%/*}" ]] || err=/dev/null
    _build_records_write "$art" "$2" "$3" "${4:-}" 2> "$err" || rc=$?
    (( rc == 0 )) && return 0
    [[ -r "$err" ]] && { IFS= read -r -d '' msg < "$err" || true; }
    declare -F zb_rec_status_line >/dev/null 2>&1 || {
        # shellcheck source=../../../../scripts/lib/record-render.sh
        source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
    }
    _BUILD_REC_FAIL="$(zb_rec_status_line "$rc" "$art/build-records.json" build "$msg")"
    return 1
}
