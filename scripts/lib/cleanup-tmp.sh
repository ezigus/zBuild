# cleanup-tmp.sh — temp dirs, ephemeral events, stashes and the plan render. Moved from cleanup.sh (move only); sourced by it.

# ─── Tmpdir patterns — single source of truth (#752) ────────────────────────
# Both the scanner and the applier read THIS array; never inline the globs
# anywhere else. The list drifted twice when it lived in two places (#628
# added zb-loop-iters.* scanner-only; #749 added zb-test-auto.*/zb-test.*
# scanner-only), each time making `--apply` a silent no-op for the new
# patterns while dry-run looked correct.
# Pattern provenance: zb-applycheck-* (apply-check stashes/dirs),
# zbuild-test-stage.* (plugins/tool/test), zb-loop-iters.* (Pattern-2 loop
# per-iter dirs, reaped here if something bypasses the RETURN trap),
# zb-test-auto.* (test-helpers.sh auto-init), zb-test.* (setup_test_env
# default name), zbuild-test-results* (the runner's results store, one per
# tree it ran in, ADR-078 §3), zbuild-ephemeral-events.* (event-bus per-process default for
# UNPINNED ad-hoc invocations — #run-hygiene). #628 dropped pipeline-runner.*
# — nothing ever creates it.
# (#898: orch pool dirs now live under ${TMPDIR}/zbuild-runs/<run_id>/ and are
# reaped by orch_shutdown — same as the pre-#898 flat zbuild-pool-* dirs, they
# are intentionally NOT in this single-level scanner's pattern list.)
# #2017: entries are deleted as their producers move in-tree. `zb-applycheck-*`
# and `zbuild-ephemeral-events.*` both have zero producers now (#2004, #2010),
# so sweeping for them is sweeping for nothing. An empty list is the evidence
# that engine writes are reclaimable by path; a growing one is evidence they
# are not.
ZBUILD_TMPDIR_PATTERNS=(
    "zbuild-test-stage.*"
    "zb-loop-iters.*"
    "zb-test-auto.*"
    "zb-test.*"
    "zbuild-test-results*"
)

# ─── Tmpdir scanner (#594) ──────────────────────────────────────────────────
# _cleanup_scan_zbuild_tmpdirs <age_hours>
# Globs ${TMPDIR:-/tmp} for ZBUILD_TMPDIR_PATTERNS entries older than cutoff.
# Emits: "<path>\tprune\t<reason>".
_cleanup_scan_zbuild_tmpdirs() {
    local age_hours="$1"
    local now; now="$(date +%s)"
    local cutoff=$(( now - age_hours * 3600 ))
    local tmpd="${TMPDIR:-/tmp}"
    tmpd="${tmpd%/}"
    [[ -d "$tmpd" ]] || return 0
    local pattern path mtime age_h
    for pattern in "${ZBUILD_TMPDIR_PATTERNS[@]}"; do
        for path in "$tmpd"/$pattern; do
            [[ -e "$path" ]] || continue
            mtime="$(stat -c %Y "$path" 2>/dev/null || stat -f %m "$path" 2>/dev/null || echo "0")"
            [[ "$mtime" =~ ^[0-9]+$ ]] || continue
            [[ "$mtime" -gt "$cutoff" ]] && continue
            age_h=$(( (now - mtime) / 3600 ))
            printf '%s\tprune\tpattern=%s age=%sh\n' "$path" "$pattern" "$age_h"
        done
    done
}

# ─── Tmpdir applier (#752) ──────────────────────────────────────────────────
# _cleanup_apply_tmpdir_plan <plan_TSV> <dry_run_bool>
# Re-validates each target's basename against ZBUILD_TMPDIR_PATTERNS at
# delete-time (defence in depth, same discipline as the stash applier) —
# but against the SAME array the scanner used, so the validation can never
# drift out of sync with the scan.
_cleanup_apply_tmpdir_plan() {
    local data="$1" dry_run="$2"
    [[ "$dry_run" == "true" ]] && return 0
    [[ -z "$data" ]] && return 0
    local line target base pattern matched
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        target="${line%%$'\t'*}"
        [[ -d "$target" ]] || continue
        base="${target##*/}"
        matched="false"
        for pattern in "${ZBUILD_TMPDIR_PATTERNS[@]}"; do
            # shellcheck disable=SC2254  # unquoted expansion IS the glob match
            case "$base" in
                $pattern) matched="true"; break ;;
            esac
        done
        [[ "$matched" == "true" ]] || continue
        rm -rf -- "$target" 2>/dev/null || true
    done <<<"$data"
}

# ─── Event-bus per-process folders (#2541, ADR-059) ─────────────────────────
# With no events path pinned, the event bus records into
# <data root>/ephemeral-events/<pid> — process-scoped by design (ADR-059), and
# nothing else removes it. A folder older than the age limit is stale: the
# processes that make it live seconds. One find, not a stat per folder.
_cleanup_ephemeral_events_root() {
    printf '%s/ephemeral-events' "${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}"
}

# _cleanup_scan_ephemeral_events <age_hours> — "<path>\tprune\t<reason>" lines.
_cleanup_scan_ephemeral_events() {
    local age_hours="$1" root path
    root="$(_cleanup_ephemeral_events_root)"
    [[ -d "$root" ]] || return 0
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        printf '%s\tprune\tevent-bus folder of process %s, older than %sh\n' "$path" "${path##*/}" "$age_hours"
    done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' ! -name '*[!0-9]*' \
                 -mmin "+$(( age_hours * 60 ))" 2>/dev/null)
}

# _cleanup_apply_ephemeral_events_plan <plan_TSV> <dry_run_bool> — removes each
# planned folder that is still a process-id folder directly under the root.
_cleanup_apply_ephemeral_events_plan() {
    local data="$1" dry_run="$2" root line target
    [[ "$dry_run" == "true" || -z "$data" ]] && return 0
    root="$(_cleanup_ephemeral_events_root)"
    while IFS= read -r line; do
        target="${line%%$'\t'*}"
        [[ "${target%/*}" == "$root" && "${target##*/}" =~ ^[0-9]+$ && -d "$target" ]] || continue
        rm -rf -- "$target" 2>/dev/null || true
    done <<< "$data"
}

# ─── Stash applier (#594) ───────────────────────────────────────────────────
# _cleanup_apply_stash_plan <plan_TSV> <dry_run_bool>
# Drops in reverse stash-index order so dropping doesn't shift remaining refs.
# Re-verifies the prefix at drop-time (defence in depth).
_cleanup_apply_stash_plan() {
    local data="$1" dry_run="$2"
    [[ -z "$data" ]] && return 0
    # Collect prune indices.
    local lines=() line ref decision rest
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        ref="${line%%$'\t'*}"
        rest="${line#*$'\t'}"
        decision="${rest%%$'\t'*}"
        [[ "$decision" != "prune" ]] && continue
        lines+=("$ref")
    done <<<"$data"
    [[ "$dry_run" == "true" ]] && return 0
    # Sort descending by index N inside stash@{N}.
    local sorted
    sorted="$(printf '%s\n' "${lines[@]}" | awk -F'[{}]' '{print $2"\t"$0}' | sort -rn | cut -f2)"
    while IFS= read -r ref; do
        [[ -z "$ref" ]] && continue
        # Re-verify the prefix immediately before drop.
        local subject
        subject="$(git stash list --format='%gd	%s' 2>/dev/null | awk -F'\t' -v r="$ref" '$1==r{print $2}')"
        local msg="${subject#On *: }"; msg="${msg#WIP on *: }"
        case "$msg" in "$ZBUILD_APPLYCHECK_PREFIX"*) ;; *) continue ;; esac
        git stash drop -q "$ref" >/dev/null 2>&1 || true
    done <<<"$sorted"
}

# ─── Stash restore (#594) ───────────────────────────────────────────────────
# _cleanup_restore_stash <index>
# Validates that stash@{N} exists AND its message has zb-applycheck-* prefix,
# then `git stash pop stash@{N}`. Returns nonzero on validation failure or pop
# failure (and in pop-failure case, leaves the stash in place per safety).
_cleanup_restore_stash() {
    local idx="$1"
    [[ "$idx" =~ ^[0-9]+$ ]] || { error "restore-stash: index must be a non-negative integer (got: $idx)"; return 2; }
    local ref="stash@{$idx}"
    local subject
    subject="$(git stash list --format='%gd	%s' 2>/dev/null | awk -F'\t' -v r="$ref" '$1==r{print $2}')"
    if [[ -z "$subject" ]]; then
        error "restore-stash: no such stash $ref"
        return 2
    fi
    local msg="${subject#On *: }"; msg="${msg#WIP on *: }"
    case "$msg" in
        "$ZBUILD_APPLYCHECK_PREFIX"*) ;;
        *)
            error "restore-stash: $ref is not a ${ZBUILD_APPLYCHECK_PREFIX}* stash (msg: $msg)"
            return 2
            ;;
    esac
    if ! git stash pop "$ref" >/dev/null 2>&1; then
        error "restore-stash: git stash pop $ref failed; stash left in place"
        return 1
    fi
    return 0
}

# ─── Renderer ───────────────────────────────────────────────────────────────
# _cleanup_render_plan <kind> <data> <dry_run> <quiet>
_cleanup_render_plan() {
    local kind="$1" data="$2" dry_run="$3" quiet="$4"
    [[ "$quiet" == "true" ]] && return 0
    local header_action="WOULD"
    [[ "$dry_run" != "true" ]] && header_action="WILL"
    if [[ -z "$data" ]]; then
        info "$kind: nothing to clean"
        return 0
    fi
    info "$kind ($header_action):"
    local line
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        local target rest decision reason
        target="${line%%$'\t'*}"
        rest="${line#*$'\t'}"
        # INVERTED: the 3-field `<target>\t<decision>\t<reason>` shape is the
        # contract, and `state files` is the lone 2-field holdout. This used to
        # be an allowlist of kinds, which meant every scanner added after it
        # rendered its decision column as part of the reason string until someone
        # noticed and extended the list. Naming the exception instead makes a new
        # scanner correct by default.
        if [[ "$kind" != "state files" ]]; then
            decision="${rest%%$'\t'*}"
            reason="${rest#*$'\t'}"
            # Path-shaped targets routinely exceed 40 chars, which would push the
            # decision column out of alignment on every real invocation. Keep the
            # 60-wide column worktrees rendered with before they joined this
            # shared decision/reason format (#1634).
            local _w=40
            case "$kind" in
                worktrees|scratch|"orch pools"|cache|tmpdirs|"state dirs") _w=60 ;;
            esac
            printf '  %-*s  %-6s  %s\n' "$_w" "$target" "$decision" "$reason"
        else
            reason="$rest"
            printf '  %-60s  %s\n' "$target" "$reason"
        fi
    done <<<"$data"
}

# _cleanup_tree_held_v <var> <worktree> — why an ISSUE- or GOAL-keyed tree must be
# kept because a run may hold it, or empty when no run does. An issue tree is
# shared by every run of that issue, so ZBUILD_RUN_ID cannot identify it: the
# per-issue lock (ADR-059 §4, #1940) is what knows whether a run currently owns
# this issue. Fail CLOSED — if the lock cannot be consulted, keep the tree.
_cleanup_tree_held_v() {
    local -n _cth="$1"; local wt="$2" _wt_ident _wt_key="" _lk
    _cth=""
    declare -F _zbuild_worktree_identity >/dev/null 2>&1 || return 0
    if _wt_ident="$(_zbuild_worktree_identity "$wt" 2>/dev/null)"; then
        case "${_wt_ident%% *}" in
            issues) _wt_key="issue-${_wt_ident#* }" ;;
            goals)  _wt_key="${_wt_ident#* }" ;;
        esac
    fi
    [[ -n "$_wt_key" ]] || return 0
    # FAIL CLOSED, and it has to be spelled out rather than left to `&&`: the
    # first draft short-circuited here, so "the lock cannot be consulted" fell
    # through to the age check and read as "no run is live" — deleting a RUNNING
    # job's working tree, under a comment that claimed the opposite.
    if ! declare -F zbuild_issue_lock_path >/dev/null 2>&1 \
       || ! declare -F _zbuild_issue_lock_holder_is_live >/dev/null 2>&1; then
        _cth="cannot consult the issue lock for $_wt_key (keeping)"; return 0
    fi
    _lk="$(zbuild_issue_lock_path "$_wt_key" 2>/dev/null || true)"
    if [[ -z "$_lk" ]]; then _cth="no lock path for $_wt_key (keeping)"; return 0; fi
    if [[ -f "$_lk" ]] && _zbuild_issue_lock_holder_is_live "$_lk" 2>/dev/null; then
        _cth="active run holds $_wt_key"
    fi
    return 0
}
