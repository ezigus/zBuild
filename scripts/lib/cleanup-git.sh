# cleanup-git.sh — what cleanup asks git: the current branch, unsaved work, branches, stashes, live runs. Moved from cleanup.sh (move only); sourced by it.

# _cleanup_is_current_branch <branch>
# True if the branch is the HEAD of any worktree of the current repo.
_cleanup_is_current_branch() {
    local b="$1"
    local head
    head="$(git symbolic-ref --short HEAD 2>/dev/null || true)"
    [[ "$head" == "$b" ]] && return 0
    # Scan worktrees: any worktree HEAD matching <b> counts as "current".
    local line
    while IFS= read -r line; do
        case "$line" in
            "branch refs/heads/$b") return 0 ;;
        esac
    done < <(git worktree list --porcelain 2>/dev/null || true)
    return 1
}

# _cleanup_has_uncommitted_work <branch>
# True if a worktree checking out <branch> has unstaged, staged, OR untracked
# changes. Fail-CLOSED: any error checking returns true (caller skips delete).
_cleanup_has_uncommitted_work() {
    local b="$1"
    # Locate worktree path for the branch (porcelain v1).
    local wt_path="" line cur_path=""
    while IFS= read -r line; do
        case "$line" in
            "worktree "*) cur_path="${line#worktree }" ;;
            "branch refs/heads/$b") wt_path="$cur_path"; break ;;
            "") cur_path="" ;;
        esac
    done < <(git worktree list --porcelain 2>/dev/null || true)
    # No worktree → branch cannot have uncommitted work.
    [[ -z "$wt_path" ]] && return 1
    [[ ! -d "$wt_path" ]] && return 0  # worktree path missing → fail-closed
    (
        cd "$wt_path" || exit 0
        git diff --quiet HEAD -- 2>/dev/null || exit 0
        git diff --cached --quiet 2>/dev/null || exit 0
        local untracked
        untracked="$(git ls-files --others --exclude-standard 2>/dev/null || echo "X")"
        [[ -n "$untracked" ]] && exit 0
        exit 1
    )
}

# _cleanup_has_unpushed_commits <branch>
# True if local branch is ahead of its upstream OR has no upstream configured.
# Fail-CLOSED: assume unpushed on any error.
_cleanup_has_unpushed_commits() {
    local b="$1"
    local upstream
    upstream="$(git rev-parse --abbrev-ref "$b@{upstream}" 2>/dev/null || true)"
    if [[ -z "$upstream" ]]; then
        return 0  # no upstream → treat as unpushed
    fi
    local ahead
    ahead="$(git rev-list --count "$upstream..$b" 2>/dev/null || echo "X")"
    if [[ "$ahead" == "X" ]]; then
        return 0  # error → fail-closed (unpushed)
    fi
    [[ "$ahead" -gt 0 ]] && return 0
    return 1
}

# _cleanup_has_merged_pr <branch>
# True if `gh` reports a merged PR with <branch> as head.
# Fail-CLOSED: gh missing / error / parse failure → return 1 (NOT merged →
# caller refuses to delete unless --force).
_cleanup_has_merged_pr() {
    local b="$1"
    command -v gh >/dev/null 2>&1 || return 1
    local out
    out="$(gh pr list --head "$b" --state merged --json number --jq 'length' 2>/dev/null || echo "X")"
    if [[ "$out" == "X" || -z "$out" ]]; then
        return 1
    fi
    [[ "$out" =~ ^[0-9]+$ ]] || return 1
    [[ "$out" -gt 0 ]] && return 0
    return 1
}

# ─── State-file scanner ─────────────────────────────────────────────────────
# _cleanup_scan_state_files <state_dir> <age_days> <force_bool>
# Prints one candidate per line: "<filepath>\t<reason>"
# Reason: "status=<s>;age=<days>d"
_cleanup_scan_state_files() {
    local state_dir="$1" age_days="$2" force="$3"
    [[ -d "$state_dir" ]] || return 0
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_days * 86400 ))
    local f
    # LEGACY FLAT PATH ONLY. Per-run state under runs/<id>/ moved to
    # _cleanup_scan_state_dirs (#1920), which reclaims the whole job folder
    # instead of the three JSON files inside it. Scanning both here would leave
    # two scanners deciding the same run — the drift #1682 exists to prevent.
    for f in "$state_dir"/pipeline-state*.json; do
        [[ -f "$f" ]] || continue
        # Skip .bak / .lock siblings (we never glob them anyway since pattern
        # ends in .json, but stay defensive).
        case "$f" in
            *.bak|*.lock) continue ;;
        esac
        local status
        status="$(jq -r '.status // ""' "$f" 2>/dev/null || echo "")"
        # in_progress NEVER pruned (even with --force) — running pipelines.
        [[ "$status" == "in_progress" ]] && continue
        # interrupted only with --force (preserves resume per ADR-027).
        if [[ "$status" == "interrupted" && "$force" != "true" ]]; then
            continue
        fi
        # Status must be in known terminal set OR force.
        case "$status" in
            complete|failed|aborted|interrupted) ;;
            *)
                [[ "$force" == "true" ]] || continue
                ;;
        esac
        # Age check (skip if newer than cutoff).
        # GNU stat first (Linux CI), then BSD (macOS dev). BSD stat -f doesn't
        # clean-fail on Linux — it returns garbage with rc=0, so trying it first
        # leaves non-numeric text in $mtime → arithmetic aborts under set -u.
        # (Codex P2 on #577 + Coverage CI failure.)
        local mtime
        mtime="$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo "0")"
        [[ "$mtime" -gt "$cutoff" ]] && continue
        local age_d=$(( (now - mtime) / 86400 ))
        printf '%s\tstatus=%s;age=%sd\n' "$f" "$status" "$age_d"
    done
}

# ─── Branch scanner ─────────────────────────────────────────────────────────
# _cleanup_scan_branches <force_bool> [age_days]
# Prints: "<branch>\t<decision>\t<reason>"
# decision ∈ {prune, skip}
#
# age_days added alongside the issue-close clock. Before it, branches were the
# ONLY category with no age gate of any kind: a merged PR made a branch
# instantly prunable no matter how recent, and nothing else ever aged one out.
#
# A `zbuild/issue-*` branch holds the actual CODE for an issue, so it ages from
# the issue's close, not from last touch — the strongest case for the second
# clock. The merged-PR fast path is kept ahead of it: once the work is merged the
# branch is redundant regardless of whether the issue is still open, and that is
# the common case this command was written for.
_cleanup_scan_branches() {
    local force="$1"
    local age_days="${2:-}"
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
    local b
    while IFS= read -r b; do
        b="${b## }"; b="${b#\* }"; b="${b## }"
        [[ -z "$b" ]] && continue
        [[ "$b" != zbuild/issue-* ]] && continue
        if _cleanup_is_current_branch "$b"; then
            printf '%s\tskip\tcurrent branch / active worktree\n' "$b"
            continue
        fi
        if _cleanup_has_uncommitted_work "$b"; then
            printf '%s\tskip\tuncommitted work in worktree\n' "$b"
            continue
        fi
        if _cleanup_has_unpushed_commits "$b"; then
            printf '%s\tskip\tunpushed commits / no upstream\n' "$b"
            continue
        fi
        if _cleanup_has_merged_pr "$b"; then
            printf '%s\tprune\tmerged PR\n' "$b"
            continue
        fi
        # Issue-close clock. Only consulted when an age was asked for, so every
        # existing caller keeps its exact behaviour.
        if [[ "$age_days" =~ ^[0-9]+$ ]]; then
            local _b_mtime _b_age _b_dec
            _b_mtime="$(git log -1 --format='%ct' "$b" 2>/dev/null || echo 0)"
            [[ "$_b_mtime" =~ ^[0-9]+$ ]] || _b_mtime=0
            _b_age=$(( ( $(date +%s) - _b_mtime ) / 86400 ))
            _b_dec="$(_cleanup_issue_ref_decision "$b" "$age_days" "$_b_age")"
            if [[ "$_b_dec" == prune* ]]; then
                printf '%s\t%s\n' "$b" "$_b_dec"
                continue
            fi
            # A PROVABLY OPEN issue outranks --force. --force means "this branch
            # is dead even though no PR merged"; it does not mean "delete the
            # work branch of an issue I am still working on". Without this the
            # decision fell through to the force arm below and was emitted as
            # `prune  force`, which is precisely the mid-flight destruction the
            # issue clock exists to prevent.
            if [[ "$_b_dec" == *"is open"* ]]; then
                printf '%s\t%s (open issues outrank --force)\n' "$b" "$_b_dec"
                continue
            fi
            # Every other skip — unknown state, unreadable close date — is
            # fail-closed for the ordinary path but MUST yield to --force.
            # Making "I cannot tell" unforceable would leave anyone without
            # working `gh` unable to prune a branch at all, which is a worse
            # failure than the one being guarded against.
            if [[ "$force" != "true" ]]; then
                printf '%s\t%s\n' "$b" "$_b_dec"
                continue
            fi
        fi
        if [[ "$force" == "true" ]]; then
            printf '%s\tprune\tforce (clean, pushed, no merged PR)\n' "$b"
        else
            printf '%s\tskip\tno merged PR (use --force)\n' "$b"
        fi
    done < <(git branch --list 'zbuild/issue-*' --format '%(refname:short)' 2>/dev/null || true)
}

# ─── Apply plan ─────────────────────────────────────────────────────────────
# _cleanup_apply_plan <candidates_TSV> <dry_run_bool>
# candidates_TSV is the output of a scanner (one record per line).
# Returns 0 on success.
_cleanup_apply_plan() {
    local data="$1" dry_run="$2"
    [[ -z "$data" ]] && return 0
    local line
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        local target; target="${line%%$'\t'*}"
        if [[ "$dry_run" == "true" ]]; then
            continue
        fi
        if [[ -f "$target" ]]; then
            rm -f -- "$target" "$target.bak" "$target.lock" 2>/dev/null || true
        fi
    done <<<"$data"
}

# _cleanup_apply_branch_plan <branch_plan_TSV> <dry_run_bool>
# Each line: "<branch>\t<decision>\t<reason>". Deletes branches whose decision == prune.
_cleanup_apply_branch_plan() {
    local data="$1" dry_run="$2"
    [[ -z "$data" ]] && return 0
    local line
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        local b decision
        b="${line%%$'\t'*}"
        local rest="${line#*$'\t'}"
        decision="${rest%%$'\t'*}"
        [[ "$decision" != "prune" ]] && continue
        if [[ "$dry_run" == "true" ]]; then
            continue
        fi
        # Re-verify safety predicates immediately before delete (defence in depth).
        if _cleanup_is_current_branch "$b"; then continue; fi
        if _cleanup_has_uncommitted_work "$b"; then continue; fi
        if _cleanup_has_unpushed_commits "$b"; then continue; fi
        git branch -D "$b" >/dev/null 2>&1 || true
    done <<<"$data"
}

# ─── Active-run predicate (#594) ────────────────────────────────────────────
# _cleanup_is_active_run <run_id>
# True if any pipeline-state-*.json in $ZBUILD_STATE_DIR has matching .run_id
# AND .status == "in_progress". Fail-CLOSED: jq parse errors on a file we
# can't read are treated as "could be active" → return 0.
_cleanup_is_active_run() {
    local rid="$1"
    [[ -z "$rid" ]] && return 1

    # #141: the globs come from core/state/layout.sh, which the WRITER uses too.
    # This function decides whether a run is live, and three destructive
    # scanners are gated on its answer — so a glob that stops matching when the
    # layout moves would report "no run is live" and un-gate all three against
    # running jobs. That is the FAIL-OPEN direction, and it is indistinguishable
    # from "nothing is running". Sharing one definition with the writer is what
    # makes the two impossible to disagree about.
    local state_dir="${ZBUILD_STATE_DIR:-}"
    if [[ -z "$state_dir" ]]; then
        if declare -F zbuild_layout_state_root >/dev/null 2>&1; then
            state_dir="$(zbuild_layout_state_root)"
        else
            # layout.sh is sourced DEFENSIVELY above, so it can be absent on a
            # damaged install. Calling the resolver unconditionally would then
            # yield an empty state_dir, `[[ -d "" ]]` would fail, and this would
            # answer "no run is live" — the FAIL-OPEN direction, on the very
            # predicate three destructive scanners are gated by. The literal
            # expression is the floor, and it is what this line used to be.
            state_dir="${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}"
        fi
    fi
    # #141: DO NOT early-return on `[[ -d "$state_dir" ]]` in the default case.
    # Runs now nest under the DATA root (`repos/<repo>/issues/<N>/runs/...`), so
    # the STATE root can be absent on a machine with live runs — "that one
    # directory is missing" no longer means "nothing is running". Gating on it
    # answered "no run is live" WHILE a run was in progress: the FAIL-OPEN
    # direction, on the predicate three destructive scanners are gated by.
    # Caught by tests/unit/layout-switch-test.sh SPEC-3.
    #
    # Only the pinned-override case still has one authoritative root, so only it
    # keeps the early return.
    if [[ -n "${ZBUILD_STATE_DIR:-}" ]]; then
        [[ -d "$state_dir" ]] || return 1
    fi
    # #887: per-run dirs (runs/<id>/) plus the legacy flat path — and the
    # PATTERNS come from the resolver too, not just the root. Inlining them here
    # would leave this function silently stale the next time layout.sh's globs
    # change, which is the exact divergence this shares a definition to prevent.
    local f _glob _globs
    if declare -F zbuild_layout_state_file_globs >/dev/null 2>&1; then
        # Pass the root ONLY when the operator pinned one (ZBUILD_STATE_DIR).
        # Otherwise let the resolver answer for itself — since #141 the run dirs
        # live under the DATA root (`repos/<repo>/issues/<N>/runs/...`), not
        # under the state root, so forcing $state_dir as the base makes the
        # issue-keyed globs point at a directory that does not exist and the
        # predicate answers "no run is live". That is the FAIL-OPEN direction
        # this whole file exists to avoid.
        if [[ -n "${ZBUILD_STATE_DIR:-}" ]]; then
            _globs="$(zbuild_layout_state_file_globs "$state_dir")"
        else
            _globs="$(zbuild_layout_state_file_globs)"
        fi
    else
        _globs="$state_dir/runs/*/pipeline-state*.json
$state_dir/pipeline-state*.json"
    fi
    while IFS= read -r _glob; do
        [[ -n "$_glob" ]] || continue
        for f in $_glob; do
        [[ -f "$f" ]] || continue
        case "$f" in *.bak|*.lock) continue ;; esac
        local file_rid status
        # Single jq call, tolerate parse errors.
        if ! file_rid="$(jq -r '.run_id // ""' "$f" 2>/dev/null)"; then
            # jq couldn't parse. If filename hints at rid, fail-CLOSED.
            case "$f" in *"$rid"*) return 0 ;; esac
            continue
        fi
        [[ "$file_rid" != "$rid" ]] && continue
        status="$(jq -r '.status // ""' "$f" 2>/dev/null || echo "")"
        [[ "$status" == "in_progress" ]] && return 0
        done
    done <<< "$_globs"
    return 1
}

# Stash-message prefix gate — single source of truth (#752 discipline).
# Scanner, applier, and restore all match against THIS prefix.
ZBUILD_APPLYCHECK_PREFIX="zb-applycheck-"

# ─── Stash scanner (#594) ───────────────────────────────────────────────────
# _cleanup_scan_stashes <force_bool> <age_hours>
# Emits: "stash@{N}\t<decision>\t<reason>"
# decision ∈ {prune, skip}; reason includes message + run_id + reason text.
# ONLY considers stashes whose message starts with $ZBUILD_APPLYCHECK_PREFIX.
_cleanup_scan_stashes() {
    local force="$1" age_hours="$2"
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_hours * 3600 ))
    local line
    # Use NUL-safe iteration; %gd=stash ref, %ct=committer ts, %s=subject.
    while IFS=$'\t' read -r ref ts subject; do
        [[ -z "$ref" ]] && continue
        # Strip "On <branch>: " prefix that git stash injects automatically when
        # the user did not pass -m. We seed with -m so subject == message.
        local msg="${subject#On *: }"
        msg="${msg#WIP on *: }"
        case "$msg" in
            "$ZBUILD_APPLYCHECK_PREFIX"*) ;;
            *) continue ;;  # never even mention non-prefix stashes
        esac
        # Extract run_id = trailing digits after final '-'.
        local rid="${msg##*-}"
        [[ "$rid" =~ ^[0-9]+$ ]] || rid=""
        # Active-run check (fail-CLOSED).
        if [[ -n "$rid" ]] && _cleanup_is_active_run "$rid"; then
            printf '%s\tskip\tactive run_id=%s msg=%s\n' "$ref" "$rid" "$msg"
            continue
        fi
        # Age check.
        if [[ "$ts" =~ ^[0-9]+$ && "$ts" -gt "$cutoff" ]]; then
            printf '%s\tskip\tnewer than %sh msg=%s\n' "$ref" "$age_hours" "$msg"
            continue
        fi
        # Note: --force is not required for stashes; the prefix + age + active
        # gates already encode safety. Force just suppresses age (caller can
        # pass age_hours=0). We still distinguish reasons for traceability.
        printf '%s\tprune\tzb-applycheck stash age_ok rid=%s msg=%s\n' "$ref" "${rid:-?}" "$msg"
    done < <(git stash list --format='%gd	%ct	%s' 2>/dev/null || true)
    _ZBUILD_UNUSED="$force"  # acknowledge param (reserved for future gating)
    unset _ZBUILD_UNUSED
}
