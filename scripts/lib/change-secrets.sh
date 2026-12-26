#!/usr/bin/env bash
# scripts/lib/change-secrets.sh — the engine's scan of a change for secrets
# (ADR-069 §4 §5): hardcoded secrets/credentials and .env files. No model.
# Where a secret is — file, line, rule — is reported; the value never is,
# because secrets must not spread and the finding goes back to a model.
# One scan, run by each stage that writes the repository on the files it may
# change (zb_change_secrets <repo> tests|code), so no file falls between them.
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_CHANGE_SECRETS_LOADED:-}" ]] && return 0
_ZBUILD_CHANGE_SECRETS_LOADED=1
declare -F zbuild_secret_rule_v >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/secret-patterns.sh" 2>/dev/null || true
declare -F zbuild_resolve_default_branch_v >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/default-branch.sh" 2>/dev/null || true
declare -F zb_is_test_path >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/test-paths.sh" 2>/dev/null || true

# ─── _ss_scan_content ─────────────────────────────────────────────────────────
# Conservative secret matcher for a single added line. Echoes a rule name and
# returns 0 on a match, returns 1 (silent) otherwise. The PEM header pattern is
# assembled from fragments so this file's own source never contains the literal
# header string — that would otherwise let the gate flag its own plugin.sh.
# #1071: the patterns moved to scripts/lib/secret-patterns.sh when the persist
# stage became a second consumer. This stays as the plugin-local name every
# call site in this file already uses.
_ss_scan_content() { zbuild_scan_secret_content "$@"; }

# ─── _ss_path_is_env ──────────────────────────────────────────────────────────
# True (rc=0) when the path is a real .env secrets file. Example/template
# variants (.env.example/.sample/.template/.dist) are excluded — they are the
# documented, secret-free counterparts.
# The names are one list, read by the scan and by build's prompt (ADR-069 §5).
_SS_ENV_NAMES=(.env '.env.*' '*.env')
_SS_ENV_OK=(.env.example .env.sample .env.template .env.dist '.env.*.example')
_ss_path_is_env() {
    local base="${1##*/}" p
    # shellcheck disable=SC2053  # each name is a glob
    for p in "${_SS_ENV_OK[@]}"; do [[ "$base" == $p ]] && return 1; done
    # shellcheck disable=SC2053
    for p in "${_SS_ENV_NAMES[@]}"; do [[ "$base" == $p ]] && return 0; done
    return 1
}

# ─── _ss_path_allowlisted ─────────────────────────────────────────────────────
# True when the diff path matches a glob in ZBUILD_SECRET_SCAN_ALLOWLIST_FILE
# (one pattern per line; '#' comments and blank lines ignored). The allowlist is
# the documented escape hatch for obvious test fixtures / example creds.
_ss_path_allowlisted() {
    local p="$1"
    local f="${ZBUILD_SECRET_SCAN_ALLOWLIST_FILE:-}"
    [[ -z "$f" || ! -f "$f" ]] && return 1
    local pat
    while IFS= read -r pat || [[ -n "$pat" ]]; do
        pat="${pat%$'\r'}"
        [[ -z "$pat" || "$pat" == \#* ]] && continue
        # Glob match (unquoted RHS) against the diff path.
        # shellcheck disable=SC2053
        [[ "$p" == $pat ]] && return 0
    done < "$f"
    return 1
}

# ─── _ss_line_pragma_allowlisted ──────────────────────────────────────────────
# True when the offending line carries an inline allowlist pragma. One
# definition, shared with persist's push gate (secret-patterns.sh).
_ss_line_pragma_allowlisted() {
    zbuild_secret_line_allowlisted "$1"
}

# ─── _ss_scan_diff ────────────────────────────────────────────────────────────
# Reads a unified diff on stdin and adds one `file<TAB>line<TAB>rule` record
# per finding to _SS_FOUND, in the shell. Tracks the new-file line number from @@ hunk headers; checks each
# added (+) line against _ss_scan_content and each new file path against
# _ss_path_is_env. Allowlisted paths / pragma'd lines are skipped.
_ss_scan_diff() {
    local line current_file="" new_lineno=0 hunk content rule
    while IFS= read -r line; do
        case "$line" in
            "+++ "*)
                current_file="${line#+++ }"
                current_file="${current_file#b/}"
                current_file="${current_file%$'\t'}"   # git ends a name holding a space with a tab
                [[ "$current_file" == "/dev/null" ]] && { current_file=""; continue; }
                if _ss_path_is_env "$current_file" && ! _ss_path_allowlisted "$current_file"; then
                    _SS_FOUND+=("$current_file"$'\t0\tenv_file')
                fi
                continue
                ;;
            "--- "*) continue ;;
            "@@ "*)
                # @@ -a,b +c,d @@ → start counting new-file lines at c.
                hunk="${line#@@ -}"
                hunk="${hunk#*+}"
                new_lineno="${hunk%%,*}"
                new_lineno="${new_lineno%% *}"
                [[ "$new_lineno" =~ ^[0-9]+$ ]] || new_lineno=0
                continue
                ;;
            "+"*)
                content="${line:1}"
                if [[ -n "$current_file" ]] && ! _ss_path_allowlisted "$current_file" \
                    && ! _ss_line_pragma_allowlisted "$content"; then
                    if zbuild_secret_rule_v rule "$content"; then
                        _SS_FOUND+=("$current_file"$'\t'"$new_lineno"$'\t'"$rule")
                    fi
                fi
                new_lineno=$((new_lineno + 1))
                ;;
            " "*) new_lineno=$((new_lineno + 1)) ;;
            *) : ;; # removed (-) lines and metadata advance nothing
        esac
    done
}

# zb_change_secrets <repo_root> <tests|code> — sets _ZB_CHANGE_SECRETS (one
# file<TAB>line<TAB>rule a secret, line 0 for a .env file) for the change's
# files in the test folders (tests) or every other file (code), and
# _ZB_CHANGE_SECRETS_OUTCOME: empty when the scan ran, broken when it could not
# (its code did not load, no base commit, git diff failed), with
# _ZB_CHANGE_SECRETS_WHY saying which: a change nobody scanned is not clean. The
# base is the merge-base with the trunk, else the commit the run started from.
# The change is the working tree against the base, files not yet committed
# included: a stage's own check runs before its files are committed.
zb_change_secrets() {
    local repo_root="$1" half="$2" db="" start="${ZBUILD_RUN_START_COMMIT:-}" diff_text="" f line loc ok=""
    _ZB_CHANGE_SECRETS=(); _ZB_CHANGE_SECRETS_OUTCOME=""; _ZB_CHANGE_SECRETS_WHY=""
    if ! declare -F zbuild_resolve_default_branch_v zb_is_test_path zbuild_secret_rule_v >/dev/null 2>&1 \
        || [[ -n "${_ZBUILD_CONTRACT_LOAD_ERRORS:-}" ]]; then
        _ZB_CHANGE_SECRETS_OUTCOME=broken; _ZB_CHANGE_SECRETS_WHY="the secret scan's code did not load"
        return 0
    fi
    [[ -n "$repo_root" ]] || return 0
    zbuild_resolve_default_branch_v db "$repo_root"
    if [[ -z "$db" && -z "$start" ]]; then
        _ZB_CHANGE_SECRETS_OUTCOME=broken
        _ZB_CHANGE_SECRETS_WHY="no base commit to scan the change from: the default branch was not found and the run's start commit is not set"
        return 0
    fi
    # Plain text whatever the repository or the host asks: no colour, no
    # external or converted diff, and binary files shown as text (a .env with a
    # NUL byte, a file marked -diff), each name as it is, with the usual a/ b/.
    # Bash drops a NUL byte, with a warning. `--merge-base` finds the base
    # itself (the remote's default branch, then the local one): no lookup first.
    local -a dcmd=(git -C "$repo_root" -c color.ui=never -c core.quotePath=false diff --no-color --no-ext-diff
        --no-textconv --no-renames --src-prefix=a/ --dst-prefix=b/ -a) last=()
    local -a ucmd=(git -C "$repo_root" -c core.quotePath=false ls-files -z --others --exclude-standard)
    local -a untracked=() tries=()
    [[ -z "$db" ]] || tries=("--merge-base origin/$db" "--merge-base $db")
    [[ -z "$start" ]] || tries+=("$start")
    for f in "${tries[@]}"; do
        # shellcheck disable=SC2206  # the try's words: an option and a commit
        last=("${dcmd[@]}" $f)
        { diff_text="$("${last[@]}" 2>/dev/null)"; } 2>/dev/null && { ok=1; break; }
    done
    if [[ -z "$ok" ]]; then
        _ZB_CHANGE_SECRETS_OUTCOME=broken
        _ZB_CHANGE_SECRETS_WHY="no base commit to scan the change from, or git diff could not produce it: $("${last[@]}" 2>&1 >/dev/null | tr '\n' ' ')"
        return 0
    fi
    if ! mapfile -d '' -t untracked < <("${ucmd[@]}" 2>/dev/null) || ! wait $!; then
        _ZB_CHANGE_SECRETS_OUTCOME=broken; _ZB_CHANGE_SECRETS_WHY="git could not list the files not yet added"
        return 0
    fi
    # A file not yet added is read whole, as a diff that adds it.
    for f in ${untracked[@]+"${untracked[@]}"}; do
        [[ -f "$repo_root/$f" ]] || continue
        diff_text+=$'\n'"+++ b/$f"$'\n@@ -0,0 +1 @@'
        while IFS= read -r line || [[ -n "$line" ]]; do diff_text+=$'\n'"+$line"; done < "$repo_root/$f" 2>/dev/null
    done
    _SS_FOUND=()
    _ss_scan_diff <<< "$diff_text"
    for loc in ${_SS_FOUND[@]+"${_SS_FOUND[@]}"}; do
        f="${loc%%$'\t'*}"
        if zb_is_test_path "$f" "$repo_root"; then [[ "$half" == tests ]] || continue
        else [[ "$half" == code ]] || continue; fi
        _ZB_CHANGE_SECRETS+=("$loc")
    done
    return 0
}
