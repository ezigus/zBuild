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

# _ireq_records_write <file> <list_json> [texts_json] — the list ({requirements, removed})
# set against intake's records file in one write: an id the file does not
# hold is made, under that id; a removed one still open is moved to removed,
# its why kept; one never held is made and removed; one held in other words
# is moved (open to rejudge, rejudge to open), its new words with the move —
# a record's words are its latest. With <texts_json> (_ireq_texts_v, #2678):
# each version of the body an issue-text record — one unchanged kept, a changed
# one made anew and the old one moved to superseded — and each
# requirement's source the records and parts its "from" names; one whose
# parts' words changed is moved as for new words. Rc of the write (2: a file
# that cannot be used).
_ireq_records_write() {
    local file="$1" list="$2" texts="${3:-null}" ops
    local -a cur=(--argjson cur '[]')
    if [[ -e "$file" ]]; then
        # A file that cannot be read as one is the library's to name: given to
        # the write as it is, which refuses it.
        [[ -f "$file" && -s "$file" ]] || { zb_rec_apply "$file" intake "[]" > /dev/null; return; }
        cur=(--slurpfile cur "$file")
    fi
    # One jq reads the file and the list: the news first (the file takes a
    # given number only when it is exactly the next), then the moves.
    # The texts reach jq on descriptor 3, never as one argument: an issue can be
    # past the system's limit for one (#2592).
    ops="$(jq -c "${cur[@]}" --slurpfile textsf /dev/fd/3 --arg px "${_IREQ_PX:-RQ}" '
        def code: sub("-[0-9]+$"; ""); def num: (capture("-(?<n>[0-9]+)$").n | tonumber);
        def words: (([.history[]? | .text // empty] | last) // .text);
        # A removed id once (the first, with its why), its words never empty.
        ($textsf[0] // null) as $texts |
        (.removed = ([.removed[]? | .text = (if (.text // "") == "" then (.reason // .id) else .text end)] | unique_by(.id))) |
        ([$cur[0].records[]? | {key: .id, value: .state}] | from_entries) as $held
        | ([$cur[0].records[]? | {key: .id, value: words}] | from_entries) as $words
        # The texts (#2678): each kept or made anew, its id known before the
        # write (the file gives exactly the next number).
        | ([$cur[0].records[]? | select(.kind == "issue-text")]) as $itx
        | ([$itx[] | select(.state == "current") | {key: (.fields.ref // ""), value: .}] | from_entries) as $curtx
        | ($cur[0].next // {}) as $next
        | (reduce (($texts // {texts: []}).texts[]) as $t ({n: {}, l: []};
            ($curtx[$t.ref] // null) as $c
            | (if $t.form == "body" then $px + "TEXT" else $px + "NOTE" end) as $cd
            | if $c != null and $c.fields.parts == $t.parts then .l += [$t + {id: $c.id, kept: true}]
              else (([$next[$cd] // 1, ([$itx[] | select(.id | code == $cd) | .id | num] | max // 0) + 1] | max) + (.n[$cd] // 0)) as $nx
                | .n[$cd] = ((.n[$cd] // 0) + 1) | .l += [$t + {id: "\($cd)-\($nx)", code: $cd, num: $nx, old: ($c.id // null)}] end) | .l) as $tx
        | ([$tx[] | select(.kept | not) | {op: "new", kind: "issue-text", code, num,
              text: "the issue body: \(.parts[0])",
              fields: ({form, parts} + (if .ref != "" then {ref} else {} end))}]
           + [$tx[] | select(.old != null) | {op: "move", id: .old, to: "superseded"}]
           + (if $texts == null then [] else
               [$itx[] | select(.state == "current") | select(.id as $i | $tx | any(.id == $i or .old == $i) | not)
                | {op: "move", id, to: "superseded"}] end)) as $txops
        # Part P<n>, counted across the texts in order: its record and part.
        | ([$tx[] | . as $t | range(0; $t.parts | length) | {text: $t.id, part: (. + 1), words: $t.parts[.]}]) as $pn
        | ([$itx[] | {key: .id, value: (.fields.parts // [])}] | from_entries) as $oldparts
        | def src: [(.from // [])[] | ltrimstr("P") | tonumber? | $pn[. - 1] // empty];
          def srcf: [src[] | "\(.text):\(.part)"];
          def heldwords($r): [($r.fields.source // [])[] | strings | capture("^(?<t>.+):(?<p>[0-9]+)$") | $oldparts[.t][(.p | tonumber) - 1]];
        ([$cur[0].records[]? | {key: .id, value: .}] | from_entries) as $byid
        | ([.requirements[]? | select($held[.id] == null)
              | {op: "new", kind: "requirement", code: (.id | code), num: (.id | num), text: .text}
                + {fields: ((if .limit == true then {limit: true} else {} end) + (if $texts != null and (src | length) > 0 then {source: srcf} else {} end))}
                | if .fields == {} then del(.fields) else . end]
           + [.removed[]? | select($held[.id] == null)
              | {op: "new", kind: "requirement", code: (.id | code), num: (.id | num), text: .text}]
           # In the order of the list; within one code, numbers rising.
           | to_entries | group_by(.value.code)
           | map((map(.key)) as $k | (map(.value) | sort_by(.num)) as $v | [range(0; $k | length) as $i | {k: $k[$i], v: $v[$i]}])
           | add // [] | sort_by(.k) | map(.v)) as $new
        | ([.removed[]? | select(($held[.id] // "open") != "removed")
              | {op: "move", id, to: "removed", note: {why: (.reason // "")}}]) as $mv
        # New words for a held one: intake moves it (ADR-077 §7), the words with the move.
        # Or the words of its source changed (#2678): judged again, as for new words.
        | ([.requirements[]? | select(($held[.id] // "") | IN("open", "rejudge"))
              | select($words[.id] != .text or ($texts != null and ((.from // []) | length) > 0 and heldwords($byid[.id]) != [src[].words]))
              | {op: "move", id, to: (if $held[.id] == "open" then "rejudge" else "open" end)}
                + (if $words[.id] != .text then {note: {text}} else {} end)]) as $rw
        # Its new source only with that move: one whose part only moved place
        # keeps its source (the same words) and the statuses given to it.
        | ($rw | map(.id)) as $moved
        | ([.requirements[]? | select(.id as $i | $moved | index($i)) | select($texts != null and ((.from // []) | length) > 0)
              | select(($byid[.id].fields.source // null) != srcf) | {op: "field", id, field: "source", value: srcf}]) as $sf
        # Its questions (#2678): a finding each, of type question, about the
        # text that holds its words; one already open with the same words
        # is not raised again.
        | ([$cur[0].records[]? | select(.kind == "finding" and (.fields.type // "") == "question" and (.state == "open" or .state == "confirmed")) | .fields.quote]) as $asked
        | ([(.questions // [])[] | select(.quote as $q | $asked | index($q) | not)] | unique_by(.quote)
            | map(. as $qn | {op: "new", kind: "finding", code: ($px + "ASKQ"), text: $qn.text,
                  fields: {type: "question", quote: $qn.quote, kinds: ["issue-text"],
                           about: [([$tx[] | select(.parts | join("\n") | contains($qn.quote)) | .id] | first) // ($tx[0].id // empty)]}})) as $qs
        | $txops + $new + $mv + $rw + $sf + $qs' <<< "$list" 3<<< "$texts" 2>/dev/null)" \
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

# _ireq_records_apply <file> <ops> — one write of intake's changes; a write
# that fails ends intake broken, in the library's words (zb_rec_status_line):
# _INTAKE_REQ_OUTCOME and _INTAKE_REQ_WHY set, rc 1. The library's message is
# taken from its stderr, its ids on stdout dropped.
_ireq_records_apply() {
    local rc=0 msg
    msg="$(zb_rec_apply "$1" intake "$2" 2>&1 > /dev/null)" || rc=$?
    (( rc == 0 )) && return 0
    declare -F zb_rec_status_line >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
    _INTAKE_REQ_OUTCOME=broken
    _INTAKE_REQ_WHY="$(zb_rec_status_line "$rc" "$1" intake "$msg")"
    [[ -n "$_INTAKE_REQ_WHY" ]] || _INTAKE_REQ_WHY="intake could not write $1 (rc $rc)"
    return 1
}
