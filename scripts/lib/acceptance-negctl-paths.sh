#!/usr/bin/env bash
# scripts/lib/acceptance-negctl-paths.sh — what the negative control judges a
# path to be (a test, production code) and the check for code no requirement
# claims (ADR-069 §6). Split from acceptance-negctl.sh,
# which sources it, to keep each file under 500 lines (ADR-065).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ACCEPTANCE_NEGCTL_PATHS_LOADED:-}" ]] && return 0
_ACCEPTANCE_NEGCTL_PATHS_LOADED=1
_ACCEPTANCE_NEGCTL_PATHS_DIR="${BASH_SOURCE[0]%/*}"
[[ "$_ACCEPTANCE_NEGCTL_PATHS_DIR" == "${BASH_SOURCE[0]}" ]] && _ACCEPTANCE_NEGCTL_PATHS_DIR="."

# _acceptance_is_test_path <path> — a test file: in one of the repository's
# test folders (ADR-069 §4, scripts/lib/test-paths.sh; was hard-coded, #2300).
# shellcheck source=test-paths.sh
source "$_ACCEPTANCE_NEGCTL_PATHS_DIR/test-paths.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" test-paths.sh"
_acceptance_is_test_path() {
    zb_is_test_path "${1:-}"
}

# _acceptance_is_production_path <path> — production code (ADR-069 §6): any
# path except tests (above), docs/ and Markdown files.
_acceptance_is_production_path() {
    local p="${1:-}"
    [[ -n "$p" ]] || return 1
    _acceptance_is_test_path "$p" && return 1
    [[ "$p" == docs/* || "$p" == *.md ]] && return 1
    return 0
}

# _acceptance_is_code_file <file> — code unless it is data or prose (.json,
# .yaml, .yml, .toml, .txt, .md) not opening with #!. A lint checks a file's
# form, so it guards only a file that is no code; code, in any language, needs
# a test of what it does (ADR-069 §6, decided with the user).
_acceptance_is_code_file() {
    local _l=""
    case "${1##*/}" in *.json|*.yaml|*.yml|*.toml|*.txt|*.md) ;; *) return 0 ;; esac
    [[ -f "$1" ]] && IFS= read -r _l 2>/dev/null < "$1"
    [[ "$_l" == '#!'* ]]
}

# acceptance_unclaimed_code_check <design_md> <repo_root>  (#2304, ADR-069 §6)
# A requirement marked no-code or done is never run against the old code, so
# a change could ship code under those labels with nothing showing its tests
# fail without it. When the branch (merge-base..HEAD) changes production code
# and the block declares requirements but none of them is code, print one line
# per production path:
#   UNCLAIMED_CODE <path>
# and return 1. Otherwise print nothing and return 0. An untagged requirement
# counts as code: the negative control checks it as one (design-gate C3 rejects
# it before it gets here). A block with no requirement ids has no status to
# read, and a baseline that does not resolve has no diff to judge — both are
# silent here (the gate's preconditions and Level 1 own those cases).
acceptance_unclaimed_code_check() {
    local design_md="${1:-}" repo_root="${2:-}"
    [[ -n "$design_md" && -n "$repo_root" && -f "$design_md" ]] || return 0
    zb_design_has_contract "$design_md" || return 0
    local _sid
    for _sid in "${_ZBD_SPECS[@]}"; do
        case "${_ZBD_TAG[$_sid]}" in ""|code) return 0 ;; esac
    done
    local base_sha; base_sha="$(zbuild_resolve_merge_base "$repo_root")"
    [[ -n "$base_sha" ]] || return 0
    local p found=0
    while IFS= read -r p; do
        if _acceptance_is_production_path "$p"; then
            printf 'UNCLAIMED_CODE %s\n' "$p"
            found=1
        fi
    done < <(git -C "$repo_root" diff --name-only "$base_sha" HEAD 2>/dev/null || true)
    [[ "$found" -eq 0 ]]
}
