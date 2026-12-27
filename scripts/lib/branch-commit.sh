#!/usr/bin/env bash
# scripts/lib/branch-commit.sh — the commit a repository's checked-out branch
# is at, read from its git folder with no process (ADR-065): a status on a kind
# judged against the change stands only at the commit it was given on
# (ADR-077 §5).
[[ -n "${_ZB_BRANCH_COMMIT_LOADED:-}" ]] && return 0
_ZB_BRANCH_COMMIT_LOADED=1

# zb_branch_commit_v <var> <repo> — the commit, or "" when none can be read: a
# checkout's .git folder, or a linked worktree's .git file and the common folder
# it names; the ref as a loose file, else in packed-refs.
zb_branch_commit_v() {
    local -n _zbc="$1"; local repo="${2:-}" g="" l="" ref="" common=""
    _zbc=""
    [[ -n "$repo" ]] || return 0
    g="$repo/.git"
    if [[ -f "$g" ]]; then
        IFS= read -r l 2>/dev/null < "$g" || return 0
        [[ "$l" == "gitdir: "* ]] || return 0
        g="${l#gitdir: }"; [[ "$g" == /* ]] || g="$repo/$g"
    fi
    [[ -d "$g" ]] || return 0
    common="$g"
    if [[ -f "$g/commondir" ]]; then
        IFS= read -r l 2>/dev/null < "$g/commondir" && { [[ "$l" == /* ]] && common="$l" || common="$g/$l"; }
    fi
    IFS= read -r l 2>/dev/null < "$g/HEAD" || return 0
    if [[ "$l" != "ref: "* ]]; then
        [[ "$l" =~ ^[0-9a-f]{40,64}$ ]] && _zbc="$l"
        return 0
    fi
    ref="${l#ref: }"
    local f
    for f in "$g/$ref" "$common/$ref"; do
        if [[ -f "$f" ]] && IFS= read -r l 2>/dev/null < "$f" && [[ "$l" =~ ^[0-9a-f]{40,64}$ ]]; then
            _zbc="$l"; return 0
        fi
    done
    if [[ -f "$common/packed-refs" ]]; then
        while IFS= read -r l; do
            [[ "$l" == *" $ref" && "${l%% *}" =~ ^[0-9a-f]{40,64}$ ]] && { _zbc="${l%% *}"; return 0; }
        done < "$common/packed-refs"
    fi
    # Refs held where no file read finds them (a reftable): git reads them.
    l="$(git -C "$repo" rev-parse --verify -q HEAD 2>/dev/null)" && [[ "$l" =~ ^[0-9a-f]{40,64}$ ]] && _zbc="$l"
    return 0
}

# zb_branch_commit_export — ZBUILD_BRANCH_COMMIT, the run's repository's
# commit now, for every reading of a record that this dispatch and the engine
# make; the repository is ZBUILD_REPO_ROOT, else (worktrees off) the checkout
# the run is in, found as git finds it, with no process.
zb_branch_commit_export() {
    local _c="" _r="${ZBUILD_REPO_ROOT:-}"
    if [[ -z "$_r" ]]; then
        _r="$PWD"; while [[ -n "$_r" && ! -e "$_r/.git" ]]; do _r="${_r%/*}"; done
    fi
    zb_branch_commit_v _c "$_r"
    export ZBUILD_BRANCH_COMMIT="$_c"
}
