#!/usr/bin/env bash
# scripts/lib/judge-quotes.sh — a judge's quote is checked against the file it
# names (ADR-067 §6). Sourced by judge.sh.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_JUDGE_QUOTES_LOADED:-}" ]] && return 0
_ZBUILD_JUDGE_QUOTES_LOADED=1

# ─── Quotes (§3) ─────────────────────────────────────────────────────────────

# judge_problems_join_v <var> <array> — a check's problems as one line, "; "
# between them, each exactly as written (#2598): a quote's `;` is the quote's.
judge_problems_join_v() {
    local -n _jpj_out="$1" _jpj_in="$2"; local _jpj_i
    _jpj_out=""
    for _jpj_i in ${_jpj_in[@]+"${_jpj_in[@]}"}; do _jpj_out+="${_jpj_out:+; }$_jpj_i"; done
}

# _judge_words_v <var> <text> — the text with every run of spacing one space; a
# carriage return is spacing (#2579: a CRLF quote is the lines it quotes).
_judge_words_v() {
    local -n _jwo="$1"; local -a _jww=()
    IFS=$' \t\n' read -r -d '' -a _jww <<< "${2//$'\r'/ }" || true
    _jwo="${_jww[*]}"
}

# _judge_marks_v <var> <text> — the text with the marks a quote may add or drop
# left out: `*`, `_` and backticks (#2472), and quote marks, straight and curly,
# and the apostrophe (#2527: on #1805 run 43130129438 a judge quoted with no
# quote marks, as asked, and every answer was refused). The curly ones are
# replaced one by one, so no locale can split them.
_judge_marks_v() {
    local -n _jmk="$1"
    _jmk="${2//[*_\`\"\']/}"; _jmk="${_jmk//“/}"; _jmk="${_jmk//”/}"; _jmk="${_jmk//‘/}"; _jmk="${_jmk//’/}"
}

# _judge_unescape_v <var> <quote> — the quote with each escape a model writes
# read as the character it stands for: \\ as one backslash, and a backslash
# before any other character (\" \` \$ \|) left out (#2487, #2525). The one
# un-escape step every quote check shares (#2573, ADR-067 §6).
_judge_unescape_v() {
    local -n _jue="$1"
    _jue="${2//\\\\/$'\x01'}"; _jue="${_jue//\\/}"; _jue="${_jue//$'\x01'/\\}"
}

# _judge_holds <text> <quote> — rc 0 when <text> holds <quote>, spacing and
# the marks _judge_marks_v leaves out aside (#2472: the issue wrote `stage *k*`,
# the judge quoted "stage k", as it reads).
# A model escapes characters it copies: \" and \\ (#2487), and \` \$ \| (#1805
# run 43093018140, #2525). Read as written first, since code holds real
# backslashes, then with each escape read as the character it stands for —
# before the marks are set aside, or "\`\`" would leave a backslash behind.
_judge_holds() {
    local _jh_t _jh_q _jh_u _jh_2="$2"
    # #2609: an elision mark (… or ...) at either end of a quote is not in the
    # line — one rule for every stage (build's step quotes had it alone).
    _jh_2="${_jh_2%"${_jh_2##*[![:space:]]}"}"; _jh_2="${_jh_2%…}"; _jh_2="${_jh_2%...}"
    _jh_2="${_jh_2#"${_jh_2%%[![:space:]]*}"}"; _jh_2="${_jh_2#…}"; _jh_2="${_jh_2#...}"
    set -- "$1" "$_jh_2"
    _judge_marks_v _jh_t "$1"; _judge_marks_v _jh_q "$2"
    _judge_words_v _jh_t "$_jh_t"; _judge_words_v _jh_q "$_jh_q"
    [[ -n "$_jh_q" ]] || return 1
    [[ " $_jh_t " == *"$_jh_q"* ]] && return 0
    [[ "$2" == *\\* ]] || return 1
    _judge_unescape_v _jh_u "$2"
    _judge_marks_v _jh_u "$_jh_u"; _judge_words_v _jh_u "$_jh_u"
    [[ -n "$_jh_u" && " $_jh_t " == *"$_jh_u"* ]]
}

# _zb_unclear_words_hold <text> <quote> — rc 0 when <text> holds <quote> as
# whole words, spacing and the marks a quote may drop aside (_judge_marks_v);
# a backslash escape is read as the character it stands for, as _judge_holds does.
_zb_unclear_words_hold() {
    local _zwh_t _zwh_q _zwh_r _zwh_pre _zwh_post _zwh_try _zwh_u
    _judge_marks_v _zwh_t "$1"; _judge_words_v _zwh_t "$_zwh_t"; _zwh_t=" $_zwh_t "
    _zwh_u="${2//\\\\/$'\x01'}"; _zwh_u="${_zwh_u//\\/}"; _zwh_u="${_zwh_u//$'\x01'/\\}"
    for _zwh_try in "$2" "$_zwh_u"; do
        _judge_marks_v _zwh_q "$_zwh_try"; _judge_words_v _zwh_q "$_zwh_q"
        [[ -n "$_zwh_q" ]] || continue
        _zwh_r="$_zwh_t"
        while [[ "$_zwh_r" == *"$_zwh_q"* ]]; do
            _zwh_pre="${_zwh_r%%"$_zwh_q"*}"; _zwh_post="${_zwh_r#*"$_zwh_q"}"
            [[ "${_zwh_pre: -1}" != [[:alnum:]] && "${_zwh_post:0:1}" != [[:alnum:]] ]] && return 0
            _zwh_r="${_zwh_r#"$_zwh_pre"?}"
        done
    done
    return 1
}

# _judge_bare_path_v <var> — the file name of a quote without the backticks or
# bold marks a model writes around it (#1805 run 42556446368): formatting is not
# the judge's to get right (#2472).
_judge_bare_path_v() {
    local -n _jbp="$1"
    while [[ "$_jbp" == [\`*]* ]]; do _jbp="${_jbp:1}"; done
    while [[ "$_jbp" == *[\`*] ]]; do _jbp="${_jbp%?}"; done
}

# _judge_quote_split <quote> — a `<file> | <text>` quote's file into _jqs_path
# and text into _jqs_txt (#2519, ADR-067 §6): rc 0 when the quote has that form,
# its file a single word. The text runs to the end, so it holds no escapes.
_judge_quote_split() {
    _jqs_path="" _jqs_txt=""
    local _q="$1"
    # A place's label (code:, test:, …; ADR-077 §9) is not the file's name.
    [[ "$_q" =~ ^[a-z]+(-[a-z]+)*:[[:space:]]+([^|]*[^[:space:]|][[:space:]]+\|.*)$ ]] && _q="${BASH_REMATCH[2]}"
    [[ "$_q" =~ ^([^|]*[^[:space:]|])[[:space:]]+\|[[:space:]]+(.*)$ ]] || return 1
    _jqs_path="${BASH_REMATCH[1]}"; _jqs_txt="${BASH_REMATCH[2]}"
    _judge_bare_path_v _jqs_path
    [[ -n "$_jqs_path" && "$_jqs_path" != *[[:space:]]* ]]
}

# _judge_closest_line_v <var> <file> <text> — the line of <file> sharing most of
# <text>'s words, as the file has it (#2598, ADR-067 §6): a re-ask shows it, so
# a near miss can be seen. One awk, run only for a quote not found; the text
# reaches it by the environment, so no escape in it is read.
_judge_closest_line_v() {
    local -n _jcl="$1"
    _jcl="$(ZB_JCL_Q="$3" awk '
        BEGIN { n = split(ENVIRON["ZB_JCL_Q"], w, /[[:space:]]+/); best = 0; bl = "" }
        { s = 0; for (i = 1; i <= n; i++) if (w[i] != "" && index($0, w[i])) s++
          if (s > best) { best = s; bl = $0 } }
        END { sub(/^[[:space:]]+/, "", bl); sub(/[[:space:]]+$/, "", bl); print substr(bl, 1, 400) }' "$2" 2>/dev/null)" || _jcl=""
}

# judge_quote_check_v <why_var> <quote> <own_words> <repo> [base_dir] — rc 0
# when <quote> is really there: `<file> | <one line>` within one line of that
# file in the repository or in the code from before the change, or the item's
# own words as they are (#2519). Otherwise rc 1 and <why_var> says what is
# wrong, to follow "<id>'s quote " in a re-ask.
judge_quote_check_v() {
    local -n _jqw="$1"
    local _judge__q="$2" _judge__own="$3" _judge__repo="${4:+${4%/}}" _judge__base="${5:+${5%/}}" _judge__path _judge__txt _judge__f _judge__seen=0
    local _jqs_path _jqs_txt _judge__body
    _jqw=""
    _judge__q="${_judge__q#"${_judge__q%%[![:space:]]*}"}"; _judge__q="${_judge__q%"${_judge__q##*[![:space:]]}"}"
    if [[ -z "$_judge__q" ]]; then
        _jqw="is not a quote: write <file> | <one line from it, copied as it is>, or the item's own words"
        return 1
    fi
    if ! _judge_quote_split "$_judge__q"; then
        if [[ "$_judge__q" =~ ^[^\"[:space:]]+:\" ]]; then
            _jqw="is not a quote: write <file> | <one line from it, copied as it is>, with no quote marks around the line"
            return 1
        fi
        # The item's own words, quote marks aside (#2527).
        _judge_holds "$_judge__own" "$_judge__q" && return 0
        _jqw="is not in the item's own words: $_judge__q"
        return 1
    fi
    _judge__path="$_jqs_path"; _judge__txt="$_jqs_txt"
    case "$_judge__path" in
        "$_judge__repo"/*) _judge__path="${_judge__path#"$_judge__repo"/}" ;;
        "${_judge__base:-/nonexistent}"/*) _judge__path="${_judge__path#"$_judge__base"/}" ;;
        /*) _jqw="names $_judge__path, which is not a file of the repository"; return 1 ;;
    esac
    if [[ "/$_judge__path/" == *"/../"* ]]; then
        _jqw="names $_judge__path, which is not a file of the repository"; return 1
    fi
    for _judge__f in "$_judge__repo/$_judge__path" ${_judge__base:+"$_judge__base/$_judge__path"}; do
        [[ -f "$_judge__f" ]] || continue
        _judge__seen=1
        _judge__body="$(<"$_judge__f")"
        # One line: a mark between the lines that no quote holds keeps a match
        # inside one. A text of several lines (a lens's JSON quote) is read whole.
        [[ "$_judge__txt" == *$'\n'* ]] || _judge__body="${_judge__body//$'\n'/ $'\x1e' }"
        _judge_holds "$_judge__body" "$_judge__txt" && return 0
    done
    if (( _judge__seen )); then
        _jqw="is not in $_judge__path, on one line: $_judge__txt"
        local _judge__near=""
        for _judge__f in "$_judge__repo/$_judge__path" ${_judge__base:+"$_judge__base/$_judge__path"}; do
            [[ -f "$_judge__f" ]] || continue
            _judge_closest_line_v _judge__near "$_judge__f" "$_judge__txt"; break
        done
        [[ -n "$_judge__near" ]] && _jqw+=" — the closest line in it is: $_judge__near"
    else
        _jqw="names $_judge__path, which is not a file of the repository"
    fi
    return 1
}

# judge_quote_path_v <var> <quote> <repo> [base] — the repository path a
# `<file> | <text>` quote names, for the files a kept answer depends on; empty
# for a quote of the item's own words.
judge_quote_path_v() {
    local -n _jqp="$1"; local _judge__repo="${3:+${3%/}}" _judge__base="${4:+${4%/}}" _jqs_path _jqs_txt _jqp_q="$2"
    _jqp=""
    _jqp_q="${_jqp_q#"${_jqp_q%%[![:space:]]*}"}"
    _judge_quote_split "$_jqp_q" || return 0
    _jqp="$_jqs_path"
    _jqp="${_jqp#"$_judge__repo"/}"; [[ -n "$_judge__base" ]] && _jqp="${_jqp#"$_judge__base"/}"
    return 0
}
