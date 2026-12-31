#!/usr/bin/env bash
# core/pipeline/runner.sh — Pipeline orchestrator (issue #83, #208, #222, #225)
# ADR-054 (plugin contract), ADR-021 (resume contract), ADR-011 (platform-aware modularity),
# ADR-011 (pluggable orch backend)
set -euo pipefail

_RUNNER_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZBUILD_ROOT="$(cd "$_RUNNER_DIR/../.." && pwd)"

# shellcheck source=../contract/version.sh
source "$_ZBUILD_ROOT/core/contract/version.sh"

source "$_ZBUILD_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../scripts/lib/vision.sh
source "$_ZBUILD_ROOT/scripts/lib/vision.sh"
# proc-group.sh supplies zbuild_pg_kill for the always-run watchdog (#1801).
# shellcheck source=../../scripts/lib/proc-group.sh
source "$_ZBUILD_ROOT/scripts/lib/proc-group.sh"
# shellcheck source=../../scripts/lib/timeout-cmd.sh
source "$_ZBUILD_ROOT/scripts/lib/timeout-cmd.sh"   # zb_timer_wait: the run's limit (ADR-012 §3)
# ADR-021 (Wave 15-B #684) abort-propagation helpers — sourced before any
# dispatch site can call them; idempotent source guard inside.
source "$_ZBUILD_ROOT/scripts/lib/abort-propagation.sh"
# #796 / ADR-021 v3 R1: pipeline final status helper honoring on_max=continue.
# shellcheck source=../../scripts/lib/runner-final-status.sh
source "$_ZBUILD_ROOT/scripts/lib/runner-final-status.sh"
# shellcheck source=../../scripts/lib/run-open-items.sh
source "$_ZBUILD_ROOT/scripts/lib/run-open-items.sh"   # run_end_words, open_items_markdown (#2330)
# shellcheck source=../../scripts/lib/stage-stop-word.sh
source "$_ZBUILD_ROOT/scripts/lib/stage-stop-word.sh"   # _runner_stage_stop_word_v (#2582, #2611)
# shellcheck source=../../scripts/lib/stage-requires.sh
source "$_ZBUILD_ROOT/scripts/lib/stage-requires.sh"   # stage_requires_gate (#2611)
source "$_ZBUILD_ROOT/core/output/stage-colors.sh"
source "$_ZBUILD_ROOT/core/state/atomic.sh"
source "$_ZBUILD_ROOT/core/state/resume.sh"
# shellcheck source=../state/issue-lock.sh
source "$_ZBUILD_ROOT/core/state/issue-lock.sh"
# shellcheck source=../claim/claim.sh
source "$_ZBUILD_ROOT/core/claim/claim.sh"
# shellcheck source=../state/run-cap.sh
source "$_ZBUILD_ROOT/core/state/run-cap.sh"
# shellcheck source=../state/layout.sh
source "$_ZBUILD_ROOT/core/state/layout.sh"
# shellcheck source=../../scripts/lib/identity.sh
source "$_ZBUILD_ROOT/scripts/lib/identity.sh"
# #887: capture whether the operator PINNED any events location BEFORE
# event-bus.sh defaults them to $HOME/.zbuild/state — so per-run isolation
# overrides only the default, never an explicit operator/test override.
_ZBUILD_EVENTS_PINNED=""
[[ -n "${ZBUILD_EVENTS_DIR:-}${ZBUILD_EVENTS_JSONL:-}" ]] && _ZBUILD_EVENTS_PINNED=1
source "$_ZBUILD_ROOT/core/event-bus/event-bus.sh"
source "$_ZBUILD_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../config/config.sh
source "$_ZBUILD_ROOT/core/config/config.sh"
zbuild_config_init
# shellcheck source=../memory/contract.sh
source "$_ZBUILD_ROOT/core/memory/contract.sh"
memory_init || { echo "runner: memory backend failed to initialize" >&2; exit 1; }
source "$_ZBUILD_ROOT/core/detect/platforms.sh"
source "$_ZBUILD_ROOT/core/pipeline/template.sh"
source "$_ZBUILD_ROOT/core/pipeline/template-resolver.sh"
# #2105: warm the manifest and discovery caches HERE, in the runner's own file
# scope, before contract.sh's source-time _orch_load_backend walks the tree
# through `< <(discover_plugins)` — a walk whose memo dies in that process
# substitution, 2.5s before main() gets to its own prewarm (#1614 / #2090).
# Filled once at this scope, every subshell below inherits it.
if declare -F yaml_cache_prewarm >/dev/null 2>&1; then
    yaml_cache_prewarm "${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}"
fi
if declare -F discover_plugins >/dev/null 2>&1; then
    discover_plugins "${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}" >/dev/null 2>&1 || true
fi
# shellcheck source=../orch/contract.sh
source "$_ZBUILD_ROOT/core/orch/contract.sh"
# #1801 (ADR-011 §hard-error): if the backend failed to load as misconfigured, fail the
# pipeline here — before sourcing strategy modules or dispatching any stage.
# contract.sh's _orch_load_backend sets _ZBUILD_ORCH_BACKEND_DISPOSITION=misconfigured when
# the configured backend cannot be found or sourced.
if [[ "${_ZBUILD_ORCH_BACKEND_DISPOSITION:-}" == "misconfigured" ]]; then
    echo "runner: orchestrator backend misconfigured: ${_ZBUILD_ORCH_BACKEND_ALIAS:-unknown}" >&2
    exit 1
fi
# Strategy modules (ADR-011 §fanout/sequential/composite, issue #222; map ADR-054)
source "$_ZBUILD_ROOT/core/pipeline/strategies/fanout.sh"
source "$_ZBUILD_ROOT/core/pipeline/strategies/sequential.sh"
source "$_ZBUILD_ROOT/core/pipeline/strategies/composite.sh"
source "$_ZBUILD_ROOT/core/pipeline/strategies/map.sh"
# Runner helpers extracted from this file in #279 to keep it under the
# CLAUDE.md 500-line cap.
source "$_ZBUILD_ROOT/core/pipeline/dispatch.sh"
source "$_ZBUILD_ROOT/core/pipeline/state_helpers.sh"
# ADR-077 (#496) pre-flight inter-stage data contract validator.
source "$_ZBUILD_ROOT/core/pipeline/contract-validator.sh"
# #507 verdict-driven stage-complete indicator (ADR-068 / ADR-077 amendment).
source "$_ZBUILD_ROOT/core/pipeline/verdict.sh"
# ADR-067 §1 / ADR-054 §3 (#1826): the runtime half of the input contract —
# declared inputs become resolved paths and are handed to `run`. Every behaviour
# it adds is unconditional as of #1825; sourced unconditionally
# because _runner_validate_startup_preflight delegates its renderer here.
source "$_ZBUILD_ROOT/core/pipeline/input-resolve.sh"
# #2152 (ADR-065 §5): fill the input-resolve maps HERE, in this shell. Every
# reader runs `_inputs_stage_manifest` inside a `$( )`; without this fill each
# of the ~40 reads per run rescanned every manifest (2,255 awks on a mocked run).
if declare -F _inputs_scan_manifests >/dev/null 2>&1; then
    _inputs_scan_manifests "${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}" 2>/dev/null || true
fi
# #1823 (ADR-054 §4): rc ∈ {0,1} — the narrowing, the observation captured before
# it, and the one place a legacy engine rc becomes a word.
source "$_ZBUILD_ROOT/core/pipeline/dispatch-rc.sh"
# #1823: the throttle marker the router arms and this dispatch boundary reads.
# Sourced for the marker helpers, not the classifier — the router's own detector
# runs inside the plugin subshell and cannot hand its finding back any other way.
source "$_ZBUILD_ROOT/scripts/lib/router-rc-classify.sh"
# ADR-021 (#512) outer-cycle orchestrator (F1, flag-gated by ZBUILD_CYCLES_ENABLED).
source "$_ZBUILD_ROOT/core/pipeline/cycle-orchestrator.sh"
# ADR-021 (#1581) prior-work reuse: generic, stage-agnostic artifact persistence
# to the state branch (zbuild/state/issue-<N>). The runner restores prior artifacts
# once at startup and snapshots at each stage boundary; it names no stage.
source "$_ZBUILD_ROOT/core/state/artifact-persist.sh"
# ADR-059 (#1640): the per-run worktree is engine-owned run infrastructure, so
# the runner — not any plugin — acquires it before the first stage dispatches.
# shellcheck source=../../scripts/lib/worktree.sh
source "$_ZBUILD_ROOT/scripts/lib/worktree.sh"
# #2264: a stage can leave HEAD off the run branch; every stage end puts it back.
# shellcheck source=../../scripts/lib/run-branch.sh
source "$_ZBUILD_ROOT/scripts/lib/run-branch.sh"
# shellcheck source=../../scripts/lib/run-branch-setup.sh
source "$_ZBUILD_ROOT/scripts/lib/run-branch-setup.sh"
# ADR-021 §5 (#1944): run-level wall-clock limit resolver lives in stage-limits.sh
# alongside all other limit-resolution functions.
# shellcheck source=../../scripts/lib/stage-limits.sh
source "$_ZBUILD_ROOT/scripts/lib/stage-limits.sh"
# shellcheck source=../../scripts/lib/item-ids.sh
source "$_ZBUILD_ROOT/scripts/lib/item-ids.sh"   # zb_id_prefixes_check (#2482)

# Groups of this file's functions live in the files below, moved whole (no behaviour
# change, 2026-12-13) so each file stays under 500 lines (ADR-065).
# shellcheck source=./runner-halts.sh
source "$_RUNNER_DIR/runner-halts.sh"
# shellcheck source=./runner-report.sh
source "$_RUNNER_DIR/runner-report.sh"
# shellcheck source=./runner-preflight.sh
source "$_RUNNER_DIR/runner-preflight.sh"
# shellcheck source=./runner-render-end.sh
source "$_RUNNER_DIR/runner-render-end.sh"
# shellcheck source=./runner-render-dividers.sh
source "$_RUNNER_DIR/runner-render-dividers.sh"
# shellcheck source=./runner-worktree.sh
source "$_RUNNER_DIR/runner-worktree.sh"

# Helpers extracted to dispatch.sh / state_helpers.sh in #279:
#   resolve_stage_plugin       → core/pipeline/dispatch.sh
#   _update_stage_status         } → core/pipeline/state_helpers.sh
#   _set_pipeline_status
#   (+ their _zbuild_runner_set_* jq filter helpers)

# Globals (not local) so EXIT trap can read them after main() returns.
_runner_run_id="" _runner_issue="" _runner_ended=false _runner_state_file=""
# ADR-021 §5 (#1944): run-level watchdog globals — PID of the watchdog background
# subshell (killed by the EXIT trap on clean exit) and the resolved limit in seconds.
_RUNNER_WATCHDOG_PID=""
_RUNNER_MAX_RUN_S=""
# #1878: last reported snapshot-failure reason, so a static precondition is
# reported once rather than once per stage boundary.
_RUNNER_LAST_SNAPSHOT_FAIL_REASON=""

# _runner_stage_stop_word_v: scripts/lib/stage-stop-word.sh (#2611: the loop uses it too).

# ─── stage-start time cache (#508) ───────────────────────────────────────────
# Populated immediately before _render_stage_divider for each stage; read at
# the ✓/✗ complete/fail sites to compute the duration suffix. assoc array so
# nested / out-of-order stages (none today, but safe) still resolve correctly.
declare -gA _RUNNER_STAGE_START_MS=()

# ─── pipeline-wide start time cache (#525) ───────────────────────────────────
# Populated once at the top of main() right after _runner_run_id is sanitized
# (well before the EXIT trap installs) so every pipeline.end emit site — incl.
# preflight failure (L289) and the EXIT trap — can render a duration. Empty
# until set; readers degrade to "?s" on cache-miss (mirrors _runner_duration_token).
_RUNNER_PIPELINE_START_MS=""

# ─── _runner_status_comment_spawn (runner-report.sh) <state_dir> <events> <root>
# #2131 (ADR-064): the live run-status comment is a SIDECAR that tails
# events.jsonl — the engine never renders GitHub markdown itself, it only
# starts an observer and stops it. Spawned here, in the runner, so a local
# `zbuild pipeline start --issue N` and the CI workflow share one code path
# (CI needs no extra step: GITHUB_TOKEN is already job-level env). Every
# gate that keeps a test's temp repo off GitHub lives in rsc_enabled; the
# harness also pins ZBUILD_STATUS_COMMENT=0. The sidecar's fd 3 is closed so
# it never holds the stage-io channel open.
_RUNNER_STATUS_COMMENT_PID=""

# The contract-reader seam (#963, #1783): when a run grades itself, and its snapshot.
# shellcheck source=./runner-self-grade.sh
source "$_RUNNER_DIR/runner-self-grade.sh"
# shellcheck source=./runner-main-start.sh
source "$_RUNNER_DIR/runner-main-start.sh"
# shellcheck source=./runner-main-admit.sh
source "$_RUNNER_DIR/runner-main-admit.sh"
# shellcheck source=./runner-main-traps.sh
source "$_RUNNER_DIR/runner-main-traps.sh"
# shellcheck source=./runner-main-arm.sh
source "$_RUNNER_DIR/runner-main-arm.sh"
# shellcheck source=./runner-main-hooks.sh
source "$_RUNNER_DIR/runner-main-hooks.sh"
# shellcheck source=./runner-units.sh
source "$_RUNNER_DIR/runner-units.sh"
# shellcheck source=./runner-stages.sh
source "$_RUNNER_DIR/runner-stages.sh"

# shellcheck disable=SC2034  # its locals are set and read by its steps (#2743)
main() {
    # Each step returns 0; what main does next is in _rn_next (return:<code>,
    # or in a loop continue / break). Each step's locals are declared here, as
    # they were in main, so the traps and the later steps still see them (#2743).
    local _rn_next=""
    local issue goal dry_run template resume_mode from_stage no_resume force
    local self_host _sf_issue _ls_dir _ls_issue plugins_root state_dir
    local _state_is_default template_file _existing_issue
    _rn_next=""
    _runner_main_args "$@"
    case "$_rn_next" in return:*) return "${_rn_next#return:}" ;; esac
    local active_stages _cv_stages_nl _cv_sf _vg_mode _vg_path _vg_search_hint
    local _vg_diag stage plugin_dir state_file _fs_valid _fs_s _fv_cyc
    local -a _rn_flow
    _rn_next=""
    _runner_main_template
    case "$_rn_next" in return:*) return "${_rn_next#return:}" ;; esac
    local existing_status recommendation _lr_resolved_dir _lr_recommendation
    local _lr_raw_run_id _lr_raw_issue _raw_run_id _rk
    _rn_next=""
    _runner_main_resume
    case "$_rn_next" in return:*) return "${_rn_next#return:}" ;; esac
    local _runner_lock_key
    _rn_next=""
    _runner_main_admit
    case "$_rn_next" in return:*) return "${_rn_next#return:}" ;; esac
    local _wt_key
    _rn_next=""
    _runner_main_claim
    case "$_rn_next" in return:*) return "${_rn_next#return:}" ;; esac
    _runner_main_define_exit
    _runner_main_define_signal
    local _DETECTED_PLATFORMS _eng_sha _eng_br _RUNNER_SELF_PID
    local skip_until_stage _template_has_cycle _u _cycles_enabled_raw
    local _has_cycle_unit _pu _template_has_map _run_dispatch_units
    _rn_next=""
    _runner_main_arm
    case "$_rn_next" in return:*) return "${_rn_next#return:}" ;; esac
    _runner_main_define_abort
    _runner_main_define_hooks

    if [[ $_run_dispatch_units -eq 1 ]]; then
        local _unit _rc=0
        # #527: track non-zero cycle terminations across the dispatch loop so the
        # final pipeline_status write below reflects unconverged outcomes as
        # `failed` instead of silently overwriting them with `complete`.
        # rc 1 (max_iterations) → cycle continued to review;
        # ADR-068 fail-closed coercion (#485) must remain authoritative, but the
        # pipeline-level status must also reflect the cycle's non-convergence.
        local _RUNNER_CYCLE_UNCONVERGED=0
        local _RUNNER_CYCLE_UNCONVERGED_REASON=""
        local _RUNNER_CYCLE_UNCONVERGED_ID=""
        # #796 / ADR-021 v3 R1: capture on_max value of the unconverged cycle
        # so the final-status aggregator can honor on_max=continue.
        local _RUNNER_CYCLE_UNCONVERGED_ON_MAX=""
        # #682 (Wave 15-D): cardinal counter for the cycle-aware dispatch loop.
        # Each unit (stage OR cycle) occupies ONE cardinal slot — cycles render
        # internal `<iter>.<position>` labels via the orchestrator while linear
        # stages render the cardinal directly via ZBUILD_STAGE_IO_SEQ_LABEL.
        local _runner_cardinal=0
        local _ui
        local _rq_held _cyc_id _dc_safe _dc_stages_var _dc_csv _dc_m _dc_plugin_dir
        local _dc_manifest _dc_prim _dc_resolved _cyc_stages_csv _cyc_safe
        local _cyc_stages_var _cyc_max_var _cyc_max _cyc_desc_var _cyc_desc
        local _cyc_outcome _on_max_var _mg_id _mg_safe _mg_elems_var _mg_elems_csv
        local _mg_max_var _mg_max _ust _du_plugin_dir _du_manifest _du_prim_path
        local _du_resolved _sc _ts _ust_stop
        for (( _ui = 0; _ui < ${#_TPL_DISPATCH_UNITS[@]}; _ui++ )); do
            _rn_next=""
            _runner_unit_requires
            case "$_rn_next" in continue) continue ;; break) break ;; return:*) return "${_rn_next#return:}" ;; esac
            case "$_unit" in
                cycle:*) _runner_unit_cycle ;;
                map:*) _runner_unit_map ;;
                stage:*) _runner_unit_stage ;;
            esac
            case "$_rn_next" in continue) continue ;; break) break ;; return:*) return "${_rn_next#return:}" ;; esac
        done
        _runner_run_end "$state_file" "$state_dir"
        return
    fi

    # #682 (Wave 15-D): cardinal counter for the legacy linear stage loop.
    # Increments per active stage; exported as ZBUILD_STAGE_IO_SEQ_LABEL so the
    # stage-io banner renders `seq=N` reflecting position in the pipeline rather
    # than the per-stage cardinal (which collides across stages on retries).
    local _runner_linear_cardinal=0
    local _sk_plugin_dir _sk_manifest _sk_prim_path _sk_resolved _sc_color _sc_ts
    local strategy rc _effective_strategy _lp _lu pool_id _ls_word _verdict_manifest
    local _verdict_class _vcr_state _vcr_contract _vcr_verdict _vcr_disp _vcr_reason
    local _vcr_viol _vcr_path _vcr_present _vcr_kind _vraw _vg _vc _sc2 _cc_ts
    local _cc_dur _f1_ts _f1_dur _ln_dir _ln_manifest _ln_disp
    local _ln_reason _ln_stop _f2_ts _f2_dur
    for stage in "${active_stages[@]}"; do
        _rn_next=""
        _runner_stage_gate
        case "$_rn_next" in continue) continue ;; break) break ;; return:*) return "${_rn_next#return:}" ;; esac
        _runner_stage_run
        case "$_rn_next" in continue) continue ;; break) break ;; return:*) return "${_rn_next#return:}" ;; esac
    done

    _runner_run_end "$state_file" "$state_dir"   # by the records, as the dispatch-unit path (audit C3 of D-2)
}

# Only run main when executed directly, not when sourced for function access.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
