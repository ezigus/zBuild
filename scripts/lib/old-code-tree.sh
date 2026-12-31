#!/usr/bin/env bash
# scripts/lib/old-code-tree.sh — the code from before the change with the
# change's test-folder files on top (ADR-078 §5): the one step every check that
# runs tests on the old code lays it out with, so a test always has its helpers.
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_OLD_CODE_TREE_LOADED:-}" ]] && return 0
_ZBUILD_OLD_CODE_TREE_LOADED=1
declare -F zb_test_path_globs_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/test-paths.sh"

# zb_old_code_tree <repo> <base> <dir> <head|tree|list> <leave> [file…] — a
# detached worktree of <base> at <dir>, with every file the branch added or
# changed in the test folders, and each <file>, put back from the last commit
# (head: what is delivered) or from the working copy (tree: a stage's own check,
# before it commits); list: from the last commit, only the <file>s, for a caller
# whose list already holds the branch's files. <leave> stays as it is at <base>; a file the change deleted is
# gone. _ZB_OCT_PUT holds each file put back. rc 1 when the worktree cannot be
# made.
zb_old_code_tree() {
    local repo="$1" base="$2" dir="$3" from="$4" leave="$5" f globs=""
    shift 5
    local -a gl=() files=() cmd=(git -C "$repo" diff --name-only -z --no-renames "$base")
    declare -gA _ZB_OCT_PUT=()
    git -C "$repo" worktree add --detach "$dir" "$base" >/dev/null 2>&1 || return 1
    zb_test_path_globs_v globs "$repo"; read -ra gl <<< "$globs"
    [[ "$from" == head ]] && cmd+=(HEAD)
    if [[ ${#gl[@]} -gt 0 && "$from" != list ]]; then
        while IFS= read -r -d '' f; do
            _zb_test_globs_match "$f" "${gl[@]}" && files+=("$f")
        done < <("${cmd[@]}" 2>/dev/null)
        # The working copy's files not yet added to git are the change's too.
        if [[ "$from" == tree ]]; then
            while IFS= read -r -d '' f; do
                _zb_test_globs_match "$f" "${gl[@]}" && files+=("$f")
            done < <(git -C "$repo" ls-files -z --others --exclude-standard 2>/dev/null)
        fi
    fi
    files+=("$@")
    # Each file keeps the mode git holds for it: one ls-tree for them all.
    local -A mode=()
    if [[ "$from" != tree && ${#files[@]} -gt 0 ]]; then
        while IFS= read -r -d '' f; do mode[${f#*$'\t'}]="${f%% *}"; done \
            < <(git --literal-pathspecs -C "$repo" ls-tree -z HEAD -- "${files[@]}" 2>/dev/null)
    fi
    for f in ${files[@]+"${files[@]}"}; do
        [[ -n "$f" && "$f" != "$leave" && "$f" != /* && "/$f/" != *"/../"* && -z "${_ZB_OCT_PUT[$f]:-}" ]] || continue
        [[ "$f" != */* ]] || mkdir -p "$dir/${f%/*}"
        if [[ "$from" != tree ]]; then
            if git -C "$repo" show "HEAD:$f" > "$dir/$f.zboct" 2>/dev/null; then
                mv "$dir/$f.zboct" "$dir/$f"
                [[ "${mode[$f]:-}" != 100755 ]] || chmod +x "$dir/$f" 2>/dev/null || true
            else
                rm -f "${dir:?}/${f:?}.zboct" "${dir:?}/${f:?}"; continue
            fi
        elif [[ -f "$repo/$f" ]]; then
            cp "$repo/$f" "$dir/$f" 2>/dev/null || continue
        else
            rm -f "${dir:?}/${f:?}"; continue
        fi
        _ZB_OCT_PUT[$f]=1
    done
    return 0
}

# zb_old_code_tree_remove <repo> <dir> — the worktree gone, with its folder.
zb_old_code_tree_remove() {
    git -C "$1" worktree remove --force "$2" >/dev/null 2>&1 || true
    rm -rf "${2:?}" 2>/dev/null || true
}
