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
# per finding to _SS_FOUND, in the shell. A file's header runs from its
# `diff --git` line to its first @@: only there is `+++ ` its name, so an added
# line that looks like a header is a line. Each added line is matched, each new
# file's name against _ss_path_is_env; allowlisted paths and lines are skipped.
# _ss_mine <file>: the file is in the half being scanned (_SS_HALF, of the repo
# _SS_GLOBS, its test folders) and not allowlisted; asked once a file, never once a line.
_ss_mine() {
    _ss_path_allowlisted "$1" && return 1
    [[ "$_SS_HALF" == all ]] && return 0
    if _zb_test_globs_match "$1" ${_SS_GLOBS[@]+"${_SS_GLOBS[@]}"}; then [[ "$_SS_HALF" == tests ]]; else [[ "$_SS_HALF" == code ]]; fi
}

# [file]: the lines on stdin are that file's, each one added (a file not yet
# added): its name is never read from the text.
_ss_scan_diff() {
    local line current_file="${1:-}" new_lineno=1 hunk content rule hdr=0
    current_file="${current_file//[[:cntrl:]]/?}"
    if [[ -n "$current_file" ]] && _ss_path_is_env "$current_file"; then
        _SS_FOUND+=("$current_file"$'\t0\tenv_file')
    fi
    while IFS= read -r line; do
        if [[ "$line" == "diff --git "* ]]; then hdr=1; current_file=""; continue; fi
        if [[ "$line" == "@@ "* ]]; then
            hdr=0
            # @@ -a,b +c,d @@ → start counting new-file lines at c.
            hunk="${line#@@ -}"; hunk="${hunk#*+}"
            new_lineno="${hunk%%,*}"; new_lineno="${new_lineno%% *}"
            [[ "$new_lineno" =~ ^[0-9]+$ ]] || new_lineno=0
            continue
        fi
        if (( hdr )); then
            [[ "$line" == "+++ "* ]] || continue
            current_file="${line#+++ }"
            current_file="${current_file%$'\t'}"   # git ends a name holding a space with a tab
            # A name git still quotes (a quote, a backslash, a control
            # character) is read back as it is.
            if [[ "$current_file" == \"*\" ]]; then
                current_file="${current_file:1:${#current_file}-2}"
                printf -v current_file '%b' "${current_file//\\\"/\"}"   # json-text-ok: a name git quotes, not JSON
            fi
            current_file="${current_file#b/}"
            # A file of the other half, or allowlisted: its lines are not read.
            if [[ "$current_file" == "/dev/null" ]] || ! _ss_mine "$current_file"; then current_file=""; continue; fi
            # A tab or a line break in a name would split the finding's fields.
            current_file="${current_file//[[:cntrl:]]/?}"
            if _ss_path_is_env "$current_file"; then
                _SS_FOUND+=("$current_file"$'\t0\tenv_file')
            fi
            continue
        fi
        case "$line" in
            "+"*)
                content="${line:1}"
                if [[ -n "$current_file" ]] && ! _ss_line_pragma_allowlisted "$content"; then
                    if zbuild_secret_rule_v rule "$content"; then
                        _SS_FOUND+=("$current_file"$'\t'"$new_lineno"$'\t'"$rule")
                    fi
                fi
                new_lineno=$((new_lineno + 1))
                ;;
            " "*) new_lineno=$((new_lineno + 1)) ;;
            *) : ;; # removed (-) lines advance nothing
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
    local repo_root="$1" half="$2" db="" start="${ZBUILD_RUN_START_COMMIT:-}" diff_text="" f line ok="" mb=""
    _ZB_CHANGE_SECRETS=(); _ZB_CHANGE_SECRETS_OUTCOME=""; _ZB_CHANGE_SECRETS_WHY=""
    if ! declare -F zbuild_resolve_default_branch_v zb_test_path_globs_v _zb_test_globs_match zbuild_secret_rule_v >/dev/null 2>&1; then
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
    local seen=""
    for f in "${tries[@]}"; do
        # shellcheck disable=SC2206  # the try's words: an option and a commit
        last=("${dcmd[@]}" $f)
        if { diff_text="$("${last[@]}" 2>/dev/null)"; } 2>/dev/null; then
            ok=1
            break
        fi
        # A base that exists but whose diff git could not produce: the change
        # is never scanned from another base instead. git diff --merge-base
        # refuses two merge-bases; git merge-base names one, tried once.
        if [[ "$f" == --merge-base* ]]; then
            mb="$(git -C "$repo_root" merge-base "${f#--merge-base }" HEAD 2>/dev/null)" || continue
            last=("${dcmd[@]}" "$mb")
            if { diff_text="$("${last[@]}" 2>/dev/null)"; } 2>/dev/null; then ok=1; break; fi
        fi
        seen=1; break
    done
    if [[ -z "$ok" ]]; then
        # Which: no base to start from, or git could not produce the diff.
        _ZB_CHANGE_SECRETS_OUTCOME=broken
        if [[ -n "$seen" ]]; then
            _ZB_CHANGE_SECRETS_WHY="git diff could not produce the change: $("${last[@]}" 2>&1 >/dev/null | tr '\n' ' ')"
        else
            _ZB_CHANGE_SECRETS_WHY="no base commit to scan the change from: the branch shares no commit with the default branch and the run's start commit is not set"
        fi
        return 0
    fi
    if ! mapfile -d '' -t untracked < <("${ucmd[@]}" 2>/dev/null) || ! wait $!; then
        _ZB_CHANGE_SECRETS_OUTCOME=broken; _ZB_CHANGE_SECRETS_WHY="git could not list the files not yet added"
        return 0
    fi
    _SS_FOUND=(); _SS_HALF="$half"; _SS_GLOBS=()
    # The list of test folders, read once a scan, never once a file.
    local globs; zb_test_path_globs_v globs "$repo_root"; read -ra _SS_GLOBS <<< "$globs"
    # A change that edits the list of test folders cannot be split by it:
    # each half scans it whole, so no file falls between them.
    if [[ $'\n'"$diff_text" == *$'\ndiff --git a/.zbuild/test-paths.txt '* || " ${untracked[*]-} " == *" .zbuild/test-paths.txt "* ]]; then
        _SS_HALF=all
    fi
    _ss_scan_diff <<< "$diff_text"
    # A file not yet added is read whole, every line added, its name held as it
    # is. Each half scans what its stage commits: a file outside the test
    # folders already untracked when the run started (the engine's list) is in
    # no stage's commit, so no half scans it; test-author's commit takes every
    # file in the test folders. A link is checked by its name, never followed.
    local -A before=()
    local text; local -a lines=()
    if [[ -s "${ZBUILD_RUN_UNTRACKED_AT_START:-}" ]]; then
        while IFS= read -r -d '' f; do before[$f]=1; done < "$ZBUILD_RUN_UNTRACKED_AT_START"
    fi
    for f in ${untracked[@]+"${untracked[@]}"}; do
        [[ -f "$repo_root/$f" || -L "$repo_root/$f" ]] || continue
        [[ -n "${before[$f]:-}" ]] && ! _zb_test_globs_match "$f" ${_SS_GLOBS[@]+"${_SS_GLOBS[@]}"} && continue
        _ss_mine "$f" || continue
        if [[ -L "$repo_root/$f" ]]; then _ss_scan_diff "$f" <<< ""; continue; fi
        if [[ ! -r "$repo_root/$f" ]]; then
            _ZB_CHANGE_SECRETS_OUTCOME=broken; _ZB_CHANGE_SECRETS_WHY="the file ${f//[[:cntrl:]]/?}, not yet added, cannot be read"
            return 0
        fi
        # Collected, then joined once: linear in the file's size.
        lines=()
        while IFS= read -r line || [[ -n "$line" ]]; do lines+=("+$line"); done 2>/dev/null < "$repo_root/$f"
        text=""; (( ${#lines[@]} )) && printf -v text '%s\n' "${lines[@]}"
        _ss_scan_diff "$f" <<< "${text%$'\n'}"
    done
    _ZB_CHANGE_SECRETS=(${_SS_FOUND[@]+"${_SS_FOUND[@]}"})
    return 0
}
