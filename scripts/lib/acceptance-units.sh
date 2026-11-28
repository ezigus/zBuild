#!/usr/bin/env bash
# scripts/lib/acceptance-units.sh — design's acceptance block, read by the one
# reader of model-written text (#2647, ADR-072 §3, ADR-069 §1).
#
# The block is joined by zb_reply_join_v (scripts/lib/reply-units.sh) like any
# reply, after one step of its own: a SPEC's head and each part on its own line
# start a unit here (a blank line is put before them), so the shared rules of
# every other stage stay as they are. Each unit is then read with its
# formatting set aside (a bullet, a number, bold, code marks) for what it is: a
# SPEC and its parts, a WIRING list, an old TESTFILES list (skipped), a REMOVED
# line. Only those end a SPEC; any other line inside one is its words. Before,
# the block's own line walker glued the paths under a bare `WIRING:` onto the
# SPEC above.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_ACCEPTANCE_UNITS_LOADED:-}" ]] && return 0
_ZBUILD_ACCEPTANCE_UNITS_LOADED=1
# shellcheck source=./reply-units.sh
source "${BASH_SOURCE[0]%/*}/reply-units.sh"

# A unit's formatting before its head: spaces, a quote mark, a bullet or a
# number, then bold or code marks. Group 2 is the rest.
_ACC_U_LEAD='^[[:space:]>]*([-*+][[:space:]]+|[0-9]+[.)][[:space:]]+)?[*_`]*(.*)$'
_ACC_U_MARKS='[*_`]*'
# A line that starts a unit of the block: a SPEC's head (an id in any case, so
# a bad one is still a head of its own) or a part.
_ACC_U_START='^([A-Za-z][A-Za-z0-9_]*-[0-9]+(\[[A-Za-z0-9-]+\])?[*_`]*:|(Given|When|Then|And|Cleanup)[*_`]*[[:space:]]*:)'

# acceptance_file_text_v <var> <file> — <file>'s text, line by line, so a NUL
# byte hides nothing after it. rc 1: no such file.
acceptance_file_text_v() {
    local -n _aft="$1"; local _l
    _aft=""
    [[ -f "${2:-}" ]] || return 1
    while IFS= read -r _l || [[ -n "$_l" ]]; do _aft+="$_l"$'\n'; done 2>/dev/null < "$2"
    return 0
}

# _acc_u_at_v <var> <lowercased text, with a space before it> <label> — the
# position in the text (without that space) of the first <label> that is a word
# of its own: after a space or a bracket, never the end of a word (discovers:).
# -1 when none.
_acc_u_at_v() {
    local -n _aap="$1"; local s="$2" lab="$3" off=0 pre
    _aap=-1
    while [[ "$s" == *"$lab"* ]]; do
        pre="${s%%"$lab"*}"
        if [[ "${pre: -1}" == [[:space:]\(] ]]; then _aap=$(( off + ${#pre} - 1 )); return 0; fi
        off=$(( off + ${#pre} + ${#lab} )); s="${s:${#pre}+${#lab}}"
    done
    return 0
}

# _acc_u_label_split_v <text-var> <covers-var> <evidence-var> <words> <with-evidence>
# — <words> without its `covers:` (either case, `(covers: …)` too) and, when
# <with-evidence> is 1 (a [done] SPEC), its `evidence:`. The ids it covers are
# set apart from any backticks, commas, full stops and brackets around them.
_acc_u_label_split_v() {
    local -n _aut="$1" _auc="$2" _aue="$3"; local w="$4" withev="${5:-0}" lc ci=-1 ei=-1 cs="" es=""
    _aut="$w"; _auc=""; _aue=""
    lc=" ${w,,}"
    _acc_u_at_v ci "$lc" "covers:"
    (( withev )) && _acc_u_at_v ei "$lc" "evidence:"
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
    if (( first >= 0 )); then
        w="${w:0:first}"
        w="${w%"${w##*[![:space:](]}"}"
    fi
    if [[ -n "$cs" ]]; then
        cs="${cs//[\`,.;()\[\]]/ }"
        local -a _ids=(); read -ra _ids <<< "$cs"; cs="${_ids[*]:-}"
    fi
    _aut="$w"; _auc="$cs"; _aue="$es"
}

# The last text read and its units: a design's block is read by many checks of
# one try, so the same text is read once (a subshell inherits what its shell
# read).
_ACC_U_MEMO_TEXT=$'\x01'
_ACC_U_MEMO=()
_ACC_U_MEMO_FOUND=0

# acceptance_units_v <array> <text> — the first ```acceptance block of <text>,
# one entry per unit, "<kind><US><payload>":
#   S  a SPEC, "<id>[<tag>]: <words>[ covers: <ids>][ evidence: <…>]", its parts
#      after it, each "<Part>: <words>" after a unit separator
#   R  a REMOVED line, or an old `SPEC:` one, as written, its parts after it
#   W  a WIRING path or "none"; an empty W says a WIRING list is there, even
#      when every path in it is refused (an absolute path, a `..`)
#   B  a head shaped like an id that is not one (a lowercase id, a bad tag)
# A fence starts at the line's start; only trailing spaces and a CR are aside.
# rc 1: the text has no acceptance block.
acceptance_units_v() {
    local -n _auo="$1"; local text="${2:-}"
    if [[ "$text" == "$_ACC_U_MEMO_TEXT" ]]; then
        _auo=(${_ACC_U_MEMO[@]+"${_ACC_U_MEMO[@]}"})
        (( _ACC_U_MEMO_FOUND ))
        return
    fi
    local l t in=0 raw="" found=0 p
    _auo=()
    while IFS= read -r l || [[ -n "$l" ]]; do
        t="${l%$'\r'}"; t="${t%"${t##*[![:space:]]}"}"
        if (( ! in )); then [[ "$t" == '```acceptance' ]] && { in=1; found=1; }; continue; fi
        [[ "$t" == '```' ]] && break
        l="${l%$'\r'}"
        [[ "$l" =~ $_ACC_U_LEAD ]] && p="${BASH_REMATCH[2]}" || p="$l"
        [[ "$p" =~ $_ACC_U_START ]] && raw+=$'\n'
        raw+="$l"$'\n'
    done <<< "$text"
    _ACC_U_MEMO_TEXT="$text"; _ACC_U_MEMO=(); _ACC_U_MEMO_FOUND="$found"
    (( found )) || return 1
    local joined; zb_reply_join_v joined "$raw"
    local head="" cov="" ev="" parts="" done_=0 skip=0 tgt="" u w k id tag rest txt c e
    while IFS= read -r u; do
        u="${u#"${u%%[![:space:]]*}"}"; u="${u%"${u##*[![:space:]]}"}"
        [[ -n "$u" ]] || continue
        [[ "$u" =~ $_ACC_U_LEAD ]] && w="${BASH_REMATCH[2]}" || w="$u"
        if [[ "$w" =~ ^WIRING${_ACC_U_MARKS}:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]; then
            _acc_u_flush_into _auo; skip=0
            rest="${BASH_REMATCH[1]//\`/}"
            _auo+=("W"$'\x1f')
            local -a _ps=(); read -ra _ps <<< "$rest"
            for c in ${_ps[@]+"${_ps[@]}"}; do
                [[ "$c" == "-" || "$c" == /* || "/$c/" == *"/../"* ]] && continue
                _auo+=("W"$'\x1f'"$c")
            done
            continue
        fi
        (( skip )) && continue
        if [[ "$w" =~ ^TESTFILES${_ACC_U_MARKS}: ]]; then _acc_u_flush_into _auo; skip=1; continue; fi
        if [[ "$w" =~ ^(REMOVED|SPEC)${_ACC_U_MARKS}:(.*)$ ]]; then
            _acc_u_flush_into _auo; _auo+=("R"$'\x1f'"${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"); tgt=R; continue
        fi
        if [[ "$w" =~ ^(${_ACCEPTANCE_ID_ERE})(\[([a-z-]+)\])?${_ACC_U_MARKS}:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]; then
            _acc_u_flush_into _auo
            id="${BASH_REMATCH[1]}"; tag="${BASH_REMATCH[2]}"; rest="${BASH_REMATCH[4]}"
            [[ "${BASH_REMATCH[3]}" == "done" || "${BASH_REMATCH[3]}" == "guard" ]] && done_=1
            _acc_u_label_split_v txt c e "$rest" "$done_"
            head="${id}${tag}: ${txt}"; cov="$c"; ev="$e"; tgt=S
            continue
        fi
        if [[ "$w" =~ ^([A-Za-z][A-Za-z0-9_]*-[0-9]+)(\[[A-Za-z0-9-]+\])?${_ACC_U_MARKS}: ]]; then
            _acc_u_flush_into _auo; _auo+=("B"$'\x1f'"${BASH_REMATCH[1]}"); continue
        fi
        if [[ "$w" =~ ^(Given|When|Then|And|Cleanup)${_ACC_U_MARKS}[[:space:]]*:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]; then
            k="${BASH_REMATCH[1]}"; rest="${BASH_REMATCH[2]}"
            _acc_u_label_split_v txt c e "$rest" "$done_"
            if [[ "$tgt" == S ]]; then
                parts+=$'\x1f'"${k}: ${txt}"
                [[ -n "$c" ]] && cov="${cov:+$cov }$c"
                [[ -n "$e" ]] && ev="${ev:+$ev }$e"
            elif [[ "$tgt" == R ]]; then
                # A part under a REMOVED line is that line's, for the check to refuse.
                _auo[-1]+=$'\x1f'"${k}: ${txt}"
            else
                _auo+=("S"$'\x1f'"${k}: ${txt}")
            fi
            continue
        fi
        [[ "$tgt" == S ]] || continue
        # Inside a SPEC: a covers: or evidence: line of its own, a list under a
        # part, wrapped words. A label line (NOTE:) is set aside; it ends nothing.
        if [[ "${w,,}" =~ ^\(?(covers|evidence): ]]; then
            _acc_u_label_split_v txt c e "$w" "$done_"
            [[ -n "$c" ]] && cov="${cov:+$cov }$c"
            [[ -n "$e" ]] && ev="${ev:+$ev }$e"
            [[ -n "$c$e" ]] && continue
        fi
        [[ "$w" =~ ^[A-Z][A-Z0-9_]*${_ACC_U_MARKS}: ]] && continue
        if [[ -n "$parts" ]]; then parts+=" $u"; else head+=" $u"; fi
    done <<< "$joined"
    _acc_u_flush_into _auo
    _ACC_U_MEMO=(${_auo[@]+"${_auo[@]}"})
    return 0
}

# _acc_u_flush_into <array> — acceptance_units_v's SPEC in hand, read through its
# locals (head, cov, ev, parts), onto <array>, and the SPEC cleared.
_acc_u_flush_into() {
    local -n _afo="$1"
    [[ -n "$head" ]] && _afo+=("S"$'\x1f'"${head}${cov:+ covers: $cov}${ev:+ evidence: $ev}${parts}")
    head=""; cov=""; ev=""; parts=""; done_=0; tgt=""
    return 0
}
