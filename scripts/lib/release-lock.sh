#!/usr/bin/env bash
# scripts/lib/release-lock.sh — one release at a time (#1602, ADR-048 §3).
# The lock is a ref in the repository: GitHub refuses to create a ref that
# exists, so two releases cannot both hold it. NO_GITHUB without a gh seam
# (ZBUILD_GH_CMD) skips it.
#
# Sourced library: inherits caller's pipefail; no set -euo pipefail here.

[[ -n "${_ZBUILD_RELEASE_LOCK_LOADED:-}" ]] && return 0
_ZBUILD_RELEASE_LOCK_LOADED=1

# shellcheck source=./helpers.sh
source "${BASH_SOURCE[0]%/*}/helpers.sh"

_RL_REFS='repos/{owner}/{repo}/git/refs'
_RL_REF='zbuild/release-lock'
_RL_CLEAR="gh api -X DELETE '${_RL_REFS}/${_RL_REF}'"

_rl_skipped() { [[ "${NO_GITHUB:-}" == "true" && -z "${ZBUILD_GH_CMD:-}" ]]; }

release_lock_take() {
    _rl_skipped && return 0
    local sha out
    sha="$(git rev-parse HEAD)" || { error "release: cannot take the release lock — no HEAD commit"; return 1; }
    out="$("${ZBUILD_GH_CMD:-gh}" api "$_RL_REFS" -f "ref=refs/${_RL_REF}" -f "sha=${sha}" 2>&1)" && return 0
    error "release: could not take the release lock (refs/${_RL_REF}) — another release may be running: ${out}"
    error "If no release is running, delete the lock left behind: ${_RL_CLEAR}"
    return 1
}

release_lock_delete() {
    _rl_skipped && return 0
    "${ZBUILD_GH_CMD:-gh}" api -X DELETE "${_RL_REFS}/${_RL_REF}" >/dev/null && return 0
    error "release: could not delete the release lock; delete it with: ${_RL_CLEAR}"
    return 1
}
