#!/usr/bin/env bash
# scripts/lib/judge-changed.sh — a changed item is judged as a change (#2579,
# ADR-072 §4). When an item's text has changed since it was last answered, the
# check is shown the text then and now, and told the new part must be shown done. On #1764 run
# 44863026881 a step gained a clause, build answered "done before", and the
# check — shown only the new text — accepted it. Sourced by judge.sh.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_JUDGE_CHANGED_LOADED:-}" ]] && return 0
_ZBUILD_JUDGE_CHANGED_LOADED=1

_JUDGE_CHANGED_MAX=1000

# judge_changed_entry_v <var> <label> <was> <now> — one changed item, as the
# check is shown it: each side capped (_JUDGE_CHANGED_MAX), its lines after the
# first indented.
judge_changed_entry_v() {
    local -n _jce="$1"; local _jce_w="$3" _jce_n="$4"
    (( ${#_jce_w} > _JUDGE_CHANGED_MAX )) && _jce_w="${_jce_w:0:_JUDGE_CHANGED_MAX}…"
    (( ${#_jce_n} > _JUDGE_CHANGED_MAX )) && _jce_n="${_jce_n:0:_JUDGE_CHANGED_MAX}…"
    _jce="- $2"$'\n'"  was: ${_jce_w//$'\n'/$'\n'    }"$'\n'"  now: ${_jce_n//$'\n'/$'\n'    }"$'\n'
}

# judge_changed_block_v <var> <entries> — what a check is shown of the items
# that changed since it last answered them; empty when none did.
judge_changed_block_v() {
    local -n _jcb="$1"; _jcb=""
    [[ -n "${2//[[:space:]]/}" ]] || return 0
    _jcb=$'\n''CHANGED SINCE IT WAS LAST ANSWERED — each item below is shown as it was when it was last answered and as it is now. Judge it as it is now. The part that is new must be shown done: "done before" cannot cover it, and an answer that only says it was done before does not hold for the new part.'$'\n'"$2"
}
