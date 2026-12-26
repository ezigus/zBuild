#!/usr/bin/env bash
# plugins/agent/test-author/lib/unasked.sh — the checks in test-author's test
# files that carry no SPEC's tag, found by script (#2629, ADR-069 §3): its
# validator (reply.sh, _ta_check) is shown them, and says whether a SPEC or a
# design step asks for each (#2678: in the record form).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TA_UNASKED_LOADED:-}" ]] && return 0
_ZBUILD_TA_UNASKED_LOADED=1
# shellcheck source=../../../../scripts/lib/digest.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/digest.sh"
# shellcheck source=../../../../scripts/lib/stage-readers.sh
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"
zb_reader_load design-part
# shellcheck source=../../../../scripts/lib/trace.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh"

# How many lines one call judges.
_TA_UNASKED_CHUNK=30
_TA_UNASKED_WHAT="the check that each untagged assertion traces to a SPEC or a step of the plan"

# _ta_unasked_untag_v <var> <text> [any] — <text> without its tags of this
# contract (_TA_UQ_IDS " a b ", and the issue in _TA_UQ_ISSUE) — with [any],
# without any tag-shaped text, as the stale-tag step takes one off — its
# spaces squeezed.
_ta_unasked_untag_v() {
    local -n _tuu="$1"; local _t="$2" _out="" _c _w _m
    while [[ "$_t" =~ \[([^][]*)\] ]]; do
        _c="${BASH_REMATCH[1]}"; _m="${BASH_REMATCH[0]}"; _out+="${_t%%"$_m"*}"
        _t="${_t#*"$_m"}"
        [[ -n "$_TA_UQ_ISSUE" && "$_c" == "#$_TA_UQ_ISSUE/"* ]] && _c="${_c#"#$_TA_UQ_ISSUE/"}"
        if [[ -n "${3:-}" ]]; then
            [[ "$_c" =~ ^(#[0-9]+/)?(${_ACCEPTANCE_ID_ERE})$ ]] || _out+="$_m"
        else
            [[ "$_TA_UQ_IDS" == *" $_c "* ]] || _out+="$_m"
        fi
    done
    _out+="$_t"
    read -ra _w <<< "$_out"; _tuu="${_w[*]}"
}

# _ta_unasked_is_check <line> — rc 0 when the line reads as a check.
_ta_unasked_is_check() {
    local l="$1"
    [[ "$l" =~ ^[[:space:]]*(#|//) ]] && return 1
    [[ "$l" =~ (^|[^A-Za-z0-9_\$])(assert|refute)[A-Za-z0-9_]*([[:space:]\(]|$) ]] && return 0
    [[ "$l" =~ (^|[^A-Za-z0-9_\$])expect[[:space:]]*\( ]] && return 0
    [[ "$l" =~ (^|[\;\&\|\{[:space:]])expect[[:space:]]+[^=[:space:]] ]] && return 0
    [[ "$l" == *✓* || "$l" == *✗* ]]
}

# _ta_unasked_lines_v <array> <design> <repo> — "<file> line <n>: <text>" for
# each line this branch added to a test file that reads as a check and carries
# no tag of this contract, files in order.
_ta_unasked_lines_v() {
    local -n _tul="$1"; local design="$2" repo="$3" id tf i n l u
    local -a w=()
    _tul=()
    _TA_UQ_IDS=" "; _TA_UQ_ISSUE="${ZBUILD_ISSUE:-}"
    while IFS= read -r id; do [[ -n "$id" ]] && _TA_UQ_IDS+="$id "; done \
        < <(acceptance_list_spec_ids "$design" 2>/dev/null || true)
    [[ "$_TA_UQ_IDS" != " " ]] || return 0
    [[ "$_TA_UQ_ISSUE" =~ ^[1-9][0-9]*$ ]] || _TA_UQ_ISSUE=""
    local -A _tsl=() _trm=() _gone=()
    # The diff the stale-tag step read, when it read this repository's.
    if [[ "${_TA_BRANCH_LINES_REPO:-}" == "$repo" ]]; then
        for tf in "${!_TA_BRANCH_LINES[@]}"; do _tsl[$tf]="${_TA_BRANCH_LINES[$tf]}"; done
        for tf in "${!_TA_BRANCH_REMOVED[@]}"; do _trm[$tf]="${_TA_BRANCH_REMOVED[$tf]}"; done
    else
        zb_test_folder_branch_lines_v _tsl "$repo" _trm
    fi
    local -a order=() _tu_fl=() rm=()
    for tf in "${!_tsl[@]}"; do
        i=${#order[@]}
        while (( i > 0 )) && [[ "${order[i-1]}" > "$tf" ]]; do order[i]="${order[i-1]}"; i=$((i - 1)); done
        order[i]="$tf"
    done
    for tf in ${order[@]+"${order[@]}"}; do
        [[ -f "$repo/$tf" ]] || continue
        _gone=()
        IFS=$'\x1e' read -ra rm <<< "${_trm[$tf]:-}"
        for l in ${rm[@]+"${rm[@]}"}; do _ta_unasked_untag_v u "$l" any; u="${u//[[:space:]]/}"; [[ -n "$u" ]] && _gone[$u]=1; done
        mapfile -t _tu_fl < "$repo/$tf"
        for (( n = 1; n <= ${#_tu_fl[@]}; n++ )); do
            [[ "${_tsl[$tf]}" == all || " ${_tsl[$tf]} " == *" $n "* ]] || continue
            l="${_tu_fl[n-1]}"
            _ta_unasked_is_check "$l" || continue
            _ta_unasked_untag_v u "$l"
            read -ra w <<< "$l"
            [[ "$u" == "${w[*]}" ]] || continue       # it carries a tag: it names a SPEC
            # The default branch had it, tagged (spaces aside: a tag took one).
            [[ -n "${_gone[${u//[[:space:]]/}]+x}" ]] && continue
            l="${l#"${l%%[![:space:]]*}"}"
            _tul+=("$tf line $n: $l")
        done
    done
    return 0
}
