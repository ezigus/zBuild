#!/usr/bin/env bash
# core/pipeline/cycle-orchestrator.sh — ADR-021 outer-cycle orchestrator (F1)
#
# F1 = foundational framework + flag-gated stub. NO concrete cycle wired in
# config/templates/standard.yaml (F2/#511 does that). Runner only enters the
# cycle branch when ZBUILD_CYCLES_ENABLED=1 AND a `cycles:` overlay is parsed.
#
# Public surface:
#   cycle_orchestrator_run <cycle_id> <state_dir> <state_file>
#     rc: 0=converged, 1=max_iterations, 2=plateau, 3=divergence,
#         130=aborted, 4=config_invalid (template error)
#     Sets globals:
#       _CYCLE_LAST_TERMINATED_REASON  string enum
#       _CYCLE_LAST_ITERATIONS         int
#       _CYCLE_LAST_HISTORY_FILE       absolute path
#       _CYCLE_LAST_MEMBER_HALT        "<word>: <reason>" when a member's result
#                                      halted the run (ADR-068 §3), else empty
#
# Internal helpers (prefix `_cycle_`):
#   _cycle_load_template / _cycle_iter_dispatch / _cycle_install_traps /
#   _cycle_clear_traps   / _cycle_on_signal     / _cycle_record_iter_outcome /
#   _cycle_check_max_iterations / (the loop ends by its records: loop-waits.sh) /
#   _cycle_detect_plateau / _cycle_detect_divergence /
#   _cycle_apply_feedback / _cycle_handle_terminal
#
# Sourced library: do not add `set -euo pipefail` here.

[[ -n "${_ZBUILD_CYCLE_ORCH_LOADED:-}" ]] && return 0
_ZBUILD_CYCLE_ORCH_LOADED=1

_CYCLE_ORCH_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_CYCLE_ORCH_ROOT="$(cd "$_CYCLE_ORCH_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/helpers.sh"
# ADR-025 (Wave 15-B #684) abort-propagation contract helpers.
# shellcheck source=../../scripts/lib/abort-propagation.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/abort-propagation.sh"
# shellcheck source=../../scripts/lib/stage-stop-word.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/stage-stop-word.sh"   # #2611: a member's stop, cleaned
# shellcheck source=../state/atomic.sh
source "$_CYCLE_ORCH_ROOT/core/state/atomic.sh"
# shellcheck source=../state/resume.sh
source "$_CYCLE_ORCH_ROOT/core/state/resume.sh"
# shellcheck source=../event-bus/event-bus.sh
source "$_CYCLE_ORCH_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=./template.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/template.sh"
# shellcheck source=./loop-waits.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/loop-waits.sh"   # audit C1: a loop ends by its records
# shellcheck source=../output/event-banners.sh
# #526: operator-visible WARN banner for HIGH-severity cycle events.
source "$_CYCLE_ORCH_ROOT/core/output/event-banners.sh"
# #833: cycle INPUT/OUTPUT boundary banners go through the stage-io chokepoint
# (kind=cycle). The runner's main process does NOT otherwise source stage-io
# (only plugin subshells do, via route.sh), so source it here. stage-io.sh has
# its own load guard, so this is a no-op when already sourced.
# shellcheck source=../output/stage-io.sh
source "$_CYCLE_ORCH_ROOT/core/output/stage-io.sh"
# #511 F2 Pin 2: resolve feedback source paths via the from-stage manifest's
# outputs[id==<X>].path entry (so the orchestrator stops assuming the legacy
# `artifacts/<stage>/<output>` layout that real plugins do NOT follow).
# shellcheck source=../../scripts/lib/manifest-graph.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/manifest-graph.sh"
# ADR-039 (#1132): a cycle member may be a `type: parallel` group — dispatch it
# via the A2 parallel orchestrator. Load guard makes this a no-op when already
# sourced; parallel-orchestrator.sh does NOT source us back (no cycle).
# shellcheck source=./parallel-orchestrator.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/parallel-orchestrator.sh"
# #1822: the disposition response table, for the dispatch event.
# shellcheck source=./disposition.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/disposition.sh"

# ─── Constants ────────────────────────────────────────────────────────────────
# HARDCODED ceiling — checked BEFORE the template's max_iterations value (silent-
# failure guard #2). Templates that ask for more get clamped + emit config.invalid.
readonly _CYCLE_ABSOLUTE_MAX=10

# Default convergence-detection windows (overridable per cycle in template).
readonly _CYCLE_DEFAULT_PLATEAU_WINDOW=3
readonly _CYCLE_DEFAULT_DIVERGENCE_WINDOW=2

# ─── Public globals (set by cycle_orchestrator_run) ──────────────────────────
_CYCLE_LAST_TERMINATED_REASON=""
_CYCLE_LAST_ITERATIONS=0
_CYCLE_LAST_HISTORY_FILE=""
_CYCLE_LAST_MEMBER_HALT=""
_CYCLE_VELOCITY_PLATEAU_WINDOW=0  # 0 = disabled until template sets velocity_plateau.window
_CYCLE_LAST_PLATEAU_EVIDENCE=""

# Audit C1 (ADR-077): what waits on the loop's stages after its latest round,
# "<id> <stage>…" a line (zb_loop_waits_v); empty when nothing does.
_CYCLE_LAST_WAITS=""
_CYCLE_LAST_WAITS_WHY=""

# #2325 (ADR-063 §5): how many loops this one is nested inside. Only the
# outermost loop (depth 0) publishes ZBUILD_OUTER_ROUND, so a stage knows which
# outer round it runs in even though an inner loop restarts its own counter at
# round 1 each outer round (ADR-068 §2). (The notes label that read it was
# withdrawn, ADR-063 §5 amended 2026-10-12; it stays published for the run's
# own record.)
_CYCLE_NEST_DEPTH=0

# #833: per-iter cycle-banner seq counters, keyed by iter. Holds the reserved
# seq from stage_io_begin so the matching stage_io_end can pair correctly.
declare -gA _CYCLE_IO_SEQ=()

# Internal trap-state (mirrors _route_loop_* convention in route.sh).
_CYCLE_TRAP_CYCLE_ID=""
_CYCLE_TRAP_ITER=0
_CYCLE_TRAP_HISTORY_FILE=""

# ADR-029 G2 (#810): per-member consecutive router-timeout counter.
# Resets on every cycle_orchestrator_run entry. Incremented when a leaf
# member returns verdict=error reason=router_timeout|router_oom_kill;
# zeroed on any non-timeout dispatch.
declare -gA _CYCLE_TIMEOUT_RUN=()

# ADR-029 G3 (#812): per-member max_turns base captured at the FIRST timeout.
# Stores the original (pre-bump) budget so escalation math stays anchored
# even after the override is in effect. Reset on success.
declare -gA _CYCLE_TURNS_BASE=()

# ADR-029 G2/G3 cross-iteration persistence (#844): keyed by cycle_id:stage_name.
# Survive cycle_orchestrator_run re-entry for nested invocations of the same
# cycle_id so stages that burned timeout budget carry their count forward.
declare -gA _CYCLE_TIMEOUT_RUN_PERSIST=()
declare -gA _CYCLE_TURNS_BASE_PERSIST=()

# ─── Per-iter start-wall-clock cache (#524) ──────────────────────────────────
# Populated by the iter-begin hook (orchestrator) and read by the iter-complete
# hook to compute elapsed_s for the operator-visible iter-complete trailer.
# Keyed by iter number; values are ms epochs.
declare -gA _CYCLE_ITER_START_MS=()

# Groups of this file's functions live in the files below, moved whole (no behaviour
# change, 2026-12-13) so each file stays under 500 lines (ADR-076).
# shellcheck source=./cycle-events.sh
source "$_CYCLE_ORCH_DIR/cycle-events.sh"
# shellcheck source=./cycle-progress.sh
source "$_CYCLE_ORCH_DIR/cycle-progress.sh"
# shellcheck source=./cycle-state.sh
source "$_CYCLE_ORCH_DIR/cycle-state.sh"
# shellcheck source=./cycle-run.sh
source "$_CYCLE_ORCH_DIR/cycle-run.sh"

_cycle_failed() { zb_stage_failed "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "${state_dir:-${ZBUILD_STATE_DIR:-.}}" "$@"; }   # <status> <verdict> <stage>, this loop's run

# #2183: set when a member reported a finding that did not reproduce; consumed
# by the next iteration's reuse decision, which re-runs the member that raised it.
_CYCLE_NOT_REPRODUCED=""
_CYCLE_VERIFIED_FP=""
_CYCLE_VERIFIED_ITER=""
_CYCLE_VERIFIED_BLOB=""

# Returns 0 when every member ran (the round's verdicts are in the blob), else 1
# with _CYCLE_ITER_OUTCOME naming why: failed | interrupted | aborted | error
# (#1850, ADR-054 §4 — the word, never an rc).
_cycle_iter_dispatch() {
    local iter="$1" state_file="$2" _resume_first_iter="${3:-false}" _from_stage_start="${4:-false}"
    _CYCLE_LAST_VERDICTS_BLOB="{}"
    _CYCLE_LAST_FAILURE_COUNT=0
    _CYCLE_ITER_OUTCOME="error"
    _CYCLE_STOP_RUN_MEMBER=""; _CYCLE_STOP_RUN_REASON=""; _CYCLE_STOP_RUN_END=""
    # #2543 (ADR-068 §3): set when a member ends this round for an earlier one.
    _CYCLE_ITER_ENDED_FOR_EARLIER=0
    # #2640: members that ran this round unbroken; one held back (`<member>:<names>`).
    _CYCLE_ROUND_PASSED=" "; _CYCLE_ROUND_BROKE=""; _CYCLE_ITER_NOT_RUN=""

    if ! declare -F cycle_dispatch_stage >/dev/null 2>&1; then
        error "cycle_orchestrator: no cycle_dispatch_stage hook registered (F2 wires this)"
        _cycle_emit "cycle.config.invalid" "iter=$iter" \
            "reason=no_dispatch_hook"
        return 1
    fi

    # A member's output is never deleted before it runs again: a result its run
    # did not rewrite is read as absent (_verdict_read_result, ADR-068 §6).
    local _state_dir; zb_dirname_v _state_dir "$state_file"
    local _reuse_rest=0

    local s rc verdict status
    local blob="{}"
    local fail=0
    # Capture caller's errexit state — we MUST NOT alter it after returning
    # (silent-failure: leaking `set -e` ON breaks set-e-naive callers).
    local _had_e=0; case $- in *e*) _had_e=1 ;; esac
    # #566: snapshot caller's ZBUILD_CURRENT_STAGE so we can restore it after
    # the dispatch loop (mirrors the linear-stage path at runner.sh:1057-1059).
    # Without this export, route.sh:679's _iter_stage_id resolves to "" and the
    # per-iteration [llm] banner is silently skipped for every stage in a cycle.
    local _prior_stage_set=0 _prior_stage=""
    if [[ -n "${ZBUILD_CURRENT_STAGE+x}" ]]; then
        _prior_stage_set=1
        _prior_stage="$ZBUILD_CURRENT_STAGE"
    fi
    # #682 (Wave 15-D): track 1-based position within _CYCLE_STAGES[] so each
    # member dispatch publishes a hierarchical `<iter>.<position>` seq label
    # via ZBUILD_STAGE_IO_SEQ_LABEL. The stage-io banner picks this up and
    # renders e.g. `seq=1.2` instead of the per-stage cardinal. Empty label
    # means cardinal fallback (back-compat).
    local _cyc_pos=0
    # DSCMBR-1 edge case (#1805): if _resume_first_iter is true but ALL members
    # show "complete" in stage_statuses, there are two distinct scenarios:
    # (A) This iteration FULLY COMPLETED before the interruption (iter entry exists
    #     in cycle_iterations[$id].iter). Keep _resume_first_iter=true so the
    #     DSCMBR-1 guard skips every member and populates the blob from persisted
    #     verdicts. The function returns 0 and the outer loop advances to iter+1.
    # (B) This iteration was NOT yet started (all statuses are from the prior
    #     iteration). Treat as a fresh iteration start: run all members with
    #     stage.start for the first.
    if [[ "$_resume_first_iter" == "true" ]]; then
        local _cid_nc=0 _cid_s
        for _cid_s in "${_CYCLE_STAGES[@]}"; do
            local _cid_st
            _cid_st="$(jq -r --arg s "$_cid_s" '.stage_statuses[$s] // "pending"' \
                "$state_file" 2>/dev/null || echo "pending")"
            [[ "$_cid_st" != "complete" ]] && _cid_nc=$(( _cid_nc + 1 ))
        done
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
    # ADR-027 (Wave 17-B #703): cycle-as-member support. For each cycle
    # member, check `_TPL_STAGE_TYPE_<member>` — if it's `cycle`, recurse
    # into cycle_orchestrator_run for that nested cycle and map how it ended
    # onto the verdict blob (converged→pass, others→fail). An abort (e.g.
    # cycle_abort) propagates outward unchanged, its word recorded.
    for s in "${_CYCLE_STAGES[@]}"; do
        # Wave 19-C-2 (#726) defensive clear. Every member dispatch starts
        # from a known-empty RAW baseline. The runner's cycle_dispatch_stage
        # always re-publishes _CYCLE_DISPATCH_VERDICT_RAW (runner.sh:1144)
        # for leaf stages; the nested-cycle branch below also sets it
        # explicitly. Clearing here is belt-and-suspenders for any future
        # dispatch path that forgets to set RAW — empty is preferable to a
        # stale prior-member value bleeding into this member's predicate
        # blob entry at line 870+ below. Mirrors `cycle_dispatch_stage`'s
        # own line 1111-1113 pattern.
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
            return 1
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
            break
        fi
        # Wave 19-D-1 (#731): emit start event BEFORE dispatching this member.
        # Kind is derived from the type discriminator below — compute it now so
        # the start event records it. Same `_TPL_STAGE_TYPE_<safe>` indirection.
        local _member_type_var_pre="_TPL_STAGE_TYPE_${s//-/_}"
        local _member_kind_pre="${!_member_type_var_pre:-leaf}"
        # #2117: build reported empty_diff on a tree the previous iteration
        # already verified — every member whose verdict the same tree would
        # give again (a pass, or a failure from a member that is not
        # iteration-aware, #2170) is reused from that iteration (blob entry
        # copied, artifact kept, no dispatch). #1840 ran 45 min of tests and
        # a 68-min gate on each of three identical trees. Once a member is
        # NOT reusable it is dispatched, and so is everything after it: its
        # verdict or fault may differ from the reused iteration's.
        local _ru_ok=0
        if [[ $_reuse_rest -eq 1 && "$_member_kind_pre" != "cycle" ]]; then
            if _cycle_member_reusable "$s"; then _ru_ok=1; else _reuse_rest=0; fi
        fi
        if [[ $_ru_ok -eq 1 ]]; then
            local _ru_entry
            _ru_entry="$(jq -c --arg s "$s" '.[$s]' <<< "$_CYCLE_VERIFIED_BLOB" 2>/dev/null || echo '{}')"
            local _ru_blob
            _ru_blob="$(jq -c --arg s "$s" --argjson e "$_ru_entry" '. + {($s): $e}' <<< "$blob" 2>/dev/null)" && blob="$_ru_blob"
            _cycle_emit "cycle.iteration.reused" "iter=$iter" "member=$s" \
                "from_iter=${_CYCLE_VERIFIED_ITER:-}" "reason=empty_diff"
            local _ru_v=pass _ru_st=complete
            IFS=$'\x1f' read -r _ru_v _ru_st < <(jq -r '"\(.verdict // "pass")\u001f\(.status // "complete")"' <<< "$_ru_entry")
            _cycle_state_write_member_atomic "$state_file" "$s" "$_ru_st" "$_ru_v" || true
            _cycle_round_note "$s" "$_ru_v" "$_ru_st"
            continue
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
                continue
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
            if [[ "$_cmbr_status" == "complete" ]]; then
                _cycle_member_from_state "$s" "$state_file"
                continue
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
        local _member_label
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
        local _member_type="${!_member_type_var:-leaf}"
        if [[ "$_member_type" == "cycle" ]]; then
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
            # #845: the termination-window globals are per-cycle config and the
            # nested run reloads them from the INNER cycle's template. They must
            # be restored too, or the inner window leaks into the outer cycle's
            # termination eval. This is benign for plateau/divergence (both
            # default to the same window, so inner==outer in practice) but NOT
            # for velocity_plateau: it defaults to 0 (disabled) and the live
            # build_test_cycle sets window=2, so an unrestored value would make
            # the outer build_review_cycle abandon via velocity-plateau BEFORE its
            # max_iterations check ever runs (regression caught by
            # review-remediation-max-iter-test). Restore all three for the class.
            local _outer_plateau_w="$_CYCLE_PLATEAU_WINDOW"
            local _outer_diverg_w="$_CYCLE_DIVERGENCE_WINDOW"
            local _outer_velopl_w="$_CYCLE_VELOCITY_PLATEAU_WINDOW"
            # #2271 (ADR-068): what the inner loop does when it runs out of
            # rounds decides whether this outer round may carry on past it.
            local _inner_on_max_var="_TPL_CYCLE_ON_MAX_${s//-/_}"
            local _inner_on_max="${!_inner_on_max_var:-continue}"
            # #2640: this outer round's passed members, and the member it held
            # back (none yet) — the inner loop keeps its own rounds' records.
            local _outer_passed="$_CYCLE_ROUND_PASSED" _outer_broke="${_CYCLE_ROUND_BROKE:-}" _outer_not_run="${_CYCLE_ITER_NOT_RUN:-}"
            _CYCLE_NEST_DEPTH=$(( ${_CYCLE_NEST_DEPTH:-0} + 1 ))
            cycle_orchestrator_run "$s" "$state_dir" "$state_file"
            rc=$?
            _CYCLE_ROUND_PASSED="$_outer_passed"; _CYCLE_ROUND_BROKE="$_outer_broke"; _CYCLE_ITER_NOT_RUN="$_outer_not_run"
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
            _CYCLE_PLATEAU_WINDOW="$_outer_plateau_w"
            _CYCLE_DIVERGENCE_WINDOW="$_outer_diverg_w"
            _CYCLE_VELOCITY_PLATEAU_WINDOW="$_outer_velopl_w"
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
                   return 1 ;;
                failed)
                   # blocking_member_failure propagates outward; a member's halt
                   # keeps its own words, so the run says what stopped it.
                   _CYCLE_LAST_TERMINATED_REASON="${_inner_halt:-blocking_member_failure}"
                   _CYCLE_LAST_MEMBER_HALT="$_inner_halt"
                   _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_halt:-blocking_member_failure}" "failed"
                   _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_halt:-blocking_member_failure}" || true
                   _cycle_clear_traps
                   _CYCLE_ITER_OUTCOME="failed"
                   return 1 ;;
                blocked)
                   # #2271: a nested loop that is blocked stops the run — going
                   # round would only repeat it. Its reason travels with it.
                   _CYCLE_LAST_TERMINATED_REASON="${_inner_reason:-blocked}"
                   _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_reason:-blocked}" "failed"
                   _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_reason:-blocked}" || true
                   _cycle_clear_traps
                   _CYCLE_ITER_OUTCOME="interrupted"
                   return 1 ;;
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
            if [[ $rc -ne 0 ]]; then
                fail=$(( fail + 1 ))
            fi
            # Wave 19-D-1 (#731): nested-cycle dispatch.complete with verdict
            # mapped from how the nested cycle ended.
            _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
            _cycle_state_write_member_atomic "$state_file" "$s" "$_CYCLE_DISPATCH_STATUS" "$_CYCLE_DISPATCH_VERDICT" || true
            # ADR-068 §3: a member the template names ends the run when it does
            # not pass — an inner loop as much as a stage. An inner loop that
            # itself stopped on a member it names keeps that member's name.
            local _sr_nvar="_TPL_CYCLE_STOP_RUN_${_CYCLE_TRAP_CYCLE_ID//-/_}"
            if [[ " ${!_sr_nvar:-} " == *" $s "* ]] && _cycle_failed "$status" "$verdict" "$s"; then   # C2; the inner loop's own end reason kept
                # #2543 (ADR-068 §3): an inner loop out of rounds on a round a
                # member ended for an earlier member has a finding only a stage
                # before it can fix, and its rounds could not reach it. While
                # this loop has rounds, it goes round instead of ending the run.
                if [[ "$_inner_ended_earlier" == 1 && "$_inner_reason" != out_of_tries:?* ]] \
                    && (( iter < _CYCLE_MAX_ITER )); then
                    _cycle_emit "cycle.round.ended_early" "iter=$iter" "stage=$s" \
                        "reason=inner_loop_ended_for_earlier" 2>/dev/null || true
                    break
                fi
                _CYCLE_STOP_RUN_MEMBER="$s"
                [[ "$_inner_reason" == out_of_tries:?* ]] && _CYCLE_STOP_RUN_MEMBER="${_inner_reason#out_of_tries:}"
                break
            fi
            if [[ $_end_round -eq 1 ]]; then
                _cycle_emit "cycle.round.ended_early" "iter=$iter" "stage=$s" \
                    "reason=inner_loop_unconverged" 2>/dev/null || true
                break
            fi
            continue
        fi
        # ADR-039 (#1132, amends ADR-021): parallel-group-as-member branch.
        # If this member is a `type: parallel` group, run it concurrently via
        # A2's parallel_group_run and map the group's aggregate rc onto this
        # member's verdict blob EXACTLY like the nested-cycle branch above —
        # the group id keys the blob.
        if [[ "$_member_type" == "parallel" ]]; then
            if ! declare -F parallel_group_run >/dev/null 2>&1; then
                error "cycle_orchestrator: parallel member '$s' but parallel-orchestrator not loaded"
                _cycle_emit "cycle.config.invalid" "iter=$iter" "stage=$s" \
                    "reason=no_parallel_orchestrator"
                [[ $_had_e -eq 1 ]] && set -e
                _CYCLE_ITER_OUTCOME="error"
                return 1
            fi
            set +e
            # The group's members inherit "<member_label>.<slot>" seq labels —
            # export the prefix for the group, save/restore like nested-cycle.
            local _prior_seq_prefix_set=0 _prior_seq_prefix=""
            if [[ -n "${ZBUILD_SEQ_PREFIX+x}" ]]; then
                _prior_seq_prefix_set=1
                _prior_seq_prefix="$ZBUILD_SEQ_PREFIX"
            fi
            export ZBUILD_SEQ_PREFIX="$_member_label"
            parallel_group_run "$s" "$_state_dir" "$state_file"
            rc=$?
            if [[ $_prior_seq_prefix_set -eq 1 ]]; then
                export ZBUILD_SEQ_PREFIX="$_prior_seq_prefix"
            else
                unset ZBUILD_SEQ_PREFIX
            fi
            # The group owned its own INT/TERM traps and cleared them on return;
            # reassert the cycle's ownership for the rest of this iter.
            _cycle_install_traps
            [[ $_had_e -eq 1 ]] && set -e
            # Map the group's end → outer verdict/status. rc=0 (all members
            # passed, or on_member_error=continue) → pass; a recorded abort (a
            # signal mid-group) propagates outward; anything else (collect
            # failure / config) → fail.
            if ! _zbuild_propagate_abort "$rc"; then
                _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "aborted" "aborted"
                _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
                _cycle_clear_traps
                _CYCLE_ITER_OUTCOME="aborted"
                return 1
            fi
            if [[ $rc -eq 0 ]]; then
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
            if [[ $rc -ne 0 ]]; then
                fail=$(( fail + 1 ))
            fi
            _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
            _cycle_state_write_member_atomic "$state_file" "$s" "$_CYCLE_DISPATCH_STATUS" "$_CYCLE_DISPATCH_VERDICT" || true
            continue
        fi
        # #2433 (ADR-040): map-group-as-member — the review lenses inside the
        # loop. Every element runs (map_group_run); the group passes when every
        # element passed. An element that failed or did not finish sends the
        # loop round again (#2611, ADR-068 §3: only a member the template names
        # ends the run); one whose result halts the run stops it at once.
        if [[ "$_member_type" == "map" ]]; then
            if ! declare -F map_group_run >/dev/null 2>&1; then
                error "cycle_orchestrator: map member '$s' but the map strategy is not loaded"
                _cycle_emit "cycle.config.invalid" "iter=$iter" "stage=$s" \
                    "reason=no_map_strategy"
                [[ $_had_e -eq 1 ]] && set -e
                _CYCLE_ITER_OUTCOME="error"
                return 1
            fi
            set +e
            local _prior_seq_prefix_set=0 _prior_seq_prefix=""
            if [[ -n "${ZBUILD_SEQ_PREFIX+x}" ]]; then
                _prior_seq_prefix_set=1
                _prior_seq_prefix="$ZBUILD_SEQ_PREFIX"
            fi
            export ZBUILD_SEQ_PREFIX="$_member_label"
            eb_emit_event "parallel.group.start" "group=$s" 2>/dev/null || true
            map_group_run "$s" "$state_file" "${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT:-}/plugins}"
            rc=$?
            if [[ $_prior_seq_prefix_set -eq 1 ]]; then
                export ZBUILD_SEQ_PREFIX="$_prior_seq_prefix"
            else
                unset ZBUILD_SEQ_PREFIX
            fi
            _cycle_install_traps
            [[ $_had_e -eq 1 ]] && set -e
            eb_emit_event "parallel.group.complete" "group=$s" \
                "verdict=$(_map_group_verdict 2>/dev/null || printf 'fail')" 2>/dev/null || true
            if ! _zbuild_propagate_abort "$rc"; then
                _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "aborted" "aborted"
                _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
                _cycle_clear_traps
                _CYCLE_ITER_OUTCOME="aborted"
                return 1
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
                break
            fi
            [[ -n "${_ZB_MAP_UNFINISHED:-}" ]] && warn "cycle_orchestrator: '$s': $_ZB_MAP_UNFINISHED"
            continue
        fi
        # ─── ADR-029 G3: per-stage max_turns escalation (#812) ───────────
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
        # ADR-025 (Wave 15-B #684) post-flight: a failed child with an abort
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
            # parallel-group propagate-outward paths.
            _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
            _CYCLE_ITER_OUTCOME="aborted"
            return 1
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
        # #2183, #2189: a member reported a finding did not reproduce; read off the
        # member just dispatched, for the reuse decision after it.
        local _nr_n
        _nr_n="$(jq -r '((.not_reproduced // []) | length)' <<< "${_CYCLE_DISPATCH_REPORT:-{\}}" 2>/dev/null || echo 0)"
        [[ "$_nr_n" =~ ^[0-9]+$ && "$_nr_n" -gt 0 ]] && _CYCLE_NOT_REPRODUCED="$s"
        # #2117: nothing changed and the previous iteration verified this exact
        # tree → reuse what passed. (A test pass is always full-suite confirmed
        # by the stage itself since #2144, so nothing here reads a run mode.)
        if [[ "${_CYCLE_DISPATCH_DATA_KIND:-}" == "empty_diff" && "$iter" -ge 2 && -n "${_CYCLE_VERIFIED_FP:-}" ]]; then
            local _fp_now; _fp_now="$(_cycle_tree_fingerprint 2>/dev/null || true)"
            if [[ -n "$_fp_now" && "$_fp_now" == "$_CYCLE_VERIFIED_FP" ]]; then
                _reuse_rest=1
            fi
        fi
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

        # ADR-068 §3 (#2474): a member that failed on a finding only an earlier
        # member can fix ends this round; the later members do not run and the
        # loop goes round from the top. Nothing jumps backwards.
        # The report is JSON, read however it is spaced (review #2475).
        if [[ "${_CYCLE_DISPATCH_REPORT:-}" =~ \"ends_round\"[[:space:]]*:[[:space:]]*true ]]; then   # its word not read (C2)
            _CYCLE_ITER_ENDED_FOR_EARLIER=1
            _cycle_emit "cycle.member.ends_round" "iter=$iter" "stage=$s" \
                "reason=${_CYCLE_DISPATCH_REASON:-}"
            break
        fi

        # CQ-3 / ADR-013 (#863): blocking member enforcement. If the member
        # is in the ADR-013 blocking table and returned non-zero, halt the
        # cycle immediately (`failed`) so the pipeline can emit status=failed.
        # #2187: a member whose disposition halts the run stops the cycle here,
        # through the same terminal path, naming the word and the reason.
        local _halt_why=""
        _halt_why="$(_cycle_member_halt_reason 2>/dev/null)" || _halt_why=""
        # #2607 (ADR-054 §6): a member's stop leaves the runner as a leaf
        # stage's does — named and cleaned, never its raw reason.
        if [[ -n "$_halt_why" ]] && declare -F _runner_stage_stop_word_v >/dev/null 2>&1; then
            _runner_stage_stop_word_v _halt_why "$s" "${_CYCLE_DISPATCH_REASON:-}"
        fi
        if [[ -n "$_halt_why" ]] || { [[ $rc -ne 0 ]] && _cycle_member_is_blocking "$s"; }; then
            _cycle_emit "cycle.member.blocking_failure" \
                "iter=$iter" "stage=$s" "rc=$rc" "reason=${_halt_why:-blocking_member}"
            _CYCLE_LAST_TERMINATED_REASON="${_halt_why:-blocking_member_failure}"
            # ADR-068 §3 (amended 2026-10-26): a member whose result halts the
            # run stops the loops around this one too; they read it here.
            _CYCLE_LAST_MEMBER_HALT="$_halt_why"
            _CYCLE_LAST_VERDICTS_BLOB="$blob"
            _CYCLE_LAST_FAILURE_COUNT="$fail"
            [[ $_had_e -eq 1 ]] && set -e
            _CYCLE_ITER_OUTCOME="failed"
            return 1
        fi

        # ─── ADR-029 G2 abandon REMOVED (#1208); G3 escalation retained ──
        # ADR-029 G2 used to ABANDON the cycle (return 4) on the 2nd consecutive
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
            # ADR-029 G3: capture max_turns base on FIRST timeout so the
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
            # ADR-029 G3: a later timeout re-anchors from the current budget.
            unset "_CYCLE_TURNS_BASE[$s]"
            unset "_CYCLE_TURNS_BASE_PERSIST[${_CYCLE_TRAP_CYCLE_ID}:$s]"
        fi
        # ADR-068 §3, §8: a named member that failed (C2) ends the run, as does (C3) one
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
            [[ -n "$_sr_n" || "$_CYCLE_STOP_RUN_END" == person_needed:* ]] && { _CYCLE_STOP_RUN_MEMBER="$s"; break; }
            _CYCLE_STOP_RUN_END=""
        fi
    done
    # #2117: this tree, after every member ran, is what the next round reuses against.
    _CYCLE_VERIFIED_FP="$(_cycle_tree_fingerprint 2>/dev/null || true)"
    _CYCLE_VERIFIED_ITER="$iter"
    _CYCLE_VERIFIED_BLOB="$blob"
    unset ZBUILD_CYCLE_ITER ZBUILD_CYCLE_ID ZBUILD_STAGE_IO_SEQ_LABEL
    # ZBUILD_OUTER_ROUND: cleared by the cycle_orchestrator_run wrapper (#2325).
    # #566: the caller's ZBUILD_CURRENT_STAGE back (unset when it had none).
    if [[ $_prior_stage_set -eq 1 ]]; then
        export ZBUILD_CURRENT_STAGE="$_prior_stage"
    else
        unset ZBUILD_CURRENT_STAGE
    fi
    _cycle_write_round_summary "$state_file" "$iter" "$blob"
    _CYCLE_LAST_VERDICTS_BLOB="$blob"
    _CYCLE_LAST_FAILURE_COUNT="$fail"
    # #511 Pin 10 / ADR-047 §4: failure_count fidelity. The orchestrator's
    # default is the count of stages with rc!=0 (always 0..|stages|). For a
    # build/test cycle that under-reports actual progress — a test run that
    # drops from 17 failing tests to 3 looks identical (fc=1 either way),
    # masking convergence and starving the divergence detector. Scan members
    # for one declaring capabilities.detailed_failure_count; read the artifact
    # + field it specifies (no literal stage name or filename).
    local _dfc_plugins_root="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}"
    local _dfc_ts _dfc_manifest _dfc_artifact _dfc_field
    for _dfc_ts in "${_CYCLE_STAGES[@]}"; do
        _dfc_manifest="$(manifest_graph_resolve_member "$_dfc_plugins_root" "$_dfc_ts" 2>/dev/null)" || continue
        _dfc_artifact="$(manifest_graph_capability_field "$_dfc_manifest" \
            "detailed_failure_count" "artifact" 2>/dev/null)" || continue
        _dfc_field="$(manifest_graph_capability_field "$_dfc_manifest" \
            "detailed_failure_count" "field" 2>/dev/null)" || continue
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

# ─── _cycle_handle_terminal <cycle_id> — runner-facing helper ────────────────
# The loop's reason → (a) cycle.complete event (durable, fd-event) and
# (b) operator-fd-2 exit banner via registered `cycle_exit_hook`.
# Silent-failure mitigation #8: this is the SINGLE choke point for cycle exit
# banner emission. All inline `cycle.complete` emit sites (max_iterations,
# plateau, divergence, aborted) route through here OR explicitly invoke the
# hook themselves; the runner calls it once after cycle_orchestrator_run as a
# backstop for paths the orchestrator didn't already cover (defensive — the
# event is idempotent at this layer since it carries reason; duplicate fd-2
# banners are guarded via _CYCLE_EXIT_BANNER_EMITTED).
_CYCLE_EXIT_BANNER_EMITTED=0
# cycle.complete once per loop run: the loop's own way out emits it and the
# runner's backstop call must not emit it again (#1850 review). Keyed by loop
# id, so an inner loop's event never silences its outer loop's.
declare -gA _CYCLE_COMPLETE_EMITTED=()
