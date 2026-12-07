#!/usr/bin/env bash
# scripts/lib/record-loop-take.sh — the one take of a stage whose call works in a
# loop and writes its records to a reply file as it goes (build, test-author;
# #2678, ADR-077 §8): its reply is that file, and a re-ask runs the call again
# with the re-ask prompt. A single call (design, intake, issue-check) takes its
# answer through zb_rec_reply_take directly.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_RECORD_LOOP_TAKE_LOADED:-}" ]] && return 0
_ZB_RECORD_LOOP_TAKE_LOADED=1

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
