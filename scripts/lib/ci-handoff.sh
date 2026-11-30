#!/usr/bin/env bash
# scripts/lib/ci-handoff.sh — the CI hand-off of a run's PR to the deliver job,
# and post-run's word on it (#2652, ADR-057).
#
# Sourced by the workflows' steps (the pipeline job from the installed engine,
# post-run from its checkout) and by the tests, so the logic runs as written.
# Sourced library: inherits the caller's errexit; does not set it.

[[ -n "${_ZBUILD_CI_HANDOFF_LOADED:-}" ]] && return 0
_ZBUILD_CI_HANDOFF_LOADED=1
_ZB_CI_HANDOFF_DIR="${BASH_SOURCE[0]%/*}"

# zb_ci_handed_v <var> <state_dir> — rc 0 when THIS run's pr stage completed
# and handed delivery off; <var> gets the route (merge or open). One reader for
# the hand-off step and the engine's claim (#2663), so both say the same.
zb_ci_handed_v() {
    local -n _zch="$1"; local _s="$2" _st=""
    _zch=""
    _st="$(jq -r '.stage_statuses.pr // empty' "$_s/pipeline-state.json" 2>/dev/null || true)"
    [[ "$_st" == complete ]] || return 1
    _zch="$(jq -r '.data.handoff // empty' "$_s/artifacts/pr-result.json" 2>/dev/null || true)"
    [[ "$_zch" == merge || "$_zch" == open ]] && return 0
    _zch=""; return 1
}
# zb_ci_handoff <state_dir> <work_branch> <issue> <output_file> <bundle>
# — appends handed=, ready= and route= to <output_file>.
#   handed: THIS run's pr stage completed and handed off (pipeline-state.json is
#     the run's own; hydrate puts back an earlier run's pr-result.json, never it).
#   ready: handed, the run's state is on origin (the deliver run hydrates it:
#     origin's state tip is this run's local one), and the work since main is
#     bundled into <bundle>.
#   route: merge or open when ready; empty otherwise.
zb_ci_handoff() {
    local s="$1" b="$2" issue="$3" out="$4" bundle="$5" sb=""
    local handed=no ready=no route="" lt="" rt="" ls="" sha="" ref=""
    # The state branch is persist's to name (hydrate and persist own it). Loaded
    # here, not when sourced: post-run checks out scripts/lib alone, and uses
    # only the fold and the delivery line.
    # shellcheck source=../../core/state/artifact-persist.sh
    declare -F _artifact_persist_branch_v >/dev/null 2>&1 \
        || source "$_ZB_CI_HANDOFF_DIR/../../core/state/artifact-persist.sh"
    _artifact_persist_branch_v sb "$issue"
    zb_ci_handed_v route "$s" && handed=yes
    if [[ "$handed" == yes ]]; then
        lt="$(git rev-parse -q --verify "refs/heads/${sb}" 2>/dev/null || true)"
        # ls-remote matches by the end of a ref's name: only the state branch's
        # own ref is origin's tip.
        ls="$(git ls-remote origin "refs/heads/${sb}" 2>/dev/null || true)"
        while read -r sha ref; do
            [[ "$ref" == "refs/heads/${sb}" ]] && rt="$sha"
        done <<< "$ls"
        if [[ -n "$lt" && "$lt" == "$rt" ]] \
            && git bundle create "$bundle" "origin/main..refs/heads/${b}" >/dev/null 2>&1; then
            ready=yes
        else
            echo "::error::the run handed its PR off (${route}) but its state is not on origin or its work could not be bundled: no PR will be opened"
        fi
    fi
    [[ "$ready" == yes ]] || route=""
    printf 'handed=%s\nready=%s\nroute=%s\n' "$handed" "$ready" "$route" >> "$out"
}

# zb_ci_fold <pipeline result> <handed> <deliver result> — the run's result with
# its delivery folded in: a hand-off the deliver job did not finish is a failure.
zb_ci_fold() {
    if [[ "${2:-}" == yes && "${3:-}" != success ]]; then printf 'failure'; else printf '%s' "${1:-}"; fi
}

# zb_ci_delivery_line <handed> <deliver result> — the completion comment's word
# on the PR; nothing when the run handed nothing off.
zb_ci_delivery_line() {
    [[ "${1:-}" == yes ]] || return 0
    if [[ "${2:-}" == success ]]; then
        printf 'The deliver job opened the PR with the zbuild-bot App token.'
    elif [[ "${2:-}" == skipped ]]; then
        printf '**The PR was not opened:** the run handed it off, but could not pass it to the deliver job (its state was not on origin, its work could not be bundled, or the run was cancelled). See the hand-off step in the run log.'
    elif [[ "${2:-}" == cancelled ]]; then
        printf '**The PR was not delivered:** the run handed it off, and the deliver job was cancelled (by hand, or its time limit). A PR it opened may be on a commit the run did not test: check its head before merging. See the run log.'
    else
        printf '**The PR was not delivered:** the run handed it off, and the deliver job ended %s. A PR it opened may be on a commit the run did not test: check its head before merging. See the run log.' "${2:-without running}"
    fi
}
