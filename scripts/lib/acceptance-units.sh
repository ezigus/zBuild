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
_ACC_U_BULLET='^[[:space:]>]*([-*+]|[0-9]+[.)])[[:space:]]'
_ACC_U_ITEM='^([-*+]|[0-9]+[.)])[[:space:]]+(.*)$'
# _acc_u_kind_v <var> <line> [<part-indent>] — what a block line is, by one rule (#2647):
#   S a SPEC's head: a good id, with a tag; or with none and no bullet
#   B a head shaped like an id that is not one: with a tag, or at the line's
#     very start (no indent, no bullet)
#   P a part (Given/When/Then/And/Cleanup); W WIRING, unless it is indented
#     deeper than <part-indent>, the open SPEC's last part (then it is that
#     part's words, an example); T an old TESTFILES list: the bare line at the
#     line's very start; R REMOVED
#   or empty: words (a line that only starts like an id, a bulleted item)
_acc_u_kind_v() {
    local -n _akk="$1"; local l="$2" pin="${3:--1}" w bul=0 ind=0 lt
    _akk=""
    [[ "$l" =~ ^[[:space:]] ]] && ind=1
    [[ "$l" =~ $_ACC_U_BULLET ]] && bul=1
    [[ "$l" =~ $_ACC_U_LEAD ]] && w="${BASH_REMATCH[2]}" || w="$l"
    lt="${l%"${l##*[![:space:]]}"}"
    if [[ "$w" =~ ^WIRING${_ACC_U_MARKS}: ]]; then
        local lead="${l%%[![:space:]]*}"
        (( pin >= 0 && ${#lead} > pin )) || _akk=W
    elif [[ "$lt" == 'TESTFILES:' ]]; then _akk=T
    elif [[ "$w" =~ ^(REMOVED|SPEC)${_ACC_U_MARKS}: ]]; then _akk=R
    elif [[ "$w" =~ ^(Given|When|Then|And|Cleanup)${_ACC_U_MARKS}[[:space:]]*: ]]; then _akk=P
    elif [[ "$w" =~ ^([A-Za-z][A-Za-z0-9_]*-[0-9]+)(\[([A-Za-z-]+)\])?${_ACC_U_MARKS}: ]]; then
        local id="${BASH_REMATCH[1]}" tagged=0
        [[ -n "${BASH_REMATCH[3]}" ]] && tagged=1
        if [[ "$id" =~ ^${_ACCEPTANCE_ID_ERE}$ ]]; then
            (( tagged || ! bul )) && _akk=S
        else
            (( tagged || ( ! ind && ! bul ) )) && _akk=B
        fi
    fi
    return 0
}

# _acc_u_path_v <var> <words> — a WIRING item's path: its first word, its
# bullet, marks and a trailing comma or full stop set aside; "none" in any
# case is none. Empty when the item is prose (more than one word, and the
# first is not a path).
_acc_u_path_v() {
    local -n _aup="$1"; local w="$2"
    _aup=""
    w="${w#"${w%%[![:space:]]*}"}"
    [[ "$w" =~ $_ACC_U_ITEM ]] && w="${BASH_REMATCH[2]}"
    w="${w//[*\`]/}"
    local -a _wd=(); read -ra _wd <<< "$w"
    [[ ${#_wd[@]} -gt 0 ]] || return 0
    local f="${_wd[0]}"
    [[ "$f" == *.. ]] || f="${f%[,.;:]}"
    if [[ "${f,,}" == none ]]; then _aup=none; return 0; fi
    # One word, or a path (a / or a file's extension) followed by its words.
    if [[ ${#_wd[@]} -eq 1 || "$f" == */* || "$f" == *.?* ]]; then _aup="$f"; fi
    return 0
}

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
    local -n _aut="$1" _auc="$2" _aue="$3"; local w="$4" withev="${5:-0}" strict="${6:-0}" lc ci=-1 ei=-1 cs="" es="" after=""
    _aut="$w"; _auc=""; _aue=""
    lc=" ${w,,}"
    _acc_u_at_v ci "$lc" "covers:"
    (( withev )) && _acc_u_at_v ei "$lc" "evidence:"
    if (( ci >= 0 )); then
        if (( ei > ci )); then cs="${w:ci+7:ei-ci-7}"; else cs="${w:ci+7}"; fi
        # `(covers: …)` ends at its bracket; the words after it stay.
        if (( ci > 0 )) && [[ "${w:ci-1:1}" == "(" && "$cs" == *")"* ]]; then
            after="${cs#*)}"; cs="${cs%%)*}"
        fi
    fi
    if (( ei >= 0 )); then
        if (( ci > ei )); then es="${w:ei+9:ci-ei-9}"; else es="${w:ei+9}"; fi
        es="${es#"${es%%[![:space:]]*}"}"; es="${es%"${es##*[![:space:]]}"}"
    fi
    if [[ -n "$cs" ]]; then
        cs="${cs//[\`,.;()\[\]]/ }"
        local -a _ids=(); read -ra _ids <<< "$cs"; cs="${_ids[*]:-}"
        # On a part's line, covers: is a label only when ids follow it.
        if (( strict )); then
            local _i; for _i in ${_ids[@]+"${_ids[@]}"}; do
                [[ "$_i" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || { cs=""; ci=-1; break; }
            done
        fi
    fi
    local first=-1
    (( ci >= 0 )) && first=$ci
    (( ei >= 0 && ( first < 0 || ei < first ) )) && first=$ei
    if (( first >= 0 )); then
        w="${w:0:first}"
        w="${w%"${w##*[![:space:](]}"}"
        w+="${after}"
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
    local l t in=0 raw="" found=0 kd inw=0 wi=0 pin=-1 lead ex=0 pl
    _auo=()
    while IFS= read -r l || [[ -n "$l" ]]; do
        t="${l%$'\r'}"; t="${t%"${t##*[![:space:]]}"}"
        if (( ! in )); then [[ "$t" == '```acceptance' ]] && { in=1; found=1; }; continue; fi
        [[ "$t" == '```' ]] && break
        l="${l%$'\r'}"
        _acc_u_kind_v kd "$l" "$pin"
        lead="${l%%[![:space:]]*}"
        # An example WIRING list inside a part is the part's words: its lines are
        # marked (a leading \x02, taken off after the join) so the shared reader
        # joins them onto the part rather than reading a KEY: list.
        [[ "$l" =~ $_ACC_U_LEAD ]] && pl="${BASH_REMATCH[2]}" || pl="$l"
        if [[ -z "$kd" && "$pl" =~ ^WIRING${_ACC_U_MARKS}: ]]; then ex=1; fi
        [[ -n "$kd" ]] && ex=0
        # A head starts a unit; so does a covers: or evidence: line of its own,
        # and each item of a WIRING list (a line indented deeper than the item
        # above it carries that item on).
        if [[ -n "$kd" ]] || [[ "${pl,,}" =~ ^\(?(covers|evidence): ]]; then raw+=$'\n'
        elif (( inw )) && [[ -n "${l//[[:space:]]/}" ]]; then
            if [[ "$l" =~ $_ACC_U_BULLET ]] || (( ${#lead} <= wi )); then raw+=$'\n'; wi=${#lead}; fi
        fi
        case "$kd" in W) inw=1; wi=${#lead}; pin=-1 ;; P) inw=0; pin=${#lead} ;; S|B|T|R) inw=0; pin=-1 ;; esac
        if (( ex )); then raw+="${lead}"$'\x02'"${l#"$lead"}"$'\n'
        elif [[ "$kd" == T ]]; then raw+=$'\x03'"$l"$'\n'
        else raw+="$l"$'\n'; fi
    done <<< "$text"
    _ACC_U_MEMO_TEXT="$text"; _ACC_U_MEMO=(); _ACC_U_MEMO_FOUND="$found"
    (( found )) || return 1
    local joined; zb_reply_join_v joined "$raw"
    joined="${joined//$'\x02'/}"
    local head="" cov="" ev="" parts="" done_=0 skip=0 tgt="" wn=0 u w k id tag rest txt c e
    pin=-1   # the second pass starts with no part open (#2649: review of #2651)
    while IFS= read -r u; do
        [[ -n "${u//[[:space:]]/}" ]] || continue
        _acc_u_kind_v kd "$u" "$pin"
        # An old TESTFILES list is only the bare line the first pass marked.
        if [[ "$u" == $'\x03'* ]]; then kd=T; u="${u#$'\x03'}"; elif [[ "$kd" == T ]]; then kd=""; fi
        lead="${u%%[![:space:]]*}"
        case "$kd" in W|S|B|T|R) pin=-1 ;; P) pin=${#lead} ;; esac
        [[ "$u" =~ $_ACC_U_LEAD ]] && w="${BASH_REMATCH[2]}" || w="$u"
        w="${w%"${w##*[![:space:]]}"}"
        u="${u#"${u%%[![:space:]]*}"}"; u="${u%"${u##*[![:space:]]}"}"
        if [[ "$kd" == W ]]; then
            _acc_u_flush_into _auo; skip=0; tgt=W
            _auo+=("W"$'\x1f')
            [[ "$w" =~ ^WIRING${_ACC_U_MARKS}:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]] && rest="${BASH_REMATCH[1]}" || rest=""
            _acc_u_path_v c "$rest"; wn=0
            _acc_u_wiring_add _auo "$c" "$rest"
            continue
        fi
        if [[ "$tgt" == W && -z "$kd" ]]; then
            _acc_u_path_v c "$u"
            if [[ -n "$c" ]] || (( ! wn )); then
                [[ "$u" =~ $_ACC_U_ITEM ]] && rest="${BASH_REMATCH[2]}" || rest="$u"
                _acc_u_wiring_add _auo "$c" "$rest"
            else
                tgt=""    # prose after the list's paths is a note: it ends the list
            fi
            continue
        fi
        (( skip )) && continue
        case "$kd" in
            T) _acc_u_flush_into _auo; skip=1; continue ;;
            R) _acc_u_flush_into _auo
               [[ "$w" =~ ^(REMOVED|SPEC)${_ACC_U_MARKS}:(.*)$ ]]
               _auo+=("R"$'\x1f'"${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"); tgt=R; continue ;;
            S) _acc_u_flush_into _auo
               [[ "$w" =~ ^(${_ACCEPTANCE_ID_ERE})(\[([A-Za-z-]+)\])?${_ACC_U_MARKS}:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]
               id="${BASH_REMATCH[1]}"; tag="${BASH_REMATCH[2],,}"; rest="${BASH_REMATCH[4]}"
               [[ "$tag" == "[done]" || "$tag" == "[guard]" ]] && done_=1
               _acc_u_label_split_v txt c e "$rest" "$done_"
               head="${id}${tag}: ${txt}"; cov="$c"; ev="$e"; tgt=S
               continue ;;
            B) _acc_u_flush_into _auo
               [[ "$w" =~ ^([A-Za-z][A-Za-z0-9_]*-[0-9]+) ]]
               _auo+=("B"$'\x1f'"${BASH_REMATCH[1]}"); tgt=B; continue ;;
            P) [[ "$w" =~ ^(Given|When|Then|And|Cleanup)${_ACC_U_MARKS}[[:space:]]*:${_ACC_U_MARKS}[[:space:]]*(.*)$ ]]
               k="${BASH_REMATCH[1]}"; rest="${BASH_REMATCH[2]}"
               _acc_u_label_split_v txt c e "$rest" "$done_" 1
               if [[ "$tgt" == S ]]; then
                   parts+=$'\x1f'"${k}: ${txt}"
                   [[ -n "$c" ]] && cov="${cov:+$cov }$c"
                   [[ -n "$e" ]] && ev="${ev:+$ev }$e"
               elif [[ "$tgt" == B ]]; then
                   :   # a bad head's parts are its own; the bad id is what is said
               elif [[ "$tgt" == R ]]; then
                   # A part under a REMOVED line is that line's, for the check to refuse.
                   _auo[-1]+=$'\x1f'"${k}: ${txt}"
               else
                   _auo+=("S"$'\x1f'"${k}: ${txt}")
               fi
               continue ;;
        esac
        [[ "$tgt" == S ]] || continue
        # Inside a SPEC: a covers: or evidence: line of its own, a list under a
        # part, a label line, wrapped words. None ends it.
        if [[ "${w,,}" =~ ^\(?(covers|evidence): ]]; then
            _acc_u_label_split_v txt c e "$w" "$done_" 1
            [[ -n "$c" ]] && cov="${cov:+$cov }$c"
            [[ -n "$e" ]] && ev="${ev:+$ev }$e"
            [[ -n "$c$e" ]] && continue
        fi
        if [[ -n "$parts" ]]; then parts+=" $u"; else head+=" $u"; fi
    done <<< "$joined"
    _acc_u_flush_into _auo
    _ACC_U_MEMO=(${_auo[@]+"${_auo[@]}"})
    return 0
}

# _acc_u_wiring_add <array> <path> <words> — works on acceptance_units_v's locals
# (tgt, wn). A WIRING entry onto <array>: its
# path, guarded (no absolute path, no `..`); or, when the entry is words with
# no path, the words whole, for design's check to refuse by name (as it did
# before #2647) rather than a list read as empty. Counts the entry in wn.
_acc_u_wiring_add() {
    local -n _awa="$1"; local c="$2" words="$3"
    words="${words#"${words%%[![:space:]]*}"}"; words="${words%"${words##*[![:space:]]}"}"
    if [[ -z "$c" ]]; then
        [[ -n "$words" ]] || return 0
        c="$words"
    fi
    wn=$(( wn + 1 ))
    [[ "$c" == - || "$c" == /* || "/$c/" == *"/../"* ]] && return 0
    _awa+=("W"$'\x1f'"$c")
}

# _acc_u_flush_into <array> — works on acceptance_units_v's locals (head, cov,
# ev, parts, done_): its SPEC in hand onto <array>, and the SPEC cleared.
_acc_u_flush_into() {
    local -n _afo="$1"
    [[ -n "$head" ]] && _afo+=("S"$'\x1f'"${head}${cov:+ covers: $cov}${ev:+ evidence: $ev}${parts}")
    head=""; cov=""; ev=""; parts=""; done_=0; tgt=""
    return 0
}
