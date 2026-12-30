#!/usr/bin/env bash
# scripts/lib/quote-check.sh — the one check every quote takes, whenever it is
# given (ADR-077 §9). A quote names its place with a label (code:,
# code-before:, test:, issue:, record:, the engine's list in
# config/quote-places.txt); the type's stage file lists the places it may
# name. The check refuses a place the type does not list, naming those it
# does in the words the prompt shows, and looks in that place with its one
# strictness: a line place, a whole line of the file (spacing aside); a words
# place, whole words. A quote with no label is read as its type's places, in order.
#
# Where it looks, as the stage hands it on (else found here, once):
#   ZB_QUOTE_REPO         the code now (ZBUILD_REPO_ROOT, else the folder)
#   ZB_QUOTE_BASE_DIR     the code before the change, checked out; else
#   ZB_QUOTE_BASE_COMMIT  its commit (the branch's merge base)
#   ZB_QUOTE_ISSUE        the issue's words
#   ZB_QUOTE_RECORDS      the records files a record: quote looks in
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_QUOTE_CHECK_LOADED:-}" ]] && return 0
_ZB_QUOTE_CHECK_LOADED=1
# shellcheck source=quote-places.sh
source "${BASH_SOURCE[0]%/*}/quote-places.sh"
# shellcheck source=judge-quotes.sh
declare -F judge_quote_check_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/judge-quotes.sh"
declare -F zb_trace_path_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/trace.sh"

# The line and the place the last quote was found in, for the caller.
# shellcheck disable=SC2034
ZB_QUOTE_LINE="" ZB_QUOTE_PLACE="" ZB_QUOTE_PATH=""
declare -gA _ZB_QC_ADDED=() _ZB_QC_RECWORDS=() _ZB_QC_SAVED=()

# zb_quote_where <name=value>… — where a stage's quotes are looked for: repo,
# base_dir, base_commit, issue, records (the files a record quote's words are
# read from when the take has not handed them on), and patch: the change as
# a patch, for a stage run with no checkout of it (ADR-067 §7); set before its take.
zb_quote_where() {
    local _a
    for _a in "$@"; do
        case "$_a" in
            repo=*) ZB_QUOTE_REPO="${_a#*=}" ;; base_dir=*) ZB_QUOTE_BASE_DIR="${_a#*=}" ;;
            base_commit=*) ZB_QUOTE_BASE_COMMIT="${_a#*=}" ;; issue=*) ZB_QUOTE_ISSUE="${_a#*=}" ;;
            patch=*) ZB_QUOTE_PATCH="${_a#*=}" ;; records=*) ZB_QUOTE_RECORDS="${_a#*=}" ;;
        esac
    done
}

# _zb_qc_base_commit_v <var> — the commit before the change, found once.
_zb_qc_base_commit_v() {
    local -n _zqb="$1"
    if [[ -z "${ZB_QUOTE_BASE_COMMIT+x}" ]]; then
        ZB_QUOTE_BASE_COMMIT=""
        declare -F zbuild_resolve_merge_base_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/merge-base.sh" 2>/dev/null
        declare -F zbuild_resolve_merge_base_v >/dev/null 2>&1 \
            && zbuild_resolve_merge_base_v ZB_QUOTE_BASE_COMMIT "${ZB_QUOTE_REPO:-${ZBUILD_REPO_ROOT:-$PWD}}" 2>/dev/null
        : "${ZB_QUOTE_BASE_COMMIT:=${ZBUILD_RUN_START_COMMIT:-}}"
    fi
    _zqb="$ZB_QUOTE_BASE_COMMIT"
}

# _zb_qc_whole <line> <text> — rc 0 when <text> is <line>, spacing and marks aside.
_zb_qc_whole() { _judge_holds "$1" "$2" && _judge_holds "$2" "$1"; }

# _zb_qc_lines <why_var> <where> <path> <text> — <text> a whole line of
# <path> now, or before the change; ZB_QUOTE_LINE the line.
# _zb_qc_patch_lines_v <var> <now|before> <path> — <path>'s lines in the
# change's patch: those it keeps and adds (now), or keeps and removes (before).
_zb_qc_patch_lines_v() {
    local -n _zpl="$1"; local _l _in="" _keep='+'
    [[ "$2" == before ]] && _keep='-'
    _zpl=""
    while IFS= read -r _l; do
        if [[ "$_l" == 'diff --git '* ]]; then [[ "$_l" == *" b/$3" ]] && _in=1 || _in=""
        elif [[ -n "$_in" && "$_l" != '+++ '* && "$_l" != '--- '* && ( "${_l:0:1}" == "$_keep" || "${_l:0:1}" == ' ' ) ]]; then _zpl+="${_l:1}"$'\n'
        fi
    done <<< "$ZB_QUOTE_PATCH"
}

_zb_qc_lines() {
    local -n _zql="$1"; local _w="$2" _p="$3" _t="$4" _repo="${ZB_QUOTE_REPO:-${ZBUILD_REPO_ROOT:-$PWD}}" _b _body _l
    _repo="${_repo%/}"
    [[ "$_p" == "$_repo"/* ]] && _p="${_p#"$_repo"/}"   # outside paths are refused by _zb_qc_in
    if [[ -n "${ZB_QUOTE_PATCH:-}" && ! -f "$_repo/$_p" ]]; then
        _zb_qc_patch_lines_v _body "$_w" "$_p"
    elif [[ "$_w" == before ]]; then
        if [[ -n "${ZB_QUOTE_BASE_DIR:-}" ]]; then
            [[ -f "$ZB_QUOTE_BASE_DIR/$_p" ]] && _body="$(<"$ZB_QUOTE_BASE_DIR/$_p")" || { _zql="names $_p, which was no file before this change"; return 1; }
        else
            _zb_qc_base_commit_v _b
            [[ -n "$_b" ]] && _body="$(git -C "$_repo" show "$_b:$_p" 2>/dev/null)" || { _zql="names $_p, which was no file before this change"; return 1; }
        fi
    else
        [[ -f "$_repo/$_p" ]] || { _zql="names $_p, which is not a file of the repository"; return 1; }
        _body="$(<"$_repo/$_p")"
    fi
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        _zb_qc_whole "$_l" "$_t" && { ZB_QUOTE_LINE="$_l"; return 0; }
    done <<< "$_body"
    _zql="is not a whole line of $_p: $_t — copy one line of it, whole"
    [[ "$_w" == before ]] && _zql="is not a whole line of $_p as it was before this change: $_t — copy one line of it, whole"
    return 1
}

# _zb_qc_saved <why_var> <path> <text> — a quote every place refused: when
# <text> is a whole line of <path> as last saved (HEAD; a stage that edits
# files saves only after its quotes are checked), the line was changed after it
# was quoted. HEAD's copy is read once a file a reply (_ZB_QC_SAVED, cleared with
# _ZB_QC_ADDED), never for a quote that is taken.
_zb_qc_saved() {
    local -n _zqs="$1"; local _l
    [[ -n "${_ZB_QC_SAVED[$2]+x}" ]] \
        || _ZB_QC_SAVED[$2]="$(git -C "${ZB_QUOTE_REPO:-${ZBUILD_REPO_ROOT:-$PWD}}" show "HEAD:$2" 2>/dev/null)"
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        _zb_qc_whole "$_l" "$3" && { _zqs="is a line you changed after quoting it: quote it as it now reads in $2"; return 0; }
    done <<< "${_ZB_QC_SAVED[$2]}"
    return 1
}

# zb_quote_added_load <file…> — the lines this change added to each <file>, by
# one git call for them all (ADR-065), for the check to read; a file whose name
# git quotes is left to its own call.
zb_quote_added_load() {
    local _repo="${ZB_QUOTE_REPO:-${ZBUILD_REPO_ROOT:-$PWD}}" _b _l _cur="" _f
    local -A _want=()
    _zb_qc_base_commit_v _b
    [[ -n "$_b" && $# -gt 0 ]] || return 0
    for _f in "$@"; do
        [[ -n "${_ZB_QC_ADDED[$_b|$_f]+x}" ]] && continue
        ( LC_ALL=C; [[ "$_f" == *[^\ -~]* || "$_f" == *[\"\\]* ]] ) && continue
        _want[$_f]=1; _ZB_QC_ADDED[$_b|$_f]=""
    done
    (( ${#_want[@]} )) || return 0
    while IFS= read -r _l; do
        if [[ "$_l" == '+++ '* ]]; then _cur="${_l#+++ b/}"; [[ "$_l" == '+++ b/'* && -n "${_want[$_cur]+x}" ]] || _cur=""
        elif [[ "$_l" == 'diff --git '* ]]; then _cur=""
        elif [[ -n "$_cur" && "$_l" == '+'* ]]; then _ZB_QC_ADDED[$_b|$_cur]+="${_l:1}"$'\x1e'
        fi
    done < <(GIT_LITERAL_PATHSPECS=1 git -C "$_repo" diff -U0 --no-color --no-ext-diff "$_b" -- "${!_want[@]}" 2>/dev/null)
}

# _zb_qc_added <why_var> <path> <text> — <text> a whole line this change
# added to <path>; ZB_QUOTE_LINE that line. With no commit before the change,
# a line of the file.
_zb_qc_added() {
    local -n _zqa="$1"; local _p="$2" _t="$3" _repo="${ZB_QUOTE_REPO:-${ZBUILD_REPO_ROOT:-$PWD}}" _b _l _c _q _u=""
    _zb_qc_base_commit_v _b
    [[ -n "$_b" ]] || { _zb_qc_lines _zqa now "$_p" "$_t"; return; }
    if [[ -z "${_ZB_QC_ADDED[$_b|$_p]+x}" ]]; then
        _c=""
        while IFS= read -r _l; do
            [[ "$_l" == '+++ '* || "$_l" != '+'* ]] || _c+="${_l:1}"$'\x1e'
        done < <(GIT_LITERAL_PATHSPECS=1 git -C "$_repo" diff -U0 --no-color --no-ext-diff "$_b" -- "$_p" 2>/dev/null)
        _ZB_QC_ADDED[$_b|$_p]="$_c"
    fi
    [[ "$_t" == *\\* ]] && _judge_unescape_v _u "$_t"
    for _q in "$_t" ${_u:+"$_u"}; do
        _c="${_ZB_QC_ADDED[$_b|$_p]}"
        while [[ -n "$_c" ]]; do
            _l="${_c%%$'\x1e'*}"; _c="${_c#*$'\x1e'}"
            _zb_qc_whole "$_l" "$_q" && { ZB_QUOTE_LINE="$_l"; return 0; }
        done
    done
    if [[ -f "$_repo/$_p" ]]; then
        # A file git does not track yet (made by this change: git diff does not
        # show it) is all lines this change added; one with added lines is tracked.
        local _was=1 _all=""; ZB_QUOTE_LINE=""
        [[ -n "${_ZB_QC_ADDED[$_b|$_p]}" ]] || git -C "$_repo" ls-files --error-unmatch -- "$_p" >/dev/null 2>&1 || _was=""
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ -n "$_was" ]] || _all+="$_l"$'\x1e'
            [[ -z "$ZB_QUOTE_LINE" ]] && _zb_qc_whole "$_l" "$_t" && ZB_QUOTE_LINE="$_l"
        done < "$_repo/$_p"
        # Its lines are kept as the ones it added, for the next quote of it.
        [[ -n "$_was" ]] || { _ZB_QC_ADDED[$_b|$_p]="$_all"; [[ -n "$ZB_QUOTE_LINE" ]] && return 0; }
        [[ -n "$ZB_QUOTE_LINE" ]] && { _zqa="is a line that was there before this change: $ZB_QUOTE_LINE — quote a line this change added"; return 1; }
    fi
    _zqa="is not a whole line this change added in $_p: $_t — copy one line you added, whole"
    return 1
}

# _zb_qc_record_words_v <var> <id> — the latest words of record <id>, from
# ZB_QUOTE_RECORDS; rc 1 when no file holds it.
_zb_qc_record_words_v() {
    local -n _zqr="$1"; local -a _fs=()
    # The words the take hands on for this quote's records (record-quote-hold.sh), else the files.
    [[ -n "${_ZB_QC_RECWORDS[$2]:-}" ]] && { _zqr="${_ZB_QC_RECWORDS[$2]}"; return 0; }
    read -r -a _fs <<< "${ZB_QUOTE_RECORDS:-}"
    (( ${#_fs[@]} )) || return 1
    declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-jq.sh"
    _zqr="$(jq "${ZB_REC_RULES_ARGS[@]}" -rn --arg i "$2" "$ZB_REC_JQ"'first(inputs | .records[]? | select(.id == $i) | rec_qwords) // empty' "${_fs[@]}" 2>/dev/null)"
    [[ -n "$_zqr" ]]
}

# _zb_qc_path_v <var> <path> — <path> as the check resolves it: no marks around
# it, no ./, a//b as a/b, the repository's own absolute prefix taken off.
_zb_qc_path_v() {
    local -n _zqp="$1"; local _r="${ZB_QUOTE_REPO:-${ZBUILD_REPO_ROOT:-$PWD}}"
    zb_trace_path_v _zqp "$2"; zb_trace_path_v _r "${_r%/}"
    [[ "$_zqp" == "$_r"/* ]] && _zqp="${_zqp#"$_r"/}"
    return 0
}

# zb_quote_landing_v <var> — where the quote zb_quote_check_v last found lands:
# its file (or record, or the issue) and its line (or words), spaced as one; two
# quotes that land in one place are one quote, however each was written.
zb_quote_landing_v() {
    local -n _zql2="$1"; local -a _w=()
    read -r -a _w <<< "$ZB_QUOTE_LINE"; _zql2="$ZB_QUOTE_PATH|${_w[*]}"
}

# _zb_qc_in <why_var> <entry> <body> <about> — <body> in the place <entry> names.
_zb_qc_in() {
    local -n _zqi="$1"; local _e="$2" _b="$3" _p="${2%%.*}" _jqs_path _jqs_txt _id _wd _says
    zb_quote_place_says_v _says "$_e"
    case "${_ZB_QP_MATCH[$_p]:-}" in
        line)
            _judge_quote_split "$_b" || { _zqi="is not $_says"; return 1; }
            # One name a file: as the check resolves it, for every comparison (ADR-077 §9).
            _zb_qc_path_v _jqs_path "$_jqs_path"; ZB_QUOTE_PATH="$_jqs_path"
            # A line quote never leaves the repository: no absolute path (its own prefix is off), no ../.
            [[ "$_jqs_path" != /* && "/$_jqs_path/" != *"/../"* ]] || { _zqi="names $_jqs_path, which is not a file of the repository"; return 1; }
            # shellcheck disable=SC2053  # a narrowing's pattern is meant to match
            [[ "$_e" != *.* || "${_ZB_QP_HOW[$_e]}" == + || "$_jqs_path" == ${_ZB_QP_HOW[$_e]} ]] \
                || { _zqi="names $_jqs_path: quote $_says"; return 1; }
            if [[ "${_ZB_QP_FILES[$_p]:-}" == tests ]]; then
                declare -F zb_is_test_path >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/test-paths.sh"
                zb_is_test_path "$_jqs_path" "${ZB_QUOTE_REPO:-${ZBUILD_REPO_ROOT:-}}" || { _zqi="names $_jqs_path, which is no test file"; return 1; }
            fi
            if [[ "${_ZB_QP_HOW[$_e]:-}" == + ]]; then _zb_qc_added _zqi "$_jqs_path" "$_jqs_txt"
            else _zb_qc_lines _zqi "${_ZB_QP_IN[$_p]}" "$_jqs_path" "$_jqs_txt"; fi ;;
        words)
            if [[ "${_ZB_QP_IN[$_p]}" == record ]]; then
                _id="$4"
                [[ "$_b" =~ ^([A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+)[[:space:]]*\|[[:space:]]*(.*)$ ]] && { _id="${BASH_REMATCH[1]}"; _b="${BASH_REMATCH[2]}"; }
                [[ -n "$_id" ]] || { _zqi="is not $_says"; return 1; }
                _zb_qc_record_words_v _wd "$_id" || { _zqi="names $_id, which is no record"; return 1; }
                _zb_unclear_words_hold "$_wd" "$_b" && { ZB_QUOTE_PATH="$_id"; ZB_QUOTE_LINE="$_b"; return 0; }
                _zqi="is not in $_id's words: \"${_b:0:100}\" — copy them from that record"; return 1
            fi
            _zb_unclear_words_hold "${ZB_QUOTE_ISSUE:-}" "$_b" && { ZB_QUOTE_PATH="issue"; ZB_QUOTE_LINE="$_b"; return 0; }
            _zqi="is not in the issue's words: \"${_b:0:100}\" — copy the issue's own words"; return 1 ;;
        *) _zqi="names $_p, a place the engine does not have"; return 1 ;;
    esac
}

# zb_quote_check_v <why_var> <quote> <entries> [about] — rc 0 when <quote> is
# in a place of <entries> (place or place.narrowing, the type's list) it may
# name; else rc 1, <why_var> what is wrong, to follow "<id>'s quote ".
# ZB_QUOTE_PLACE is the place it was found in, ZB_QUOTE_LINE its line.
# shellcheck disable=SC2034  # ZB_QUOTE_LINE and ZB_QUOTE_PLACE are the caller's
zb_quote_check_v() {
    local -n _zqc="$1"; local _zqc_q="$2" _zqc_es="$3" _zqc_ab="${4:-}" _zqc_lab="" _zqc_body _zqc_e _zqc_cand="" _zqc_forms _jqs_path _jqs_txt _zqc_w=""
    _zqc="" ZB_QUOTE_LINE="" ZB_QUOTE_PLACE="" ZB_QUOTE_PATH=""
    zb_quote_places_load || { _zqc="cannot be checked: the engine's list of places cannot be read"; return 1; }
    _zqc_q="${_zqc_q#"${_zqc_q%%[![:space:]]*}"}"; _zqc_q="${_zqc_q%"${_zqc_q##*[![:space:]]}"}"
    zb_quote_places_say_v _zqc_forms "$_zqc_es"
    [[ -n "$_zqc_q" ]] || { _zqc="is empty: quote $_zqc_forms"; return 1; }
    if [[ "$_zqc_q" =~ ^([a-z]+(-[a-z]+)*):[[:space:]]*(.*)$ && -n "${_ZB_QP_IN[${BASH_REMATCH[1]}]+x}" ]]; then
        _zqc_lab="${BASH_REMATCH[1]}"; _zqc_body="${BASH_REMATCH[3]}"
        for _zqc_e in $_zqc_es; do [[ "${_zqc_e%%.*}" == "$_zqc_lab" ]] && _zqc_cand+=" $_zqc_e"; done
        [[ -n "$_zqc_cand" ]] || { _zqc="names $_zqc_lab, a place it may not quote: quote $_zqc_forms"; return 1; }
    else
        # No label: the type's places of the quote's shape, in order.
        _zqc_body="$_zqc_q"
        local _zqc_shape=words; _judge_quote_split "$_zqc_q" && _zqc_shape=line
        for _zqc_e in $_zqc_es; do [[ "${_ZB_QP_MATCH[${_zqc_e%%.*}]:-}" == "$_zqc_shape" ]] && _zqc_cand+=" $_zqc_e"; done
        [[ -n "$_zqc_cand" ]] || { _zqc="is not $_zqc_forms"; return 1; }
    fi
    for _zqc_e in $_zqc_cand; do
        _zqc_w=""
        _zb_qc_in _zqc_w "$_zqc_e" "$_zqc_body" "$_zqc_ab" && { ZB_QUOTE_PLACE="${_zqc_e%%.*}"; return 0; }
        [[ -n "$_zqc" ]] || _zqc="$_zqc_w"
    done
    # Refused everywhere: a line of the code or a test as last saved was changed after quoting (QC8).
    if [[ -z "${ZB_QUOTE_PATCH:-}" && ( "$_zqc" == "is not a whole line this change added in "* \
        || ( "$_zqc" == "is not a whole line of "* && "$_zqc" != *" as it was before this change: "* ) ) ]] && _judge_quote_split "$_zqc_body"; then
        _zb_qc_path_v _jqs_path "$_jqs_path"; _zb_qc_saved _zqc "$_jqs_path" "$_jqs_txt"
    fi
    return 1
}
