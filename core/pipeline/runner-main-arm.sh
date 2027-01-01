#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh
# core/pipeline/runner-main-arm.sh — runner main's steps, each a function of its own (#2743,
# ADR-065 §6). They run in main's scope and use its locals. Each returns 0
# and is called bare, so errexit acts inside it as it did inline; what main
# does next is in _rn_next. Sourced library: do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # main's locals, set and read across its steps

# _runner_main_arm — the traps set, the watchdog armed, --from-stage and the dispatch shape.
_runner_main_arm() {
    # The runner's own stderr, for the abort trap (_runner_restore_stderr).
    exec {_RUNNER_ERR_FD}>&2
    trap '_runner_abort_trap' EXIT
    # Wave 15-F (#686): TERM is now trapped with the same semantics as INT
    # (additive parity — SIGINT path is unchanged). The pre-15-F default
    # disposition for TERM (`kill mid-run emits pipeline.abort`) is preserved
    # by the EXIT trap, which still emits `pipeline.abort` after recording
    # `pipeline.aborted reason=sigterm`.
    trap '_runner_signal_trap INT' INT
    trap '_runner_signal_trap TERM' TERM

    # Detect platforms (writes state/platforms.json; returns "generic" if none found)
    _DETECTED_PLATFORMS=()
    while IFS= read -r p; do
        [[ -n "$p" ]] && _DETECTED_PLATFORMS+=("$p")
    done < <(detect_platforms "$PWD" "$state_dir" 2>/dev/null)
    [[ ${#_DETECTED_PLATFORMS[@]} -eq 0 ]] && _DETECTED_PLATFORMS=("generic")

    if $resume_mode; then
        # ADR-021 (Wave 15-E #685): defensive sentinel cleanup at resume entry.
        # The normal SIGINT path's EXIT trap already disarms the sentinel
        # in `_runner_abort_trap`, but a hard kill (-9), host crash, or any
        # path that skipped the EXIT trap can leave a stale .abort.signal.
        # Without this disarm the first `_zbuild_check_abort` pre-flight in
        # the dispatch loop would observe the stale sentinel and abort the
        # resumed run immediately. Resume must always start from a clean
        # signal channel.
        _zbuild_disarm_abort_sentinel
        # ADR-021 §6.6 (#1805): restore completed-stage artifacts from the git
        # state branch before the dispatch loop, so complete stages have their
        # primary artifacts available. A still-absent artifact causes exit 1 at
        # the dispatch loop's stale-artifact check.
        _runner_resume_rehydrate "$_runner_issue" "$state_dir" "$_runner_run_id"
        # ADR-021 §6.6 (#1805): signal to cycle orchestrators that this is a
        # resume so they restore iteration count from state (SPEC-7).
        export _ZBUILD_RESUME_ACTIVE=true
        eb_emit_event "pipeline.resume" "run_id=$_runner_run_id" "issue=$_runner_issue"
        info "Pipeline resuming — run_id=$_runner_run_id issue=${issue:-} goal=${goal:-} template=$template"
        if [[ -n "$from_stage" ]]; then
            warn "Skipping ahead to stage '$from_stage' as requested (--from-stage)"
            eb_emit_event "pipeline.skip_to_stage" "stage=$from_stage" "run_id=$_runner_run_id"
            # #1805 (ADR-021): every cycle a --from-stage run enters starts fresh
            # at round 1, so the persisted round count is not restored.
            export _ZBUILD_RESUME_ACTIVE=false
        fi
    else
        # #1791: the engine sha rides on pipeline.start and the banner so an
        # operator can answer "which engine graded this?" without archaeology.
        _eng_sha="${_RUNNER_ENGINE_SHA:-$(_runner_engine_sha)}"
        _eng_br="${_RUNNER_ENGINE_BRANCH:-$(_runner_engine_branch)}"
        eb_emit_event "pipeline.start" "run_id=$_runner_run_id" "issue=$_runner_issue" \
            "engine_sha=$_eng_sha" "engine_branch=$_eng_br"
        info "Pipeline started — run_id=$_runner_run_id issue=${issue:-} goal=${goal:-} template=$template engine=${_eng_sha:0:7}(${_eng_br})"
    fi

    # ── ADR-021 §5 (#1944): arm the run-level watchdog ─────────────────────
    # The watchdog is a background subshell that waits out the resolved limit
    # on the engine's one timer (zb_timer_wait, named `run`; ADR-012 §3),
    # then writes `timed_out` to the abort sentinel and sends SIGTERM to the
    # runner and every process the runner started. The EXIT trap kills the
    # watchdog on clean exit.
    #
    # #2563 (ADR-021 §5): never the runner's process group. When the runner is
    # not a group leader, that group holds whatever started it — a `timeout`
    # wrapper, a CI step's shell — and a TERM to it ended the caller (Ubuntu
    # 26.04's `timeout` dies on it, 143) or the caller's whole test.
    # First-wins: the sentinel write happens BEFORE the signal, so if the
    # runner's SIGTERM trap calls _zbuild_arm_abort_sentinel "sigterm", ADR-021
    # first-wins preserves `timed_out` over that later write.
    _RUNNER_SELF_PID="$$"
    (
        # Ignore SIGTERM so the watchdog survives its own PG-wide TERM and
        # can escalate to KILL after the grace period. The runner's EXIT trap
        # uses SIGKILL (not TERM) to disarm this watchdog on clean exit.
        trap '' TERM
        # Close the saved-stderr fd so the orphaned `sleep` child (if the
        # watchdog is SIGKILL'd before `sleep` returns) cannot hold the pipe
        # write end open and block a `$(...)` caller forever (#1944 Bug A).
        # Must be INSIDE the body — at the boundary the parent-side close
        # prevents _runner_restore_stderr from pointing stderr at the right
        # destination, which breaks always-run dispatch on SPEC-5 exit paths.
        exec {_RUNNER_ERR_FD}>&- || true
        _wdg_lim="${_RUNNER_MAX_RUN_S}"
        _wdg_runner_pid="${_RUNNER_SELF_PID}"
        zb_timer_wait "$_wdg_lim" run || exit 0
        # Arm the sentinel BEFORE signalling so first-wins preserves timed_out.
        _zbuild_arm_abort_sentinel timed_out 2>/dev/null || true
        _wdg_self="${BASHPID}"
        # #2563: the runner's tree — the runner and every process under it, by
        # parent, listed whole BEFORE any signal (a stage shell that dies on
        # TERM would otherwise orphan its children before the walk reached
        # them) and without this watchdog's own subtree (_lc_tree, as
        # plugin_stop_running reads it).
        _wdg_list() {
            local _all _p _skip=" " _c
            _all="$(_lc_tree "$_wdg_runner_pid" 2>/dev/null)"
            for _c in $(_lc_tree "$_wdg_self" 2>/dev/null); do _skip+="$_c "; done
            for _p in $_all; do [[ "$_skip" == *" $_p "* ]] || printf '%s ' "$_p"; done
        }
        # One kill for the runner and all it started: its trap runs at once,
        # not after the stage it waits on has already died and been read as an
        # error. With no pgrep the tree cannot be listed; then the runner's own
        # group, when it leads one (it holds nothing but what it started).
        _wdg_pids="$(_wdg_list)"
        if command -v pgrep >/dev/null 2>&1 || ! kill -0 -- "-${_wdg_runner_pid}" 2>/dev/null; then
            # shellcheck disable=SC2086  # a list of pids
            kill -TERM ${_wdg_pids:-$_wdg_runner_pid} 2>/dev/null || true
        else
            kill -TERM -- "-${_wdg_runner_pid}" 2>/dev/null || true
        fi
        zb_timer_wait 10 grace || exit 0
        # KILL escalation: only what the runner started (not the runner
        # itself), so the runner's deferred SIGTERM trap fires after the stage
        # is killed and the runner exits cleanly with rc=1, not rc=137 — a KILL
        # to the runner would stop its EXIT trap writing the timed_out state and
        # dispatching the always-run stages.
        for _wdg_child in $(_wdg_list); do
            [[ "$_wdg_child" == "$_wdg_runner_pid" ]] && continue
            kill -KILL "$_wdg_child" 2>/dev/null || true
        done
    ) >/dev/null 2>&1 &
    _RUNNER_WATCHDOG_PID=$!

    # ── ADR-015 stage-io stdout channel ─────────────────────────────────────
    # Allocate a dedicated fd that survives plugin-side `2>/dev/null`
    # suppression. Plugins (intake, plan, etc.) call route_to_model or
    # run_captured_command with `2>/dev/null` to silence command noise; if the
    # stage-io banner were on fd 2 it would be silenced too. We open fd 3 to
    # the runner's stderr here, export ZBUILD_STAGE_IO_FD=3, and the
    # _stage_io_to_stdout renderer writes to that fd. The orch local engine's
    # `bash work-unit.sh > stdout 2> stderr` spawn touches only fd 1 and 2,
    # so fd 3 is inherited untouched by every plugin process.
    exec 3>&2
    export ZBUILD_STAGE_IO_FD=3

    # ── Determine skip-ahead point when --from-stage is set ───────────────────
    skip_until_stage=""
    [[ -n "$from_stage" ]] && skip_until_stage="$from_stage"

    # ADR-021 §6.6 (#1805): when --from-stage is active, verify every stage
    # before the target has a restorable artifact before the dispatch loop runs.
    if [[ -n "$from_stage" ]]; then
        if ! _runner_from_stage_preflight "$_runner_issue" "active_stages" "$from_stage" "$state_dir" "$plugins_root"; then
            _rn_next="return:1"; return 0
        fi
    fi

    # ADR-021 (#512 + #511 F2): cycle-aware dispatch.
    # #511 Pin 4 — detect-and-enable with env override:
    #   ZBUILD_CYCLES_ENABLED=0  → disabled (force off, even if template asks)
    #   ZBUILD_CYCLES_ENABLED=1  → enabled (force on; explicit opt-in)
    #   unset + template has cycles[] → enabled (auto)
    #   else                       → disabled (no cycles in template anyway)
    # When auto-enabled, emit `cycle.auto_enabled` for observability.
    # When env=0 AND template has cycles, emit `cycle.disabled reason=env_override`
    # PLUS a stderr banner BEFORE the linear path runs (silent-failure #3).
    _template_has_cycle=0
    if [[ ${#_TPL_DISPATCH_UNITS[@]} -gt 0 ]]; then
        for _u in "${_TPL_DISPATCH_UNITS[@]}"; do
            [[ "$_u" == cycle:* ]] && _template_has_cycle=1 && break
        done
    fi
    _cycles_enabled_raw="${ZBUILD_CYCLES_ENABLED:-}"
    _has_cycle_unit=0
    case "$_cycles_enabled_raw" in
        0)
            _has_cycle_unit=0
            if [[ $_template_has_cycle -eq 1 ]]; then
                eb_emit_event "cycle.disabled" "reason=env_override" \
                    "template=$template" 2>/dev/null || true
                warn "Template '$template' declares cycles[] but ZBUILD_CYCLES_ENABLED=0 — running linear (env override)"
            fi
            ;;
        1)
            [[ $_template_has_cycle -eq 1 ]] && _has_cycle_unit=1
            ;;
        ""|*)
            if [[ $_template_has_cycle -eq 1 ]]; then
                _has_cycle_unit=1
                eb_emit_event "cycle.auto_enabled" "template=$template" \
                    "reason=template_declares_cycles" 2>/dev/null || true
            fi
            ;;
    esac

    # A map group (ADR-054 §3, ADR-054) is a dispatch unit of its own.
    _template_has_map=0
    if [[ ${#_TPL_DISPATCH_UNITS[@]} -gt 0 ]]; then
        for _pu in "${_TPL_DISPATCH_UNITS[@]}"; do
            [[ "$_pu" == map:* ]] && _template_has_map=1 && break
        done
    fi
    # Enter the dispatch-unit loop when cycles are active OR the template has a
    # map with no cycles. When cycles exist but are env-disabled, the linear
    # path stays authoritative so the cycle env-override is never weakened.
    _run_dispatch_units=0
    if [[ $_has_cycle_unit -eq 1 ]]; then
        _run_dispatch_units=1
    elif [[ $_template_has_map -eq 1 && $_template_has_cycle -eq 0 ]]; then
        _run_dispatch_units=1
    fi
    return 0
}

# _runner_main_define_abort — defines the unavailable-abort helpers, when main reaches here.
_runner_main_define_abort() {
    # ─── _runner_note_unavailable_abort <state_dir> <manifest> <stage> <rc> ──
    # Records WHY the run is about to abort on `unavailable` so the abort can
    # name it (#2111): llm_rate_limited when the router saw a 429 (marker) or the
    # stage said so, else llm_unavailable; the detail is the reset text the
    # router surfaced. #2582 (ADR-054 §5): those words only when a model call
    # failed — the router's marks, or a router reason the stage carried; any
    # other stop is the stage's own, in its own words (stage_stopped).
    _RUNNER_LLM_ABORT_REASON=""
    _RUNNER_LLM_ABORT_DETAIL=""
    _runner_note_unavailable_abort() {
        local _na_state="$1" _na_manifest="$2" _na_stage="$3" _na_rc="$4"
        local _na_reason _na_detail="" _na_primary _na_path _na_model=0
        _na_reason="$(runner_read_stage_reason "$_na_state" "$_na_manifest" "$_na_stage" "$_na_rc" 2>/dev/null || true)"
        if _router_throttle_observed 2>/dev/null; then
            local _na_m; _na_m="$(_router_throttle_marker_path 2>/dev/null || true)"
            [[ -n "$_na_m" && -f "$_na_m" ]] && _na_detail="$(head -c 400 "$_na_m" 2>/dev/null | tr '\n' ' ')"
            _na_reason="router_rate_limited"; _na_model=1
        fi
        _router_call_failed_observed 2>/dev/null && _na_model=1
        [[ "$_na_reason" == router_* ]] && _na_model=1
        if (( ! _na_model )); then
            _runner_stage_stop_word_v _RUNNER_LLM_ABORT_REASON "$_na_stage" "$_na_reason"
            _RUNNER_LLM_ABORT_DETAIL=""
            return 0
        fi
        _na_primary="$(_verdict_primary_output_path "$_na_manifest" 2>/dev/null || true)"
        if [[ -z "$_na_detail" && -n "$_na_primary" ]]; then
            _na_path="$(_verdict_resolve_path "$_na_primary" "$_na_state" 2>/dev/null || true)"
            [[ "$_na_path" == *.json && -s "$_na_path" ]] \
                && _na_detail="$(jq -r '.data.rate_limit.message // empty' "$_na_path" 2>/dev/null || true)"
        fi
        case "$_na_reason" in
            *rate*limit*|*throttl*) _RUNNER_LLM_ABORT_REASON="llm_rate_limited" ;;
            *)                      _RUNNER_LLM_ABORT_REASON="llm_unavailable" ;;
        esac
        _RUNNER_LLM_ABORT_DETAIL="${_na_detail}"
    }
    # _runner_unavailable_abort_reason — the word the abort records and emits.
    _runner_unavailable_abort_reason() { printf '%s' "${_RUNNER_LLM_ABORT_REASON:-llm_unavailable}"; }

    # ─── _runner_end_on_abort <state_file> <unit> (#1850) ───────────────────
    # The run ends on a recorded abort (ADR-021); the word says how — it used to
    # be rc 6, 9, 10, 130 or 143, each read by its own copy of this block.
    # <unit> names where, as the event key: cycle=<id> | stage=<id>.
    #   llm_unavailable | llm_rate_limited | scope_too_large | stage_stopped:*
    #     → status aborted: something outside the work stopped it; resumable
    #     (ADR-021). stage_stopped (#2582): a stage, no model, said so.
    #   sigint | sigterm | cycle_abort → status interrupted.
    _runner_end_on_abort() {
        local _ea_state="$1" _ea_unit="$2" _ea_word _ea_detail="${_RUNNER_LLM_ABORT_DETAIL:-}"
        _ea_word="$(_zbuild_abort_reason)"
        _ea_word="${_ea_word:-sigint}"
        _RUNNER_END_REASON="$_ea_word"
        case "$_ea_word" in
            llm_unavailable|llm_rate_limited|scope_too_large|stage_stopped:*|github_login_rejected)
                _set_pipeline_status "$_ea_state" "aborted"
                [[ "$_ea_word" == scope_too_large ]] \
                    || _zbuild_runner_write_llm_abort "$_ea_state" "$_ea_word" "$_ea_detail"
                eb_emit_event "pipeline.aborted" "$_ea_unit" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" \
                    "reason=$_ea_word" "detail=$_ea_detail" "status=aborted" 2>/dev/null || true
                eb_emit_event "pipeline.end" "status=aborted" "$_ea_unit" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
                _render_pipeline_end "aborted" || true
                _runner_ended=true
                error "${_ea_unit%%=*} ${_ea_unit#*=}: the run $(run_end_words "$_ea_word" 0)${_ea_detail:+ — $_ea_detail}"
                ;;
            timed_out)
                # ADR-021 §5 (#1944): run-level wall-clock limit exceeded.
                _set_pipeline_status "$_ea_state" "timed_out"
                eb_emit_event "pipeline.end" "status=timed_out" "$_ea_unit" \
                    "stage=${ZBUILD_CURRENT_STAGE:-}" \
                    "limit_s=${_RUNNER_MAX_RUN_S:-}" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
                _render_pipeline_end "timed_out" || true
                _runner_ended=true
                error "${_ea_unit%%=*} ${_ea_unit#*=}: the run $(run_end_words "$_ea_word" 0)"
                ;;
            *)
                _set_pipeline_status "$_ea_state" "interrupted"
                # #612 / Wave 15-F (#686): the postmortem event stream answers
                # "was this Ctrl-C / kill?" from the reason.
                _RUNNER_SIGINT_RECEIVED=1
                _RUNNER_ABORT_REASON="$_ea_word"
                eb_emit_event "pipeline.aborted" "$_ea_unit" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" \
                    "reason=$_ea_word" "status=interrupted" 2>/dev/null || true
                eb_emit_event "pipeline.end" "status=failed" "$_ea_unit" \
                    "reason=$_ea_word" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
                _render_pipeline_end "failed" || true
                _runner_ended=true
                error "${_ea_unit%%=*} ${_ea_unit#*=}: the run $(run_end_words "$_ea_word" 0)"
                ;;
        esac
        return 1
    }
    return 0
}
