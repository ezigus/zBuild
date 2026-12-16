#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh
# core/pipeline/runner-stages.sh — runner main's steps, each a function of its own (#2743,
# ADR-076 §5). They run in main's scope and use its locals. Each returns 0
# and is called bare, so errexit acts inside it as it did inline; what main
# does next is in _rn_next. Sourced library: do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # main's locals, set and read across its steps

# _runner_stage_gate — before a stage runs: the abort check, what it requires, resume and --from-stage skips.
_runner_stage_gate() {
    # ADR-025 (Wave 15-B #684) pre-flight: the sentinel may have been
    # armed by SIGINT or SIGTERM between iterations. Bail BEFORE spawning
    # the next stage so the abort observes within one stage boundary.
    # The post-flight check at the end of this loop body stays. The EXIT
    # trap emits pipeline.aborted with the recorded word (#686, #1850).
    if ! _zbuild_check_abort; then
        _RUNNER_SIGINT_RECEIVED=1
        _RUNNER_ABORT_REASON="$(_zbuild_abort_reason)"
        _rn_next="return:1"; return 0
    fi
    _runner_linear_cardinal=$(( _runner_linear_cardinal + 1 ))
    # #2611 (ADR-068 §3): a linear template's stage honours requires: too.
    if ! stage_requires_gate "$state_file" "$stage"; then
        _set_pipeline_status "$state_file" "failed"
        _update_stage_status "$state_file" "$stage" "failed"
        _runner_stage_stop_word_v _RUNNER_END_REASON "$stage" \
            "what it requires failed — ${_STAGE_REQUIRES_WHY:-${_STAGE_REQUIRES_UNMET// /, }}"
        eb_emit_event "pipeline.end" "status=failed" "stage=$stage" "reason=$_RUNNER_END_REASON" \
            "run_id=$_runner_run_id" "issue=$_runner_issue" || true
        _render_pipeline_end "failed" "$stage"
        _runner_ended=true
        error "Stage $stage: what it requires failed — ${_STAGE_REQUIRES_WHY:-${_STAGE_REQUIRES_UNMET// /, }}; the run stops here"
        _rn_next="return:1"; return 0
    fi
    # When resuming, skip stages that did not fail (stage_resume_done,
    # audit D4: not its saved status alone) unless --from-stage overrides
    if $resume_mode && [[ -z "$skip_until_stage" ]]; then
        if stage_resume_done "$state_file" "$stage"; then
            # #507: if the primary artifact has gone missing between runs
            # (operator deleted state/artifacts/, partial restore, etc.)
            # emit a stale-artifact warning so the operator sees a ⚠
            # instead of silently trusting the persisted status.
            _sk_manifest="" _sk_prim_path="" _sk_resolved=""
            _sk_plugin_dir="$(resolve_stage_plugin "$stage" "$plugins_root" 2>/dev/null || true)"
            if [[ -n "$_sk_plugin_dir" ]]; then
                _inputs_stage_manifest_v _sk_manifest "$stage" || _sk_manifest=""
                _sk_prim_path="$(_verdict_primary_output_path "$_sk_manifest" 2>/dev/null || true)"
                if [[ -n "$_sk_prim_path" ]]; then
                    _sk_resolved="$(_verdict_resolve_path "$_sk_prim_path" "$state_dir")"
                    if [[ ! -s "$_sk_resolved" ]]; then
                        eb_emit_event "stage.verdict.stale_artifact" \
                            "stage=$stage" "path=$_sk_resolved" \
                            "run_id=$_runner_run_id"
                        # ADR-006 §3.6 (#1805): fail closed — a complete stage
                        # whose artifact is absent after rehydration means the
                        # git state branch had nothing to restore. Exit 1 before
                        # any stage.start event is emitted (SPEC-2).
                        echo "error: resume: stage '$stage' is marked complete but its primary artifact is absent after rehydration (expected: $_sk_resolved)" >&2
                        _rn_next="return:1"; return 0
                    fi
                fi
            fi
            info "Skipping already-complete stage: $stage"
            _rn_next="continue"; return 0
        fi
    fi

    # --from-stage: skip until we reach the named stage
    if [[ -n "$skip_until_stage" && "$stage" != "$skip_until_stage" ]]; then
        info "Skipping stage: $stage (awaiting $skip_until_stage)"
        _rn_next="continue"; return 0
    fi
    # Once we reach the target stage, clear the skip gate
    skip_until_stage=""
    return 0
}

# _runner_stage_run — a stage run, its result read and reported.
_runner_stage_run() {
    eb_emit_event "stage.start" "stage=$stage"
    # #508: cache stage start (ms) BEFORE the divider call so the divider
    # and Running line share a consistent start-time wall clock under the
    # ZBUILD_STAGE_IO_NOW_MS_OVERRIDE pin used by goldens.
    _RUNNER_STAGE_START_MS[$stage]="$(_runner_now_ms)"
    # #646: emit a single blank line BEFORE the stage divider so
    # consecutive stages don't render flush against each other. The
    # divider itself already prints a leading \n; this additional blank
    # gives the operator a clear vertical break between the previous
    # stage's `── end stage-io: <prev> ──` line (or any post-loop warns)
    # and the next stage's `━━━ <stage> ━━━` boundary. Wave 11B.
    printf '\n' >&2
    # #492 v5: heavy divider + stage-color stage name on the "Running" line.
    _render_stage_divider "$stage"
    _sc_color="$(_stage_color "$stage")"
    # #508: append "  (started HH:MM:SS UTC)" in DIM. Two-space separator
    # before the paren matches the metadata-trailer convention used by
    # stage-io banner footers. Timestamp text stays outside the color
    # escape so NO_COLOR strips ANSI but preserves the timestamp.
    _sc_ts="$(_runner_now_short)"
    echo -e "${CYAN}${BOLD}▸${RESET} Running stage: ${_sc_color}${BOLD}${stage}${RESET}  ${DIM}(started ${_sc_ts})${RESET}" >&2

    # ADR-015 v1 (#438): expose current stage to the LLM router so
    # capture_stage_io can attribute artifacts to the right stage.
    # Unset after plugin invocation to avoid leaking across stage boundaries.
    export ZBUILD_CURRENT_STAGE="$stage"
    # #682 (Wave 15-D): expose cardinal seq label so stage-io banner shows
    # the linear pipeline position (e.g. intake=1, plan=2, build=3, review=4)
    # instead of the per-stage retry counter. Banner reads this via
    # ZBUILD_STAGE_IO_SEQ_LABEL fallback inside stage_io_begin.
    export ZBUILD_STAGE_IO_SEQ_LABEL="$_runner_linear_cardinal"

    strategy="$(template_stage_strategy "$stage" 2>/dev/null || echo "fanout")"
    plugin_dir="" rc=0
    # #1850: a strategy's outcome word belongs to THIS stage's dispatch only.
    _ZB_STRATEGY_OUTCOME=""

    # ADR-078: the stage's file names the plugin it runs; none, the stage
    # cannot run and the run stops, saying why.
    if ! zb_stage_plugin_dir_v plugin_dir "$stage" "$plugins_root"; then
        _update_stage_status "$state_file" "$stage" "failed"
        _set_pipeline_status "$state_file" "interrupted"
        eb_emit_event "stage.fail" "stage=$stage" "reason=no_plugin"
        eb_emit_event "pipeline.end" "status=failed" "stage=$stage" "reason=$_ZB_STAGE_WHY" \
            "run_id=$_runner_run_id" "issue=$_runner_issue"
        _render_pipeline_end "failed" "$stage"
        _runner_ended=true
        error "Stage $stage cannot run: $_ZB_STAGE_WHY"
        _rn_next="return:1"; return 0
    fi
    # Allow _ZBUILD_STRATEGY_OVERRIDE for testing; normal path reads $strategy.
    _effective_strategy="${_ZBUILD_STRATEGY_OVERRIDE:-$strategy}"
    # ADR-078: a stage that runs once (one platform, no composite or
    # sequential strategy) is called here, as a loop's member is: its own
    # status reaches the runner (130 is Ctrl-C), and no worker is started.
    if [[ "$_effective_strategy" != composite && "$_effective_strategy" != sequential \
          && ${#_DETECTED_PLATFORMS[@]} -le 1 ]]; then
        _lp="${_DETECTED_PLATFORMS[0]:-generic}" _lu=""
        [[ "$_lp" == generic ]] || _lu="$_lp"
        set +e
        ZBUILD_PLATFORM="$_lp" ZBUILD_TARGET_PLATFORM="$_lp" ZBUILD_UNIT_ELEMENT="$_lu" \
            plugin_hook_call "$plugin_dir" run "$stage" "$state_file"; rc=$?
        set -e
    else
        # Strategy dispatch via orch contract (ADR-011, issue #222).
        # Pool ID: stage-scoped, unique per run to prevent pool collision across stages.
        pool_id="zbuild-${stage:0:20}-$$-$(date +%s%N 2>/dev/null || date +%s)"
        orch_spawn "$pool_id" || {
            _update_stage_status "$state_file" "$stage" "failed"
            _set_pipeline_status "$state_file" "interrupted"
            eb_emit_event "stage.fail" "stage=$stage" "reason=orch_spawn_failed"
            eb_emit_event "pipeline.end" "status=failed" "stage=$stage" \
                "run_id=$_runner_run_id" "issue=$_runner_issue"
            _render_pipeline_end "failed" "$stage"
            _runner_ended=true
            error "Stage $stage: orch_spawn failed for pool $pool_id"
            _rn_next="return:1"; return 0
        }
        case "$_effective_strategy" in
            composite)
                set +e; _strategy_run_composite "$pool_id" "$stage" "$plugin_dir" "$state_file"; rc=$?; set -e
                ;;
            sequential)
                set +e; _strategy_run_sequential "$pool_id" "$stage" "$plugin_dir" "$state_file"; rc=$?; set -e
                ;;
            *)
                # fanout (default) — parallel dispatch
                set +e; _strategy_run_fanout "$pool_id" "$stage" "$plugin_dir" "$state_file"; rc=$?; set -e
                ;;
        esac
    fi
    # Either way plugin_hook_call ran, so scan_plugin_outputs has already
    # run for each unit.
    # #1850 (ADR-054 §4, ADR-025): the boundary reads the raw status once —
    # a stage killed by Ctrl-C or kill records the abort word, even when this
    # shell's own trap never fired (a harness that ignores SIGINT) — and the
    # rc narrows to 0/1 for everything after it.
    _ls_word="$(dispatch_rc_signal_word "$rc")"
    [[ -n "$_ls_word" ]] && _zbuild_arm_abort_sentinel "$_ls_word"
    rc="$(dispatch_rc_narrow "$rc")"

    if [[ $rc -eq 0 ]]; then
        # #507: resolve verdict from the plugin's manifest-declared primary
        # output. Glyph + color reflect the actual verdict, not just rc=0.
        _verdict_manifest="" _verdict_class="pass"
        # ADR-078: the outputs the stage's file declares.
        _inputs_stage_manifest_v _verdict_manifest "$stage" || _verdict_manifest=""
        # Read the result once in this shell: the readers below, each in its own
        # $( ), inherit the parse instead of each parsing the file again (ADR-065 §5).
        _verdict_read_result "$state_dir" "$_verdict_manifest" "$stage" "0" _vcr 2>/dev/null || true
        _verdict_class="$(runner_read_stage_verdict "$state_dir" "$_verdict_manifest" "$stage" 0)"
        if _runner_leaf_contract_halt "$state_file" "$stage" \
                "$(runner_read_stage_reason "$state_dir" "$_verdict_manifest" "$stage" 0 2>/dev/null || true)"; then
            _rn_next="return:1"; return 0
        fi
        # Its own word is read only when it broke (ADR-065 fork budget).
        _vraw=""
        [[ "$_verdict_class" != error ]] \
            || _vraw="$(runner_read_stage_verdict_raw "$state_dir" "$_verdict_manifest" "$stage" 0 2>/dev/null || true)"
        if _runner_leaf_verdict_halt "$state_file" "$stage" "$_verdict_class" "$_vraw"; then
            _rn_next="return:1"; return 0
        fi
        # Marked complete only once neither halt fired, as the dispatch-unit
        # loop does — a halting stage is never written `complete` (review #2342).
        _update_stage_status "$state_file" "$stage" "complete"
        # Persist verdict for observability/resume (schema-additive).
        _zbuild_state_set_stage_verdict "$state_file" "$stage" "$_verdict_class"
        eb_emit_event "stage.complete" "stage=$stage" "verdict=$_verdict_class"
        _vg="$(verdict_glyph "$_verdict_class")"
        _vc="$(verdict_color "$_verdict_class")"
        _sc2="$(_stage_color "$stage")"
        # #508: append "  (finished HH:MM:SS UTC · <dur>)" in DIM.
        _cc_ts="$(_runner_now_short)"
        _cc_dur="$(_runner_duration_token "$stage")"
        echo -e "${_vc}${BOLD}${_vg}${RESET} Stage ${_sc2}${BOLD}${stage}${RESET} complete  ${DIM}(finished ${_cc_ts} · ${_cc_dur})${RESET}" >&2
        # ADR-047 §6: the runner names no stage. A stage that declares
        # `capabilities.merges_scope_override: true` merges the operator's
        # --scope paths (scope-override.md) into its scope-manifest.md output
        # after it completes, so the operator's paths ride alongside the
        # stage's own detection output. `intake` declares this capability; the
        # runner keys on the flag, not the stage name.
        _manifest_graph_ensure_yaml_get 2>/dev/null || true
        # A capability is the code's: the plugin the stage ran (ADR-078).
        if [[ -f "$state_dir/scope-override.md" && -n "$plugin_dir" ]] \
           && [[ "$(yaml_get "$plugin_dir/manifest.yaml" "capabilities.merges_scope_override" 2>/dev/null)" == "true" ]]; then
            scope_manifest="$state_dir/scope-manifest.md"
            # Extract only '+ <path>' lines from the override file and append.
            # Intentional fail-open: scope-override.md may not exist (no --scope flag used)
            grep '^+ ' "$state_dir/scope-override.md" >> "$scope_manifest" 2>/dev/null || true
            info "Appended scope override entries to $scope_manifest"
        fi
        # #1878/#1807: this is the LEGACY linear loop — the path of a template
        # with only plain stages (deliver.yaml, #2652), and the original home of this call, which is
        # why nothing was ever persisted. Kept and routed through the same
        # helper rather than deleted: a divergent second copy is how this class
        # of defect gets manufactured. #1807 owns removing the loop itself.
        _runner_snapshot_artifacts "$state_dir" "$stage"
    elif [[ "${_ZB_STRATEGY_OUTCOME:-}" == "partial" ]]; then
        # Partial fanout: at least one platform succeeded and at least one failed.
        # State uses "failed" (ADR-006 enum); partial detail is in the event payload.
        _update_stage_status "$state_file" "$stage" "failed"
        _set_pipeline_status "$state_file" "interrupted"
        eb_emit_event "stage.fail" "stage=$stage" "reason=partial"
        eb_emit_event "pipeline.end" "status=failed" "stage=$stage" \
            "run_id=$_runner_run_id" "issue=$_runner_issue"
        _render_pipeline_end "failed" "$stage"
        _runner_ended=true
        # #508: failure-line timestamp stays DIM (not red) — the clock
        # isn't the failure. error() handles the ✗/red on the prefix.
        _f1_ts="$(_runner_now_short)"
        _f1_dur="$(_runner_duration_token "$stage")"
        error "Stage $stage partially failed  ${DIM}(finished ${_f1_ts} · ${_f1_dur})${RESET}"
        _rn_next="return:1"; return 0
    else
        _update_stage_status "$state_file" "$stage" "failed"
        # #2616 (ADR-054 §6): the linear path reads the stage's own word as a
        # loop's dispatch does — `unavailable` aborts, resumable, naming the
        # stage; misconfigured or broken is named with its reason.
        _ln_disp="" _ln_reason="" _ln_stop=""
        _ln_dir="${plugin_dir:-$(resolve_stage_plugin "$stage" "$plugins_root" 2>/dev/null || true)}"
        _ln_manifest=""; _inputs_stage_manifest_v _ln_manifest "$stage" || _ln_manifest=""
        if [[ -n "$_ln_dir" && -f "$_ln_manifest" ]]; then
            runner_read_stage_disposition_v _ln_disp "$state_dir" "$_ln_manifest" "$stage" "$rc" "" "" 2>/dev/null || _ln_disp=""
            runner_read_stage_reason_v _ln_reason "$state_dir" "$_ln_manifest" "$stage" "$rc" 2>/dev/null || _ln_reason=""
            if [[ -n "$_ln_disp" ]] \
               && [[ "$(disposition_response "$_ln_disp" 2>/dev/null || true)" == "halt_unavailable" ]]; then
                _runner_note_unavailable_abort "$state_dir" "$_ln_manifest" "$stage" "$rc"
                _zbuild_abort "$(_runner_unavailable_abort_reason)" || true   # it records, and says 1
            fi
        fi
        # #1024 / #612 / #1850: a recorded abort word (an unavailable model,
        # Ctrl-C, a kill) ends the run on its own terms — the word, not
        # rc 9 / 10 / 130 / 143.
        if ! _zbuild_propagate_abort "$rc"; then
            eb_emit_event "stage.fail" "stage=$stage" "rc=$rc"
            _runner_end_on_abort "$state_file" "stage=$stage" || true
            _rn_next="return:1"; return 0
        fi
        _set_pipeline_status "$state_file" "interrupted"
        eb_emit_event "stage.fail" "stage=$stage" "rc=$rc"
        if [[ "$_ln_disp" == misconfigured || "$_ln_disp" == broken ]] && [[ "$_ln_reason" != router_* ]]; then
            _runner_stage_stop_word_v _ln_stop "$stage" "$_ln_reason"
            _RUNNER_END_REASON="$_ln_stop"
            _zbuild_runner_write_llm_abort "$state_file" "$_ln_stop" "" || true
        fi
        eb_emit_event "pipeline.end" "status=failed" "stage=$stage" "rc=$rc" \
            ${_ln_stop:+"reason=$_ln_stop"} \
            "run_id=$_runner_run_id" "issue=$_runner_issue"
        _render_pipeline_end "failed" "$stage" "$rc"
        _runner_ended=true
        # #508: append timestamp + duration; rc stays in front of the
        # paren so the metadata reads "(rc=N, finished ... · ...s)".
        _f2_ts="$(_runner_now_short)"
        _f2_dur="$(_runner_duration_token "$stage")"
        error "Stage $stage failed (rc=$rc, finished ${_f2_ts} · ${_f2_dur})"
        _rn_next="return:1"; return 0
    fi

    # ADR-015 v1 (#438): clear the current-stage env so subsequent code
    # running between stages doesn't accidentally tag artifacts.
    # #682: also unset the seq label so it doesn't leak across stages.
    unset ZBUILD_CURRENT_STAGE ZBUILD_STAGE_IO_SEQ_LABEL
    return 0
}
