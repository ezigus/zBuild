#!/usr/bin/env bash
# Part of: scripts/lib/record-reply.sh
# The one rule for an item a stage cannot keep — a quote that is not there —
# for every stage (audit E, F14; decided with the user 2026-12-15; ADR-067 §6,
# ADR-077): a stage's hook leaves that one item out, saying why, and keeps the
# rest. The why is a soft problem: the take asks again once, naming it; still
# wrong, the rest is written and the why becomes a note (_ZB_REC_TAKE_NOTES).
# What the item was about stays unjudged, so it is still owed: it never passes.
# The reader's own problems on a line follow the same rule (#2798): the take
# blanks that record out (_zb_rec_take_blank), reads the rest again and keeps it.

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

# _zb_rec_take_blank <text> <problems> <stage-json> — the text with each
# record a problem names on a line blanked: the item from its record line (the
# reader's own rule, zb_rec_start) to a blank line or the next record line; a
# line in no record, itself alone. Sets _ZB_BLANK_TEXT and _ZB_BLANK_LEFT (the
# problems on a line). The take reads the blanked text again, so what is owed
# is judged on what is kept (#2798). Line numbers do not move. One jq.
_ZB_BLANK_TEXT="" _ZB_BLANK_LEFT=""
_zb_rec_take_blank() {
    local _r
    _r="$(jq -n -r --arg t "$1" --arg probs "$2" --arg st "$3" "$_ZB_REC_OWED_JQ"'
        ($st | fromjson | .prefix) as $p
        | ($t | gsub("\r\n"; "\n") | gsub("[\r\u000b\u000c\u0085  ]"; "\n") | split("\n")) as $L
        | def blank($k): ($L[$k - 1] // "") | ws == "";
          def isrec($k): ($L[$k - 1] // "") | zb_rec_start($p);
          def itemend($s): first((range($s + 1; ($L | length) + 1) | select(blank(.) or isrec(.)) | . - 1), ($L | length));
        ($probs | split("\n") | map(select(test("^line [0-9]+: ")))) as $P
        | [$P[] | capture("^line (?<n>[0-9]+): ") | .n | tonumber | select(. >= 1 and . <= ($L | length))] as $pl
        | [$pl[] as $n | (first(range($n; 0; -1) as $k | if isrec($k) then $k elif blank($k) then -1 else empty end) // -1) as $s
            | if $s > 0 then [$s, itemend($s)] else [$n, $n] end] as $spans
        | [($L | to_entries | map(.key + 1 as $k | if any($spans[]; .[0] <= $k and $k <= .[1]) then "" else .value end) | join("\n")),
           ($P | join("\n"))]
        | map(gsub("\u001e"; " ")) | join("\u001e")')" || return 1
    _ZB_BLANK_TEXT="${_r%%$'\x1e'*}" _ZB_BLANK_LEFT="${_r#*$'\x1e'}"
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

# _zb_rec_take_unusable <file> <by> <ops> <held> <problems> <left> — the take's
# end when still wrong after the one re-ask. With only a status still owed,
# what read, held to the stage's rules (<held> set), is written first, so the
# stage's next try starts from it (#2798); then the failure, naming all.
_zb_rec_take_unusable() {
    local _all="${6:+$6$'\n'}$5" _kept=""
    if [[ -n "$4" && "$3" != "[]" ]] && _zb_rec_only_owed "$5"; then
        _ZB_REC_ERR=""
        if zb_rec_apply "$1" "$2" "$3" 2>/dev/null; then
            _ZB_REC_TAKE_OPS="$3"; _kept="; the records that read were written"
        else _ZB_REC_LIB_RC=$?; _kept="; what read could not be written either: $_ZB_REC_ERR"; fi
    fi
    _zb_rec_take_fail "unusable: ${_all//$'\n'/; }$_kept"
}
