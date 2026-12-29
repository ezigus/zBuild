#!/usr/bin/env bash
# scripts/lib/secret-patterns.sh — the one definition of "does this text look
# like a credential?"
#
# Extracted from plugins/tool/secret-scan (#1755) because a SECOND consumer
# appeared: the persist stage (#1071) pushes a run's artifacts to a remote, and
# "about to leave this machine" is exactly when this question needs asking.
#
# Extracted rather than cross-called, per #1809's precedent — a boundary whose
# two halves disagree about what counts as a secret is not a boundary. The
# patterns were calibrated against this repository in #1755 (the issue's premise
# was false until they were MEASURED, not read), so they must not drift.
#
# NOTE: `apply_scope_redaction` is NOT this. That is a SCOPE filter for
# LLM-bound text — it restricts which file paths a prompt may mention. It does
# not scrub credentials, and reaching for it here would be security theatre.

[[ -n "${_ZBUILD_SECRET_PATTERNS_LOADED:-}" ]] && return 0
_ZBUILD_SECRET_PATTERNS_LOADED=1

# The patterns, defined once for the per-content scan and the whole-dir
# prefilter. AWS access-key id: AKIA followed by exactly 16 base32-ish chars.
_ZB_SECRET_AWS_RE='AKIA[0-9A-Z]{16}'
# #2588: GitHub's own tokens — a CI job's GITHUB_TOKEN is ghs_ (#2532 run
# 45102665787 printed one into a test summary). Case matters: the prefixes are
# lower case, the body is 36+ characters.
_ZB_SECRET_GH_RE='(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})'
# PEM private-key header (-----BEGIN ... PRIVATE KEY-----), fragments joined
# to keep the literal out of this source file.
_ZB_SECRET_PEM_RE="-----""BEGIN [A-Z0-9 ]*PRIVATE"" KEY-----"
# High-entropy credential assignment (quoted or unquoted, #1755), matched
# case-insensitively. The value must be a single contiguous run of >=8
# non-space characters, and the whitespace exclusion is what makes the rest of
# the guard hold: `[[:space:]]*` can match zero characters, so without it the
# leading `[^$...]` happily consumes the space in `token: ${{ secrets.X }}` and
# the variable-reference exclusion is defeated — that alone flagged every
# workflow env block in this repo. Parens and commas are excluded too: no real
# credential contains them, but `token = substr(rest, RSTART)` does. 8-char
# minimum keeps bare `keyword=` references from matching. The optional quote
# BEFORE the delimiter is for JSON keys: `"api_key": "v..."`.
_ZB_SECRET_CRED_RE=$'(api[_-]?key|secret|token|password|passwd)[\'"]?[[:space:]]*[:=][[:space:]]*[\'"]?[^$\'"[:space:](),][^[:space:]\'"(),]{7,}'

# ─── zbuild_mask_secrets_v <var> <text> (#2582) ──────────────────────────────
# <text> with each match of the patterns above replaced by <secret>, by the
# shell: for words that leave the machine (a run's stop reason) and program
# output the run keeps. The patterns are the scan's, matched case-insensitively
# as the credential one is, byte by byte (a byte that is no text in the locale
# hides nothing after it). A private key is masked from its first line through
# its last (to the text's end when it has none). The rest is read in one pass,
# left to right, a window at a time, each window ending only at a newline: no
# pattern crosses one, so no match is split, and no text is read again.
_ZB_SECRET_ANY_RE="($_ZB_SECRET_GH_RE|$_ZB_SECRET_AWS_RE|$_ZB_SECRET_PEM_RE|$_ZB_SECRET_CRED_RE)"
_ZB_SECRET_PEM_END_RE="-----""END [A-Z0-9 ]*PRIVATE"" KEY-----"
zbuild_mask_secrets_v() {
    local LC_ALL=C
    local -n _zms="$1"; local _zms_t="$2" _zms_nc=0 _zms_o="" _zms_w _zms_e _zms_m _zms_p
    shopt -q nocasematch && _zms_nc=1
    shopt -s nocasematch
    # Private keys first, whole: they are rare, and span lines.
    while [[ "$_zms_t" =~ $_ZB_SECRET_PEM_RE ]]; do
        _zms_m="${BASH_REMATCH[0]}"; _zms_p="${_zms_t%%"$_zms_m"*}"; _zms_t="${_zms_t:${#_zms_p}+${#_zms_m}}"
        if [[ "$_zms_t" =~ $_ZB_SECRET_PEM_END_RE ]]; then _zms_e="${_zms_t%%"${BASH_REMATCH[0]}"*}"; _zms_t="${_zms_t:${#_zms_e}+${#BASH_REMATCH[0]}}"
        else _zms_t=""; fi
        _zms_o+="$_zms_p<secret>"
    done
    _zms_t="$_zms_o$_zms_t"; _zms_o=""
    if [[ "$_zms_t" =~ $_ZB_SECRET_ANY_RE ]]; then
        # Read one window after another, never at an offset: a substring at a
        # growing offset costs as much as the text before it, so the whole
        # costs the square of its size. The here-string adds one newline, taken off at the end.
        while IFS= read -r -d '' -N 16384 _zms_w || [[ -n "$_zms_w" ]]; do
            # 16 KiB, then on to a newline, however far.
            if [[ "$_zms_w" != *$'\n' ]]; then
                if IFS= read -r _zms_e; then _zms_w+="$_zms_e"$'\n'; else _zms_w+="$_zms_e"; fi
            fi
            while [[ "$_zms_w" =~ $_ZB_SECRET_ANY_RE ]]; do
                _zms_m="${BASH_REMATCH[0]}"; _zms_p="${_zms_w%%"$_zms_m"*}"
                _zms_o+="$_zms_p<secret>"; _zms_w="${_zms_w:${#_zms_p}+${#_zms_m}}"
            done
            _zms_o+="$_zms_w"; _zms_w=""
        done <<< "$_zms_t"
        _zms_t="${_zms_o%$'\n'}"
    fi
    (( _zms_nc )) || shopt -u nocasematch
    _zms="$_zms_t"
}

# ─── zbuild_secret_rule_v <var> <content> ────────────────────────────────────
# Sets <var> to the finding KIND and returns 0 when the content looks like it
# carries a credential; empty and 1 when it does not. Matched in the shell (the
# patterns are POSIX ERE, as grep -E reads them): no process a line.
zbuild_secret_rule_v() {
    # Byte by byte: a byte that is not text in the locale hides nothing after it.
    local LC_ALL=C
    local -n _zsr="$1"; local _c="${2-}" _nc=""
    _zsr=""
    if [[ "$_c" =~ $_ZB_SECRET_GH_RE ]]; then _zsr=github_token
    elif [[ "$_c" =~ $_ZB_SECRET_AWS_RE ]]; then _zsr=aws_access_key_id
    elif [[ "$_c" =~ $_ZB_SECRET_PEM_RE ]]; then _zsr=private_key_header
    else
        shopt -q nocasematch && _nc=1
        shopt -s nocasematch
        [[ "$_c" =~ $_ZB_SECRET_CRED_RE ]] && _zsr=credential_assignment
        [[ -n "$_nc" ]] || shopt -u nocasematch
    fi
    [[ -n "$_zsr" ]]
}

# ─── zbuild_scan_secret_content <content> ────────────────────────────────────
# Echo a finding KIND and return 0 when the content looks like it carries a
# credential; return 1 (silent) when it does not.
zbuild_scan_secret_content() {
    local _r
    zbuild_secret_rule_v _r "${1-}" || return 1
    printf '%s' "$_r"
}

# ─── zbuild_secret_candidate_files <dir> ─────────────────────────────────────
# Every text file under <dir> that a pattern matches, NUL-separated: two greps
# over the whole dir (the credential pattern is the case-insensitive one), so a
# clean dir costs nothing per file. Binary files are skipped (-I).
zbuild_secret_candidate_files() {
    grep -rIl --null -E -e "$_ZB_SECRET_GH_RE" -e "$_ZB_SECRET_AWS_RE" -e "$_ZB_SECRET_PEM_RE" -- "$1" 2>/dev/null
    grep -rIl --null -iE -e "$_ZB_SECRET_CRED_RE" -- "$1" 2>/dev/null
    return 0
}

# ─── zbuild_secret_line_allowlisted <line> ───────────────────────────────────
# The inline opt-out both the secret-scan gate and persist honour (the common
# detect-secrets idiom), so a deliberate fixture is allowed in one place.
zbuild_secret_line_allowlisted() {
    case "${1-}" in
        *"allowlist secret"* | *"secret-scan:allow"*) return 0 ;;
    esac
    return 1
}

# ─── zbuild_secret_matching_lines <content> ──────────────────────────────────
# Each line of <content> that zbuild_scan_secret_content flags on its own. Lets
# a caller judge a finding line by line instead of condemning the whole file.
zbuild_secret_matching_lines() {
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        zbuild_scan_secret_content "$line" >/dev/null && printf '%s\n' "$line"
    done <<< "${1-}"
    return 0
}

# ─── zb_keep_output <dest> <write|append> <cap> <src>... ─────────────────────
# The one writer of program output the run keeps (ADR-004 §6): the sources'
# text, masked with the patterns above, written or appended to <dest>, and
# with <cap> over 0 cut to its last <cap> bytes at a line's start, the whole
# of it masked before it is cut, so no secret is split by the cut. A NUL byte is left out,
# never what follows it. Output nothing keeps (<dest> empty or /dev/null) is
# not read. rc 1 when <dest> cannot be written.
zb_keep_output() {
    local _ko_dest="$1" _ko_mode="$2" _ko_cap="$3" _ko_f _ko_all="" _ko_p
    local -a _ko_parts=()
    shift 3
    [[ -n "$_ko_dest" && "$_ko_dest" != /dev/null ]] || return 0
    for _ko_f in "$@"; do
        [[ -r "$_ko_f" ]] || continue
        mapfile -d '' _ko_parts < "$_ko_f"
        for _ko_p in ${_ko_parts[@]+"${_ko_parts[@]}"}; do _ko_all+="$_ko_p"; done
    done
    zb_keep_output_text "$_ko_dest" "$_ko_mode" "$_ko_cap" "$_ko_all"
}

# zb_keep_output_text <dest> <write|append> <cap> <text> — the same, from text.
zb_keep_output_text() {
    local LC_ALL=C
    local _kt_d="$1" _kt_cap="${3:-0}" _kt="$4" _kt_n _kt_old=""
    [[ -n "$_kt_d" && "$_kt_d" != /dev/null ]] || return 0
    [[ "$_kt_cap" =~ ^[0-9]+$ ]] || _kt_cap=0
    if [[ "$2" == append && "$_kt_cap" -gt 0 && -r "$_kt_d" ]]; then
        # What is there is already masked: it is cut with what is added.
        IFS= read -r -d '' _kt_old < "$_kt_d" || true
    fi
    _kt_n=$(( ${#_kt_old} + ${#_kt} ))
    # Every byte is masked before any cut: a secret is never split by one.
    zbuild_mask_secrets_v _kt "$_kt"
    _kt="$_kt_old$_kt"
    if (( _kt_cap > 0 && ${#_kt} > _kt_cap )); then
        _kt="${_kt: -$_kt_cap}"; [[ "$_kt" == *$'\n'* ]] && _kt="${_kt#*$'\n'}"
        printf -v _kt '[… %s of %s bytes truncated — the tail is kept, it is where a run says why]\n%s' \
            "$(( _kt_n - ${#_kt} ))" "$_kt_n" "$_kt"
        printf '%s' "$_kt" > "$_kt_d" 2>/dev/null
    elif [[ "$2" == append && -z "$_kt_old" ]]; then printf '%s' "${_kt}" >> "$_kt_d" 2>/dev/null
    else printf '%s' "$_kt" > "$_kt_d" 2>/dev/null; fi
}
