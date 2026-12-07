#!/usr/bin/env bash
# scripts/lib/lint-file-size.sh — files stay under 500 lines (#2673, ADR-076).
#
# A file over 500 lines fails unless one of two lists holds it:
#   config/file-size-never-shrink.txt   patterns (bash globs: `*` crosses `/`)
#       for files that never need to be smaller — docs, workflows, the
#       test-durations data. Adding one needs a human's review (ADR-076 §2).
#   config/file-size-always-shrink.txt  `<lines>|<path>[|own-lint]`, one per
#       file that was over 500 when the rule came in, with its count then.
# A listed file never grows past its count. A change that edits one makes it
# shorter than its count at the branch's start and lowers its count to its new
# length (it shrinks over time; under 500 its entry goes); an `own-lint` file
# (a list another lint already shrinks) may stay its length when edited. A listed file at or under
# 500, or gone, fails until its entry is removed. Against the commit the branch
# started from, nothing is added to the always-shrink list, no count rises and
# no own-lint mark appears; a pattern added to the never-shrink list is named in
# a warning, for the human review it needs. An always-shrink entry wins over a
# never-shrink pattern.
#
# A line is what `git grep -c ''` counts, every file read as text — a NUL byte
# must not hide a script. legacy-DoNotUse/ is not read. Tracked files and
# untracked ones git does not ignore are judged; names are read as written. A
# git that fails fails the lint. Every line printed starts with the lint's name
# (or is its own ::warning::) and holds no control character, so no file name
# or pattern can forge a CI annotation.
#
# Usage: bash scripts/lib/lint-file-size.sh [repo_root]
# Exit:  0 clean; 1 one or more files or entries break the rule, or git failed.
set -euo pipefail

_LFS_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
ROOT="${1:-$(cd "$_LFS_HERE/../.." && pwd)}"
# shellcheck source=./merge-base.sh
source "$_LFS_HERE/merge-base.sh"

_LIMIT=500
_NEVER_F="config/file-size-never-shrink.txt"
_ALWAYS_F="config/file-size-always-shrink.txt"
_ADR="ADR-076"
_G=(git -c core.quotePath=false -c color.ui=never -c color.grep=never -C "$ROOT")
_bad=0

_lfs_say() { printf 'lint-file-size: %s\n' "${1//[[:cntrl:]]/?}" >&2; }
_lfs_fail() { _lfs_say "$1"; _bad=1; }
# A workflow command's message decodes %25, %0D and %0A: a % is escaped so the
# warning shows what was written.
_lfs_warn() {
    local _m="${2//[[:cntrl:]]/?}"
    printf '::warning file=%s::lint-file-size: %s\n' "$1" "${_m//%/%25}" >&2
}

# _lfs_run <var> <highest-ok-rc> <what> <git args...> — git's output into <var>; a
# higher rc fails the lint, with git's own message (git is run again for it,
# given the same input: _LFS_STDIN, when set, is git's stdin both times).
_LFS_STDIN=""
_lfs_run() {
    local -n _rv="$1"; local _ok="$2" _what="$3" _e _rrc=0
    shift 3
    _rv="$("${_G[@]}" "$@" 2>/dev/null <<< "$_LFS_STDIN")" || _rrc=$?
    if (( _rrc > _ok )); then
        _lfs_say "$_what failed (rc=$_rrc):"
        while IFS= read -r _e; do _lfs_say "  $_e"; done < <("${_G[@]}" "$@" 2>&1 >/dev/null <<< "$_LFS_STDIN" || true)
        exit 1
    fi
    return 0
}

# _lfs_patterns <text> <array> — a never-shrink list's patterns.
_lfs_patterns() {
    local -n _pa="$2"; local _l
    _pa=()
    while IFS= read -r _l; do
        [[ -z "${_l//[[:space:]]/}" || "$_l" == \#* ]] && continue
        _pa+=("$_l")
    done <<< "$1"
}
_never=()
[[ -f "$ROOT/$_NEVER_F" ]] && _lfs_patterns "$(cat "$ROOT/$_NEVER_F")" _never
_lfs_is_never() {
    local _p
    for _p in ${_never[@]+"${_never[@]}"}; do
        # shellcheck disable=SC2053  # the pattern is meant to match
        [[ "$1" == $_p ]] && return 0
    done
    return 1
}

# _lfs_read_list <text> <count-assoc> <mark-assoc> <what> — an always-shrink list's
# entries; a line of another shape is a failure (named by <what>).
_lfs_read_list() {
    local -n _rlc="$2" _rlm="$3"; local _l _c _p _m
    while IFS= read -r _l; do
        [[ -z "${_l//[[:space:]]/}" || "$_l" == \#* ]] && continue
        # A count is plain decimal: a leading zero would be read as octal.
        if [[ "$_l" =~ ^([1-9][0-9]{0,8})\|([^|]+)(\|(own-lint))?$ ]]; then
            _c="${BASH_REMATCH[1]}" _p="${BASH_REMATCH[2]}" _m="${BASH_REMATCH[4]}"
            # shellcheck disable=SC2004  # an associative key needs its $
            _rlc[$_p]="$_c"
            # shellcheck disable=SC2004  # an associative key needs its $
            _rlm[$_p]="$_m"
        else
            _lfs_fail "$4: \"$_l\" is not \`<lines>|<path>\` or \`<lines>|<path>|own-lint\` ($_ADR §3)."
        fi
    done <<< "$1"
}

# _lfs_base_file <var> <path> — <path> as it was at the starting commit; rc 1 when
# it was not there (read from the tree, not the file, so a copy that cannot be
# read is never taken for missing). A git that fails to read it fails.
_lfs_base_file() {
    local _t=""
    _lfs_run _t 0 "git ls-tree" ls-tree --name-only "$_base" -- "$2"
    [[ -n "$_t" ]] || return 1
    _lfs_run "$1" 0 "git show" show "$_base:$2"
}

declare -A _rec=() _mark=() _brec=() _bmark=() _n=() _edited=()
_always_text=""
[[ -f "$ROOT/$_ALWAYS_F" ]] && _always_text="$(cat "$ROOT/$_ALWAYS_F")"
_lfs_read_list "$_always_text" _rec _mark "$_ALWAYS_F"

# _lfs_counts [--untracked] — line counts from one git grep (rc 1: none
# matched) into _n. Its errors are read with its counts: git grep reports a
# file it cannot read and still exits 0, and such a file must fail, never go
# uncounted.
_lfs_counts() {
    local _o _l _grc=0
    local -a _gerr=()
    _o="$("${_G[@]}" grep "$@" --text -c '' -- . ':!legacy-DoNotUse' 2>&1)" || _grc=$?
    while IFS= read -r _l; do
        [[ -n "$_l" ]] || continue
        if [[ "$_l" == *:* && "${_l##*:}" =~ ^[0-9]+$ ]]; then
            _n["${_l%:*}"]="${_l##*:}"
        else
            _gerr+=("$_l")
        fi
    done <<< "$_o"
    if (( _grc > 1 || ${#_gerr[@]} > 0 )); then
        _lfs_say "git grep failed (rc=$_grc):"
        for _l in ${_gerr[@]+"${_gerr[@]}"}; do _lfs_say "  $_l"; done
        exit 1
    fi
    return 0
}
# Every tracked file — a .gitignore line cannot hide one git tracks — then the
# untracked files git does not ignore.
_lfs_counts
_lfs_counts --untracked

# A tracked file with a git filter (Git LFS, say) or a working-tree-encoding is
# checked out as something other than the file — a 3-line pointer, another
# encoding's lines — so its count says nothing about the file. The repository
# uses neither: any such file fails. The names go to check-attr on stdin, as
# ls-files wrote them: a name git quotes (a quote mark, a backslash, a tab) is
# read back by check-attr, so it is asked for like any other, and no command
# line grows with the repository.
_lsf=""; _lfs_run _lsf 0 "git ls-files" ls-files -- . ':!legacy-DoNotUse'
if [[ -n "$_lsf" ]]; then
    _ca=""; _LFS_STDIN="$_lsf"
    _lfs_run _ca 0 "git check-attr" check-attr --stdin filter working-tree-encoding
    _LFS_STDIN=""
    while IFS= read -r _l; do
        if [[ "$_l" =~ ^(.*):\ (filter|working-tree-encoding):\ (.*)$ ]]; then
            _v="${BASH_REMATCH[3]}"
            [[ "$_v" == unspecified || "$_v" == unset ]] && continue
            _lfs_fail "${BASH_REMATCH[1]}: has the git attribute ${BASH_REMATCH[2]}=$_v, so a checkout holds something other than the file; the repository uses neither filters nor working-tree encodings — look in .gitattributes, .git/info/attributes and your core.attributesFile ($_ADR §1)."
        fi
    done <<< "$_ca"
fi

# What the branch changed since it started, committed or not, and the lists then.
_base=""; zbuild_resolve_merge_base_v _base "$ROOT"
_base_list=0
if [[ -n "$_base" ]]; then
    _d=""; _lfs_run _d 0 "git diff" diff --name-only "$_base" --
    while IFS= read -r _p; do
        [[ -n "$_p" ]] && _edited[$_p]=1
    done <<< "$_d"
    _bt=""
    if _lfs_base_file _bt "$_ALWAYS_F"; then
        _base_list=1
        _lfs_read_list "$_bt" _brec _bmark "$_ALWAYS_F (at $_base)"
    fi
    if _lfs_base_file _bt "$_NEVER_F"; then
        _bnever=(); _lfs_patterns "$_bt" _bnever
        # One warning for every added pattern: a CI run shows only so many.
        _added=0 _alist=""
        for _q in ${_never[@]+"${_never[@]}"}; do
            _had=0
            for _b in ${_bnever[@]+"${_bnever[@]}"}; do [[ "$_b" == "$_q" ]] && _had=1; done
            (( _had )) && continue
            _added=$(( _added + 1 )); _alist+="${_alist:+, }\"$_q\""
        done
        (( _added )) && _lfs_warn "$_NEVER_F" "$_NEVER_F: $_added pattern(s) added: $_alist. A file one matches may stay over $_LIMIT lines forever: this needs a human's review before it merges ($_ADR §2)."

    fi
else
    _lfs_warn "$_ALWAYS_F" "no commit the branch started from was found; edits to listed files and additions to the lists are not checked ($_ADR §3)."
fi

for _p in "${!_n[@]}"; do
    _c="${_n[$_p]}"
    if [[ -n "${_rec[$_p]:-}" ]]; then
        # Copied out first: a key read inside (( )) is expanded twice by bash 5.1.
        _r="${_rec[$_p]}"
        if (( _c > _r )); then
            _lfs_fail "$_p: $_c lines, more than the $_ALWAYS_F count of $_r. A listed file never grows ($_ADR §3)."
        elif (( _c <= _LIMIT )); then
            _lfs_fail "$_p: $_c lines, under $_LIMIT now — remove its entry from $_ALWAYS_F ($_ADR §3)."
        elif [[ -n "${_edited[$_p]:-}" && "${_mark[$_p]}" != own-lint ]]; then
            # Decided with the user 2026-12-07: a listed file shrinks over time.
            _br="${_brec[$_p]:-$_r}"
            if (( _c >= _br )); then
                _lfs_fail "$_p: this change edits it, so it must be shorter than its $_br lines ($_c now): move some of it out in this change ($_ADR §3)."
            elif (( _r != _c )); then
                _lfs_fail "$_p: shorter now, $_c lines: lower its count in $_ALWAYS_F to $_c ($_ADR §3)."
            fi
        fi
    elif (( _c > _LIMIT )) && ! _lfs_is_never "$_p"; then
        _lfs_fail "$_p: $_c lines, over $_LIMIT. Split it; only $_NEVER_F (with a human's review) can hold a file over $_LIMIT that is new to the rule ($_ADR §1)."
    fi
done

for _p in "${!_rec[@]}"; do
    [[ -n "${_n[$_p]:-}" ]] && continue
    if [[ -e "$ROOT/$_p" ]]; then
        _lfs_fail "$_p: no lines are counted (empty) — remove its entry from $_ALWAYS_F ($_ADR §3)."
    else
        _lfs_fail "$_p: no longer exists — remove its entry from $_ALWAYS_F ($_ADR §3)."
    fi
done

if (( _base_list )); then
    for _p in "${!_rec[@]}"; do
        if [[ -z "${_brec[$_p]:-}" ]]; then
            _lfs_fail "$_ALWAYS_F: $_p was added. Nothing is added to this list; split the file ($_ADR §3)."
            continue
        fi
        _r="${_rec[$_p]}" _br="${_brec[$_p]}"
        if (( _r > _br )); then
            _lfs_fail "$_ALWAYS_F: $_p's count rose from $_br to $_r. A count only goes down ($_ADR §3)."
        elif [[ "${_mark[$_p]}" == own-lint && "${_bmark[$_p]}" != own-lint ]]; then
            _lfs_fail "$_ALWAYS_F: $_p was marked own-lint. The mark is never added ($_ADR §4)."
        fi
    done
fi

exit "$_bad"
