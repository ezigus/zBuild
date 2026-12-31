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
# Credential assignment, matched case-insensitively: a keyword, `=` or `:`,
# then a value, quoted or not (group 2), that zbuild_secret_value_counts judges.
# The value must be a single contiguous run of >=8 non-space characters, and
# the whitespace exclusion is what makes the rest of the guard hold:
# `[[:space:]]*` can match zero characters, so without it the leading `[^$...]`
# happily consumes the space in `token: ${{ secrets.X }}` and the
# variable-reference exclusion is defeated — that alone flagged every workflow
# env block in this repo. Parens and commas are excluded too: no real
# credential contains them, but `token = substr(rest, RSTART)` does. The
# optional quote BEFORE the delimiter is for JSON keys: `"api_key": "v..."`.
# An unquoted value also ends at `;` or `&`, the separators of an address's
# query and a connection string, so it never runs on into the next assignment.
_ZB_SECRET_CRED_KEY=$'(api[_-]?key|secret|token|password|passwd)[\'"]?[[:space:]]*[:=][[:space:]]*'
_ZB_SECRET_CRED_VAL=$'[\'"][^$\'"[:space:](),][^[:space:]\'"(),]{7,}|[^$\'"[:space:](),;&][^[:space:]\'"(),;&]{7,}\\(?'
_ZB_SECRET_CRED_RE="$_ZB_SECRET_CRED_KEY($_ZB_SECRET_CRED_VAL)"

# ─── zbuild_secret_value_counts <value> ─────────────────────────────────────
# rc 0 when a credential assignment's value (group 2 above) is a secret: the one
# place the generic rule judges one (ADR-004 §6; record-render.sh's credvalue is
# the same rule in jq). As the industry's scanners judge it: quoted, it counts;
# unquoted, a name path — names joined by `.`, `::` or `->`, or with a `[key]`,
# all of the value, with no run of 20 letters and digits (`response.json_value`,
# `cfg2.token`, `params[:api_key]`) — is code, and any
# value of hex or digits alone counts; any other when its entropy, in bits a
# byte, is at least 3.5, or for a value too short to reach that, log2 of its
# length less 0.2 — over its first 128 bytes.
_ZB_SECRET_CODE_RE='^[A-Za-z_][A-Za-z0-9_]*(((\.|::|->)[A-Za-z_][A-Za-z0-9_]*|\[:?[A-Za-z0-9_]*\])+(\(|\[)?|\()$'
zbuild_secret_value_counts() {
    local LC_ALL=C v="${1-}" n i o s=0 l t
    local -a cnt=()
    [[ -n "$v" ]] || return 1
    case "$v" in \'*|\"*) return 0 ;; esac
    # Hex or digits alone: a key, whatever its entropy, which cannot reach 3.5.
    [[ "$v" =~ ^[0-9A-Fa-f]+$ ]] && return 0
    local c="${v//\\/}"
    [[ "$c" =~ $_ZB_SECRET_CODE_RE && ! "$c" =~ [A-Za-z0-9]{20} ]] && return 1
    # Its first 128 bytes: the count's cost has a bound, whatever the value's length.
    v="${v:0:128}"; n=${#v}
    for (( i = 0; i < n; i++ )); do printf -v o '%d' "'${v:i:1}"; cnt[o]=$(( ${cnt[o]:-0} + 1 )); done
    for o in "${cnt[@]}"; do _zb_log2_k "$o"; s=$(( s + o * _zb_l2 )); done
    # Entropy × n is l·n − s; the bar, in fifths so that 0.2 is exact.
    _zb_log2_k "$n"; l=$_zb_l2; t=$(( 5 * l - 65536 < 1146880 ? 5 * l - 65536 : 1146880 ))
    (( 5 * (l * n - s) >= t * n ))
}
# _zb_log2_k <n ≥ 1> — sets _zb_l2 to log2(n) × 65536, in the shell (no process).
_zb_log2_k() {
    local x=$1 p=0 m i f=0
    while (( x >> (p + 1) )); do (( p++ )); done
    m=$(( (x << 16) >> p ))
    for (( i = 15; i >= 0; i-- )); do
        m=$(( (m * m) >> 16 ))
        if (( m >= 131072 )); then m=$(( m >> 1 )); f=$(( f | 2 ** i )); fi
    done
    _zb_l2=$(( p * 65536 + f ))
}

# The same rule in jq, for the drawing of records (record-render.sh): a value
# is judged by its UTF-8 bytes, as the shell, in the C locale, judges it.
_ZB_SECRET_CRED_JQ='def credbytes: explode | map(if . < 128 then [.] elif . < 2048 then [192 + (. / 64 | floor), 128 + . % 64]
  elif . < 65536 then [224 + (. / 4096 | floor), 128 + (. / 64 | floor) % 64, 128 + . % 64]
  else [240 + (. / 262144 | floor), 128 + (. / 4096 | floor) % 64, 128 + (. / 64 | floor) % 64, 128 + . % 64] end) | add // [];
def credvalue: length > 0 and (test("^[\"\\x27]") or test("^[0-9A-Fa-f]+$") or ((gsub("\\\\"; "") | test("^[A-Za-z_][A-Za-z0-9_]*(((\\.|::|->)[A-Za-z_][A-Za-z0-9_]*|\\[:?[A-Za-z0-9_]*\\])+(\\(|\\[)?|\\()$") and (test("[A-Za-z0-9]{20}") | not) | not)
  and (credbytes | .[:128] | length as $n | (group_by(.) | map(length | . * log2) | add) as $s | ($n | log2) as $l | ($l - $s / $n) >= ([3.5, $l - 0.2] | min))));
# The shell masker step by step: a secret is masked and the search goes on past
# it; a value that is no secret keeps its keyword, and is looked at again past it.
def credmask($m; $re; $gh; $aws): (first(match($re; "i")) // null) as $x
  | if $x == null then . else
      ($x.captures | map(select(.name != null) | {(.name): .string}) | add) as $c
      | .[:$x.offset] as $pre | .[$x.offset + $x.length:] as $post
      | if ($c.v | credvalue) or (($c.k + $c.v) | test($gh; "i") or test($aws; "i"))
        then $pre + $m + ($post | credmask($m; $re; $gh; $aws))
        else $pre + $c.k + (($c.v + $post) | credmask($m; $re; $gh; $aws)) end end;
'

# zbuild_secret_cred_v <var> <text> — <var> the first credential assignment in
# <text> that is a secret, and rc 0; empty and rc 1 when there is none.
zbuild_secret_cred_v() {
    local -n _zsc="$1"; local _zsc_l _zsc_w _zsc_m _zsc_k _zsc_v _zsc_nc=""
    _zsc=""
    shopt -q nocasematch && _zsc_nc=1
    shopt -s nocasematch
    # Each match judged on its own: one whose value is no secret is looked past
    # by its keyword only, so it hides no assignment after it. Read a window at
    # a time, each ending at a newline (no match crosses one), so a step copies
    # at most a window. The captures are copied first: the judging runs regexes.
    if [[ "${2-}" =~ $_ZB_SECRET_CRED_RE ]]; then
        _zsc_m="${BASH_REMATCH[0]}"; _zsc_v="${BASH_REMATCH[2]}"
        if zbuild_secret_value_counts "$_zsc_v"; then _zsc="$_zsc_m"
        else
            while IFS= read -r -d '' -N 16384 _zsc_l || [[ -n "$_zsc_l" ]]; do
                if [[ "$_zsc_l" != *$'\n' ]]; then
                    if IFS= read -r _zsc_w; then _zsc_l+="$_zsc_w"$'\n'; else _zsc_l+="$_zsc_w"; fi
                fi
                while [[ "$_zsc_l" =~ $_ZB_SECRET_CRED_RE ]]; do
                    _zsc_m="${BASH_REMATCH[0]}"; _zsc_k="${BASH_REMATCH[1]}"; _zsc_v="${BASH_REMATCH[2]}"
                    if zbuild_secret_value_counts "$_zsc_v"; then _zsc="$_zsc_m"; break 2; fi
                    _zsc_l="${_zsc_l#*"$_zsc_k"}"
                done
            done <<< "$2"
        fi
    fi
    [[ -n "$_zsc_nc" ]] || shopt -u nocasematch
    [[ -n "$_zsc" ]]
}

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
    local -n _zms="$1"; local _zms_t="$2" _zms_nc=0 _zms_o="" _zms_w _zms_e _zms_m _zms_p _zms_k _zms_v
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
                _zms_w="${_zms_w:${#_zms_p}+${#_zms_m}}"
                # A credential whose value is no secret keeps its keyword, and is looked at again past it.
                _zms_k=""; [[ "$_zms_m" =~ ^$_ZB_SECRET_CRED_RE$ ]] && { _zms_k="${BASH_REMATCH[1]}"; _zms_v="${BASH_REMATCH[2]}"; }
                if [[ -n "$_zms_k" ]] && ! zbuild_secret_value_counts "$_zms_v" \
                    && ! [[ "$_zms_m" =~ $_ZB_SECRET_GH_RE|$_ZB_SECRET_AWS_RE ]]; then
                    _zms_e="${_zms_m%%"$_zms_k"*}$_zms_k"
                    _zms_o+="$_zms_p$_zms_e"; _zms_w="${_zms_m#"$_zms_e"}$_zms_w"
                else _zms_o+="$_zms_p<secret>"; fi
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
    local -n _zsr="$1"; local _c="${2-}" _zsr_m=""
    _zsr=""
    if [[ "$_c" =~ $_ZB_SECRET_GH_RE ]]; then _zsr=github_token
    elif [[ "$_c" =~ $_ZB_SECRET_AWS_RE ]]; then _zsr=aws_access_key_id
    elif [[ "$_c" =~ $_ZB_SECRET_PEM_RE ]]; then _zsr=private_key_header
    else
        zbuild_secret_cred_v _zsr_m "$_c" && _zsr=credential_assignment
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
