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

# _zb_rec_take_leave <reply> <message> — splits the take's _probs: a problem
# on a line goes to _left, and every change of the record it is on (the item
# from its record line to a blank line or the next record line; a bad record
# line is its own) leaves _ops. What a left-out item said is owed again: an
# answer the message owes, or a status it is due, that the kept changes do
# not give goes back to _probs, and the due ones to _ZB_REC_REPLY_DUE. One jq.
_zb_rec_take_leave() {
    local _r _f=()
    _r="$(jq -n -r --argjson ops "$_ops" --arg probs "$_probs" --arg reply "$1" --arg mraw "$2" --arg defer "${_ZB_REC_REPLY_DEFER:-}" \
        "$_ZB_REC_OWED_JQ"'
        ($mraw | fromjson) as $m
        | ($reply | gsub("\r\n"; "\n") | gsub("[\r\u000b\u000c\u0085  ]"; "\n") | split("\n")) as $L
        | def blank($k): ($L[$k - 1] // "") | test("^\\s*$");
          def isrec($k): ($L[$k - 1] // "") | test("^\\s*[A-Z]{2}[A-Z][A-Z0-9]{2,3}(-[0-9]+)?\\s*:");
          def itemend($s): first((range($s + 1; ($L | length) + 1) | select(blank(.) or isrec(.)) | . - 1), ($L | length));
        ($probs | split("\n") | map(select(. != ""))) as $P
        | [$P[] | capture("^line (?<n>[0-9]+): ")? | .n | tonumber] as $pl
        | ([$pl[] as $n | first((range($n; 0; -1) as $k | if isrec($k) then $k elif blank($k) then -1 else empty end), -1)]
            | map(select(. > 0)) | unique) as $starts
        | [$starts[] | [., itemend(.)]] as $spans
        | ($ops | map(.line as $l | select(any($spans[]; .[0] <= $l and $l <= .[1])))) as $gone
        | ($ops | map(.line as $l | select(any($spans[]; .[0] <= $l and $l <= .[1]) | not))) as $kept
        | ([$starts[] | $L[. - 1] | capture("^\\s*(?<id>[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]{1,15})")? | .id]
            + [$gone[] | .id | strings] + ($gone | zb_owed_said | keys)) as $lostl
        | ($lostl | map({key: ., value: true}) | from_entries) as $lost
        | ([$kept[] | .id | strings] | map({key: ., value: true}) | from_entries) as $ans
        | ($kept | zb_owed_said) as $said
        | [($m.owes // [])[] | select($lost[.] and ($ans[.] | not))] as $owes
        | [($m.due // [])[] | select($lost[.] and (($ans[.] or $said[.]) | not))] as $due
        | [($kept | tojson),
           ($P | map(select(test("^line [0-9]+: "))) | join("\n")),
           (($P | map(select(test("^line [0-9]+: ") | not))) + [$owes[] | "\(.) is owed an answer and has none"]
             + (if $defer == "" then [$due[] | zb_owed_line] else [] end) | join("\n")),
           ($due | join(" "))]
        | map(gsub("\u001e"; " ")) | join("\u001e")')" || return 1
    while [[ "$_r" == *$'\x1e'* ]]; do _f+=("${_r%%$'\x1e'*}"); _r="${_r#*$'\x1e'}"; done; _f+=("$_r")
    _ops="${_f[0]:-[]}" _left="${_f[1]:-}" _probs="${_f[2]:-}"
    [[ -n "${_f[3]:-}" ]] && _ZB_REC_REPLY_DUE+="${_ZB_REC_REPLY_DUE:+ }${_f[3]}"
    return 0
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
