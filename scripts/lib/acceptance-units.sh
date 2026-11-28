#!/usr/bin/env bash
# scripts/lib/acceptance-units.sh — design's acceptance block, read by the one
# reader of model-written text (#2647, ADR-072 §3, ADR-069 §1).
#
# The block is joined by zb_reply_join_v (scripts/lib/reply-units.sh) like any
# reply: a SPEC's words that wrap, a part on its own line, a `KEY:` list. Each
# unit is then read with its formatting set aside (a bullet, a number, bold,
# code marks) for what it is: a SPEC and its parts, a WIRING list, an old
# TESTFILES list (skipped), or prose (passed over). Before, the block's own
# line walker glued the paths under a bare `WIRING:` onto the SPEC above.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_ACCEPTANCE_UNITS_LOADED:-}" ]] && return 0
_ZBUILD_ACCEPTANCE_UNITS_LOADED=1
# shellcheck source=./reply-units.sh
source "${BASH_SOURCE[0]%/*}/reply-units.sh"

# A unit's formatting before its head: spaces, a quote mark, a bullet or a
# number, then bold or code marks. Group 1 is the rest.
_ACC_U_LEAD='^[[:space:]>]*([-*+][[:space:]]+|[0-9]+[.)][[:space:]]+)?[*_`]*(.*)$'
# A head with its marks set aside: <word>, its marks, the colon, its marks.
_ACC_U_MARKS='[*_`]*'

# _acc_u_label_split_v <text-var> <covers-var> <evidence-var> <words> — <words>
# without its `covers:` and `evidence:` (either case, `(covers: …)` too), and
# the ids it covers, set apart from any backticks, commas, full stops and
# brackets around them.
_acc_u_label_split_v() {
    local -n _aut="$1" _auc="$2" _aue="$3"; local w="$4" lc ci=-1 ei=-1 pre cs="" es=""
    _aut="$w"; _auc=""; _aue=""
    lc="${w,,}"
    [[ "$lc" == *"covers:"* ]] && { pre="${lc%%covers:*}"; ci=${#pre}; }
    [[ "$lc" == *"evidence:"* ]] && { pre="${lc%%evidence:*}"; ei=${#pre}; }
    # Each label's words run to the other label, or to the end.
    if (( ci >= 0 )); then
        if (( ei > ci )); then cs="${w:ci+7:ei-ci-7}"; else cs="${w:ci+7}"; fi
    fi
    if (( ei >= 0 )); then
        if (( ci > ei )); then es="${w:ei+9:ci-ei-9}"; else es="${w:ei+9}"; fi
        es="${es#"${es%%[![:space:]]*}"}"; es="${es%"${es##*[![:space:](]}"}"
    fi
    local first=-1
    (( ci >= 0 )) && first=$ci
    (( ei >= 0 && ( first < 0 || ei < first ) )) && first=$ei
    (( first >= 0 )) && w="${w:0:first}"
    w="${w%"${w##*[![:space:](]}"}"
    if [[ -n "$cs" ]]; then
        cs="${cs//[\`,.;()\[\]]/ }"
        local -a _ids=(); read -ra _ids <<< "$cs"; cs="${_ids[*]:-}"
    fi
    _aut="$w"; _auc="$cs"; _aue="$es"
}

# acceptance_units_v <array> <text> — the first ```acceptance block of <text>,
# one entry per unit, "<kind><US><payload>":
#   S  a SPEC, "<id>[<tag>]: <words>[ covers: <ids>][ evidence: <…>]", its parts
#      after it, each "<Part>: <words>" after a unit separator
#   R  a REMOVED line, or an old `SPEC:` one, as written
#   W  a WIRING path, "none", or nothing (a `WIRING:` with no path)
#   B  a head shaped like an id that is not one (a lowercase id, a bad tag)
# rc 1: the text has no acceptance block.
acceptance_units_v() {
    local -n _auo="$1"; local text="${2:-}" l t in=0 raw="" found=0
    _auo=()
    while IFS= read -r l || [[ -n "$l" ]]; do
        t="${l%$'\r'}"; t="${t#"${t%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"
        if (( ! in )); then [[ "$t" == '```acceptance' ]] && { in=1; found=1; }; continue; fi
        [[ "$t" == '```' ]] && break
        raw+="${l%$'\r'}"$'\n'
    done <<< "$text"
    (( found )) || return 1
    local joined; zb_reply_join_v joined "$raw"
    local head="" cov="" ev="" parts="" skip=0 rem=-1 u w k id tag rest txt c e
    _acc_u_flush() {
        [[ -n "$head" ]] || return 0
        _auo+=("S"$'\x1f'"${head}${cov:+ covers: $cov}${ev:+ evidence: $ev}${parts}")
        head=""; cov=""; ev=""; parts=""
    }
    while IFS= read -r u; do
        [[ "$u" =~ $_ACC_U_LEAD ]] && w="${BASH_REMATCH[2]}" || w="$u"
        w="${w%"${w##*[![:space:]]}"}"
        [[ -n "$w" ]] || continue
        [[ "$w" =~ ^(Given|When|Then|And|Cleanup)${_ACC_U_MARKS}[[:space:]]*: ]] || rem=-1
        if [[ "$w" =~ ^WIRING${_ACC_U_MARKS}:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]; then
            _acc_u_flush; skip=0
            rest="${BASH_REMATCH[1]//\`/}"
            local -a _ps=(); read -ra _ps <<< "$rest"
            [[ ${#_ps[@]} -gt 0 ]] || { _auo+=("W"$'\x1f'); continue; }
            for c in "${_ps[@]}"; do
                [[ "$c" == "-" || "$c" == /* || "/$c/" == *"/../"* ]] && continue
                _auo+=("W"$'\x1f'"$c")
            done
            continue
        fi
        (( skip )) && continue
        if [[ "$w" =~ ^TESTFILES${_ACC_U_MARKS}: ]]; then _acc_u_flush; skip=1; continue; fi
        if [[ "$w" =~ ^(REMOVED|SPEC)${_ACC_U_MARKS}:(.*)$ ]]; then
            _acc_u_flush; _auo+=("R"$'\x1f'"${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"); rem=$(( ${#_auo[@]} - 1 )); continue
        fi
        if [[ "$w" =~ ^(${_ACCEPTANCE_ID_ERE})(\[([a-z-]+)\])?${_ACC_U_MARKS}:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]; then
            _acc_u_flush
            id="${BASH_REMATCH[1]}"; tag="${BASH_REMATCH[2]}"; rest="${BASH_REMATCH[4]}"
            _acc_u_label_split_v txt c e "$rest"
            head="${id}${tag}: ${txt}"; cov="$c"; ev="$e"
            continue
        fi
        if [[ "$w" =~ ^([A-Za-z][A-Za-z0-9_]*-[0-9]+)(\[[A-Za-z-]+\])?${_ACC_U_MARKS}: ]]; then
            _acc_u_flush; _auo+=("B"$'\x1f'"${BASH_REMATCH[1]}"); continue
        fi
        if [[ "$w" =~ ^(Given|When|Then|And|Cleanup)${_ACC_U_MARKS}[[:space:]]*:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]; then
            k="${BASH_REMATCH[1]}"; rest="${BASH_REMATCH[2]}"
            _acc_u_label_split_v txt c e "$rest"
            if [[ -n "$head" ]]; then
                parts+=$'\x1f'"${k}: ${txt}"
                [[ -n "$c" ]] && cov="${cov:+$cov }$c"
                [[ -n "$e" ]] && ev="${ev:+$ev }$e"
            elif (( rem >= 0 )); then
                # A part under a REMOVED line is that line's, for the check to refuse.
                _auo[rem]+=$'\x1f'"${k}: ${txt}"
            else
                _auo+=("S"$'\x1f'"${k}: ${txt}")
            fi
            continue
        fi
        # A covers: or evidence: line of its own, under a SPEC.
        if [[ -n "$head" && "${w,,}" =~ ^\(?(covers|evidence): ]]; then
            _acc_u_label_split_v txt c e "$w"
            [[ -n "$c" ]] && cov="${cov:+$cov }$c"
            [[ -n "$e" ]] && ev="${ev:+$ev }$e"
            continue
        fi
        # Any other label, or prose: not the SPEC's.
        _acc_u_flush
    done <<< "$joined"
    _acc_u_flush
    unset -f _acc_u_flush
    return 0
}
