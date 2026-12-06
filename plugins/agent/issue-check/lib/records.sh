#!/usr/bin/env bash
# plugins/agent/issue-check/lib/records.sh — issue-check's judgements as its
# own records (#2678 R2, ADR-077 §2 §3): a requirement still needed gets its
# status, holds, in issue-check's file, once for each move of it; one not
# still needed is a finding about it by its id — its type, its why and what
# would settle it in its text, its quote — closed on a later try that judges
# it still needed, reopened, never made twice, when it is not again.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_IC_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_IC_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-file.sh"

declare -gA _IC_TYPES=([DONE]=already-true [CONTRADICTS]=contradicts-adr [GONE]=gone)

# _ic_records_write <dir> <requirements-records-file> — one write of this
# try's judgements (_IC_NEEDED, _IC_PROBLEMS) to <dir>/issue-check-records.json.
# Rc of the write; 0 with nothing to change.
_ic_records_write() {
    local rf="$2" rec="$1/issue-check-records.json" needed="" probs="" p kind id why quote acc msg='{}' ops
    local -a cur=(--argjson cur 'null')
    [[ -e "$rec" ]] && cur=(--rawfile cur "$rec")
    for id in ${_IC_NEEDED[@]+"${_IC_NEEDED[@]}"}; do needed+="${needed:+ }$id"; done
    for p in ${_IC_PROBLEMS[@]+"${_IC_PROBLEMS[@]}"}; do
        IFS=$'\t' read -r kind id why quote acc <<< "$p"
        probs+="${_IC_TYPES[$kind]}"$'\x1f'"$id"$'\x1f'"$id ${_IC_WORDS[$kind]}: $why — ACCEPTED IF: $acc"$'\x1f'"$quote"$'\n'
    done
    if [[ -n "$needed" && -s "$rf" ]]; then msg="$(zb_rec_message engine issue-check "$needed" "" "$rf")" || return 3; fi
    # The requirements intake lists now: a finding about one no longer listed
    # (removed, or replaced) closes, as no try judges it again.
    local -a lst=(--argjson reqs 'null')
    [[ -s "$rf" ]] && lst=(--slurpfile reqs "$rf")
    ops="$(jq -nc "${cur[@]}" "${lst[@]}" --argjson m "$msg" --arg needed "$needed" --arg probs "$probs" --arg pre "${_IC_PREFIX:-IC}" '
        ($cur | if . == null then {} else (fromjson? // {}) end) as $doc
        | ($needed | split(" ") | map(select(. != ""))) as $nd
        | (if $reqs == null then null else [$reqs[0].records[]? | select(.kind == "requirement" and (.state == "open" or .state == "rejudge")) | .id] end) as $listed
        | ($probs | split("\n") | map(select(. != "") | split("\u001f") | {type: .[0], id: .[1], text: .[2], quote: .[3]})) as $want
        | ([($doc.records // [])[] | select(.kind == "finding") | {key: (.fields.about[0] // ""), value: .}] | from_entries) as $have
        | [ ($nd[] | select($m.of[.] != null) | . as $i
              | select(any(($doc.answers // [])[]; .id == $i and .of == $m.of[$i] and .after == $m.after[$i] and .state == "holds") | not)
              | {op: "answer", id: $i, kind: $m.kinds[$i], state: "holds", seen: $m.seen[$i], of: $m.of[$i], after: $m.after[$i],
                 text: "still needed by the system as it is"}),
            ($want[] | . as $w | $have[$w.id] as $r
              | if $r == null then {op: "new", kind: "finding", code: ($pre + ($w.id | sub("^[A-Z]{2}"; "") | sub("-[0-9]+$"; ""))),
                                    text: $w.text, fields: {type: $w.type, about: [$w.id], kinds: ["requirement"], quote: $w.quote}}
                elif $r.state == "closed" then {op: "move", id: $r.id, to: "open", at: "closed"}
                else empty end),
            ($have | to_entries[] | .value | select(.state != "closed" and .state != "overturned")
              | select((.fields.about[0] // "") as $a | ($nd | index($a)) != null or ($listed != null and ($listed | index($a)) == null))
              | {op: "move", id, to: "closed", at: .state}) ]')" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" issue-check "$ops" > /dev/null
}
