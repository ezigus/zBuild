#!/usr/bin/env bash
# plugins/agent/intake/lib/removed-limits.sh — a limit the writer removes is held
# to the issue (#1608, ADR-070 amended 2026-11-29). A limit the issue no longer
# states may go with REMOVED: <id> — <why>; one it still states may not. Two
# guards: the writer's removal is refused while the limit's words are in the
# issue, and the check call is shown removed limits apart to write back any the
# issue still states in other words.
#
# Sourced library: inherits the caller's errexit. Uses _ireq_issue_norm_v and
# _ireq_in_norm (missing-quote.sh) and the last list (_IREQ_PREV_LIMS,
# _IREQ_PREV_TEXT, from _ireq_prev_load).

[[ -n "${_ZB_INTAKE_RMLIM_LOADED:-}" ]] && return 0
_ZB_INTAKE_RMLIM_LOADED=1

# _ireq_rmlim_refuse <ids removed as limits> <issue text> — for each old limit
# whose words are still in the issue, a refusal in _IREQ_FORM naming it.
_ireq_rmlim_refuse() {
    local _x _w _rl_issue=""
    for _x in $1; do
        [[ "${_IREQ_PREV_LIMS:-}" == *" $_x "* ]] || continue
        _w="${_IREQ_PREV_TEXT[$_x]:-}"
        [[ -n "$_w" ]] || continue
        [[ -n "$_rl_issue" ]] || _ireq_issue_norm_v _rl_issue "$2"
        _ireq_in_norm "$_w" "$_rl_issue" \
            && _IREQ_FORM+=("$_x is still in the issue (\"${_w:0:80}\") — keep it: LIMIT: $_x $_w")
    done
    return 0
}

# _ireq_rmlim_block_v <var> <removed ids> — the check call's section of the
# removed limits, each with its words; empty when none was a limit.
_ireq_rmlim_block_v() {
    local -n _rb="$1"; _rb=""
    local _x _l=""
    for _x in $2; do
        [[ "${_IREQ_PREV_LIMS:-}" == *" $_x "* ]] && _l+="- $_x — ${_IREQ_PREV_TEXT[$_x]:-}"$'\n'
    done
    [[ -n "$_l" ]] || return 0
    _rb=$'\n'"REMOVED LIMITS (the list's writer says the issue no longer states them; if the issue still says one, write it back as a new LIMIT: line):"$'\n'"$_l"
}
