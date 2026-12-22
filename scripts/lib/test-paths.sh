#!/usr/bin/env bash
# scripts/lib/test-paths.sh — which paths are tests: the repository's test
# folders, read as data (ADR-069 §4). The engine's config/test-paths.txt is the
# default; a repository's own .zbuild/test-paths.txt replaces it.
#
# Sourced library: no set -euo pipefail.
[[ -n "${_ZBUILD_TEST_PATHS_LOADED:-}" ]] && return 0
_ZBUILD_TEST_PATHS_LOADED=1
# Beside this library when it sits in an engine tree; a library loaded from
# elsewhere (ZBUILD_CONTRACT_LIB_DIR) finds the list under the engine's root.
_ZBUILD_TEST_PATHS_DEFAULT="$(cd "${BASH_SOURCE[0]%/*}/../../config" 2>/dev/null && pwd)/test-paths.txt"

# zb_test_path_globs_v <var> [repo_root] — the globs, space-separated.
zb_test_path_globs_v() {
    local -n _tpg="$1"; local _root="${2:-${ZBUILD_REPO_ROOT:-}}" _f _l
    _f="$_ZBUILD_TEST_PATHS_DEFAULT"
    [[ -f "$_f" || -z "${_ZBUILD_ROOT:-}" ]] || _f="$_ZBUILD_ROOT/config/test-paths.txt"
    [[ -n "$_root" && -f "$_root/.zbuild/test-paths.txt" ]] && _f="$_root/.zbuild/test-paths.txt"
    _tpg=""
    [[ -f "$_f" ]] || return 0
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        _l="${_l%%#*}"; _l="${_l//[[:space:]]/}"
        [[ -n "$_l" ]] && _tpg+="${_tpg:+ }$_l"
    done < "$_f"
}

# zb_is_test_path <path> [repo_root] — rc 0 when the path is in a test folder.
zb_is_test_path() {
    local _p="${1:-}" _globs _g
    [[ -n "$_p" ]] || return 1
    zb_test_path_globs_v _globs "${2:-}"
    # read -a, not an unquoted expansion: that would expand each glob against
    # the files in the current directory.
    local -a _gl=()
    read -ra _gl <<< "$_globs"
    for _g in ${_gl[@]+"${_gl[@]}"}; do
        # shellcheck disable=SC2053  # the glob is meant to match
        [[ "$_p" == $_g ]] && return 0
    done
    return 1
}

# zb_test_path_regexes_json_v <var> [repo_root] — the test folders' globs as a
# JSON array of anchored regexes (#2599), for a jq that routes findings: `*`
# and `?` as bash's `==` reads them (`*` crosses `/`). Built in bash, no process.
zb_test_path_regexes_json_v() {
    local -n _tpr="$1"; local _globs _g _r _c _i _sep="" _in=0
    local -a _gl=()
    zb_test_path_globs_v _globs "${2:-}"
    read -ra _gl <<< "$_globs"
    _tpr="["
    for _g in ${_gl[@]+"${_gl[@]}"}; do
        _r="^"; _in=0
        for (( _i = 0; _i < ${#_g}; _i++ )); do
            _c="${_g:_i:1}"
            if (( _in )); then
                # Inside [ … ]: bash's class, as a regex class ([!…] is [^…]).
                case "$_c" in
                    ']') _r+="]"; _in=0 ;;
                    '\') _i=$(( _i + 1 )); _c="${_g:_i:1}"; [[ "$_c" == [[:alnum:]_/-] ]] && _r+="$_c" || _r+='\\\\'"$_c" ;;
                    '"') _r+='\"' ;;
                    *) _r+="$_c" ;;
                esac
                continue
            fi
            case "$_c" in
                '*') _r+=".*" ;;
                '?') _r+="." ;;
                '[') _in=1; _r+="["; [[ "${_g:_i+1:1}" == '!' ]] && { _r+="^"; _i=$(( _i + 1 )); } ;;
                # A backslash makes the next character itself, as in bash.
                '\') _i=$(( _i + 1 )); _c="${_g:_i:1}"
                     if [[ "$_c" == '"' ]]; then _r+='\"'
                     elif [[ "$_c" == [[:alnum:]_/-] ]]; then _r+="$_c"   # \x in a regex is no x
                     else _r+='\\\\'"$_c"; fi ;;
                '"') _r+='\"' ;;
                [.+\(\)\]\{\}^\$\|]) _r+='\\\\'"$_c" ;;
                *) _r+="$_c" ;;
            esac
        done
        _tpr+="$_sep\"$_r\$\""; _sep=","
    done
    _tpr+="]"
    # A list that cannot be read as JSON routes nothing, rather than stopping
    # the stage that reads it (review on #2599): one jq, only then.
    [[ "$_tpr" == *'\'* || "$_tpr" == *'['?*'['* ]] && ! jq -e . >/dev/null 2>&1 <<< "$_tpr" && _tpr="[]"
    return 0
}

# _zb_test_globs_match <path> <glob...> — rc 0 when the path matches a glob.
_zb_test_globs_match() {
    local _p="$1" _g; shift
    for _g in "$@"; do
        # shellcheck disable=SC2053  # the glob is meant to match
        [[ "$_p" == $_g ]] && return 0
    done
    return 1
}

# zb_test_folder_files_v <array_var> [repo_root] — every file in the test
# folders, committed or not (ignored files left out), as paths from the root
# (#2508). One git fork.
zb_test_folder_files_v() {
    local -n _ztf_out="$1"; local _root="${2:-${ZBUILD_REPO_ROOT:-$PWD}}" _globs _f
    local -a _gl=()
    _ztf_out=()
    zb_test_path_globs_v _globs "$_root"
    read -ra _gl <<< "$_globs"
    [[ ${#_gl[@]} -gt 0 ]] || return 0
    while IFS= read -r -d '' _f; do
        [[ -f "$_root/$_f" ]] && _zb_test_globs_match "$_f" "${_gl[@]}" && _ztf_out+=("$_f")
    done < <(git -C "$_root" ls-files -co --exclude-standard -z 2>/dev/null)
    return 0
}

# zb_test_folder_branch_files_v <array_var> [repo_root] — the files in the test
# folders that this branch added or changed since it left the default branch,
# committed or not (#2517, ADR-069 §3): an issue's tests are files its branch
# wrote. On the default branch itself, or with no base to compare with, every
# file in the test folders. `git diff --merge-base` finds the base itself: no
# separate merge-base lookup.
zb_test_folder_branch_files_v() {
    local -n _ztb_out="$1"; local _root="${2:-${ZBUILD_REPO_ROOT:-$PWD}}" _globs _f _db="" _cur="" _nobase=""
    local -a _gl=()
    _ztb_out=()
    declare -F zbuild_resolve_default_branch_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/default-branch.sh" 2>/dev/null || true
    # The branch HEAD names, read by the shell (a worktree's .git is a file
    # naming its git folder): no fork.
    local _gd="$_root/.git" _hl=""
    if [[ -f "$_gd" ]]; then IFS= read -r _hl < "$_gd" || true; _gd="${_hl#gitdir: }"; [[ "$_gd" == /* ]] || _gd="$_root/$_gd"; fi
    _hl=""; [[ -f "$_gd/HEAD" ]] && { IFS= read -r _hl < "$_gd/HEAD" || true; }
    [[ "$_hl" == "ref: refs/heads/"* ]] && _cur="${_hl#ref: refs/heads/}"
    declare -F zbuild_resolve_default_branch_v >/dev/null 2>&1 && zbuild_resolve_default_branch_v _db "$_root"
    # No branch work to tell apart — on the default branch, or no default branch.
    if [[ -z "$_db" || "$_cur" == "$_db" ]]; then zb_test_folder_files_v _ztb_out "$_root"; return 0; fi
    zb_test_path_globs_v _globs "$_root"
    read -ra _gl <<< "$_globs"
    [[ ${#_gl[@]} -gt 0 ]] || return 0
    # The remote's default branch first, then the local one; with no common
    # base for either (a shallow clone), every file, as on the default branch.
    while IFS= read -r -d '' _f; do
        [[ "$_f" == $'\x01nobase' ]] && { _nobase=1; continue; }
        [[ -f "$_root/$_f" ]] && _zb_test_globs_match "$_f" "${_gl[@]}" && _ztb_out+=("$_f")
    done < <(git -C "$_root" diff --name-only -z --merge-base "origin/$_db" 2>/dev/null \
        || git -C "$_root" diff --name-only -z --merge-base "$_db" 2>/dev/null \
        || printf '\x01nobase\0'
        git -C "$_root" ls-files -o --exclude-standard -z 2>/dev/null)
    [[ -z "$_nobase" ]] || zb_test_folder_files_v _ztb_out "$_root"
    return 0
}

# zb_test_folder_branch_lines_v <assoc_var> [repo_root] — for each file in the
# test folders this branch added or changed since it left the default branch,
# committed or not, the numbers of the lines the branch added ("all" for a new
# file no commit holds yet), space separated (#2520, ADR-069 §3). Empty on the
# default branch, or with no base to compare with: no line is the branch's own.
# [removed_assoc]: the lines the branch took out of each such file, joined by a
# record separator (#2575: an assertion that only lost a tag is not new).
zb_test_folder_branch_lines_v() {
    local -n _ztl="$1"; local _root="${2:-${ZBUILD_REPO_ROOT:-$PWD}}" _globs _l _f="" _n=0 _db="" _cur=""
    local -a _gl=()
    local _ztr_name="${3:-}"
    [[ -n "$_ztr_name" ]] || { local -A _ztr_none=(); _ztr_name=_ztr_none; }
    local -n _ztr="$_ztr_name"
    _ztl=(); _ztr=()
    declare -F zbuild_resolve_default_branch_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/default-branch.sh" 2>/dev/null || true
    local _gd="$_root/.git" _hl=""
    if [[ -f "$_gd" ]]; then IFS= read -r _hl < "$_gd" || true; _gd="${_hl#gitdir: }"; [[ "$_gd" == /* ]] || _gd="$_root/$_gd"; fi
    _hl=""; [[ -f "$_gd/HEAD" ]] && { IFS= read -r _hl < "$_gd/HEAD" || true; }
    [[ "$_hl" == "ref: refs/heads/"* ]] && _cur="${_hl#ref: refs/heads/}"
    declare -F zbuild_resolve_default_branch_v >/dev/null 2>&1 && zbuild_resolve_default_branch_v _db "$_root"
    [[ -n "$_db" && "$_cur" != "$_db" ]] || return 0
    zb_test_path_globs_v _globs "$_root"
    read -ra _gl <<< "$_globs"
    [[ ${#_gl[@]} -gt 0 ]] || return 0
    # A hunk's added lines run on from its "+<start>"; a removed line takes no
    # number in the new file. The prefixes and path quoting are set here, so a
    # user's diff.mnemonicPrefix or diff.noprefix cannot hide a file (#2554).
    # #2575: "---"/"+++" are a file's headers only between its "diff --git"
    # line and its first hunk; inside a hunk they are lines taken out or added.
    local _hd=0
    while IFS= read -r _l; do
        if (( _hd )); then
            case "$_l" in
                '+++ b/'*) _f="${_l#+++ b/}"; _zb_test_globs_match "$_f" "${_gl[@]}" || _f=""; continue ;;
                '+++ '*|'--- '*) continue ;;
            esac
        fi
        case "$_l" in
            $'\x01nobase') _ztl=(); return 0 ;;
            'diff --git '*) _hd=1; _f="" ;;
            '@@ '*) _hd=0; [[ "$_l" =~ \+([0-9]+) ]] && _n="${BASH_REMATCH[1]}" ;;
            '+'*) [[ -n "$_f" ]] && _ztl[$_f]+="$_n "; _n=$(( _n + 1 )) ;;
            '-'*) [[ -n "$_f" ]] && _ztr[$_f]+="${_l:1}"$'\x1e' ;;
        esac
    done < <(git -C "$_root" -c core.quotePath=false diff -U0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --merge-base "origin/$_db" 2>/dev/null \
        || git -C "$_root" -c core.quotePath=false diff -U0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --merge-base "$_db" 2>/dev/null \
        || printf '\x01nobase\n')
    while IFS= read -r -d '' _f; do
        _zb_test_globs_match "$_f" "${_gl[@]}" && _ztl[$_f]="all"
    done < <(git -C "$_root" ls-files -o --exclude-standard -z 2>/dev/null)
    return 0
}

# zb_test_folder_changes_v <array_var> [repo_root] [gone_var] — each file in
# the test folders that differs from HEAD or the index (#2508); <gone_var> gets
# those new to the index (added, renamed or copied to) and since deleted, which
# neither HEAD nor the disk holds (one git fork).
zb_test_folder_changes_v() {
    local -n _ztc_out="$1"; local _root="${2:-${ZBUILD_REPO_ROOT:-$PWD}}" _globs _e _p
    local -a _gl=() _ztc_none=()
    local -n _ztc_g="${3:-_ztc_none}"
    _ztc_out=(); _ztc_g=()
    zb_test_path_globs_v _globs "$_root"
    read -ra _gl <<< "$_globs"
    [[ ${#_gl[@]} -gt 0 ]] || return 0
    local _skip=0
    while IFS= read -r -d '' _e; do
        # A rename's second entry is its old path: it is a change too, counted
        # when it lies in the test folders (the add stages both sides).
        if (( _skip )); then _skip=0; _zb_test_globs_match "$_e" "${_gl[@]}" && _ztc_out+=("$_e"); continue; fi
        [[ "$_e" == R* || "$_e" == C* ]] && _skip=1
        _p="${_e:3}"
        _zb_test_globs_match "$_p" "${_gl[@]}" || continue
        _ztc_out+=("$_p"); [[ "${_e:0:1}" == [ARC] && ! -e "$_root/$_p" && ! -L "$_root/$_p" ]] && _ztc_g+=("$_p")
    done < <(git -C "$_root" status --porcelain -z --untracked-files=all 2>/dev/null)
    return 0
}
