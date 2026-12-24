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
# shell: for words that leave the machine (a run's stop reason). The patterns
# are the scan's, matched case-insensitively as the credential one is.
zbuild_mask_secrets_v() {
    local -n _zms="$1"; local _zms_t="$2" _zms_re _zms_nc=0
    shopt -q nocasematch && _zms_nc=1
    shopt -s nocasematch
    for _zms_re in "$_ZB_SECRET_GH_RE" "$_ZB_SECRET_AWS_RE" "$_ZB_SECRET_PEM_RE" "$_ZB_SECRET_CRED_RE"; do
        while [[ "$_zms_t" =~ $_zms_re ]]; do _zms_t="${_zms_t/"${BASH_REMATCH[0]}"/<secret>}"; done
    done
    (( _zms_nc )) || shopt -u nocasematch
    _zms="$_zms_t"
}

# ─── zbuild_secret_rule_v <var> <line> ───────────────────────────────────────
# The rule one line breaks (github_token, aws_access_key_id, private_key_header,
# credential_assignment), or empty with rc 1: by the shell, no process
# (ADR-065). The patterns are the scan's; only the credential one ignores case.
zbuild_secret_rule_v() {
    local -n _zsr="$1"; local _zsr_l="$2" _zsr_nc=0
    # Bytes, not characters: a byte that is not UTF-8 hides no match (the
    # patterns are ASCII), in any locale.
    local LC_ALL=C
    _zsr=""
    if [[ "$_zsr_l" =~ $_ZB_SECRET_GH_RE ]]; then _zsr=github_token
    elif [[ "$_zsr_l" =~ $_ZB_SECRET_AWS_RE ]]; then _zsr=aws_access_key_id
    elif [[ "$_zsr_l" =~ $_ZB_SECRET_PEM_RE ]]; then _zsr=private_key_header
    else
        shopt -q nocasematch && _zsr_nc=1
        shopt -s nocasematch
        [[ "$_zsr_l" =~ $_ZB_SECRET_CRED_RE ]] && _zsr=credential_assignment
        (( _zsr_nc )) || shopt -u nocasematch
    fi
    [[ -n "$_zsr" ]]
}

# ─── zbuild_scan_secret_content <content> ────────────────────────────────────
# Echo a finding KIND and return 0 when the content looks like it carries a
# credential; return 1 (silent) when it does not.
zbuild_scan_secret_content() {
    local content="$1"

    if grep -qE -- "$_ZB_SECRET_GH_RE" <<< "$content"; then
        printf 'github_token'
        return 0
    fi

    if grep -qE -- "$_ZB_SECRET_AWS_RE" <<< "$content"; then
        printf 'aws_access_key_id'
        return 0
    fi

    if grep -qE -- "$_ZB_SECRET_PEM_RE" <<< "$content"; then
        printf 'private_key_header'
        return 0
    fi

    if grep -qiE -- "$_ZB_SECRET_CRED_RE" <<< "$content"; then
        printf 'credential_assignment'
        return 0
    fi

    return 1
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

# ─── zbuild_secret_path_is_env <path> ─────────────────────────────────────────
# True when the path names a real .env secrets file; the example and template
# variants are the documented, secret-free counterparts. One list, read by the
# scans and by build's prompt (ADR-069 §4, §5).
_SS_ENV_NAMES=(.env '.env.*' '*.env')
_SS_ENV_OK=(.env.example .env.sample .env.template .env.dist '.env.*.example')
zbuild_secret_path_is_env() {
    local base="${1##*/}" p
    # shellcheck disable=SC2053  # each name is a glob
    for p in "${_SS_ENV_OK[@]}"; do [[ "$base" == $p ]] && return 1; done
    # shellcheck disable=SC2053
    for p in "${_SS_ENV_NAMES[@]}"; do [[ "$base" == $p ]] && return 0; done
    return 1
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

# ─── zbuild_secret_path_allowlisted <path> ───────────────────────────────────
# True when the path matches a glob in ZBUILD_SECRET_SCAN_ALLOWLIST_FILE (one
# a line; '#' comments and blank lines ignored): the escape hatch for fixtures.
zbuild_secret_path_allowlisted() {
    local p="$1" f="${ZBUILD_SECRET_SCAN_ALLOWLIST_FILE:-}" pat
    [[ -n "$f" && -f "$f" ]] || return 1
    while IFS= read -r pat || [[ -n "$pat" ]]; do
        pat="${pat%$'\r'}"
        [[ -z "$pat" || "$pat" == \#* ]] && continue
        # shellcheck disable=SC2053  # the glob is meant to match
        [[ "$p" == $pat ]] && return 0
    done < "$f"
    return 1
}

# ─── zbuild_secret_scan_diff ─────────────────────────────────────────────────
# Reads a unified diff on stdin (git diff -a --no-renames, a/ b/ prefixes) and
# prints one `file<TAB>line<TAB>rule` record per finding: each added line
# against the patterns, each file the diff adds or changes against the .env
# rule. A file's name is read from its "diff --git" line, which holds it twice
# (with --no-renames, both alike), so an empty file, a header git quotes and a
# "+++" line inside a hunk all name it right. ZB_SECRET_SKIP_GLOBS leaves out
# the files they match, save those keyed in ZB_SECRET_KEEP;
# ZB_SECRET_ONLY_GLOBS reads only the files they match.
ZB_SECRET_SKIP_GLOBS=(); ZB_SECRET_ONLY_GLOBS=()
declare -gA ZB_SECRET_KEEP=()
_zb_secret_glob() {
    local _p="$1" _g; shift
    # shellcheck disable=SC2053  # each is a glob
    for _g in "$@"; do [[ "$_p" == $_g ]] && return 0; done
    return 1
}
# _zb_git_unquote_v <var> <"quoted"> — git's C-style quoted name, as it is.
_zb_git_unquote_v() {
    local -n _zgu="$1"; local LC_ALL=C _s="${2:1:${#2}-2}" _c _ch; local -i _i=0
    _zgu=""
    while (( _i < ${#_s} )); do
        _c="${_s:_i:1}"
        # shellcheck disable=SC1003  # a lone backslash
        if [[ "$_c" != '\' ]]; then _zgu+="$_c"; _i+=1; continue; fi
        _c="${_s:_i+1:1}"
        # shellcheck disable=SC2059  # the format is the octal escape git wrote
        case "$_c" in
            [0-7]) printf -v _ch "\\${_s:_i+1:3}"; _zgu+="$_ch"; _i+=4; continue ;;
            n) _zgu+=$'\n' ;; t) _zgu+=$'\t' ;; a) _zgu+=$'\a' ;; b) _zgu+=$'\b' ;;
            f) _zgu+=$'\f' ;; r) _zgu+=$'\r' ;; v) _zgu+=$'\v' ;; *) _zgu+="$_c" ;;
        esac
        _i+=2
    done
}
# _zb_secret_name_v <var> <"diff --git" line> — the file's name, or "" when the
# scan leaves it out.
_zb_secret_name_v() {
    local -n _zsn="$1"; local LC_ALL=C _r="${2#diff --git }"
    if [[ "$_r" == \"* ]]; then _zb_git_unquote_v _zsn "${_r:0:(${#_r}-1)/2}"; _zsn="${_zsn#a/}"
    else _zsn="${_r:2:(${#_r}-1)/2-2}"; fi
    if { (( ${#ZB_SECRET_ONLY_GLOBS[@]} )) && ! _zb_secret_glob "$_zsn" "${ZB_SECRET_ONLY_GLOBS[@]}"; } \
        || { (( ${#ZB_SECRET_SKIP_GLOBS[@]} )) && [[ -z "${ZB_SECRET_KEEP[$_zsn]:-}" ]] \
            && _zb_secret_glob "$_zsn" "${ZB_SECRET_SKIP_GLOBS[@]}"; } \
        || zbuild_secret_path_allowlisted "$_zsn"; then _zsn=""; fi
    return 0
}
zbuild_secret_scan_diff() {
    local line f="" n=0 hunk rule hd=0 env=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            "diff --git "*)
                (( env )) && printf '%s\t0\tenv_file\n' "$f"
                _zb_secret_name_v f "$line"; hd=1; env=0
                [[ -n "$f" ]] && zbuild_secret_path_is_env "$f" && env=1
                continue ;;
        esac
        if (( hd )); then
            case "$line" in
                "deleted file mode"*) env=0 ;;
                "@@ "*) hd=0 ;;
            esac
            (( hd )) && continue
        fi
        case "$line" in
            "@@ "*)
                (( env )) && printf '%s\t0\tenv_file\n' "$f"; env=0
                # @@ -a,b +c,d @@ → new-file lines count from c.
                hunk="${line#@@ -}"; hunk="${hunk#*+}"; n="${hunk%%,*}"; n="${n%% *}"
                [[ "$n" =~ ^[0-9]+$ ]] || n=0 ;;
            "+"*)
                if [[ -n "$f" ]] && ! zbuild_secret_line_allowlisted "${line:1}" && zbuild_secret_rule_v rule "${line:1}"; then
                    printf '%s\t%s\t%s\n' "$f" "$n" "$rule"
                fi
                n=$((n + 1)) ;;
            " "*) n=$((n + 1)) ;;
        esac
    done
    (( env )) && printf '%s\t0\tenv_file\n' "$f"
    return 0
}
