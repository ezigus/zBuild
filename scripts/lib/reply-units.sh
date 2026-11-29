#!/usr/bin/env bash
# scripts/lib/reply-units.sh — a model's reply read in whole units, however many
# lines each spans (#2460).
#
# A model wraps long lines: a REQUIREMENT, an UNMET, a REASON or an ANSWER can
# carry on to the next line, and a list can sit under its key as bullets. A
# reader that took one line per item kept half an item, or none. Every reader
# of a reply joins it first, then reads it line by line as before.
#
# Sourced library: no set -euo pipefail.
[[ -n "${_ZBUILD_REPLY_UNITS_LOADED:-}" ]] && return 0
_ZBUILD_REPLY_UNITS_LOADED=1

# A line that starts a unit of its own: a `KEY:` marker (capitals, digits, _ or
# -, then a colon — `SPEC-3:` too), an ANSWER, LOOP_COMPLETE, a list item, a
# heading or a code fence. Markdown emphasis or a quote mark may come first.
# #2467: a check's line about one part of a SPEC — `FRSH-1 Then:`,
# `FRSH-1 And:`, `FRSH-1 sections:`, `FRSH-1 cleanup:` (#2543), an old `FRSH-1 Then 2:` — starts a unit too, as do `FRSH-1 Title:` and `Steps:` (#2555),
# and build's answer to a design step, `step 2:` (#2565) or a part, `step 1.2:` (#2586), and design's check's
# `Decision:` answer of a check — `Decision: ok` and its other words, not prose
# that happens to start with the word (#2567). A question in the one form, and
# a check's answer to one — `UNCLEAR <id> | …`, `UNCLEAR <id>: open` — starts a
# unit too (#2571). #2648: so does a numbered answer, `2: stands` (a time,
# `10:30`, does not).
_ZB_RU_START='^[[:space:]>*_`]*([A-Z][A-Z0-9_-]*:|UNCLEAR[[:space:]]|[A-Z][A-Z0-9_]*-[0-9]+[[:space:]]+(Title|Given|When|Then|And|Cleanup|sections|cleanup)([[:space:]]+[0-9]+)?:|Steps:|Decisions?:[[:space:]]*(ok|not-asked|contradicts|new-owner|unhandled)|[Ss][Tt][Ee][Pp][[:space:]]+[0-9]+([.][0-9]+)?[[:space:]]*:|[Aa][Nn][Ss][Ww][Ee][Rr][[:space:]]|LOOP_COMPLETE|#|```|[-*+][[:space:]]|[0-9]+[.)][[:space:]]|[0-9]+([.][0-9]+)?:([[:space:]]|$))'
_ZB_RU_DECISION='^[[:space:]>*_`]*Decisions?[*_`]*:'
# A question's ASSUMED (#2648), read on its text as written: the form's label at
# a line's start or after a `|` in any case, or after a space in capitals or
# title case (marks aside) — never "assumed:" in the readings' words, nor inside
# a word or a bracket; and
# the old form, `UNCLEAR: <id> | <question> | <assumed>`, whose third field is it.
ZB_RU_ASSUMED='(^[[:space:]>#*_`-]*(([+]|[0-9]+[.)])[[:space:]]+)?[*_`]*|[|][[:space:]*_`]*)[Aa][Ss][Ss][Uu][Mm][Ee][Dd][[:space:]*_`]*:|[[:space:]][*_`]*(ASSUMED|Assumed)[[:space:]*_`]*:'
ZB_RU_OLD_QUESTION='^[^A-Z|]*UNCLEAR:[^|]*[|][^|]*[|]'
_ZB_RU_ITEM='^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]+(.*)$'
_ZB_RU_KEY_ONLY='^[[:space:]>*_`]*([A-Z][A-Z0-9_-]*):[[:space:]*_`]*$'

# zb_reply_plain_v <var> <text> — <text> with its formatting and spacing aside
# (#2474, ADR-072 §3): no `*` or backticks, no underscore that is not inside a
# word (done_wrong keeps its own), and tabs and runs of spaces as one space.
zb_reply_plain_v() {
    local -n _rp="$1"
    local _rp_t="${2//[*\`]/}" _rp_o="" _rp_p=" " _rp_n _rp_i
    # #2655 (ADR-072 §3): split at each _ once, never indexing the text by
    # character (in a UTF-8 locale each index walks the text from its start).
    if [[ "$_rp_t" == *_* ]]; then
        local -a _rp_s=(); IFS=_ read -r -d '' -a _rp_s <<< "$_rp_t" || true
        _rp_s[-1]="${_rp_s[-1]%$'\n'}"
        for (( _rp_i = 0; _rp_i < ${#_rp_s[@]}; _rp_i++ )); do
            _rp_o+="${_rp_s[_rp_i]}"; [[ -n "${_rp_s[_rp_i]}" ]] && _rp_p="${_rp_s[_rp_i]: -1}"
            (( _rp_i + 1 < ${#_rp_s[@]} )) || break
            _rp_n="${_rp_s[_rp_i+1]:0:1}"; [[ -z "$_rp_n" ]] && (( _rp_i + 2 < ${#_rp_s[@]} )) && _rp_n=_
            [[ "$_rp_p" == [[:alnum:]] && "$_rp_n" == [[:alnum:]_] ]] && { _rp_o+=_; _rp_p=_; }
        done
        _rp_t="$_rp_o"
    fi
    _rp_t="${_rp_t//$'\t'/ }"; while [[ "$_rp_t" == *"  "* ]]; do _rp_t="${_rp_t//  / }"; done
    _rp="$_rp_t"
}

# judge_reply_line_v <var> <line> — one line of a judge's reply as every reader
# reads it (#2474, ADR-072 §3). Its structure — the id, the part and the word —
# is read with formatting and spacing aside: bold, italics, code marks, a list
# bullet or number, a quote or heading mark, a table's borders and cells. WHY:,
# ACCEPTED IF: and QUOTE: are the separators, written back in that order as
# " | WHY: ", " | ACCEPTED IF: " and " | QUOTE: " whatever order they came in;
# what follows each is kept as written, without the marks around it. #2569
# (ADR-072 §3): ACCEPTED IF is every check's word for what would be accepted;
# an old INSTEAD: is read as it. A label in capitals is read anywhere; one in
# any other case ("Accepted if:") only after a `|`, so a word in a WHY is never
# taken for one. After the QUOTE, only a label after a `|` ends it: a QUOTE is
# copied text, and what follows its own label is the quote (review on #2569).
_ZB_JR_ANY='(^|[^A-Za-z0-9])(WHY|ACCEPTED IF|INSTEAD|QUOTE)[*_`]*:'
_ZB_JR_BAR='[|][[:space:]*_`]*(WHY|ACCEPTED IF|INSTEAD|QUOTE)[*_`]*:'
_ZB_JR_BARQ='[|][[:space:]*_`]*(WHY|ACCEPTED IF|INSTEAD)[*_`]*:'
judge_reply_line_v() {
    local -n _jrl="$1"
    local _jr_l="$2" _jr_u="${2^^}" _jr_off=0 _jr_r _jr_ru _jr_m _jr_pre _jr_p1 _jr_p2 _jr_n1 _jr_n2 _jr_s1 _jr_s2
    local _jr_head="" _jr_qseen=0 _jr_name="" _jr_vs=0 _jr_cut
    local -A _jr_f=()
    # Each label, leftmost first: the text before the first is the head, and
    # each label's text runs to the next label.
    while :; do
        _jr_r="${_jr_l:_jr_off}"; _jr_ru="${_jr_u:_jr_off}"; _jr_p1=-1; _jr_p2=-1
        if (( ! _jr_qseen )) && [[ "$_jr_r" =~ $_ZB_JR_ANY ]]; then
            _jr_m="${BASH_REMATCH[0]}"; _jr_pre="${_jr_r%%"$_jr_m"*}"
            _jr_p1=$(( ${#_jr_pre} + ${#BASH_REMATCH[1]} )); _jr_s1=$(( ${#_jr_pre} + ${#_jr_m} )); _jr_n1="${BASH_REMATCH[2]}"
        fi
        if (( _jr_qseen )); then [[ "$_jr_ru" =~ $_ZB_JR_BARQ ]] || _jr_ru=""
        else [[ "$_jr_ru" =~ $_ZB_JR_BAR ]] || _jr_ru=""; fi
        if [[ -n "$_jr_ru" ]]; then
            _jr_m="${BASH_REMATCH[0]}"; _jr_pre="${_jr_ru%%"$_jr_m"*}"
            _jr_p2=${#_jr_pre}; _jr_s2=$(( ${#_jr_pre} + ${#_jr_m} )); _jr_n2="${BASH_REMATCH[1]}"
            # #2648: after the QUOTE, a label the line already gave is the
            # quote's own text, never a second one.
            if (( _jr_qseen )) && { [[ -n "${_jr_f[$_jr_n2]+x}" ]] \
                    || { [[ "$_jr_n2" == "ACCEPTED IF" || "$_jr_n2" == INSTEAD ]] \
                         && [[ -n "${_jr_f[ACCEPTED IF]+x}${_jr_f[INSTEAD]+x}" ]]; }; }; then
                _jr_off=$(( _jr_off + _jr_s2 )); continue
            fi
        fi
        if (( _jr_p2 >= 0 && ( _jr_p1 < 0 || _jr_p2 < _jr_p1 ) )); then _jr_p1=$_jr_p2; _jr_s1=$_jr_s2; _jr_n1="$_jr_n2"
        elif (( _jr_p1 < 0 )); then break; fi
        _jr_cut="${_jr_l:_jr_vs:_jr_off + _jr_p1 - _jr_vs}"
        if [[ -z "$_jr_name" ]]; then _jr_head="$_jr_cut"
        elif [[ -z "${_jr_f[$_jr_name]+x}" ]]; then _jr_f["$_jr_name"]="$_jr_cut"; fi
        _jr_name="$_jr_n1"; [[ "$_jr_name" == QUOTE ]] && _jr_qseen=1
        _jr_vs=$(( _jr_off + _jr_s1 )); _jr_off=$_jr_vs
    done
    if [[ -z "$_jr_name" ]]; then _jr_head="$_jr_l"
    elif [[ -z "${_jr_f[$_jr_name]+x}" ]]; then _jr_f["$_jr_name"]="${_jr_l:_jr_vs}"; fi
    # An old INSTEAD is ACCEPTED IF, when there is no ACCEPTED IF.
    [[ -z "${_jr_f[ACCEPTED IF]+x}" && -n "${_jr_f[INSTEAD]+x}" ]] && _jr_f["ACCEPTED IF"]="${_jr_f[INSTEAD]}"
    zb_reply_plain_v _jr_head "$_jr_head"
    _jr_head="${_jr_head#"${_jr_head%%[![:space:]>#|+-]*}"}"
    [[ "$_jr_head" =~ ^[0-9]+[.\)][[:space:]]+(.*)$ ]] && _jr_head="${BASH_REMATCH[1]}"
    _judge_reply_trim_v _jr_head "$_jr_head"
    # A table row's cells: the first border after the id is its colon.
    [[ "$_jr_head" != *:* && "$_jr_head" == *" | "* ]] && _jr_head="${_jr_head/ | /: }"
    _jr_head="${_jr_head//|/ }"; while [[ "$_jr_head" == *"  "* ]]; do _jr_head="${_jr_head//  / }"; done
    _jrl="$_jr_head"
    local _jr_k _jr_v
    for _jr_k in WHY "ACCEPTED IF" QUOTE; do
        [[ -n "${_jr_f[$_jr_k]+x}" ]] || continue
        _judge_reply_trim_v _jr_v "${_jr_f[$_jr_k]}"; _jrl+=" | $_jr_k: $_jr_v"
    done
    return 0
}

# judge_reply_field_v <var> <rest> <FIELD> — the text of one separator a line
# read by judge_reply_line_v carries (WHY, ACCEPTED IF or QUOTE), up to the next
# one; empty when it has none (#2569: the one reader every check uses).
judge_reply_field_v() {
    local -n _jrf="$1"; local _jrf_r="$2"
    _jrf=""
    # #2648: the QUOTE is last, and whatever it holds is its own: WHY and
    # ACCEPTED IF are read only before it.
    # The labels are ASCII: cut in the C locale, where a `%%` cut is far cheaper
    # than in a UTF-8 locale (there it costs the square of the line).
    local LC_ALL=C
    [[ "$3" != QUOTE ]] && _jrf_r="${_jrf_r%%| QUOTE:*}"
    [[ "$_jrf_r" == *"| $3:"* ]] || return 0
    _jrf_r="${_jrf_r#*"| $3:"}"
    case "$3" in
        WHY) _jrf_r="${_jrf_r%%| ACCEPTED IF:*}"; _jrf_r="${_jrf_r%%| QUOTE:*}" ;;
        "ACCEPTED IF") _jrf_r="${_jrf_r%%| QUOTE:*}" ;;
    esac
    _jrf_r="${_jrf_r#"${_jrf_r%%[![:space:]]*}"}"; _jrf="${_jrf_r%"${_jrf_r##*[![:space:]]}"}"
}

# _judge_reply_trim_v <var> <text> — <text> without the spaces, table borders and
# bold marks around it.
_judge_reply_trim_v() {
    local -n _jrt="$1"
    # #2655: each run is found by one match anchored at its end, in the caller's
    # locale (a Unicode space is a space), never a cut that tries every position.
    # Text a match cannot read (not valid UTF-8) falls back to those cuts.
    local _jrt_s
    if [[ "$2" =~ ^[[:space:]\|*]* ]]; then _jrt_s="${2:${#BASH_REMATCH[0]}}"; else _jrt_s="${2#"${2%%[![:space:]|*]*}"}"; fi
    if [[ "$_jrt_s" =~ [[:space:]\|*]*$ ]]; then _jrt="${_jrt_s:0:${#_jrt_s}-${#BASH_REMATCH[0]}}"
    else _jrt="${_jrt_s%"${_jrt_s##*[![:space:]|*]}"}"; fi
}

# #2609 (ADR-072 §3): the one answer form — a head line (`UNMET: <id>`,
# `step 4: done`), then one field a line: `why:`, `accepted if:`, `quote:`,
# `note:` (and design's `doc:`, `before:`, `work:`). Each quote is alone on its line, so the model's words cannot reach
# it. A field line, its label's marks aside; a line after it carries it on.
_ZB_RU_FIELD='^[[:space:]>*_`-]*(why|accepted if|quote|note|doc|before|work)[[:space:]*_`]*:[*_`]*[[:space:]]*(.*)$'
# A head's leading mark (#2648): quote marks, then a heading, a bullet or a number.
_ZB_RB_MARK='^[[:space:]>]*(#+[[:space:]]+|[-*+][[:space:]]+|[0-9]+[.)][[:space:]]+|>[[:space:]]*)(.*)$'
# A label a quote may hold (#2648), any case, after a `|`.
_ZB_RB_QWHY='[|][[:space:]*_`]*[Ww][Hh][Yy][*_`]*:'
_ZB_RB_QACC='[|][[:space:]*_`]*([Aa][Cc][Cc][Ee][Pp][Tt][Ee][Dd][[:space:]]+[Ii][Ff]|[Ii][Nn][Ss][Tt][Ee][Aa][Dd])[*_`]*:'

# _zb_reply_blocks_v <var> <reply> — each block in <reply> as the one line the
# stages read: `<head> | [DOC/BEFORE/WORK] | WHY: … | ACCEPTED IF: … | QUOTE: …`.
# A block is a head with a why:, accepted if: or quote: line under it; anything
# else (an ANSWER and its note, a list, a summary) is left exactly as it was.
# A head that wraps carries on until its first field; a quote is one line, and
# only the first is read; a note is set aside.
_zb_reply_blocks_v() {
    local -n _zrb="$1"
    _zrb="${2:-}"
    local _lc="${2,,}"
    [[ "$_lc" == *why*:* || "$_lc" == *quote*:* || "$_lc" == *"accepted if"*:* ]] || return 0
    _zrb=""
    local _l _p _t _h="" _hl _hv=0 _f="" _lab _val _raw="" _mk _mi _ms _mb _hk="" _hi=0 _hu=0 _hqa=0 _pu
    local -A _v=()
    local -a _zrb_ls=() _zrb_nf=(); local _zrb_i
    mapfile -t _zrb_ls <<< "${2:-}"
    _zb_rb_next_fields
    for (( _zrb_i = 0; _zrb_i < ${#_zrb_ls[@]}; _zrb_i++ )); do
        _l="${_zrb_ls[_zrb_i]}"
        _t="${_l#"${_l%%[![:space:]]*}"}"; _t="${_t%"${_t##*[![:space:]]}"}"
        if [[ -z "$_t" ]]; then _zb_rb_flush; _zrb+="$_l"$'\n'; continue; fi
        if (( _hv )) && [[ "${_t,,}" =~ $_ZB_RU_FIELD ]]; then
            _lab="${BASH_REMATCH[1]}"; _raw+="$_l"$'\n'
            [[ "$_t" =~ ^[^:]*:[*_\`]*[[:space:]]*(.*)$ ]] && _val="${BASH_REMATCH[1]}" || _val=""
            if [[ "$_lab" == quote ]]; then
                [[ -z "${_v[quote]:-}" ]] && _v[quote]="$_val"
                _f="-"; continue
            fi
            _v[$_lab]="$_val"; _f="$_lab"; continue
        fi
        # #2648: a head is read with its bullet, number, heading or quote mark
        # aside, and kept without it, so `- UNMET: …` reads as `UNMET: …` does —
        # where a head can start: no block open, after a block's quote, after a
        # question, or with the open head's own mark at its depth (a list of
        # heads), or a question, or a second answer that repeats a field the
        # open one has. Other bullets — under a plain head, or deeper — are text.
        _hl="$_l"; _mk=""; _mi="${_l%%[![:space:]]*}"; _mi=${#_mi}; _ms=0
        if [[ "$_l" =~ $_ZB_RB_MARK ]]; then
            _mb="${BASH_REMATCH[2]}"; _mk="${BASH_REMATCH[1]//[[:space:]]/}"
            [[ "$_mk" == [0-9]* ]] && _mk=n; _mk="${_mk:0:1}"
            (( ! _hv )) && _ms=1
            [[ "$_f" == "-" ]] && _ms=1
            (( _hu )) && [[ -z "$_f" ]] && _ms=1
            [[ -n "$_hk" && "$_mk" == "$_hk" ]] && (( _mi <= _hi )) && _ms=1
            # A question (with its bar) or an answer to one (`UNCLEAR <id>: …`)
            # is always a unit of its own; and a second answer under
            # another mark shows itself by repeating a field the open one has.
            [[ "$_mb" =~ ^[[:space:]\>*_\`]*UNCLEAR[[:space:]:] && "$_mb" == *"|"* ]] && _ms=1
            [[ "$_mb" =~ ^[[:space:]\>*_\`]*UNCLEAR[[:space:]]+[^[:space:]|:]+[*_\`]*[[:space:]]*: ]] && _ms=1
            (( ! _ms && _hv )) && [[ -n "${_zrb_nf[_zrb_i]}" && -n "${_v[${_zrb_nf[_zrb_i]}]+x}" ]] && _ms=1
            (( _ms )) && _hl="$_mb"
        fi
        zb_reply_plain_v _p "${_hl:0:80}"
        # A head: a unit's start (not a heading, list item, fence or ANSWER), or
        # a numbered answer (`2: does not`).
        # #2648: and a design's Decision: after a question that holds its
        # assumption (as zb_reply_join_v reads it), so the question keeps it not.
        if [[ ( "$_p" =~ $_ZB_RU_START && ! "$_p" =~ ^[[:space:]]*(#|[-*+][[:space:]]|[0-9]+[.\)][[:space:]]|\`\`\`|ANSWER[[:space:]]) ) \
              || "$_p" =~ ^[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*: ]] \
              || { (( _hu )) && [[ -z "$_f" && "$_p" =~ $_ZB_RU_DECISION ]] \
                   && { (( _hqa )) || [[ "${_h^^}" =~ $ZB_RU_OLD_QUESTION ]]; }; }; then
            _pu=$_hu
            _zb_rb_flush; _h="$_hl"; _hv=1; _raw="$_l"$'\n'
            _hk=""; (( _ms )) && _hk="$_mk"; _hi=$_mi; _hu=0; _hqa=0
            if [[ "$_p" =~ ^[[:space:]\>]*UNCLEAR[[:space:]:] ]]; then
                _hu=1; [[ "$_hl" =~ $ZB_RU_ASSUMED ]] && _hqa=1
            elif (( _pu )) && [[ "${_p^^}" =~ ^[[:space:]\>#*_\`|-]*(([-+]|[0-9]+[.\)])[[:space:]]+)?[*_\`]*ASSUMED[[:space:]*_\`]*: ]]; then
                _hu=1; _hqa=1   # the question's ASSUMED on a line of its own
            fi
            continue
        fi
        if (( _hv )); then
            _raw+="$_l"$'\n'
            if [[ -z "$_f" ]]; then
                (( _hu )) && [[ "$_t" =~ $ZB_RU_ASSUMED ]] && _hqa=1
                _h+=" $_t"
            elif [[ "$_f" != "-" ]]; then _v[$_f]+=" $_t"
            else _zb_rb_flush; _zrb+=$'\n'"$_l"$'\n'; fi   # prose after a quote is its own unit
            continue
        fi
        _zrb+="$_l"$'\n'
    done
    _zb_rb_flush
    _zrb="${_zrb%$'\n'}"
}

# _zb_rb_next_fields — for each line of _zb_reply_blocks_v's _zrb_ls, the label
# of the first field line after it, before a blank line or the next head (marked
# or not); empty when there is none (#2648 review). A marked line whose next
# field repeats one the open block has is a second answer. One backward pass, so
# a long list costs one read of each line.
_zb_rb_next_fields() {
    local _j _rl _rt _rq _nf=""
    _zrb_nf=()
    for (( _j = ${#_zrb_ls[@]} - 1; _j >= 0; _j-- )); do
        _zrb_nf[_j]="$_nf"
        _rl="${_zrb_ls[_j]}"; _rt="${_rl#"${_rl%%[![:space:]]*}"}"
        if [[ -z "$_rt" ]]; then _nf=""
        elif [[ "${_rt,,}" =~ $_ZB_RU_FIELD ]]; then _nf="${BASH_REMATCH[1]}"
        else
            _rq="$_rl"; [[ "$_rl" =~ $_ZB_RB_MARK ]] && _rq="${BASH_REMATCH[2]}"
            zb_reply_plain_v _rq "${_rq:0:80}"
            [[ "$_rq" =~ $_ZB_RU_START ]] && _nf=""
        fi
    done
    return 0
}

# _zb_rb_flush — _zb_reply_blocks_v's one block out, read through its locals: the
# one line when it has a why:, accepted if: or quote:, else its lines as they were.
_zb_rb_flush() {
    (( _hv )) || return 0
    if [[ -n "${_v[why]:-}${_v[accepted if]:-}${_v[quote]:-}" ]]; then
        local _o="$_h" _k
        for _k in doc before work; do
            [[ -n "${_v[$_k]:-}" && "$_o" != *"| ${_k^^}:"* ]] && _o+=" | ${_k^^}: ${_v[$_k]}"
        done
        # #2648: a quote holding a label the block left out is marked by that
        # label, empty, before it — so the quote's own label is never read as one.
        [[ -z "${_v[why]:-}" && "${_v[quote]:-}" =~ $_ZB_RB_QWHY ]] && _v[why]=" "
        [[ -z "${_v[accepted if]:-}" && "${_v[quote]:-}" =~ $_ZB_RB_QACC ]] && _v[accepted if]=" "
        # The marker is one space; slice it off (a `${x# }` match costs the square
        # of the value's length in a UTF-8 locale).
        local _fw="${_v[why]:-}" _fa="${_v[accepted if]:-}"
        [[ "$_fw" == " "* ]] && _fw="${_fw:1}"; [[ "$_fa" == " "* ]] && _fa="${_fa:1}"
        [[ -n "${_v[why]:-}" && "$_o" != *"| WHY:"* ]] && _o+=" | WHY: $_fw"
        [[ -n "${_v[accepted if]:-}" && "$_o" != *"| ACCEPTED IF:"* ]] && _o+=" | ACCEPTED IF: $_fa"
        [[ -n "${_v[quote]:-}" && "$_o" != *"| QUOTE:"* ]] && _o+=" | QUOTE: ${_v[quote]}"
        _zrb+="$_o"$'\n'
    else
        _zrb+="$_raw"
    fi
    _h=""; _hv=0; _f=""; _v=(); _raw=""; _hk=""; _hi=0; _hu=0; _hqa=0
}

# _zb_rj_question_line <line> — one more line of the open question, read through
# zb_reply_join_v's locals: it holds its assumption once a line carries the
# form's label (ZB_RU_ASSUMED), or once an old-form question has its two bars.
_zb_rj_question_line() {
    [[ "$1" =~ $ZB_RU_ASSUMED ]] && _zbrj_qa=1
    if (( _zbrj_qo )); then
        if [[ "$1" == *"|"*"|"* ]]; then _zbrj_qb=2
        elif [[ "$1" == *"|"* ]]; then _zbrj_qb=$(( _zbrj_qb + 1 )); fi
        (( _zbrj_qb >= 2 )) && _zbrj_qa=1
    fi
    return 0
}

# zb_reply_join_v <var> <reply> — <reply> with each continued line joined, by
# one space, to the line it continues. A line continues the one before it unless
# it is blank, follows a blank, or starts a unit of its own. A list straight
# under a `KEY:` with no text becomes one `KEY: <item>` line per item. Blank
# lines are kept. Read by the shell: it runs on every reply (ADR-065 §5).
zb_reply_join_v() {
    local -n _rj="$1"
    local _zbrj_l _zbrj_t _zbrj_cur="" _zbrj_key="" _zbrj_have=0 _zbrj_blank=1 _zbrj_unc=0 _zbrj_q _zbrj_qa=0 _zbrj_qo=0 _zbrj_qb=0 _zbrj_nq=0
    _rj=""
    local _zbrj_p _zbrj_in
    # #2609: blocks first, so a field line is never joined to its head as words.
    _zb_reply_blocks_v _zbrj_in "${2:-}"
    while IFS= read -r _zbrj_l || [[ -n "$_zbrj_l" ]]; do
        _zbrj_t="${_zbrj_l#"${_zbrj_l%%[![:space:]]*}"}"; _zbrj_t="${_zbrj_t%"${_zbrj_t##*[![:space:]]}"}"
        # #2567 (ADR-060): a fence line is a line of its own — nothing joins
        # it, and it joins nothing — so a reader that tracks blocks (design.md's)
        # still sees them; the lines inside a block join as anywhere else.
        if [[ "$_zbrj_t" == '```'* ]]; then
            (( _zbrj_have )) && _rj+="$_zbrj_cur"$'\n'
            _rj+="$_zbrj_l"$'\n'; _zbrj_cur=""; _zbrj_have=0; _zbrj_key=""; _zbrj_blank=1
            continue
        fi
        # Where a unit starts is read with the formatting aside (#2474): its
        # start, not the whole line, so a long reply costs little.
        zb_reply_plain_v _zbrj_p "${_zbrj_l:0:80}"
        if [[ -z "$_zbrj_t" ]]; then
            (( _zbrj_have )) && _rj+="$_zbrj_cur"$'\n'
            _rj+=$'\n'; _zbrj_cur=""; _zbrj_have=0; _zbrj_key=""; _zbrj_blank=1
            continue
        fi
        if [[ -n "$_zbrj_key" && "$_zbrj_l" =~ $_ZB_RU_ITEM ]]; then
            local _zbrj_item="${BASH_REMATCH[2]}"
            # The bare `KEY:` line itself is not an item.
            (( _zbrj_have )) && ! [[ "$_zbrj_cur" =~ $_ZB_RU_KEY_ONLY ]] && _rj+="$_zbrj_cur"$'\n'
            _zbrj_cur="$_zbrj_key: $_zbrj_item"; _zbrj_have=1; _zbrj_blank=0
            continue
        fi
        # #2648: a design's Decision: after a question that has its ASSUMED is
        # its own, never the question's (prose that says "Decision:" still joins,
        # J6; before the ASSUMED it is the question's, so the ASSUMED stays it).
        if (( _zbrj_blank || ! _zbrj_have )) || [[ "$_zbrj_p" =~ $_ZB_RU_START ]] \
                || { (( _zbrj_unc && _zbrj_qa )) && [[ "$_zbrj_p" =~ $_ZB_RU_DECISION ]]; }; then
            (( _zbrj_have )) && _rj+="$_zbrj_cur"$'\n'
            # A question, or its ASSUMED on a line of its own, is still the question.
            _zbrj_q=0; _zbrj_nq=0
            [[ "$_zbrj_p" =~ ^[[:space:]\>#*_\`]*(([-+]|[0-9]+[.\)])[[:space:]]+)?UNCLEAR[[:space:]:] ]] && { _zbrj_q=1; _zbrj_nq=1; }
            (( _zbrj_unc )) && [[ "${_zbrj_p^^}" =~ ^[[:space:]\>#*_\`|-]*(([-+]|[0-9]+[.\)])[[:space:]]+)?[*_\`]*ASSUMED[[:space:]*_\`]*: ]] && _zbrj_q=1
            # Whether the question holds its assumption, read line by line as
            # each joins it (never the whole unit again): its label, or the old
            # form's two bars.
            if (( ! _zbrj_q )); then _zbrj_qa=0
            elif (( _zbrj_nq )); then
                _zbrj_qa=0; _zbrj_qo=0; _zbrj_qb=0
                [[ "${_zbrj_p^^}" =~ ^[^A-Z\|]*UNCLEAR: ]] && _zbrj_qo=1
            fi
            (( _zbrj_q )) && _zb_rj_question_line "$_zbrj_l"
            _zbrj_cur="$_zbrj_l"; _zbrj_have=1; _zbrj_key=""; _zbrj_unc=$_zbrj_q
            [[ "$_zbrj_l" =~ $_ZB_RU_KEY_ONLY ]] && _zbrj_key="${BASH_REMATCH[1]}"
        else
            # A plain line under an empty `KEY:` is that key's text.
            (( _zbrj_unc )) && _zb_rj_question_line "$_zbrj_t"
            if [[ -n "$_zbrj_key" && "$_zbrj_cur" =~ $_ZB_RU_KEY_ONLY ]]; then _zbrj_cur="$_zbrj_key: $_zbrj_t"
            else _zbrj_cur+=" $_zbrj_t"; fi
        fi
        _zbrj_blank=0
    done <<< "$_zbrj_in"
    (( _zbrj_have )) && _rj+="$_zbrj_cur"$'\n'
    _rj="${_rj%$'\n'}"
}

# zb_commit_summary_v <var> <reply> — the last COMMIT_SUMMARY: of <reply>'s last 50
# lines, read whole (zb_reply_join_v) with its list mark, bold or code marks set
# aside; empty when it has none (#2649, ADR-072 §3: the one reader the router and
# build both use).
_ZB_RU_COMMIT_SUMMARY='^[[:space:]>]*(([-*+]|[0-9]+[.)])[[:space:]]+)?([*_`]*)COMMIT_SUMMARY([*_`]*):([*_`]*)[[:space:]]*(.*[^[:space:]])'
zb_commit_summary_v() {
    local -n _zcs="$1"; local _zcs_j _zcs_i _zcs_t _zcs_m
    local -a _zcs_ls=()
    _zcs=""
    zb_reply_join_v _zcs_j "${2:-}"
    mapfile -t _zcs_ls <<< "$_zcs_j"
    for (( _zcs_i = ${#_zcs_ls[@]} - 1; _zcs_i >= 0 && _zcs_i >= ${#_zcs_ls[@]} - 50; _zcs_i-- )); do
        if [[ "${_zcs_ls[_zcs_i]}" =~ $_ZB_RU_COMMIT_SUMMARY ]]; then
            # Marks that open the line close it; bold that wraps the text alone
            # goes too. The text's own last character stays (`foo_`, `x`).
            _zcs_m="${BASH_REMATCH[3]}"; _zcs_t="${BASH_REMATCH[6]}"
            # Only marks that opened the line, the label not closing them itself.
            [[ -n "$_zcs_m" && -z "${BASH_REMATCH[4]}${BASH_REMATCH[5]}" && "$_zcs_t" == *"$_zcs_m" ]] && _zcs_t="${_zcs_t%"$_zcs_m"}"
            [[ "$_zcs_t" == '**'?*'**' && "${_zcs_t:2:${#_zcs_t}-4}" != *'**'* ]] && { _zcs_t="${_zcs_t#\*\*}"; _zcs_t="${_zcs_t%\*\*}"; }
            _zcs="$_zcs_t"; break
        fi
    done
    return 0
}

# zb_reply_label_line_v <var> <line> <LABELS> — <line> as `<LABEL>:<rest>` when it
# is a <LABELS> line (an ERE of names, no groups), its bullet, number or quote
# mark and the label's own marks aside and its bold marks dropped; else <line>
# as it was (#2649, ADR-072 §3: a stage's labels read as the shared reader does).
zb_reply_label_line_v() {
    local -n _zrl="$1"; local _zrl_r _zrl_o _zrl_c
    local _zrl_re='^[[:space:]>]*(([-*+]|[0-9]+[.)])[[:space:]]+)?([*_`]*)('"$3"')([*_`]*):([*_`]*)(.*)$'
    _zrl="$2"
    [[ "$2" =~ $_zrl_re ]] || return 0
    _zrl_o="${BASH_REMATCH[3]}"; _zrl_c="${BASH_REMATCH[5]}${BASH_REMATCH[6]}"; _zrl="${BASH_REMATCH[4]}"; _zrl_r="${BASH_REMATCH[7]}"
    # The words are kept as written; only marks that are formatting go: around
    # the id, a bold span that opens the words after it (`**Do not**`), and the
    # marks that opened the line when the label did not close them.
    [[ -n "$_zrl_o" && -z "$_zrl_c" && "$_zrl_r" == *"$_zrl_o" ]] && _zrl_r="${_zrl_r%"$_zrl_o"}"
    [[ "$_zrl_r" =~ ^([[:space:]]*)(\*\*|\`)([A-Za-z][A-Za-z0-9_]*-[A-Za-z0-9_]+)(\*\*|\`)(.*)$ ]] \
        && _zrl_r="${BASH_REMATCH[1]}${BASH_REMATCH[3]}${BASH_REMATCH[5]}"
    [[ "$_zrl_r" =~ ^([[:space:]]*[A-Za-z][A-Za-z0-9_]*-[A-Za-z0-9_]+[[:space:]]*(—|–|:|-)?[[:space:]]*)\*\*([^*]+)\*\*(.*)$ ]] \
        && _zrl_r="${BASH_REMATCH[1]}${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
    _zrl+=":$_zrl_r"
}
