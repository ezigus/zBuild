#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh
# core/pipeline/runner-units.sh — runner main's steps, each a function of its own (#2743,
# ADR-076 §5). They run in main's scope and use its locals. Each returns 0
# and is called bare, so errexit acts inside it as it did inline; what main
# does next is in _rn_next. Sourced library: do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # main's locals, set and read across its steps

# _runner_unit_requires — a unit whose requirement failed ends the run.
_runner_unit_requires() {
    _unit="${_TPL_DISPATCH_UNITS[_ui]}"
    _runner_cardinal=$(( _runner_cardinal + 1 ))
    # #2611 (ADR-068 §3): a unit runs only when no stage it requires failed
    # (C2); one a later unit requires that failed ends the run now.
    _rq_held=""
    if ! stage_requires_ahead "$state_file" "$_ui"; then _rq_held="$_STAGE_REQUIRES_HELD"
    elif ! stage_requires_gate "$state_file" "${_unit#*:}"; then _rq_held="${_unit#*:}"; fi
    if [[ -n "$_rq_held" ]]; then
        _set_pipeline_status "$state_file" "failed"
        _update_stage_status "$state_file" "$_rq_held" "failed"
        _runner_stage_stop_word_v _RUNNER_END_REASON "$_rq_held" \
            "what it requires failed — ${_STAGE_REQUIRES_WHY:-${_STAGE_REQUIRES_UNMET// /, }}"
        eb_emit_event "pipeline.end" "status=failed" "stage=$_rq_held" "reason=$_RUNNER_END_REASON" \
            "run_id=$_runner_run_id" "issue=$_runner_issue" || true
        _render_pipeline_end "failed" "$_rq_held"
        _runner_ended=true
        error "Stage $_rq_held: what it requires failed — ${_STAGE_REQUIRES_WHY:-${_STAGE_REQUIRES_UNMET// /, }}; the run stops here"
        _rn_next="return:1"; return 0
    fi
    return 0
}

# _runner_unit_cycle — a loop unit.
_runner_unit_cycle() {
    _cyc_id="${_unit#cycle:}"
    # ADR-006 §3.6 / #1805 (SPEC-1/SPEC-3): resume / from-stage
    # guards for the cycle dispatch unit, mirroring the stage:*
    # arm above. A cycle that did not fail (stage_resume_done,
    # audit D4) is skipped on resume; a cycle that is not the
    # from-stage target is skipped until the target is reached.
    if $resume_mode && [[ -z "$skip_until_stage" ]]; then
        if stage_resume_done "$state_file" "$_cyc_id"; then
            # DSRHYD-2 / fail-closed (#1805): verify each cycle member's
            # primary artifact is present after rehydration. Absent →
            # exit 1, mirroring the stage:* arm's stale-artifact check.
            _dc_safe="${_cyc_id//-/_}"
            _dc_stages_var="_TPL_CYCLE_STAGES_${_dc_safe}"
            _dc_csv="${!_dc_stages_var:-}"
            # Red-team-3: empty stage list means misconfigured cycle; fail
            # closed since we cannot verify any member artifact.
            if [[ -z "$_dc_csv" ]]; then
                echo "error: resume: cycle '$_cyc_id' is marked complete but its stage list is empty — cannot verify artifacts; aborting" >&2
                _rn_next="return:1"; return 0
            fi
            IFS=',' read -ra _dc_members <<< "$_dc_csv"
            for _dc_m in "${_dc_members[@]}"; do
                [[ -z "$_dc_m" ]] && continue
                _dc_plugin_dir=""; _dc_manifest=""; _dc_prim=""; _dc_resolved=""
                _dc_plugin_dir="$(resolve_stage_plugin \
                    "$_dc_m" "$plugins_root" 2>/dev/null || true)"
                [[ -z "$_dc_plugin_dir" ]] && continue
                _inputs_stage_manifest_v _dc_manifest "$_dc_m" || continue
                _verdict_primary_output_path_v _dc_prim \
                    "$_dc_manifest" 2>/dev/null || true
                [[ -z "$_dc_prim" ]] && continue
                _verdict_resolve_path_v _dc_resolved \
                    "$_dc_prim" "$state_dir"
                # Security (#1805): reject paths outside artifact_dir.
                [[ "$_dc_resolved" == "${state_dir}/artifacts"/* ]] \
                    || _dc_resolved=""
                if [[ ! -s "$_dc_resolved" ]]; then
                    echo "error: resume: cycle '$_cyc_id' member '$_dc_m' is marked complete but its primary artifact is absent after rehydration (expected: $_dc_resolved)" >&2
                    _rn_next="return:1"; return 0
                fi
            done
            info "Skipping already-complete cycle: $_cyc_id"
            _rn_next="continue"; return 0
        fi
    fi
    if [[ -n "$skip_until_stage" ]]; then
        if [[ "$_cyc_id" != "$skip_until_stage" ]] \
           && ! _cycle_holds_stage "$_cyc_id" "$skip_until_stage"; then
            info "Skipping cycle: $_cyc_id (awaiting $skip_until_stage)"
            _rn_next="continue"; return 0
        fi
        # #1805 (ADR-021): this cycle is <s> or holds it. The
        # orchestrator starts there; everything after it runs,
        # so the resume skip guard is off too (DSFSTG-3).
        export _ZBUILD_FROM_STAGE_TARGET="$skip_until_stage"
        skip_until_stage=""; resume_mode=false
    fi
    # #524: replace bare `info` with operator-visible cycle
    # entry banner (heavy ═ + ▸ Entering + DIM trailer).
    _cyc_stages_csv=""
    _cyc_safe="${_cyc_id//-/_}"
    _cyc_stages_var="_TPL_CYCLE_STAGES_${_cyc_safe}"
    _cyc_max_var="_TPL_CYCLE_MAX_${_cyc_safe}"
    _cyc_stages_csv="${!_cyc_stages_var:-}"
    _cyc_max="${!_cyc_max_var:-?}"
    # #831: pass the optional operator-facing description so
    # the banner can include it (renderer no-op when empty).
    _cyc_desc_var="_TPL_CYCLE_DESCRIPTION_${_cyc_safe}"
    _cyc_desc="${!_cyc_desc_var:-}"
    _render_cycle_entry "$_cyc_id" "$_cyc_max" "$_cyc_stages_csv" "$_cyc_desc"
    # #698 (Wave 16-A) → Wave 19-B (#718): publish the cycle's
    # seq-prefix (= its pipeline-cardinal at top level) so the
    # orchestrator can render N-level member labels via
    # recursive prefix accumulation
    # ("<prefix>.<iter>.<position>"). Single-cycle templates
    # bottom out at 3 segments (prefix=cardinal). Nested cycles
    # extend the prefix recursively (see cycle-orchestrator.sh
    # cycle-as-member branch). Unset after the call so the var
    # never leaks into the next dispatch unit.
    export ZBUILD_SEQ_PREFIX="$_runner_cardinal"
    # ADR-021 + #766: cycle_orchestrator_run returns 1 for every
    # loop that did not converge, including the soft endings the
    # run carries on past. A bare function-call statement whose
    # return value is non-zero under `set -e` causes the runner
    # shell to exit, bypassing the outcome branches below. Wrap
    # the call in `&& _rc=0 || _rc=$?` so the rc is captured
    # without tripping set -e. (The earlier `set +e` +
    # post-restore pattern was fragile because callees could
    # re-enable set -e mid-stream — observed in run_id
    # 20260608223447-42915 where pipeline.abort fired between
    # cycle.complete and where cycle.unconverged should have emitted.)
    cycle_orchestrator_run "$_cyc_id" "$state_dir" "$state_file" && _rc=0 || _rc=$?
    unset ZBUILD_SEQ_PREFIX
    _runner_rearm_traps
    _cycle_handle_terminal "$_cyc_id" "$state_file" || true
    # #1850 (ADR-054 §4): how the loop ended is a word, never the rc.
    _cyc_outcome="${_CYCLE_LAST_OUTCOME:-}"
    [[ -n "$_cyc_outcome" ]] || { [[ $_rc -eq 0 ]] && _cyc_outcome="converged" || _cyc_outcome="interrupted"; }
    # #1217 review fix (SHOULD-FIX): a previously-unconverged
    # cycle that now converges clears the stale unconverged signal so the
    # final-status aggregator doesn't report a false-fail after
    # a successful correction. Scoped to the SAME cycle id so a
    # different, still-unconverged cycle is never masked when an
    # unrelated cycle converges.
    if [[ "$_cyc_outcome" == "converged" && "${_RUNNER_CYCLE_UNCONVERGED_ID:-}" == "$_cyc_id" ]]; then
        _RUNNER_CYCLE_UNCONVERGED=0
        _RUNNER_CYCLE_UNCONVERGED_REASON=""
        _RUNNER_CYCLE_UNCONVERGED_ID=""
        _RUNNER_CYCLE_UNCONVERGED_ON_MAX=""
    fi
    # #511 Pin 7 / #527 / #528 — halt-vs-continue, by outcome:
    # converged   → CONTINUE; happy path.
    # unconverged → CONTINUE; out of rounds with something still
    #               waiting: mark _RUNNER_CYCLE_UNCONVERGED=1.
    #               `on_max: halt` stops (#2241).
    # interrupted → HALT; status=interrupted (config invalid).
    # failed      → HALT; status=failed. ADR-013: a member that
    #               stops the run failed, or the records cannot
    #               be read (audit C1).
    # aborted     → HALT on the recorded abort word (ADR-025):
    #               sigint/sigterm/cycle_abort → interrupted;
    #               llm_unavailable/llm_rate_limited/scope_too_large
    #               → aborted (#1024, #1052, #2111).
    if [[ "$_cyc_outcome" == "aborted" ]]; then
        _runner_end_on_abort "$state_file" "cycle=$_cyc_id" || true
        # #1791: a newer engine may already have fixed this —
        # not asked when something outside the work stopped it.
        case "$(_zbuild_abort_reason)" in
            llm_unavailable|llm_rate_limited|scope_too_large|stage_stopped:*) ;;
            *) _runner_report_engine_drift "$_CYCLE_LAST_TERMINATED_REASON" || true ;;
        esac
        _rn_next="return:1"; return 0
    fi
    if [[ "$_cyc_outcome" == "interrupted" || "$_cyc_outcome" == "failed" ]]; then
        _set_pipeline_status "$state_file" "$_cyc_outcome"
        eb_emit_event "pipeline.end" "status=failed" "cycle=$_cyc_id" \
            "reason=$_CYCLE_LAST_TERMINATED_REASON" \
            "run_id=$_runner_run_id" "issue=$_runner_issue"
        _render_pipeline_end "failed"
        _runner_ended=true
        error "Cycle $_cyc_id: the run $(run_end_words "$_CYCLE_LAST_TERMINATED_REASON" 0)"
        # #1791: a newer engine may already have fixed this.
        _runner_report_engine_drift "$_CYCLE_LAST_TERMINATED_REASON" || true
        _rn_next="return:1"; return 0
    fi
    if [[ "$_cyc_outcome" == "unconverged" ]]; then
        _RUNNER_CYCLE_UNCONVERGED=1
        _RUNNER_CYCLE_UNCONVERGED_REASON="$_CYCLE_LAST_TERMINATED_REASON"
        _RUNNER_CYCLE_UNCONVERGED_ID="$_cyc_id"
        # #796 / ADR-021 v3 R1: capture on_max value for the
        # final-status aggregator. _TPL_CYCLE_ON_MAX_<id> is
        # populated by the template parser.
        _on_max_var="_TPL_CYCLE_ON_MAX_${_cyc_id//-/_}"
        _RUNNER_CYCLE_UNCONVERGED_ON_MAX="${!_on_max_var:-abort}"
        eb_emit_event "cycle.unconverged" \
            "cycle_id=$_cyc_id" \
            "iter=${_CYCLE_LAST_ITERATIONS:-0}" \
            "reason=$_CYCLE_LAST_TERMINATED_REASON" \
            "run_id=$_runner_run_id" "issue=$_runner_issue" \
            2>/dev/null || true
        # #938: the message matches what happens next: with
        # on_max: continue the run's outcome is what is still
        # open at its end (audit C1).
        # #2241: `on_max: halt` STOPS the run here. Until now every
        # unconverged cycle fell through to the next unit and halt
        # only changed the final label — #1842's design never passed
        # and the run still built and opened a PR. `abort` is the
        # word runner-final-status used; it means the same.
        case "$_RUNNER_CYCLE_UNCONVERGED_ON_MAX" in
            halt|abort)
                _set_pipeline_status "$state_file" "failed"
                eb_emit_event "pipeline.end" "status=failed" "cycle=$_cyc_id" \
                    "reason=$_CYCLE_LAST_TERMINATED_REASON" "on_max=halt" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
                _render_pipeline_end "failed" || true
                _runner_ended=true
                error "Cycle $_cyc_id did not pass: the run $(run_end_words "$_CYCLE_LAST_TERMINATED_REASON" 0); no later stage runs"
                _rn_next="return:1"; return 0
                ;;
        esac
        warn "$(_runner_unconverged_msg "$_cyc_id" "$_rc" "$_CYCLE_LAST_TERMINATED_REASON" "$_RUNNER_CYCLE_UNCONVERGED_ON_MAX")"
    fi
    # ADR-006 §3.6 (#1805): record cycle completion in stage_statuses so
    # the resume skip guard (cycle:* arm above) can detect a completed
    # cycle and skip it; cycles do not write stage_statuses themselves.
    if [[ "$_cyc_outcome" == "converged" ]]; then
        _update_stage_status "$state_file" "$_cyc_id" "complete" || true
    fi
    # #2368: every stage is told whether every loop that ran
    # passed — "yes" only then; unset until a loop has run, so a
    # stage that acts on it (merge, deploy) fails closed.
    if [[ "$_RUNNER_CYCLE_UNCONVERGED" -eq 1 ]]; then
        export ZBUILD_RUN_LOOPS_PASSED=no
    else
        export ZBUILD_RUN_LOOPS_PASSED=yes
    fi
    return 0
}

# _runner_unit_map — a map group unit.
_runner_unit_map() {
    # issue #1295 (ADR-047 §2): a map group occupies ONE cardinal
    # slot; map_group_run dispatches its elements.
    _mg_id="${_unit#map:}"
    _mg_safe="${_mg_id//-/_}"
    _mg_elems_var="_TPL_MAP_ELEMENTS_${_mg_safe}"
    _mg_elems_csv="${!_mg_elems_var:-}"
    _mg_max_var="_TPL_MAP_MAX_${_mg_safe}"
    _mg_max="${!_mg_max_var:-auto}"
    eb_emit_event "stage.start" "stage=$_mg_id" \
        || { _r=$?; warn "eb_emit_event stage.start failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
    _RUNNER_STAGE_START_MS[$_mg_id]="$(_runner_now_ms)"
    export ZBUILD_CURRENT_STAGE="$_mg_id"
    _render_map_entry "$_mg_id" "$_mg_max" "$_mg_elems_csv"
    # The group's row is its cardinal; each member's is
    # <cardinal>.<n> (ADR-064 §4).
    export ZBUILD_SEQ_PREFIX="$_runner_cardinal"
    ZBUILD_STAGE_IO_SEQ_LABEL="$_runner_cardinal" \
        eb_emit_event "map.group.start" "group=$_mg_id" 2>/dev/null || true
    # One map group's run, shared with a group inside a loop
    # (#2433): every element, then the group summed up.
    set +e
    map_group_run "$_mg_id" "$state_file" "$plugins_root"
    _rc=$?
    set -e
    unset ZBUILD_SEQ_PREFIX
    # A member that did not finish is said, in the log and on
    # the group's row: an incomplete review must not read clean.
    [[ -n "${_ZB_MAP_UNFINISHED:-}" ]] && warn "$_mg_id: ${_ZB_MAP_UNFINISHED}"
    ZBUILD_STAGE_IO_SEQ_LABEL="$_runner_cardinal" \
        eb_emit_event "map.group.complete" "group=$_mg_id" \
        "verdict=$(_map_group_verdict)" \
        2>/dev/null || true
    # #1850: an empty dimension returns 0 (outcome `empty`).
    if [[ $_rc -ne 0 ]]; then
        _set_pipeline_status "$state_file" "failed"
        eb_emit_event "pipeline.end" "status=failed" "map=$_mg_id" "reason=${_ZB_STAGE_WHY:-the map did not run}" \
            "run_id=$_runner_run_id" "issue=$_runner_issue"
        _render_pipeline_end "failed"
        _runner_ended=true
        unset ZBUILD_CURRENT_STAGE
        error "map group '$_mg_id' failed (${_ZB_MAP_ERROR:-${_ZB_STRATEGY_OUTCOME:-failed}})"
        _rn_next="return:1"; return 0
    fi
    # #1753, #2611 (ADR-054 §4): a group a member of which broke (did
    # not finish; audit C2 — its pass or fail is not read) ends the
    # run here, as a failed leaf does — unless `blocking: false`.
    if [[ -n "${_ZB_MAP_UNFINISHED:-}" && "$(template_stage_blocking "$_mg_id" 2>/dev/null)" != "false" ]]; then
        _set_pipeline_status "$state_file" "failed"
        _update_stage_status "$state_file" "$_mg_id" "failed"
        _zbuild_state_set_stage_verdict "$state_file" "$_mg_id" "failed"
        _runner_stage_stop_word_v _RUNNER_END_REASON "$_mg_id" "$_ZB_MAP_UNFINISHED"
        eb_emit_event "pipeline.end" "status=failed" "map=$_mg_id" "reason=$_RUNNER_END_REASON" \
            "run_id=$_runner_run_id" "issue=$_runner_issue" || true
        _render_pipeline_end "failed"
        _runner_ended=true
        unset ZBUILD_CURRENT_STAGE
        error "map group '$_mg_id': run stopped — $_ZB_MAP_UNFINISHED"
        _rn_next="return:1"; return 0
    fi
    _update_stage_status "$state_file" "$_mg_id" "complete"
    _zbuild_state_set_stage_verdict "$state_file" "$_mg_id" "pass"
    eb_emit_event "stage.complete" "stage=$_mg_id" "verdict=pass" \
        || { _r=$?; warn "eb_emit_event stage.complete failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
    # #1878: a map group is a stage boundary like any other.
    _runner_snapshot_artifacts "$state_dir" "$_mg_id"
    unset ZBUILD_CURRENT_STAGE
    return 0
}

# _runner_unit_stage — a stage unit.
_runner_unit_stage() {
    _ust="${_unit#stage:}"
    # ADR-006 §3.6 / #1805 (SPEC-1): resume mode — skip a stage
    # that did not fail (stage_resume_done, audit D4), as the
    # linear loop below does.
    if $resume_mode && [[ -z "$skip_until_stage" ]]; then
        if stage_resume_done "$state_file" "$_ust"; then
            # SPEC-2 / fail-closed: verify the primary artifact
            # is present after rehydration. Absent → exit 1.
            _du_plugin_dir="" _du_manifest="" _du_prim_path="" _du_resolved=""
            _du_plugin_dir="$(resolve_stage_plugin \
                "$_ust" "$plugins_root" 2>/dev/null || true)"
            if [[ -n "$_du_plugin_dir" ]]; then
                _inputs_stage_manifest_v _du_manifest "$_ust" || _du_manifest=""
                _verdict_primary_output_path_v _du_prim_path \
                    "$_du_manifest" 2>/dev/null || true
                if [[ -n "$_du_prim_path" ]]; then
                    _verdict_resolve_path_v _du_resolved \
                        "$_du_prim_path" "$state_dir"
                    # Security (#1805): reject paths outside artifact_dir.
                    [[ "$_du_resolved" == "${state_dir}/artifacts"/* ]] \
                        || _du_resolved=""
                    if [[ ! -s "$_du_resolved" ]]; then
                        echo "error: resume: stage '$_ust' is marked complete but its primary artifact is absent after rehydration (expected: $_du_resolved)" >&2
                        _rn_next="return:1"; return 0
                    fi
                fi
            fi
            info "Skipping already-complete stage: $_ust"
            _rn_next="continue"; return 0
        fi
    fi
    # ADR-006 §3.6 / #1805 (SPEC-3): --from-stage — skip leaf
    # stages that precede the named target stage. Mirrors the
    # skip_until_stage guard in the linear-loop path below.
    if [[ -n "$skip_until_stage" && "$_ust" != "$skip_until_stage" ]]; then
        info "Skipping stage: $_ust (awaiting $skip_until_stage)"
        _rn_next="continue"; return 0
    fi
    # ADR-006 / #1805 (DSFSTG-3): clear skip_until_stage AND resume_mode
    # so the resume skip guard does not activate for stages after <s> in
    # combined --resume --from-stage mode.
    [[ -n "$skip_until_stage" ]] && { skip_until_stage=""; resume_mode=false; }
    # Re-enter the legacy loop for a single stage by re-using
    # active_stages — simplest correct path: run that stage's
    # body inline via cycle_dispatch_stage (gives same plugin
    # path); then mirror state writes the original loop does.
    eb_emit_event "stage.start" "stage=$_ust" \
        || { _r=$?; warn "eb_emit_event stage.start failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
    _RUNNER_STAGE_START_MS[$_ust]="$(_runner_now_ms)"
    _render_stage_divider "$_ust"
    _sc="$(_stage_color "$_ust")"
    _ts="$(_runner_now_short)"
    echo -e "${CYAN}${BOLD}▸${RESET} Running stage: ${_sc}${BOLD}${_ust}${RESET}  ${DIM}(started ${_ts})${RESET}" >&2
    export ZBUILD_CURRENT_STAGE="$_ust"
    # #682: linear stage in cycle-aware dispatch — cardinal label.
    export ZBUILD_STAGE_IO_SEQ_LABEL="$_runner_cardinal"
    set +e; cycle_dispatch_stage "$_ust" 0 "$state_file"; _rc=$?; set -e
    unset ZBUILD_CURRENT_STAGE ZBUILD_STAGE_IO_SEQ_LABEL
    if [[ $_rc -ne 0 ]]; then
        _update_stage_status "$state_file" "$_ust" "failed"
        # #1024 / #1850: a recorded abort word (an unavailable
        # model, a signal) ends the run on its own terms.
        if ! _zbuild_propagate_abort "$_rc"; then
            eb_emit_event "stage.fail" "stage=$_ust" "rc=$_rc" \
                || { _r=$?; warn "eb_emit_event stage.fail failed (rc=$_r)"; true; }
            _runner_end_on_abort "$state_file" "stage=$_ust" || true
            _rn_next="return:1"; return 0
        fi
        _set_pipeline_status "$state_file" "interrupted"
        eb_emit_event "stage.fail" "stage=$_ust" "rc=$_rc" \
            || { _r=$?; warn "eb_emit_event stage.fail failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
        # #2582 (ADR-054 §6): a stage whose outcome halts the
        # run (misconfigured, broken) is named, with its reason.
        # Only in the stage's own words: an engine code (router_…)
        # keeps the words it had (ADR-068 §8).
        _ust_stop=""
        if [[ "${_CYCLE_DISPATCH_DISPOSITION:-}" == misconfigured || "${_CYCLE_DISPATCH_DISPOSITION:-}" == broken ]] \
           && [[ "${_CYCLE_DISPATCH_REASON:-}" != router_* ]]; then
            _runner_stage_stop_word_v _ust_stop "$_ust" "${_CYCLE_DISPATCH_REASON:-}"
            _RUNNER_END_REASON="$_ust_stop"
            _zbuild_runner_write_llm_abort "$state_file" "$_ust_stop" "" || true
        fi
        eb_emit_event "pipeline.end" "status=failed" "stage=$_ust" "rc=$_rc" \
            ${_ust_stop:+"reason=$_ust_stop"} \
            "run_id=$_runner_run_id" "issue=$_runner_issue" \
            || { _r=$?; warn "eb_emit_event pipeline.end status=failed failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
        _render_pipeline_end "failed" "$_ust" "$_rc"
        _runner_ended=true
        if [[ -n "$_ust_stop" ]]; then error "Stage $_ust: the run $(run_end_words "$_ust_stop" 0)"
        else error "Stage $_ust failed (rc=$_rc)"; fi
        _rn_next="return:1"; return 0
    fi
    if _runner_leaf_contract_halt "$state_file" "$_ust" "${_CYCLE_DISPATCH_REASON:-}"; then
        _rn_next="return:1"; return 0
    fi
    if _runner_leaf_verdict_halt "$state_file" "$_ust" "${_CYCLE_DISPATCH_VERDICT:-pass}" \
            "${_CYCLE_DISPATCH_VERDICT_RAW:-}"; then
        _rn_next="return:1"; return 0
    fi
    _update_stage_status "$state_file" "$_ust" "complete"
    _zbuild_state_set_stage_verdict "$state_file" "$_ust" "${_CYCLE_DISPATCH_VERDICT:-pass}"
    eb_emit_event "stage.complete" "stage=$_ust" "verdict=${_CYCLE_DISPATCH_VERDICT:-pass}" \
        || { _r=$?; warn "eb_emit_event stage.complete failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
    # #1878: the LIVE leaf path. Under simple.yaml intake, plan,
    # impact and pr complete here — the legacy loop's copy of this
    # call has never executed for any shipped template (#1807).
    _runner_snapshot_artifacts "$state_dir" "$_ust"
    return 0
}
