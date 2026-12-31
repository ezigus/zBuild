#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh
# core/pipeline/runner-main-traps.sh — runner main's steps, each a function of its own (#2743,
# ADR-065 §6). They run in main's scope and use its locals. Each returns 0
# and is called bare, so errexit acts inside it as it did inline; what main
# does next is in _rn_next. Sourced library: do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # main's locals, set and read across its steps

# _runner_main_define_exit — defines the always-run dispatch and the EXIT trap, when main reaches here.
_runner_main_define_exit() {
    # ── ADR-054 §7 (#1829) / #1831: always-run stages on EVERY exit path ─────
    # Success, non-zero rc, SIGINT, SIGTERM and timeout all funnel through the
    # EXIT trap below, which is why the dispatch lives there and not at the end
    # of main() — an exit path that skipped it would leak whatever the stage
    # spawned. #1759 is the prerequisite: without re-armed INT/TERM traps there
    # is no signal path for this to hang off.
    #
    # #1831: WHICH stages run here is the TEMPLATE's decision, not the engine's.
    # This used to name one plugin by directory (`plugins/tool/teardown`) and
    # degrade to a no-op if it was absent — the engine knowing one plugin's path
    # is the coupling ADR-054 forbids, and a silent no-op is how #1878's sibling
    # mechanism went uninvoked without anything noticing. The list now comes
    # from the template's `always_run:`: stages, each run as the plugin its
    # stage file names (ADR-054).
    #
    # Scope stays pinned to `release` for the teardown plugin: free live resources
    # and delete NOTHING, so a failed run keeps all of its evidence on disk.
    # `purge` is operator-only and unreachable from any run path.
    _runner_dispatch_always_run() {
        [[ -n "${_runner_state_file:-}" && -f "${_runner_state_file}" ]] || return 0
        [[ "${#_TPL_ALWAYS_RUN[@]}" -gt 0 ]] || return 0
        # #2607 (ADR-064 §3): an end-of-run step is no stage of the run. With
        # the last stage's step number still set, the status comment took it
        # for that stage starting again, and the stage's row lost its end.
        unset ZBUILD_STAGE_IO_SEQ_LABEL
        local plugins_root="${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}"
        local _ar_stage _ar_safe _ar_to _ar_dir _ar_guard
        for _ar_stage in "${_TPL_ALWAYS_RUN[@]}"; do
            _ar_safe="${_ar_stage//-/_}"
            # Per-stage, not global: the trap can be reached more than once, and
            # there is now more than one always-run stage to keep track of.
            _ar_guard="_RUNNER_AR_DISPATCHED_${_ar_safe}"
            [[ "${!_ar_guard:-0}" == "1" ]] && continue
            printf -v "$_ar_guard" '%s' 1

            # ADR-054: the plugin the stage's file names.
            if ! zb_stage_plugin_dir_v _ar_dir "$_ar_stage" "$plugins_root"; then
                # LOUD, unlike the old `[[ -d ... ]] || return 0`. An always-run
                # stage that cannot be resolved has not run, and the operator
                # needs to know that rather than infer it from a missing effect.
                eb_emit_event "stage.always_run.unresolved" "stage=$_ar_stage" "reason=$_ZB_STAGE_WHY" 2>/dev/null || true
                continue
            fi

            _ar_to="$(template_stage_time_limit "$_ar_stage")"

            # Bounded, because this runs inside the EXIT trap: a hook that blocks
            # would turn a Ctrl-C into a hang — the exact class of bug this
            # mechanism exists to prevent. A timeout BINARY cannot be used here
            # (plugin_hook_call is a shell function; timeout can only exec a
            # command, so the wrapper would fail with "command not found" and
            # silently skip every dispatch). The bound is therefore a watchdog
            # that is CANCELLED on the normal path, so no stray `sleep` outlives
            # the run.
            #
            # `|| true` because an always-run stage's failure is recorded as an
            # event and must NEVER change the run's exit status.
            #
            # #2287: the bound must stop the hook, not just stop waiting for it.
            # Signalling the one PID reached only the outer shell: the subshell
            # running the stage hooks, and anything it spawned, lived on after
            # the run and wrote into its state minutes later. `set -m` (as the
            # router's model spawn does, #2056) makes each job a process-group
            # leader, so zbuild_pg_kill reaches the whole tree — TERM then KILL
            # after a grace for a hook that traps TERM. The watchdog gets its own
            # group too, so cancelling it leaves no `sleep` behind. (#1801) It
            # waits on the engine's one timer, named for the stage (ADR-012 §3).
            (
                # INT and TERM stay ignored here, as in this trap (#2493), so a
                # signal to the run's group (`timeout` sends its TERM there a
                # second time) neither ends this subshell nor cuts its wait short.
                export ZBUILD_TEARDOWN_SCOPE=release
                set -m
                # The stage takes the default TERM back only once it leads its
                # own group: until then, a TERM to the run's group reaches it.
                { trap - INT TERM; plugin_hook_call "$_ar_dir" run "$_ar_stage" "$_runner_state_file"; } &
                _ar_pid=$!
                ( set +m; zb_timer_wait "$_ar_to" "stage-$_ar_stage"; zbuild_pg_kill "$_ar_pid" ) &
                _wd_pid=$!
                set +m
                while kill -0 "$_ar_pid" 2>/dev/null; do wait "$_ar_pid" 2>/dev/null || true; done
                # #2333: the leader exiting does not mean its group did. A member
                # that ignored TERM would lose its KILL when the watchdog is
                # cancelled below, so kill the group now; a no-op when it is gone.
                zbuild_pg_kill "$_ar_pid"
                # KILL: the watchdog ignores TERM, as this subshell does.
                kill -KILL -- -"$_wd_pid" 2>/dev/null || true
                wait "$_wd_pid" 2>/dev/null || true
            ) >/dev/null 2>&1 || true
        done
        return 0
    }

    _runner_abort_trap() {
        # ADR-054 §7: restore stderr FIRST so every subsequent log line reaches
        # the runner's own stderr even when the trap fired inside a 2>/dev/null call.
        _runner_restore_stderr
        # Guard set inside _runner_restore_stderr (first command of that function)
        # so it is active before the function returns — bash checks pending signals
        # at function-return boundaries, which is before this line. The explicit
        # install here is retained for clarity; it is idempotent. It stays for the
        # whole trap: a repeat signal (`timeout` sends its TERM twice; Ctrl-C
        # pressed twice) would otherwise run _runner_signal_trap, whose `exit 1`
        # ends this trap before the always-run stages are done. Each always-run
        # stage is bounded by its own timeout_s, so teardown cannot hang.
        trap '' INT TERM
        # ADR-054 §7: a signal ends the run while a stage is still running;
        # stop it, and all it started, before anything else.
        declare -F plugin_stop_running >/dev/null 2>&1 && plugin_stop_running
        # ADR-021 §5 (#1944): disarm the watchdog before dispatching always-run
        # stages — it has already done its work (or was never needed on this path).
        # SIGKILL (not TERM): the watchdog has `trap '' TERM` so TERM would be
        # ignored and `wait` would block until the full sleep expires. SIGKILL
        # cannot be caught or ignored, so it ends at once (zb_wait_gone, not
        # `wait`: #2489).
        # Collect watchdog children BEFORE the KILL — once the watchdog is dead
        # its children are reparented to init and pgrep -P can no longer find them.
        # The `sleep` child inherits SIG_IGN for TERM (POSIX: exec inherits SIG_IGN)
        # so only SIGKILL can terminate it; without this it stays alive for the full
        # sleep duration (up to 20700 s), holding the pipe write-end open and
        # blocking any $(…) caller's wait.
        local _wdg_orphans=""
        if [[ -n "${_RUNNER_WATCHDOG_PID:-}" ]] && command -v pgrep >/dev/null 2>&1; then
            _wdg_orphans="$(pgrep -P "${_RUNNER_WATCHDOG_PID}" 2>/dev/null || true)"
        fi
        kill -KILL "${_RUNNER_WATCHDOG_PID:-}" 2>/dev/null || true
        [[ -n "${_RUNNER_WATCHDOG_PID:-}" ]] && zb_wait_gone "${_RUNNER_WATCHDOG_PID}" || true
        # Kill any orphaned children the watchdog left behind (the `sleep`).
        if [[ -n "$_wdg_orphans" ]]; then
            local _wc
            while IFS= read -r _wc; do
                [[ -n "$_wc" ]] && kill -KILL "$_wc" 2>/dev/null || true
            done <<< "$_wdg_orphans"
        fi
        # #1829: free live resources first, while the state file and the
        # process tree are still intact.
        _runner_dispatch_always_run
        # #1688: release the issue lock EXPLICITLY. Relying on process death is
        # not enough — a flock belongs to the open file description, which every
        # child inherits, so one lingering child would keep the issue locked
        # after this run is gone. Released after the always-run stages, which
        # still belong to this run.
        # ADR-005 §1: the cross-machine claim goes first — while this machine's
        # lock is still held, no run here can start on the issue and find it.
        zbuild_claim_release
        if declare -F zbuild_issue_lock_release >/dev/null 2>&1; then
            zbuild_issue_lock_release || true
        fi
        if declare -F zbuild_run_cap_release >/dev/null 2>&1; then
            zbuild_run_cap_release || true
        fi
        # ADR-021 §5 (#1944): capture the abort word BEFORE disarming the
        # sentinel — _zbuild_disarm_abort_sentinel clears both _ZB_ABORT_REASON
        # and the sentinel file. _RUNNER_ABORT_REASON is set by _runner_signal_trap
        # using first-wins semantics: if the watchdog wrote `timed_out` before the
        # signal fired, _runner_signal_trap's _zbuild_arm_abort_sentinel call saw it
        # and set _RUNNER_ABORT_REASON="timed_out". This survives the disarm.
        local _at_abort_word; _at_abort_word="${_RUNNER_ABORT_REASON:-}"
        # ADR-021 (Wave 15-B #684): the sentinel must be cleared on EVERY
        # exit path — clean end, normal failure, or abort — so a follow-on
        # zbuild invocation in the same state_dir never sees a stale
        # signal. Runs BEFORE the short-circuit because the
        # `_runner_ended=true` path is the common case (every successful
        # run hits it) and that path also needs the cleanup.
        _zbuild_disarm_abort_sentinel
        # Best-effort: drop THIS run's own lock siblings so a killed run does
        # not leave a stale .lock behind. flock releases on fd close at process
        # death regardless, but the on-disk lock FILE would otherwise linger;
        # this is belt-and-suspenders to the authoritative --no-resume startup
        # clear (the trap may be deferred behind a foreground `wait`, #run-hygiene).
        if [[ -n "${_runner_state_file:-}" ]]; then
            local _rd="${_runner_state_file%/*}"
            rm -f "$_runner_state_file.lock" "$_rd/events.jsonl.lock" 2>/dev/null || true
        fi
        # #2131: the normal path — pipeline.end and the always-run stages are
        # on disk; the sidecar renders them in its final PATCH, then goes.
        if [[ "$_runner_ended" == "true" ]]; then _runner_status_comment_reap; return 0; fi
        if [[ "${_at_abort_word:-}" == "timed_out" ]]; then
            if ! _set_pipeline_status "$_runner_state_file" "timed_out" 2>/dev/null; then
                eb_emit_event "pipeline.state.error" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" \
                    "reason=abort_trap_set_status_failed" 2>/dev/null || true
            fi
            eb_emit_event "pipeline.end" "status=timed_out" \
                "stage=${ZBUILD_CURRENT_STAGE:-}" \
                "limit_s=${_RUNNER_MAX_RUN_S:-}" \
                "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
            ( _render_pipeline_end "timed_out" ) || true
            _runner_status_comment_reap
            return 0
        fi
        # Clean teardown (signal/OOM) → interrupted; operator cancel → aborted handled elsewhere.
        # Fail-closed: if we cannot mark the pipeline interrupted, emit an error event so the
        # operator can detect the unrecorded abort (was: || true, which silently dropped failures).
        if ! _set_pipeline_status "$_runner_state_file" "interrupted" 2>/dev/null; then
            eb_emit_event "pipeline.state.error" \
                "run_id=$_runner_run_id" "issue=$_runner_issue" \
                "reason=abort_trap_set_status_failed" 2>/dev/null || true
        fi
        # #612: when the abort was caused by a signal, emit a distinguishable
        # `pipeline.aborted reason=<sigint|sigterm> status=interrupted` event so
        # the operator/postmortem can tell a Ctrl-C / kill from an OOM or fatal
        # stage rc. Always emit the legacy `pipeline.abort` too so existing
        # consumers don't break.
        # Wave 15-F (#686): reason carries the signal name (sigint|sigterm)
        # captured by _runner_signal_trap. Fall back to "sigint" for backward
        # compat if the marker is set but the reason was not recorded (a path
        # that should not occur but is cheap to guard).
        if [[ "${_RUNNER_SIGINT_RECEIVED:-0}" == "1" ]]; then
            eb_emit_event "pipeline.aborted" \
                "run_id=$_runner_run_id" "issue=$_runner_issue" \
                "reason=${_RUNNER_ABORT_REASON:-sigint}" "status=interrupted" 2>/dev/null || true
        fi
        # Fail-closed: if abort event cannot be emitted, that is still non-fatal for the trap
        # itself (the process is exiting), but we do not silently swallow the failure.
        if ! eb_emit_event "pipeline.abort" \
            "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null; then
            : # trap is exiting anyway; best-effort only
        fi
        # #525: terminal banner for the operator. Event already emitted above
        # so banner-render failure cannot lose the durable record. Reuses the
        # ✗ RED "aborted" rendering path (per ADR-015 §v5 amendment).
        # NB: do NOT redirect stderr away here — the banner writes to fd 2.
        # Wrap in a subshell so a non-zero rc inside doesn't abort the trap.
        ( _render_pipeline_end "aborted" ) || true
        # #2131: abnormal path — pipeline.aborted/pipeline.abort are on disk
        # now, so the sidecar's final render says why. Last, deliberately.
        _runner_status_comment_reap
    }
    return 0
}

# _runner_main_define_signal — defines the INT/TERM trap, when main reaches here.
_runner_main_define_signal() {
    # #612 / Wave 15-F (#686): INT/TERM trap — flag the signal cause then
    # exit. Setting the marker + reason before exit lets the EXIT trap emit
    # `pipeline.aborted reason=<sigint|sigterm>`; `exit 1` triggers
    # _runner_abort_trap (EXIT) which writes state + events. The signal is in
    # that reason, not in the exit status (#1850, ADR-054 §4 — it was 130/143).
    # ADR-021 (Wave 15-B #684): record the abort word in the cross-subshell
    # sentinel FIRST so any in-flight subshell (cycle iter, strategy fanout)
    # sees it via _zbuild_check_abort at its next boundary.
    _runner_signal_trap() {
        # ADR-054 §7 (#2493): a repeat signal is ignored, never handled inside
        # this handler (on bash 5.2 that broke this one off part-way).
        trap '' INT TERM
        local _sig="${1:-INT}" _word="sigint"
        [[ "$_sig" == "TERM" ]] && _word="sigterm"
        # #2589 (ADR-005): the stop was because GitHub rejected this run's login
        # (rsc_gh's marker; the status sidecar sends the TERM).
        [[ -f "${ZBUILD_STATE_DIR:-/nonexistent}/runtime/github-login-rejected" ]] && _word="github_login_rejected"
        _zbuild_arm_abort_sentinel "$_word"
        _RUNNER_SIGINT_RECEIVED=1
        # Wave 15-H (#688): flag-gated process-group signal forwarding. When
        # `set -m` is on (via ZBUILD_RUNNER_JOB_CONTROL=1 at startup), every
        # child of this shell — backgrounded OR foreground subshell — has its
        # own PGID == its PID, so `kill -- -PID` reaches the whole subtree.
        # We enumerate direct children via two complementary sources:
        #   1. `jobs -p` — backgrounded jobs known to bash
        #   2. `pgrep -P $$` — all direct children, including foreground
        #      subshells bash does NOT list in `jobs -p`
        # We TERM each PGID, then schedule a 1s-grace KILL backstop for any
        # child that traps and ignores TERM. Per-site kills (Wave 8 build
        # plugin, Wave 15-G router) remain as fallback — this is belt-and-
        # suspenders, not replacement.
        #
        # Known limitation: bash defers signal-trap delivery until the
        # current foreground command returns. With `set -m`, a foreground
        # plugin subshell is in its own PGID, so a kernel-pgrp TERM to the
        # runner does NOT reach it directly; the trap fires only after the
        # subshell returns naturally. This is acceptable because:
        #   (a) the flag is OPT-IN (default OFF, byte-identical to today);
        #   (b) the router's Wave 15-G PG-kill already handles the slow
        #       claude-spawning path (the realistic blocker);
        #   (c) plugin dispatch now runs in the background (ADR-054 §7), so
        #       the trap runs at once and plugin_stop_running stops the stage.
        if [[ "${ZBUILD_RUNNER_JOB_CONTROL:-0}" == "1" ]]; then
            local _child_pid _pgid _pgids_snapshot="" _self_pgid=""
            # Resolve the runner's own PGID so we never signal it (would
            # be suicide; the trap's `exit` below handles runner teardown).
            if command -v ps >/dev/null 2>&1; then
                _self_pgid="$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ' || true)"
            fi
            _w15h_collect_pgid() {
                # Resolve a child PID to its current PGID via `ps` (which
                # is reliable even when the PID is not the group leader)
                # and append it to the dedup snapshot. Falls back to the
                # PID itself when `ps` cannot resolve (e.g. child already
                # exited) — kill is best-effort 2>/dev/null anyway.
                local _pid="$1" _resolved=""
                [[ -z "$_pid" ]] && return 0
                # #2131: the status-comment sidecar is reaped by the EXIT
                # trap AFTER pipeline.aborted is on disk — not swept here,
                # where the 1s KILL backstop would cut its final render.
                [[ "$_pid" == "${_RUNNER_STATUS_COMMENT_PID:-}" ]] && return 0
                if command -v ps >/dev/null 2>&1; then
                    _resolved="$(ps -o pgid= -p "$_pid" 2>/dev/null | tr -d ' ' || true)"
                fi
                [[ -z "$_resolved" ]] && _resolved="$_pid"
                # Skip runner's own PGID — protects against self-signal
                # when a child's PGID resolved to the runner's group
                # (can happen when `set -m` was not effective for that
                # spawn site, e.g. a sync call that pre-dated the flag).
                [[ -n "$_self_pgid" && "$_resolved" == "$_self_pgid" ]] && return 0
                case " $_pgids_snapshot " in *" $_resolved "*) return 0;; esac
                _pgids_snapshot+="$_resolved "
            }
            # Source 1: bash-tracked background jobs.
            while IFS= read -r _child_pid; do
                _w15h_collect_pgid "$_child_pid"
            done < <(jobs -p 2>/dev/null)
            # Source 2: all direct children (catches foreground subshells
            # which bash does NOT list in `jobs -p`).
            if command -v pgrep >/dev/null 2>&1; then
                while IFS= read -r _child_pid; do
                    _w15h_collect_pgid "$_child_pid"
                done < <(pgrep -P $$ 2>/dev/null)
            fi
            # TERM each unique resolved PGID.
            for _pgid in $_pgids_snapshot; do
                kill -TERM -- "-$_pgid" 2>/dev/null || true
            done
            if [[ -n "$_pgids_snapshot" ]]; then
                ( zb_timer_wait 1 grace
                  local _pg
                  for _pg in $_pgids_snapshot; do
                      kill -KILL -- "-$_pg" 2>/dev/null || true
                  done
                ) &
                disown $! 2>/dev/null || true
            fi
        fi
        # ADR-021 §5 (#1944): read back the ACTUAL abort reason after arming —
        # if the watchdog wrote `timed_out` before this signal fired, first-wins
        # preserves it; _RUNNER_ABORT_REASON must carry that, not the signal word.
        _RUNNER_ABORT_REASON="$(_zbuild_abort_reason)"
        # Not a clean 0: the parent sees the run failed; why is in the events.
        exit 1
    }
    return 0
}
