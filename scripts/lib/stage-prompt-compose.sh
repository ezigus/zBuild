#!/usr/bin/env bash
# scripts/lib/stage-prompt-compose.sh — a stage's prompt composed from its three
# parts and the engine's three blocks, in the contract order, and the check that
# a prompt has them (ADR-067 §2). Sourced by stage-prompt.sh, whose constants
# (the part and block headings) it reads.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_STAGE_PROMPT_COMPOSE_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_PROMPT_COMPOSE_LOADED=1
# shellcheck source=record-call-types.sh
source "${BASH_SOURCE[0]%/*}/record-call-types.sh"

# _sp_own_size_v <var> <stage> <state_dir> — how many changes the stage's own
# records (<stage>-output.json, ADR-077, where Records reads them) have
# had: each change adds a stamp to a record's history, each answer the state it
# saw, and a result written with nothing changed adds neither. Counted by the
# shell, byte by byte (a multibyte locale makes the count grow with the square
# of the file); "" when there is no output.
_sp_own_size_v() {
    local -n _sos="$1"; local _f="${ZBUILD_ARTIFACT_DIR:-$3/artifacts}/$2-output.json" _t="" _u _v LC_ALL=C
    _sos=""
    [[ -f "$_f" ]] || return 0
    IFS= read -r -d '' _t < "$_f" || true
    _u="${_t//\"stamp\"/}"; _v="${_u//\"seen\"/}"
    _sos=$(( (${#_t} - ${#_u}) / 7 + (${#_u} - ${#_v}) / 6 ))
}

# _sp_drawn_from_write <dir> <stage> <state_dir> <manifest> <plugins_root> <index> <repo_root> [count]
# — what Records was drawn from, how many changes the stage's own records had
# then (counted, unless given), and what it marked: "=<ids>" a call's own
# choice, "-" a main call's.
_sp_drawn_from_write() {
    local _d="$1" _n=""; shift
    if (( $# > 6 )); then _n="$7"; set -- "${@:1:6}"; else _sp_own_size_v _n "$1" "$2"; fi
    printf '%s\0' "$@" "$_n" "${ZBUILD_CALL_ANSWERS+=}${ZBUILD_CALL_ANSWERS:--}" > "$_d/drawn-from" 2>/dev/null
}

# _sp_redraw_v <dir> — Records and the rules drawn again, from what the
# dispatch drew them from, when the stage's own records have changed since, or
# the call answers other records than the last draw marked (ZBUILD_CALL_ANSWERS,
# the stage's choice; unset, a main call's): a later call sees what an earlier
# one wrote, marked for it (ADR-067 §2). Another stage's output written
# meanwhile (a map's members) is no reason. No process when nothing changed.
_sp_redraw_v() {
    local dir="$1" f _n=""; local -a _a=()
    [[ -s "$dir/drawn-from" ]] || return 0
    while IFS= read -r -d '' f; do _a+=("$f"); done < "$dir/drawn-from"
    (( ${#_a[@]} == 8 )) || return 0
    _sp_own_size_v _n "${_a[0]}" "${_a[1]}"
    [[ "$_n" != "${_a[6]}" || "${ZBUILD_CALL_ANSWERS+=}${ZBUILD_CALL_ANSWERS:--}" != "${_a[7]}" ]] || return 0
    _stage_blocks_write_pw_rules "$dir" "${_a[@]:0:6}" keep-rules || return 1
    _sp_drawn_from_write "$dir" "${_a[@]:0:6}" "$_n"
}

# ─── stage_prompt_compose [--fresh] [--answers <ids>] <out> <own> <judge> <limits>
# The stage's three parts (files) and the engine's three blocks
# ($ZBUILD_STAGE_BLOCKS), in the contract order. rc 1, and <out> untouched,
# when a block or a part is missing or empty.
stage_prompt_compose() {
    # #2458: --fresh — a judging call: Records without the stage's notes,
    # and the rules without a notes file or the confirm rule.
    # --answers <ids>: the records this call answers, the stage's choice, which
    # Records marks; none given, a main call's (ADR-067 §2).
    # --check: a check, a fresh call with the check's rules (#2887).
    local _v="" _rv=""
    while [[ "${1:-}" == --fresh || "${1:-}" == --check || "${1:-}" == --answers ]]; do
        if [[ "$1" == --fresh ]]; then _v="-fresh" _rv="${_rv:--fresh}"; shift
        elif [[ "$1" == --check ]]; then _v="-fresh" _rv="-check"; shift
        else (( $# > 5 )) || { printf 'stage_prompt_compose: --answers needs the ids the call answers\n' >&2; return 1; }
            local -x ZBUILD_CALL_ANSWERS="${2:-}"; shift 2; fi
    done
    local _sp_o="" _sp_j="" _sp_l=""
    # #2470: every section read by the shell, not a cat each (ADR-065 §5).
    [[ -s "$2" ]] && { IFS= read -r -d '' _sp_o < "$2" || true; }
    [[ -s "$3" ]] && { IFS= read -r -d '' _sp_j < "$3" || true; }
    [[ -s "$4" ]] && { IFS= read -r -d '' _sp_l < "$4" || true; }
    _sp_compose_core "$@"   # it reads _v and _rv, set above
}

# _sp_compose_core <out|-> <own> <judge> <limits> — the prompt from the caller's
# _sp_o, _sp_j, _sp_l and the engine's blocks, into <out>, or on stdout for "-";
# the three names only say which part is empty. Runs no program for "-".
_sp_compose_core() {
    local out="$1" own="$2" judge="$3" limits="$4" dir="${ZBUILD_STAGE_BLOCKS:-}" f
    [[ -n "$dir" ]] || { printf 'stage_prompt_compose: ZBUILD_STAGE_BLOCKS is not set — no engine blocks to compose a prompt from\n' >&2; return 1; }
    _sp_redraw_v "$dir" || { printf 'stage_prompt_compose: Records could not be written again in %s\n' "$dir" >&2; return 1; }
    for f in "$dir/from-repo.md" "$dir/previous-work$_v.md" "$dir/rules$_rv.md"; do
        if [[ ! -s "$f" ]]; then
            printf 'stage_prompt_compose: the engine block %s is missing — not composing a prompt without it\n' "$f" >&2
            return 1
        fi
    done
    local _sp_r="" _sp_p="" _sp_u=""
    # The section's heading is the composer's: an own part that opens with it shows it once.
    [[ "$_sp_o" == "$_ZB_SP_OWN"$'\n'* ]] && _sp_o="${_sp_o#"$_ZB_SP_OWN"$'\n'}"
    f=""
    [[ -n "${_sp_o//[[:space:]]/}" ]] || f="$own"
    [[ -n "$f" || -n "${_sp_j//[[:space:]]/}" ]] || f="$judge"
    [[ -n "$f" || -n "${_sp_l//[[:space:]]/}" ]] || f="$limits"
    if [[ -n "$f" ]]; then
        printf 'stage_prompt_compose: the stage part %s is empty\n' "$f" >&2
        return 1
    fi
    IFS= read -r -d '' _sp_r < "$dir/from-repo.md" || true
    IFS= read -r -d '' _sp_p < "$dir/previous-work$_v.md" || true
    # Records shows a call only the types it writes (ADR-067 §5).
    zb_call_types_text_v _sp_p "$_sp_p" "${ZBUILD_CURRENT_STAGE:-}" "${ZBUILD_ROUTE_CALL:-main}"
    IFS= read -r -d '' _sp_u < "$dir/rules$_rv.md" || true
    # Audit E: the engine's rules say the stage's limits; a call the stage file
    # gives its own (limits:) is told those.
    local _sf="" _s1 _t1 _w1 _pre _rest
    if [[ "${ZBUILD_ROUTE_CALL:-main}" != main && "$_sp_u" == *"each model call has "* ]] \
        && declare -F zb_stage_file_v manifest_call_limits_v zb_call_limits_said_v >/dev/null 2>&1; then
        zb_stage_file_v _sf
        if [[ -n "$_sf" ]] && manifest_call_limits_v _s1 _t1 "$_sf" "$ZBUILD_ROUTE_CALL"; then
            zb_call_limits_said_v _w1 "$_s1" "$_t1"
            _pre="${_sp_u%%each model call has *}"; _rest="${_sp_u#*each model call has }"; _rest="${_rest#*.}"
            _sp_u="${_pre}each model call has $_w1.$_rest"
        fi
    fi
    local _sp_all
    printf -v _sp_all '%s\n\n%s\n%s\n\n%s\n%s\n\n%s\n%s\n\n%s\n%s\n\n%s\n%s\n\n%s' \
        "$_ZB_SP_REPO" "$_sp_r" "$_ZB_SP_OWN" "$_sp_o" "$_ZB_SP_JUDGE" "$_sp_j" \
        "$_ZB_SP_PREV" "$_sp_p" "$_ZB_SP_LIMITS" "$_sp_l" "$_ZB_SP_RULES" "$_sp_u"
    [[ "$out" == - ]] && { printf '%s' "$_sp_all"; return 0; }
    printf '%s' "$_sp_all" > "$out.tmp" 2>/dev/null && mv -f "$out.tmp" "$out" 2>/dev/null && return 0
    rm -f "$out.tmp" 2>/dev/null
    return 1
}

# stage_prompt_compose_text [--fresh] [--answers <ids>] <own> <judge> <limits> — the same, from strings, on
# stdout. For a stage that builds its prompt in variables.
stage_prompt_compose_text() {
    local -a _fr=()
    while [[ "${1:-}" == --fresh || "${1:-}" == --check || "${1:-}" == --answers ]]; do
        if [[ "$1" == --fresh || "$1" == --check ]]; then _fr=("$1"); shift
        else (( $# > 4 )) || { printf 'stage_prompt_compose: --answers needs the ids the call answers\n' >&2; return 1; }
            local -x ZBUILD_CALL_ANSWERS="${2:-}"; shift 2; fi
    done
    local _v="" _rv="" _sp_o="$1"$'\n' _sp_j="$2"$'\n' _sp_l="$3"$'\n'
    case "${_fr[0]:-}" in --fresh) _v="-fresh" _rv="-fresh" ;; --check) _v="-fresh" _rv="-check" ;; esac
    _sp_compose_core - "own part" "judged part" "limits part"
}

# stage_prompt_compose_parts [--fresh] [--answers <ids>] <text> — the same, from the stage's text written
# under its three headings ("## What you own", "## What you judge against",
# "## What you must not do"), on stdout. Text before the first heading is part
# of What you own. The judged material may itself hold such a heading, so a
# part runs from the FIRST "own", to the first "judge" after it, to the LAST
# "must not do". rc 1 when a part is missing.
# _sp_lines_v <var> <first> <count> — that many of the caller's _pl lines, each
# ending in a newline; none, empty.
_sp_lines_v() { local -n _sl="$1"; _sl=""; (( $3 > 0 )) && printf -v _sl '%s\n' "${_pl[@]:$2:$3}"; return 0; }
stage_prompt_compose_parts() {
    local -a _fr=()
    while [[ "${1:-}" == --fresh || "${1:-}" == --check || "${1:-}" == --answers ]]; do
        if [[ "$1" == --fresh || "$1" == --check ]]; then _fr=("$1"); shift
        else (( $# > 2 )) || { printf 'stage_prompt_compose: --answers needs the ids the call answers\n' >&2; return 1; }
            local -x ZBUILD_CALL_ANSWERS="${2:-}"; shift 2; fi
    done
    local -a _pl=(); local _i _oi=0 _ji=0 _li=0 _v="" _rv="" _sp_o="" _sp_j="" _sp_l=""
    mapfile -t _pl <<< "$1"
    for (( _i = 0; _i < ${#_pl[@]}; _i++ )); do
        if [[ "${_pl[_i]}" == "$_ZB_SP_OWN" ]] && (( ! _oi )); then _oi=$((_i + 1))
        elif [[ "${_pl[_i]}" == "$_ZB_SP_JUDGE" ]] && (( _oi && ! _ji )); then _ji=$((_i + 1))
        elif [[ "${_pl[_i]}" == "$_ZB_SP_LIMITS" ]] && (( _ji )); then _li=$((_i + 1)); fi
    done
    (( _oi && _ji && _li )) || { printf 'stage_prompt_compose_parts: the stage text is missing one of its three parts\n' >&2; return 1; }
    # Each part one printf of its lines: an append a line copies all before it.
    _sp_lines_v _sp_o 0 $((_oi - 1)); _sp_lines_v _sp_j "$_oi" $((_ji - _oi - 1)); _sp_o+="$_sp_j"
    _sp_lines_v _sp_j "$_ji" $((_li - _ji - 1)); _sp_lines_v _sp_l "$_li" $((${#_pl[@]} - _li))
    case "${_fr[0]:-}" in --fresh) _v="-fresh" _rv="-fresh" ;; --check) _v="-fresh" _rv="-check" ;; esac
    _sp_compose_core - "own part" "judged part" "limits part"
}

# stage_prompt_reask <prompt> <what-was-wrong> <reply> — the same prompt asked
# again, with what was wrong with the reply and the reply itself (ADR-067 §5):
# the model fixes what is named instead of starting over blind.
stage_prompt_reask() {
    local reply="$3"
    if (( ${#reply} > _ZB_SP_REPLY_MAX_BYTES )); then
        reply="${reply:0:_ZB_SP_REPLY_MAX_BYTES}"$'\n[… the rest of your reply is cut]'
    fi
    printf '%s\n\n%s\n\n%s\n\n%s\n\n%s\n%s\n%s\n' "$1" "$_ZB_SP_REASK" \
        "Your reply could not be used: $2" \
        "Answer again, in the form asked for above, and fix what is named. Do not do the work again: what your reply says stands, only its form was wrong." \
        "Your reply was:" '<<<' "$reply"
    printf '>>>\n'
}

# stage_prompt_check <file> — rc 0 when the six sections appear in the contract
# order: the first line is "From the repo", and each later section follows the
# one before it.
stage_prompt_check() {
    local f="$1"
    [[ -s "$f" ]] || return 1
    local _sp_first=""; IFS= read -r _sp_first < "$f" || true
    [[ "$_sp_first" == "$_ZB_SP_REPO" ]] || return 1
    awk -v h1="$_ZB_SP_OWN" -v h2="$_ZB_SP_JUDGE" -v h3="$_ZB_SP_PREV" \
        -v h4="$_ZB_SP_LIMITS" -v h5="$_ZB_SP_RULES" '
        BEGIN { want[1]=h1; want[2]=h2; want[3]=h3; want[4]=h4; want[5]=h5; n=1 }
        n <= 5 && $0 == want[n] { n++ }
        END { exit(n == 6 ? 0 : 1) }' "$f"
}

# _sp_cut_between_v <var> <text> <begin> <end> — <text> without each <begin> to
# the <end> after it (a <begin> with no <end> after it dropped, its text kept).
# No part of the text is copied once per <begin>, and no pattern is matched
# along it: either cost a long text seconds a call.
_sp_cut_between_v() {
    local -n _scb="$1"; local LC_ALL=C _scb_s _scb_x="" _scb_y="" _scb_p _scb_q="" _scb_i _scb_r
    _scb="$2"; [[ "$2" == *"$3"* ]] || return 0
    # <begin> and <end> each made a byte the text does not hold, then split on
    # those, rather than searched for part by part along the rest of the text.
    for _scb_s in $'\x01' $'\x06' $'\x07' $'\x08' $'\x0b' $'\x0c' $'\x0e' $'\x0f' $'\x10' $'\x11' $'\x12' \
                  $'\x13' $'\x14' $'\x15' $'\x16' $'\x17' $'\x18' $'\x19' $'\x1a' $'\x1b' $'\x1c' $'\x1d' $'\x1f'; do
        [[ "$2" == *"$_scb_s"* ]] && continue
        [[ -z "$_scb_x" ]] && _scb_x="$_scb_s" || { _scb_y="$_scb_s"; break; }
    done
    if [[ -z "$_scb_y" ]]; then   # a text holding every spare byte: part by part
        _scb=""; _scb_r="$2"
        while [[ "$_scb_r" == *"$3"* ]]; do
            _scb_p="${_scb_r%%"$3"*}"; _scb+="$_scb_p"; _scb_r="${_scb_r:${#_scb_p}+${#3}}"
            [[ "$_scb_r" == *"$4"* ]] || continue
            _scb_p="${_scb_r%%"$4"*}"; _scb_r="${_scb_r:${#_scb_p}+${#4}}"
        done
        _scb+="$_scb_r"; return 0
    fi
    local -a _scb_w=() _scb_a=(); local IFS="$_scb_y"
    _scb_p="${2//"$3"/$_scb_x}"
    mapfile -t -d "$_scb_x" _scb_w <<< "${_scb_p//"$4"/$_scb_y}"; _scb_w[-1]="${_scb_w[-1]%$'\n'}"
    _scb="${_scb_w[0]//$_scb_y/$4}"
    for (( _scb_i = 1; _scb_i < ${#_scb_w[@]}; _scb_i++ )); do
        mapfile -t -d "$_scb_y" _scb_a <<< "${_scb_w[_scb_i]}"; _scb_a[-1]="${_scb_a[-1]%$'\n'}"
        if (( ${#_scb_a[@]} > 1 )); then _scb_p="${_scb_a[*]:1}"; _scb+="${_scb_p//$_scb_y/$4}"; _scb_q=""
        else _scb_q+="${_scb_w[_scb_i]}"; fi
    done
    _scb+="$_scb_q"
}
