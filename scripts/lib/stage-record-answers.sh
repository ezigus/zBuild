#!/usr/bin/env bash
# scripts/lib/stage-record-answers.sh — a stage's answers to other stages'
# records, as the changes its own records file takes (#2677, ADR-077; decided
# with the user 2026-12-04: "not mine" takes the path "done" takes). One
# helper for every stage that answers records.
#
# Until every stage moves to the reply form, a model answers with ANSWER lines
# (zb_answers_finish reads them). An answer to a record is kept in the
# answering stage's records file: done and wrong are `answered`; not mine is
# `not-mine`, naming who fixes it when the answer says (fix: code, design,
# test), so that stage is shown the finding; "the test is wrong:" or "the test
# must change:" (with its colon) names the test whatever word it came with.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_STAGE_RECORD_ANSWERS_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_RECORD_ANSWERS_LOADED=1
_SRA_DIR="${BASH_SOURCE[0]%/*}"
# shellcheck source=./record-file.sh
declare -F zb_rec_apply >/dev/null 2>&1 || source "$_SRA_DIR/record-file.sh"
# shellcheck source=./record-view.sh
declare -F zb_rec_message >/dev/null 2>&1 || source "$_SRA_DIR/record-view.sh"
# shellcheck source=./stage-answers.sh
declare -F zb_answer_kind_v >/dev/null 2>&1 || source "$_SRA_DIR/stage-answers.sh"

# zb_stage_is_record <artifact_dir> <stage> <id> — rc 0 when another stage's
# records file there holds <id> (read by the shell; the library writes them
# compact).
zb_stage_is_record() {
    local f c
    for f in "${1%/}"/*-records.json; do
        [[ -f "$f" && "${f##*/}" != "$2-records.json" ]] || continue
        c=""; IFS= read -r -d '' c < "$f" || true
        [[ "$c" == *"\"id\":\"$3\""* ]] && return 0
    done
    return 1
}

# zb_stage_answer_word_v <word-var> <fix-var> <answer> — what an answer is, as
# a record keeps it: answered (done, wrong) or not-mine, and who it names to fix
# it (code, design, test; "" for none). "The test is wrong:" or "the test must
# change:", with its colon, anywhere and in any marks (as build read it before
# records), is not-mine for the test whatever word it came with or none;
# without its colon it is prose. Rc 1 when it is no answer.
zb_stage_answer_word_v() {
    local -n _zsaw="$1" _zsat="$2"; local _k _why
    local tw='the[[:space:]]+test[[:space:]]+(is[[:space:]]+wrong|must[[:space:]]+change)[[:space:]*_`]*:'
    _zsaw=""; _zsat=""
    if [[ "${3,,}" =~ $tw ]]; then _zsaw="not-mine"; _zsat="test"; return 0; fi
    zb_answer_kind_v _k "$3"
    case "$_k" in done|wrong) _zsaw=answered ;; "not mine") _zsaw=not-mine ;; *) return 1 ;; esac
    [[ "$_zsaw" == not-mine ]] && zb_answer_not_mine_v _why "$3" && zb_not_mine_target_v _zsat "$_why"
    return 0
}

# zb_stage_answer_ops_v <var> <artifact_dir> <stage> <own-word> <answers-array>
# — <var> = the answer changes (a JSON list for zb_rec_apply) for the answers
# in <answers-array> (each `<id>: <answer>`, as zb_answers_finish keeps them):
# only a real answer (done, wrong, not mine) to a record its prompt showed
# (_ZB_ANS_FINDING) that another stage's records file holds; never one to the
# stage's own prefix. A not mine naming <own-word> (the stage's own work)
# names no one. Its text is the answer whole, on one line. Rc 3 when the
# records cannot be read for the message.
zb_stage_answer_ops_v() {
    local -n _zsao="$1" _zsaa="$5"; local art="${2%/}" st="$3" own="$4" a id w t l ans="" ids="" pre=""
    local -a files=()
    _zsao="[]"
    for a in "$art"/*-records.json; do [[ -f "$a" && "${a##*/}" != "$st-records.json" ]] && files+=("$a"); done
    (( ${#files[@]} )) || return 0
    # The stage's own prefix, from its records file (its records' ids).
    [[ -s "$art/$st-records.json" ]] && { l=""; IFS= read -r -d '' l < "$art/$st-records.json" || true
        [[ "$l" =~ \"next\":\{\"([A-Z]{2}) ]] && pre="${BASH_REMATCH[1]}"; }
    for a in ${_zsaa[@]+"${_zsaa[@]}"}; do
        id="${a%%:*}"
        [[ "$id" =~ ^[A-Z]{3}[A-Z0-9]{2,3}-[0-9]{1,15}$ && ( -z "$pre" || "$id" != "$pre"* ) ]] || continue
        [[ -n "${_ZB_ANS_FINDING[$id]+x}" ]] || continue
        zb_stage_answer_word_v w t "$a" || continue
        zb_stage_is_record "$art" "$st" "$id" || continue
        [[ "$t" == "$own" ]] && t=""
        l="${a#*:}"; l="${l# }"; l="${l//$'\n'/ }"; l="${l//    / }"
        while [[ "$l" == *"  "* ]]; do l="${l//  / }"; done
        ans+="$id"$'\x1f'"$w"$'\x1f'"$t"$'\x1f'"$l"$'\n'
        [[ " $ids " == *" $id "* ]] || ids+="${ids:+ }$id"
    done
    [[ -n "$ids" ]] || return 0
    local msg
    msg="$(zb_rec_message engine "$st" "$ids" "" "${files[@]}")" || return 3
    _zsao="$(jq -nc --arg ans "$ans" --argjson m "$msg" '[ $ans | split("\n")[] | select(. != "") | split("\u001f")
        | {op: "answer", id: .[0], kind: $m.kinds[.[0]], state: .[1], seen: $m.seen[.[0]], of: $m.of[.[0]], after: $m.after[.[0]],
           text: (.[3:] | join(" ")), note: (if .[2] != "" then {fix: .[2]} else {} end)} ]')" || { _zsao="[]"; return 3; }
}
