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
# In two parts, the name with its delimiter and the value, so that the masking of
# a read result (#2660) can take out the value alone.
_ZB_SECRET_CRED_KEY_RE=$'(api[_-]?key|secret|token|password|passwd)[\'"]?[[:space:]]*[:=][[:space:]]*'
_ZB_SECRET_CRED_VAL_RE=$'[^$\'"[:space:](),][^[:space:]\'"(),]{7,}'
_ZB_SECRET_CRED_RE="${_ZB_SECRET_CRED_KEY_RE}[\"']?${_ZB_SECRET_CRED_VAL_RE}"
# Where a private key ends.
_ZB_SECRET_PEM_END_RE="-----""END [A-Z0-9 ]*PRIVATE"" KEY-----"

# ─── zbuild_mask_secrets_jq <program> [jq args...] (#2660, ADR-004) ──────────
# jq over stdin, where zb_mask_secrets is a JSON value with every detected value
# in every string replaced by <secret>, its shape and keys kept. A match is
# widened to the whole value: a private key through its END line (or the end of
# the string), a credential to its closing quote (one that no letter or digit
# follows directly, and no backslash escapes), or else to the next white space. The private key goes first, so no other pattern cuts its BEGIN line.
read -r -d '' _ZB_SECRET_MASK_JQ <<'JQ' || true
def zb_mask_secrets: walk(if type != "string" then . else
    gsub($pem + "(?:[\\s\\S]*?" + $pem_end + "|[\\s\\S]*)"; "<secret>")
    | gsub($gh; "<secret>")
    | gsub($aws; "<secret>")
    | gsub("(?<k>" + $key + ")(?<q>[\"'])(?=" + $val + ")(?:\\\\.|\\k<q>(?=\\w)|(?!\\k<q>)[^\\n])*"; "\(.k)\(.q)<secret>"; "i")
    | gsub("(?<k>" + $key + ")" + $val + "[^[:space:]]*"; "\(.k)<secret>"; "i")
    end);
JQ
zbuild_mask_secrets_jq() {
    local _zmj_p="$1"; shift
    jq "$@" --arg pem "$_ZB_SECRET_PEM_RE" --arg pem_end "$_ZB_SECRET_PEM_END_RE" \
        --arg gh "$_ZB_SECRET_GH_RE" --arg aws "$_ZB_SECRET_AWS_RE" \
        --arg key "$_ZB_SECRET_CRED_KEY_RE" --arg val "$_ZB_SECRET_CRED_VAL_RE" \
        "$_ZB_SECRET_MASK_JQ $_zmj_p"
}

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
