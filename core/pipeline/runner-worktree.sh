#!/usr/bin/env bash
# core/pipeline/runner-worktree.sh — the engine's version, event files, the worktree, resume and --from-stage
# Part of: core/pipeline/runner.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── Engine provenance (#1791) ───────────────────────────────────────────────
# Which engine graded this run? ADR-023 installs a FROZEN engine per run, so the
# answer is not "whatever main is now" — and without it recorded, every
# post-mortem starts by correlating wall-clock timestamps against `git log` by
# hand. A run can die on a defect that was fixed and merged while it was still
# running, and nothing in its artifacts says so.
#
# install.sh writes a lowercase `version` metadata file (sha=/branch=/...). On a
# case-INSENSITIVE filesystem that path also resolves to the repo's semver
# VERSION file, so this keys on the `sha=` line rather than on the filename —
# the same collision scripts/zbuild guards against when reading the semver.
# shellcheck disable=SC2120  # the root arg is optional by design: production
# always wants the running engine ($_ZBUILD_ROOT), tests pass a fixture root.
_runner_engine_sha() {
    local root="${1:-$_ZBUILD_ROOT}" sha=""
    if [[ -f "$root/version" ]]; then
        sha="$(grep -m1 '^sha=' "$root/version" 2>/dev/null | cut -d= -f2-)"
    fi
    # Source checkout or CI clone: no install metadata, ask git.
    if [[ -z "$sha" || "$sha" == "unknown" ]]; then
        sha="$(git -C "$root" rev-parse HEAD 2>/dev/null || true)"
    fi
    printf '%s' "${sha:-unknown}"
}

# shellcheck disable=SC2120  # optional root arg, as above.
_runner_engine_branch() {
    local root="${1:-$_ZBUILD_ROOT}" br=""
    if [[ -f "$root/version" ]]; then
        br="$(grep -m1 '^branch=' "$root/version" 2>/dev/null | cut -d= -f2-)"
    fi
    if [[ -z "$br" || "$br" == "unknown" ]]; then
        br="$(git -C "$root" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    fi
    printf '%s' "${br:-unknown}"
}

# _runner_report_engine_drift <reason>
# On a NON-TERMINAL failure, say whether the engine that graded this run has
# since been superseded — a run can spend its whole budget on a defect that was
# fixed and merged while it was still running.
#
# DELIBERATELY A DIAGNOSTIC, NOT A RETRY. Auto-requeuing a genuinely-broken issue
# is worse than leaving it stale, so this states the fact and stops. Best-effort
# throughout: it must never turn a failed run into a hung one, so every git call
# is bounded and non-fatal, and ZBUILD_ENGINE_DRIFT_CHECK=0 disables it outright.
_runner_report_engine_drift() {
    local reason="${1:-}"
    # Only the failures a newer engine could plausibly have changed. A terminal
    # abort (signal, llm_unavailable) is not one of them.
    case "$reason" in
        max_iterations|blocked_on_gate) ;;
        *) return 0 ;;
    esac
    [[ "${ZBUILD_ENGINE_DRIFT_CHECK:-1}" == "1" ]] || return 0

    local sha="${_RUNNER_ENGINE_SHA:-}"
    [[ -n "$sha" && "$sha" != "unknown" ]] || return 0
    local root="${_ZBUILD_ROOT:-}"
    [[ -n "$root" ]] || return 0

    # `git rev-parse --abbrev-ref HEAD` returns the literal "HEAD" on a detached
    # checkout — which the CI engine clone is. Left alone it would ask the remote
    # for its symbolic HEAD, which is usually right by accident and wrong the
    # moment the default branch is not main.
    local branch="${_RUNNER_ENGINE_BRANCH:-main}"
    [[ "$branch" == "unknown" || "$branch" == "HEAD" || -z "$branch" ]] && branch="main"

    # Remote tip, without mutating the frozen engine tree. Fully-qualified ref:
    # a bare name also matches refs/tags/<name>. A tag sharing a LIVE branch's
    # name is harmless (refs/heads sorts first), but a tag with NO matching
    # branch answers in its place — and then the drift check is comparing
    # against an object that is not a branch tip at all.
    local tip
    tip="$(git -C "$root" ls-remote origin "refs/heads/$branch" 2>/dev/null | awk 'NR==1{print $1}')"
    [[ -n "$tip" ]] || return 0
    [[ "$tip" == "$sha" ]] && return 0

    # The engine clone is --depth 1 (ADR-023), so the intervening commits are not
    # present locally. Fetch them shallowly so the report can NAME what landed —
    # "your engine is stale" is far less actionable than "the commit that fixes
    # your failure is called X". Bounded depth, quiet, non-fatal.
    #
    # This adds objects to the clone's store; it does not touch HEAD or the
    # working tree, so the engine's CODE is as frozen as it was — which is what
    # ADR-023 is about.
    git -C "$root" fetch --quiet --depth=25 origin "$branch" >/dev/null 2>&1 || true

    local n="" subjects=""
    n="$(git -C "$root" rev-list --count "$sha..$tip" 2>/dev/null || true)"
    if subjects="$(git -C "$root" log --oneline --no-decorate -n 10 "$sha..$tip" 2>/dev/null)"; then :; else
        subjects="<unreadable>"
    fi

    eb_emit_event "pipeline.engine_drift" \
        "run_id=${_runner_run_id:-}" "issue=${_runner_issue:-}" "reason=$reason" \
        "engine_sha=$sha" "origin_sha=$tip" "commits=${n:-unknown}" 2>/dev/null || true

    warn "This run was graded by engine ${sha:0:7}, but origin/$branch is now ${tip:0:7}${n:+ ($n commit(s) ahead)}."
    warn "The failure (${reason}) may already be fixed — re-run before investigating."
    if [[ -n "$subjects" ]]; then
        printf '%s\n' "$subjects" | while IFS= read -r _l; do
            [[ -n "$_l" ]] && warn "    $_l"
        done
    fi
    return 0
}

# Remove a run's own event log + lock siblings so --no-resume starts from a
# clean, un-interleaved log (run_id reuse can leave a stale events.jsonl here).
_runner_reset_event_artifacts() {
    local dir="$1"
    [[ -z "$dir" ]] && return 0
    rm -f "$dir/events.jsonl" "$dir/events.jsonl.lock" 2>/dev/null || true
}

# Clear the shared global-default event log + stale lock files. Only ad-hoc /
# killed invocations write here (isolated engine runs use runs/<run_id>/), so a
# leftover events.jsonl.lock is never held by a live engine run — but a deferred
# TERM-trap can leave one behind, and a stale lock would make a later run's
# `flock -w` block. --no-resume clears it proactively at startup rather than
# relying on any exit-time trap (#run-hygiene, #887).
_runner_clear_stale_global_event_artifacts() {
    # #1127: honor the ZBUILD_STATE_ROOT indirection so a fenced nested run
    # (test stage) clears ITS root, never the parent's shared global default.
    local g="${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}"
    rm -f "$g/events.jsonl" "$g/events.jsonl.lock" 2>/dev/null || true
}

# ─── _runner_worktree_record <state_dir> ─────────────────────────────────────
# Where a run records the tree it works in. ADR-059 renamed this from
# intake-worktree.txt — the engine writes it now, not intake — but a run started
# by an older engine may still be mid-flight, so the legacy name is read back.
_runner_worktree_record() {
    local state_dir="${1:-}"
    [[ -n "$state_dir" ]] || return 1
    if [[ -f "$state_dir/run-worktree.txt" ]]; then
        printf '%s\n' "$state_dir/run-worktree.txt"; return 0
    fi
    if [[ -f "$state_dir/intake-worktree.txt" ]]; then
        printf '%s\n' "$state_dir/intake-worktree.txt"; return 0
    fi
    return 1
}

# ─── _runner_enter_worktree <state_dir> <run_id> [wt_key] ────────────────────
# ADR-059 (#1640): put the runner in the run's own worktree BEFORE the first
# stage dispatches, so every stage inherits it and no stage has to know it exists.
#
# The predecessor design (#888) had intake create the worktree and cd into it.
# intake's cd and export die with its dispatch subshell, so every LATER stage fell
# back to `git rev-parse --show-toplevel` from the runner's untouched CWD — the
# main checkout, on whatever branch it held. build then committed there. Nothing
# refused, nothing warned; `pr_open` caught it at the very end of the run, or on a
# run that died earlier, nothing caught it at all (#1640: 3h49m of work lost in CI,
# and a stray commit on `main` locally).
#
# So the fix is not to notice intake's worktree after the fact — that keeps the
# engine coupled to one plugin's artifact and keeps a window where stages run in
# the wrong tree. The worktree is run infrastructure, acquired from run_id alone,
# exactly like state_dir. Being branch-free is what lets the engine own it: intake
# still decides the branch, and checks it out here.
#
# Ordering: called AFTER the engine's own bookkeeping (state, events, artifact
# restore, self-host snapshot — all of which belong in the main checkout) and
# BEFORE any stage dispatch.
#
# Fail-CLOSED throughout (ADR-054). A recorded worktree that has vanished, or an
# acquire that fails, both abort: continuing in the main checkout is precisely the
# damage this exists to prevent, and it is silent damage.
_runner_enter_worktree() {
    local state_dir="${1:-}" run_id="${2:-}" wt_key="${3:-}"
    # #141 (ADR-059 §2): the tree is keyed by the ISSUE, not the run, so every
    # run of an issue lands in the same tree and the #1658/#1869 branch
    # collision cannot arise. Falls back to run_id for a run with no identity,
    # which is the only case that still needs a per-run tree.
    [[ -n "$wt_key" ]] || wt_key="$run_id"

    # The main checkout stays addressable after the re-root. intake's dirty-tree
    # preflight targets it deliberately (a freshly-acquired worktree is always
    # clean, so preflighting THAT would be a vacuous check that silently made
    # worktree mode more permissive than the in-place path).
    #
    # An inherited ZBUILD_REPO_ROOT is honoured — callers legitimately use it to
    # target a repo other than $PWD (scripts/release.sh, most plugin tests). But a
    # value pointing at a LINKED worktree is a leak from an earlier run in the same
    # process tree, not a target: adopting it would make the preflight read a
    # pipeline-created tree (always clean) instead of the operator's (PR #1643
    # review). A linked worktree's git-dir sits under `.git/worktrees/<name>`,
    # which is portable to detect — unlike --path-format, which needs git >= 2.31.
    if [[ -z "${ZBUILD_MAIN_REPO_ROOT:-}" ]]; then
        local _mrr="${ZBUILD_REPO_ROOT:-}"
        if [[ -n "$_mrr" ]]; then
            local _gd; _gd="$(git -C "$_mrr" rev-parse --git-dir 2>/dev/null || true)"
            [[ "$_gd" == *"/.git/worktrees/"* ]] && _mrr=""
        fi
        [[ -n "$_mrr" ]] || _mrr="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
        export ZBUILD_MAIN_REPO_ROOT="$_mrr"
    fi

    # An already-recorded worktree wins over acquiring a new one, and wins even
    # when worktrees are now disabled: a resume of a worktree run must land in the
    # tree its earlier stages worked in, whatever the current env says.
    local rec wt=""
    if rec="$(_runner_worktree_record "$state_dir")"; then
        wt="$(<"$rec")"; wt="${wt%%$'\n'*}"
        if [[ -n "$wt" && ! -d "$wt" ]]; then
            error "the run's worktree is missing: $wt"
            error "  earlier stages worked there; continuing in the main checkout would use the wrong files."
            error "  recreate it, or start a fresh run with --no-resume."
            emit_event "pipeline.worktree.missing" "worktree=$wt" 2>/dev/null || true
            return 1
        fi
    fi

    if [[ -z "$wt" ]]; then
        declare -F zbuild_worktree_enabled >/dev/null 2>&1 || return 0
        zbuild_worktree_enabled || return 0
        # Needs a key to derive the path. The runner always supplies one; this
        # guards direct callers only.
        [[ -n "$wt_key" ]] || return 0
        if ! wt="$(zbuild_worktree_acquire "$wt_key" "$ZBUILD_MAIN_REPO_ROOT")"; then
            error "could not acquire the run's worktree (see above)"
            emit_event "pipeline.worktree.acquire_failed" "run_id=$run_id" "wt_key=$wt_key" 2>/dev/null || true
            return 1
        fi
        printf '%s\n' "$wt" > "$state_dir/run-worktree.txt"
    fi

    cd "$wt" || { error "cannot cd into the run's worktree: $wt"; return 1; }
    export ZBUILD_REPO_ROOT="$wt"
    info "Working in the run's worktree $wt"
    emit_event "pipeline.worktree.entered" "worktree=$wt" "run_id=$run_id" 2>/dev/null || true
    return 0
}

# Re-arm the runner's INT/TERM handlers after a nested orchestrator (cycle,
# parallel) calls `trap - INT TERM` to clear its own handler layer.
_runner_rearm_traps() {
    trap '_runner_signal_trap INT' INT
    trap '_runner_signal_trap TERM' TERM
}

# _runner_latest_run_dir_v <var> <state_root> [own_root] — the per-run folder
# that <state_root>/latest points to, when it holds a pipeline-state.json and
# lies in [own_root] (the run's own issue or goal folder, ADR-059 §1), or, with
# none named, in <state_root> or this repository's folder; else empty (#1805
# DSENTR-2). Issue numbers are per repository and every goal run's issue is 0,
# so only the folder says whose run it is: any other link is refused, as its
# state would run the work under another issue, goal or repository. Both sides
# are real paths (pwd -P): a root reached through a symlink is the same root.
_runner_latest_run_dir_v() {
    local -n _rlr="$1"; _rlr=""
    local _rlr_dir _rlr_r _rlr_ok="" _rlr_roots=()
    [[ -L "$2/latest" ]] || return 0
    _rlr_dir="$(cd "$2/latest" 2>/dev/null && pwd -P)" || return 0
    if [[ -n "${3:-}" ]]; then
        _rlr_roots=("$3")
    else
        _rlr_roots=("$2")
        declare -F zbuild_layout_repo_root >/dev/null 2>&1 && _rlr_roots+=("$(zbuild_layout_repo_root)")
    fi
    for _rlr_r in "${_rlr_roots[@]}"; do
        _rlr_r="$(cd "$_rlr_r" 2>/dev/null && pwd -P)" || continue
        [[ "$_rlr_dir" == "$_rlr_r"/* ]] && { _rlr_ok=1; break; }
    done
    if [[ -z "$_rlr_ok" ]]; then
        warn "auto-resume: latest points outside this run's own folder — ignored"
        return 0
    fi
    [[ -f "$_rlr_dir/pipeline-state.json" ]] && _rlr="$_rlr_dir"
    return 0
}

# ─── _runner_resume_rehydrate <issue> <state_dir> (#1805, ADR-021 §6.6) ─────
# Restore completed-stage artifacts from the git state branch into the
# artifact area before the dispatch loop runs. Non-fatal on restore failure;
# a still-absent artifact is caught by the dispatch loop's stale-artifact
# check which now exits 1 instead of warning-and-continuing (SPEC-2 / SPEC-9).
_runner_resume_rehydrate() {
    local _rr_issue="$1" _rr_state_dir="$2" _rr_run_id="${3:-}" _rr_saved_by=""
    local _rr_artifacts_dir="$_rr_state_dir/artifacts"
    local _rr_staging="$_rr_state_dir/resume-rehydrate.staging"
    rm -rf "$_rr_staging" 2>/dev/null || true
    _artifact_persist_restore "$_rr_issue" "$_rr_staging" || {
        warn "resume-rehydrate: git state restore failed for issue=$_rr_issue — artifacts not restored; dispatch loop will exit 1 for any missing primary artifact"
        rm -rf "${_rr_staging:?}" 2>/dev/null || true
        return 0
    }
    # A resume carries on only its own run's save: another run's (or one that
    # names no run) may hold work taken at other code (ADR-021 §6).
    # Read only from a plain file (a pushed branch can hold a link), and never shown.
    [[ -f "$_rr_staging/run-id" && ! -L "$_rr_staging/run-id" ]] && { IFS= read -r _rr_saved_by < "$_rr_staging/run-id" || true; }
    if [[ -d "$_rr_staging/artifacts" && ( -z "$_rr_run_id" || "$_rr_saved_by" != "$_rr_run_id" ) ]]; then
        warn "resume-rehydrate: the saved work is not this run's${_rr_run_id:+ ($_rr_run_id)} — not put back; start a fresh run with --no-resume if a finished stage now lacks its output"
        eb_emit_event "pipeline.resume.not_put_back" "run_id=$_rr_run_id" 2>/dev/null || true
    elif [[ -d "$_rr_staging/artifacts" ]]; then
        _artifact_persist_put_back "$_rr_staging/artifacts" "$_rr_artifacts_dir" \
            || warn "resume-rehydrate: put_back failed for $_rr_artifacts_dir — partial restoration; dispatch loop will exit 1 for any missing primary artifact"
    fi
    rm -rf "${_rr_staging:?}" 2>/dev/null || true
    return 0
}

# ─── _runner_from_stage_preflight <issue> <stages_arr> <from_stage> <state_dir> <plugins_root> ─
# For --from-stage <s>: verify every stage before <s> has its primary artifact
# in ZBUILD_ARTIFACT_DIR (already restored by _runner_resume_rehydrate before
# this call). Exits 1 naming the missing stage in stderr. (SPEC-3, SPEC-4, ADR-021 §6.6)
_runner_from_stage_preflight() {
    local _fsp_issue="$1"
    local -n _fsp_stages="$2"
    local _fsp_from_stage="$3" _fsp_state_dir="$4" _fsp_plugins_root="$5"
    local _fsp_artifacts_dir="$_fsp_state_dir/artifacts"
    # A cycle id is not in active_stages[] (its leaves are): the stop point is
    # the cycle's first leaf, at any depth.
    local _fsp_stop_stage; _cycle_first_leaf_v _fsp_stop_stage "$_fsp_from_stage"
    # Verify every stage before the target has its primary artifact
    local _fsp_s _fsp_plugin_dir _fsp_manifest _fsp_prim_path _fsp_resolved _fsp_out
    for _fsp_s in "${_fsp_stages[@]}"; do
        [[ "$_fsp_s" == "$_fsp_stop_stage" ]] && break
        _fsp_plugin_dir=""; _fsp_manifest=""; _fsp_prim_path=""; _fsp_resolved=""
        _fsp_plugin_dir="$(resolve_stage_plugin "$_fsp_s" "$_fsp_plugins_root" 2>/dev/null || true)"
        [[ -z "$_fsp_plugin_dir" ]] && continue
        _inputs_stage_manifest_v _fsp_manifest "$_fsp_s" || continue
        _verdict_primary_output_path_v _fsp_prim_path "$_fsp_manifest" 2>/dev/null || true
        [[ -z "$_fsp_prim_path" ]] && continue
        _verdict_resolve_path_v _fsp_resolved "$_fsp_prim_path" "$_fsp_state_dir"
        # Security (#1805): reject paths outside artifact_dir to prevent manifest
        # path traversal from treating a system file as a valid artifact.
        [[ "$_fsp_resolved" == "${_fsp_artifacts_dir}"/* ]] || _fsp_resolved=""
        # A stage has run once its output holds a verdict: a fresh start leaves
        # one holding only its record numbering (ADR-021 §6).
        _fsp_out=""; [[ -s "$_fsp_resolved" ]] && { IFS= read -r -d '' _fsp_out < "$_fsp_resolved" || true; }
        if [[ "$_fsp_out" != *'"outcome"'* ]]; then
            echo "error: --from-stage '$_fsp_from_stage': stage '$_fsp_s' has no restorable primary artifact" >&2
            return 1
        fi
    done
    return 0
}
