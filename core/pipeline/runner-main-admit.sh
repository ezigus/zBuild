#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh
# core/pipeline/runner-main-admit.sh — runner main's steps, each a function of its own (#2743,
# ADR-065 §6). They run in main's scope and use its locals. Each returns 0
# and is called bare, so errexit acts inside it as it did inline; what main
# does next is in _rn_next. Sourced library: do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # main's locals, set and read across its steps

# _runner_main_resume — resume or a fresh start, and the run's identity.
_runner_main_resume() {
    # ── Resume / fresh-start policy ────────────────────────────────────────────
    if $resume_mode; then
        # Explicit --resume: check state exists and honour --force for aborted
        if [[ ! -f "$state_file" ]]; then
            error "No state file found at $state_file; cannot resume"
            _rn_next="return:1"; return 0
        fi
        existing_status="$(get_state_field "$state_file" '.status' '')"
        if [[ "$existing_status" == "aborted" ]] && ! $force; then
            error "Pipeline status is 'aborted'; use --force to resume anyway"
            _rn_next="return:1"; return 0
        fi
        if [[ "$existing_status" == "complete" ]]; then
            warn "Pipeline status is 'complete'; starting fresh"
            resume_mode=false
        else
            # Restore run_id and issue from existing state
            _runner_run_id="$(get_state_field "$state_file" '.run_id' "$(date +%Y%m%d%H%M%S)-$$")"
            _runner_issue="$(get_state_field "$state_file" '.issue' '0')"
        fi
    elif ! $no_resume && [[ -f "$state_file" ]]; then
        # Auto-resume policy
        recommendation="$(get_resume_recommendation "$state_file")"
        case "$recommendation" in
            auto_resume)
                info "Auto-resuming previous run (use --no-resume to force fresh start)"
                resume_mode=true
                _runner_run_id="$(get_state_field "$state_file" '.run_id' "$(date +%Y%m%d%H%M%S)-$$")"
                _runner_issue="$(get_state_field "$state_file" '.issue' '0')"
                ;;
            manual_resume_only)
                info "Previous run requires explicit --resume (or --force for aborted)"
                resume_mode=false
                ;;
            fresh_start|*)
                resume_mode=false
                ;;
        esac
    elif ! $no_resume && [[ -z "${ZBUILD_STATE_FILE:-}" && -L "$state_dir/latest" ]]; then
        # Auto-resume via latest symlink (per-run layout, ADR-059 §1 / #1805 DSENTR-2):
        # flat state file absent; follow latest to find the interrupted per-run state.
        # The link is resolved, and must lead into this run's own issue or goal
        # folder (or, with neither, the flat runs/), before any read.
        local _lr_own=""
        _lr_own="$(zbuild_layout_key_root "$(zbuild_run_key "${issue:-}" "${goal:-}" 2>/dev/null)" 2>/dev/null)" \
            || _lr_own="$state_dir/runs"
        _runner_latest_run_dir_v _lr_resolved_dir "$state_dir" "$_lr_own"
        if [[ -n "$_lr_resolved_dir" ]]; then
            # Resolved path validated; read recommendation from resolved path (not symlink).
            _lr_recommendation="$(get_resume_recommendation "$_lr_resolved_dir/pipeline-state.json")"
            case "$_lr_recommendation" in
                auto_resume)
                    info "Auto-resuming previous run via latest symlink (use --no-resume to force fresh start)"
                    state_dir="$_lr_resolved_dir"
                    state_file="$state_dir/pipeline-state.json"
                    _runner_state_file="$state_file"
                    resume_mode=true
                    # Sanitize run_id from state file (same as fresh-run path) to prevent
                    # path traversal via unsafe characters in report/state dir filenames.
                    _lr_raw_run_id="$(get_state_field "$state_file" '.run_id' "$(date +%Y%m%d%H%M%S)-$$")"
                    _runner_run_id="${_lr_raw_run_id//[^a-zA-Z0-9_.-]/}"
                    [[ -z "$_runner_run_id" ]] && _runner_run_id="$(date +%Y%m%d%H%M%S)-$$"
                    _lr_raw_issue="$(get_state_field "$state_file" '.issue' '0')"
                    # Validate: issue number must be numeric to prevent injection into
                    # event-log key=value pairs and git branch-name construction.
                    [[ "$_lr_raw_issue" =~ ^[0-9]+$ ]] && _runner_issue="$_lr_raw_issue" || _runner_issue="0"
                    ;;
                manual_resume_only)
                    info "Previous run requires explicit --resume (or --force for aborted)"
                    resume_mode=false
                    ;;
                fresh_start|*)
                    resume_mode=false
                    ;;
            esac
        fi
    fi

    if ! $resume_mode; then
        # Guard: clear _ZBUILD_RESUME_ACTIVE so a subprocess runner that inherits a
        # stale `true` value from a parent resume run does not enter cycle-resume mode
        # on a fresh start, violating RQGUAR-1 (#1805).
        export _ZBUILD_RESUME_ACTIVE=false
        # Guard: clear _ZBUILD_FROM_STAGE_TARGET so a subprocess runner that
        # inherits it from a parent --from-stage run does not skip cycle
        # members on a fresh run (RQGUAR-1, #1805).
        export _ZBUILD_FROM_STAGE_TARGET=""
        # Sanitize ZBUILD_RUN_ID: strip characters unsafe in filenames (/, .., spaces, etc.)
        # to prevent path traversal when run_id is used in report-${run_id}.md filenames
        # AND in the per-run state dir below (#887). Generated BEFORE the re-root.
        _raw_run_id="${ZBUILD_RUN_ID:-$(date +%Y%m%d%H%M%S)-$$}"
        _runner_run_id="${_raw_run_id//[^a-zA-Z0-9_.-]/}"
        # Fall back to generated ID if sanitization emptied the value
        [[ -z "$_runner_run_id" ]] && _runner_run_id="$(date +%Y%m%d%H%M%S)-$$"
        # #141: assigned HERE, not after init_state. The layout switch below
        # reads it to derive the run key, and it used to be set ~35 lines later
        # — so on a fresh run the switch always saw an EMPTY issue, produced an
        # empty key, and took the no-identity fallback. Every run since the
        # switch landed kept the flat shape and nothing said so
        # (`~/.zbuild/repos/` was never created). Resume paths above set it from
        # state and are unaffected.
        _runner_issue="${issue:-0}"
        # #887: default state → isolate under runs/<run_id>/ so concurrent runs
        # never share artifacts. run_id is path-sanitized above. Done before
        # init_state so the per-run state file is the one created.
        if $_state_is_default; then
            # #141 (ADR-059 §1): nest the run under its ISSUE (or goal), so
            # everything for an issue lives in one place:
            #   ~/.zbuild/repos/<owner>/<repo>/issues/<N>/runs/<run_id>/
            # A run with no identity keeps the flat shape — there is nothing to
            # nest it under. Resolved through core/state/layout.sh so the
            # reclaimers read the same definition the writer uses.
            _rk=""
            if declare -F zbuild_run_key >/dev/null 2>&1; then
                _rk="$(zbuild_run_key "$_runner_issue" "${goal:-}" 2>/dev/null || true)"
            fi
            # An EMPTY key is a legitimate answer only for a run with neither an
            # issue nor a goal. If this run HAS an identity and the key came back
            # empty, the nesting silently degrades to the flat shape — which is
            # indistinguishable from the legitimate case and is exactly how the
            # ordering defect above survived undetected. Say so.
            if [[ -z "$_rk" ]] \
               && { [[ -n "$_runner_issue" && "$_runner_issue" != "0" ]] || [[ -n "${goal:-}" ]]; }; then
                warn "run key is empty despite issue='${_runner_issue}' goal='${goal:-}' — state will use the pre-#141 flat layout"
            fi
            if declare -F zbuild_layout_run_state_dir >/dev/null 2>&1; then
                state_dir="$(zbuild_layout_run_state_dir "$_rk" "$_runner_run_id")"
            else
                state_dir="${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}/runs/$_runner_run_id"
            fi
            mkdir -p "$state_dir"
            state_file="$state_dir/pipeline-state.json"
            _runner_state_file="$state_file"
        fi
        # --no-resume = explicit clean-slate. Rotate THIS run's own artifacts
        # (event log + locks in its state dir; may pre-exist when run_id is
        # reused) AND clear the stale shared global-default event log + lock
        # files. Ad-hoc/killed invocations leave those behind — a TERM-trap
        # deferred behind a foreground `wait` never removes the lock, so a
        # stale events.jsonl.lock could otherwise hang a later run's `flock -w`.
        # Clearing at STARTUP is the guarantee: it never depends on an
        # exit-time trap firing (#run-hygiene, #887).
        if $no_resume; then
            _runner_reset_event_artifacts "$state_dir"
            _runner_clear_stale_global_event_artifacts
        fi
        # Fresh start: clear any existing state at the (now per-run) path
        if [[ -f "$state_file" ]]; then
            rm -f "$state_file" "${state_file}.bak" "${state_file}.lock"
        fi
        # A refused state write means the ADR-021 resume contract has no origin
        # point — abort rather than run the whole pipeline in memory (#1773).
        # #1791: stamp the engine that will grade this run. ADR-023 froze it at
        # install time, so it cannot be recovered from the artifacts afterwards.
        _RUNNER_ENGINE_SHA="$(_runner_engine_sha)"
        _RUNNER_ENGINE_BRANCH="$(_runner_engine_branch)"
        if ! init_state "$state_file" "$_runner_run_id" "$_runner_issue" \
                        "$_RUNNER_ENGINE_SHA" "$_RUNNER_ENGINE_BRANCH"; then
            error "Cannot initialize pipeline state at $state_file; aborting before any stage runs"
            _rn_next="return:1"; return 0
        fi
        # Persist goal so resume can reconstruct the correct runner args.
        # Use jq --arg to safely encode user-supplied goal (prevents JSON injection
        # from embedded quotes or other special characters in the goal string).
        if [[ -n "${goal:-}" ]]; then
            set_state_field "$state_file" '.goal' "$(jq -n --arg g "$goal" '$g')"
        fi
    fi
    return 0
}

# _runner_main_admit — the run's clock, folders and the locks that admit it.
_runner_main_admit() {
    _runner_ended=false
    # #525: cache the pipeline-start wall clock NOW (right after _runner_run_id
    # is established but before any plugin runs) so every pipeline.end emit
    # site — including the EXIT trap — can render a duration.
    _RUNNER_PIPELINE_START_MS="$(_runner_now_ms)"
    export ZBUILD_RUN_ID="$_runner_run_id"
    export ZBUILD_ISSUE="$_runner_issue"
    export ZBUILD_GOAL="${goal:-}"
    # ADR-059 (#1640): absolutize BEFORE anything derives a path from state_dir.
    # The runner cd's into the run's worktree further down, and a state_dir given
    # relative (an operator's `ZBUILD_STATE_DIR=state`) would silently resolve
    # against the new CWD from that point on — half the run's artifacts in one
    # place, half in another. Resolved here, once, while CWD is still the caller's.
    if [[ -n "$state_dir" && "$state_dir" != /* ]]; then
        state_dir="$(cd "$state_dir" 2>/dev/null && pwd)" || state_dir="$PWD/${state_dir#./}"
        state_file="$state_dir/$(basename "$state_file")"
        _runner_state_file="$state_file"
    fi
    # #618: child plugins need to see the resolved state_dir; without this
    # export the var is unset in plugin subshells.
    export ZBUILD_STATE_DIR="$state_dir"
    # #2252: the moment this run began. A file in a reused state dir, or in its
    # attempt archive, is THIS run's only if it is not older than this marker —
    # so a reader never mistakes an earlier run's leftover for this run's work.
    mkdir -p "$state_dir/runtime" 2>/dev/null || true
    : > "$state_dir/runtime/run-start" 2>/dev/null || true
    # #2589: a rejected-login marker belongs to the run that saw it; a resume
    # (its token since fixed) starts without it.
    rm -f "$state_dir/runtime/github-login-rejected" "$state_dir/runtime/github-login-401-seen" 2>/dev/null || true
    export ZBUILD_RUN_START_MARKER="$state_dir/runtime/run-start"
    # ADR-058 C10: one run-scoped temp root, resolved here because this is the
    # first point where state_dir is absolutized (ADR-059, just above) and the
    # same "expose to EVERY stage, one place" seam as the exports around it.
    #
    # §3's TMPDIR redirect at the dispatch seam is finer-grained and still wins
    # inside a dispatch. What this changes is the FALLBACK: every path where
    # that guard does not fire — a relative or empty state_file, an unsourceable
    # stage-scratch.sh, or engine code running between dispatches entirely — now
    # lands inside the job folder instead of /tmp. C9's measured evidence
    # (stage=intake path=/tmp/zb-route-redact-out.*) is exactly that class.
    #
    # Guarded on the directory EXISTING, which is load-bearing: a TMPDIR naming
    # a missing dir makes every mktemp in the run fail hard. zbuild_run_tmpdir
    # does the mkdir and returns nothing when there is no job folder, so the
    # unset case leaves TMPDIR exactly as the caller had it.
    _runner_run_tmp="$(zbuild_run_tmpdir 2>/dev/null || true)"
    if [[ -n "$_runner_run_tmp" && -d "$_runner_run_tmp" ]]; then
        export TMPDIR="$_runner_run_tmp"
    fi
    # ADR-004 (redaction by construction): the router self-redacts when a stage
    # did not redact itself. Expose the fixed scope-manifest path to EVERY stage
    # (one place) so route_to_model can resolve the manifest without any plugin
    # passing it. #2508: there is no per-run file list beside it — build has
    # none, and design names no files.
    export ZBUILD_SCOPE_MANIFEST="$state_dir/scope-manifest.md"
    # #887: events must follow the (possibly per-run) state dir, else two runs'
    # events interleave in one events.jsonl. event-bus.sh defaults all three
    # vars to $HOME/.zbuild/state at SOURCE time, so for the per-run default we
    # must FORCE + export them (a plain :- would keep the stale flat value).
    # An explicit state dir respects whatever events location is already set.
    if [[ -z "$_ZBUILD_EVENTS_PINNED" ]]; then
        # Operator did NOT pin events → follow the resolved state dir. This
        # covers fresh per-run (state_dir=runs/<id>) AND resume (state_dir
        # re-derived from ZBUILD_STATE_FILE's dirname), so a resumed run's
        # events stay in its per-run dir instead of leaking to the flat default.
        export ZBUILD_EVENTS_DIR="$state_dir"
        export ZBUILD_EVENTS_JSONL="$state_dir/events.jsonl"
    else
        # Operator pinned an events location → respect + export as-is.
        export ZBUILD_EVENTS_DIR ZBUILD_EVENTS_JSONL
    fi
    # #2131: the run-status comment sidecar — after the events path is fixed,
    # before the issue lock (so it never inherits the lock fd), from the target
    # repo (the runner has not entered the worktree yet). Never on a dry run.
    if [[ "$dry_run" != "true" ]]; then
        _runner_status_comment_spawn "$state_dir" "$ZBUILD_EVENTS_JSONL" "$PWD"
    fi
    # #887: latest-run pointer so `zbuild resume --latest` / `--attach` resolve
    # the most recent per-run dir without a scan. Only for the per-run default
    # (never pollute an explicit/test state dir). Atomic swap via ln -sfn.
    # #141: the prefix test was `<state_root>/runs/`, which stops matching the
    # moment a run nests under its issue — so `--resume-latest` would silently
    # stop working. Gate on "this is the default per-run dir" instead of on one
    # literal shape, and keep the symlink itself at the state root where every
    # reader already looks for it.
    if $_state_is_default; then
        ln -sfn "$state_dir" "$(zbuild_layout_state_root)/latest" 2>/dev/null || true
    fi

    # ADR-021 (amended): an earlier run's outputs are put back in their live
    # places by the hydrate stage, so there is no restored area to export — a
    # rerun of an issue continues it (ADR-067 §1).

    # #963: self-host — redirect the read-only acceptance-grammar libs that the
    # contract-reader stages (acceptance-gate, test_assessment, design) source to
    # a ONE-TIME snapshot of the TARGET working tree. This lets a dogfood of a
    # grammar-extending change read its OWN design with its OWN grammar, instead
    # of the installed (old) engine's reader mis-parsing it. Snapshotted into the
    # run's state dir so the installed engine tree stays immutable (ADR-023).
    # Non-self-host runs leave ZBUILD_CONTRACT_LIB_DIR unset → readers source from
    # the installed engine, unchanged.
    # #1783: the snapshot USED to be taken here — before the run entered its
    # worktree, from the operator's checkout, once. That is strictly too early:
    # build writes the change minutes later into a different tree, so the
    # snapshot never contained the fix and --self-host could not rescue the case
    # it was built for. Enablement and refresh now happen per dispatch, from the
    # run's own tree; see _runner_refresh_contract_snapshot.
    #
    # --self-host / ZBUILD_SELF_HOST=1 survives as the manual override, exported
    # here so the per-dispatch refresh sees it regardless of how it was given.
    if $self_host; then
        export ZBUILD_SELF_HOST=1
    fi

    # ADR-059 §4 (#1688/#1764): one run per issue, decided HERE — immediately
    # before the tree is entered, because the tree is what two runs of one issue
    # would corrupt once ADR-059 §2 re-keys it to the issue. Refusing costs a
    # run that has not started; not refusing costs a `.git/index`.
    #
    # A dead holder's lock is reaped by the acquire, so this never blocks on a
    # run that is already gone.
    # #1931: keyed on the RUN's identity, not on the issue number — a --goal run
    # has one too now, and two concurrent runs of the same goal would share a
    # tree for exactly the same reason two runs of one issue would.
    _runner_lock_key=""
    if declare -F zbuild_run_key >/dev/null 2>&1; then
        _runner_lock_key="$(zbuild_run_key "$_runner_issue" "${goal:-}" 2>/dev/null || true)"
    fi
    if declare -F zbuild_run_cap_admit >/dev/null 2>&1; then
        if ! zbuild_run_cap_admit "$_runner_run_id" "$state_file"; then
            eb_emit_event "pipeline.refused.run_cap" \
                "run_id=$_runner_run_id" "blockers=${_ZBUILD_RUN_CAP_BLOCKERS:-unknown}" \
                2>/dev/null || true
            error "run cap reached — blockers: ${_ZBUILD_RUN_CAP_BLOCKERS:-unknown}"
            error "wait for a run to finish, or set ZBUILD_NO_RUN_CAP=1 to override (see ADR-059 §5)"
            _rn_next="return:1"; return 0
        fi
    fi
    if [[ -n "$_runner_lock_key" ]]; then
        if ! zbuild_issue_lock_acquire "$_runner_lock_key" "$_runner_run_id" "$state_file"; then
            eb_emit_event "pipeline.refused.issue_locked" \
                "key=$_runner_lock_key" "holder=${_ZBUILD_ISSUE_LOCK_HOLDER:-unknown}" \
                2>/dev/null || true
            error "another run already holds $_runner_lock_key: ${_ZBUILD_ISSUE_LOCK_HOLDER:-unknown}"
            error "wait for it to finish, or set ZBUILD_NO_ISSUE_LOCK=1 to override (see ADR-059 §4)"
            # The exit trap that frees the cap slot is not set yet (#1932).
            zbuild_run_cap_release || true
            _rn_next="return:1"; return 0
        fi
    fi
    return 0
}

# _runner_main_claim — the cross-machine claim, the tree and the branch.
_runner_main_claim() {
    # ADR-005 §1: the cross-machine claim, after the one-machine lock (which
    # refuses first) and before the tree, the branch and the first stage. The
    # run's own exit trap is set much later, so from here until then a small one
    # releases what the run holds; a signal meanwhile is held until the claim is
    # recorded, then ends the run through it.
    _RUNNER_EARLY_SIGNAL=""
    trap '_runner_early_exit_trap' EXIT
    trap '_RUNNER_EARLY_SIGNAL=1' INT TERM
    if ! zbuild_claim_acquire "${_runner_issue:-}" "$state_dir"; then
        if [[ -n "${_ZBUILD_CLAIM_REFUSED_WHY:-}" ]]; then
            # ADR-005 §4 (#2534 R4): no run holds it, but this one cannot tell.
            eb_emit_event "pipeline.refused.claimed" \
                "issue=${_runner_issue:-}" "holder=" "why=$_ZBUILD_CLAIM_REFUSED_WHY" 2>/dev/null || true
            printf 'zbuild: issue #%s: %s, so whether another run claimed it first cannot be told — the run does not start; run it again\n' \
                "${_runner_issue:-}" "$_ZBUILD_CLAIM_REFUSED_WHY" >&2
            _rn_next="return:1"; return 0
        fi
        eb_emit_event "pipeline.refused.claimed" \
            "issue=${_runner_issue:-}" "holder=${_ZBUILD_CLAIM_THEIR_HOLDER:-unknown}" \
            2>/dev/null || true
        # printf '%s', not error(): error() echoes with -e, and the holder is
        # text another run wrote.
        printf 'zbuild: issue #%s is already claimed by another run: %s\n' \
            "${_runner_issue:-}" "${_ZBUILD_CLAIM_THEIR_HOLDER:-unknown}" >&2
        _rn_next="return:1"; return 0
    fi
    # #2533 (ADR-005 §3, R5): a run with no status comment says its claim has no heartbeat.
    zbuild_claim_heartbeat_say "$_RUNNER_STATUS_COMMENT_PID"
    trap 'exit 1' INT TERM
    [[ -z "$_RUNNER_EARLY_SIGNAL" ]] || exit 1

    # ADR-059 (#1640): LAST thing before any stage runs. Everything above is
    # engine bookkeeping that belongs in the main checkout (state, events,
    # artifact restore, the self-host snapshot of the operator's working tree);
    # everything below is stage work, which belongs in the run's own tree.
    # #141: hand the worktree the run's IDENTITY key so one issue gets one
    # tree. Empty for a run with neither issue nor goal — the callee then keys
    # by run_id exactly as before.
    _wt_key=""
    if declare -F zbuild_run_key >/dev/null 2>&1; then
        _wt_key="$(zbuild_run_key "$_runner_issue" "${goal:-}" 2>/dev/null || true)"
    fi
    if ! _runner_enter_worktree "$state_dir" "$_runner_run_id" "$_wt_key"; then
        zbuild_run_cap_release || true
        _rn_next="return:1"; return 0
    fi
    # #2367: the engine sets the run's branch and starting commit, before any
    # stage (hydrate included) runs.
    if ! zbuild_run_branch_setup "$state_dir" "$_runner_issue" "${goal:-}" "$(template_branch)"; then
        # A remote that is not responding is an outage: the run can be resumed.
        if [[ -n "$ZBUILD_RUN_BRANCH_FETCH_FAILED" ]]; then
            error "could not fetch the run's branch '$ZBUILD_RUN_BRANCH_FETCH_FAILED' — the git remote is not responding"
            _set_pipeline_status "$state_file" "interrupted" 2>/dev/null || true
        else
            error "could not set up the run's branch (see above)"
            _set_pipeline_status "$state_file" "failed" 2>/dev/null || true
        fi
        zbuild_run_cap_release || true
        _rn_next="return:1"; return 0
    fi

    # Mark pipeline as in_progress
    _set_pipeline_status "$state_file" "in_progress"

    # Write user-provided scope paths to scope-override.md in '+ <path>' format.
    # After the intake stage completes, these entries are appended to scope-manifest.md
    # so intake's platform detection is preserved alongside the operator override.
    if [[ -n "${ZBUILD_SCOPE_PATHS:-}" ]]; then
        write_scope_override "$state_dir" "$_runner_run_id"
        info "Scope override paths written to $state_dir/scope-override.md"
    fi

    # #612: SIGINT marker — set by the INT trap so the EXIT trap can record
    # `pipeline.aborted reason=sigint` durably (the trap itself runs in the
    # signal handler context; we centralize the state/event writes in EXIT).
    # Wave 15-F (#686): _RUNNER_ABORT_REASON records which signal fired
    # (sigint|sigterm) so the EXIT trap can emit reason=sigint vs reason=sigterm.
    # _RUNNER_SIGINT_RECEIVED is preserved (set on either signal) for backward
    # compatibility with any consumer keying off the legacy marker.
    _RUNNER_SIGINT_RECEIVED=0
    _RUNNER_ABORT_REASON=""

    # Wave 15-H (#688): flag-gated bash job-control + process-group signal
    # forwarding. Default OFF — flag-off behavior is byte-identical to today.
    # When ZBUILD_RUNNER_JOB_CONTROL=1:
    #   - `set -m` enables job control so every backgrounded child gets its
    #     own PGID equal to its PID;
    #   - the SIGINT/TERM trap walks `jobs -p` and TERM-then-KILL's each
    #     PGID, reaping whole subtrees (not just direct PIDs).
    # This is belt-and-suspenders to the existing per-site kills:
    #   - Wave 8 (#612) per-PID kill in the build plugin,
    #   - Wave 15-G (#687) PG-kill in the router around `setsid -w` claude.
    # Both stay as fallback; Wave 15-H adds wider coverage for any future
    # backgrounded children of the runner shell. Safety considerations:
    #   - `jobs -p` is empty when no backgrounded children exist → trap loop
    #     is a safe no-op (no spurious kills).
    #   - `set -m` makes bash auto-disown completed children; the existing
    #     synchronous foreground dispatch path (plugin_hook_call subshells)
    #     is unaffected because `wait` semantics on direct foreground
    #     children are preserved.
    #   - The runner's own PGID becomes its session leader's PGID; the
    #     test harness's kernel-pgrp delivery still reaches it.
    if [[ "${ZBUILD_RUNNER_JOB_CONTROL:-0}" == "1" ]]; then
        set -m
    fi
    return 0
}
