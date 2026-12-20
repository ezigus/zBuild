#!/usr/bin/env bash
# Part of: scripts/lib/record-reply.sh
# The one rule for an item a stage cannot keep — a quote that is not there —
# for every stage (audit E, F14; decided with the user 2026-12-15; ADR-067 §6,
# ADR-077): a stage's hook leaves that one item out, saying why, and keeps the
# rest. The why is a soft problem: the take asks again once, naming it; still
# wrong, the rest is written and the why becomes a note (_ZB_REC_TAKE_NOTES).
# What the item was about stays unjudged, so it is still owed: it never passes.
# The reader's own problems on a line follow the same rule (#2798): the take
# leaves that record out (_zb_rec_take_leave) and keeps the rest.

# zb_rec_hold_leave <line> <why> — leave the change on <line> out; no process.
zb_rec_hold_leave() {
    _ZB_REC_HOLD_LEFT+=" $1"
    _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$2"
}

# zb_rec_hold_leave_apply — the changes without those left out (one jq, only
# when one is); _ZB_REC_HOLD_LEFT keeps their lines for the stage's own lists.
zb_rec_hold_leave_apply() {
    [[ -n "${_ZB_REC_HOLD_LEFT:-}" ]] || return 0
    _ZB_REC_HOLD_OPS="$(jq -c --arg b "$_ZB_REC_HOLD_LEFT " '[.[] | (" \(.line // "x") ") as $l | select($b | contains($l) | not)]' <<< "$_ZB_REC_HOLD_OPS")"
}

# _zb_rec_take_leave <reply> — splits the take's _probs: a problem on a line
# goes to _left and the record it is on leaves _ops (the item from its record
# line to a blank line or the next record); the rest stay in _probs. One jq.
_zb_rec_take_leave() {
    local _r _f=()
    _r="$(jq -n -r --argjson ops "$_ops" --arg probs "$_probs" --arg reply "$1" '
        ($reply | gsub("\r\n"; "\n") | gsub("[\r\u000b\u000c\u0085\u2028\u2029]"; "\n") | split("\n")) as $L
        | ($probs | split("\n") | map(select(. != ""))) as $P
        | [$P[] | capture("^line (?<n>[0-9]+): ")? | .n | tonumber] as $pl
        | [$ops[] | .line] as $ol
        | [$pl[] as $n | (first(range($n; 0; -1) as $k
            | if any($ol[]; . == $k) then $k
              elif (($L[$k - 1] // "") | test("^\\s*$")) or ($k < $n and any($pl[]; . == $k)) then -1
              else empty end) // -1)] as $t
        | [($ops | map(select(.line as $l | any($t[]; . == $l) | not)) | tojson),
           ($P | map(select(test("^line [0-9]+: "))) | join("\n")),
           ($P | map(select(test("^line [0-9]+: ") | not)) | join("\n"))]
        | map(gsub("\u001e"; " ")) | join("\u001e")')" || return 1
    while [[ "$_r" == *$'\x1e'* ]]; do _f+=("${_r%%$'\x1e'*}"); _r="${_r#*$'\x1e'}"; done; _f+=("$_r")
    _ops="${_f[0]:-[]}" _left="${_f[1]:-}" _probs="${_f[2]:-}"
}

# _zb_rec_lines_union <var> <lines> — adds to <var> each line it lacks, in
# order; no process, nothing to do when <var> is empty.
_zb_rec_lines_union() {
    local -n _zlu="$1"; [[ -z "$_zlu" ]] && { _zlu="$2"; return 0; }
    local -A _seen=(); local _l
    while IFS= read -r _l; do [[ -n "$_l" ]] && _seen[$_l]=1; done <<< "$_zlu"
    while IFS= read -r _l; do [[ -n "$_l" && -z "${_seen[$_l]:-}" ]] && { _seen[$_l]=1; _zlu+=$'\n'"$_l"; }; done <<< "$2"
    return 0
}

# _zb_rec_only_owed <problems> — true when each problem is a status owed and
# not given (the reader's and the hold's wording).
_zb_rec_only_owed() {
    local _l _any=""
    while IFS= read -r _l; do
        [[ -z "$_l" ]] && continue
        [[ "$_l" =~ ^[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+\ is\ owed\ (an\ answer\ and\ has\ none|your\ status:\ ) ]] || return 1
        _any=1
    done <<< "$1"
    [[ -n "$_any" ]]
}
