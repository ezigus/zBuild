#!/usr/bin/env bash
# plugins/agent/build/lib/secrets.sh — build's scan of its own change for secrets
# (#2371; was the secret-scan stage, ADR-069, #1136).
#
# No model: a local scan of the merge-base..HEAD diff for hardcoded
# secrets/credentials and .env files (CLAUDE.md security rules). Where a secret
# is — file, line, rule — is reported; the value never is, because secrets must
# not spread and the finding goes back to a model.
#
# Sourced by plugin.sh after secret-patterns.sh and merge-base.sh.
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_BUILD_SECRETS_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_SECRETS_LOADED=1

# ─── _ss_scan_content ─────────────────────────────────────────────────────────
# Conservative secret matcher for a single added line. Echoes a rule name and
# returns 0 on a match, returns 1 (silent) otherwise. The PEM header pattern is
# assembled from fragments so this file's own source never contains the literal
# header string — that would otherwise let the gate flag its own plugin.sh.
# #1071: the patterns moved to scripts/lib/secret-patterns.sh when the persist
# stage became a second consumer. One line, judged by the shell (no process).
_ss_scan_content() { local r; zbuild_secret_rule_v r "$1" || return 1; printf '%s' "$r"; }

# ─── _ss_path_is_env ──────────────────────────────────────────────────────────
# True (rc=0) when the path is a real .env secrets file (secret-patterns.sh).
_ss_path_is_env() { zbuild_secret_path_is_env "$@"; }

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

# The test-folder globs _ss_scan_diff leaves out, and the files it keeps all the same.
_SS_SKIP_GLOBS=()
declare -gA _SS_MINE=()

# ─── _ss_scan_diff ────────────────────────────────────────────────────────────
# Reads a unified diff on stdin and prints one `file<TAB>line<TAB>rule` record
# per finding. Tracks the new-file line number from @@ hunk headers; checks each
# added (+) line against _ss_scan_content and each new file path against
# _ss_path_is_env. Allowlisted paths / pragma'd lines are skipped.
_ss_scan_diff() {
    local line current_file="" new_lineno=0 hunk content rule
    while IFS= read -r line; do
        case "$line" in
            "+++ "*)
                current_file="${line#+++ }"
                current_file="${current_file#b/}"
                [[ "$current_file" == "/dev/null" ]] && { current_file=""; continue; }
                # A test-folder file left to test-author's check is not read (_SS_SKIP_GLOBS).
                if (( ${#_SS_SKIP_GLOBS[@]} )) && [[ -z "${_SS_MINE[$current_file]:-}" ]] \
                    && _zb_test_globs_match "$current_file" "${_SS_SKIP_GLOBS[@]}"; then current_file=""; continue; fi
                if _ss_path_is_env "$current_file" && ! _ss_path_allowlisted "$current_file"; then
                    printf '%s\t0\tenv_file\n' "$current_file"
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
                        printf '%s\t%s\t%s\n' "$current_file" "$new_lineno" "$rule"
                    fi
                fi
                new_lineno=$((new_lineno + 1))
                ;;
            " "*) new_lineno=$((new_lineno + 1)) ;;
            *) : ;; # removed (-) lines and metadata advance nothing
        esac
    done
}

# _build_secret_check <repo_root>
# Sets _BUILD_SECRET_FINDINGS (one plain sentence per secret: where, which rule,
# never the value), _BUILD_SECRET_LOCATIONS (file<TAB>line<TAB>rule, the same
# findings as data) and _BUILD_SECRET_OUTCOME: empty when the scan ran, broken
# when it could not (its library did not load, no base commit, git diff failed),
# with _BUILD_SECRET_WHY saying which: a diff nobody scanned is not clean. An
# empty diff git produced is. The base is the merge-base with the trunk, else the
# commit the run started from; from the merge-base, files in the test folders are
# left out. rc 0.
_build_secret_check() {
    local repo_root="$1" base diff_text findings f l r
    _BUILD_SECRET_FINDINGS=(); _BUILD_SECRET_LOCATIONS=(); _BUILD_SECRET_OUTCOME=""; _BUILD_SECRET_WHY=""
    if ! declare -F zbuild_resolve_merge_base >/dev/null 2>&1 || [[ -n "${_ZBUILD_CONTRACT_LOAD_ERRORS:-}" ]]; then
        _BUILD_SECRET_OUTCOME=broken; _BUILD_SECRET_WHY="the secret scan's code did not load"
        return 0
    fi
    [[ -n "$repo_root" ]] || return 0
    base="$(zbuild_resolve_merge_base "$repo_root")"
    # The test folders are test-author's to scan only when it can tell the
    # branch's lines, from this same base; from the run's start commit they stay.
    local own="${base:+1}"
    : "${base:=${ZBUILD_RUN_START_COMMIT:-}}"
    if [[ -z "$base" ]]; then
        _BUILD_SECRET_OUTCOME=broken
        _BUILD_SECRET_WHY="no base commit to scan the change from: the default branch was not found and the run's start commit is not set"
        return 0
    fi
    # Plain text whatever the repository or the host asks: no colour, no
    # external or converted diff, and binary files shown as text (a .env with a
    # NUL byte, a file marked -diff). Bash drops a NUL byte, with a warning.
    local -a dcmd=(git -C "$repo_root" -c color.ui=never diff --no-color --no-ext-diff --no-textconv --no-renames -a "$base..HEAD")
    if ! { diff_text="$("${dcmd[@]}" 2>/dev/null)"; } 2>/dev/null; then
        _BUILD_SECRET_OUTCOME=broken
        _BUILD_SECRET_WHY="git diff $base..HEAD failed: $("${dcmd[@]}" 2>&1 >/dev/null | tr '\n' ' ')"
        return 0
    fi
    [[ -n "$diff_text" ]] || return 0
    # A file in the test folders is test-author's, which its check scans: build
    # may not change it (its change there is put back) (ADR-069 §4, §5). One
    # build itself committed this round stays its own: the put-back reads only
    # what is not committed.
    local p g=""; _SS_SKIP_GLOBS=(); _SS_MINE=()
    if [[ -n "$own" ]] && declare -F _zb_test_globs_match >/dev/null 2>&1; then
        zb_test_path_globs_v g "$repo_root"; read -ra _SS_SKIP_GLOBS <<< "$g"
        if [[ -n "${_BUILD_ROUND_BASE:-}" ]]; then
            while IFS= read -r -d '' p; do _SS_MINE[$p]=1; done \
                < <(git -C "$repo_root" diff --name-only -z --no-renames "$_BUILD_ROUND_BASE" HEAD 2>/dev/null)
        fi
    fi
    findings="$(printf '%s\n' "$diff_text" | _ss_scan_diff)"
    _SS_SKIP_GLOBS=(); _SS_MINE=()
    while IFS=$'\t' read -r f l r; do
        [[ -n "$f" ]] || continue
        _BUILD_SECRET_LOCATIONS+=("$f"$'\t'"$l"$'\t'"$r")
        if [[ "$r" == env_file ]]; then
            _BUILD_SECRET_FINDINGS+=("a .env secrets file was added at $f; remove it from the change")
        else
            _BUILD_SECRET_FINDINGS+=("a secret-like value ($r) was added at $f:$l; remove it — read it from the environment or configuration instead")
        fi
    done <<< "$findings"
    return 0
}

# _build_stage_run_checked <same args as _build_stage_run_inner>  (#2371)
# Build checks its own change: after a pass that finished, it scans the change
# for secrets. #2460 (ADR-021 §4): the engine owns every retry — a secret ends
# the try `unusable`, with where it is (never the value) as its findings —
# build's records (#2677) — and the engine runs build again, the next try
# shown them under Previous work.
# A pass that did not finish ends the stage as it said.
_build_stage_run_checked() {
    local summary_json="$4"
    local repo_root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
    local rc=0
    _BUILD_REC_FAIL=""
    _build_stage_run_inner "$@" || rc=$?
    [[ $rc -eq 0 ]] || return "$rc"
    # #2677: a try its records write broke stays broken, saying why.
    [[ -z "${_BUILD_REC_FAIL:-}" ]] || return 0
    _build_secret_check "$repo_root"
    if [[ -n "$_BUILD_SECRET_OUTCOME" ]]; then
        stage_result_add "$summary_json" "$_BUILD_SECRET_OUTCOME" "the change could not be scanned for secrets: $_BUILD_SECRET_WHY" 2>/dev/null || true
        return 0
    fi
    # #2677: each secret is a record of build's, kept apart as the secret
    # check's: this check alone closes them, once a try's change holds none.
    local _sart="${5:-${summary_json%/*}}" _sb="" _items=""
    if [[ ${#_BUILD_SECRET_FINDINGS[@]} -eq 0 ]]; then
        [[ -s "$_sart/build-output.json" ]] && { IFS= read -r -d '' _sb < "$_sart/build-output.json" || true; }
        [[ "$_sb" == *'"check":"secret"'* ]] || return 0
        _build_findings_set "$_sart" all "" secret && return 0
        stage_result_add "$summary_json" broken "$_BUILD_REC_FAIL" 2>/dev/null || true
        return 1
    fi
    emit_event "build.checks.failed" "plugin=build" "findings=${#_BUILD_SECRET_FINDINGS[@]}" 2>/dev/null || true
    printf -v _items '\x1f%s\n' "${_BUILD_SECRET_FINDINGS[@]}"
    if ! _build_findings_set "$_sart" all "$_items" secret; then
        stage_result_add "$summary_json" broken "$_BUILD_REC_FAIL" 2>/dev/null || true
        return 1
    fi
    stage_result_add "$summary_json" unusable \
        "the change holds ${#_BUILD_SECRET_FINDINGS[@]} secret(s) — the next try removes them" 2>/dev/null || true
    stage_summary_write "$(dirname "$summary_json")/build-summary.md" "build" "fail" \
        "the change holds ${#_BUILD_SECRET_FINDINGS[@]} secret(s) — the next try removes them" \
        "$(printf -- '- %s\n' "${_BUILD_SECRET_FINDINGS[@]}")"
    return 1
}
