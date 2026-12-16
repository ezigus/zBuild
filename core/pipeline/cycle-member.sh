#!/usr/bin/env bash
# Part of: core/pipeline/cycle-orchestrator.sh
# core/pipeline/cycle-member.sh — _cycle_iter_dispatch's steps, each a function
# of its own (#2743, ADR-076 §5). They run in _cycle_iter_dispatch's scope and
# use its locals (s, iter, state_file, rc, verdict, status, blob, fail, ...).
# Each returns 0 and is called bare, so the caller's errexit acts inside it as
# it did inline; what the member loop does next is in _ci_next: continue,
# break or return:<code> (empty: go on).
# Sourced library: inherits the caller's shell options; do NOT add set -euo.
# shellcheck disable=SC2034,SC2154  # _cycle_iter_dispatch's locals, set and read across its steps

# _cycle_iter_resume_scan — on a resumed round, find the members that broke and
# whether the round had started.
_cycle_iter_resume_scan() {
    if [[ "$_resume_first_iter" == "true" ]]; then
        local _cid_nc=0 _cid_s _cid_st _cid_v _cid_rows
        _cid_rows="$(jq -r '. as $s | $ARGS.positional[] | "\(.)\u001f\($s.stage_statuses[.] // "pending")\u001f\($s.stage_verdicts[.] // "pass")"' \
            "$state_file" --args "${_CYCLE_STAGES[@]}" 2>/dev/null)"
        while IFS=$'\x1f' read -r _cid_s _cid_st _cid_v; do
            [[ -n "$_cid_s" ]] || continue
            [[ "$_cid_st" == complete ]] || _cid_nc=$(( _cid_nc + 1 ))
            # One that broke (stopped, or its result unusable: verdict error) is the run's broken member (audit D, S19).
            if [[ ( "$_cid_st" != complete && "$_cid_st" != pending ) || "$_cid_v" == error ]]; then [[ " ${_CYCLE_BROKE_LAST:-} " == *" $_cid_s "* ]] || _CYCLE_BROKE_LAST+="$_cid_s "; fi
        done <<< "$_cid_rows"
        if [[ "$_cid_nc" -eq 0 ]]; then
            # All members complete — distinguish scenarios A and B by checking
            # whether this iteration has an entry in the state's iter array.
            local _cid_iter_done
            _cid_iter_done="$(jq -r \
                --arg id "${_CYCLE_TRAP_CYCLE_ID:-}" \
                --argjson n "$iter" \
                '(.cycle_iterations[$id].iter // []) | map(select(.n == $n)) | length' \
                "$state_file" 2>/dev/null || echo 0)"
            if [[ "$_cid_iter_done" -eq 0 ]]; then
                # Scenario B: iteration not started yet (statuses from prior iter).
                # Run all members fresh, emit stage.start for the first.
                _resume_first_iter=false
                _from_stage_start=true
            fi
            # else: Scenario A — iteration completed. Keep _resume_first_iter=true;
            # DSCMBR-1 guard will skip each member, populate blob from persisted
            # verdicts, and return 0 for the outer loop to advance to iter+1.
        fi
    fi
    return 0
}

# _cycle_member_start — before a member runs: the abort check, the members it
# requires, whether anything waits on it, --from-stage and resume skips, then
# its identity, label and traps; sets _member_label and _member_type.
_cycle_member_start() {
    # Every member dispatch starts from empty: no prior member's value bleeds in.
    _CYCLE_DISPATCH_VERDICT=""
    _CYCLE_DISPATCH_VERDICT_RAW=""
    _CYCLE_DISPATCH_STATUS=""
    _CYCLE_DISPATCH_REASON=""
    # #1822: same defensive clear. A stale disposition bleeding into the
    # next member's dispatch event would misreport why THAT member stopped.
    _CYCLE_DISPATCH_DISPOSITION=""
    _CYCLE_DISPATCH_REPORT="{}"
    _CYCLE_DISPATCH_DATA_KIND=""
    # ADR-025 (Wave 15-B #684) pre-flight: the sentinel may have been
    # armed by the runner's SIGINT trap between this stage and the last.
    # Bail before spawning the next child so the abort observes at the
    # earliest possible dispatch boundary. THIS is the dogfood-bug fix:
    # Wave 15 dogfood saw a Ctrl-C swallowed because the previous shape
    # treated every non-zero rc as a generic stage failure (fail++) and
    # kept iterating after Ctrl-C.
    if ! _zbuild_check_abort; then
        [[ $_had_e -eq 1 ]] && set -e
        _CYCLE_ITER_OUTCOME="aborted"
        _ci_next="return:1"; return 0
    fi
    _cyc_pos=$(( _cyc_pos + 1 ))
    # #2640 (ADR-068 §3): a member runs only when no member it requires
    # failed this round (C2); else the round ends, as ends_round does.
    local _rq_unmet
    _cycle_requires_unmet_v _rq_unmet "$s"
    if [[ -n "$_rq_unmet" ]]; then
        _CYCLE_ITER_NOT_RUN="$s:$_rq_unmet"
        _CYCLE_ITER_ENDED_FOR_EARLIER=1
        _cycle_emit "cycle.member.not_run" "iter=$iter" "stage=$s" \
            "requires=$_rq_unmet" "reason=$s not run — $_rq_unmet failed"
        _ci_next="break"; return 0
    fi
    # Wave 19-D-1 (#731): emit start event BEFORE dispatching this member.
    # Kind is derived from the type discriminator below — compute it now so
    # the start event records it. Same `_TPL_STAGE_TYPE_<safe>` indirection.
    local _member_type_var_pre="_TPL_STAGE_TYPE_${s//-/_}"
    local _member_kind_pre="${!_member_type_var_pre:-leaf}" _unw=""
    # Audit D: a stage runs when something waits on it or it last broke; before
    # --from-stage's target is reached none is weighed (the block below, ADR-021).
    [[ "$_member_kind_pre" == leaf && -z "${_ZBUILD_FROM_STAGE_TARGET:-}" && " ${_CYCLE_BROKE_LAST:-} " != *" $s "* ]] && _cycle_member_unwaited_v _unw "$s"
    if [[ -n "$_unw" ]]; then
        _cycle_emit "cycle.member.skipped" "iter=$iter" "stage=$s" "reason=$_unw"; _CYCLE_ROUND_SKIPPED+="$s"$'\t'"$_unw"$'\n'
        _cycle_round_note "$s" pass complete; _ci_next="continue"; return 0
    fi
    # #1805 (ADR-021): --from-stage <s> inside this cycle. In this round
    # the members before <s> are not dispatched and count with their
    # verdicts from the run's state; <s> and every member after it run. A
    # member that is <s>'s cycle, or holds <s>, runs and starts there itself.
    if [[ -n "${_ZBUILD_FROM_STAGE_TARGET:-}" ]]; then
        if [[ "$s" == "$_ZBUILD_FROM_STAGE_TARGET" && "$_member_kind_pre" != "cycle" ]]; then
            export _ZBUILD_FROM_STAGE_TARGET=""
            _from_stage_start=true
        elif [[ "$s" != "$_ZBUILD_FROM_STAGE_TARGET" ]] \
             && ! _cycle_holds_stage "$s" "$_ZBUILD_FROM_STAGE_TARGET"; then
            _cycle_member_from_state "$s" "$state_file"
            _ci_next="continue"; return 0
        fi
    fi
    # DSFSTG-1 / finding-3 (#1805): emit stage.start for the FIRST member when
    # --from-stage targets this cycle, or when all prior-iter members completed
    # (interrupted-before-any-dispatch edge case). No skip guard: all members run.
    if [[ "$_from_stage_start" == "true" ]]; then
        eb_emit_event "stage.start" "stage=$s" \
            || { local _fss_r=$?; warn "eb_emit_event stage.start failed for from-stage member '$s' (rc=$_fss_r, continuing — disk/perm/lock?)"; true; }
        _from_stage_start=false
    fi
    # ADR-006 §3.6 / #1805 (DSCMBR-1): on the first resumed iteration, skip members
    # already complete in persisted state so dispatch begins at the interrupted member.
    if [[ "$_resume_first_iter" == "true" ]]; then
        local _cmbr_status
        _cmbr_status="$(jq -r --arg s "$s" '.stage_statuses[$s] // "pending"' \
            "$state_file" 2>/dev/null || echo "pending")"
        # Passed over only by the one failed rule (audit D4, D-3): never one that broke.
        if [[ "$_cmbr_status" == "complete" && " ${_CYCLE_BROKE_LAST:-} " != *" $s "* ]] && stage_resume_done "$state_file" "$s"; then
            _cycle_member_from_state "$s" "$state_file"
            _ci_next="continue"; return 0
        fi
        # Non-complete (interrupted) member: emit stage.start before dispatch.
        # DSDSPK-1 / DSFSTG-1 (#1805): stage.start for the interrupted cycle member
        # is emitted here, not unconditionally. Only the FIRST non-complete member
        # gets stage.start; subsequent non-complete members (never ran this iter)
        # are dispatched normally without stage.start, preserving fresh-run behavior.
        # Fresh runs and later resumed iterations receive no stage.start for cycle
        # members via this path (preserving pre-branch behavior and golden file
        # event sequences).
        eb_emit_event "stage.start" "stage=$s" \
            || { local _cmbr_r=$?; warn "eb_emit_event stage.start failed (rc=$_cmbr_r, continuing — disk/perm/lock?)"; true; }
        # Turn off the resume-first-iter flag: subsequent members in this iteration
        # are dispatched without stage.start (they never ran; treat like fresh run).
        _resume_first_iter=false
    fi
    _cycle_emit_member_dispatch_start "$_cyc_pos" "$s" "$_member_kind_pre"
    export ZBUILD_CYCLE_ITER="$iter"
    # #2574 (ADR-072 §5): a member knows its loop's last round — a part
    # handed to another stage does not wait then.
    export ZBUILD_CYCLE_MAX_ITER="${_CYCLE_MAX_ITER:-}"
    export ZBUILD_CYCLE_ID="${_CYCLE_TRAP_CYCLE_ID}"
    [[ "${_CYCLE_NEST_DEPTH:-0}" -eq 0 ]] && export ZBUILD_OUTER_ROUND="$iter"
    # Wave 19-B (#718): N-level recursive seq label via prefix accumulation.
    # Each cycle entry appends `.<iter>.<position>` to the inherited prefix
    # in ZBUILD_SEQ_PREFIX. Bottoms out at any depth — single-cycle templates
    # get 3-segment labels (prefix=cardinal, e.g. "3.1.1"), nested cycles get
    # 5/7/... segments (prefix="3.1.1" for the inner cycle's children, so
    # build = "3.1.1.1.1"). Back-compat path: when ZBUILD_SEQ_PREFIX is
    # unset (orchestrator invoked standalone in a unit/integration test),
    # the label is the 2-level "<iter>.<position>".
    if [[ -n "${ZBUILD_SEQ_PREFIX:-}" ]]; then
        _member_label="${ZBUILD_SEQ_PREFIX}.${iter}.${_cyc_pos}"
    else
        _member_label="${iter}.${_cyc_pos}"
    fi
    export ZBUILD_STAGE_IO_SEQ_LABEL="$_member_label"
    # #682: 1 blank line BEFORE every member-stage banner (within-iter gap).
    # Mirrors Wave 11B's linear-runner blank line — keeps consecutive stage
    # banners from rendering flush. Best-effort; never aborts on bad fd.
    printf '\n' >&2 2>/dev/null || true
    # #566: stage identity must propagate to subshells so router/stage-io,
    # per-stage timeouts, redaction scope, and cost-ledger events all
    # resolve `${ZBUILD_CURRENT_STAGE}` correctly inside cycles.
    export ZBUILD_CURRENT_STAGE="$s"
    # Re-install traps — silent-failure finding #6: nested route loops
    # clobber INT/TERM. Reassert ownership after each stage.
    _cycle_install_traps
    # ADR-027: cycle-as-member branch. Check the stage type discriminator
    # the loader set. If this member is itself a cycle, recurse into the
    # orchestrator with its own state — recursion depth is bounded by
    # max_iterations at each level + the load-time acyclicity check in
    # _tpl_validate_flow_acyclic. Otherwise fall through to leaf dispatch.
    local _member_type_var="_TPL_STAGE_TYPE_${s//-/_}"
    _member_type="${!_member_type_var:-leaf}"
    return 0
}

# _cycle_iter_failure_count — the round's failure count, from a member whose code
# reports a detailed one.
_cycle_iter_failure_count() {
    # #511 Pin 10 / ADR-047 §4: failure_count fidelity. The orchestrator's
    # default is the count of stages with rc!=0 (always 0..|stages|). For a
    # build/test cycle that under-reports actual progress — a test run that
    # drops from 17 failing tests to 3 looks identical (fc=1 either way),
    # masking convergence. Scan members
    # whose plugin declares capabilities.detailed_failure_count (the code's,
    # ADR-078 §2); read the artifact + field it specifies (no literal names).
    local _dfc_plugins_root="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" _dfc_ts _dfc_manifest _dfc_artifact _dfc_field
    for _dfc_ts in "${_CYCLE_STAGES[@]}"; do
        zb_stage_plugin_dir_v _dfc_manifest "$_dfc_ts" "$_dfc_plugins_root" 2>/dev/null || continue
        _dfc_artifact="$(manifest_graph_capability_field "$_dfc_manifest/manifest.yaml" "detailed_failure_count" "artifact" 2>/dev/null)" || continue
        _dfc_field="$(manifest_graph_capability_field "$_dfc_manifest/manifest.yaml" "detailed_failure_count" "field" 2>/dev/null)" || continue
        [[ -n "$_dfc_artifact" && -n "$_dfc_field" ]] || continue
        # Defense-in-depth: the manifest-declared artifact name is interpolated
        # into a filesystem path. Reject anything but a plain filename so a
        # manifest value with '/' or '..' can never read outside artifacts/.
        [[ "$_dfc_artifact" =~ ^[A-Za-z0-9._-]+$ ]] || continue
        local _tr="$_state_dir/artifacts/$_dfc_artifact"
        if [[ -s "$_tr" ]]; then
            local _failed_n
            _failed_n="$(jq -r --arg f "$_dfc_field" '(.data[$f] // .[$f]) // 0' "$_tr" 2>/dev/null || echo 0)"
            if [[ "$_failed_n" =~ ^[0-9]+$ ]]; then
                _CYCLE_LAST_FAILURE_COUNT="$_failed_n"
            fi
        fi
        break
    done
    return 0
}
