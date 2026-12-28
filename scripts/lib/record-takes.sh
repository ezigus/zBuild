#!/usr/bin/env bash
# scripts/lib/record-takes.sh — the two takes of a rebuilt stage's model calls
# (#2678, ADR-067 §5; decided with the user 2026-12-07), one for each kind of
# call, so no stage keeps its own:
#   zb_rec_loop_take  a call that works in a loop and writes its records to a
#                     reply file as it goes (build, test-author): its reply is
#                     that file; a re-ask runs the call again.
#   zb_rec_call_take  a single model call (design's writing call and its check,
#                     intake's three calls, test-author's check, build's step
#                     check): its reply is the reply file when it wrote one,
#                     else its final answer.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_TAKES_LOADED:-}" ]] && return 0
_ZB_RECORD_TAKES_LOADED=1

# shellcheck source=./record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-reply.sh"
# A stage that takes is shown the findings other stages raised about its
# records, and their answers to its own: every caller has zb_stage_msg_v
# (#2679 — issue-acceptance and the lenses called it without it, and showed none).
# shellcheck source=./stage-record-answers.sh
declare -F zb_stage_msg_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-record-answers.sh"

# The first ask reads the reply file the call already wrote: one left empty is
# no answer, the call's last words being prose. A re-ask (told apart by its
# prompt: the take asks in a subshell) runs the call again on an emptied file:
# its reply is the file it writes, else its answer — never the reply from before
# it. One that gives no new reply (its call did not end with the model's answer,
# or what it gave has no record line: the stop word, prose) leaves
# the first standing, read again, so it costs nothing the first read (ADR-067 §5).
# _zb_rec_has_record_line <text> — whether a line of <text> is a record line as
# the reader takes one: zb_rec_h0 (record-reply.sh) on the line with its blanks
# trimmed, numbered or a code of the stage's own prefix (_ZBL_PX).
_zb_rec_has_record_line() {
    local _l _h='^[A-Z]{2}[A-Z][A-Z0-9]{2,3}(-[0-9]+)?:[[:space:]]*[a-z]+(-[a-z]+)*[[:space:]]*((—|–|--?)[[:space:]]*.*)?$'
    while IFS= read -r _l; do
        _l="${_l#"${_l%%[!$' \t\r']*}"}"; _l="${_l%"${_l##*[!$' \t\r']}"}"
        [[ "$_l" =~ $_h ]] && [[ -n "${BASH_REMATCH[1]}" || -z "${_ZBL_PX:-}" || "${_l:0:2}" == "$_ZBL_PX" ]] && return 0
    done <<< "$1"
    return 1
}

_zb_rec_loop_ask() {
    local _r="" _c=0 _first=""
    [[ -s "$_ZBL_REPLY_FILE" ]] && { IFS= read -r -d '' _r < "$_ZBL_REPLY_FILE" || true; }
    if [[ "$1" != "${_ZBL_FIRST_PROMPT:-}" ]]; then
        _first="$_r" _r=""
        : > "$_ZBL_REPLY_FILE" 2>/dev/null || true
        printf '%s\n' "$1" > "$_ZBL_PROMPT_FILE"
        route_to_model_loop "${_ZBL_TIER:-T2}" "$_ZBL_PROMPT_FILE" "$_ZBL_REPO" >/dev/null 2>&1 || _c=$?
        (( _c == 0 || _c == 1 )) || return "$_c"
        case "${_ROUTE_LOOP_TERMINATED_REASON:-}" in
            done_sentinel|no_done_sentinel)
                if [[ -s "$_ZBL_REPLY_FILE" ]]; then IFS= read -r -d '' _r < "$_ZBL_REPLY_FILE" || true
                else _r="${_ROUTE_LOOP_LAST_RESPONSE:-}"; fi ;;
        esac
        _zb_rec_has_record_line "$_r" || { _r="$_first"; printf '%s' "$_r" > "$_ZBL_REPLY_FILE" 2>/dev/null || true; }
    fi
    [[ "$_r" == *[![:space:]]* ]] || _r="LOOP_COMPLETE"
    printf '%s' "$_r"
}

# zb_rec_loop_take <records> <message> <stage-json> <hold-fn> <repo> <art>
# <prompt-file> <tier> <reply-file> — the call's reply, held to the
# stage's rules (<hold-fn>) and written to <records>. rc 0; rc 1 with
# _ZB_LOOP_TAKE_FAIL its outcome (unusable, broken, or the failed call's word)
# and _ZB_LOOP_TAKE_WHY.
_ZB_LOOP_TAKE_FAIL="" _ZB_LOOP_TAKE_WHY=""
zb_rec_loop_take() {
    local rec="$1" msg="$2" st="$3" hold="$4" rc=0
    _ZB_LOOP_TAKE_FAIL="" _ZB_LOOP_TAKE_WHY=""
    local -x _ZBL_REPO="$5" _ZBL_PROMPT_FILE="$7" _ZBL_TIER="$8" _ZBL_REPLY_FILE="$9"
    # Read by _zb_rec_has_record_line in the ask's subshell by dynamic scope.
    local _ZBL_PX=""; [[ "$st" =~ \"prefix\"[[:space:]]*:[[:space:]]*\"([A-Z]*)\" ]] && _ZBL_PX="${BASH_REMATCH[1]}"
    # Read in place, as $( cat ) would give it: no cat (ADR-065). Not exported:
    # only this shell compares it, and a prompt over the environment's limit
    # would stop every program the take starts (ADR-067 §2).
    local _ZBL_FIRST_PROMPT=""; IFS= read -r -d '' _ZBL_FIRST_PROMPT < "$7" || true
    while [[ "$_ZBL_FIRST_PROMPT" == *$'\n' ]]; do _ZBL_FIRST_PROMPT="${_ZBL_FIRST_PROMPT%$'\n'}"; done
    zb_rec_reply_take "$rec" "$msg" "$st" _zb_rec_loop_ask "$_ZBL_FIRST_PROMPT" "$hold" > /dev/null 2>&1 || rc=$?
    case "$rc" in
        0) return 0 ;;
        2) _ZB_LOOP_TAKE_FAIL=unusable; _ZB_LOOP_TAKE_WHY="${_ZB_REC_TAKE_WHY#unusable: }" ;;
        4) local _rv _rr; _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rv _rr 2>/dev/null || true
           _ZB_LOOP_TAKE_FAIL="$(router_reason_disposition "${_rr:-router_rc_nonzero}" 2>/dev/null)"; [[ -n "$_ZB_LOOP_TAKE_FAIL" ]] || _ZB_LOOP_TAKE_FAIL=unavailable ;;
        *) _ZB_LOOP_TAKE_FAIL=broken; _ZB_LOOP_TAKE_WHY="$_ZB_REC_TAKE_WHY" ;;
    esac
    return 1
}

# The single call: the reply file, when given, is emptied before each ask and
# keeps the call's rc beside it (<file>.rc); written, it is the reply, else the
# final answer is (a call told to give its records as its answer); a call that
# fails is its own rc, never a reply (ADR-067 §5).
_zb_rec_call_ask() {
    local _out="" _rc=0 _copy=""
    # No reply file: the final answer is the reply, as it comes — no capture of
    # its own (ADR-065).
    if [[ -z "${_ZBC_REPLY_FILE:-}" ]]; then route_to_model "${_ZBC_TIER:-T2}" "$1" </dev/null; return; fi
    : > "$_ZBC_REPLY_FILE" 2>/dev/null || true
    _out="$(route_to_model "${_ZBC_TIER:-T2}" "$1" </dev/null)" || _rc=$?
    printf '%s' "$_rc" > "$_ZBC_REPLY_FILE.rc" 2>/dev/null || true
    [[ -s "$_ZBC_REPLY_FILE" ]] && { IFS= read -r -d '' _copy < "$_ZBC_REPLY_FILE" || true; }
    if [[ -n "${_copy//[[:space:]]/}" ]]; then _out="$_copy"
    else (( _rc == 0 )) || return "$_rc"; fi
    printf '%s' "$_out"
}

# zb_rec_call_take <records> <message> <stage-json> <hold-fn> <prompt> <tier>
# [reply-file] — a single call's reply, held to the stage's rules (<hold-fn>,
# may be empty) and written to <records>. The take's own rc (zb_rec_reply_take: 2 unusable, 3
# broken, 4 the call's, its rc in _ZB_REC_TAKE_ASK_RC), for the stage to word.
zb_rec_call_take() {
    local -x _ZBC_TIER="$6" _ZBC_REPLY_FILE="${7:-}"
    zb_rec_reply_take "$1" "$2" "$3" _zb_rec_call_ask "$5" "$4"
}
