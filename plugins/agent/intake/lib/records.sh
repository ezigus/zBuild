#!/usr/bin/env bash
# plugins/agent/intake/lib/records.sh — intake's requirement list as its own
# records (#2678 R1, ADR-077 §2 §4, ADR-070 §1): each requirement and limit a
# record of kind requirement under the id intake gave it (a limit's limit
# field true), each removed one moved to removed with its why. The list is
# still built as before (_intake_requirements_json_v); this writes it, and
# reads it back for the next run.
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_INTAKE_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-file.sh"

# _ireq_records_write <file> <list_json> — the list ({requirements, removed})
# set against intake's records file in one write: an id the file does not
# hold is made, under that id; a removed one still open is moved to removed,
# its why kept; one never held is made and removed; one held in other words
# is moved (open to rejudge, rejudge to open), its new words with the move —
# a record's words are its latest. Rc of the write (2: a file that cannot be used).
_ireq_records_write() {
    local file="$1" list="$2" ops
    local -a cur=(--argjson cur '[]')
    if [[ -e "$file" ]]; then
        # A file that cannot be read as one is the library's to name: given to
        # the write as it is, which refuses it.
        [[ -f "$file" && -s "$file" ]] || { zb_rec_apply "$file" intake "[]" > /dev/null; return; }
        cur=(--slurpfile cur "$file")
    fi
    # One jq reads the file and the list: the news first (the file takes a
    # given number only above its counter), then the moves.
    ops="$(jq -c "${cur[@]}" --arg px "${_IREQ_PX:-RQ}" '
        def code: sub("-[0-9]+$"; ""); def num: (capture("-(?<n>[0-9]+)$").n | tonumber);
        def words: (([.history[]? | .text // empty] | last) // .text);
        # A removed id once (the first, with its why), its words never empty.
        (.removed = ([.removed[]? | .text = (if (.text // "") == "" then (.reason // .id) else .text end)] | unique_by(.id))) |
        ([$cur[0].records[]? | {key: .id, value: .state}] | from_entries) as $held
        | ([$cur[0].records[]? | {key: .id, value: words}] | from_entries) as $words
        | ([.requirements[]? | select($held[.id] == null)
              | {op: "new", kind: "requirement", code: (.id | code), num: (.id | num), text: .text}
                + (if .limit == true then {fields: {limit: true}} else {} end)]
           # A removed id of another prefix (of an old LM limit, renamed when
           # the last list was read) is no id of this file: it never comes back.
           + [.removed[]? | select($held[.id] == null and (.id | startswith($px)))
              | {op: "new", kind: "requirement", code: (.id | code), num: (.id | num), text: .text}]
           # In the order of the list; within one code, numbers rising.
           | to_entries | group_by(.value.code)
           | map((map(.key)) as $k | (map(.value) | sort_by(.num)) as $v | [range(0; $k | length) as $i | {k: $k[$i], v: $v[$i]}])
           | add // [] | sort_by(.k) | map(.v)) as $new
        | ([.removed[]? | select(.id | startswith($px)) | select(($held[.id] // "open") != "removed")
              | {op: "move", id, to: "removed", note: {why: (.reason // "")}}]) as $mv
        # New words for a held one: intake moves it (ADR-077 §7), the words with the move.
        | ([.requirements[]? | select(($held[.id] // "") | IN("open", "rejudge")) | select($words[.id] != .text)
              | {op: "move", id, to: (if $held[.id] == "open" then "rejudge" else "open" end), note: {text}}]) as $rw
        | $new + $mv + $rw' <<< "$list" 2>/dev/null)" \
        || { local _r=0; [[ -e "$file" ]] && { zb_rec_apply "$file" intake "[]" > /dev/null || _r=$?; }; (( _r )) && return "$_r"; return 3; }
    # Nothing to change (a kept list): the file is still this run's list.
    [[ "$ops" == "[]" && -f "$file" ]] && { touch "$file"; return 0; }
    zb_rec_apply "$file" intake "$ops" > /dev/null
}

# _ireq_records_list_v <var> <file> — the list read back from intake's records
# file, as _ireq_prev_load reads it: {requirements: [{id, text, limit?}] (the
# open ones, in the order made), removed: [{id, text, reason}]}. Empty when
# there is no file.
_ireq_records_list_v() {
    local -n _irl="$1"; _irl=""
    [[ -f "$2" && -s "$2" ]] || return 0
    _irl="$(jq -c '{requirements: [.records[] | select(.kind == "requirement" and .state != "removed")
                        | {id, text: (([.history[]? | .text // empty] | last) // .text)} + (if .fields.limit == true then {limit: true} else {} end)],
                    removed: [.records[] | select(.kind == "requirement" and .state == "removed")
                        | {id, text: (([.history[]? | .text // empty] | last) // .text), reason: ([.history[] | select(.state == "removed")] | last | .why // "")}]}' "$2" 2>/dev/null)"
}
