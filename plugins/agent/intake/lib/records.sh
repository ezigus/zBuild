#!/usr/bin/env bash
# plugins/agent/intake/lib/records.sh — the issue's texts as intake's records,
# and what an edit of the issue does to its requirements (#2678 R1, ADR-077
# §2 §4 §7, ADR-070 §1; decided with the user 2026-12-06).
#
# Each version of the issue's body is an issue-text record, split into parts:
# one unchanged is kept; a changed one is made anew and the old one moved to
# superseded. Each requirement names the parts it came from (its source,
# `<text id>:<part>`). After an edit, one whose words are still in the issue is
# left as it is (its statuses still count); one whose words are gone is moved
# to rejudge, for the writing call to judge again. Intake's models write every other change, in
# the reply form (reply.sh): nothing here turns text into records.
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_INTAKE_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-file.sh"

# _ireq_texts_records_write <file> <texts_json> — the texts (_ireq_texts_v) set
# against intake's records in one write, with what the edit does to its
# requirements (above). A new text's id is known before the write: the file
# gives exactly the next number. Rc of the write (2: a file that cannot be
# used; 3: the texts or jq).
_ireq_texts_records_write() {
    local file="$1" texts="$2" ops
    local -a cur=(--argjson cur '[]')
    if [[ -e "$file" ]]; then
        # A file that cannot be read as one is the library's to name.
        [[ -f "$file" && -s "$file" ]] || { zb_rec_apply "$file" intake "[]" > /dev/null; return; }
        cur=(--slurpfile cur "$file")
    fi
    # The texts reach jq on descriptor 3, never as one argument: an issue can be
    # past the system's limit for one (#2592).
    ops="$(jq -nc "${cur[@]}" --slurpfile textsf /dev/fd/3 --arg px "${_IREQ_PX:-RQ}" '
        def code: sub("-[0-9]+$"; ""); def num: (capture("-(?<n>[0-9]+)$").n | tonumber);
        $textsf[0] as $texts
        | [$cur[0].records[]? | objects] as $recs
        | ([$recs[] | select(.kind == "issue-text")]) as $itx
        | ([$itx[] | select(.state == "current") | {key: (.fields.ref // ""), value: .}] | from_entries) as $curtx
        | ($cur[0].next // {}) as $next
        | (reduce $texts.texts[] as $t ({n: {}, l: []};
            ($curtx[$t.ref] // null) as $c
            | (if $t.form == "body" then $px + "TEXT" else $px + "NOTE" end) as $cd
            | if $c != null and $c.fields.parts == $t.parts then .l += [$t + {id: $c.id, kept: true}]
              else (([$next[$cd] // 1, ([$itx[] | select(.id | code == $cd) | .id | num] | max // 0) + 1] | max) + (.n[$cd] // 0)) as $nx
                | .n[$cd] = ((.n[$cd] // 0) + 1) | .l += [$t + {id: "\($cd)-\($nx)", code: $cd, num: $nx, old: ($c.id // null)}] end) | .l) as $tx
        | ([$tx[] | select(.kept | not) | {op: "new", kind: "issue-text", code, num,
              text: "the issue body: \(.parts[0])",
              fields: ({form, parts} + (if .ref != "" then {ref} else {} end))}]
           + [$tx[] | select(.old != null) | {op: "move", id: .old, to: "superseded"}]
           + [$itx[] | select(.state == "current") | select(.id as $i | $tx | any(.id == $i or .old == $i) | not)
              | {op: "move", id, to: "superseded"}]) as $txops
        # Every text a part ref may name, old or new: its parts by id.
        | (([$itx[] | {key: .id, value: (.fields.parts // [])}] + [$tx[] | {key: .id, value: .parts}]) | from_entries) as $parts
        # The parts of the texts now, in order: {ref, words}.
        | [$tx[] | . as $t | range(0; $t.parts | length) | {ref: "\($t.id):\(. + 1)", words: $t.parts[.]}] as $now
        | def words($ref): ($ref | capture("^(?<t>.+):(?<p>[0-9]+)$")) as $c | $parts[$c.t][($c.p | tonumber) - 1];
          def renow($ref): words($ref) as $w | [$now[] | select(.words == $w) | .ref][0];
        # Each open requirement after an edit: one whose words are all still
        # in the issue is left as it is — its source still names those words,
        # and a field changed would void the statuses given to it. One whose
        # words are gone is moved to rejudge (which voids them), its source
        # pointed at the parts in the same places of the text now.
        ([$tx[] | select(.kept | not)] | first // null) as $newtx
        | ([$recs[] | select(.kind == "requirement" and .state == "open" and ((.fields.source // []) | length) > 0)
          | . as $r | [($r.fields.source)[] | renow(.)] as $ns
          | if any($ns[]; . == null) then {op: "move", id: $r.id, to: "rejudge"},
              (if $newtx != null then
                 [($r.fields.source)[] | (capture(":(?<p>[0-9]+)$").p | tonumber) as $k
                  | if $k <= ($newtx.parts | length) then "\($newtx.id):\($k)" else "\($newtx.id):1" end] | unique as $pos
                 | if $pos != $r.fields.source then {op: "field", id: $r.id, field: "source", value: $pos} else empty end
               else empty end)
            else empty end]) as $reqops
        | $txops + $reqops' 3<<< "$texts" 2>/dev/null)" \
        || { local _r=0; [[ -e "$file" ]] && { zb_rec_apply "$file" intake "[]" > /dev/null || _r=$?; }; (( _r )) && return "$_r"; return 3; }
    # Nothing to change: the file is still this run's.
    [[ "$ops" == "[]" && -f "$file" ]] && { touch "$file"; return 0; }
    zb_rec_apply "$file" intake "$ops" > /dev/null
}

# _ireq_records_apply <file> <ops> — one write of intake's changes; a write
# that fails ends intake broken, in the library's words (zb_rec_status_line):
# _INTAKE_REQ_OUTCOME and _INTAKE_REQ_WHY set, rc 1. The library's message is
# taken from its stderr, its ids on stdout dropped.
_ireq_records_apply() {
    local rc=0 msg
    msg="$(zb_rec_apply "$1" intake "$2" 2>&1 > /dev/null)" || rc=$?
    (( rc == 0 )) && return 0
    _ireq_broken "$rc" "$1" "$msg"
    return 1
}

# _ireq_broken <rc> <file> <library message> — intake ends broken, in the
# library's words.
_ireq_broken() {
    declare -F zb_rec_status_line >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
    _INTAKE_REQ_OUTCOME=broken
    _INTAKE_REQ_WHY="$(zb_rec_status_line "$1" "$2" intake "$3")"
    [[ -n "$_INTAKE_REQ_WHY" ]] || _INTAKE_REQ_WHY="intake could not write $2 (rc $1)"
}
