#!/usr/bin/env bash
# core/pipeline/runner-halts.sh — a leaf's halt, pushing the work branch, the artifact snapshot
# Part of: core/pipeline/runner.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _runner_leaf_contract_halt <state_file> <stage> <reason> ───────────────
# A leaf stage whose v2 result the engine rejected ends the run; rc 0 when it
# did. A cycle already halts on this (#550); a leaf recorded `error` and went on,
# which is how #1835's run shipped a plan result with no `reason`. Safe ahead of
# #1798: a contract violation is a zBuild defect (ADR-054 §6 `broken`), never a
# transient failure, so this cannot turn a network hiccup into a dead run.
# Reads main()'s _runner_run_id / _runner_issue and sets its _runner_ended.
_runner_leaf_contract_halt() {
    local sf="$1" st="$2" why="${3:-}"
    [[ "$why" == contract_violation:* ]] || return 1
    _update_stage_status "$sf" "$st" "failed"
    _set_pipeline_status "$sf" "failed"
    eb_emit_event "stage.fail" "stage=$st" "reason=$why" 2>/dev/null || true
    eb_emit_event "pipeline.end" "status=failed" "stage=$st" "reason=$why" \
        "run_id=${_runner_run_id:-}" "issue=${_runner_issue:-}" 2>/dev/null || true
    _RUNNER_END_REASON="$why"   # #2607: the end-of-run words say this stop
    _render_pipeline_end "failed" "$st"
    _runner_ended=true
    error "Stage $st wrote a result the engine rejects ($why) — a zBuild defect; the run stops here"
    return 0
}

# ─── _runner_leaf_verdict_halt <state_file> <stage> <class> <raw> ────────────
# #1798 (ADR-054 §4): a leaf stage that failed (zb_stage_failed, C2: it broke, <raw>;
# or something waits on it, stage_open:, C3 person_needed: when it stops_run) ends
# the run; rc 0 when it did. `blocking: false` opts a stage out (ADR-013).
_runner_leaf_verdict_halt() {
    local sf="$1" st="$2" v="${3:-}" raw="${4:-}" why
    zb_stage_failed "${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}" "${sf%/*}" complete "$v" "$st" || return 1
    [[ "$(template_stage_blocking "$st" 2>/dev/null)" == "false" ]] && return 1
    [[ -n "$raw" && "$raw" != "missing" ]] || raw="$v"
    if [[ "$v" == error ]]; then why="stage_failed:$raw"
    elif [[ "$_ZB_STAGE_FAILED_WHY" == "still waiting on it: "* ]]; then why="stage_open:$st"
        zb_stage_stops_run "${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}" "$st" && why="person_needed:$st"   # C3
    else why="records_unreadable: $_ZB_STAGE_FAILED_WHY"; fi
    _update_stage_status "$sf" "$st" "failed"
    _zbuild_state_set_stage_verdict "$sf" "$st" "$v"
    _set_pipeline_status "$sf" "failed"
    # No `rc=`: the stage exited 0 — its word (`verdict=`) and why (`reason=`).
    eb_emit_event "stage.fail" "stage=$st" "verdict=$raw" "reason=$why" 2>/dev/null || true
    eb_emit_event "pipeline.end" "status=failed" "stage=$st" "reason=$why" \
        "run_id=${_runner_run_id:-}" "issue=${_runner_issue:-}" 2>/dev/null || true
    _RUNNER_END_REASON="$why"   # #2607: the end-of-run words say this stop
    _render_pipeline_end "failed" "$st"
    _runner_ended=true
    error "Stage $st failed — ${_ZB_STAGE_FAILED_WHY} — the run stops here"
    return 0
}

# ─── _runner_note_push_failure <stage> (#2187) ───────────────────────────────
# Report a failed stage-end push once per distinct reason, on the same channel
# and dedupe as a failed snapshot.
_runner_note_push_failure() {
    [[ "${_ARTIFACT_PERSIST_LAST_STATUS:-}" == "failed" ]] || return 0
    [[ "${_ARTIFACT_PERSIST_LAST_REASON:-}" != "${_RUNNER_LAST_SNAPSHOT_FAIL_REASON:-}" ]] || return 0
    _RUNNER_LAST_SNAPSHOT_FAIL_REASON="${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
    eb_emit_event "artifact.snapshot.failed" "stage=${1:-unknown}" "issue=$_runner_issue" \
        "reason=${_ARTIFACT_PERSIST_LAST_REASON:-unknown}" 2>/dev/null || true
    warn "stage-end push failed at stage '${1:-unknown}': ${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
}

# ─── _runner_push_work_branch <state_dir> <stage> (#2187) ────────────────────
# When the run has a work branch on origin (ZBUILD_WORKSPACE_BRANCH — CI sets
# zbuild/issue-N-ci), push the run's commits to it at every stage end, so a new
# session can pick them up even if this runner dies. No changes, no save: only
# when HEAD carries commits past the commit the run started from, which the
# engine sets before any stage (#2367; #1801 run 38290215955: the end of hydrate
# force-pushed main over the branch's earlier work). Advisory: a failure is
# reported, never fatal.
_runner_push_work_branch() {
    local _branch="${ZBUILD_WORKSPACE_BRANCH:-}"
    [[ -n "$_branch" ]] || return 0
    local _repo="${ZBUILD_REPO_ROOT:-}"
    [[ -n "$_repo" ]] || _repo="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    [[ -n "$_repo" ]] || return 0
    git -C "$_repo" remote get-url origin >/dev/null 2>&1 || return 0
    local _base="${ZBUILD_RUN_START_COMMIT:-}" _ahead
    [[ -n "$_base" ]] || return 0
    _ahead="$(git -C "$_repo" rev-list --count "$_base..HEAD" 2>/dev/null || echo 0)"
    [[ "$_ahead" =~ ^[0-9]+$ && "$_ahead" -gt 0 ]] || return 0
    local _err
    if _err="$(git -C "$_repo" push --force -q origin "HEAD:refs/heads/$_branch" 2>&1)"; then
        return 0
    fi
    _ARTIFACT_PERSIST_LAST_STATUS="failed"
    # #2588: GitHub's words kept, the engine's tokens masked (as the state push).
    local _wb_why=""; _artifact_persist_push_reason_v _wb_why <(printf '%s\n' "$_err")
    _ARTIFACT_PERSIST_LAST_REASON="git push work branch $_branch failed: ${_wb_why:-<no stderr>}"
    _runner_note_push_failure "${2:-unknown}"
    return 0
}

# ─── _runner_keep_head_on_branch <state_dir> <stage> (#2264) ─────────────────
# A model call can leave HEAD off the run branch; every later commit then lands
# on HEAD alone while the branch ref — which pr-open checks out and the post-run
# step pushes — falls behind. #1844 run 37066147994 lost its work that way. At
# every stage end, put HEAD back on the branch when that drops nothing, and say
# which stage left it off; when the two diverged, move nothing and say so.
_runner_keep_head_on_branch() {
    local _stage="${2:-unknown}" _branch="${ZBUILD_RUN_BRANCH:-}"
    [[ -n "$_branch" ]] || return 0
    local _repo="${ZBUILD_REPO_ROOT:-}"
    [[ -n "$_repo" ]] || _repo="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    [[ -n "$_repo" ]] || return 0
    zbuild_keep_head_on_branch "$_repo" "$_branch"
    case "$ZBUILD_HEAD_OUTCOME" in
        reattached)
            eb_emit_event "pipeline.head.reattached" "stage=$_stage" "branch=$_branch" \
                "was=$ZBUILD_HEAD_WAS" 2>/dev/null || true
            warn "stage '$_stage' left HEAD off the run branch ($ZBUILD_HEAD_WAS) — moved '$_branch' to HEAD" ;;
        diverged)
            eb_emit_event "pipeline.head.diverged" "stage=$_stage" "branch=$_branch" \
                "was=$ZBUILD_HEAD_WAS" 2>/dev/null || true
            warn "stage '$_stage' left HEAD off the run branch and the two diverged — '$_branch' not moved" ;;
    esac
    return 0
}

# ─── _runner_snapshot_artifacts <state_dir> <stage> (ADR-050, #1581/#1878) ───
# Snapshot the artifact area onto the state branch at a stage boundary, so a
# completed stage's work survives a mid-run crash/rate-limit and is available to
# the next run. Stage-agnostic (snapshots whatever files exist) and advisory —
# never blocks a run.
#
# #1878: ONE definition, called from every stage-completion site on the LIVE
# dispatch-unit path. It previously existed only inline in the legacy linear stage
# loop below — which no shipped template reached then (any cycle/map/parallel unit
# sets _run_dispatch_units=1, and every terminal branch of that block returns), so
# the snapshot was never invoked at all and the store was always empty. That is
# item 1 of #1807.
#
# #1878: also no longer swallows stderr. A snapshot that fails now says so, with
# the failing git operation named, instead of returning 1 into a `2>/dev/null`
# and leaving no trace anywhere.
_runner_snapshot_artifacts() {
    # $1 may be empty: the cycle-orchestrator call site is several frames from
    # main(), and relying on main()'s `state_dir` local reaching it through
    # dynamic scope is exactly the kind of implicit coupling that makes a call
    # site silently no-op. The runner exports the resolved per-run value at
    # runner.sh:1739, so fall back to that.
    local _snap_state_dir="${1:-}" _snap_stage="${2:-unknown}"
    [[ -n "$_snap_state_dir" ]] || _snap_state_dir="${ZBUILD_STATE_DIR:-}"
    [[ -n "$_snap_state_dir" ]] || return 0
    # Before the identity guard: a --goal or local run needs its branch kept too.
    _runner_keep_head_on_branch "$_snap_state_dir" "$_snap_stage"
    # #1931: identity, not issue number. `issue > 0` excluded every --goal run
    # from the durable store, so nothing was ever snapshotted for one and the
    # push had nothing to send.
    _artifact_persist_has_identity "$_runner_issue" || return 0

    _artifact_persist_snapshot "$_snap_state_dir" "$_runner_issue" || true
    case "${_ARTIFACT_PERSIST_LAST_STATUS:-}" in
        saved)
            eb_emit_event "artifact.snapshot.saved" \
                "stage=$_snap_stage" "issue=$_runner_issue" \
                "skipped=${_ARTIFACT_PERSIST_LAST_SKIPPED:-0}" 2>/dev/null || true
            ;;
        failed)
            # Loud, not fatal. This event is the whole point of #1878: the defect
            # went undiagnosed for the life of the feature because the failure had
            # no channel to surface on.
            #
            # Deduped on the reason. Most failures are a STATIC precondition — no
            # resolvable repository, a ref D/F conflict — so they recur identically
            # at every stage boundary. Reporting the first occurrence keeps the
            # signal; repeating it once per stage is noise that trains an operator
            # to ignore the event. A CHANGED reason is always reported.
            if [[ "${_ARTIFACT_PERSIST_LAST_REASON:-}" != "${_RUNNER_LAST_SNAPSHOT_FAIL_REASON:-}" ]]; then
                _RUNNER_LAST_SNAPSHOT_FAIL_REASON="${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
                eb_emit_event "artifact.snapshot.failed" \
                    "stage=$_snap_stage" "issue=$_runner_issue" \
                    "reason=${_ARTIFACT_PERSIST_LAST_REASON:-unknown}" 2>/dev/null || true
                warn "artifact snapshot failed at stage '$_snap_stage': ${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
            fi
            ;;
        # empty / unchanged are not failures and are not events: emitting
        # `saved` for them is precisely the lie this change removes.
        *) : ;;
    esac
    # #2187: push at the stage end, not only when the run ends — a run killed
    # mid-way (job ceiling, SIGKILL) otherwise loses everything since its start.
    # Only for a run that declares where its work goes (ZBUILD_WORKSPACE_BRANCH;
    # the CI pipeline sets it). A plain local run — and every test — pushes
    # nothing here: tests have left state branches in real checkouts, and
    # this would put them on origin. The persist stage still pushes at the end.
    [[ -n "${ZBUILD_WORKSPACE_BRANCH:-}" ]] || return 0
    local _leak=""
    if _leak="$(_artifact_persist_find_secret "$_snap_state_dir/artifacts")"; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="refusing to push — artifact looks like it carries a credential (${_leak})"
        _runner_note_push_failure "$_snap_stage"
        # The scan covers the artifact area, not the working tree: the run's
        # code commits still go to the work branch.
        _runner_push_work_branch "$_snap_state_dir" "$_snap_stage"
        return 0
    fi
    if [[ "${_ARTIFACT_PERSIST_LAST_STATUS:-}" == "saved" ]]; then
        _artifact_persist_push "$_runner_issue" "${ZBUILD_REPO_ROOT:-}" || true
        _runner_note_push_failure "$_snap_stage"
    fi
    _runner_push_work_branch "$_snap_state_dir" "$_snap_stage"
    return 0
}

# _runner_run_end <state_file> <state_dir> — the run's end, for every path
# (audit C1, ADR-077; the linear path too, audit C3 of D-2): it succeeds when
# every record is done, else fails listing what is open (C3: person_needed when
# it waits on a stops_run stage). Rc 0 complete, 1 failed.
_runner_run_end() {
    local state_file="$1" state_dir="$2" _run_open="" _final_status="" _ro_why=""
    if ! zb_run_open_v _run_open "${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}" "$state_dir"; then
        _run_open="${_ZB_LOOP_WAITS_WHY:-the records cannot be read}"
    fi
    # A stage that broke (it failed, or its last try's output could not be
    # used) is no pass, whatever the records say (the one failed rule; S19);
    # an advisory one (blocking: false) never fails the run (ADR-013).
    local _bst _bwhy _bv _bsf="" _brows=""
    IFS= read -r -d '' _bsf < "$state_file" 2>/dev/null || true
    # Read by jq only when a stage may have broke: no process on a clean run.
    [[ "$_bsf" == *'"failed"'* || "$_bsf" == *'"error"'* ]] && _brows="$(jq -r '(.stage_statuses // {}) as $s | (.stage_verdicts // {}) as $v
        | [($s | keys[]), ($v | keys[])] | unique[]
        | if $s[.] == "failed" then "\(.)\tit did not finish (failed)"
          elif $v[.] == "error" then "\(.)\tits output could not be used (error)" else empty end' "$state_file" 2>/dev/null)"
    while IFS=$'\t' read -r _bst _bwhy; do
        [[ -n "$_bst" ]] || continue
        _bv="_TPL_STAGE_BLOCKING_${_bst//-/_}"
        [[ "${!_bv:-}" == false ]] || _run_open+="${_run_open:+$'\n'}$_bst: $_bwhy"
    done <<< "$_brows"
    _runner_compute_final_status "$_run_open" _final_status
    if [[ "$_final_status" == "failed" ]]; then
        _runner_end_open_reason_v _ro_why "$_run_open"; [[ -z "$_ro_why" ]] || _RUNNER_END_REASON="$_ro_why"
        _set_pipeline_status "$state_file" "failed"
        eb_emit_event "pipeline.end" "status=failed" \
            "reason=open: ${_run_open//$'\n'/; }" \
            "run_id=$_runner_run_id" "issue=$_runner_issue"
        _render_pipeline_end "failed"
        _runner_ended=true
        error "Pipeline failed — still open at the run's end: ${_run_open//$'\n'/; }; run_id=$_runner_run_id"
        return 1
    fi
    _set_pipeline_status "$state_file" "complete"
    # #525: the banner says "complete" (ADR-006); the event payload stays "success".
    eb_emit_event "pipeline.end" "status=success" "run_id=$_runner_run_id" "issue=$_runner_issue"
    _render_pipeline_end "complete"
    _runner_ended=true
    success "Pipeline complete — run_id=$_runner_run_id"
    return 0
}
