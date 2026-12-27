#!/usr/bin/env bash
# core/pipeline/cycle-run.sh — running a loop: its entry point and body, a member's halt, the loop's end
# Part of: core/pipeline/cycle-orchestrator.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _cycle_member_halt_reason (#2187) ───────────────────────────────────────
# The member just dispatched declared a disposition whose action is to halt the
# run. Prints "<word>: <reason>" and returns 0; returns 1 otherwise. Decided from
# the WORD, never from an exit code. `unavailable`/`rate_limited` are not here:
# the dispatch boundary already ends those runs resumable.
_cycle_member_halt_reason() {
    local d="${_CYCLE_DISPATCH_DISPOSITION:-}"
    [[ -n "$d" ]] || return 1
    # A word off the list is a contract violation, read as a failing verdict
    # (verdict.sh) — not a halt decided here; the runner's announcement uses the
    # same guard (#1850 review).
    disposition_is_valid "$d" 2>/dev/null || return 1
    disposition_halts "$d" 2>/dev/null || return 1
    case "$(disposition_response "$d" 2>/dev/null)" in
        halt_misconfigured|halt_broken) ;;
        *) return 1 ;;
    esac
    printf '%s: %s' "$d" "${_CYCLE_DISPATCH_REASON:-no reason given}"
}

_cycle_handle_terminal() {
    local cycle_id="$1"
    # #1850 (ADR-054 §4): the reason every way out of the loop already set —
    # converged, max_iterations, blocked, cycle_abort, aborted, … — not a number
    # read back through a table. A way out that set none reports `error`.
    local reason="${_CYCLE_LAST_TERMINATED_REASON:-error}"
    if [[ -z "${_CYCLE_COMPLETE_EMITTED[$cycle_id]:-}" ]]; then
        eb_emit_event "cycle.complete" \
            "cycle_id=$cycle_id" "iter=${_CYCLE_LAST_ITERATIONS}" \
            "reason=$reason" 2>/dev/null || true
        _CYCLE_COMPLETE_EMITTED[$cycle_id]=1
    fi
    # Exit banner via registered hook — event emitted FIRST (durable above),
    # banner SECOND (best-effort). Idempotency guard: emit at most once per
    # cycle_orchestrator_run terminal fan-in. Reset by the next cycle
    # entry hook invocation.
    if [[ "${_CYCLE_EXIT_BANNER_EMITTED:-0}" != "1" ]]; then
        if declare -F cycle_exit_hook >/dev/null 2>&1; then
            cycle_exit_hook "$cycle_id" "$reason" \
                "${_CYCLE_LAST_ITERATIONS:-0}" "${_CYCLE_MAX_ITER:-0}" || true
        fi
        _CYCLE_EXIT_BANNER_EMITTED=1
    fi
}

# The reason a loop records for a recorded abort: a signal reads `aborted`
# (what cycle.complete always said for Ctrl-C / kill); any other word is itself
# the reason (cycle_abort, llm_unavailable, llm_rate_limited, scope_too_large).
_cycle_abort_reason_word() {
    local w; w="$(_zbuild_abort_reason)"
    case "$w" in
        ""|sigint|sigterm) printf 'aborted' ;;
        *) printf '%s' "$w" ;;
    esac
}

# ─── cycle_orchestrator_run <cycle_id> <state_dir> <state_file> ──────────────
# Returns 0 when the loop converged, else 1 (#1850, ADR-054 §4). How it ended is
# in words: _CYCLE_LAST_OUTCOME — converged | unconverged (out of rounds, the
# run may carry on, what still waits in _CYCLE_LAST_WAITS) | interrupted (it
# could not go on: config, scope) | failed (it must not go on: a member that
# stops the run, records that cannot be read) |
# aborted (an abort word is recorded, ADR-021) — and _CYCLE_LAST_TERMINATED_REASON.
# #2325: the outermost loop's round (ZBUILD_OUTER_ROUND) is cleared on EVERY way
# out, not only the normal end, so no stage after the loop sees a stale round.
# Called without `||` (bash ignores errexit inside a function called from an
# `||` or `if` list): errexit is saved, the body runs, errexit is restored. The
# body runs with `set +e` itself, so this changes nothing about how it runs.
cycle_orchestrator_run() {
    local _cor_had_e=0 _cor_rc=0
    [[ $- == *e* ]] && _cor_had_e=1
    set +e
    _CYCLE_LAST_OUTCOME=""; _CYCLE_LAST_MEMBER_HALT=""
    _cycle_orchestrator_run_body "$@"
    _cor_rc=$?
    # A way out that named no outcome is read from its rc: success converged,
    # anything else could not go on.
    if [[ -z "$_CYCLE_LAST_OUTCOME" ]]; then
        if [[ $_cor_rc -eq 0 ]]; then _CYCLE_LAST_OUTCOME="converged"
        else _CYCLE_LAST_OUTCOME="interrupted"; fi
    fi
    [[ "${_CYCLE_NEST_DEPTH:-0}" -eq 0 ]] && unset ZBUILD_OUTER_ROUND
    [[ $_cor_had_e -eq 1 ]] && set -e
    [[ "$_CYCLE_LAST_OUTCOME" == "converged" ]]
}

_cycle_orchestrator_run_body() {
    local cycle_id="$1" state_dir="$2" state_file="$3"
    # Capture caller's errexit FIRST — orchestrator runs with set +e internally
    # so a stage failure doesn't yank the rug out from a set-e-active caller.
    # Restored before every return path via the { ...; return N; } idiom.
    local _ORCH_HAD_E=0; case $- in *e*) _ORCH_HAD_E=1 ;; esac
    set +e
    if [[ -z "$cycle_id" || -z "$state_dir" || -z "$state_file" ]]; then
        error "cycle_orchestrator_run: cycle_id, state_dir, state_file required"
        _CYCLE_LAST_TERMINATED_REASON="config_invalid"; _CYCLE_LAST_OUTCOME="interrupted"
        { [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
    fi

    # ADR-021 G2/G3 cross-iteration persistence (#844): capture the outer cycle's
    # ID before overwriting so we can detect nested re-entry below.
    local _parent_cid="${_CYCLE_TRAP_CYCLE_ID:-}"
    _CYCLE_TRAP_CYCLE_ID="$cycle_id"
    _CYCLE_TRAP_ITER=0
    _CYCLE_LAST_TERMINATED_REASON=""
    _CYCLE_LAST_ITERATIONS=0
    # Audit D: the members whose last dispatch broke, the whole run's: an inner
    # loop starting again in the next outer round keeps them (lenses on D-1).
    [[ -z "$_parent_cid" ]] && _CYCLE_BROKE_LAST=""
    # #524: reset exit-banner idempotency flag for this cycle run.
    _CYCLE_EXIT_BANNER_EMITTED=0
    _CYCLE_COMPLETE_EMITTED[$cycle_id]=""
    _CYCLE_ITER_START_MS=()
    # #833: reset per-iter cycle-banner seq counters for this run.
    _CYCLE_IO_SEQ=()
    # ADR-021 G2 (#810): reset baseline — may be overwritten immediately below
    # if this is a nested re-entry (same cycle_id dispatched by outer iteration).
    _CYCLE_TIMEOUT_RUN=()
    # ADR-021 G3 (#812): per-member max_turns base. Same lifecycle.
    _CYCLE_TURNS_BASE=()
    # ADR-021 G2/G3 cross-iteration persistence (#844): nested re-entry restores
    # accumulated counters so G2/G3 thresholds carry across outer-cycle iters.
    # Top-level entry clears stale persist state to prevent cross-run bleed.
    if [[ -n "$_parent_cid" && "$_parent_cid" != "$cycle_id" ]]; then
        local _pk _pfx="${cycle_id}:"
        for _pk in "${!_CYCLE_TIMEOUT_RUN_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && \
                _CYCLE_TIMEOUT_RUN["${_pk#"$_pfx"}"]="${_CYCLE_TIMEOUT_RUN_PERSIST[$_pk]}"
        done
        for _pk in "${!_CYCLE_TURNS_BASE_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && \
                _CYCLE_TURNS_BASE["${_pk#"$_pfx"}"]="${_CYCLE_TURNS_BASE_PERSIST[$_pk]}"
        done
    else
        local _pk _pfx="${cycle_id}:"
        for _pk in "${!_CYCLE_TIMEOUT_RUN_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && unset "_CYCLE_TIMEOUT_RUN_PERSIST[$_pk]"
        done
        for _pk in "${!_CYCLE_TURNS_BASE_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && unset "_CYCLE_TURNS_BASE_PERSIST[$_pk]"
        done
    fi
    if ! _cycle_load_template "$cycle_id"; then
        _CYCLE_LAST_TERMINATED_REASON="config_invalid"; _CYCLE_LAST_OUTCOME="interrupted"
        { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
    fi

    local history_file="$state_dir/cycle-${cycle_id}-history.jsonl"
    _CYCLE_LAST_HISTORY_FILE="$history_file"
    _CYCLE_TRAP_HISTORY_FILE="$history_file"
    : > "$history_file" 2>/dev/null || true

    _cycle_state_init "$state_file" "$cycle_id" "$history_file" "$_CYCLE_MAX_ITER" || {
        error "cycle_orchestrator_run: state init failed for $cycle_id"
        _CYCLE_LAST_TERMINATED_REASON="error"; _CYCLE_LAST_OUTCOME="interrupted"
        { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
    }

    # ADR-021 §6.6 / #1805 (SPEC-7): on resume (_ZBUILD_RESUME_ACTIVE=true),
    # read the persisted current_iter so the cycle restarts the interrupted
    # iteration. Consume the flag immediately so nested cycles and subsequent
    # re-entries always start at 1. On a fresh run or nested-loop re-entry,
    # always start at 1 so inner cycles reset correctly on each outer iteration.
    # _is_resume tracks whether THIS cycle entry is a resume (for DSCMBR-1 guard
    # below); it is NOT cleared by the flag consumption so the first-iter guard
    # can use it even after _ZBUILD_RESUME_ACTIVE=false is consumed.
    local _start_iter
    local _is_resume=false
    if [[ "${_ZBUILD_RESUME_ACTIVE:-false}" == "true" ]]; then
        _is_resume=true
        local _persisted_iter
        # Use jq --arg to pass cycle_id safely (matches the write path's --arg id,
        # so dots or other special chars in cycle_id resolve to the same key).
        _persisted_iter="$(jq -r --arg id "$cycle_id" \
            '.cycle_iterations[$id].current_iter // 0' \
            "$state_file" 2>/dev/null || echo 0)"
        [[ "$_persisted_iter" =~ ^[0-9]+$ ]] || _persisted_iter=0
        # Consume the flag: nested cycles and subsequent re-entries start at 1.
        _ZBUILD_RESUME_ACTIVE=false
        # Start at the persisted iter (re-run the interrupted iteration); fall
        # back to 1 when no iteration has been recorded yet.
        _start_iter=$(( _persisted_iter > 0 ? _persisted_iter : 1 ))
        # Red-team guard: a corrupt persisted iter > _CYCLE_MAX_ITER would cause
        # the loop to execute zero times and fall through to unconverged. Cap so
        # resume always runs at least one iteration (#1805).
        (( _CYCLE_MAX_ITER > 0 && _start_iter > _CYCLE_MAX_ITER )) \
            && _start_iter=$_CYCLE_MAX_ITER
    else
        _start_iter=1
    fi
    # DSFSTG-1 (#1805): --from-stage names this cycle — its round 1 (a
    # --from-stage run never restores a round) starts with its first member,
    # which emits stage.start. A separate flag, so _is_resume stays false: the
    # DSCMBR-1 skip guard must not run for from-stage. Consumed here, so later
    # rounds and other cycles are not affected.
    local _from_stage_cycle_start=false
    if [[ -n "${_ZBUILD_FROM_STAGE_TARGET:-}" && "$_ZBUILD_FROM_STAGE_TARGET" == "$cycle_id" ]]; then
        _from_stage_cycle_start=true
        export _ZBUILD_FROM_STAGE_TARGET=""
    fi

    _cycle_install_traps

    eb_emit_event "cycle.start" \
        "cycle_id=$cycle_id" "iter=$_start_iter" \
        "max=$_CYCLE_MAX_ITER" \
        "stages=${_CYCLE_STAGES[*]}" 2>/dev/null || true

    # Audit C1 (ADR-077): the loop's leaf stages, what its records may wait on.
    local -a _lw_leaves=(); _tpl_flow_leaves_v _lw_leaves "$cycle_id"
    (( ${#_lw_leaves[@]} )) || _lw_leaves=("${_CYCLE_STAGES[@]}")
    _CYCLE_LAST_WAITS=""

    local iter
    for (( iter=_start_iter; iter <= _CYCLE_MAX_ITER; iter++ )); do
        _CYCLE_TRAP_ITER="$iter"
        _CYCLE_LAST_ITERATIONS="$iter"

        # #682: 2 blank lines BEFORE each iter separator (inter-iter gap),
        # except before the very first iter where 1 blank is enough — the
        # divider function already prints its own leading `\n`, so emit ONE
        # extra blank here for iter>=2 (giving the operator a clear visual
        # break between iters distinct from within-iter stage gaps).
        if [[ "$iter" -ge 2 ]]; then
            printf '\n' >&2 2>/dev/null || true
        fi
        # #524 iter-begin hook — operator-visible iter divider. Runner registers
        # `cycle_iter_begin_hook` to call _render_cycle_iter_divider. Best-effort
        # (never aborts cycle on hook failure). Records wall clock for elapsed.
        if declare -F cycle_iter_begin_hook >/dev/null 2>&1; then
            # Don't redirect stderr here — the hook's renderer writes to fd 2
            # by design (operator chrome). Helper-internal redirects already
            # handle broken-fd tolerance. `|| true` keeps a hook failure from
            # aborting the cycle.
            cycle_iter_begin_hook "$cycle_id" "$iter" "$_CYCLE_MAX_ITER" || true
        fi

        # #833: cycle INPUT banner — digest of feedback edges consumed this
        # iter. Build the digest into a var FIRST (command-sub in a var is
        # fine — it's pure), then call stage_io_begin DIRECTLY so its
        # assoc-array seq-reservation side effects persist (we read the
        # reserved seq from _STAGE_IO_LAST_SEQ, the capture_stage_io idiom).
        # kind=cycle forces dests=stdout-only (fd-2) inside stage_io_begin.
        if declare -F stage_io_begin >/dev/null 2>&1; then
            local _cycle_in_digest
            _cycle_in_digest="$(_cycle_render_feedback_digest "$iter" "$state_dir")"
            # Suppress ONLY stdout: stage_io_begin prints the reserved seq on
            # fd 1 (read here from _STAGE_IO_LAST_SEQ), which must NOT leak into
            # the runner stream. Do NOT redirect fd 2 — the banner writes to
            # ${ZBUILD_STAGE_IO_FD:-2}, and a `2>&1` here would swallow it into
            # /dev/null in production (ZBUILD_STAGE_IO_FD unset → fd 2),
            # defeating the entire operator-visible banner (#833 / PR #1039).
            stage_io_begin --kind cycle --stage "$cycle_id" --seq-label "$iter" \
                --input "$_cycle_in_digest" >/dev/null || true
            _CYCLE_IO_SEQ[$iter]="${_STAGE_IO_LAST_SEQ:-}"
        fi

        # ADR-021 (Wave 15-B #684) pre-flight: check the sentinel before
        # starting each new cycle iteration so a SIGINT between iterations
        # is honored at the iter boundary (not buried until the next stage
        # boundary inside _cycle_iter_dispatch).
        if ! _zbuild_check_abort; then
            _CYCLE_LAST_TERMINATED_REASON="$(_cycle_abort_reason_word)"; _CYCLE_LAST_OUTCOME="aborted"
            _cycle_clear_traps
            { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
        fi

        # Persist current_iter=N before dispatch so an interruption mid-iter leaves
        # the state recording the interrupted iteration number, not the last completed
        # one. The end-of-iter write (_cycle_state_write_iter_atomic) also updates
        # current_iter; this start write is what makes the resume formula correct for
        # a run interrupted before the first iter completes (#1805, correctness).
        _cycle_state_write_iter_start "$state_file" "$cycle_id" "$iter" \
            || warn "cycle-orchestrator: failed to write iter-start state for cycle=$cycle_id iter=$iter (a resume may start at the wrong iteration)"

        # Dispatch the cycle's stages in order.
        # DSCMBR-1 (#1805): signal resume_first_iter for the first resumed iteration
        # so _cycle_iter_dispatch skips members already complete in persisted state.
        # Use _is_resume (not _start_iter > 1) so iter=1 interruptions are also
        # covered — _start_iter can be 1 when interrupted before any iter completed.
        local _cid_resume_first_iter=false
        if [[ "$_is_resume" == "true" && "$iter" -eq "$_start_iter" ]]; then
            _cid_resume_first_iter=true
        fi
        # DSFSTG-1 (#1805): when --from-stage targets this cycle, signal the first
        # iteration to emit stage.start for its first member (no skip guard runs).
        # Consumed after first iter so subsequent iters are not affected.
        local _cid_from_stage_start=false
        if [[ "$_from_stage_cycle_start" == "true" && "$iter" -eq "$_start_iter" ]]; then
            _cid_from_stage_start=true
            _from_stage_cycle_start=false
        fi
        set +e
        _cycle_iter_dispatch "$iter" "$state_file" "$_cid_resume_first_iter" "$_cid_from_stage_start"
        local _iter_rc=$?
        [[ $_ORCH_HAD_E -eq 1 ]] && set -e
        # The round stopped before every member ran (#1850: the word, not an rc).
        #   failed      — ADR-027 blocking member: the runner
        #                 emits pipeline.end status=failed. Reason already set.
        #   aborted     — ADR-021: an abort word is recorded (a signal, a
        #                 cycle_abort from a nested loop, an unavailable model).
        #                 Never collapsed into config_invalid (#1860, #2111).
        #   interrupted — a nested loop that is blocked (#2271): structural, so
        #                 going round would only repeat it. Its reason is kept.
        #   error       — anything else (no dispatch hook, …).
        if [[ $_iter_rc -ne 0 ]]; then
            case "${_CYCLE_ITER_OUTCOME:-error}" in
                failed)      _CYCLE_LAST_OUTCOME="failed" ;;
                aborted)     _CYCLE_LAST_OUTCOME="aborted"
                             [[ "${_CYCLE_LAST_TERMINATED_REASON:-}" == cycle_abort ]] \
                                 || _CYCLE_LAST_TERMINATED_REASON="$(_cycle_abort_reason_word)" ;;
                interrupted) _CYCLE_LAST_OUTCOME="interrupted"
                             _CYCLE_LAST_TERMINATED_REASON="${_CYCLE_LAST_TERMINATED_REASON:-blocked}" ;;
                *)           _CYCLE_LAST_OUTCOME="interrupted"
                             # #1208: the ADR-021 G2 abandon was removed, so this
                             # path is the only writer of the reason here.
                             _CYCLE_LAST_TERMINATED_REASON="error" ;;
            esac
            _cycle_clear_traps
            _CYCLE_TRAP_CYCLE_ID=''
            return 1
        fi
        # Re-install (defensive — _cycle_iter_dispatch re-installs inside the
        # per-stage loop but a stage might have left them cleared on the path
        # out).
        _cycle_install_traps

        local verdicts_blob="$_CYCLE_LAST_VERDICTS_BLOB"
        local failure_count="$_CYCLE_LAST_FAILURE_COUNT"
        # Audit C1 (ADR-077; decided with the user 2026-12-12): the loop ends
        # when nothing open waits on a stage in it — read from the records
        # (zb_loop_waits_v), never from a verdict or a stage's own words. The
        # history row says which: done, or waiting.
        local h_verdict="waiting" h_status="complete" converged=1 _lw_ok=1
        _CYCLE_LAST_WAITS_WHY=""
        if ! zb_loop_waits_v _CYCLE_LAST_WAITS "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "$state_dir" ${_lw_leaves[@]+"${_lw_leaves[@]}"}; then
            _lw_ok=0; h_verdict="unreadable"
            _CYCLE_LAST_WAITS_WHY="${_ZB_LOOP_WAITS_WHY:-the records cannot be read}"
        else
            # A member that broke this round waits on itself: the round is not done.
            local _bk; for _bk in ${_CYCLE_ROUND_BROKE:-}; do _CYCLE_LAST_WAITS+="${_CYCLE_LAST_WAITS:+$'\n'}broke:$_bk $_bk"; done
            [[ -n "$_CYCLE_LAST_WAITS" ]] || { converged=0; h_verdict="done"; }
        fi
        # Record the history row FIRST — termination checks need durable data.
        _cycle_record_iter_outcome "$history_file" "$iter" \
            "$h_verdict" "$h_status" "$failure_count" || true
        # Decide overall status for the SINGLE atomic write (ADR-021: never
        # split state writes within an iter boundary).
        local overall_status="in_progress"
        local term_outcome=""
        if [[ -n "${_CYCLE_STOP_RUN_MEMBER:-}" ]]; then
            _CYCLE_LAST_TERMINATED_REASON="out_of_tries:$_CYCLE_STOP_RUN_MEMBER"
            # #2611 (ADR-064 §3): a member that stopped the run with its own
            # reason is named with it; only a member out of its tries is that.
            if [[ -n "${_CYCLE_STOP_RUN_REASON:-}" ]]; then
                _runner_stage_stop_word_v _CYCLE_LAST_TERMINATED_REASON "$_CYCLE_STOP_RUN_MEMBER" "$_CYCLE_STOP_RUN_REASON"
            fi
            [[ -z "${_CYCLE_STOP_RUN_END:-}" ]] || _CYCLE_LAST_TERMINATED_REASON="$_CYCLE_STOP_RUN_END"   # audit C2
            overall_status="stopped_on_fail"; term_outcome="failed"
            _cycle_emit "cycle.run.stopped_on_fail" "iter=$iter" \
                "stage=$_CYCLE_STOP_RUN_MEMBER" "reason=member_failed" 2>/dev/null || true
        elif [[ "$_lw_ok" -eq 0 ]]; then
            # The records cannot be read: never taken as nothing waiting.
            _CYCLE_LAST_TERMINATED_REASON="records_unreadable: $_CYCLE_LAST_WAITS_WHY"
            overall_status="records_unreadable"; term_outcome="failed"
        elif [[ "$converged" -eq 0 ]]; then
            _CYCLE_LAST_TERMINATED_REASON="converged"
            overall_status="complete"; term_outcome="converged"
        elif (( ${_CYCLE_ROUND_RAN:-0} && ! ${_CYCLE_ROUND_MOVED:-1} )); then
            # ADR-021 §4 §5: no member that ran this round made progress, so the
            # next round would run on the same input: the loop stops, saying so.
            _CYCLE_LAST_TERMINATED_REASON="no_progress"
            overall_status="max_iterations"; term_outcome="unconverged"
        elif _cycle_check_max_iterations "$iter" "$_CYCLE_MAX_ITER"; then
            # Out of rounds with something still waiting: unconverged, naming
            # what waits (_CYCLE_LAST_WAITS); on_max is honoured by the runner.
            # #2640: the last round ended on a member one it requires held back.
            if [[ -n "${_CYCLE_ITER_NOT_RUN:-}" ]]; then
                _CYCLE_LAST_TERMINATED_REASON="not_run:${_CYCLE_ITER_NOT_RUN}"
                overall_status="max_iterations"; term_outcome="failed"
            else
                _CYCLE_LAST_TERMINATED_REASON="max_iterations"
                overall_status="max_iterations"; term_outcome="unconverged"
            fi
        fi
        # Single atomic state write per iter boundary.
        _cycle_state_write_iter_atomic "$state_file" "$cycle_id" "$iter" \
            "$h_verdict" "$h_status" "$failure_count" "$overall_status" || true

        # #1243/#1254: multi-axis health — code-change PROGRESS (this iter's
        # applied diff) combined with the DEFECT count into a single durable
        # SCORE. #1254 finished the rename: the misleading single-axis `velocity`
        # attribute is gone (no consumer read it); `progress`/`score` are the
        # multi-axis fields and the human-readable OUTPUT banner below shows the
        # calculation.
        local _ci_files _ci_add _ci_del
        read -r _ci_files _ci_add _ci_del <<< "$(_cycle_read_progress "$verdicts_blob")"
        local _ci_progress=$(( _ci_add + _ci_del ))
        local _ci_score=$(( _ci_progress - failure_count ))
        eb_emit_event "cycle.iteration.complete" \
            "cycle_id=$cycle_id" "iter=$iter" "verdict=$h_verdict" \
            "failure_count=$failure_count" \
            "progress=$_ci_progress" \
            "score=$_ci_score" 2>/dev/null || true

        # #524 iter-complete hook — operator-visible iter trailer. Event emit
        # is durable above; the hook is best-effort (silent-failure mitigation
        # #1: event FIRST, banner SECOND). Runner registers this to call
        # _render_cycle_iter_complete with verdict / score / fc / elapsed.
        if declare -F cycle_iter_complete_hook >/dev/null 2>&1; then
            cycle_iter_complete_hook "$cycle_id" "$iter" "$h_verdict" \
                "$_ci_score" "$failure_count" || true
        fi

        # #833: cycle OUTPUT banner — termination-predicate eval + health score.
        # Event-FIRST (cycle.iteration.complete above), banner-SECOND ordering
        # is preserved. Pairs with the INPUT banner via _CYCLE_IO_SEQ[$iter].
        # kind=cycle keeps it fd-2 / stdout-only.
        if [[ -n "${_CYCLE_IO_SEQ[$iter]:-}" ]] && declare -F stage_io_end >/dev/null 2>&1; then
            local _cycle_out_body
            # #1243/#1241: plumb state_dir so the banner can compute the
            # multi-axis health score (artifacts/build-output.json) and name
            # the failing gate(s).
            _cycle_out_body="$(_cycle_render_predicate_result "$iter" "$state_dir")"
            # Suppress stdout only (stage_io_end prints nothing useful on fd 1);
            # do NOT redirect fd 2 — a `2>&1` here would swallow the OUTPUT
            # banner into /dev/null in production (#833 / PR #1039).
            stage_io_end --stage "$cycle_id" --kind cycle --seq "${_CYCLE_IO_SEQ[$iter]}" \
                --output "$_cycle_out_body" >/dev/null || true
        fi

        if [[ -n "$term_outcome" ]]; then
            # #524 Pin 8: route ALL terminal paths through
            # _cycle_handle_terminal — single fan-in for cycle.complete
            # event + operator exit banner. The blocked diagnostic (cycle.blocked)
            # stays inline since it carries termination-specific evidence the
            # central helper doesn't know about.
            # `unconverged` means only out of rounds with something still
            # waiting (reason max_iterations, the waits in _CYCLE_LAST_WAITS).
            _cycle_handle_terminal "$cycle_id" "$state_file"
            _cycle_clear_traps
            # The wrapper returns 0 or 1 from the outcome; a test here would trip
            # the errexit just restored.
            _CYCLE_LAST_OUTCOME="$term_outcome"
            { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 0; }
        fi

        # Not terminating — wire feedback for next iter.
        if ! _cycle_apply_feedback "$(( iter + 1 ))" "$state_dir"; then
            # An infrastructure failure, not an abort: no abort word exists, so
            # the reason is `error` (#1850 review — it said `aborted`).
            _CYCLE_LAST_TERMINATED_REASON="error"
            _cycle_state_write_iter_atomic "$state_file" "$cycle_id" "$iter" \
                "$h_verdict" "$h_status" "$failure_count" "aborted" || true
            # #524 Pin 8: route through central helper (emits cycle.complete
            # + exit banner) with reason=error.
            _cycle_handle_terminal "$cycle_id" "$state_file"
            _cycle_clear_traps
            _CYCLE_LAST_OUTCOME="interrupted"
            { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
        fi
    done

    # Loop fell through without hitting max_iterations in the body — defensive
    _CYCLE_LAST_TERMINATED_REASON="max_iterations"; _CYCLE_LAST_OUTCOME="unconverged"
    _cycle_clear_traps
    { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
}
