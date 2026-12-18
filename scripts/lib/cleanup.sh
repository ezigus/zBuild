#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  zBuild cleanup library — safety predicates + scanners (#570)             ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
# Public mini-library: four reusable safety predicates plus scanners/applier
# used by `zbuild cleanup` and any future caller (e.g. `zbuild worktree
# remove`, daemon idle-detection). Predicates are fail-CLOSED: when uncertain,
# they return "unsafe" so the caller skips deletion. See ADR pinning the
# contract.

[[ -n "${_ZBUILD_CLEANUP_LOADED:-}" ]] && return 0
_ZBUILD_CLEANUP_LOADED=1

# #141: the scanners here must resolve paths through the SAME definitions the
# writer uses, and identify a live issue through the SAME lock the runner takes.
# Two comments below already claimed layout.sh was "sourced defensively above" —
# it was not sourced anywhere, so `declare -F` guarded against functions that
# were never going to exist: the worktree scanner silently matched nothing under
# the #141 layout, and the live-issue guard was dead code. A guard whose
# dependency is never loaded is not defensive, it is off.
#
# Sourced with `|| true`: a caller that has already loaded them wins via each
# file's own load-once sentinel, and a stripped install must not break the
# predicates that need none of this.
_ZBUILD_CLEANUP_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
for _cl_dep in "$_ZBUILD_CLEANUP_LIB_DIR/../../core/state/layout.sh" \
               "$_ZBUILD_CLEANUP_LIB_DIR/../../core/state/issue-lock.sh" \
               "$_ZBUILD_CLEANUP_LIB_DIR/worktree.sh"; do
    # shellcheck source=/dev/null
    [[ -f "$_cl_dep" ]] && source "$_cl_dep" 2>/dev/null || true
done
unset _cl_dep

# ─── Safety predicates ──────────────────────────────────────────────────────
# Contract: exit code only (0 = condition true, 1 = condition false).
# Predicates print nothing on stdout. Missing tools / errors => fail-closed
# (return 0 from is_current / dirty / unpushed; return 1 from has_merged_pr).

# shellcheck source=cleanup-git.sh
source "$_ZBUILD_CLEANUP_LIB_DIR/cleanup-git.sh"

# shellcheck source=cleanup-tmp.sh
source "$_ZBUILD_CLEANUP_LIB_DIR/cleanup-tmp.sh"

# shellcheck source=cleanup-worktrees.sh
source "$_ZBUILD_CLEANUP_LIB_DIR/cleanup-worktrees.sh"

# shellcheck source=cleanup-issues.sh
source "$_ZBUILD_CLEANUP_LIB_DIR/cleanup-issues.sh"

# shellcheck source=cleanup-state.sh
source "$_ZBUILD_CLEANUP_LIB_DIR/cleanup-state.sh"

# ─── _cleanup_scan_cache <age_days> ─────────────────────────────────────────
# ~/.zbuild/cache/<key> — the ADR-011 cache backend. Content-addressed and
# regenerable by construction: cache_pull prints CACHE_MISS and returns 0, so a
# miss is a normal outcome and deleting an entry costs a recomputation, nothing
# more. ADR-011 defines no retention at all today.
#
# The MEMORY store is deliberately absent from this file and must stay absent —
# it is agnostic to the issues it supports and is never reclaimed.
_cleanup_scan_cache() {
    local age_days="${1:-7}"
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_days * 86400 ))
    local root="${ZBUILD_CACHE_DIR:-${HOME}/.zbuild/cache}"
    root="${root%/}"
    [[ -d "$root" ]] || return 0
    local d mtime age_d
    for d in "$root"/*; do
        [[ -e "$d" ]] || continue
        case "$(basename "$d")" in *.tmp) continue ;; esac
        mtime="$(stat -c %Y "$d" 2>/dev/null || stat -f %m "$d" 2>/dev/null || echo 0)"
        [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
        age_d=$(( (now - mtime) / 86400 ))
        if [[ "$mtime" -gt "$cutoff" ]]; then
            printf '%s\tskip\tnewer than %sd (age %sd)\n' "$d" "$age_days" "$age_d"
            continue
        fi
        printf '%s\tprune\tage=%sd\n' "$d" "$age_d"
    done
}

# proc-group.sh supplies zbuild_pg_kill for the sweep below. Sourced here, not
# left to the caller: an absent zbuild_pg_kill would make _cleanup_apply_pgid_plan
# reap every record while killing nothing, which reports the leak as fixed and
# destroys the only evidence it existed — the fail-open direction, on the one
# section of this file whose whole job is to act.
if ! declare -F zbuild_pg_kill >/dev/null 2>&1; then
    # shellcheck source=proc-group.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/proc-group.sh"
fi

# ─── _cleanup_scan_pgids <data_root> ────────────────────────────────────────
# ADR-054 §7 records, at dispatch, the process group the engine just spawned:
# `runs/<run_id>/runtime/stages/<stage>.pgid`. Teardown reads those on a normal
# exit. Nothing read them on a LATER invocation, so `kill -9` on zbuild itself —
# a closed lid, a reclaimed CI runner — left the groups running and the records
# on disk. That is #1748 reached by a different route (#2018).
#
# The whole difficulty is PID RECYCLING. A pgid is just a number, and once the
# group leader is reaped the kernel is free to hand that number to anything.
# Signalling it then kills a stranger — a far worse outcome than the leak this
# exists to fix. So the sweep must PROVE the number still names what recorded
# it, and where it cannot prove that it skips and says why.
#
# The proof is the group leader's start time, captured beside the pgid at
# dispatch. A recycled pid cannot have the recorded start time, because it is a
# different process that began at a different moment.
#
# Five outcomes, and only ONE of them signals anything:
#   group has no members                     -> stale   (reap the record)
#   record has no start time (pre-#2018)     -> skip    (unprovable)
#   group alive, leader gone                 -> skip    (unprovable)
#   leader's start time differs from record  -> skip    (RECYCLED)
#   leader's start time matches the record   -> kill    (proven ours)
#
# Four of the five refuse to act. That asymmetry is deliberate: a missed leak
# costs an idle process, and the operator sees it named in the report. A wrong
# kill costs someone else's work with no warning at all.
_cleanup_scan_pgids() {
    local data_root="${1:-${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}}"
    data_root="${data_root%/}"
    [[ -d "$data_root" ]] || return 0
    local self_pgid; self_pgid="$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ' || true)"
    local rec pgid rec_start now_start rid
    while IFS= read -r rec; do
        [[ -n "$rec" && -f "$rec" ]] || continue
        # The record is `<pgid>` (pre-#2018) or `<pgid>\t<start time>`.
        IFS=$'\t' read -r pgid rec_start < "$rec" || true
        pgid="${pgid//[^0-9]/}"
        if [[ -z "$pgid" ]]; then
            printf '%s\tskip\tmalformed record — no pgid\n' "$rec"
            continue
        fi
        # `runs/<run_id>/runtime/stages/<stage>.pgid` — the run id is four
        # components up. ADR-059 §1: the path is the keying.
        rid="$(basename "$(dirname "$(dirname "$(dirname "$rec")")")")"
        if _cleanup_is_active_run "$rid"; then
            printf '%s\tskip\tactive run %s\n' "$rec" "$rid"
            continue
        fi
        if [[ -n "$self_pgid" && "$self_pgid" == "$pgid" ]]; then
            printf '%s\tskip\tour own process group\n' "$rec"
            continue
        fi
        # Group liveness, not leader liveness: `-PGID` asks whether ANY member
        # survives, which is the question — an orphaned child outliving its
        # leader is exactly the leak being hunted.
        if ! kill -0 -- "-$pgid" 2>/dev/null; then
            printf '%s\tstale\tpgid=%s no surviving members\n' "$rec" "$pgid"
            continue
        fi
        if [[ -z "${rec_start:-}" ]]; then
            printf '%s\tskip\tpgid=%s alive but record predates #2018 — identity unprovable\n' "$rec" "$pgid"
            continue
        fi
        now_start="$(ps -o lstart= -p "$pgid" 2>/dev/null | tr -s ' ' | sed 's/^ *//;s/ *$//' || true)"
        if [[ -z "$now_start" ]]; then
            printf '%s\tskip\tpgid=%s alive but leader gone — identity unprovable\n' "$rec" "$pgid"
            continue
        fi
        if [[ "$now_start" != "$rec_start" ]]; then
            printf '%s\tskip\tpgid=%s recycled — leader started %s, record says %s\n' \
                "$rec" "$pgid" "$now_start" "$rec_start"
            continue
        fi
        printf '%s\tkill\tpgid=%s proven ours (leader started %s)\n' "$rec" "$pgid" "$now_start"
    done < <(find "$data_root" -type f -name '*.pgid' -path '*/runtime/stages/*' 2>/dev/null)
}

# ─── _cleanup_apply_pgid_plan <plan_TSV> <dry_run_bool> <data_root> ─────────
# `kill` frees the group and reaps the record; `stale` reaps the record only.
# `skip` touches nothing — a record the sweep could not prove is a record it
# must leave for the operator to look at, not quietly delete.
#
# Every target is re-validated as a path under the data root at DELETE time,
# and the pgid is re-read from the file rather than trusted from the plan text,
# so a malformed plan line cannot become a signal to an arbitrary number. Same
# defence-in-depth as the other appliers in this file.
_cleanup_apply_pgid_plan() {
    local data="$1" dry_run="$2" root="${3:-}"
    [[ -z "$data" ]] && return 0
    root="${root%/}"
    [[ -n "$root" ]] || return 1
    local line rec verdict pgid _i
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        rec="${line%%$'\t'*}"
        verdict="${line#*$'\t'}"; verdict="${verdict%%$'\t'*}"
        case "$verdict" in kill|stale) ;; *) continue ;; esac
        [[ "$dry_run" == "true" ]] && continue
        [[ "$rec" == "$root"/?* ]] || continue
        [[ -f "$rec" ]] || continue
        if [[ "$verdict" == "kill" ]]; then
            IFS=$'\t' read -r pgid _ < "$rec" || true
            pgid="${pgid//[^0-9]/}"
            [[ -n "$pgid" ]] || continue
            zbuild_pg_kill "$pgid" 2>/dev/null || true
            # Only reap the record once the group is actually gone, so a group
            # that survived the kill stays visible to the next sweep instead of
            # losing the only evidence it existed.
            _i=0
            while kill -0 -- "-$pgid" 2>/dev/null && [[ $_i -lt 30 ]]; do
                sleep 0.1; _i=$(( _i + 1 ))
            done
            kill -0 -- "-$pgid" 2>/dev/null && continue
        fi
        rm -f -- "$rec" 2>/dev/null || true
    done <<<"$data"
    return 0
}

# ─── _cleanup_apply_dir_plan <plan_TSV> <dry_run_bool> <root_prefix> ────────
# Shared applier for the directory-shaped scanners above (scratch, orch pools,
# cache). Re-validates that every target still sits under the expected root at
# DELETE time — same defence-in-depth discipline as the tmpdir and stash
# appliers, and the reason a scanner bug cannot become an `rm -rf` outside the
# store. Refuses a bare root.
_cleanup_apply_dir_plan() {
    local data="$1" dry_run="$2" root="$3"
    [[ -z "$data" ]] && return 0
    [[ -n "$root" ]] || return 1
    root="${root%/}"
    local line target
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        [[ "$line" == *$'\t'prune$'\t'* ]] || continue
        target="${line%%$'\t'*}"
        [[ "$dry_run" == "true" ]] && continue
        # Strictly INSIDE the root, never equal to it.
        [[ "$target" == "$root"/?* ]] || continue
        [[ -d "$target" ]] || continue
        rm -rf -- "$target" 2>/dev/null || true
    done <<<"$data"
    return 0
}
