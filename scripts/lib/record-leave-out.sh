#!/usr/bin/env bash
# Part of: scripts/lib/record-reply.sh
# The one rule for an item a stage cannot keep — a quote that is not there —
# for every stage (audit E, F14; decided with the user 2026-12-15; ADR-067 §6,
# ADR-077): a stage's hook leaves that one item out, saying why, and keeps the
# rest. The why is a soft problem: the take asks again once, naming it; still
# wrong, the rest is written and the why becomes a note (_ZB_REC_TAKE_NOTES).
# What the item was about stays unjudged, so it is still owed: it never passes.
# The reader's own problems on a line leave that record out too (#2798): the take
# blanks it (_zb_rec_take_blank), reads the rest again and keeps it, the why a
# note, never alone asked again, unless it was a record the reply made (#2887).
# So does a type its call does not write (record-call-types.sh, ADR-067 §5).
# shellcheck source=record-call-types.sh
source "${BASH_SOURCE[0]%/*}/record-call-types.sh"

# zb_rec_hold_leave <line> <why> — leave the change on <line> out; no process.
zb_rec_hold_leave() {
    _ZB_REC_HOLD_LEFT+=" $1"
    _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$2"
}

# zb_rec_hold_leave_apply — the changes without those left out (one jq, only
# when one is); _ZB_REC_HOLD_LEFT keeps their lines for the stage's own lists.
# What is owed is judged again on what is left (_ZB_REC_HOLD_STALE, #2800).
zb_rec_hold_leave_apply() {
    [[ -n "${_ZB_REC_HOLD_LEFT:-}" ]] || return 0
    _ZB_REC_HOLD_STALE=1
    _ZB_REC_HOLD_OPS="$(jq -c --arg b "$_ZB_REC_HOLD_LEFT " '[.[] | (" \(.line // "x") ") as $l | select($b | contains($l) | not)]' <<< "$_ZB_REC_HOLD_OPS")"
}

# _zb_rec_take_blank <text> <problems> — the text with each record a problem
# names on a line blanked: every line the reader read as that record's
# (_ZB_REC_REPLY_ITEMS, from its last read of <text>); a line in no record,
# itself alone. Sets _ZB_BLANK_TEXT, _ZB_BLANK_LEFT (the problems on a
# line) and _ZB_BLANK_NEW (the new records among them). The take reads the blanked text again, so what is owed is judged on
# what is kept (#2798). Line numbers do not move. One jq.
_ZB_BLANK_TEXT="" _ZB_BLANK_LEFT="" _ZB_BLANK_NEW=""
_zb_rec_take_blank() {
    local _r _px=""
    [[ "${_st:-}" =~ \"prefix\":\ *\"([A-Z]{2})\" ]] && _px="${BASH_REMATCH[1]}"
    _r="$(jq -n -r --arg t "$1" --arg probs "$2" --arg px "$_px" --rawfile msg /dev/fd/4 --argjson items "${_ZB_REC_REPLY_ITEMS:-[]}" '
        ($t | gsub("\r\n"; "\n") | gsub("[\r\u000b\u000c\u0085  ]"; "\n") | split("\n")) as $L
        | ($probs | split("\n") | map(select(test("^line [0-9]+: ")))) as $P
        | [$P[] | capture("^line (?<n>[0-9]+): ") | .n | tonumber | select(. >= 1 and . <= ($L | length))] as $pl
        | ([$pl[] | $items[. - 1] | numbers] | map({key: tostring, value: true}) | from_entries) as $gone
        # A line that opens a record the reply made (#2887): before its first
        # colon a code no record shown has, unnumbered or numbered with the own prefix.
        | ($msg | try (fromjson | .carries // []) catch [] | map({key: ., value: true}) | from_entries) as $shown
        | def made: (index(":") // -1) as $c | $c > 0 and ([.[:$c] | scan("\\b[A-Z]{2}[A-Z0-9]+(?:-[0-9]+)?\\b")]
            | any(. as $k | ($shown[$k] | not) and (($k | test("-[0-9]+$") | not) or ($px != "" and ($k | startswith($px))))));
          (reduce range(0; $L | length) as $k ({}; if ($items[$k] | type) == "number" and (has($items[$k] | tostring) | not) then .[$items[$k] | tostring] = $k else . end)) as $head
        # Once a line, linear; only a record'"'"'s first line, or a line in none, opens one.
        | ($L | to_entries | map(.key as $k | $items[$k] as $it | (($it | type) != "number" or $head[$it | tostring] == $k) and (.value | made))) as $M
        | ([range(0; $L | length) | select($M[.]) | $items[.] | numbers | {key: tostring, value: true}] | from_entries) as $mi
        | [$P[] | . as $p | (capture("^line (?<n>[0-9]+): ").n | tonumber) as $n | $items[$n - 1] as $i
            | select(($M[$n - 1] // false) or ($i != null and ($mi[$i | tostring] // false))) | $p] as $new
        | [($L | to_entries | map((.key + 1) as $k
              | if (($items[$k - 1] | numbers | tostring | $gone[.]) // false) or any($pl[]; . == $k) then "" else .value end) | join("\n")),
           ($P | join("\n")), ($new | join("\n"))]
        | map(gsub("\u001e"; " ")) | join("\u001e")' 4<<< "${_msg:-}")" || return 1   # the message by fd: never an argument
    local -a _bp=(); mapfile -t -d $'\x1e' _bp <<< "$_r"   # one split, linear, no process
    _ZB_BLANK_TEXT="${_bp[0]:-}" _ZB_BLANK_LEFT="${_bp[1]:-}" _ZB_BLANK_NEW="${_bp[2]:-}"; _ZB_BLANK_NEW="${_ZB_BLANK_NEW%$'\n'}"
}

# _zb_rec_quote_lines <var> <problems> <reply> — each problem on a line with
# what that line of <reply> says after it (#2800), so the re-ask names what to
# fix. For the model alone: a problem never echoes a reply's words (#2678).
# Split as the reader splits, control characters taken out; no process.
_zb_rec_quote_lines() {
    local -n _zql="$1"; local _zqt="$3" _zqp _zqq; local -a _zqL=()
    _zqt="${_zqt//$'\r\n'/$'\n'}"
    for _zqp in $'\r' $'\v' $'\f' $'\xc2\x85' $'\xe2\x80\xa8' $'\xe2\x80\xa9'; do _zqt="${_zqt//"$_zqp"/$'\n'}"; done
    mapfile -t _zqL <<< "$_zqt"
    _zql=""
    while IFS= read -r _zqp; do
        if [[ "$_zqp" =~ ^line\ ([0-9]+):\  ]] && (( BASH_REMATCH[1] >= 1 && BASH_REMATCH[1] <= ${#_zqL[@]} )); then
            _zqq="${_zqL[BASH_REMATCH[1] - 1]//[[:cntrl:]]/}"
            (( ${#_zqq} > 60 )) && _zqq="${_zqq:0:59}…"
            _zqp+="; you wrote \"$_zqq\""
        fi
        _zql+="${_zql:+$'\n'}$_zqp"
    done <<< "$2"
}

# _zb_rec_take_blank_step — the take's next pass: blanks the records its
# _probs name in its _txt, adding their problems to its _left; rc 0 when a
# line was blanked (read it again), 1 when none was, 2 when jq failed (said).
# shellcheck disable=SC2154  # _probs, _txt and _left are the calling take's locals
_zb_rec_take_blank_step() {
    _zb_rec_take_blank "$_txt" "$_probs" || { _zb_rec_take_fail "the reply's problems could not be read"; return 2; }
    [[ "$_ZB_BLANK_TEXT" != "$_txt" ]] || return 1
    _zb_rec_lines_union _left "$_ZB_BLANK_LEFT"; _zb_rec_lines_union _left_new "$_ZB_BLANK_NEW"; _txt="$_ZB_BLANK_TEXT"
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

# _zb_rec_take_fail <why> — a take's failure, said on stderr and kept in
# _ZB_REC_TAKE_WHY.
_zb_rec_take_fail() { _ZB_REC_TAKE_WHY="$1"; _zb_rec_fail "$1"; }
