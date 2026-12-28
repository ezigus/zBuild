#!/usr/bin/env bash
# Part of: core/pipeline/cycle-orchestrator.sh
# core/pipeline/cycle-member-run.sh — _cycle_iter_dispatch's run steps (a nested
# loop, a map group, a plain member), each a function of its own (#2743,
# ADR-065 §6). They run in _cycle_iter_dispatch's scope and use its locals
# (s, iter, state_file, rc, verdict, status, blob, fail, ...).
# Each returns 0 and is called bare, so the caller's errexit acts inside it as
# it did inline; what the member loop does next is in _ci_next: continue,
# break or return:<code> (empty: go on).
# Sourced library: inherits the caller's shell options; do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # _cycle_iter_dispatch's locals, set and read across its steps

# _cycle_member_nested — a member that is itself a loop: run it, then map how it
# ended onto this round.
_cycle_member_nested() {
    set +e
    # Wave 19-B (#718): set ZBUILD_SEQ_PREFIX to this member's label so
    # the nested cycle's children inherit the full path
    # ("<outer_prefix>.<outer_iter>.<outer_pos>"). Save the prior prefix
    # and restore it on return so sibling members of THIS cycle keep
    # using the outer prefix.
    local _prior_seq_prefix_set=0 _prior_seq_prefix=""
    if [[ -n "${ZBUILD_SEQ_PREFIX+x}" ]]; then
        _prior_seq_prefix_set=1
        _prior_seq_prefix="$ZBUILD_SEQ_PREFIX"
    fi
    export ZBUILD_SEQ_PREFIX="$_member_label"
    # Save outer cycle's state — recursion clobbers _CYCLE_* globals.
    local _outer_cid="$_CYCLE_TRAP_CYCLE_ID"
    local _outer_iter="$_CYCLE_TRAP_ITER"
    local _outer_max="$_CYCLE_MAX_ITER"
    local _outer_on_max="$_CYCLE_ON_MAX"
    local -a _outer_stages=( "${_CYCLE_STAGES[@]}" )
    # #2271 (ADR-068): what the inner loop does when it runs out of
    # rounds decides whether this outer round may carry on past it.
    local _inner_on_max_var="_TPL_CYCLE_ON_MAX_${s//-/_}"
    local _inner_on_max="${!_inner_on_max_var:-continue}"
    # #2640: this outer round's passed members, and the member it held
    # back (none yet) — the inner loop keeps its own rounds' records.
    local _outer_passed="$_CYCLE_ROUND_PASSED" _outer_broke="${_CYCLE_ROUND_BROKE:-}" _outer_broke_any="${_CYCLE_ROUND_BROKE_ANY:-}" _outer_not_run="${_CYCLE_ITER_NOT_RUN:-}" _outer_skip="${_CYCLE_ROUND_SKIPPED:-}"
    _CYCLE_NEST_DEPTH=$(( ${_CYCLE_NEST_DEPTH:-0} + 1 ))
    cycle_orchestrator_run "$s" "$state_dir" "$state_file"
    rc=$?
    local _inner_broke="${_CYCLE_ROUND_BROKE_ANY:-}${_CYCLE_ITER_NOT_RUN:-}"
    _CYCLE_ROUND_PASSED="$_outer_passed"; _CYCLE_ROUND_BROKE="$_outer_broke"; _CYCLE_ROUND_BROKE_ANY="$_outer_broke_any"; _CYCLE_ITER_NOT_RUN="$_outer_not_run"; _CYCLE_ROUND_SKIPPED="$_outer_skip"
    local _inner_outcome="${_CYCLE_LAST_OUTCOME:-}" _inner_halt="${_CYCLE_LAST_MEMBER_HALT:-}"
    # #2543: whether the inner loop's last round was ended for an
    # earlier member; this outer round has ended no round yet.
    local _inner_ended_earlier="${_CYCLE_ITER_ENDED_FOR_EARLIER:-0}"
    _CYCLE_ITER_ENDED_FOR_EARLIER=0
    _CYCLE_NEST_DEPTH=$(( _CYCLE_NEST_DEPTH - 1 ))
    # Wave 19-B (#718): restore prior seq prefix BEFORE any return path
    # (verdict normal, or an inner loop that stops the run). Prefix must
    # not leak to sibling members of THIS cycle or to callers above.
    if [[ $_prior_seq_prefix_set -eq 1 ]]; then
        export ZBUILD_SEQ_PREFIX="$_prior_seq_prefix"
    else
        unset ZBUILD_SEQ_PREFIX
    fi
    # Restore outer state for verdict bookkeeping and outer feedback
    # wiring (so the outer's _cycle_apply_feedback at iter end sees
    # its own edges, not the inner cycle's).
    _CYCLE_TRAP_CYCLE_ID="$_outer_cid"
    _CYCLE_TRAP_ITER="$_outer_iter"
    _CYCLE_MAX_ITER="$_outer_max"
    _CYCLE_ON_MAX="$_outer_on_max"
    _CYCLE_STAGES=( "${_outer_stages[@]}" )
    local _inner_reason="${_CYCLE_LAST_TERMINATED_REASON:-}"
    # #2271 (ADR-068): an inner loop that ends without converging ends
    # this outer round when it may not be carried past — it declares
    # `on_max: halt`, or it ran out with tests failing (`failed`). The
    # outer loop then goes round from the top, each inner loop with a
    # fresh counter. With no outer rounds left, `failed` still stops the
    # run.
    # #1850: which inner endings stop the run is read from the inner
    # loop's outcome and reason, not an rc: an abort; `failed` on the
    # last round.
    local _end_round=0 _inner_stops=""
    case "$_inner_outcome" in
        converged) ;;
        aborted) _inner_stops="aborted" ;;
        interrupted) [[ "$_inner_on_max" == "halt" ]] && _end_round=1 ;;
        failed)
            # A member that halts the run (broken, misconfigured) stops
            # it here: going round would only repeat it, and the next
            # stage would be blamed (#1801 run 40390919951).
            if [[ -n "$_inner_halt" ]]; then _inner_stops="failed"
            elif (( iter < _CYCLE_MAX_ITER )); then _end_round=1
            else _inner_stops="failed"; fi ;;
        *) [[ "$_inner_on_max" == "halt" ]] && _end_round=1 ;;
    esac
    # #1822: the same leak Wave 19-C-2 (#726) fixed for the verdict
    # channel, one channel over. The inner run dispatches its own leaf
    # members, each publishing _CYCLE_DISPATCH_DISPOSITION; on return the
    # outer would emit this nested-cycle member's dispatch event carrying
    # the INNER cycle's last leaf disposition. A nested cycle is not a
    # plugin and declares no disposition — empty is the honest value.
    _CYCLE_DISPATCH_DISPOSITION=""
    _CYCLE_DISPATCH_DATA_KIND=""
    [[ $_had_e -eq 1 ]] && set -e
    # Map how the nested cycle ended → outer verdict/status.
    # Wave 19-C-2 (#726): set RAW symmetrically with the classified
    # VERDICT so the outer's blob entry for this nested-cycle member
    # has both channels populated. Without this, _CYCLE_DISPATCH_VERDICT_RAW
    # would carry whatever the inner cycle's LAST stage published,
    # leaking inner state into the outer cycle's blob. The outer's
    # predicate (line 870+) reads RAW first, so a leaked inner value
    # would corrupt the outer's verdict accumulation. The nested
    # cycle's own predicates already terminated correctly; the
    # outer's perspective on this member is "converged pass" or
    # "failed fail" (otherwise).
    # Wave 19-D-1 (#731/#734 Copilot review): emit
    # cycle.member.dispatch.complete BEFORE returning on an inner ending
    # that stops the run, so the documented start+complete pairing
    # holds on those paths too. Without this, forensics see a start
    # with no matching complete and cannot reconstruct the
    # dispatched-but-aborted sequence.
    case "$_inner_stops" in
        aborted)
           # An abort (cycle_abort, a signal, an unavailable model)
           # propagates outward immediately; its word stays recorded.
           local _ab_word; _ab_word="$(_zbuild_abort_reason)"
           [[ -n "$_ab_word" ]] || _zbuild_abort cycle_abort || true
           case "$_inner_reason" in
               cycle_abort|aborted) _CYCLE_LAST_TERMINATED_REASON="$_inner_reason"
                   _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$_inner_reason" "aborted"
                   _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "$_inner_reason" || true ;;
               *)  # #2271: an unavailable or rate-limited model call stops
                   # the run — going round would only repeat it.
                   _CYCLE_LAST_TERMINATED_REASON="${_inner_reason:-}"
                   _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_reason:-aborted}" "failed"
                   _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_reason:-aborted}" || true ;;
           esac
           _cycle_clear_traps
           _CYCLE_ITER_OUTCOME="aborted"
           _ci_next="return:1"; return 0 ;;
        failed)
           # blocking_member_failure propagates outward; a member's halt
           # keeps its own words, so the run says what stopped it.
           _CYCLE_LAST_TERMINATED_REASON="${_inner_halt:-blocking_member_failure}"
           _CYCLE_LAST_MEMBER_HALT="$_inner_halt"
           _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_halt:-blocking_member_failure}" "failed"
           _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_halt:-blocking_member_failure}" || true
           _cycle_clear_traps
           _CYCLE_ITER_OUTCOME="failed"
           _ci_next="return:1"; return 0 ;;
        blocked)
           # #2271: a nested loop that is blocked stops the run — going
           # round would only repeat it. Its reason travels with it.
           _CYCLE_LAST_TERMINATED_REASON="${_inner_reason:-blocked}"
           _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_reason:-blocked}" "failed"
           _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_reason:-blocked}" || true
           _cycle_clear_traps
           _CYCLE_ITER_OUTCOME="interrupted"
           _ci_next="return:1"; return 0 ;;
    esac
    if [[ "$_inner_outcome" == "converged" ]]; then
        _CYCLE_DISPATCH_VERDICT="pass"
        _CYCLE_DISPATCH_VERDICT_RAW="pass"
        _CYCLE_DISPATCH_STATUS="complete"
    else
        _CYCLE_DISPATCH_VERDICT="fail"
        _CYCLE_DISPATCH_VERDICT_RAW="fail"
        _CYCLE_DISPATCH_STATUS="failed"
    fi
    verdict="$_CYCLE_DISPATCH_VERDICT"
    status="$_CYCLE_DISPATCH_STATUS"
    blob="$(jq -c --arg s "$s" --arg v "$verdict" --arg st "$status" \
        '. + {($s): {verdict:$v, status:$st}}' <<< "$blob" 2>/dev/null)" || blob="{}"
    _cycle_round_note "$s" "$verdict" "$status"
    # Unconverged, it still finished: broke only if its last round did (ADR-021 §4).
    [[ -n "$_inner_broke" ]] || { _CYCLE_ROUND_BROKE_ANY=" ${_CYCLE_ROUND_BROKE_ANY:-}"; _CYCLE_ROUND_BROKE_ANY="${_CYCLE_ROUND_BROKE_ANY// $s / }"; _CYCLE_ROUND_BROKE_ANY="${_CYCLE_ROUND_BROKE_ANY# }"; }
    if [[ $rc -ne 0 ]]; then
        fail=$(( fail + 1 ))
    fi
    # Wave 19-D-1 (#731): nested-cycle dispatch.complete with verdict
    # mapped from how the nested cycle ended.
    _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
    _cycle_state_write_member_atomic "$state_file" "$s" "$_CYCLE_DISPATCH_STATUS" "$_CYCLE_DISPATCH_VERDICT" || true
    # ADR-021 §2: a member the template names ends the run when it does
    # not pass — an inner loop as much as a stage. An inner loop that
    # itself stopped on a member it names keeps that member's name.
    local _sr_nvar="_TPL_CYCLE_STOP_RUN_${_CYCLE_TRAP_CYCLE_ID//-/_}"
    if [[ " ${!_sr_nvar:-} " == *" $s "* ]] && _cycle_failed "$status" "$verdict" "$s"; then   # C2; the inner loop's own end reason kept
        # #2543 (ADR-021 §2): an inner loop out of rounds on a round a
        # member ended for an earlier member has a finding only a stage
        # before it can fix, and its rounds could not reach it. While
        # this loop has rounds, it goes round instead of ending the run.
        if [[ "$_inner_ended_earlier" == 1 && "$_inner_reason" != out_of_tries:?* ]] \
            && (( iter < _CYCLE_MAX_ITER )); then
            _cycle_emit "cycle.round.ended_early" "iter=$iter" "stage=$s" \
                "reason=inner_loop_ended_for_earlier" 2>/dev/null || true
            _ci_next="break"; return 0
        fi
        _CYCLE_STOP_RUN_MEMBER="$s"
        [[ "$_inner_reason" == out_of_tries:?* ]] && _CYCLE_STOP_RUN_MEMBER="${_inner_reason#out_of_tries:}"
        _ci_next="break"; return 0
    fi
    if [[ $_end_round -eq 1 ]]; then
        _cycle_emit "cycle.round.ended_early" "iter=$iter" "stage=$s" \
            "reason=inner_loop_unconverged" 2>/dev/null || true
        _ci_next="break"; return 0
    fi
    _ci_next="continue"; return 0
}

# _cycle_member_map — a member that is a map group: run every element.
_cycle_member_map() {
    if ! declare -F map_group_run >/dev/null 2>&1; then
        error "cycle_orchestrator: map member '$s' but the map strategy is not loaded"
        _cycle_emit "cycle.config.invalid" "iter=$iter" "stage=$s" \
            "reason=no_map_strategy"
        [[ $_had_e -eq 1 ]] && set -e
        _CYCLE_ITER_OUTCOME="error"
        _ci_next="return:1"; return 0
    fi
    set +e
    local _prior_seq_prefix_set=0 _prior_seq_prefix=""
    if [[ -n "${ZBUILD_SEQ_PREFIX+x}" ]]; then
        _prior_seq_prefix_set=1
        _prior_seq_prefix="$ZBUILD_SEQ_PREFIX"
    fi
    export ZBUILD_SEQ_PREFIX="$_member_label"
    eb_emit_event "map.group.start" "group=$s" 2>/dev/null || true
    map_group_run "$s" "$state_file" "${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT:-}/plugins}"
    rc=$?
    if [[ $_prior_seq_prefix_set -eq 1 ]]; then
        export ZBUILD_SEQ_PREFIX="$_prior_seq_prefix"
    else
        unset ZBUILD_SEQ_PREFIX
    fi
    _cycle_install_traps
    [[ $_had_e -eq 1 ]] && set -e
    eb_emit_event "map.group.complete" "group=$s" \
        "verdict=$(_map_group_verdict 2>/dev/null || printf 'fail')" 2>/dev/null || true
    if ! _zbuild_propagate_abort "$rc"; then
        _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "aborted" "aborted"
        _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
        _cycle_clear_traps
        _CYCLE_ITER_OUTCOME="aborted"
        _ci_next="return:1"; return 0
    fi
    local _mg_stop=""
    if [[ $rc -ne 0 ]]; then
        _mg_stop="the group could not run (${_ZB_MAP_ERROR:-failed})"
    elif [[ -n "${_ZB_MAP_HALTED:-}" ]]; then
        _mg_stop="$_ZB_MAP_HALTED"
    fi
    # Audit C2: the group failed only when a lens broke (did not finish);
    # what the lenses found is records, which keep the loop going.
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"   # the lenses' words not read
    if [[ -n "$_mg_stop" || -n "${_ZB_MAP_UNFINISHED:-}" ]]; then
        _CYCLE_DISPATCH_VERDICT="error"; _CYCLE_DISPATCH_STATUS="failed"; fail=$(( fail + 1 ))
    fi
    _CYCLE_DISPATCH_VERDICT_RAW="$_CYCLE_DISPATCH_VERDICT"
    verdict="$_CYCLE_DISPATCH_VERDICT"
    status="$_CYCLE_DISPATCH_STATUS"
    blob="$(jq -c --arg s "$s" --arg v "$verdict" --arg st "$status" \
        '. + {($s): {verdict:$v, status:$st}}' <<< "$blob" 2>/dev/null)" || blob="{}"
    _cycle_round_note "$s" "$verdict" "$status"
    _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
    _cycle_state_write_member_atomic "$state_file" "$s" "$_CYCLE_DISPATCH_STATUS" "$_CYCLE_DISPATCH_VERDICT" || true
    if [[ -n "$_mg_stop" ]]; then
        error "cycle_orchestrator: '$s': run stopped — $_mg_stop"
        _CYCLE_STOP_RUN_MEMBER="$s"; _CYCLE_STOP_RUN_REASON="$_mg_stop"
        _ci_next="break"; return 0
    fi
    [[ -n "${_ZB_MAP_UNFINISHED:-}" ]] && warn "cycle_orchestrator: '$s': $_ZB_MAP_UNFINISHED"
    _ci_next="continue"; return 0
}

# _cycle_member_leaf — a plain member: dispatch it, record its verdict, and stop
# the round or the run when it says so.
_cycle_member_leaf() {
    # ─── ADR-021 G3: per-stage max_turns escalation (#812) ───────────
    # If a previous iter recorded a router timeout for this stage,
    # capture the original (pre-bump) budget so escalation math stays
    # anchored. Then export ZBUILD_ROUTER_MAX_TURNS_OVERRIDE = round
    # (base * 1.5), capped at base * 2. The router's resolver checks
    # this OVERRIDE first (route.sh _route_resolve_max_turns). We
    # unset the override after dispatch so it doesn't leak to sibling
    # members of THIS iter.
    local _g3_prior_override_set=0 _g3_prior_override=""
    if [[ -n "${ZBUILD_ROUTER_MAX_TURNS_OVERRIDE+x}" ]]; then
        _g3_prior_override_set=1
        _g3_prior_override="$ZBUILD_ROUTER_MAX_TURNS_OVERRIDE"
    fi
    if [[ "${_CYCLE_TIMEOUT_RUN[$s]:-0}" -ge 1 ]] \
        && [[ -n "${_CYCLE_TURNS_BASE[$s]:-}" ]]; then
        local _g3_base="${_CYCLE_TURNS_BASE[$s]}"
        # Escalate +50% rounded, cap at 2× base. base is >0: a stage with
        # no limit (0, the resolver's default, #2458) records no base.
        local _g3_bumped=$(( _g3_base + (_g3_base / 2) ))
        local _g3_cap=$(( _g3_base * 2 ))
        [[ $_g3_bumped -gt $_g3_cap ]] && _g3_bumped=$_g3_cap
        [[ $_g3_bumped -lt 1 ]] && _g3_bumped=1
        export ZBUILD_ROUTER_MAX_TURNS_OVERRIDE="$_g3_bumped"
        eb_emit_event "cycle.member.max_turns.escalated" \
            "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" \
            "iter=$iter" "stage=$s" \
            "base=$_g3_base" "bumped=$_g3_bumped" "cap=$_g3_cap" 2>/dev/null || true
    fi

    set +e
    cycle_dispatch_stage "$s" "$iter" "$state_file"
    rc=$?
    # Restore caller's errexit if they had it on
    [[ $_had_e -eq 1 ]] && set -e

    # Restore the prior G3 override state (if any) so this stage's
    # bump doesn't bleed into the next sibling member's dispatch.
    if [[ $_g3_prior_override_set -eq 1 ]]; then
        export ZBUILD_ROUTER_MAX_TURNS_OVERRIDE="$_g3_prior_override"
    else
        unset ZBUILD_ROUTER_MAX_TURNS_OVERRIDE
    fi
    # ADR-021 (Wave 15-B #684) post-flight: a failed child with an abort
    # recorded (a signal, an unavailable model — the word, #1850) ends this
    # iteration; the runner reads the word and ends the run.
    # Copilot P1 on #693: called in an `if`, never as a bare command after
    # the `set -e` restore above, which could end the function under
    # errexit before the explicit `return` ran.
    # Wave 19-D-1 (#731/#734 Copilot review): emit dispatch.complete
    # BEFORE propagating the abort so the start+complete pairing holds.
    # The RAW verdict isn't yet read (predicate-blob update happens
    # BELOW), so report "aborted" as both verdict and status.
    if ! _zbuild_propagate_abort "$rc"; then
        _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "aborted" "aborted"
        # #1800: the leaf branch's own abort propagation. Pairs the state
        # write with the event on the same terms as the nested-cycle and
        # map-group propagate-outward paths.
        _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
        _CYCLE_ITER_OUTCOME="aborted"
        _ci_next="return:1"; return 0
    fi
    # Wave 19-A (#717): the round's blob holds the RAW verdict, else the
    # classified one (a dispatch that publishes no raw channel); the
    # classified value stays what .stage_verdicts and stage.complete carry.
    verdict="${_CYCLE_DISPATCH_VERDICT_RAW:-${_CYCLE_DISPATCH_VERDICT:-}}"
    status="${_CYCLE_DISPATCH_STATUS:-}"
    if [[ -z "$verdict" ]]; then
        verdict="missing"
    fi
    if [[ -z "$status" ]]; then
        status="missing"
    fi
    blob="$(jq -c --arg s "$s" --arg v "$verdict" --arg st "$status" \
        --arg d "${_CYCLE_DISPATCH_DISPOSITION:-}" --arg k "${_CYCLE_DISPATCH_DATA_KIND:-}" \
        --arg r "${_CYCLE_DISPATCH_REASON:-}" \
        --argjson rp "$(jq -c 'if type == "object" then . else {} end' <<< "${_CYCLE_DISPATCH_REPORT:-{\}}" 2>/dev/null || printf '{}')" \
        '. + {($s): {verdict:$v, status:$st, disposition:$d, kind:$k, reason:$r, report:$rp}}' <<< "$blob" 2>/dev/null)" || blob="{}"
    _cycle_round_note "$s" "$verdict" "$status"
    if [[ $rc -ne 0 ]]; then
        fail=$(( fail + 1 ))
    fi
    # Wave 19-D-1 (#731): leaf-dispatch complete event. Mirrors the
    # nested-cycle path above. Reports the RAW verdict (the value
    # already used in the predicate-evaluation blob), the rc the
    # dispatch returned, and the status string.
    _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
    # Persist classified verdict+status to the top-level stage maps so all
    # dispatched cycle members appear in stage_statuses / stage_verdicts.
    # Uses _CYCLE_DISPATCH_VERDICT (classified) not the raw `verdict` local.
    # Falls back to "missing" on the same terms as the predicate blob above:
    # a hook that publishes only the raw channel would otherwise write an
    # empty string here while the blob reads "missing", and the two records
    # of the same dispatch would disagree.
    _cycle_state_write_member_atomic "$state_file" "$s" \
        "${_CYCLE_DISPATCH_STATUS:-missing}" "${_CYCLE_DISPATCH_VERDICT:-missing}" || true

    # ADR-021 §2 (#2474): a member that failed on a finding only an earlier
    # member can fix ends this round; the later members do not run and the
    # loop goes round from the top. Nothing jumps backwards.
    # The report is JSON, read however it is spaced (review #2475).
    if [[ "${_CYCLE_DISPATCH_REPORT:-}" =~ \"ends_round\"[[:space:]]*:[[:space:]]*true ]]; then   # its word not read (C2)
        _CYCLE_ITER_ENDED_FOR_EARLIER=1
        _cycle_emit "cycle.member.ends_round" "iter=$iter" "stage=$s" \
            "reason=${_CYCLE_DISPATCH_REASON:-}"
        _ci_next="break"; return 0
    fi

    # CQ-3 / ADR-027 (#863): blocking member enforcement. If the member
    # is in the ADR-027 blocking table and returned non-zero, halt the
    # cycle immediately (`failed`) so the pipeline can emit status=failed.
    # #2187: a member whose disposition halts the run stops the cycle here,
    # through the same terminal path, naming the word and the reason.
    local _halt_why=""
    _halt_why="$(_cycle_member_halt_reason 2>/dev/null)" || _halt_why=""
    # #2607 (ADR-054 §5): a member's stop leaves the runner as a leaf
    # stage's does — named and cleaned, never its raw reason.
    if [[ -n "$_halt_why" ]] && declare -F _runner_stage_stop_word_v >/dev/null 2>&1; then
        _runner_stage_stop_word_v _halt_why "$s" "${_CYCLE_DISPATCH_REASON:-}"
    fi
    if [[ -n "$_halt_why" ]] || { [[ $rc -ne 0 ]] && _cycle_member_is_blocking "$s"; }; then
        _cycle_emit "cycle.member.blocking_failure" \
            "iter=$iter" "stage=$s" "rc=$rc" "reason=${_halt_why:-blocking_member}"
        _CYCLE_LAST_TERMINATED_REASON="${_halt_why:-blocking_member_failure}"
        # ADR-021 §2 (amended 2026-10-26): a member whose result halts the
        # run stops the loops around this one too; they read it here.
        _CYCLE_LAST_MEMBER_HALT="$_halt_why"
        _CYCLE_LAST_VERDICTS_BLOB="$blob"
        _CYCLE_LAST_FAILURE_COUNT="$fail"
        [[ $_had_e -eq 1 ]] && set -e
        _CYCLE_ITER_OUTCOME="failed"
        _ci_next="return:1"; return 0
    fi

    # ─── ADR-021 G2 abandon REMOVED (#1208); G3 escalation retained ──
    # ADR-021 G2 used to ABANDON the cycle (return 4) on the 2nd consecutive
    # router_timeout/oom member dispatch. Issue #1208 reverses that: a timeout
    # is NEVER fatal — the ONLY fatal condition is the cycle exhausting
    # max_iterations without a clean, passing convergence. So the fast-abandon
    # is gone; a timed-out attempt simply consumes an iteration and the cycle
    # retries (each attempt is cheap — the build self-yields on an empty diff).
    # We KEEP the per-member timeout counter + G3 max_turns base capture (a
    # "needs more turns" escalation is still helpful and non-fatal) and the
    # cycle.member.timeout event for forensics. NB: with #1208 Changes 1-2 a
    # build timeout now surfaces as verdict=did_not_finish (not verdict=error
    # reason=router_timeout), so for the build/test cycle this branch is
    # largely dormant; it stays intact for any member that still reports an
    # error-class router_timeout/oom so G3 escalation continues to work.
    local _g2_reason="${_CYCLE_DISPATCH_REASON:-}"
    # #2458: running out of turns is a budget running out, as a timeout is —
    # it is counted as one.
    if [[ "$verdict" == "error" ]] && \
       [[ "$_g2_reason" == "router_timeout" || "$_g2_reason" == "router_oom_kill" \
          || "$_g2_reason" == "router_out_of_turns" ]]; then
        _CYCLE_TIMEOUT_RUN["$s"]=$(( ${_CYCLE_TIMEOUT_RUN["$s"]:-0} + 1 ))
        # Sync to persist map so the incremented count survives re-entry.
        _CYCLE_TIMEOUT_RUN_PERSIST["${_CYCLE_TRAP_CYCLE_ID}:$s"]="${_CYCLE_TIMEOUT_RUN[$s]}"
        # ADR-021 G3: capture max_turns base on FIRST timeout so the
        # next iter dispatches with an escalated budget. If a per-stage
        # template override exists, use it; otherwise fall back to env;
        # otherwise the compile-time default (25). Calling the template
        # helper directly (mirrors _route_resolve_max_turns logic) so the
        # captured base is the actual budget that was just exhausted.
        # #2458: the base is the stage's real limit, from the router's own
        # resolver (template > env > plugin > none). A stage with no limit
        # (0) has none to raise and keeps none — #1805 run 41489923219 read
        # build's "no limit" as 25 and ran its next round on 37 turns.
        if [[ -z "${_CYCLE_TURNS_BASE[$s]:-}" ]]; then
            local _g3_capture=""
            _cycle_stage_max_turns_v _g3_capture "$s"
            if [[ "$_g3_capture" =~ ^[0-9]+$ && "$_g3_capture" -gt 0 ]]; then
                _CYCLE_TURNS_BASE["$s"]="$_g3_capture"
                _CYCLE_TURNS_BASE_PERSIST["${_CYCLE_TRAP_CYCLE_ID}:$s"]="$_g3_capture"
            fi
        fi
        eb_emit_event "cycle.member.timeout" \
            "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" \
            "iter=$iter" "stage=$s" \
            "reason=$_g2_reason" \
            "consecutive=${_CYCLE_TIMEOUT_RUN[$s]}" 2>/dev/null || true
        # #1208: no abandon here — a timeout is not fatal; the loop goes round.
    else
        # Only consecutive timeouts count: any other dispatch resets them.
        _CYCLE_TIMEOUT_RUN["$s"]=0
        _CYCLE_TIMEOUT_RUN_PERSIST["${_CYCLE_TRAP_CYCLE_ID}:$s"]=0
        # ADR-021 G3: a later timeout re-anchors from the current budget.
        unset "_CYCLE_TURNS_BASE[$s]"
        unset "_CYCLE_TURNS_BASE_PERSIST[${_CYCLE_TRAP_CYCLE_ID}:$s]"
    fi
    # ADR-021 §2, §8: a named member that failed (C2) ends the run, as does (C3) one
    # whose manifest says stops_run when something waits on it; it has had its re-runs.
    local _sr_var="_TPL_CYCLE_STOP_RUN_${_CYCLE_TRAP_CYCLE_ID//-/_}" _sr_st="${_CYCLE_DISPATCH_STATUS:-}" _sr_n="" _sr_p=""; (( rc == 0 )) || _sr_st=failed
    [[ " ${!_sr_var:-} " == *" $s "* ]] && _sr_n=1
    zb_stage_stops_run "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "$s" && _sr_p=1
    if [[ -n "$_sr_n$_sr_p" ]] && _cycle_failed "$_sr_st" "${_CYCLE_DISPATCH_VERDICT:-}" "$s"; then
        # It did not break: say what it left open (person_needed: what only a person can fix), or why the records failed.
        if [[ "$_sr_st" == complete && "${_CYCLE_DISPATCH_VERDICT:-}" != error ]]; then
            _CYCLE_STOP_RUN_END="records_unreadable: $_ZB_STAGE_FAILED_WHY"
            [[ "$_ZB_STAGE_FAILED_WHY" == "still waiting on it: "* ]] && _CYCLE_STOP_RUN_END="stage_open:$s"
            [[ -n "$_sr_p" && "$_CYCLE_STOP_RUN_END" == stage_open:* ]] && _CYCLE_STOP_RUN_END="person_needed:$s"
        fi
        [[ -n "$_sr_n" || "$_CYCLE_STOP_RUN_END" == person_needed:* ]] && { _CYCLE_STOP_RUN_MEMBER="$s"; _ci_next="break"; return 0; }
        _CYCLE_STOP_RUN_END=""
    fi
    return 0
}
