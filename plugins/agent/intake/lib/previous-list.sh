#!/usr/bin/env bash
# plugins/agent/intake/lib/previous-list.sh — intake's last list, and the limits
# a reply removes from it (#2460, #1608; ADR-070 §2, amended 2026-11-29).
#
# A limit the issue no longer states may go with REMOVED: <id> — <why>; one it
# still states may not. Three guards: the writer's removal is refused while the
# limit's words are in the issue; the check call is shown removed limits apart
# and must answer each, GONE: <id> — <how the issue changed> or STILL: <id>; a
# limit answered STILL is put back under its own id.
#
# Sourced library: inherits the caller's errexit. Uses _ireq_issue_norm_v and
# _ireq_in_norm (missing-quote.sh) at call time.

[[ -n "${_ZB_INTAKE_PREVLIST_LOADED:-}" ]] && return 0
_ZB_INTAKE_PREVLIST_LOADED=1

# _ireq_prev_load <json> — the last run's list (read from its records):
# _IREQ_PREV_IDS (every id), _IREQ_PREV_REMOVED (ids removed in any run),
# _IREQ_PREV_TEXT[id], _IREQ_PREV_REMOVED_JSON (to carry on), and
# _IREQ_PREV_SHOWN, the list as the calls are shown it.
_ireq_prev_load() {
    _IREQ_PREV_IDS="" _IREQ_PREV_REMOVED="" _IREQ_PREV_SHOWN="" _IREQ_PREV_REMOVED_JSON="[]" _IREQ_PREV_REMOVED_LINES="" _IREQ_PREV_LIMS=" "
    declare -gA _IREQ_PREV_TEXT=()
    [[ -n "${1:-}" ]] || return 0
    local kind id text why removed=""
    while IFS=$'\x1f' read -r kind id text why; do
        case "$kind" in
            A)  _IREQ_PREV_IDS+="$id "; _IREQ_PREV_TEXT[$id]="$text"
                local _pl=REQUIREMENT; [[ "$why" == L ]] && { _pl=LIMIT; _IREQ_PREV_LIMS+="$id "; }
                _IREQ_PREV_SHOWN+="$_pl: $id $text"$'\n' ;;
            R)  _IREQ_PREV_REMOVED+="$id "; removed+="- $id — $text (removed: $why)"$'\n' ;;
            J)  _IREQ_PREV_REMOVED_JSON="$id" ;;
        esac
    done < <(jq -r '(.requirements[]? | "A\u001f\(.id)\u001f\(.text | gsub("[[:cntrl:]]"; " "))\u001f\(if .limit == true then "L" else "" end)"),
                    (.removed[]? | "R\u001f\(.id)\u001f\(.text | gsub("[[:cntrl:]]"; " "))\u001f\(.reason // "" | gsub("[[:cntrl:]]"; " "))"),
                    "J\u001f\([.removed[]?] | tojson)"' <<< "$1" 2>/dev/null)
    _IREQ_PREV_REMOVED_LINES="$removed"
    [[ -n "$removed" ]] && _IREQ_PREV_SHOWN+=$'\n'"IDS ALREADY REMOVED (never use them again):"$'\n'"$removed"
    return 0
}

# _ireq_rmlim_route <label> <issue> <reply> <this answer's limit ids> — in _ireq_call_parsed: sorts this
# reply's REMOVED ids into _lr (limits) and _rr (requirements), the caller's. A
# removed id is a limit's if it is one now, or was one, under an RQ id, in the
# last list: a limit the issue no longer states is gone from this answer. Then
# the writer's removals are held to the issue; the check removes a limit or
# leaves it (check.sh).
_ireq_rmlim_route() {
    local _x
    for _x in ${_IREQ_RM_IDS[@]+"${_IREQ_RM_IDS[@]}"}; do
        if [[ "$4" == *" $_x "* ]] || _ireq_rmlim_was "$_x"; then _lr+="$_x "; else _rr+="$_x "; fi
    done
    [[ "$1" == REQUIREMENT ]] && _ireq_rmlim_refuse "$_lr" "$2"
    return 0
}

# _ireq_rmlim_was <id> — rc 0 when <id> was a limit, under an RQ id, in the last list.
_ireq_rmlim_was() { [[ "${_IREQ_PREV_LIMS:-}" == *" $1 "* ]]; }

# _ireq_rmlim_refuse <ids removed as limits> <issue text> — for each old limit
# whose words are still in the issue, a refusal in _IREQ_FORM naming it. The
# issue is made ready once a call, in the caller's _ni.
_ireq_rmlim_refuse() {
    local _x _w
    for _x in $1; do
        _ireq_rmlim_was "$_x" || continue
        _w="${_IREQ_PREV_TEXT[$_x]:-}"
        [[ -n "$_w" ]] || continue
        [[ -n "${_ni:-}" ]] || _ireq_issue_norm_v _ni "$2"
        _ireq_in_norm "$_w" "$_ni" \
            && _IREQ_FORM+=("$_x is still in the issue (\"${_w:0:80}\") — keep it: LIMIT: $_x $_w")
    done
    return 0
}
