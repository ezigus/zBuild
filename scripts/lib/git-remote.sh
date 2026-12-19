#!/usr/bin/env bash
# scripts/lib/git-remote.sh — resilient remote-branch push reconcile (Issue PR).
#
# The pr-open / merge stages used to run `git push -u origin <b> 2>/dev/null`,
# which hides git's stderr and hard-fails whenever origin already has the branch
# (re-run, resumed pipeline) or has diverged. zbuild_push_reconcile inspects the
# remote tip and pushes safely: absent → push -u, up-to-date → skip,
# fast-forward → plain push, diverged → --force-with-lease (feature branches
# only; NEVER the default branch). Real stderr is surfaced in
# ZBUILD_PUSH_RECONCILE_ERR so callers can put it in pr-output.json .reason.
#
# No new events, no model calls (preserves the pr stage's T0 contract).
# Sourced library: no set -euo pipefail.

# ZBUILD_PUSH_RECONCILE_ERR is read by pr-open / merge plugins that source this
# lib, so shellcheck's "appears unused" (SC2034) is a false positive here.
# shellcheck disable=SC2034

[[ -n "${_ZBUILD_GIT_REMOTE_LOADED:-}" ]] && return 0
_ZBUILD_GIT_REMOTE_LOADED=1

_ZBUILD_GIT_REMOTE_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./default-branch.sh
source "$_ZBUILD_GIT_REMOTE_DIR/default-branch.sh"

# Captured stderr / failure reason (empty on success). Callers read this.
ZBUILD_PUSH_RECONCILE_ERR=""

# _grm_push <git-push-args...> — run `git push`, capturing stderr into
# ZBUILD_PUSH_RECONCILE_ERR (stops the historic 2>/dev/null discard). Returns
# git's own exit code.
_grm_push() {
    local _err _rc
    _err="$(git push "$@" 2>&1 >/dev/null)"; _rc=$?
    [[ $_rc -ne 0 ]] && ZBUILD_PUSH_RECONCILE_ERR="$_err"
    return $_rc
}

# zbuild_default_branch — best-effort remote default branch name (no origin/
# prefix). NEVER empty: falls back to init.defaultBranch, then "main". The
# reconcile guard also hardcodes main/master regardless of what this resolves.
#
# #1655: the trunk lookup is now the shared zbuild_resolve_default_branch, so a
# repo whose trunk is `develop` or `trunk` is recognized and protected from a
# force-push — the old body only consulted origin/HEAD, then guessed "main", so
# on such a repo the guard below compared against the wrong name entirely.
#
# The never-empty tail is kept ON PURPOSE and is not the defect #1655 removes.
# This name feeds ONE decision — "is the branch about to be force-pushed the
# trunk?" — where an unknown answer must fail CLOSED. The merge-base resolver's
# unknown answer must fail LOUD (empty), because there guessing produces a
# confident wrong baseline. Same lookup, deliberately different tails.
zbuild_default_branch() {
    local ref
    ref="$(zbuild_resolve_default_branch)"
    if [[ -n "$ref" ]]; then
        printf '%s\n' "$ref"
        return 0
    fi
    ref="$(git config init.defaultBranch 2>/dev/null)"
    printf '%s\n' "${ref:-main}"
}

# zbuild_push_reconcile <branch> — reconcile origin/<branch> with local HEAD,
# then ensure it is pushed. Return codes:
#   0  success (pushed / fast-forwarded / force-with-lease / already-up-to-date)
#   2  bad input (empty branch)
#   3  genuine failure (stderr in ZBUILD_PUSH_RECONCILE_ERR)
#   4  refused: would force-push the default branch
zbuild_push_reconcile() {
    local branch="${1:-}"
    ZBUILD_PUSH_RECONCILE_ERR=""

    if [[ -z "$branch" ]]; then
        ZBUILD_PUSH_RECONCILE_ERR="empty branch"
        return 2
    fi

    local remote_ls ls_rc
    remote_ls="$(git ls-remote --heads origin "refs/heads/$branch" 2>&1)"; ls_rc=$?
    if [[ $ls_rc -ne 0 ]]; then
        ZBUILD_PUSH_RECONCILE_ERR="ls-remote failed: $remote_ls"
        return 3
    fi

    # ls-remote matches by the end of a name: keep only the branch's own ref.
    local remote_sha="" _ls_sha _ls_ref
    while read -r _ls_sha _ls_ref; do
        if [[ "$_ls_ref" == "refs/heads/$branch" ]]; then
            remote_sha="$_ls_sha"
            break
        fi
    done <<< "$remote_ls"

    # ── ABSENT: remote has no such branch → first push ───────────────────────
    if [[ -z "$remote_sha" ]]; then
        _grm_push -u origin "$branch" && return 0
        return 3
    fi

    # ── PRESENT: reconcile against the remote tip ────────────────────────────
    local local_sha
    local_sha="$(git rev-parse HEAD 2>/dev/null)"

    # Bring the origin tip object local so ancestry / lease checks are accurate.
    git fetch origin "$branch" >/dev/null 2>&1 || true

    # Never blind-force: if we can't resolve the tip object, fail loud.
    if ! git cat-file -e "${remote_sha}^{commit}" 2>/dev/null; then
        ZBUILD_PUSH_RECONCILE_ERR="cannot resolve origin tip ${remote_sha} (fetch failed)"
        return 3
    fi

    # ── UP-TO-DATE: nothing to push ──────────────────────────────────────────
    if [[ "$remote_sha" == "$local_sha" ]]; then
        git branch --set-upstream-to="origin/${branch}" "$branch" >/dev/null 2>&1 || true
        return 0
    fi

    # ── FAST-FORWARD: remote tip is an ancestor of HEAD ──────────────────────
    if git merge-base --is-ancestor "$remote_sha" HEAD 2>/dev/null; then
        _grm_push origin "$branch" && return 0
        return 3
    fi

    # ── REMOTE STRICTLY AHEAD: HEAD is an ancestor of the remote tip ─────────
    # Remote has commits we don't (this is NOT divergence). A force-with-lease
    # here would rewind origin and DELETE those remote-only commits — the lease
    # is pinned to the tip we just read, so it would NOT refuse. No-op skip so
    # only true divergence (neither sha an ancestor of the other) can force.
    if git merge-base --is-ancestor HEAD "$remote_sha" 2>/dev/null; then
        return 0
    fi

    # ── DIVERGED: safe force, but NEVER the default branch ───────────────────
    local def; def="$(zbuild_default_branch)"
    if [[ "$branch" == "$def" || "$branch" == "main" || "$branch" == "master" ]]; then
        ZBUILD_PUSH_RECONCILE_ERR="refusing to force-push default branch '${branch}'"
        return 4
    fi

    # --force-with-lease pinned to the sha we read: refuses if origin advanced.
    _grm_push --force-with-lease="${branch}:${remote_sha}" origin "$branch" && return 0
    return 3
}

# zbuild_push_branch_no_rewind <branch> — push refs/heads/<branch> to origin,
# replacing whatever is there, EXCEPT when origin is ahead of it (#2264).
#
# The post-run step force-pushes the run branch so a re-run that started over
# replaces the old attempt (a diverged branch is the normal re-run shape). But a
# local ref that origin is AHEAD of is not a newer attempt — it is a stale ref,
# and the stage-end pushes already put the newer commits on origin. #1844 run
# 37066147994 force-pushed exactly that and rewound the run's work off the
# branch. Refuse it; the caller reports. rc 0 pushed or nothing to do, 1 refused
# (stale), 3 push or lookup failed. Reason in ZBUILD_PUSH_RECONCILE_ERR.
zbuild_push_branch_no_rewind() {
    local branch="${1:-}"
    ZBUILD_PUSH_RECONCILE_ERR=""
    [[ -n "$branch" ]] || { ZBUILD_PUSH_RECONCILE_ERR="empty branch"; return 3; }
    local local_sha; local_sha="$(git rev-parse -q --verify "refs/heads/$branch^{commit}" 2>/dev/null)" \
        || { ZBUILD_PUSH_RECONCILE_ERR="no local branch '$branch'"; return 3; }
    local remote_ls; remote_ls="$(git ls-remote --heads origin "refs/heads/$branch" 2>&1)" \
        || { ZBUILD_PUSH_RECONCILE_ERR="ls-remote failed: $remote_ls"; return 3; }
    local remote_sha="${remote_ls%%[[:space:]]*}"
    if [[ -n "$remote_sha" && "$remote_sha" != "$local_sha" ]]; then
        git fetch -q origin "refs/heads/$branch" >/dev/null 2>&1 || true
        # Never push blind: a tip we cannot see might be ahead of us.
        if ! git cat-file -e "${remote_sha}^{commit}" 2>/dev/null; then
            ZBUILD_PUSH_RECONCILE_ERR="cannot resolve origin tip ${remote_sha:0:8} (fetch failed) — not pushing over it"
            return 3
        fi
        if git merge-base --is-ancestor "$local_sha" "$remote_sha" 2>/dev/null; then
            ZBUILD_PUSH_RECONCILE_ERR="origin/$branch (${remote_sha:0:8}) is ahead of the local ref (${local_sha:0:8}) — refusing to rewind it"
            return 1
        fi
    fi
    [[ "$remote_sha" == "$local_sha" ]] && return 0
    _grm_push --force origin "refs/heads/$branch:refs/heads/$branch" && return 0
    return 3
}
