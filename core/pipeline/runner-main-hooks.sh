#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh
# core/pipeline/runner-main-hooks.sh — runner main's steps, each a function of its own (#2743,
# ADR-076 §5). They run in main's scope and use its locals. Each returns 0
# and is called bare, so errexit acts inside it as it did inline; what main
# does next is in _rn_next. Sourced library: do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # main's locals, set and read across its steps

# _runner_main_define_hooks — defines the loop hooks the orchestrator calls, when main reaches here.
_runner_main_define_hooks() {
    # cycle_dispatch_stage hook — F1 uses the same per-stage path that the
    # legacy stage loop uses. Returns the stage's rc; the orchestrator owns the
    # iteration semantics. Sets _CYCLE_DISPATCH_VERDICT / _CYCLE_DISPATCH_STATUS
    # so the orchestrator can read the loop's rounds.
    cycle_dispatch_stage() {
        local _cd_stage="$1" _cd_iter="$2" _cd_state="$3"
        _CYCLE_DISPATCH_VERDICT=""
        _CYCLE_DISPATCH_VERDICT_RAW=""
        _CYCLE_DISPATCH_STATUS=""
        _CYCLE_DISPATCH_REASON=""
        _CYCLE_DISPATCH_DISPOSITION=""
        _CYCLE_DISPATCH_REPORT="{}"
        _CYCLE_DISPATCH_DATA_KIND=""
        local _cd_plugin_dir _cd_rc=0
        # #1783: refresh the contract-reader snapshot before EVERY member, so a
        # gate reads the lib copy build just wrote rather than the previous
        # iteration's. No-op unless this run edits one of those libs.
        _runner_refresh_contract_snapshot "$state_dir" || true
        # ADR-078: the plugin the member's stage file names.
        _cd_plugin_dir="$(resolve_stage_plugin "$_cd_stage" "$plugins_root" 2>/dev/null || true)"
        if [[ -z "$_cd_plugin_dir" ]]; then
            _CYCLE_DISPATCH_VERDICT="error"
            _CYCLE_DISPATCH_VERDICT_RAW="error"
            _CYCLE_DISPATCH_STATUS="failed"
            # #2187 (ADR-054 §6a): the template names a stage no installed
            # plugin provides — the setup is wrong, which is `misconfigured`
            # (was `broken`, #1822). It halts the run either way.
            _CYCLE_DISPATCH_DISPOSITION="misconfigured"
            _CYCLE_DISPATCH_REASON="no installed plugin provides stage '$_cd_stage'"
            return 1
        fi
        # #1823 (ADR-054 §4): clear the throttle marker BEFORE dispatching, so a
        # marker found afterwards belongs to THIS member. A marker left by an
        # earlier stage would classify this member's unexplained failure as
        # `throttled`, and `throttled` retries — one rate limit would become a
        # retry loop on an unrelated defect.
        # #2439 (ADR-054 §6a): a stage whose outcome says retry is run again
        # inside plugin_hook_call, the one place every dispatch arm reaches;
        # what is read below is its last try.
        local _cd_manifest _cd_observation _cd_rate_limited
        _router_clear_throttle_marker
        # #2265: restore the CALLER's errexit, never force it on. A forced
        # `set -e` here undid the unit loop's `set +e`, so this function's
        # `return 1` ended the runner on the spot — every top-level stage
        # that failed died with no stage.fail and no pipeline.end (#1844 run
        # 37066147994's pr stage).
        local _cd_had_e=0; case $- in *e*) _cd_had_e=1 ;; esac
        # ADR-025 pre-flight at the hook call itself: a member that starts
        # after an abort is recorded does not make its model call (#1850 review).
        if ! _zbuild_check_abort; then
            _CYCLE_DISPATCH_STATUS="failed"
            return 1
        fi
        # stage.start for cycle members is emitted by _cycle_iter_dispatch in
        # cycle-orchestrator.sh (before this hook is called), keeping the
        # emission in one place and making it visible to test harnesses that
        # mock cycle_dispatch_stage.
        set +e; plugin_hook_call "$_cd_plugin_dir" run "$_cd_stage" "$_cd_state"; _cd_rc=$?
        [[ $_cd_had_e -eq 1 ]] && set -e
        _cd_manifest=""; _inputs_stage_manifest_v _cd_manifest "$_cd_stage" || _cd_manifest=""   # ADR-078
        # #1823: read the RAW wait status once, here. The observation is the one
        # fact worth keeping across the narrowing — it separates a stage that was
        # killed from one that is defective, and it is knowable only here.
        dispatch_rc_observation_v _cd_observation "$_cd_rc"
        # An `if`, not `[[ ... ]] && ...`: under errexit a failing && list is the
        # last command in the list and DOES trip it. (#1822 review finding.)
        _cd_rate_limited=0
        if _router_throttle_observed; then _cd_rate_limited=1; fi
        # The readers below take the RAW rc. That is not an oversight: every one
        # of them only ever tests `rc -ne 0`, which is identical for a raw 10 and
        # a narrowed 1, so narrowing before them would change nothing. The only
        # consumer of the distinction is this function's RETURN value, so the
        # narrowing happens there — after the readers, at the bottom.
        # _CYCLE_DISPATCH_VERDICT holds the CLASSIFIED verdict (pass|warn|fail|
        # unknown + structural-failure pass-through) — used for .stage_verdicts
        # persistence (state_helpers.sh: verdict_class contract) and the
        # `stage.complete verdict=...` event emitted at runner.sh:1309 in the
        # `stage:*` dispatch branch. Mutating this to raw values like "approve"
        # would silently break the indicator-glyph + stage.verdicts contract.
        # The readers run in this shell and share one parse of the result
        # (ADR-065 §5, round 9: each was its own $( ) before).
        runner_read_stage_verdict_v _CYCLE_DISPATCH_VERDICT "$state_dir" "$_cd_manifest" "$_cd_stage" "$_cd_rc" 2>/dev/null \
            || _CYCLE_DISPATCH_VERDICT="missing"
        # Wave 19-A (#717): _CYCLE_DISPATCH_VERDICT_RAW is the parallel RAW
        # verdict, read by a leaf stage's halt rule (_runner_leaf_verdict_halt);
        # a loop never reads a verdict (audit C1). Side-effect-free: the
        # classified call above emits the diagnostic events.
        runner_read_stage_verdict_raw_v _CYCLE_DISPATCH_VERDICT_RAW "$state_dir" "$_cd_manifest" "$_cd_stage" "$_cd_rc" 2>/dev/null \
            || _CYCLE_DISPATCH_VERDICT_RAW="missing"
        [[ -z "$_CYCLE_DISPATCH_VERDICT_RAW" ]] && _CYCLE_DISPATCH_VERDICT_RAW="missing"
        # ADR-029 G2 (#810): expose the .reason channel when verdict=error so
        # the cycle orchestrator can distinguish router_timeout / router_oom_kill
        # (infra-failure → counts toward fast-abandon threshold) from other
        # error reasons (don't burn the abandon budget).
        runner_read_stage_reason_v _CYCLE_DISPATCH_REASON "$state_dir" "$_cd_manifest" "$_cd_stage" "$_cd_rc" 2>/dev/null \
            || _CYCLE_DISPATCH_REASON=""
        # #1822 (ADR-054 §6): the recoverability channel. Empty for a v1 stage
        # (which declares no disposition), the declared word for a v2 one, and
        # `broken` when this dispatch died leaving nothing to read. Consumed by
        # the dispatch event; the response table that interprets it lives in
        # core/pipeline/disposition.sh, never in a plugin.
        runner_read_stage_disposition_v _CYCLE_DISPATCH_DISPOSITION "$state_dir" "$_cd_manifest" "$_cd_stage" "$_cd_rc" "$_cd_observation" "$_cd_rate_limited" 2>/dev/null \
            || _CYCLE_DISPATCH_DISPOSITION=""
        # #2189: what this member reported for the cycle to act on — read
        # off the member itself, never a stage's artifact by name.
        runner_read_stage_report_v _CYCLE_DISPATCH_REPORT "$state_dir" "$_cd_manifest" "$_cd_stage" "$_cd_rc" 2>/dev/null \
            || _CYCLE_DISPATCH_REPORT='{}'
        _runner_record_report "$state_dir" "$_cd_stage" "$_CYCLE_DISPATCH_REPORT"
        # ADR-054: read the data.build_kind field from the primary artifact so the
        # cycle orchestrator can distinguish the empty_diff resting point from a
        # true pass without reading the string "empty_diff" from the verdict channel.
        runner_read_stage_data_kind_v _CYCLE_DISPATCH_DATA_KIND "$state_dir" "$_cd_manifest" "$_cd_stage" || _CYCLE_DISPATCH_DATA_KIND=""
        # A halting disposition is announced rather than inferred. The table
        # guarantees nothing both halts and retries, so this cannot change which
        # branch is taken — its job is that an operator reading the log sees the
        # engine DECIDED to stop, and on which word, instead of reconstructing it
        # from an rc. It is also what gives `disposition_halts` a caller on the
        # dispatch path, which is the gap #1887 exists to close.
        # A word off the list also "halts" (it fails closed, #1850) but is
        # reported as a contract violation, not announced as a decision here.
        if [[ -n "$_CYCLE_DISPATCH_DISPOSITION" ]] \
           && disposition_is_valid "$_CYCLE_DISPATCH_DISPOSITION" 2>/dev/null \
           && disposition_halts "$_CYCLE_DISPATCH_DISPOSITION" 2>/dev/null; then
            eb_emit_event "cycle.member.disposition.halt" \
                "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" "member=$_cd_stage" \
                "disposition=$_CYCLE_DISPATCH_DISPOSITION" "rc=$_cd_rc" \
                2>/dev/null || true
        fi
        if [[ $_cd_rc -eq 0 ]]; then
            _CYCLE_DISPATCH_STATUS="complete"
        else
            _CYCLE_DISPATCH_STATUS="failed"
        fi
        # #2111: `unavailable` HALTS — the table's halt_unavailable response
        # was announced but never enforced (#1887 closed that gap for the
        # retry words only). Something outside us is down: record the abort
        # word so the run ends aborted, resumable (ADR-050), instead of
        # re-verifying an unchanged tree until max_iterations. The reset text
        # rides a global the abort ending reads (#1850: the word, not rc 9).
        if [[ -n "$_CYCLE_DISPATCH_DISPOSITION" ]] \
           && [[ "$(disposition_response "$_CYCLE_DISPATCH_DISPOSITION" 2>/dev/null || true)" == "halt_unavailable" ]]; then
            _runner_note_unavailable_abort "$state_dir" "$_cd_manifest" "$_cd_stage" "$_cd_rc"
            _CYCLE_DISPATCH_STATUS="failed"
            _zbuild_abort "$(_runner_unavailable_abort_reason)"
            return 1
        fi
        # #1823 / #1850 (ADR-054 §4): every stage is held to rc ∈ {0,1}. A stage
        # speaks contract v2, so it declared a `disposition` and has somewhere
        # else to say everything its rc used to carry.
        dispatch_rc_narrow_v _cd_rc "$_cd_rc"
        return $_cd_rc
    }

    # #524: register cycle banner hooks. The orchestrator calls these (when
    # declared) at iter-begin, iter-complete, and exit. Definitions are local
    # to the runner so the orchestrator stays event-emit + control-flow only
    # (no terminal rendering coupling).
    cycle_iter_begin_hook() {
        local _h_cycle_id="$1" _h_iter="$2" _h_max="$3"
        _CYCLE_ITER_START_MS[$_h_iter]="$(_runner_now_ms)"
        _render_cycle_iter_divider "$_h_cycle_id" "$_h_iter" "$_h_max"
    }
    cycle_iter_complete_hook() {
        local _h_cycle_id="$1" _h_iter="$2" _h_verdict="$3" \
              _h_score="$4" _h_fc="$5"
        local _h_start="${_CYCLE_ITER_START_MS[$_h_iter]:-}"
        local _h_elapsed=0
        if [[ -n "$_h_start" && "$_h_start" =~ ^[0-9]+$ ]]; then
            local _h_now; _h_now="$(_runner_now_ms)"
            if [[ "$_h_now" =~ ^[0-9]+$ ]]; then
                _h_elapsed=$(( (_h_now - _h_start) / 1000 ))
                (( _h_elapsed < 0 )) && _h_elapsed=0
            fi
        fi
        _render_cycle_iter_complete "$_h_iter" "$_h_verdict" \
            "$_h_score" "$_h_fc" "$_h_elapsed"
    }
    cycle_exit_hook() {
        local _h_cycle_id="$1" _h_reason="$2" _h_iter="$3" _h_max="$4"
        _render_cycle_exit "$_h_cycle_id" "$_h_reason" "$_h_iter" "$_h_max"
    }
    return 0
}
