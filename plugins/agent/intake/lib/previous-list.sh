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

# _ireq_prev_load <json> — the last run's list, from its requirements.json:
# _IREQ_PREV_IDS (every id), _IREQ_PREV_REMOVED (ids removed in any run),
# _IREQ_PREV_TEXT[id], _IREQ_PREV_REMOVED_JSON (to carry on), and
# _IREQ_PREV_SHOWN, the list as the calls are shown it. #2462: an old position
# id (R-1), or one from before the prefix (#2482), is shown without it, so the
# requirement gets an id of the new form.
# #2678: each old LM limit id and the RQ id it was renamed to (_ireq_prev_load).
declare -gA _IREQ_RENAMED=()
_ireq_prev_load() {
    declare -gA _IREQ_RENAMED=()
    _IREQ_PREV_IDS="" _IREQ_PREV_REMOVED="" _IREQ_PREV_SHOWN="" _IREQ_PREV_REMOVED_JSON="[]" _IREQ_PREV_REMOVED_LINES="" _IREQ_PREV_LIMS=" "
    declare -gA _IREQ_PREV_TEXT=()
    [[ -n "${1:-}" ]] || return 0
    local kind id text why removed="" _lmq=""
    while IFS=$'\x1f' read -r kind id text why; do
        # #2678: a limit under an old LM id (#2603) is renamed below.
        [[ "$kind" == A && "$why" == L ]] && zb_id_new_form "$id" "${_IREQ_OLD_LX:-LM}" && { _lmq+="$id"$'\x1f'"$text"$'\n'; continue; }
        case "$kind" in
            A)  _IREQ_PREV_IDS+="$id "; _IREQ_PREV_TEXT[$id]="$text"
                local _pl=REQUIREMENT; [[ "$why" == L ]] && { _pl=LIMIT; _IREQ_PREV_LIMS+="$id "; }
                if zb_id_new_form "$id" "$_IREQ_PX"; then _IREQ_PREV_SHOWN+="$_pl: $id $text"$'\n'
                else _IREQ_PREV_SHOWN+="$_pl: $text"$'\n'; fi ;;
            R)  _IREQ_PREV_REMOVED+="$id "; removed+="- $id — $text (removed: $why)"$'\n' ;;
            J)  _IREQ_PREV_REMOVED_JSON="$id" ;;
        esac
    done < <(jq -r '(.requirements[]? | "A\u001f\(.id)\u001f\(.text | gsub("[[:cntrl:]]"; " "))\u001f\(if .limit == true then "L" else "" end)"),
                    (.removed[]? | "R\u001f\(.id)\u001f\(.text | gsub("[[:cntrl:]]"; " "))\u001f\(.reason // "" | gsub("[[:cntrl:]]"; " "))"),
                    "J\u001f\([.removed[]?] | tojson)"' <<< "$1" 2>/dev/null)
    # #2678 (ADR-070 §1): each old LM limit is given an RQ id now — its code,
    # the next number — so from here on it is any limit; its LM id is
    # recorded as removed, so it stays taken.
    local _c _n _x _new _rj=""
    while IFS=$'\x1f' read -r id text; do
        [[ -n "$id" ]] || continue
        _c="${id#"${_IREQ_OLD_LX:-LM}"}"; _c="${_c%-*}"; _n=0
        for _x in $_IREQ_PREV_IDS $_IREQ_PREV_REMOVED; do
            [[ "$_x" =~ ^${_IREQ_PX}${_c}-([0-9]+)$ ]] && (( 10#${BASH_REMATCH[1]} > _n )) && _n=$(( 10#${BASH_REMATCH[1]} ))
        done
        _new="${_IREQ_PX}${_c}-$(( _n + 1 ))"
        _IREQ_PREV_IDS+="$_new "; _IREQ_PREV_TEXT[$_new]="$text"; _IREQ_PREV_LIMS+="$_new "; _IREQ_RENAMED[$id]="$_new"
        _IREQ_PREV_SHOWN+="LIMIT: $_new $text"$'\n'
        _IREQ_PREV_REMOVED+="$id "; _IREQ_PREV_TEXT[$id]="$text"
        removed+="- $id — $text (removed: renumbered as $_new)"$'\n'
        _rj+="$id"$'\x1f'"$text"$'\x1f'"renumbered as $_new"$'\n'
    done <<< "$_lmq"
    [[ -n "$_rj" ]] && _IREQ_PREV_REMOVED_JSON="$(jq -c --arg r "$_rj" '. + ($r | split("\n") | map(select(length > 0) | split("\u001f") | {id: .[0], text: .[1], reason: .[2]}))' <<< "$_IREQ_PREV_REMOVED_JSON")"
    _IREQ_PREV_REMOVED_LINES="$removed"
    [[ -n "$removed" ]] && _IREQ_PREV_SHOWN+=$'\n'"IDS ALREADY REMOVED (never use them again):"$'\n'"$removed"
    return 0
}

# _ireq_rmlim_route <label> <issue> <reply> <this answer's limit ids> — in _ireq_call_parsed: sorts this
# reply's REMOVED ids into _lr (limits) and _rr (requirements), the caller's. A
# removed id is a limit's if it is one now, or was one, under an RQ id, in the
# last list: a limit the issue no longer states is gone from this answer. Then
# the writer's removals are held to the issue, and the check's answers checked.
_ireq_rmlim_route() {
    local _x
    for _x in ${_IREQ_RM_IDS[@]+"${_IREQ_RM_IDS[@]}"}; do
        if [[ "$4" == *" $_x "* ]] || _ireq_rmlim_was "$_x"; then _lr+="$_x "; else _rr+="$_x "; fi
    done
    if [[ "$1" == REQUIREMENT ]]; then _ireq_rmlim_refuse "$_lr" "$2"
    else _ireq_rmlim_answers "$3"; fi
    return 0
}

# _ireq_rmlim_was <id> — rc 0 when <id> was a limit, under an RQ id, in the last list.
_ireq_rmlim_was() { [[ "${_IREQ_PREV_LIMS:-}" == *" $1 "* ]] && zb_id_new_form "$1" "$_IREQ_PX"; }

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

# _ireq_rmlim_block_v <var> <removed ids> — the check call's section of the
# limits the writer removed, each with its words and the answer it needs; empty
# when none was. Sets _IREQ_RMLIM_ASKED, the ids the check must answer.
_ireq_rmlim_block_v() {
    local -n _rb="$1"; _rb=""; _IREQ_RMLIM_ASKED=""
    local _x _l=""
    for _x in $2; do
        _ireq_rmlim_was "$_x" || continue
        [[ " $_IREQ_RMLIM_ASKED" == *" $_x "* ]] && continue   # removed twice, asked once
        _l+="- $_x — ${_IREQ_PREV_TEXT[$_x]:-}"$'\n'; _IREQ_RMLIM_ASKED+="$_x "
    done
    [[ -n "$_l" ]] || return 0
    _rb=$'\n'"REMOVED LIMITS (the list's writer says the issue no longer states them). Answer each with one line: GONE: <id> — <how the issue changed>, when the issue no longer states it; or STILL: <id>, when it still does, and it is kept:"$'\n'"$_l"
}

# _ireq_rmlim_answers <check reply> — each limit in _IREQ_RMLIM_ASKED needs a
# GONE or STILL line, read as the reply's other labels are (bullet, bold and a
# closing full stop aside); one without is refused in _IREQ_FORM. The STILL ids go in
# _IREQ_RMLIM_STILL, for _ireq_rmlim_restore.
_ireq_rmlim_answers() {
    _IREQ_RMLIM_STILL=""
    local _x _line _gone=" " _still=" " _re='^(GONE|STILL):[[:space:]]*([A-Za-z][A-Za-z0-9_]*-[0-9]+)\.?([[:space:]]*(—|–|-|:)[[:space:]]*(.*[^[:space:]]))?[[:space:]]*$'
    while IFS= read -r _line; do
        zb_reply_label_line_v _line "$_line" 'GONE|STILL'
        [[ "$_line" =~ $_re ]] || continue
        if [[ "${BASH_REMATCH[1]}" == STILL ]]; then _still+="${BASH_REMATCH[2]} "
        elif [[ -n "${BASH_REMATCH[5]}" ]]; then _gone+="${BASH_REMATCH[2]} "
        else _IREQ_FORM+=("the GONE: line for ${BASH_REMATCH[2]} does not say how the issue changed — GONE: ${BASH_REMATCH[2]} — <how the issue changed>"); fi
    done <<< "$1"
    for _x in ${_IREQ_RMLIM_ASKED:-}; do
        if [[ "$_still" == *" $_x "* ]]; then _IREQ_RMLIM_STILL+="$_x "
        elif [[ "$_gone" != *" $_x "* ]]; then
            _IREQ_FORM+=("the removed limit $_x is not answered — GONE: $_x — <how the issue changed>, or STILL: $_x")
        fi
    done
    return 0
}

# _ireq_rmlim_restore — in the list builder: a limit the check answered STILL
# goes back in the caller's list (ids, texts, _lims) under its own id, and out
# of the removed ones (rm_ids, rm_why); once, and not when the list already has
# its words as a limit under another id.
_ireq_rmlim_restore() {
    local _x i _t _have
    for _x in ${_IREQ_RMLIM_STILL:-}; do
        _t="${_IREQ_PREV_TEXT[$_x]:-}"; _have=""
        for i in "${!ids[@]}"; do [[ "${ids[i]}" == "$_x" || ( "${texts[i]}" == "$_t" && "$_lims" == *" ${ids[i]} "* ) ]] && _have=1; done
        [[ -n "$_have" ]] && continue
        ids+=("$_x"); texts+=("${_IREQ_PREV_TEXT[$_x]:-}"); _lims+=" $_x "
        for i in "${!rm_ids[@]}"; do [[ "${rm_ids[i]}" == "$_x" ]] && unset 'rm_ids[i]' 'rm_why[i]'; done
    done
    rm_ids=("${rm_ids[@]+"${rm_ids[@]}"}"); rm_why=("${rm_why[@]+"${rm_why[@]}"}")
    return 0
}
