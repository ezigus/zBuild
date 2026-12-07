#!/usr/bin/env bash
# scripts/lib/record-takes.sh — the two takes of a rebuilt stage's model calls
# (#2678, ADR-077 §8; decided with the user 2026-12-07), one for each kind of
# call, so no stage keeps its own:
#   zb_rec_loop_take  a call that works in a loop and writes its records to a
#                     reply file as it goes (build, test-author): its reply is
#                     that file; a re-ask runs the call again.
#   zb_rec_call_take  a single model call (design's writing call and its check,
#                     intake, issue-check, test-author's check, build's step
#                     check): its reply is the reply file when it wrote one,
#                     else its final answer.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_TAKES_LOADED:-}" ]] && return 0
_ZB_RECORD_TAKES_LOADED=1

# shellcheck source=./record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-reply.sh"
# shellcheck source=./stage-record-answers.sh
declare -F zb_stage_judge_answers_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-record-answers.sh"

# The first ask reads the reply file the call already wrote; a re-ask (told
# apart by its prompt: the take asks in a subshell) runs the call again first.
# Its reply is the file it writes: one left empty is no answer — the call's last
# words are prose, never records. Answers to findings of stages that keep no
# records yet go to the stage's result (#2679).
_zb_rec_loop_ask() {
    local _r="" _c=0
    if [[ "$1" != "${_ZBL_FIRST_PROMPT:-}" ]]; then
        printf '%s\n' "$1" > "$_ZBL_PROMPT_FILE"
        route_to_model_loop "${_ZBL_TIER:-T2}" "$_ZBL_PROMPT_FILE" "$_ZBL_REPO" >/dev/null 2>&1 || _c=$?
        (( _c == 0 || _c == 1 )) || return "$_c"
    fi
    [[ -s "$_ZBL_REPLY_FILE" ]] && { IFS= read -r -d '' _r < "$_ZBL_REPLY_FILE" || true; }
    [[ -n "${_r//[[:space:]]/}" ]] || _r="LOOP_COMPLETE"
    zb_stage_judge_answers_take "$_r" "${_ZBL_JUDGE_IDS:-}" "$_ZBL_JUDGE_FILE"
}

# zb_rec_loop_take <records> <message> <stage-json> <hold-fn> <repo> <art>
# <prompt-file> <tier> <reply-file> <judge-file> — the call's reply, held to the
# stage's rules (<hold-fn>) and written to <records>. rc 0; rc 1 with
# _ZB_LOOP_TAKE_FAIL its outcome (unusable, broken, or the failed call's word)
# and _ZB_LOOP_TAKE_WHY.
_ZB_LOOP_TAKE_FAIL="" _ZB_LOOP_TAKE_WHY=""
zb_rec_loop_take() {
    local rec="$1" msg="$2" st="$3" hold="$4" art="${6%/}" rc=0
    _ZB_LOOP_TAKE_FAIL="" _ZB_LOOP_TAKE_WHY=""
    local -x _ZBL_REPO="$5" _ZBL_PROMPT_FILE="$7" _ZBL_TIER="$8" _ZBL_REPLY_FILE="$9" _ZBL_JUDGE_FILE="${10}" _ZBL_JUDGE_IDS=""
    zb_stage_judge_ids_v _ZBL_JUDGE_IDS "$art"
    : > "$_ZBL_JUDGE_FILE" 2>/dev/null || true
    # Read in place, as $( cat ) would give it: no cat (ADR-065).
    local -x _ZBL_FIRST_PROMPT=""; IFS= read -r -d '' _ZBL_FIRST_PROMPT < "$7" || true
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
# fails is its own rc, never a reply (ADR-060 §8).
_zb_rec_call_ask() {
    local _out="" _rc=0 _copy=""
    # No reply file and no answers file: the final answer is the reply, as it
    # comes — no capture of its own (ADR-065).
    if [[ -z "${_ZBC_REPLY_FILE:-}" && -z "${_ZBC_JUDGE_FILE:-}" ]]; then route_to_model "${_ZBC_TIER:-T2}" "$1" </dev/null; return; fi
    [[ -n "${_ZBC_REPLY_FILE:-}" ]] && { : > "$_ZBC_REPLY_FILE" 2>/dev/null || true; }
    _out="$(route_to_model "${_ZBC_TIER:-T2}" "$1" </dev/null)" || _rc=$?
    if [[ -n "${_ZBC_REPLY_FILE:-}" ]]; then
        printf '%s' "$_rc" > "$_ZBC_REPLY_FILE.rc" 2>/dev/null || true
        [[ -s "$_ZBC_REPLY_FILE" ]] && { IFS= read -r -d '' _copy < "$_ZBC_REPLY_FILE" || true; }
    fi
    if [[ -n "${_copy//[[:space:]]/}" ]]; then _out="$_copy"
    else (( _rc == 0 )) || return "$_rc"; fi
    if [[ -n "${_ZBC_JUDGE_FILE:-}" ]]; then zb_stage_judge_answers_take "$_out" "${_ZBC_JUDGE_IDS:-}" "$_ZBC_JUDGE_FILE"
    else printf '%s' "$_out"; fi
}

# zb_rec_call_take <records> <message> <stage-json> <hold-fn> <prompt> <tier>
# [reply-file] [art] [answers-file] — a single call's reply, held to the stage's
# rules (<hold-fn>, may be empty) and written to <records>. [art] and
# [answers-file]: answers to findings of stages that keep no records yet (#2679)
# go to [answers-file]. The take's own rc (zb_rec_reply_take: 2 unusable, 3
# broken, 4 the call's, its rc in _ZB_REC_TAKE_ASK_RC), for the stage to word.
zb_rec_call_take() {
    local -x _ZBC_TIER="$6" _ZBC_REPLY_FILE="${7:-}" _ZBC_JUDGE_FILE="${9:-}" _ZBC_JUDGE_IDS=""
    if [[ -n "$_ZBC_JUDGE_FILE" ]]; then
        zb_stage_judge_ids_v _ZBC_JUDGE_IDS "${8:-${_ZBC_JUDGE_FILE%/*}}"
        : > "$_ZBC_JUDGE_FILE" 2>/dev/null || true
    fi
    zb_rec_reply_take "$1" "$2" "$3" _zb_rec_call_ask "$5" "$4"
}
