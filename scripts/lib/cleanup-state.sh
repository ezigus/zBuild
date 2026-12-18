# cleanup-state.sh — state dirs, state branches, remote branches and orchestrator pools. Moved from cleanup.sh (move only); sourced by it.

# ─── _cleanup_scan_state_dirs <state_dir> <age_days> <force_bool> ───────────
# The job folder itself — <state_dir>/runs/<run_id>/ (ADR-058 §1).
#
# `--state-dirs` deleted three JSON files per run and left the directory holding
# them standing, so artifacts/, events.jsonl, stage-io/, orch/, runtime/ and
# (since #1918) scratch/ accumulated forever. #1927 reclaimed the scratch INSIDE
# a job folder; this reclaims the folder. Applied with _cleanup_apply_dir_plan
# rooted at <state_dir>/runs, which refuses any target not strictly inside it.
#
# LAST-TOUCH CLOCK, deliberately, not the issue clock. The issue clock (#1632,
# generalised by #1927) is for targets the NEXT run of an issue reads back: a
# work branch's unmerged code, ADR-021's state branch.
# A terminal job folder is read by a human diagnosing one failure, and by
# `zbuild resume` for a run that stopped mid-flight — the first is what retention
# serves, the second is what the `interrupted` guard below preserves. Nothing
# reads a terminal run's folder to start the next one, so keying it to the issue
# would buy no safety and cost one `gh` call per run dir.
#
# DIRECTORY-DRIVEN, not glob-driven. Iterating runs/* rather than
# runs/*/pipeline-state*.json is what lets a run dir with no state file be
# REPORTED instead of being invisible to the scan (#1634).
_cleanup_scan_state_dirs() {
    local state_dir="$1" age_days="${2:-7}" force="${3:-false}"
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_days * 86400 ))
    local d rid f c status mtime age_d clock _dirs
    # #141: enumerate through the resolver. Runs live under their ISSUE now, so
    # a scanner walking only "$state_dir/runs" reports "nothing to clean" for a
    # store full of them — indistinguishable from a clean machine, and the
    # FAIL-OPEN direction for anything downstream that trusts the answer.
    # An operator-pinned state dir keeps its own root; otherwise the resolver
    # enumerates both the new and the pre-#141 shapes so old runs still drain.
    if [[ -n "${ZBUILD_STATE_DIR:-}" ]] || ! declare -F zbuild_layout_run_dirs >/dev/null 2>&1; then
        [[ -d "$state_dir/runs" ]] || return 0
        _dirs="$(for d in "$state_dir"/runs/*/; do [[ -d "$d" ]] && printf '%s\n' "${d%/}"; done)"
    else
        _dirs="$(zbuild_layout_run_dirs)"
    fi
    while IFS= read -r d; do
        [[ -n "$d" && -d "$d" ]] || continue
        rid="$(basename "$d")"
        # Live run — never pruned, not even with --force.
        if _cleanup_is_active_run "$rid"; then
            printf '%s\tskip\tactive run\n' "$d"
            continue
        fi
        if [[ -n "${ZBUILD_RUN_ID:-}" && "$rid" == "${ZBUILD_RUN_ID}" ]]; then
            printf '%s\tskip\tcurrent run (ZBUILD_RUN_ID)\n' "$d"
            continue
        fi
        # No .bak/.lock filter: the glob ends in .json, so neither suffix can
        # reach this loop. The older scanners in this file carry that guard and
        # say so themselves ("we never glob them anyway"); copying it forward
        # would only tell a future reader those files might turn up here.
        f=""
        for c in "$d"/pipeline-state*.json; do
            [[ -f "$c" ]] || continue
            f="$c"; break
        done
        status=""
        [[ -n "$f" ]] && status="$(jq -r '.status // ""' "$f" 2>/dev/null || echo "")"
        # _cleanup_is_active_run reads $ZBUILD_STATE_DIR, which need not be the
        # <state_dir> argument. Re-check in_progress against the file actually
        # found here so a mismatched pair cannot let a live run through.
        if [[ "$status" == "in_progress" ]]; then
            printf '%s\tskip\tstatus=in_progress (live)\n' "$d"
            continue
        fi
        if [[ "$status" == "interrupted" && "$force" != "true" ]]; then
            printf '%s\tskip\tinterrupted — resume preserved (ADR-027); --force to prune\n' "$d"
            continue
        fi
        # An ABSENT state file is not an unknown state — on a real store it is
        # the residue of this very bug. The old --state-dirs deleted
        # pipeline-state.json{,.bak,.lock} out of a job folder it had already
        # judged prunable and left the folder standing; 112 of the 189 dirs
        # measured for #1920 look exactly like that, holding artifacts/,
        # events.db and intake.md with no state file above them. Requiring
        # --force for those would ship a reclaimer that reclaims nothing on the
        # machine the issue was filed about. A run that died BEFORE writing its
        # first state file lands here too and is equally finished. What protects
        # a run still starting up is the retention window below: its clock reads
        # seconds old, so the age gate holds it long before this decision counts.
        #
        # An UNRECOGNISED status is different and stays --force-only: the file is
        # there and says something this code does not understand, which is a
        # reason to stop rather than a reason to sweep.
        case "$status" in
            complete|failed|aborted|interrupted|"") ;;
            *)
                if [[ "$force" != "true" ]]; then
                    printf '%s\tskip\tstatus=%s unrecognised (fail-closed); --force to prune\n' "$d" "$status"
                    continue
                fi
                ;;
        esac
        # THE CLOCK: state file, then events.jsonl, then the directory.
        #
        # The directory's own mtime is the WRONG answer whenever anything was
        # removed from the folder, because removing an entry restamps it. That is
        # not hypothetical: the bug being fixed here deleted pipeline-state.json
        # out of these very folders, so on the store measured for #1920 a
        # dir-mtime clock reported 92 job folders whose contents are six weeks
        # old as newer than the retention window. events.jsonl is the run's own
        # log — written while the run is alive, never touched afterwards — so it
        # dates the RUN rather than the last thing to touch the folder.
        #
        # GNU stat first (Linux CI), then BSD (macOS dev): BSD stat -f does not
        # clean-fail on Linux, it returns garbage with rc=0, so trying it first
        # leaves non-numeric text in $mtime.
        clock=""
        [[ -n "$f" ]] && clock="$f"
        [[ -z "$clock" && -f "$d/events.jsonl" ]] && clock="$d/events.jsonl"
        [[ -z "$clock" ]] && clock="$d"
        mtime="$(stat -c %Y "$clock" 2>/dev/null || stat -f %m "$clock" 2>/dev/null || echo 0)"
        # FAIL-CLOSED on an unreadable mtime, unlike the #1927 scanners that
        # default it to 0. Those reclaim throwaway or regenerable trees; this one
        # rm -rf's a run's whole evidence record, and an epoch fallback reads as
        # "infinitely old" — turning a degraded stat into an unconditional prune.
        if ! [[ "$mtime" =~ ^[1-9][0-9]*$ ]]; then
            printf '%s\tskip\tmtime unreadable (fail-closed)\n' "$d"
            continue
        fi
        age_d=$(( (now - mtime) / 86400 ))
        if [[ "$mtime" -gt "$cutoff" ]]; then
            printf '%s\tskip\tnewer than %sd (age %sd by %s)\n' "$d" "$age_days" "$age_d" "$(basename "$clock")"
            continue
        fi
        printf '%s\tprune\trun=%s status=%s age=%sd by %s\n' "$d" "$rid" "${status:-no-state-file}" "$age_d" "$(basename "$clock")"
    done <<< "$_dirs"
}

# ─── _cleanup_scan_state_branches <age_days> [scope] ────────────────────────
# scope: `local` (default) scans refs/heads; `remote` scans
# refs/remotes/origin. ONE scanner and ONE decision helper for both — #1632's
# "reuse, do not reimplement" instruction, and the same anti-pattern #888 calls
# out for worktree parsing.
#
# The remote scope is the one that matters in CI: every runner is fresh, so
# there are no local state branches to find. It was also latent until now —
# #1921 measured ZERO state branches on origin, because nothing has ever pushed
# one (core/state/artifact-persist.sh writes a LOCAL ref; the only push lives in
# a workflow `run:` block). The always-run persist stage (#1071) changes that on
# the day it lands, which is why this must be in place before or with it.
# zbuild/state/issue-* — ADR-021 prior-work snapshots. Nothing has ever pruned
# these: _cleanup_scan_branches filters strictly on `zbuild/issue-*`, so the
# state namespace was never even considered (#1632).
#
# Issue-close clock: a state branch for an OPEN issue is the prior work the next
# run of that issue reuses. Deleting it mid-issue is the one outcome this branch
# exists to prevent.
_cleanup_scan_state_branches() {
    local age_days="${1:-7}" scope="${2:-local}"
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
    local now; now="$(date +%s)"
    local b ref mtime age_d dec
    while IFS= read -r b; do
        [[ -n "$b" ]] || continue
        if [[ "$scope" == "remote" ]]; then
            # ls-remote yields the branch name directly. Dating it needs the
            # COMMIT, which a shallow clone will not have — so prefer the
            # remote-tracking ref when it happens to be present and accept "no
            # date" otherwise. That degrades to fail-closed: an undateable branch
            # gets an empty fallback age, and the only decision that consults the
            # fallback (issue no longer exists) then SKIPS rather than prunes.
            if git rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null 2>&1; then
                ref="refs/remotes/origin/$b"
            else
                ref=""
            fi
        else
            ref="$b"
            if _cleanup_is_current_branch "$b"; then
                printf '%s\tskip\tcurrent branch / active worktree\n' "$b"
                continue
            fi
        fi
        if [[ -n "$ref" ]]; then
            mtime="$(git log -1 --format='%ct' "$ref" 2>/dev/null || echo 0)"
            [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
            age_d=$(( (now - mtime) / 86400 ))
        else
            age_d=""
        fi
        dec="$(_cleanup_issue_ref_decision "$b" "$age_days" "$age_d")"
        printf '%s\t%s\n' "$b" "$dec"
    done < <(
        if [[ "$scope" == "remote" ]]; then
            # ls-remote, NOT `git branch -r`. Remote-tracking refs only show what
            # this clone has FETCHED, and actions/checkout defaults to a shallow
            # single-branch fetch — so `git branch -r` would report nothing on a
            # CI runner while the branches exist, which reads as "nothing to
            # reclaim" rather than "wrong question". ls-remote asks the remote.
            git ls-remote --heads origin 'refs/heads/zbuild/state/issue-*' 2>/dev/null \
                | sed 's#^[0-9a-f]*\trefs/heads/##' || true
        else
            git branch --list 'zbuild/state/issue-*' --format '%(refname:short)' 2>/dev/null || true
        fi
    )
}

# ─── _cleanup_apply_remote_branch_plan <plan> <dry_run> ─────────────────────
# Delete pruned branches from ORIGIN. Deliberately NOT folded into
# _cleanup_apply_branch_plan: that one re-verifies `_cleanup_has_unpushed_commits`
# and `_cleanup_is_current_branch`, neither of which means anything for a branch
# that exists only on the remote — reusing it would run guards that always pass
# and read as safety that is not there.
#
# The real guard for a remote delete is the decision itself (issue open /
# unprovable / inside the window are all `skip`, fail-closed), plus the refusal
# below to touch anything outside the `zbuild/state/issue-*` namespace. A plan
# line is data; the namespace check makes a malformed one inert rather than
# destructive.
_cleanup_apply_remote_branch_plan() {
    local data="$1" dry_run="$2"
    [[ -z "$data" ]] && return 0
    local line b rest decision _failed=0
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        b="${line%%$'\t'*}"
        rest="${line#*$'\t'}"
        decision="${rest%%$'\t'*}"
        [[ "$decision" != "prune" ]] && continue
        # Namespace fence: never delete outside the state namespace, whatever a
        # plan line claims.
        case "$b" in
            zbuild/state/issue-*) : ;;
            *) continue ;;
        esac
        if [[ "$dry_run" == "true" ]]; then
            continue
        fi
        # NOT `|| true`. In --apply mode the workflow's exit status is the ONLY
        # signal reaching the human who dispatched it: a swallowed failure means
        # the job summary says success, the branch is still on origin, and the
        # next cron silently re-lists it. The situation that makes apply mode
        # risky is exactly the one where a silent failure is least acceptable.
        #
        # Keep going through the rest of the plan rather than returning early —
        # one unreachable branch should not strand the others — and report at
        # the end.
        if ! git push origin --delete "$b" 2>&1; then
            printf 'cleanup: failed to delete %s from origin\n' "$b" >&2
            _failed=1
        fi
    done <<<"$data"
    return "$_failed"
}

# ─── _cleanup_scan_orch_pools <age_hours> ───────────────────────────────────
# ${TMPDIR}/zbuild-runs/<run_id>/ — orchestrator slot pools (#898).
#
# ADR-059:44-45 deliberately EXCLUDED these from ZBUILD_TMPDIR_PATTERNS, on the
# reasoning that orch_shutdown reaps them. That holds for a run that exits
# normally and fails for every run that does not — a killed run leaves its pool
# behind and nothing has ever collected it. ADR-059 is amended alongside this.
#
# Nested one level deeper than the flat patterns, which is why the single-level
# glob could never have reached them even if they were listed.
_cleanup_scan_orch_pools() {
    local age_hours="${1:-1}"
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_hours * 3600 ))
    local root="${TMPDIR:-/tmp}"; root="${root%/}/zbuild-runs"
    [[ -d "$root" ]] || return 0
    local d rid mtime age_h
    for d in "$root"/*; do
        [[ -d "$d" ]] || continue
        rid="$(basename "$d")"
        if _cleanup_is_active_run "$rid"; then
            printf '%s\tskip\tactive run\n' "$d"
            continue
        fi
        mtime="$(stat -c %Y "$d" 2>/dev/null || stat -f %m "$d" 2>/dev/null || echo 0)"
        [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
        age_h=$(( (now - mtime) / 3600 ))
        if [[ "$mtime" -gt "$cutoff" ]]; then
            printf '%s\tskip\tnewer than %sh (age %sh)\n' "$d" "$age_hours" "$age_h"
            continue
        fi
        printf '%s\tprune\trun=%s age=%sh\n' "$d" "$rid" "$age_h"
    done
}
