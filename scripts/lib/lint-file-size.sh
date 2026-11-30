#!/usr/bin/env bash
# scripts/lib/lint-file-size.sh — files stay under 500 lines (#2673, ADR-076).
#
# A file over 500 lines fails unless one of two lists holds it:
#   config/file-size-never-shrink.txt   patterns (bash globs: `*` crosses `/`)
#       for files that never need to be smaller — docs, workflows, the
#       test-durations data. Adding one needs a human's review (ADR-076 §2).
#   config/file-size-always-shrink.txt  `<lines>|<path>[|own-lint]`, one per
#       file that was over 500 when the rule came in, with its count then.
# A listed file never grows past its count. A change that edits one brings it
# under 500 and removes its entry; an `own-lint` file (a list another lint
# already shrinks) may stay over 500 when edited. A listed file under 500, or
# gone, fails until its entry is removed. Against the commit the branch started
# from, nothing is added to the always-shrink list, no count rises and no
# own-lint mark appears.
#
# A line is what `git grep -c ''` counts; a binary file is not counted, and
# legacy-DoNotUse/ is not read. Tracked files and untracked ones git does not
# ignore are judged.
#
# Usage: bash scripts/lib/lint-file-size.sh [repo_root]
# Exit:  0 clean; 1 one or more files or entries break the rule.
set -euo pipefail

_LFS_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
ROOT="${1:-$(cd "$_LFS_HERE/../.." && pwd)}"
# shellcheck source=./merge-base.sh
source "$_LFS_HERE/merge-base.sh"

_LIMIT=500
_NEVER_F="config/file-size-never-shrink.txt"
_ALWAYS_F="config/file-size-always-shrink.txt"
_ADR="ADR-076"
_bad=0
_fail() { printf '%s\n' "$1" >&2; _bad=1; }

_never=()
if [[ -f "$ROOT/$_NEVER_F" ]]; then
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ -z "${_l//[[:space:]]/}" || "$_l" == \#* ]] && continue
        _never+=("$_l")
    done < "$ROOT/$_NEVER_F"
fi
_is_never() {
    local _p
    for _p in ${_never[@]+"${_never[@]}"}; do
        # shellcheck disable=SC2053  # the pattern is meant to match
        [[ "$1" == $_p ]] && return 0
    done
    return 1
}

# _read_list <text> <count-assoc> <mark-assoc> <what> — an always-shrink list's
# entries; a line of another shape is a failure (named by <what>).
_read_list() {
    local -n _rc="$2" _rm="$3"; local _l _c _p _m
    while IFS= read -r _l; do
        [[ -z "${_l//[[:space:]]/}" || "$_l" == \#* ]] && continue
        if [[ "$_l" =~ ^([0-9]+)\|([^|]+)(\|(own-lint))?$ ]]; then
            _c="${BASH_REMATCH[1]}" _p="${BASH_REMATCH[2]}" _m="${BASH_REMATCH[4]}"
            _rc[$_p]="$_c"; _rm[$_p]="$_m"
        else
            _fail "$4: \"$_l\" is not \`<lines>|<path>\` or \`<lines>|<path>|own-lint\` ($_ADR §3)."
        fi
    done <<< "$1"
}

declare -A _rec=() _mark=() _brec=() _bmark=() _n=() _edited=()
_always_text=""
[[ -f "$ROOT/$_ALWAYS_F" ]] && _always_text="$(cat "$ROOT/$_ALWAYS_F")"
_read_list "$_always_text" _rec _mark "$_ALWAYS_F"

# Every text file's line count, in one git call.
while IFS= read -r _l; do
    _n["${_l%:*}"]="${_l##*:}"
done < <(git -C "$ROOT" grep --untracked -I -c '' -- . ':!legacy-DoNotUse' 2>/dev/null || true)

# What the branch changed since it started, committed or not, and the list then.
_base=""; zbuild_resolve_merge_base_v _base "$ROOT"
_base_list=0
if [[ -n "$_base" ]]; then
    while IFS= read -r _p; do
        [[ -n "$_p" ]] && _edited[$_p]=1
    done < <(git -C "$ROOT" diff --name-only "$_base" -- 2>/dev/null || true)
    if _bt="$(git -C "$ROOT" show "$_base:$_ALWAYS_F" 2>/dev/null)"; then
        _base_list=1
        _read_list "$_bt" _brec _bmark "$_ALWAYS_F (at $_base)"
    fi
else
    printf 'lint-file-size: no commit the branch started from was found; edits to listed files and additions to %s are not checked.\n' \
        "$_ALWAYS_F" >&2
fi

for _p in "${!_n[@]}"; do
    _c="${_n[$_p]}"
    _is_never "$_p" && continue
    if [[ -n "${_rec[$_p]:-}" ]]; then
        if (( _c > _rec[$_p] )); then
            _fail "$_p: $_c lines, more than the $_ALWAYS_F count of ${_rec[$_p]}. A listed file never grows ($_ADR §3)."
        elif (( _c <= _LIMIT )); then
            _fail "$_p: $_c lines, under $_LIMIT now — remove its entry from $_ALWAYS_F ($_ADR §3)."
        elif [[ -n "${_edited[$_p]:-}" && "${_mark[$_p]}" != own-lint ]]; then
            _fail "$_p: this change edits it, so it must be under $_LIMIT lines ($_c now): split it, in a change of its own that only moves code, and remove its entry from $_ALWAYS_F ($_ADR §3)."
        fi
    elif (( _c > _LIMIT )); then
        _fail "$_p: $_c lines, over $_LIMIT. Split it; only $_NEVER_F (with a human's review) can hold a file over $_LIMIT that is new to the rule ($_ADR §1)."
    fi
done

for _p in "${!_rec[@]}"; do
    [[ -n "${_n[$_p]:-}" ]] && continue
    if [[ -e "$ROOT/$_p" ]]; then
        _fail "$_p: no lines are counted (empty or not text) — remove its entry from $_ALWAYS_F ($_ADR §3)."
    else
        _fail "$_p: no longer exists — remove its entry from $_ALWAYS_F ($_ADR §3)."
    fi
done

if (( _base_list )); then
    for _p in "${!_rec[@]}"; do
        if [[ -z "${_brec[$_p]:-}" ]]; then
            _fail "$_ALWAYS_F: $_p was added. Nothing is added to this list; split the file ($_ADR §3)."
        elif (( _rec[$_p] > _brec[$_p] )); then
            _fail "$_ALWAYS_F: $_p's count rose from ${_brec[$_p]} to ${_rec[$_p]}. A count only goes down ($_ADR §3)."
        elif [[ "${_mark[$_p]}" == own-lint && "${_bmark[$_p]}" != own-lint ]]; then
            _fail "$_ALWAYS_F: $_p was marked own-lint. The mark is never added ($_ADR §4)."
        fi
    done
fi

exit "$_bad"
