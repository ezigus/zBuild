#!/usr/bin/env bash
# plugins/agent/build/lib/scope.sh — what build may change (#2508, ADR-069 §5).
# Build changes only files a design step's areas hold (steps-trace.sh), none in
# the repository's test folders (scripts/lib/test-paths.sh), nor any file the
# repository defines as off limits (_build_path_off_limits). It has no other
# file list: no scope block, no plan files, no request for more.
# Sourced by plugin.sh after shared libs are loaded.

[[ -n "${_ZBUILD_BUILD_SCOPE_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_SCOPE_LOADED=1
# #2460: a reply is read in whole units; loaded here too, for a caller that
# sources this file alone.
declare -F zb_reply_join_v >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/reply-units.sh" 2>/dev/null || true
declare -F zb_is_test_path >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/test-paths.sh" 2>/dev/null || true
# What the repository defines as off limits: its private-file list.
declare -F private_path_match >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/private-paths.sh" 2>/dev/null || true

# _build_path_is_scratch <path> (#1789)
# Well-known editor/VCS scratch suffixes. `sed -i.bak` and `git show HEAD:f >
# f.head` leave these behind; they are residue of an agent comparing versions of
# a file, never work in their own right. Callers apply this only to a file the
# build created: a tracked file that carries one of these suffixes is real work.
_build_path_is_scratch() {
    local _p="$1"
    [[ -z "$_p" ]] && return 1
    [[ "$_p" =~ \.(bak|orig|rej|head|tmp)$ ]] && return 0
    [[ "$_p" == *~ ]] && return 0
    return 1
}

# _build_path_off_limits <path> [repo_root] — rc 0 when build may not change the
# path (#2508, ADR-069 §5): it is outside the repository, inside .git/, or on the
# repository's own list (.zbuild/private-paths). Never the engine's defaults, and
# never by its name alone. The list is read once a run of build.
_BUILD_PRIVATE_PATTERNS=()
_BUILD_PRIVATE_LOADED=""
_build_path_off_limits() {
    local _p="${1:-}" _root="${2:-${ZBUILD_REPO_ROOT:-}}"
    [[ -n "$_p" ]] || return 1
    [[ "$_p" == /* || "/$_p/" == *"/../"* ]] && return 0
    [[ "$_p" == .git || "$_p" == .git/* ]] && return 0
    _build_private_load "$_root"
    [[ ${#_BUILD_PRIVATE_PATTERNS[@]} -gt 0 ]] && private_path_match "$_p" "${_BUILD_PRIVATE_PATTERNS[@]}"
}

# One list of the repository's private paths, read by the check and by build's prompt.
_build_private_load() {
    local _root="${1:-${ZBUILD_REPO_ROOT:-}}" _l
    if [[ "$_BUILD_PRIVATE_LOADED" != "$_root" ]]; then
        _BUILD_PRIVATE_PATTERNS=()
        if [[ -n "$_root" && -f "$_root/.zbuild/private-paths" ]]; then
            while IFS= read -r _l || [[ -n "$_l" ]]; do
                _l="${_l%%#*}"; _l="${_l#"${_l%%[![:space:]]*}"}"; _l="${_l%"${_l##*[![:space:]]}"}"
                [[ -n "$_l" && "$_l" != '!'* ]] && _BUILD_PRIVATE_PATTERNS+=("$_l")
            done < "$_root/.zbuild/private-paths"
        fi
        _BUILD_PRIVATE_LOADED="$_root"
    fi
}

# _build_tests_committed <summary_json> <repo_root> — rc 1, build broken, when the
# test folders hold a change an earlier stage did not commit: build would take it
# for its own and put it back. An untracked file there since the run started is
# no such change (ZBUILD_RUN_UNTRACKED_AT_START). One git call also gives the
# round its base, _BUILD_HEAD (ADR-065: no second call for it).
_build_tests_committed() {
    local -a _left=() _gl=()
    local -A _was=()
    local _e _p _globs _skip=0
    _BUILD_HEAD=""
    zb_test_path_globs_v _globs "$2"; read -ra _gl <<< "$_globs"
    if [[ -s "${ZBUILD_RUN_UNTRACKED_AT_START:-}" ]]; then
        while IFS= read -r -d '' _p; do _was[$_p]=1; done < "$ZBUILD_RUN_UNTRACKED_AT_START"
    fi
    # porcelain v2: "# branch.oid <sha>"; "1 <7 fields> <path>"; "2 <8 fields>
    # <path>" then its old path; "u <9 fields> <path>"; "? <path>".
    while IFS= read -r -d '' _e; do
        (( _skip )) && { _skip=0; _p="$_e"; } || case "$_e" in
            "# branch.oid "*) _BUILD_HEAD="${_e#\# branch.oid }"; [[ "$_BUILD_HEAD" == "(initial)" ]] && _BUILD_HEAD=""; continue ;;
            "1 "*) read -r _ _ _ _ _ _ _ _ _p <<< "$_e" ;;
            "2 "*) read -r _ _ _ _ _ _ _ _ _ _p <<< "$_e"; _skip=1 ;;
            "u "*) read -r _ _ _ _ _ _ _ _ _ _ _p <<< "$_e" ;;
            "? "*) _p="${_e#? }" ;;
            *) continue ;;
        esac
        (( ${#_gl[@]} )) && _zb_test_globs_match "$_p" "${_gl[@]}" && [[ -z "${_was[$_p]:-}" ]] && _left+=("$_p")
    done < <(git -C "$2" status --porcelain=v2 -z --branch --untracked-files=all 2>/dev/null)
    (( ${#_left[@]} )) || return 0
    stage_result_write "$1" broken "the test folders held changes not committed when build started (an earlier stage did not commit its work): ${_left[*]}"
    return 1
}
