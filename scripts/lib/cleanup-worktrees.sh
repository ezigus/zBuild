# cleanup-worktrees.sh — the worktree scan and its plan. Moved from cleanup.sh (move only); sourced by it.

# ─── _cleanup_scan_worktrees <age_days> ──────────────────────────────────────
# Emit one decision per examined per-run worktree: "<path>\t<decision>\t<reason>",
# where <decision> is `prune` (reclaimable; reason carries branch + age) or `skip`
# (kept; reason names the guard that fired).
#
# #1634: reporting only the selected entries made a clean scan and a BROKEN scan
# indistinguishable — "no candidates because everything is protected" and "no
# candidates because the filter matched nothing" produced identical empty output.
# Four defects shipped behind that silence (path canonicalisation, run-id reuse,
# an ignored ZBUILD_WORKTREE_ROOT, an unconditional rmdir of the operator's root);
# none announced itself, because doing nothing looked exactly like success.
# Naming the guard that fired is what makes the difference visible.
#
# Callers that ACT on this must filter to `decision == prune` — see scripts/zbuild.
#
# Per-run worktrees (#888) are the largest artifact a run leaves — a full working
# tree each. Reuses the existing porcelain parsing and safety predicates in this
# file rather than adding a second worktree scanner.
#
# KEEPS (emits `skip`, never `prune`) a worktree that:
#   - belongs to the currently-active run ($ZBUILD_RUN_ID) — resume needs it;
#   - is newer than <age_days>;
#   - has uncommitted work, or sits on a detached HEAD carrying commits no ref
#     points at. Those are the two kinds of work a removal genuinely destroys,
#     and a pruner that can eat work is worse than none. Committed work on a
#     named branch is NOT in that set — see the note at the check itself.
# Worktrees outside the run root are not ours and are filtered silently.
_cleanup_scan_worktrees() {
    # 7, matching scripts/zbuild's cl_age_days. These two defaults are
    # INDEPENDENT — this scanner is called directly by tests and by the intake
    # diagnostic path, not only through the CLI — so both must move together.
    local age_days="${1:-7}"
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_days * 86400 ))
    # MUST be called from inside the target repository: the git invocations below
    # operate on $PWD. A caller in the wrong directory gets an empty scan with no
    # error — the same silent-no-op shape as the canonicalisation bug. Resolve the
    # repo once and use -C everywhere rather than relying on the caller's cwd.
    local repo_root
    if ! repo_root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
        printf '_cleanup_scan_worktrees: not inside a git repository\n' >&2
        return 2
    fi

    # BOTH layouts, because zbuild_worktree_path supports both:
    #   co-located (default): <run_root>/<run_id>/worktree
    #   override:             $ZBUILD_WORKTREE_ROOT/<run_id>   (no /worktree suffix)
    # Matching only the first made cleanup a silent no-op for override installs.
    local run_root="${ZBUILD_RUN_ROOT:-${HOME}/.zbuild}/runs"
    # #141 (ADR-059 §2): trees are now keyed by ISSUE and live at
    # <repo_root>/issues/<N>/worktree. A scanner that knows only the two older
    # shapes reports "no candidates" for a store full of them — indistinguishable
    # from a clean machine, and the fail-OPEN direction, which is the same defect
    # class the state-dir scanners had.
    # The WORKTREE base, not the state base — they are different roots on
    # purpose (state follows #1127's fence, the worktree follows the run root),
    # and reading the wrong one made this scanner blind to every #141 tree.
    local layout_root=""
    if declare -F zbuild_layout_worktree_repo_root >/dev/null 2>&1; then
        layout_root="$(zbuild_layout_worktree_repo_root 2>/dev/null || true)"
    fi
    local override_root=""
    if declare -F zbuild_worktree_root >/dev/null 2>&1; then
        override_root="$(zbuild_worktree_root 2>/dev/null || true)"
    else
        override_root="${ZBUILD_WORKTREE_ROOT:-}"
    fi
    [[ -d "$run_root" || -n "$override_root" || -d "$layout_root" ]] || return 0
    # CANONICALISE. `git worktree list` reports resolved paths (/private/tmp/... on
    # macOS, where /tmp and /var are symlinks), so comparing against an unresolved
    # run root silently matches nothing and the scanner reports no candidates —
    # a pruner that appears to work and reclaims nothing.
    run_root="$( (cd "$run_root" 2>/dev/null && pwd -P) || printf '%s' "$run_root" )"
    [[ -n "$override_root" ]] && override_root="$( (cd "$override_root" 2>/dev/null && pwd -P) || printf '%s' "$override_root" )"
    [[ -n "$layout_root" ]] && layout_root="$( (cd "$layout_root" 2>/dev/null && pwd -P) || printf '%s' "$layout_root" )"

    local wt branch mtime age_d _listed
    _listed="$(git -C "$repo_root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{print $2}')"
    while IFS= read -r wt; do
        [[ -n "$wt" && -d "$wt" ]] || continue
        # Ours under either layout. Anything outside the zbuild run root is not
        # ours to examine, so it is filtered silently — no skip line. Every
        # worktree that IS ours produces a decision from here on (#1634).
        local _mine=0
        case "$wt" in "$run_root"/*/worktree) _mine=1 ;; esac
        [[ -n "$override_root" ]] && case "$wt" in "$override_root"/*) _mine=1 ;; esac
        if [[ -n "$layout_root" ]]; then
            case "$wt" in
                "$layout_root"/issues/*/worktree|"$layout_root"/goals/*/worktree) _mine=1 ;;
            esac
        fi
        [[ "$_mine" -eq 1 ]] || continue
        # Never the active run.
        if [[ -n "${ZBUILD_RUN_ID:-}" ]] \
           && { [[ "$wt" == "$run_root/${ZBUILD_RUN_ID}/worktree" ]] \
                || { [[ -n "$override_root" ]] && [[ "$wt" == "$override_root/${ZBUILD_RUN_ID}" ]]; }; }; then
            # Strip separators from the interpolated id: these lines are
            # tab-delimited and feed a delete path, so a run id carrying a tab
            # must not be able to shift a caller's field split.
            local _rid="${ZBUILD_RUN_ID//[$'\t\n']/ }"
            printf '%s\tskip\tactive run (ZBUILD_RUN_ID=%s)\n' "$wt" "$_rid"
            continue
        fi
        # #141: an ISSUE-keyed tree is shared by every run of that issue, so
        # ZBUILD_RUN_ID cannot identify it — ask the per-issue lock.
        local _held=""
        _cleanup_tree_held_v _held "$wt"
        if [[ -n "$_held" ]]; then printf '%s\tskip\t%s\n' "$wt" "$_held"; continue; fi
        mtime="$(stat -c %Y "$wt" 2>/dev/null || stat -f %m "$wt" 2>/dev/null || echo 0)"
        [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
        if [[ "$mtime" -gt "$cutoff" ]]; then
            printf '%s\tskip\tnewer than %sd\n' "$wt" "$age_days"
            continue
        fi
        branch="$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")"
        # Refuse anything holding work.
        if [[ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]]; then
            printf '%s\tskip\tuncommitted work\n' "$wt"
            continue
        fi
        # Committed work on a NAMED branch is not at risk here and must not block:
        # the ref lives in the repository, not in the worktree, so removing the
        # tree leaves the branch and every commit on it exactly where they were.
        # Gating on unpushed-ness (as this once did) made a branch that was never
        # pushed permanently unreclaimable — and a run that dies before its first
        # push is precisely the run whose tree needs reclaiming, so the guard
        # fired hardest on the only case that mattered (#1869).
        #
        # A DETACHED head is the real exception: commits made there are reachable
        # from no ref, so removing the tree strands them. Keep those.
        if [[ -z "$branch" || "$branch" == "HEAD" ]]; then
            local _unref
            _unref="$(git -C "$wt" rev-list --count HEAD --not --branches --tags --remotes 2>/dev/null || echo 0)"
            [[ "$_unref" =~ ^[0-9]+$ ]] || _unref=1   # unparseable → fail closed
            if [[ "$_unref" -gt 0 ]]; then
                printf '%s\tskip\tdetached commits reachable from no ref\n' "$wt"
                continue
            fi
        fi
        age_d=$(( (now - mtime) / 86400 ))
        printf '%s\tprune\tbranch=%s age=%sd\n' "$wt" "${branch:-<detached>}" "$age_d"
    done <<< "$_listed"

    # #2541 (ADR-059 §2): an issue's or goal's tree folder git no longer lists —
    # its registration pruned, or made by an older install. The loop above never
    # sees it, so without this it stays forever. Same lock and age guards; what it
    # holds is no git worktree any more, so there is no work git could keep.
    if [[ -n "$layout_root" ]]; then
        for wt in "$layout_root"/issues/*/worktree "$layout_root"/goals/*/worktree; do
            [[ -d "$wt" ]] || continue
            grep -qxF -- "$wt" <<< "$_listed" && continue
            local _held=""
            _cleanup_tree_held_v _held "$wt"
            if [[ -n "$_held" ]]; then printf '%s\tskip\t%s\n' "$wt" "$_held"; continue; fi
            mtime="$(stat -c %Y "$wt" 2>/dev/null || stat -f %m "$wt" 2>/dev/null || echo 0)"
            [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
            if [[ "$mtime" -gt "$cutoff" ]]; then
                printf '%s\tskip\tnewer than %sd\n' "$wt" "$age_days"
                continue
            fi
            age_d=$(( (now - mtime) / 86400 ))
            printf '%s\tprune\tgit no longer lists this tree age=%sd\n' "$wt" "$age_d"
        done
    fi
}

# ─── _cleanup_apply_worktree_plan <path>... ──────────────────────────────────
# Remove each worktree, then its now-empty run dir. `git worktree remove` is used
# (not rm -rf) so git's administrative entry under .git/worktrees goes too;
# rm -rf alone would leave a registration that `git worktree list` still reports.
# MUST be called from inside the target repository (see _cleanup_scan_worktrees):
# `git worktree remove`/`prune` act on the repo resolved from $PWD.
_cleanup_apply_worktree_plan() {
    local wt rc=0
    local repo_root
    if ! repo_root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
        printf '_cleanup_apply_worktree_plan: not inside a git repository\n' >&2
        return 2
    fi
    # Resolved once: the co-located run root, used below to tell a per-run dir
    # (safe to rmdir when empty) from the operator's configured worktree root.
    local _run_root_l; _run_root_l="${ZBUILD_RUN_ROOT:-${HOME}/.zbuild}/runs"
    _run_root_l="$( (cd "$_run_root_l" 2>/dev/null && pwd -P) || printf '%s' "$_run_root_l" )"
    # The configured override root, resolved the same way _cleanup_scan_worktrees
    # resolves it. This is KNOWN, not inferred: no path-shape test can tell
    # $ZBUILD_WORKTREE_ROOT/<id> from <run_root>/<id>/worktree once the operator
    # points the override root inside the run root (e.g. ~/.zbuild/runs/wt), and
    # inferring there deletes the very directory they configured.
    local _ovr_root_l=""
    if declare -F zbuild_worktree_root >/dev/null 2>&1; then
        _ovr_root_l="$(zbuild_worktree_root 2>/dev/null || true)"
    else
        _ovr_root_l="${ZBUILD_WORKTREE_ROOT:-}"
    fi
    [[ -n "$_ovr_root_l" ]] && _ovr_root_l="$( (cd "$_ovr_root_l" 2>/dev/null && pwd -P) || printf '%s' "$_ovr_root_l" )"
    local _lay_root_l=""
    declare -F zbuild_layout_worktree_repo_root >/dev/null 2>&1 \
        && _lay_root_l="$(zbuild_layout_worktree_repo_root 2>/dev/null || true)"
    [[ -n "$_lay_root_l" ]] && _lay_root_l="$( (cd "$_lay_root_l" 2>/dev/null && pwd -P) || printf '%s' "$_lay_root_l" )"
    for wt in "$@"; do
        [[ -n "$wt" ]] || continue
        # Defence-in-depth: re-check for uncommitted work at delete-time, mirroring
        # _cleanup_apply_branch_plan. The scanner already excludes dirty worktrees,
        # but a race or a hand-crafted plan can bypass that. This pre-check only
        # buys the NAMED refusal message — `git worktree remove` runs WITHOUT
        # --force so git re-checks dirtiness itself at removal time. --force would
        # reopen a TOCTOU window: a concurrent write landing between the check and
        # the removal would be destroyed silently, which is the #1621 failure mode
        # this issue exists to prevent.
        if [[ -d "$wt" && -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]]; then
            printf 'cleanup: refusing to remove worktree with uncommitted work: %s\n' "$wt" >&2
            rc=1
            continue
        fi
        # #2541: a tree folder git no longer lists has no registration to
        # remove; it goes as a folder, and only at the place an issue's or goal's
        # tree lives.
        if [[ -d "$wt" && -n "$_lay_root_l" ]]; then
            local _wt_c; _wt_c="$( (cd "$wt" 2>/dev/null && pwd -P) || printf '%s' "$wt" )"
            case "$_wt_c" in
                "$_lay_root_l"/issues/*/worktree|"$_lay_root_l"/goals/*/worktree)
                    if ! grep -qxF -- "$_wt_c" <<< "$(git -C "$repo_root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{print $2}')"; then
                        rm -rf -- "$_wt_c" 2>/dev/null || { printf 'cleanup: could not remove %s\n' "$wt" >&2; rc=1; }
                        continue
                    fi ;;
            esac
        fi
        local err
        if ! err="$(git -C "$repo_root" worktree remove "$wt" 2>&1)"; then
            printf 'cleanup: could not remove worktree %s: %s\n' "$wt" "${err:-<no git output>}" >&2
            rc=1
            continue
        fi
        # Layout-aware: only rmdir the parent when it is a per-run dir under the
        # run root (co-located layout). In override layout the parent IS the
        # operator's configured root — never rmdir it. The old */worktree suffix
        # check fired on override paths with run_id='worktree', silently deleting
        # the configured root once the last worktree went.
        # $_run_root_l is loop-invariant — resolved once above, not per worktree.
        # If the run root does not resolve (never created), the raw string stays
        # and the comparison simply fails to match: the fail-safe direction, since
        # a missed rmdir leaves an empty dir behind while a wrong one deletes the
        # operator's configured root.
        local wt_parent; wt_parent="$(dirname "$wt")"
        local _wt_pc; _wt_pc="$( (cd "$wt_parent" 2>/dev/null && pwd -P) || printf '%s' "$wt_parent" )"
        if [[ -n "$_ovr_root_l" && "$_wt_pc" == "$_ovr_root_l" ]]; then
            : # the parent IS the operator's configured root — never rmdir it
        elif [[ "$(dirname "$_wt_pc")" == "$_run_root_l" ]]; then
            rmdir "$wt_parent" 2>/dev/null || true
        fi
    done
    git -C "$repo_root" worktree prune 2>/dev/null || true
    return $rc
}

# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  Issue-keyed retention — the second clock (#1632 policy, generalised)      ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# One retention number, two clocks. Most targets age from their own last touch:
# they are garbage or regenerable. Two do not — `zbuild/issue-*` branches and
# `zbuild/state/issue-*` branches are LIVE WORK for an open issue. A work branch
# holds unmerged code; the state branch is the prior work ADR-021 feeds into the
# next run of that same issue. Ageing those from last touch destroys work
# mid-flight, so they age from the issue's CLOSE instead.
