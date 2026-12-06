#!/usr/bin/env bash
# plugins/agent/build/lib/records.sh — what build raises, and its answers to
# other stages' records, kept in its own records file (#2677, ADR-077; decided
# with the user 2026-12-04).
#
# Each finding of its own (a design step refused, a changed file no step asks
# for, a change put back, a test still failing after "done", a secret in the
# change, a step waiting for another stage) is a record naming the kind that
# must change (#2677 step 4): the code's (change), or the kind a step waits on. Build alone closes it, on a try
# whose check that found it ran to the end and no longer found it. Build
# answering its own finding "not mine", naming who fixes it, hands it to them:
# a record naming that kind holds the finding and the answer, kept until a
# stage of the run that creates the kind has started since (never lost), so
# that stage is shown both —
# a design step's finding and an untraced file only through their hand-offs
# (steps-handoff.sh, steps-trace.sh), which wait for that stage and end the
# round, so build is never left failing on a finding it is no longer shown. Its answers to other stages' records are kept with them, in one write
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
# own findings this try (<items-json>: [{fix, text}], fix build's word for who
# must act) and its answers (_BUILD_ANSWERS) set against
# <artifact_dir>/build-records.json in one write. A finding no record holds is
# new (matched by its text); one held keeps its id and takes the kind the
# item's word names (kinds); a closed one is reopened. Each record it hands on
# this try (_build_records_hand_v) is an item too; a hand-over whose taker has
# started since is closed whatever the scope, and no other write closes one.
# `all`: the check ran to the end,
# so each open record of it not found again is closed; `add`: none is closed.
# [check]: the findings of that one check (the secret check), kept apart — its
# write closes only its own records, and carries no answers; the try's write
# closes none of them. Rc of the write; a try with nothing to change writes
# nothing, and one with no findings, no answers and no records file runs
# nothing (ADR-065).
_build_records_write() {
    local art="${1%/}" scope="$2" items="${3:-[]}" grp="${4:-}" rec="${1%/}/build-records.json" pre="${_BUILD_RCODE:0:2}"
    local -a cur=(--arg cur '')
    if [[ -e "$rec" && ( ! -f "$rec" || ! -r "$rec" || ! -s "$rec" ) ]]; then
        zb_rec_apply "$rec" build "[]" > /dev/null; return
    fi
    local answers="[]" hand="[]" over=""
    if [[ -z "$grp" ]]; then
        zb_stage_answer_ops_v answers "$art" build code _BUILD_ANSWERS || return
        _build_records_hand_v hand over "$art" || return
        [[ "$hand" == "[]" ]] || items="$(jq -nc --argjson a "$items" --argjson b "$hand" '$a + $b')" || return 3
    fi
    # #2677 step 7: its work for each design step, a change record of its own.
    local steps=""; [[ -z "$grp" ]] && _build_change_steps_v steps
    [[ "$items" == "[]" && "$answers" == "[]" && -z "$steps" && ! -s "$rec" ]] && return 0
    [[ -s "$rec" ]] && cur=(--rawfile cur "$rec")
    local ops
    ops="$(jq -nrc --arg code "$_BUILD_RCODE" --arg pre "$pre" --arg scope "$scope" --argjson items "$items" --arg grp "$grp" \
            --arg over "$over" --arg steps "$steps" --argjson answers "$answers" "${cur[@]}" "$_ZB_FIX_KINDS_JQ"'
      (if $cur == "" then {records: []} else ($cur | fromjson? // null) end) as $doc
      | (($doc | type) == "object" and ($doc.records | type) == "array") as $ok
      | (if $ok then [$doc.records[] | objects | select((.id // "") | startswith($pre)) | select(.kind != "change")] else [] end) as $have
      | (if $ok then [$doc.records[] | objects | select(.kind == "change")] else [] end) as $chg
      | (reduce ($items[] | select((.text // "") != "")) as $w ({k: {}, l: []};
            if .k[$w.text] then . else .k[$w.text] = true | .l += [$w] end)) as $want
      | ($have | map({key: .text, value: .}) | from_entries) as $by
      | [ ($want.l[] | . as $w | $by[$w.text] as $r
            | ((.check // "") | if . == "" then $grp else . end) as $ck
            | if $r == null then {op: "new", kind: "finding", code: $code, text: .text,
                                  fields: ({type: (if $ck == "handed" then "handed" else "own-check" end), kinds: ([.fix] | fixkinds)} + (if $ck != "" then {check: $ck} else {} end)
                                           + (if .handed_at then {handed_at: .handed_at} else {} end))}
              else (if $r.state == "closed" or $r.state == "overturned" then {op: "move", id: $r.id, to: "open", at: $r.state} else empty end),
                   (([$w.fix] | fixkinds) as $wk | if ($r.fields.kinds // null) != $wk then {op: "field", id: $r.id, field: "kinds", value: $wk} else empty end),
                   # Handed on again: it waits from now.
                   (if $w.handed_at and ($r.fields.handed_at // null) != $w.handed_at then {op: "field", id: $r.id, field: "handed_at", value: $w.handed_at} else empty end) end),
          (if $scope == "all" then ($have[] | select(.state != "closed" and .state != "overturned")
            | select((.fields.check // "") == $grp) | select($want.k[.text] | not)
            | {op: "move", id: .id, to: "closed", at: .state}) else empty end),
          # A hand-over a stage that takes it has started since: over, whatever ran.
          ($over | split(" ") | map(select(. != "")) as $o
            | $have[] | select(.state == "open" and (.id as $i | $o | index($i)))
            | select($want.k[.text] | not) | {op: "move", id: .id, to: "closed", at: .state}),
          # Each design step: a change record, matched by its step. The id of a new one
          # is the next its code gives (the library gives exactly that), so it
          # moves in the same write.
          (($pre + "STEP") as $cc
            | ([($doc.next // {})[$cc] // 1, (([$chg[].id | select(startswith($cc + "-")) | ltrimstr($cc + "-") | tonumber?] | max) // 0) + 1] | max) as $nx
            | [$steps | split("\u001e")[] | select(. != "") | split("\u001f") | {step: .[0], text: .[1], state: .[2], files: (.[3:] | map(select(. != "")))}] as $ws
            | [$ws[] | . as $w | select(any($chg[]; .fields.step == $w.step) | not)] as $fresh
            | ($ws[] | . as $w | ([$chg[] | select(.fields.step == $w.step)][0]) as $r
              | if $r == null then ($fresh | map(.step) | index($w.step)) as $k | "\($cc)-\($nx + $k)" as $nid
                  | {op: "new", kind: "change", code: $cc, text: $w.text, fields: {type: "step-work", step: $w.step, files: $w.files}},
                    (if $w.state != "open" then {op: "move", id: $nid, to: $w.state, at: "open"} else empty end)
                else (if $r.state != $w.state then
                        (if $r.state != "open" then {op: "move", id: $r.id, to: "open", at: $r.state} else empty end),
                        (if $w.state != "open" then {op: "move", id: $r.id, to: $w.state, at: "open"} else empty end)
                      else empty end),
                     (if ($r.fields.files // []) != $w.files then {op: "field", id: $r.id, field: "files", value: $w.files} else empty end) end))
          ] as $mine
      | if ($doc != null and ($ok | not)) then "BAD []" else ($mine + $answers | tojson) end')" || return 3
    if [[ "$ops" == "BAD "* ]]; then ops="${ops#BAD }"
    elif [[ "$ops" == "[]" ]]; then return 0; fi
    zb_rec_apply "$rec" build "$ops" > /dev/null
}

# _build_records_hand_v <items-var> <over-var> <artifact_dir> — the hand-overs.
# Each of its own records build answers not mine in this try's reply, naming
# who fixes it,
# is handed on: an item ([{fix, check: "handed", handed_at, text}]) for a record
# naming them, holding the finding and the answer, with the time it was handed
# on (EPOCHREALTIME). Once handed on it is never lost: the record is the
# hand-over, open until a stage of this run that creates that word's kind (the
# run's makers) has started after that time (its runtime/dispatched/<stage>
# mark), in this
# run or the issue's next, whatever build's try did; with no such stage it
# stays open, for people to see. <over-var> = the ids of those now over. A
# design step's finding and an untraced file are handed on by their own
# hand-offs, never here.
_build_records_hand_v() {
    local -n _brh="$1" _bro="$2"; local art="${3%/}" a id w t x r rcv m ha body="" sd="${ZBUILD_STATE_DIR:-}" lines="" mk="" k
    _brh="[]"; _bro=""
    declare -F zb_records_makers_run_v >/dev/null 2>&1 || {
        # shellcheck source=../../../../scripts/lib/records-seen.sh
        source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/records-seen.sh"
    }
    # Each open hand-over whose taker has started since it was handed on.
    [[ -s "$art/build-records.json" ]] && { IFS= read -r -d '' body < "$art/build-records.json" || true; }
    if [[ -n "$sd" && "$body" == *'"check":"handed"'* ]]; then
        zb_records_makers_run_v mk || mk=""
        while IFS=$'\x1f' read -r id k ha; do
            [[ -n "$id" && "$ha" =~ ^[0-9]+(\.[0-9]+)?$ ]] || continue
            # The stages of the run that create the kind it was handed to.
            rcv=" $mk "; rcv="${rcv#* "$k":}"; [[ "$rcv" == " $mk " ]] && rcv="" || { rcv="${rcv%% *}"; rcv="${rcv//,/ }"; }
            _build_us_v ha "$ha"
            for r in $rcv; do
                [[ -e "$sd/runtime/dispatched/$r" ]] || continue
                _build_mtime_us_v m "$sd/runtime/dispatched/$r" || continue
                (( m > ha )) && { _bro+="${_bro:+ }$id"; break; }
            done
        done < <(jq -r '.records[]? | select(.state == "open" and .fields.check == "handed")
            | "\(.id)\u001f\(.fields.kinds[0] // "")\u001f\(.fields.handed_at // "")"' "$art/build-records.json" 2>/dev/null)
    fi
    # Only an answer build gave this try (in its reply) hands it on: one carried
    # from an earlier try (zb_answers_finish) would start the wait again.
    local -a said=(); local now=" "
    zb_answers_collect_v said "${_ROUTE_LOOP_LAST_RESPONSE:-}"
    for a in ${said[@]+"${said[@]}"}; do now+="${a%%:*} "; done
    for a in ${_BUILD_ANSWERS[@]+"${_BUILD_ANSWERS[@]}"}; do
        id="${a%%:*}"
        [[ "$id" == "$_BUILD_RCODE"-* && "$now" == *" $id "* ]] || continue
        zb_stage_answer_word_v w t "$a" || continue
        [[ "$w" == not-mine && -n "$t" && "$t" != code ]] || continue
        _build_own_record_text_v x "$id" "$art"
        [[ -n "$x" && ! "$x" =~ ^(the\ check\ of\ )?step\ [0-9] && "$x" != *"${_BUILD_TRACE_OWN:-traces to no design step}"* ]] || continue
        a="${a#*:}"; a="${a# }"; a="${a//$'\n'/ }"; x="${x//$'\n'/ }"
        lines+="$t"$'\x1f'"$x — build answered: $a"$'\x1e'
    done
    [[ -n "$lines" ]] || return 0
    _brh="$(jq -nc --arg l "$lines" --argjson at "${EPOCHREALTIME/,/.}" '[$l | split("\u001e")[] | select(. != "") | split("\u001f")
        | {fix: .[0], check: "handed", handed_at: $at, text: (.[1:] | join(" "))}]')" || return 3
}

# _build_change_steps_v <var> — each design step build answers
# (_BUILD_STEP_DESC), as its change record is made (#2677 step 7): "step <n>"
# US its words US its state US its file, RS between steps. done: accepted done
# (the file it quoted) or not needed (_BUILD_STEP_LINES); not-mine: handed to
# another stage; open: its finding stands (_BUILD_STEP_FINDINGS), no answer, or
# a done not judged. Nothing when this try's step check did not run
# (_BUILD_STEP_RAN): such a try decides nothing about the steps.
_build_change_steps_v() {
    local -n _bcs="$1"; local i n lab st f l x
    _bcs=""
    [[ "${_BUILD_STEP_RAN:-0}" == 1 ]] || return 0
    for (( i = 0; i < ${#_BUILD_STEP_DESC[@]}; i++ )); do
        n=$((i + 1)); lab="step ${_BSL[$n]:-$n}"; st=open; f=""
        for l in ${_BUILD_STEP_LINES[@]+"${_BUILD_STEP_LINES[@]}"}; do
            [[ "$l" == "$lab: "* ]] || continue
            x="${l#"$lab: "}"
            if [[ "$x" == *"(not judged)" ]]; then st=open
            elif [[ "$x" == done* ]]; then
                st="done"; f="${x#done}"; f="${f#*— }"
                [[ "$f" == *" | "* ]] && f="${f%% | *}" || f=""
            elif [[ "$x" == "not needed"* ]]; then st="done"
            else st=not-mine; fi
        done
        for l in ${_BUILD_STEP_FINDINGS[@]+"${_BUILD_STEP_FINDINGS[@]}"}; do
            [[ "$l" == "$lab "* || "$l" == "$lab'"* || "$l" == "$lab:"* ]] && { st=open; f=""; }
        done
        x="${_BUILD_STEP_DESC[i]//[$'\x1e\x1f\n']/ }"
        _bcs+="$lab"$'\x1f'"$x"$'\x1f'"$st"$'\x1f'"$f"$'\x1e'
    done
}

# _build_us_v <var> <seconds[.fraction]> — the time in microseconds, an integer.
_build_us_v() {
    local -n _bus="$1"; local s="${2%%.*}" f=""
    [[ "$2" == *.* ]] && f="${2#*.}"
    f="${f}000000"; f="${f:0:6}"
    _bus=$(( 10#$s * 1000000 + 10#$f ))
}

# _build_mtime_us_v <var> <file> — when <file> was last written, in
# microseconds (GNU stat first, then BSD); rc 1 when it cannot be read.
_build_mtime_us_v() {
    local -n _bmu="$1"; local t
    t="$(stat -c %.6Y "$2" 2>/dev/null)" || t=""
    [[ "$t" =~ ^[0-9]+(\.[0-9]+)?$ ]] || t="$(stat -f %Fm "$2" 2>/dev/null)" || t=""
    [[ "$t" =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1
    _build_us_v _bmu "$t"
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
