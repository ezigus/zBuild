#!/usr/bin/env bash
# core/pipeline/runner.sh — Pipeline orchestrator (issue #83, #208, #222, #225)
# ADR-001 (plugin contract), ADR-006 (resume contract), ADR-009 (platform-aware modularity),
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
# ADR-025 (Wave 15-B #684) abort-propagation helpers — sourced before any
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
source "$_ZBUILD_ROOT/core/pipeline/resolver.sh"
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
# Strategy modules (ADR-009 §fanout/sequential/composite, issue #222; map ADR-047)
source "$_ZBUILD_ROOT/core/pipeline/strategies/fanout.sh"
source "$_ZBUILD_ROOT/core/pipeline/strategies/sequential.sh"
source "$_ZBUILD_ROOT/core/pipeline/strategies/composite.sh"
source "$_ZBUILD_ROOT/core/pipeline/strategies/map.sh"
# Runner helpers extracted from this file in #279 to keep it under the
# CLAUDE.md 500-line cap.
source "$_ZBUILD_ROOT/core/pipeline/dispatch.sh"
source "$_ZBUILD_ROOT/core/pipeline/state_helpers.sh"
# ADR-020 (#496) pre-flight inter-stage data contract validator.
source "$_ZBUILD_ROOT/core/pipeline/contract-validator.sh"
# #507 verdict-driven stage-complete indicator (ADR-019 / ADR-020 amendment).
source "$_ZBUILD_ROOT/core/pipeline/verdict.sh"
# ADR-055 §1 / ADR-054 §2 (#1826): the runtime half of the input contract —
# declared inputs become resolved paths and are handed to `run`. Every behaviour
# it adds is unconditional as of #1825; sourced unconditionally
# because _runner_validate_startup_preflight delegates its renderer here.
source "$_ZBUILD_ROOT/core/pipeline/input-resolve.sh"
# #2152 (ADR-065 §3): fill the input-resolve maps HERE, in this shell. Every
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
# ADR-039 (#1131) parallel stage-group executor (sibling of the cycle orchestrator).
source "$_ZBUILD_ROOT/core/pipeline/parallel-orchestrator.sh"
# ADR-050 (#1581) prior-work reuse: generic, stage-agnostic artifact persistence
# to the state branch (zbuild/state/issue-<N>). The runner restores prior artifacts
# once at startup and snapshots at each stage boundary; it names no stage.
source "$_ZBUILD_ROOT/core/state/artifact-persist.sh"
# ADR-052 (#1640): the per-run worktree is engine-owned run infrastructure, so
# the runner — not any plugin — acquires it before the first stage dispatches.
# shellcheck source=../../scripts/lib/worktree.sh
source "$_ZBUILD_ROOT/scripts/lib/worktree.sh"
# #2264: a stage can leave HEAD off the run branch; every stage end puts it back.
# shellcheck source=../../scripts/lib/run-branch.sh
source "$_ZBUILD_ROOT/scripts/lib/run-branch.sh"
# shellcheck source=../../scripts/lib/run-branch-setup.sh
source "$_ZBUILD_ROOT/scripts/lib/run-branch-setup.sh"
# ADR-054 §11 (#1944): run-level wall-clock limit resolver lives in stage-limits.sh
# alongside all other limit-resolution functions.
# shellcheck source=../../scripts/lib/stage-limits.sh
source "$_ZBUILD_ROOT/scripts/lib/stage-limits.sh"
# shellcheck source=../../scripts/lib/item-ids.sh
source "$_ZBUILD_ROOT/scripts/lib/item-ids.sh"   # zb_id_prefixes_check (#2482)

_usage() {
    # Usage shown on error or --help. Unix convention: stderr (#619).
    cat >&2 <<EOF
Usage: runner.sh --issue <N>|--goal "<text>" [--dry-run] [--template <id>]
                 [--resume] [--from-stage <stage>] [--no-resume] [--force]
  --issue <N>       GitHub issue number to work
  --goal "<text>"   Pipeline goal description (alternative to --issue)
  --dry-run         Print the stage plan without executing anything
  --template <id>   Pipeline template to use (default: simple)
  --resume          Resume an existing run (skip completed stages)
  --from-stage <s>  Skip ahead to stage <s> when resuming (emits warning)
  --no-resume       Recreate: start fresh even if a state exists and restore no
                    prior-run work (default: resume, reusing prior work;
                    ZBUILD_RESUME=0 is the same, #2225)
  --force           Resume even if status=aborted
  --self-host       Dogfood zBuild's own engine: redirect read-only contract-
                    grammar libs to a working-tree snapshot (#963, ADR-023)

Environment:
  ZBUILD_PLATFORM_OVERRIDE  Force a single platform; detection short-circuits.
  ZBUILD_SCOPE_PATHS        Newline-delimited scope paths; written as '+ <path>' entries.
  ZBUILD_SELF_HOST          Set to 1 to enable self-host mode (same as --self-host).
  ZBUILD_CONTRACT_LIB_DIR   Override dir contract-reader stages source grammar libs from.
EOF
}

# Helpers extracted to dispatch.sh / state_helpers.sh in #279:
#   _find_plugin_for_stage       → core/pipeline/dispatch.sh
#   write_scope_override
#   _update_stage_status         } → core/pipeline/state_helpers.sh
#   _set_pipeline_status
#   (+ their _zbuild_runner_set_* jq filter helpers)

# Globals (not local) so EXIT trap can read them after main() returns.
_runner_run_id="" _runner_issue="" _runner_ended=false _runner_state_file=""
# ADR-054 §11 (#1944): run-level watchdog globals — PID of the watchdog background
# subshell (killed by the EXIT trap on clean exit) and the resolved limit in seconds.
_RUNNER_WATCHDOG_PID=""
_RUNNER_MAX_RUN_S=""
# #1878: last reported snapshot-failure reason, so a static precondition is
# reported once rather than once per stage boundary.
_RUNNER_LAST_SNAPSHOT_FAIL_REASON=""

# ─── _runner_leaf_contract_halt <state_file> <stage> <reason> ───────────────
# A leaf stage whose v2 result the engine rejected ends the run; rc 0 when it
# did. A cycle already halts on this (#550); a leaf recorded `error` and went on,
# which is how #1835's run shipped a plan result with no `reason`. Safe ahead of
# #1798: a contract violation is a zBuild defect (ADR-054 §6 `broken`), never a
# transient failure, so this cannot turn a network hiccup into a dead run.
# Reads main()'s _runner_run_id / _runner_issue and sets its _runner_ended.
_runner_leaf_contract_halt() {
    local sf="$1" st="$2" why="${3:-}"
    [[ "$why" == contract_violation:* ]] || return 1
    _update_stage_status "$sf" "$st" "failed"
    _set_pipeline_status "$sf" "failed"
    eb_emit_event "stage.fail" "stage=$st" "reason=$why" 2>/dev/null || true
    eb_emit_event "pipeline.end" "status=failed" "stage=$st" "reason=$why" \
        "run_id=${_runner_run_id:-}" "issue=${_runner_issue:-}" 2>/dev/null || true
    _RUNNER_END_REASON="$why"   # #2607: the end-of-run words say this stop
    _render_pipeline_end "failed" "$st"
    _runner_ended=true
    error "Stage $st wrote a result the engine rejects ($why) — a zBuild defect; the run stops here"
    return 0
}

# _runner_stage_stop_word_v: scripts/lib/stage-stop-word.sh (#2611: the loop uses it too).

# ─── _runner_leaf_verdict_halt <state_file> <stage> <class> <raw> ────────────
# #1798 (ADR-054 §4): a leaf stage that reports a failure ends the run; rc 0
# when it did. <class> is the classified verdict the runner already read
# (runner_read_stage_verdict: fail, or a structural word passed through);
# <raw> is the stage's own word, which the run's end names. A cycle acts on its
# members' verdicts; a leaf used to record one, pick a glyph from it and
# complete anyway. A template opts a stage out with `blocking: false`
# (ADR-013) — advisory by declaration, never by accident.
_runner_leaf_verdict_halt() {
    local sf="$1" st="$2" v="${3:-}" raw="${4:-}"
    case "$v" in
        fail|error|block|scope_violation|corrupt_diff) ;;
        *) return 1 ;;
    esac
    [[ "$(template_stage_blocking "$st" 2>/dev/null)" == "false" ]] && return 1
    [[ -n "$raw" && "$raw" != "missing" ]] || raw="$v"
    _update_stage_status "$sf" "$st" "failed"
    _zbuild_state_set_stage_verdict "$sf" "$st" "$v"
    _set_pipeline_status "$sf" "failed"
    # No `rc=` field: the stage exited 0, so a verdict-triggered stage.fail
    # carries the stage's word (`verdict=`) instead — as the contract halt
    # carries `reason=` alone. A consumer of stage.fail reads either shape.
    eb_emit_event "stage.fail" "stage=$st" "verdict=$raw" "reason=stage_failed:$raw" 2>/dev/null || true
    eb_emit_event "pipeline.end" "status=failed" "stage=$st" "reason=stage_failed:$raw" \
        "run_id=${_runner_run_id:-}" "issue=${_runner_issue:-}" 2>/dev/null || true
    _RUNNER_END_REASON="stage_failed:$raw"   # #2607: the end-of-run words say this stop
    _render_pipeline_end "failed" "$st"
    _runner_ended=true
    error "Stage $st reported $raw — the run stops here"
    return 0
}

# ─── _runner_note_push_failure <stage> (#2187) ───────────────────────────────
# Report a failed stage-end push once per distinct reason, on the same channel
# and dedupe as a failed snapshot.
_runner_note_push_failure() {
    [[ "${_ARTIFACT_PERSIST_LAST_STATUS:-}" == "failed" ]] || return 0
    [[ "${_ARTIFACT_PERSIST_LAST_REASON:-}" != "${_RUNNER_LAST_SNAPSHOT_FAIL_REASON:-}" ]] || return 0
    _RUNNER_LAST_SNAPSHOT_FAIL_REASON="${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
    eb_emit_event "artifact.snapshot.failed" "stage=${1:-unknown}" "issue=$_runner_issue" \
        "reason=${_ARTIFACT_PERSIST_LAST_REASON:-unknown}" 2>/dev/null || true
    warn "stage-end push failed at stage '${1:-unknown}': ${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
}

# ─── _runner_push_work_branch <state_dir> <stage> (#2187) ────────────────────
# When the run has a work branch on origin (ZBUILD_WORKSPACE_BRANCH — CI sets
# zbuild/issue-N-ci), push the run's commits to it at every stage end, so a new
# session can pick them up even if this runner dies. No changes, no save: only
# when HEAD carries commits past the commit the run started from, which the
# engine sets before any stage (#2367; #1801 run 38290215955: the end of hydrate
# force-pushed main over the branch's earlier work). Advisory: a failure is
# reported, never fatal.
_runner_push_work_branch() {
    local _branch="${ZBUILD_WORKSPACE_BRANCH:-}"
    [[ -n "$_branch" ]] || return 0
    local _repo="${ZBUILD_REPO_ROOT:-}"
    [[ -n "$_repo" ]] || _repo="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    [[ -n "$_repo" ]] || return 0
    git -C "$_repo" remote get-url origin >/dev/null 2>&1 || return 0
    local _base="${ZBUILD_RUN_START_COMMIT:-}" _ahead
    [[ -n "$_base" ]] || return 0
    _ahead="$(git -C "$_repo" rev-list --count "$_base..HEAD" 2>/dev/null || echo 0)"
    [[ "$_ahead" =~ ^[0-9]+$ && "$_ahead" -gt 0 ]] || return 0
    local _err
    if _err="$(git -C "$_repo" push --force -q origin "HEAD:refs/heads/$_branch" 2>&1)"; then
        return 0
    fi
    _ARTIFACT_PERSIST_LAST_STATUS="failed"
    # #2588: GitHub's words kept, the engine's tokens masked (as the state push).
    local _wb_why=""; _artifact_persist_push_reason_v _wb_why <(printf '%s\n' "$_err")
    _ARTIFACT_PERSIST_LAST_REASON="git push work branch $_branch failed: ${_wb_why:-<no stderr>}"
    _runner_note_push_failure "${2:-unknown}"
    return 0
}

# ─── _runner_keep_head_on_branch <state_dir> <stage> (#2264) ─────────────────
# A model call can leave HEAD off the run branch; every later commit then lands
# on HEAD alone while the branch ref — which pr-open checks out and the post-run
# step pushes — falls behind. #1844 run 37066147994 lost its work that way. At
# every stage end, put HEAD back on the branch when that drops nothing, and say
# which stage left it off; when the two diverged, move nothing and say so.
_runner_keep_head_on_branch() {
    local _stage="${2:-unknown}" _branch="${ZBUILD_RUN_BRANCH:-}"
    [[ -n "$_branch" ]] || return 0
    local _repo="${ZBUILD_REPO_ROOT:-}"
    [[ -n "$_repo" ]] || _repo="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    [[ -n "$_repo" ]] || return 0
    zbuild_keep_head_on_branch "$_repo" "$_branch"
    case "$ZBUILD_HEAD_OUTCOME" in
        reattached)
            eb_emit_event "pipeline.head.reattached" "stage=$_stage" "branch=$_branch" \
                "was=$ZBUILD_HEAD_WAS" 2>/dev/null || true
            warn "stage '$_stage' left HEAD off the run branch ($ZBUILD_HEAD_WAS) — moved '$_branch' to HEAD" ;;
        diverged)
            eb_emit_event "pipeline.head.diverged" "stage=$_stage" "branch=$_branch" \
                "was=$ZBUILD_HEAD_WAS" 2>/dev/null || true
            warn "stage '$_stage' left HEAD off the run branch and the two diverged — '$_branch' not moved" ;;
    esac
    return 0
}

# ─── _runner_snapshot_artifacts <state_dir> <stage> (ADR-050, #1581/#1878) ───
# Snapshot the artifact area onto the state branch at a stage boundary, so a
# completed stage's work survives a mid-run crash/rate-limit and is available to
# the next run. Stage-agnostic (snapshots whatever files exist) and advisory —
# never blocks a run.
#
# #1878: ONE definition, called from every stage-completion site on the LIVE
# dispatch-unit path. It previously existed only inline in the legacy linear stage
# loop below — which no shipped template reached then (any cycle/map/parallel unit
# sets _run_dispatch_units=1, and every terminal branch of that block returns), so
# the snapshot was never invoked at all and the store was always empty. That is
# item 1 of #1807.
#
# #1878: also no longer swallows stderr. A snapshot that fails now says so, with
# the failing git operation named, instead of returning 1 into a `2>/dev/null`
# and leaving no trace anywhere.
_runner_snapshot_artifacts() {
    # $1 may be empty: the cycle-orchestrator call site is several frames from
    # main(), and relying on main()'s `state_dir` local reaching it through
    # dynamic scope is exactly the kind of implicit coupling that makes a call
    # site silently no-op. The runner exports the resolved per-run value at
    # runner.sh:1739, so fall back to that.
    local _snap_state_dir="${1:-}" _snap_stage="${2:-unknown}"
    [[ -n "$_snap_state_dir" ]] || _snap_state_dir="${ZBUILD_STATE_DIR:-}"
    [[ -n "$_snap_state_dir" ]] || return 0
    # Before the identity guard: a --goal or local run needs its branch kept too.
    _runner_keep_head_on_branch "$_snap_state_dir" "$_snap_stage"
    # #1931: identity, not issue number. `issue > 0` excluded every --goal run
    # from the durable store, so nothing was ever snapshotted for one and the
    # push had nothing to send.
    _artifact_persist_has_identity "$_runner_issue" || return 0

    _artifact_persist_snapshot "$_snap_state_dir" "$_runner_issue" || true
    case "${_ARTIFACT_PERSIST_LAST_STATUS:-}" in
        saved)
            eb_emit_event "artifact.snapshot.saved" \
                "stage=$_snap_stage" "issue=$_runner_issue" \
                "skipped=${_ARTIFACT_PERSIST_LAST_SKIPPED:-0}" 2>/dev/null || true
            ;;
        failed)
            # Loud, not fatal. This event is the whole point of #1878: the defect
            # went undiagnosed for the life of the feature because the failure had
            # no channel to surface on.
            #
            # Deduped on the reason. Most failures are a STATIC precondition — no
            # resolvable repository, a ref D/F conflict — so they recur identically
            # at every stage boundary. Reporting the first occurrence keeps the
            # signal; repeating it once per stage is noise that trains an operator
            # to ignore the event. A CHANGED reason is always reported.
            if [[ "${_ARTIFACT_PERSIST_LAST_REASON:-}" != "${_RUNNER_LAST_SNAPSHOT_FAIL_REASON:-}" ]]; then
                _RUNNER_LAST_SNAPSHOT_FAIL_REASON="${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
                eb_emit_event "artifact.snapshot.failed" \
                    "stage=$_snap_stage" "issue=$_runner_issue" \
                    "reason=${_ARTIFACT_PERSIST_LAST_REASON:-unknown}" 2>/dev/null || true
                warn "artifact snapshot failed at stage '$_snap_stage': ${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
            fi
            ;;
        # empty / unchanged are not failures and are not events: emitting
        # `saved` for them is precisely the lie this change removes.
        *) : ;;
    esac
    # #2187: push at the stage end, not only when the run ends — a run killed
    # mid-way (job ceiling, SIGKILL) otherwise loses everything since its start.
    # Only for a run that declares where its work goes (ZBUILD_WORKSPACE_BRANCH;
    # the CI pipeline sets it). A plain local run — and every test — pushes
    # nothing here: tests have left state branches in real checkouts, and
    # this would put them on origin. The persist stage still pushes at the end.
    [[ -n "${ZBUILD_WORKSPACE_BRANCH:-}" ]] || return 0
    local _leak=""
    if _leak="$(_artifact_persist_find_secret "$_snap_state_dir/artifacts")"; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="refusing to push — artifact looks like it carries a credential (${_leak})"
        _runner_note_push_failure "$_snap_stage"
        # The scan covers the artifact area, not the working tree: the run's
        # code commits still go to the work branch.
        _runner_push_work_branch "$_snap_state_dir" "$_snap_stage"
        return 0
    fi
    if [[ "${_ARTIFACT_PERSIST_LAST_STATUS:-}" == "saved" ]]; then
        _artifact_persist_push "$_runner_issue" "${ZBUILD_REPO_ROOT:-}" || true
        _runner_note_push_failure "$_snap_stage"
    fi
    _runner_push_work_branch "$_snap_state_dir" "$_snap_stage"
    return 0
}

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

# ─── _runner_now_ms (#508) ───────────────────────────────────────────────────
# Millisecond wall clock. Honors ZBUILD_STAGE_IO_NOW_MS_OVERRIDE so goldens
# can pin the timestamp (same env var as stage-io.sh — single test contract;
# do NOT introduce a runner-specific override name). Non-numeric override is
# treated as unset (defensive: a stray export shouldn't crash the runner).
# Empty stdout on failure → caller renders "??:??:?? UTC" / "?s" — no crash.
_runner_now_ms() {
    local ovr="${ZBUILD_STAGE_IO_NOW_MS_OVERRIDE:-}"
    if [[ -n "$ovr" && "$ovr" =~ ^[0-9]+$ ]]; then
        printf '%s' "$ovr"
        return 0
    fi
    if [[ -n "${EPOCHREALTIME:-}" ]]; then
        local us="${EPOCHREALTIME/./}"
        printf '%s' $(( 10#${us} / 1000 ))
        return 0
    fi
    printf '%s' "$(( ${EPOCHSECONDS:-$(date -u +%s)} * 1000 ))"
}

# ─── _runner_status_comment_spawn <state_dir> <events_jsonl> <repo_root> ─────
# #2131 (ADR-064): the live run-status comment is a SIDECAR that tails
# events.jsonl — the engine never renders GitHub markdown itself, it only
# starts an observer and stops it. Spawned here, in the runner, so a local
# `zbuild pipeline start --issue N` and the CI workflow share one code path
# (CI needs no extra step: GITHUB_TOKEN is already job-level env). Every
# gate that keeps a test's temp repo off GitHub lives in rsc_enabled; the
# harness also pins ZBUILD_STATUS_COMMENT=0. The sidecar's fd 3 is closed so
# it never holds the stage-io channel open.
_RUNNER_STATUS_COMMENT_PID=""
_runner_status_comment_spawn() {
    local state_dir="$1" events_jsonl="$2" repo_root="${3:-$PWD}"
    _RUNNER_STATUS_COMMENT_PID=""
    # The explicit kill switch leaves NO trace — not even a log line. The
    # parity golden lists every file in the state dir, and every test runs
    # with the switch on (run-tests.sh); a "disabled" file there would be
    # noise in every fixture for a fact the operator already knows.
    [[ "${ZBUILD_STATUS_COMMENT:-1}" == "0" ]] && return 0
    local lib="$_ZBUILD_ROOT/scripts/lib/run-status-comment.sh"
    [[ -f "$lib" ]] || return 0
    # shellcheck source=../../scripts/lib/run-status-comment.sh
    source "$lib" 2>/dev/null || return 0
    rsc_enabled "$state_dir" "$repo_root" || return 0
    local slug; slug="$(zbuild_repo_slug "$repo_root" 2>/dev/null || true)"
    ( exec 3>&- 2>/dev/null
      exec bash "$lib" --events "$events_jsonl" --state-dir "$state_dir" \
           --parent-pid $$ --slug "$slug" --issue "${ZBUILD_ISSUE:-0}" \
           --run-id "${ZBUILD_RUN_ID:-}" --repo-root "$repo_root" ) \
        </dev/null >>"$state_dir/status-comment.log" 2>&1 &
    _RUNNER_STATUS_COMMENT_PID=$!
    return 0
}

# ─── _runner_early_exit_trap ─────────────────────────────────────────────────
# ADR-005 §1: the exit trap from the claim until main() sets its own — it frees
# what the run holds by then (the claim, the issue lock, the run-cap slot).
_runner_early_exit_trap() {
    trap '' INT TERM
    zbuild_claim_release
    zbuild_issue_lock_release || true
    zbuild_run_cap_release || true
}

# ─── _runner_status_comment_reap ─────────────────────────────────────────────
# Idempotent (clears the pid first) and rc-neutral (`return 0`, every line
# tolerant): it runs inside the EXIT trap under `set -e`, and the process exit
# status must never depend on GitHub. TERM, bounded wait, KILL backstop.
_runner_status_comment_reap() {
    local pid="${_RUNNER_STATUS_COMMENT_PID:-}"
    [[ -n "$pid" ]] || return 0
    _RUNNER_STATUS_COMMENT_PID=""
    if kill -0 "$pid" 2>/dev/null; then
        kill -TERM "$pid" 2>/dev/null || true
        local i
        for (( i = 0; i < ${ZBUILD_STATUS_COMMENT_REAP_TIMEOUT:-45} * 10; i++ )); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
        done
        kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true
    return 0
}

# ─── _runner_now_short (#508) — HH:MM:SS UTC for stage banners ───────────────
# Returns ??:??:?? UTC when the underlying clock primitive yields nothing
# (defensive — the operator-visible banner still renders without crashing).
_runner_now_short() {
    local ms; ms="$(_runner_now_ms)"
    if [[ -z "$ms" || ! "$ms" =~ ^[0-9]+$ ]]; then
        printf '??:??:?? UTC'
        return 0
    fi
    local sec=$(( ms / 1000 ))
    local out
    # The shell's clock, in UTC (ADR-065 §5); the date forms stay as the fallback.
    TZ=UTC printf -v out '%(%H:%M:%S UTC)T' "$sec" 2>/dev/null && [[ -n "$out" ]] && { printf '%s' "$out"; return 0; }
    out="$(date -u -r "$sec" +'%H:%M:%S UTC' 2>/dev/null \
        || date -u -d "@$sec" +'%H:%M:%S UTC' 2>/dev/null \
        || printf '??:??:?? UTC')"
    printf '%s' "$out"
}

# ─── _runner_duration_token <stage> (#508) ───────────────────────────────────
# Format the elapsed duration since the start cache was populated. Mirrors
# stage-io.sh::_stage_io_render_duration's "<N.N>s" for sub-minute durations;
# for >= 60 s we use "<m>m<ss>s" so a slow stage doesn't render as "127.4s".
# Cache miss → "?s" (no crash).
_runner_duration_token() {
    local stage="$1"
    local start="${_RUNNER_STAGE_START_MS[$stage]:-}"
    if [[ -z "$start" || ! "$start" =~ ^[0-9]+$ ]]; then
        printf '?s'
        return 0
    fi
    local now; now="$(_runner_now_ms)"
    if [[ -z "$now" || ! "$now" =~ ^[0-9]+$ ]]; then
        printf '?s'
        return 0
    fi
    local ms=$(( now - start ))
    (( ms < 0 )) && ms=0
    if (( ms < 60000 )); then
        awk -v m="$ms" 'BEGIN{printf "%.1fs", m/1000}'
    else
        local total_s=$(( ms / 1000 ))
        local mins=$(( total_s / 60 ))
        local secs=$(( total_s % 60 ))
        printf '%dm%02ds' "$mins" "$secs"
    fi
}

# ─── _runner_record_report <state_dir> <stage> <report-json> (#2189) ─────────
# Merge one dispatch's report into the run's record, artifacts/stage-reports.json
# (under artifacts/ so it is snapshotted and restored with the run): wiring
# files are unioned; owned files are kept per reporting stage, so the
# deny list can exempt the owner. Engine setup reads THIS record — never a
# stage's artifact by name. Best-effort: a failed merge leaves the prior record.
# Parallel members record concurrently, so the read-merge-write holds a mkdir
# lock (portable; flock is absent on stock macOS) — else a sibling's merge is lost.
# A lock left by a killed holder is reclaimed after 10s.
_runner_record_report() {
    local state_dir="$1" stage="$2" report="${3:-}"
    [[ -n "$state_dir" && -n "$stage" && -n "$report" && "$report" != "{}" ]] || return 0
    # Most stages report none of the setup fields — skip the lock and the jq fork.
    [[ "$report" == *'"owned_files"'* || "$report" == *'"wiring_files"'* ]] || return 0
    local rec="$state_dir/artifacts/stage-reports.json"
    local lock="$state_dir/.stage-reports.lock" _tries=0
    [[ -d "$state_dir/artifacts" ]] || mkdir -p "$state_dir/artifacts" 2>/dev/null || return 0
    # #2565: a lock held 10s was broken as a dead holder's, and a slow live one
    # (twelve parallel writers on a busy runner) lost a report. flock is freed
    # by the kernel when its holder dies, so it is never broken by hand.
    if declare -F zbuild_has_flock >/dev/null 2>&1 && zbuild_has_flock; then
        ( flock 9 || exit 0; _runner_report_merge "$rec" "$stage" "$report" ) \
            9>"$state_dir/.stage-reports.flock" 2>/dev/null || true
        return 0
    fi
    # Without flock: the lock records its holder and is broken only when that
    # holder is gone.
    local _held
    until mkdir "$lock" 2>/dev/null; do
        if (( ++_tries > ${_ZB_REPORT_LOCK_TRIES:-200} )); then
            _runner_report_lock_stale_v _held "$lock" && _runner_report_lock_break "$lock" "$_held"
            _tries=0
        fi
        sleep 0.05
    done
    printf '%s' "$BASHPID" > "$lock/pid" 2>/dev/null || true
    _runner_report_merge "$rec" "$stage" "$report"
    # Released only while it is still ours: a lock broken under a holder (2
    # minutes) may be another writer's by now.
    local _mine=""; IFS= read -r _mine 2>/dev/null < "$lock/pid" || true
    [[ "$_mine" == "$BASHPID" ]] && { rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null; }
    return 0
}

# _runner_report_merge <record> <stage> <report> — the report merged into the
# record; called under the record's lock.
_runner_report_merge() {
    local rec="$1" tmp="$1.tmp.$BASHPID"
    [[ -s "$rec" ]] || printf '{}' > "$rec"
    if jq --arg s "$2" --argjson r "$3" '
            .wiring_files = ((.wiring_files // []) + ($r.wiring_files // []) | unique)
          | if ($r.owned_files // null) != null
              then .owned_files = ((.owned_files // {}) + {($s): ($r.owned_files | unique)})
              else . end' "$rec" > "$tmp" 2>/dev/null; then
        mv -f "$tmp" "$rec"
    else
        rm -f "$tmp"
    fi
    return 0
}

# _runner_report_lock_stale_v <var> <lock_dir> — rc 0 when the lock's holder is
# gone, its recorded pid (or "" when it has none) into <var>. A holder is gone
# when its pid is not running, or when the lock is older than any merge takes
# (2 minutes): a pid can be reused, and a lock between its mkdir and its pid
# write has none.
_runner_report_lock_stale_v() {
    local -n _rls="$1"; _rls=""
    IFS= read -r _rls 2>/dev/null < "$2/pid" || true
    if [[ "$_rls" =~ ^[0-9]+$ ]] && kill -0 "$_rls" 2>/dev/null; then
        [[ -n "$(find "$2" -maxdepth 0 -mmin +2 2>/dev/null)" ]] && return 0
        return 1
    fi
    [[ "$_rls" =~ ^[0-9]+$ ]] && return 0
    [[ -n "$(find "$2" -maxdepth 0 -mmin +2 2>/dev/null)" ]]
}

# _runner_report_lock_break <lock_dir> <pid judged gone> — moved aside first, so
# two waiters cannot both break it; put back when another holder took it since.
_runner_report_lock_break() {
    local _dead="$1.dead.$BASHPID" _now=""
    mv "$1" "$_dead" 2>/dev/null || return 0
    IFS= read -r _now 2>/dev/null < "$_dead/pid" || true
    # Put back only where nothing stands: mv onto a new lock would move it inside.
    if [[ "$_now" != "$2" ]]; then [[ -e "$1" ]] || mv "$_dead" "$1" 2>/dev/null || true; return 0; fi
    rm -rf "$_dead" 2>/dev/null
    return 0
}

# ─── _runner_validate_leaf_resolvability <stages_arr_name> <plugins_root> ─────
# ADR-047 §5: the manifest-derived membership fence — the sole membership
# enforcement (the old hardcoded-roster fence is deleted, #1299). Every leaf in the
# resolved template flow must resolve to a plugin via resolve_stage_plugin
# (role-then-id, ADR-042); an unresolved leaf names the id.
#
# It is a CONTRACT check, so it is gated by the SAME ZBUILD_CONTRACT_VALIDATOR mode
# the inter-stage contract-validator uses (they must agree). Load-time membership
# enforcement is the ENFORCE-mode job; the opt-out modes (warn/off) skip it — so
# this preflight is a TRUE NO-OP whenever enforcement is off and never perturbs the
# mock-roster suites that drive runner.sh under warn (they resolve their leaves at
# dispatch via mocked plugin_hook_call, not through a real registry):
#   - enforce (default, real runs) / unset → ERROR fail-closed (rc=2). This is the
#     load-time guarantee that replaces the old canonical membership gate.
#   - warn / off (or any unknown mode)     → skip. Dispatch-time resolution
#     (resolve_stage_plugin in the stage loop) still fails a genuinely-missing
#     plugin mid-run — the backstop for opt-out runs.
# Takes the stage array BY NAME to avoid a subshell copy on read.
_runner_validate_leaf_resolvability() {
    local _arr_name="$1" plugins_root="$2"
    # Only enforce gates at load; warn/off/unknown are opt-outs → no-op. (The
    # default is enforce, matching contract-validator's default; unknown modes
    # degrade to non-enforce, exactly as contract-validator degrades them to warn.)
    [[ "${ZBUILD_CONTRACT_VALIDATOR:-enforce}" == "enforce" ]] || return 0
    # Validate the array name is a plain identifier before binding the nameref
    # below — never bind a name assembled from unvalidated input (Copilot #1290:
    # injection footgun). Callers pass a literal ("active_stages"), so a
    # non-identifier is a programming error, not runtime data.
    if [[ ! "$_arr_name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        error "_runner_validate_leaf_resolvability: invalid array name '${_arr_name}'"
        return 1
    fi
    # bash errors on a nameref that resolves to itself; reject it with our own
    # message rather than a raw "circular name reference" from the shell.
    if [[ "$_arr_name" == "_stages" ]]; then
        error "_runner_validate_leaf_resolvability: array name '_stages' collides with the nameref"
        return 1
    fi
    # Warm the manifest cache in THIS shell before resolving anything. Every
    # resolution below reads manifests through `$( )`, and an associative-array
    # write inside a command substitution dies with that subshell — so a lazily
    # filled cache is never inherited (#1614, the reason yaml_cache_prewarm
    # exists and main() calls it at line ~1370).
    #
    # main() is not the only entry point. Tests source this file and call helpers
    # directly, never reaching that prewarm, and then every lookup forks awk:
    # template-resolvability-preflight-test.sh made 28,068 yaml_get calls with
    # ZERO cache hits, at real 150s / user 52s / sys 81s — kernel time 1.55x
    # user, which is process creation, not computation. Prewarming here took it
    # to 82.75s with sys 81s -> 45s.
    #
    # Here and not in setup_test_env: the prewarm costs 1.32s, and 570 test
    # files would pay ~747s for it to benefit the few that resolve plugins.
    # Measured before choosing the seam.
    #
    # Idempotent: a second call re-reads the same keys, which are now cache
    # hits. Cheap no-op in production, where main() has already warmed it.
    if declare -F yaml_cache_prewarm >/dev/null 2>&1; then
        yaml_cache_prewarm "$plugins_root"
    fi
    # Discovery too, for the same reason and in the same shell: it validates
    # every manifest on every call (~1.47s even with the yaml cache warm) and
    # runs once per leaf. 19 leaves x 2 templates was 38 full re-validations of
    # an unchanged tree.
    if declare -F discover_plugins >/dev/null 2>&1; then
        discover_plugins "$plugins_root" >/dev/null 2>&1 || true
    fi
    local -n _stages="${_arr_name}"
    local _leaf _ok=1
    for _leaf in "${_stages[@]+"${_stages[@]}"}"; do
        [[ -z "$_leaf" ]] && continue
        # A cycle/parallel GROUP id is a composition operator, not a leaf, and is
        # not itself a plugin — its members are already flattened into the stage
        # list. Skip group ids (their _TPL_STAGE_TYPE_<id> is cycle|parallel).
        local _t_var="_TPL_STAGE_TYPE_${_leaf//-/_}"
        case "${!_t_var:-leaf}" in
            cycle|parallel) continue ;;
        esac
        if ! resolve_stage_plugin "$_leaf" "$plugins_root" >/dev/null 2>&1; then
            error "load_template: stage '${_leaf}' resolves to no plugin (ADR-047 §5: every leaf must resolve via role or id; add a plugin whose provides.role matches, or whose id is '${_leaf}')"
            _ok=0
        fi
    done
    [[ $_ok -eq 1 ]]
}

# ─── _runner_validate_startup_preflight [violation_fixture] (ADR-051 §warn-first) ──
# Aggregation SKELETON (#1318 / D1): owns the violations[]/fail_count collection,
# the render-all-at-once block (same pattern as _contract_validate_pipeline) and the
# warn/enforce/off mode dispatch. Separate gate from _runner_validate_leaf_
# resolvability — it covers non-contract elements the DAG validator does not address.
#
# It deliberately contributes NO checks of its own yet. The concrete producers land
# downstream, each against the discriminating fixtures #1605 pre-stages:
#   - persona-binding existence (PERSONA_MISSING) → #1320 (D3)
#   - requires.plugins resolution (PLUGIN_MISSING) → #1321 (D4)
# An earlier draft carried both checks here, untested; the requires.plugins one was
# an acknowledged approximation that raised spurious PLUGIN_MISSING for any entry
# naming an ordinary plugin. Shipping checks no test discriminates is the green-but-
# inert shape #1605 exists to prevent, so they were removed rather than carried.
#
# Deliberate divergence from _runner_validate_leaf_resolvability: the DEFAULT mode
# here is WARN (not enforce). This lands warn-first so operators see failures before
# enforcement is mandatory. Set ZBUILD_CONTRACT_VALIDATOR=enforce to fail-closed.
# ZBUILD_CONTRACT_VALIDATOR=off is a full no-op (skips all checks, emits nothing).
#
# The optional first argument is a synthetic violation fixture: it injects one
# pre-formed violation so the aggregation, rendering and mode dispatch are testable
# before any real producer exists. A non-empty string yields exactly one violation;
# empty (or omitted) yields none. Runtime call sites in runner.sh pass no argument,
# so until D3/D4 land the live path always renders nothing and returns 0.
# _runner_template_personas <template> — every persona the template names, one
# "<where>|<persona id>" per line: <where> is the section, or section/element
# for a map element's own persona (ADR-051 §2).
_runner_template_personas() {
    awk '
        function indent(s,   i) { i = 0; while (substr(s, i+1, 1) == " ") i++; return i }
        /^[[:space:]]*#/ { next }
        /^[A-Za-z_][A-Za-z0-9_-]*:/ { sec = $0; sub(/:.*/, "", sec); el = ""; els_ind = -1; next }
        /^[[:space:]]+elements:[[:space:]]*$/ { els_ind = indent($0); next }
        els_ind >= 0 && /[^[:space:]]/ && indent($0) <= els_ind { els_ind = -1; el = "" }
        els_ind >= 0 && /^[[:space:]]+-[[:space:]]/ {
            el = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", el); sub(/^id:[[:space:]]*/, "", el)
            sub(/[[:space:]]*#.*/, "", el); gsub(/[[:space:]]/, "", el); next
        }
        /^[[:space:]]+persona:[[:space:]]*[^[:space:]#]/ {
            id = $0; sub(/^[[:space:]]+persona:[[:space:]]*/, "", id); sub(/[[:space:]]*#.*/, "", id)
            gsub(/[[:space:]"\047]/, "", id)
            print (el != "" ? sec "/" el : sec) "|" id
        }
    ' "$1" 2>/dev/null
}

# shellcheck disable=SC2120  # $1 is used by unit tests; runtime call sites pass no arg
_runner_validate_startup_preflight() {
    local _violation_fixture="${1:-}"
    local mode="${ZBUILD_CONTRACT_VALIDATOR:-warn}"
    case "$mode" in
        warn|enforce|off) ;;
        *) mode="warn" ;;
    esac

    # off = complete no-op, no output
    [[ "$mode" == "off" ]] && return 0

    local -a violations=()
    local fail_count=0

    # Synthetic violation fixture for unit tests — non-empty arg injects one violation.
    if [[ -n "$_violation_fixture" ]]; then
        violations+=("${_violation_fixture}|SYNTHETIC|fixture|synthetic violation injected by test fixture")
        fail_count=$((fail_count + 1))
    fi

    # ADR-051 §2 (amended 2026-10-12): every persona the template names — a
    # stage's pin, a map element's, the config default — exists in the target
    # repository's .zbuild/plugins/persona or the install. A misspelt persona
    # must not quietly run as generic, so this refuses in warn mode too.
    # #2538 (amended 2026-11-14): and every persona a manifest names for a call
    # — the plugins this run dispatches (its plugins root) and the repository's.
    # Each id is looked up once, in this shell.
    local _persona_missing=0 _pw _pid _pdir _pmf _plist _prr="${ZBUILD_REPO_ROOT:-}"
    local -A _pseen=()
    # shellcheck source=/dev/null  # followed, it re-reads runner.sh's own includes
    declare -F persona_find_dir_v >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/scripts/lib/persona-resolve.sh" 2>/dev/null || true
    # shellcheck source=/dev/null  # followed, it re-reads runner.sh's own includes
    declare -F manifest_personas_v >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/core/plugin-registry/manifest-calls.sh" 2>/dev/null || true
    _runner_persona_check() {   # <where> <id> <who names it>
        [[ -n "$2" && -z "${_pseen[$2]:-}" ]] || return 0
        _pseen[$2]=1
        persona_find_dir_v _pdir "$2" "$_prr" && return 0
        violations+=("${1}|PERSONA_MISSING|${2}|${3} names persona '${2}', which is in neither the repository's .zbuild/plugins/persona nor the install")
        fail_count=$((fail_count + 1)); _persona_missing=1
    }
    if declare -F persona_find_dir_v >/dev/null 2>&1; then
        if [[ -n "${_TPL_SOURCE_FILE:-}" && -f "$_TPL_SOURCE_FILE" ]]; then
            while IFS='|' read -r _pw _pid; do
                _runner_persona_check "$_pw" "$_pid" "the template"
            done < <(_runner_template_personas "$_TPL_SOURCE_FILE")
        fi
        if declare -F manifest_personas_v >/dev/null 2>&1; then
            local -a _pmfs=("${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}"/*/*/manifest.yaml)
            [[ -n "$_prr" && -d "$_prr/.zbuild/plugins" ]] && _pmfs+=("$_prr"/.zbuild/plugins/*/*/manifest.yaml)
            for _pmf in "${_pmfs[@]}"; do
                [[ -f "$_pmf" ]] || continue
                manifest_personas_v _plist "$_pmf"
                while IFS= read -r _pid; do
                    _runner_persona_check "$_pmf" "$_pid" "the manifest, for a call,"
                done <<< "$_plist"
            done
        fi
    fi
    unset -f _runner_persona_check

    # ADR-017 §12 (#2507): every tool word of every stage's calls — the
    # install's and the repository's — is one its provider can supply. A call
    # that would run without a tool it needs refuses the run, in warn mode too.
    local _tools_bad=0 _tw _tl
    declare -F route_calls_unsupported_v >/dev/null 2>&1 \
        || source "$_ZBUILD_ROOT/core/router/call-tools.sh" 2>/dev/null || true
    if declare -F route_calls_unsupported_v >/dev/null 2>&1; then
        local -a _tmfs=("$_ZBUILD_ROOT"/plugins/*/*/manifest.yaml)
        [[ -n "${ZBUILD_REPO_ROOT:-}" && -d "$ZBUILD_REPO_ROOT/.zbuild/plugins" ]] \
            && _tmfs+=("$ZBUILD_REPO_ROOT"/.zbuild/plugins/*/*/manifest.yaml)
        route_calls_unsupported_v _tw "${ZBUILD_MODELS_FILE:-$_ZBUILD_ROOT/config/models.json}" "${_tmfs[@]}"
        while IFS= read -r _tl; do
            [[ -n "$_tl" ]] || continue
            local _tr="${_tl#* call }"
            violations+=("${_tl%% *}|TOOLS_UNSUPPORTED|${_tr%%:*}|${_tl//|//}")
            fail_count=$((fail_count + 1)); _tools_bad=1
        done <<< "$_tw"
    fi

    # No violations → clean
    [[ $fail_count -eq 0 ]] && return 0

    # Render all violations in a single block (render-all-at-once pattern).
    # #1826 moved the loop itself into _inputs_render_violations so the
    # pre-dispatch input presence check reuses it instead of being a third
    # aggregation loop; the rendered bytes are unchanged.
    _inputs_render_violations \
        "Startup preflight: persona bindings, required plugins or call tools are unresolvable:" \
        "Fix: ensure the declared persona id exists under plugins/persona/<id>/manifest.yaml,
     that each requires.plugins entry names an installable plugin, and that each
     call's tools (calls: in its manifest) are words its provider can supply.
     See docs/adr/ADR-051-engine-owned-stage-keyed-data-provision.md." \
        "${violations[@]}"

    # Emit event (best-effort)
    if declare -F eb_emit_event >/dev/null 2>&1; then
        eb_emit_event "pipeline.preflight.fail" \
            "reason=startup_preflight" \
            "violation_count=$fail_count" \
            "mode=$mode" 2>/dev/null || true
    fi

    if [[ "$mode" == "warn" && "$_persona_missing" -eq 0 && "$_tools_bad" -eq 0 ]]; then
        printf '  ZBUILD_CONTRACT_VALIDATOR=warn — continuing despite startup preflight violations. Set =enforce to fail-fast.\n\n' >&2
        return 0
    fi

    # enforce: fail-closed
    return 1
}

# _runner_resume_intent <no_resume:true|false> — 1 (resume: reuse prior work)
# or 0 (recreate). The default is to resume (#2225); --no-resume, or
# ZBUILD_RESUME=0 already in the environment, recreates.
_runner_resume_intent() {
    if [[ "${1:-false}" == "true" || "${ZBUILD_RESUME:-1}" == "0" ]]; then
        printf '0'
    else
        printf '1'
    fi
}

# _runner_startup_preflight_gate <dry_run> <resume_mode> (ADR-051 §warn-first, #1318)
# Testable gateway: calls _runner_validate_startup_preflight only when neither
# --dry-run nor --resume is active, matching the leaf_resolvability exemption.
# Extracted so the call-site condition is independently unit-testable (SPEC-5).
_runner_startup_preflight_gate() {
    local dry_run="${1:-false}" resume_mode="${2:-false}"
    if ! $dry_run && ! $resume_mode; then
        _runner_validate_startup_preflight || return $?
    fi
    return 0
}

# ─── _runner_pipeline_duration_token (#525) ──────────────────────────────────
# Parallel to _runner_duration_token but for the pipeline-wide window. No stage
# argument — reads _RUNNER_PIPELINE_START_MS directly. Returns "?s" on cache
# miss so the banner still renders during very-early failures.
_runner_pipeline_duration_token() {
    local start="${_RUNNER_PIPELINE_START_MS:-}"
    if [[ -z "$start" || ! "$start" =~ ^[0-9]+$ ]]; then
        printf '?s'
        return 0
    fi
    local now; now="$(_runner_now_ms)"
    if [[ -z "$now" || ! "$now" =~ ^[0-9]+$ ]]; then
        printf '?s'
        return 0
    fi
    local ms=$(( now - start ))
    (( ms < 0 )) && ms=0
    if (( ms < 60000 )); then
        awk -v m="$ms" 'BEGIN{printf "%.1fs", m/1000}'
    else
        local total_s=$(( ms / 1000 ))
        local mins=$(( total_s / 60 ))
        local secs=$(( total_s % 60 ))
        printf '%dm%02ds' "$mins" "$secs"
    fi
}

# ─── _pipeline_status_glyph <status> (#525) ──────────────────────────────────
# Thin shim mapping the ADR-006 pipeline status enum to a verdict class glyph
# (delegates to verdict_glyph from core/pipeline/verdict.sh, #507). The
# pipeline status enum is distinct from plugin verdicts on purpose — this is
# a render-only mapping for the terminal banner, NOT an extension of the
# verdict table itself.
#
# Mapping:
#   complete (banner-only; persisted event payload still says "success")
#                                          → pass  → ✓
#   failed | interrupted | aborted         → fail  → ✗
#   preflight_failed                       → warn  → ⚠
#   anything else                          → ⚠ (defensive)
_pipeline_status_glyph() {
    local status="${1:-}"
    case "$status" in
        complete|success)                        verdict_glyph "pass" ;;
        complete_unconverged)                    verdict_glyph "warn" ;;
        failed|interrupted|aborted|timed_out)    verdict_glyph "fail" ;;
        preflight_failed)                        verdict_glyph "warn" ;;
        *)                                       printf '%s' "?" ;;
    esac
}

# ─── _pipeline_status_color <status> (#525) ──────────────────────────────────
# Companion to _pipeline_status_glyph; delegates to verdict_color so NO_COLOR
# behavior matches the per-stage indicator line exactly.
_pipeline_status_color() {
    local status="${1:-}"
    case "$status" in
        complete|success)                        verdict_color "pass" ;;
        complete_unconverged)                    verdict_color "warn" ;;
        failed|interrupted|aborted|timed_out)    verdict_color "fail" ;;
        preflight_failed)                        verdict_color "warn" ;;
        *)                                       printf '%s' "${YELLOW:-}" ;;
    esac
}

# ─── _render_pipeline_end <status> [stage] [rc] (#525) ───────────────────────
# Emits the terminal banner that closes a pipeline run, framed with ═ (U+2550)
# to distinguish the pipeline boundary from the stage divider (━) and stage-io
# banners (─). Two-line layout:
#
#   ════════════════ pipeline.end ════════════════ HH:MM:SS UTC
#   <glyph> Pipeline <status_word>: status=<X> run_id=<Y> issue=<N> (took <dur>)
#
# Frame bars colored BLUE (chrome). Glyph + leading status word inherit the
# verdict class color (foreground signal). Right-aligned timestamp via the
# same width math as _render_stage_divider — degrades to a symmetric divider
# (no timestamp) when mid_bar <= 2.
#
# Writes to fd 2 so it composes correctly with other operator lines (info /
# success / error) under the same output redirection rules. Banner is emitted
# AFTER the pipeline.end JSONL event so the durable event is fail-closed
# against banner-write failures.
# _runner_restore_stderr — point fd 2 back at the runner's own stderr, saved at
# startup in _RUNNER_ERR_FD (ADR-054 §7). A trap that fires inside a call made
# with 2>/dev/null runs under that redirect, so the abort banner went to
# /dev/null when SIGTERM landed during one. A no-op when nothing was saved.
_runner_restore_stderr() {
    # Guard against a repeat signal (e.g. `timeout` forwarding its own SIGTERM
    # to the process group after the first already fired). Called only from
    # _runner_abort_trap (EXIT trap). Setting the guard here — as the very first
    # instruction inside the function body — closes the race window that exists
    # AFTER this function returns to _runner_abort_trap: bash checks pending
    # signals at function-return boundaries, so a pending second TERM would fire
    # _runner_signal_trap TERM (→ exit 1) before the explicit guard in
    # _runner_abort_trap could execute. By setting it HERE the guard is already
    # active by the time the function returns. B3 is satisfied because
    # _runner_restore_stderr is still the first call in _runner_abort_trap.
    # Ignored, not trapped with ':' (#2493): a handler run inside the trap broke
    # it off on bash 5.2, and a TERM to the group ended the trap's own command
    # substitutions, which take the default TERM.
    trap '' INT TERM
    [[ -n "${_RUNNER_ERR_FD:-}" ]] && exec 2>&"$_RUNNER_ERR_FD"
    return 0
}

_render_pipeline_end() {
    local status="${1:-unknown}"
    local stage_hint="${2:-}"
    local rc_hint="${3:-}"
    local run_id="${_runner_run_id:-?}"
    local issue="${_runner_issue:-?}"
    # Best-effort value gathering. Each `$(...)` here forks a helper that may
    # itself fork an external (awk in the duration token, date/tput in the
    # clock/width helpers). Most call sites invoke this banner DIRECTLY under the
    # runner's `set -e` (e.g. the cycle/stage abort + LLM/scope-abort paths) —
    # not wrapped in `|| true` — so a transient under-load fork failure in any
    # one of these bare assignments would trip errexit and abort the render
    # BEFORE the printf block, silently dropping the operator's terminal banner
    # mid-teardown. `|| fallback` neutralizes errexit at each assignment so the
    # banner is always emitted once the function is reached, on every call site.
    # (#1156)
    local dur; dur="$(_runner_pipeline_duration_token)" || dur='?s'
    local glyph; glyph="$(_pipeline_status_glyph "$status")" || glyph='✗'
    local color; color="$(_pipeline_status_color "$status")" || color=''
    local frame="${BLUE:-}"
    local ts; ts="$(_runner_now_short)" || ts='??:??:?? UTC'
    local width; width="$(_term_width)" || width=80

    # Map status → operator-friendly verb for line 2. Tracks event payload
    # verbatim so "status=<X>" agrees with the verb. ("success" in legacy
    # event payloads renders as "complete" — see ADR-015 §v5 amendment).
    local word
    case "$status" in
        success|complete)        word="complete" ;;
        complete_unconverged)    word="complete_unconverged" ;;
        failed)                  word="failed" ;;
        interrupted)             word="interrupted" ;;
        aborted)                 word="aborted" ;;
        timed_out)               word="timed_out" ;;
        preflight_failed)        word="preflight_failed" ;;
        *)                       word="$status" ;;
    esac

    local label=" pipeline.end "
    # Layout: <left_bar><label><mid_bar> <ts>
    local left_bar=$(( (width - ${#label} - ${#ts} - 1) / 2 ))
    local mid_bar=$(( width - left_bar - ${#label} - ${#ts} - 1 ))

    local detail_status="status=${status}"
    [[ -n "$stage_hint" ]] && detail_status+=" stage=${stage_hint}"
    [[ -n "$rc_hint"    ]] && detail_status+=" rc=${rc_hint}"

    if [[ "$mid_bar" -le 2 ]]; then
        # Degraded layout — drop timestamp from the header.
        local sides=$(( (width - ${#label}) / 2 ))
        [[ "$sides" -lt 2 ]] && sides=2
        local bar
        printf -v bar '%*s' "$sides" ''
        bar="${bar// /═}"
        {
            printf '\n'
            printf '%b%s%b%s%b%b%s%b\n' "$frame" "$bar" "${BOLD:-}" "$label" "${RESET:-}" "$frame" "$bar" "${RESET:-}"
            printf '%b%b%s%b Pipeline %s: %s run_id=%s issue=%s (took %s)\n' \
                "$color" "${BOLD:-}" "$glyph" "${RESET:-}" \
                "$word" "$detail_status" "$run_id" "$issue" "$dur"
        } >&2
        _runner_render_open_items "$status" || true
        return 0
    fi

    local lbar rbar
    printf -v lbar '%*s' "$left_bar" ''; lbar="${lbar// /═}"
    printf -v rbar '%*s' "$mid_bar"  ''; rbar="${rbar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b %s\n' \
            "$frame" "$lbar" "${BOLD:-}" "$label" "${RESET:-}" \
            "$frame" "$rbar" "${RESET:-}" "$ts"
        printf '%b%b%s%b Pipeline %s: %s run_id=%s issue=%s (took %s)\n' \
            "$color" "${BOLD:-}" "$glyph" "${RESET:-}" \
            "$word" "$detail_status" "$run_id" "$issue" "$dur"
    } >&2
    _runner_render_open_items "$status" || true
}

# _runner_render_open_items <status> — #2330 (ADR-068 §8): a run that did not
# pass ends by saying why in words and naming each open item, with what would
# settle it. pipeline.end keeps the engine's code; this is what a reader sees.
_runner_render_open_items() {
    case "${1:-}" in failed|interrupted|aborted|timed_out) ;; *) return 0 ;; esac
    [[ -n "${_runner_state_file:-}" ]] && declare -F open_items_markdown >/dev/null 2>&1 || return 0
    local sd="${_runner_state_file%/*}" items n reason="${_RUNNER_END_REASON:-${_CYCLE_LAST_TERMINATED_REASON:-}}"
    # The watchdog fires outside any cycle, so the status is the reason (#1944).
    [[ "$1" == timed_out ]] && reason=timed_out
    items="$(open_items_markdown "$sd")" || items=""
    n=0; [[ -n "$items" ]] && n="$(grep -c '^[0-9][0-9]*\. ' <<< "$items" || true)"
    {
        printf 'The run %s.\n' "$(run_end_words "$reason" "$n")"
        [[ -n "$items" ]] && printf '%s\n' "$items"
        # #2508: and the questions design could not settle.
        local q; q="$(open_items_questions_text "$sd")" || q=""
        [[ -n "$q" ]] && printf '\n%s\n' "$q"
    } >&2
}

# ─── _render_stage_divider <stage> (#492, ts: #508) ──────────────────────────
# Emits a blank line + a heavy horizontal rule (━ U+2501) with the stage name
# centered in stage-color, then another blank line — written to fd 2 so it
# survives the same redirection rules as ▸/✓/✗ info lines. Used on every
# stage transition (between eb_emit_event "stage.start" and "▸ Running stage")
# so the operator's eye finds the next stage boundary at a glance.
#
# #508: right-align an HH:MM:SS UTC timestamp on the divider, mirroring the
# stage-io banner header right-alignment (_stage_io_compose_banner). Width
# math (no bookend glyphs in this layout — just bars + label + sep + ts):
#   visible = left_bar + len(label) + mid_bar + 1 (space) + len(ts)
#   left_bar = (width - len(label) - len(ts) - 1) / 2
#   mid_bar  = width - left_bar - len(label) - len(ts) - 1
# Degrade rule: when mid_bar <= 2 (very narrow terminals) we drop the
# timestamp and emit the legacy symmetric divider so layout stays legible.
_render_stage_divider() {
    local stage="$1"
    local width
    width="$(_term_width)"
    local color
    color="$(_stage_color "$stage")"
    local label=" ${stage} "
    local ts; ts="$(_runner_now_short)"

    # Layout: <left_bar><label><mid_bar> <ts>
    # Visible width = left_bar + len(label) + mid_bar + 1 (sep) + len(ts).
    local left_bar=$(( (width - ${#label} - ${#ts} - 1) / 2 ))
    local mid_bar=$(( width - left_bar - ${#label} - ${#ts} - 1 ))

    if [[ "$mid_bar" -le 2 ]]; then
        # Degraded: legacy symmetric divider, no timestamp (narrow terminal).
        local sides=$(( (width - ${#label}) / 2 ))
        [[ "$sides" -lt 2 ]] && sides=2
        local bar
        printf -v bar '%*s' "$sides" ''
        bar="${bar// /━}"
        {
            printf '\n'
            printf '%b%s%b%s%b%b%s%b\n' "$color" "$bar" "${BOLD:-}" "$label" "${RESET:-}" "$color" "$bar" "${RESET:-}"
            printf '\n'
            # #523: trailing blank line — combined with the existing leading
            # \n above, produces two stacked blanks between consecutive stages.
            # Cycle sub-dividers (ADR-015 §v6) intentionally do NOT add this.
            printf '\n'
        } >&2
        return 0
    fi

    local lbar rbar
    printf -v lbar '%*s' "$left_bar" ''; lbar="${lbar// /━}"
    printf -v rbar '%*s' "$mid_bar"  ''; rbar="${rbar// /━}"
    {
        printf '\n'
        # %b on colored fragments so \033[...] resolves like echo -e elsewhere.
        # Timestamp is plain text outside color escapes — NO_COLOR keeps it.
        printf '%b%s%b%s%b%b%s%b %s\n' \
            "$color" "$lbar" "${BOLD:-}" "$label" "${RESET:-}" \
            "$color" "$rbar" "${RESET:-}" "$ts"
        printf '\n'
        # #523: trailing blank line — combined with the leading \n above,
        # produces two stacked blanks between consecutive stages. Cycle
        # sub-dividers (ADR-015 §v6) intentionally do NOT add this.
        printf '\n'
    } >&2
}

# ─── Cycle banner helpers (#524, ADR-015 §v6, ADR-021) ───────────────────────
# Operator-fd-2 chrome for outer cycles (ADR-021). These render a visual
# hierarchy that nests cleanly with the existing stage-transition divider
# (_render_stage_divider) so the operator can see cycle entry, per-iter
# boundaries, per-iter outcomes, and cycle exit in the scrollback.
#
# Glyph + color ladder (heaviest → lightest):
#   ━━━ (U+2501) stage transition   — BOLD BLUE (handled in _render_stage_divider)
#   ═══ (U+2550) cycle entry/exit   — LIGHT_BLUE
#   ─── (U+2500) cycle iter divider — CYAN
#
# Routing contract (silent-failure mitigations):
#   - All 4 helpers write to fd 2 ONLY. Hardcoded `>&2`. NEVER capture in $(…)
#     — output would vanish. Banner emit follows event emit (event=durable,
#     banner=best-effort).
#   - `{ ...; } >&2 2>/dev/null || true` is used so a broken stderr can never
#     abort the cycle. Each block is a single printf wrapped in the redirect
#     group so SIGINT during banner emit cannot race on partial writes.
#   - These banners are fd-2 ONLY and NEVER appear in the PR comment body
#     rendered by gh_comment. Operator chrome only.
#
# Determinism: honors ZBUILD_TERM_WIDTH_OVERRIDE + ZBUILD_STAGE_IO_NOW_MS_OVERRIDE
# via _term_width / _runner_now_short (same contract as _render_stage_divider).

# ─── _render_cycle_entry <cycle_id> <max> <stages_csv> ───────────────────────
# Heavy `═` LIGHT_BLUE divider + `▸ Entering cycle <id>` line + DIM trailer
# (max + stages). Emitted by the runner BEFORE cycle_orchestrator_run so the
# operator's eye finds the cycle boundary before the first iter divider.
_render_cycle_entry() {
    local cycle_id="$1" max="$2" stages_csv="${3:-}" description="${4:-}"
    local width; width="$(_term_width)"
    local label=" cycle: ${cycle_id} "
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "$bar" "${RESET:-}"
        printf '%b%b▸%b Entering cycle: %b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "$cycle_id" "${RESET:-}"
        # #831: operator-facing description on its own DIM line, between the
        # Entering-cycle headline and the (max_iterations=…) trailer. Skipped
        # entirely when description is empty so templates without it render
        # identically to the pre-#831 banner (golden tests stay valid).
        if [[ -n "$description" ]]; then
            printf '%b  %s%b\n' "${DIM:-}" "$description" "${RESET:-}"
        fi
        printf '%b  (max_iterations=%s · stages=%s)%b\n' \
            "${DIM:-}" "$max" "$stages_csv" "${RESET:-}"
        printf '\n'
    } >&2 2>/dev/null || true
}

# ─── _render_parallel_entry <group_id> <max_parallel> <members_csv> ──────────
# ADR-039 (#1131): clone of _render_cycle_entry for a parallel stage group.
# Heavy `═` LIGHT_BLUE divider + `▸ Entering parallel group <id>` line + DIM
# trailer (max_parallel + members). Emitted by the runner BEFORE
# parallel_group_run so the operator's eye finds the group boundary first.
_render_parallel_entry() {
    local group_id="$1" max="$2" members_csv="${3:-}"
    local width; width="$(_term_width)"
    local label=" parallel: ${group_id} "
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "$bar" "${RESET:-}"
        printf '%b%b▸%b Entering parallel group: %b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "${BOLD:-}" "$group_id" "${RESET:-}"
        printf '%b  (max_parallel=%s · members=%s)%b\n' \
            "${DIM:-}" "$max" "$members_csv" "${RESET:-}"
        printf '\n'
    } >&2 2>/dev/null || true
}

# ─── _render_parallel_group_complete <group_id> <member_count> <failure_count> ─
# Issue OUT (ADR-039): DIM trailer after a parallel group's per-member lines,
# mirroring _render_cycle_exit's role for cycles. e.g.
# `▸ review_lenses complete — 5 members, 0 blocking`.
_render_parallel_group_complete() {
    local group_id="$1" count="${2:-0}" fail="${3:-0}"
    {
        printf '%b▸ %s complete — %s members, %s blocking%b\n' \
            "${DIM:-}" "$group_id" "$count" "$fail" "${RESET:-}"
    } >&2 2>/dev/null || true
}

# ─── _render_cycle_iter_divider <cycle_id> <iter> <max> ───────────────────────
# Light `─` CYAN sub-divider for each iter boundary, e.g.
# `─── build_test_cycle iter 2/5 ─────`. When this cycle is nested inside
# another cycle the orchestrator has already set ZBUILD_SEQ_PREFIX (e.g.
# `4.1`) — surface it as a `[<prefix>]` prefix so operators can tell at a
# glance which outer iter this divider belongs to:
#   outer (no prefix): `─── build_review_cycle iter 1/2 ───`
#   inner (prefix set): `─── [4.1] build_test_cycle iter 1/3 ───`
# Reuses the seq-prefix machinery from Wave 19-B #718 / cycle-orchestrator.sh:888
# — no new plumbing, no hook-signature change. Emitted by the orchestrator's
# iter-begin hook BEFORE the first per-stage banner of the iter.
_render_cycle_iter_divider() {
    local cycle_id="$1" iter="$2" max="$3"
    local prefix="${ZBUILD_SEQ_PREFIX:-}"
    local label
    if [[ -n "$prefix" ]]; then
        label=" [${prefix}] ${cycle_id} iter ${iter}/${max} "
    else
        label=" ${cycle_id} iter ${iter}/${max} "
    fi
    local width; width="$(_term_width)"
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /─}"
    {
        printf '\n%b%s%b%s%b%b%s%b\n' \
            "${CYAN:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${CYAN:-}" "$bar" "${RESET:-}"
    } >&2 2>/dev/null || true
}

# ─── _render_cycle_iter_complete <iter> <verdict> <score> <fc> <elapsed_s> ──
# Per-iter DIM trailer line e.g. `↳ iter 2 complete: verdict=pass score=-1
# failure_count=1 elapsed=4s`. Emitted by the orchestrator's iter-complete
# hook AFTER the `cycle.iteration.complete` event is durable. #1254: the
# `score` axis (progress − defects) replaced the retired `velocity` label so
# the per-iter line matches the OUTPUT banner's health score.
_render_cycle_iter_complete() {
    local iter="$1" verdict="$2" score="$3" failure_count="$4" elapsed_s="$5"
    {
        printf '%b↳ iter %s complete: verdict=%s score=%s failure_count=%s elapsed=%ss%b\n' \
            "${DIM:-}" "$iter" "$verdict" "$score" "$failure_count" "$elapsed_s" "${RESET:-}"
    } >&2 2>/dev/null || true
}

# ─── _render_cycle_exit <cycle_id> <reason> <iter> <max> ──────────────────────
# Heavy `═` LIGHT_BLUE divider + verdict-glyph line mapping termination reason
# to glyph + color (see #524 spec).
#   converged       → ✓ GREEN+BOLD
#   max_iterations  → ✗ RED+BOLD
#   plateau         → ✗ RED+BOLD
#   divergence      → ✗ RED+BOLD
#   aborted         → ⚠ YELLOW+BOLD
#   verdict_missing → ⚠ YELLOW+BOLD
#   blocked         → ✗ RED+BOLD (sibling #528)
#   error/config_invalid → ✗ RED+BOLD
#   unknown (typo)  → ✗ RED+BOLD (fail loud)
# Emitted by the runner AFTER cycle_orchestrator_run via _cycle_handle_terminal.
_render_cycle_exit() {
    local cycle_id="$1" reason="$2" iter="$3" max="$4"
    local glyph color text
    case "$reason" in
        converged)
            glyph="✓"; color="${GREEN:-}"
            text="Cycle ${cycle_id} converged in ${iter}/${max} iters"
            ;;
        max_iterations)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} exhausted max_iterations (${iter}/${max})"
            ;;
        plateau)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: plateau"
            ;;
        divergence)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: divergence"
            ;;
        aborted)
            glyph="⚠"; color="${YELLOW:-}"
            text="Cycle ${cycle_id} aborted: ${reason}"
            ;;
        verdict_missing)
            glyph="⚠"; color="${YELLOW:-}"
            text="Cycle ${cycle_id} halted: verdict missing"
            ;;
        blocked)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: blocked"
            ;;
        error|config_invalid)
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} failed: ${reason}"
            ;;
        *)
            # Fail loud on typo — default RED ✗ so operators see unknown reasons.
            glyph="✗"; color="${RED:-}"
            text="Cycle ${cycle_id} halted: ${reason}"
            ;;
    esac
    local width; width="$(_term_width)"
    local label=" cycle: ${cycle_id} "
    local sides=$(( (width - ${#label}) / 2 ))
    [[ "$sides" -lt 2 ]] && sides=2
    local bar
    printf -v bar '%*s' "$sides" ''
    bar="${bar// /═}"
    {
        printf '\n'
        printf '%b%s%b%s%b%b%s%b\n' \
            "${LIGHT_BLUE:-}" "$bar" "${BOLD:-}" "$label" "${RESET:-}" \
            "${LIGHT_BLUE:-}" "$bar" "${RESET:-}"
        printf '%b%b%s%b %s\n' \
            "$color" "${BOLD:-}" "$glyph" "${RESET:-}" "$text"
        printf '\n'
    } >&2 2>/dev/null || true
}

# ─── Engine provenance (#1791) ───────────────────────────────────────────────
# Which engine graded this run? ADR-023 installs a FROZEN engine per run, so the
# answer is not "whatever main is now" — and without it recorded, every
# post-mortem starts by correlating wall-clock timestamps against `git log` by
# hand. A run can die on a defect that was fixed and merged while it was still
# running, and nothing in its artifacts says so.
#
# install.sh writes a lowercase `version` metadata file (sha=/branch=/...). On a
# case-INSENSITIVE filesystem that path also resolves to the repo's semver
# VERSION file, so this keys on the `sha=` line rather than on the filename —
# the same collision scripts/zbuild guards against when reading the semver.
# shellcheck disable=SC2120  # the root arg is optional by design: production
# always wants the running engine ($_ZBUILD_ROOT), tests pass a fixture root.
_runner_engine_sha() {
    local root="${1:-$_ZBUILD_ROOT}" sha=""
    if [[ -f "$root/version" ]]; then
        sha="$(grep -m1 '^sha=' "$root/version" 2>/dev/null | cut -d= -f2-)"
    fi
    # Source checkout or CI clone: no install metadata, ask git.
    if [[ -z "$sha" || "$sha" == "unknown" ]]; then
        sha="$(git -C "$root" rev-parse HEAD 2>/dev/null || true)"
    fi
    printf '%s' "${sha:-unknown}"
}

# shellcheck disable=SC2120  # optional root arg, as above.
_runner_engine_branch() {
    local root="${1:-$_ZBUILD_ROOT}" br=""
    if [[ -f "$root/version" ]]; then
        br="$(grep -m1 '^branch=' "$root/version" 2>/dev/null | cut -d= -f2-)"
    fi
    if [[ -z "$br" || "$br" == "unknown" ]]; then
        br="$(git -C "$root" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    fi
    printf '%s' "${br:-unknown}"
}

# _runner_report_engine_drift <reason>
# On a NON-TERMINAL failure, say whether the engine that graded this run has
# since been superseded — a run can spend its whole budget on a defect that was
# fixed and merged while it was still running.
#
# DELIBERATELY A DIAGNOSTIC, NOT A RETRY. Auto-requeuing a genuinely-broken issue
# is worse than leaving it stale, so this states the fact and stops. Best-effort
# throughout: it must never turn a failed run into a hung one, so every git call
# is bounded and non-fatal, and ZBUILD_ENGINE_DRIFT_CHECK=0 disables it outright.
_runner_report_engine_drift() {
    local reason="${1:-}"
    # Only the failures a newer engine could plausibly have changed. A terminal
    # abort (signal, llm_unavailable) is not one of them.
    case "$reason" in
        max_iterations|blocked_on_gate) ;;
        *) return 0 ;;
    esac
    [[ "${ZBUILD_ENGINE_DRIFT_CHECK:-1}" == "1" ]] || return 0

    local sha="${_RUNNER_ENGINE_SHA:-}"
    [[ -n "$sha" && "$sha" != "unknown" ]] || return 0
    local root="${_ZBUILD_ROOT:-}"
    [[ -n "$root" ]] || return 0

    # `git rev-parse --abbrev-ref HEAD` returns the literal "HEAD" on a detached
    # checkout — which the CI engine clone is. Left alone it would ask the remote
    # for its symbolic HEAD, which is usually right by accident and wrong the
    # moment the default branch is not main.
    local branch="${_RUNNER_ENGINE_BRANCH:-main}"
    [[ "$branch" == "unknown" || "$branch" == "HEAD" || -z "$branch" ]] && branch="main"

    # Remote tip, without mutating the frozen engine tree. Fully-qualified ref:
    # a bare name also matches refs/tags/<name>. A tag sharing a LIVE branch's
    # name is harmless (refs/heads sorts first), but a tag with NO matching
    # branch answers in its place — and then the drift check is comparing
    # against an object that is not a branch tip at all.
    local tip
    tip="$(git -C "$root" ls-remote origin "refs/heads/$branch" 2>/dev/null | awk 'NR==1{print $1}')"
    [[ -n "$tip" ]] || return 0
    [[ "$tip" == "$sha" ]] && return 0

    # The engine clone is --depth 1 (ADR-023), so the intervening commits are not
    # present locally. Fetch them shallowly so the report can NAME what landed —
    # "your engine is stale" is far less actionable than "the commit that fixes
    # your failure is called X". Bounded depth, quiet, non-fatal.
    #
    # This adds objects to the clone's store; it does not touch HEAD or the
    # working tree, so the engine's CODE is as frozen as it was — which is what
    # ADR-023 is about.
    git -C "$root" fetch --quiet --depth=25 origin "$branch" >/dev/null 2>&1 || true

    local n="" subjects=""
    n="$(git -C "$root" rev-list --count "$sha..$tip" 2>/dev/null || true)"
    if subjects="$(git -C "$root" log --oneline --no-decorate -n 10 "$sha..$tip" 2>/dev/null)"; then :; else
        subjects="<unreadable>"
    fi

    eb_emit_event "pipeline.engine_drift" \
        "run_id=${_runner_run_id:-}" "issue=${_runner_issue:-}" "reason=$reason" \
        "engine_sha=$sha" "origin_sha=$tip" "commits=${n:-unknown}" 2>/dev/null || true

    warn "This run was graded by engine ${sha:0:7}, but origin/$branch is now ${tip:0:7}${n:+ ($n commit(s) ahead)}."
    warn "The failure (${reason}) may already be fixed — re-run before investigating."
    if [[ -n "$subjects" ]]; then
        printf '%s\n' "$subjects" | while IFS= read -r _l; do
            [[ -n "$_l" ]] && warn "    $_l"
        done
    fi
    return 0
}

# ─── Contract-reader seam (#963, #1783) ──────────────────────────────────────
# The acceptance/design contract readers source their grammar libs from
# _ZBUILD_CONTRACT_LIB_DIR (plugin-bootstrap.sh), which normally points at the
# INSTALLED engine — correct for ordinary runs, and required by ADR-023.
#
# It inverts for exactly one case: a run whose own change edits one of those
# libs. Then the installed (pre-change) reader grades the fix, the verdict is
# identical every iteration, and the cycle burns its whole budget on a phantom
# the builder cannot fix. #1783.
#
# The entry points a seam consumer may source directly. The closure below
# decides WHETHER a run self-grades (_runner_design_targets_contract_lib); it is
# derived rather than hand-listed because the old hand-list had drifted. It no
# longer decides WHAT is copied: the snapshot takes every top-level lib (#1752).
_RUNNER_CONTRACT_LIB_ENTRYPOINTS=(
    acceptance-block.sh
    acceptance-coverage.sh
    acceptance-negctl.sh
    acceptance-reachability.sh
    merge-base.sh
)

# _runner_contract_lib_closure <src_lib> — echo the transitive set of lib
# basenames the contract readers are built from, one per line, following
# `source "$VAR/<file>.sh"` lines from each entry point. Only the self-grade
# DETECTION reads it: a lib loaded any other way (`$(cd …)/x.sh`) is not
# followed, which is why the snapshot no longer copies from it (#1752).
_runner_contract_lib_closure() {
    local src_lib="${1:-}"
    [[ -n "$src_lib" && -d "$src_lib" ]] || return 1
    local -a queue=("${_RUNNER_CONTRACT_LIB_ENTRYPOINTS[@]}")
    local -A seen=()
    local cur dep
    while (( ${#queue[@]} > 0 )); do
        cur="${queue[0]}"; queue=("${queue[@]:1}")
        [[ -n "${seen[$cur]:-}" ]] && continue
        [[ -f "$src_lib/$cur" ]] || continue
        seen[$cur]=1
        # `source "$SOME_DIR/<file>.sh"` — same-dir refs only; an absolute or
        # differently-rooted path is not part of this seam.
        while IFS= read -r dep; do
            [[ -n "$dep" ]] && queue+=("$dep")
        done < <(grep -oE '^[[:space:]]*(source|\.)[[:space:]]+"\$[A-Za-z_][A-Za-z0-9_]*/[A-Za-z0-9._-]+\.sh"' \
                    "$src_lib/$cur" 2>/dev/null | sed -E 's#.*/([A-Za-z0-9._-]+\.sh)"$#\1#')
    done
    printf '%s\n' "${!seen[@]}" | sort
}

# _runner_snapshot_contract_libs <src_lib> <snapshot_dir>
# Copy every top-level <src_lib>/*.sh into the run's state dir (ADR-057 §5). A
# lib sourced by a lib resolves against the SNAPSHOT dir, so the snapshot must
# be a self-contained root whatever form the `source` line takes. #1752 run
# 37920468204 copied only the closure: a new sibling loaded via `$(cd …)` was
# left out, the gates failed to load, and the acceptance check passed having
# checked nothing. The subdirectories (signing/, versioning/) are not copied:
# only release-tarball.sh and version.sh load them, and no reader loads those.
# The installed engine tree is never written to, so ADR-023 holds.
#
# NO once-guard (#1783): the whole point is that the snapshot tracks the tree as
# build changes it. #963's guard implemented the opposite property — "a mid-run
# edit cannot mutate what the readers parse" — which is exactly what makes a
# dogfood of a grammar change unlandable.
_runner_snapshot_contract_libs() {
    local src_lib="$1" snapshot_dir="$2"
    [[ -z "$src_lib" || -z "$snapshot_dir" ]] && return 1
    [[ -d "$src_lib" ]] || return 1
    mkdir -p "$snapshot_dir" || return 1
    local _lib _copied=0
    for _lib in "$src_lib"/*.sh; do
        [[ -f "$_lib" ]] || continue
        if cp -f "$_lib" "$snapshot_dir/${_lib##*/}" 2>/dev/null; then
            _copied=$((_copied + 1))
        fi
    done
    (( _copied > 0 )) || return 1
    return 0
}

# _runner_design_targets_contract_lib <state_dir> <src_lib>
# True when the wiring files stages REPORTED (design reports its WIRING) intersect
# the contract-reader set — i.e. this run modifies its own grader. #2189: read
# from the run's stage-reports record, not design.md by path.
_runner_design_targets_contract_lib() {
    local state_dir="${1:-}" src_lib="${2:-}"
    local rec="$state_dir/artifacts/stage-reports.json"
    [[ -s "$rec" ]] || return 1
    local -A inset=()
    local _lib _t _base
    while IFS= read -r _lib; do
        [[ -n "$_lib" ]] && inset[$_lib]=1
    done < <(_runner_contract_lib_closure "$src_lib")
    (( ${#inset[@]} > 0 )) || return 1
    while IFS= read -r _t; do
        [[ -z "$_t" ]] && continue
        # Only a target UNDER the lib dir counts; a same-named file elsewhere
        # in the repo is not this seam.
        [[ "$_t" == *scripts/lib/* ]] || continue
        _base="${_t##*/}"
        [[ -n "${inset[$_base]:-}" ]] && { printf '%s\n' "$_t"; return 0; }
    done < <(jq -r '(.wiring_files // [])[]' "$rec" 2>/dev/null || true)
    return 1
}

# _runner_refresh_contract_snapshot <state_dir>
# Point the contract readers at the run's OWN tree when this run edits one of
# their libs, and keep that snapshot current as build changes the tree.
#
# Idempotent and cheap (under a hundred small files), so it is safe to call before
# every cycle member dispatch — which is what guarantees a gate reads the copy
# build just wrote rather than the one from the previous iteration.
#
# Enabled by either:
#   * the operator's explicit --self-host / ZBUILD_SELF_HOST=1, or
#   * the design declaring a WIRING target inside the contract-reader set.
# Any other run leaves ZBUILD_CONTRACT_LIB_DIR unset and reads the installed
# engine, byte-unchanged (ADR-023).
_runner_refresh_contract_snapshot() {
    local state_dir="${1:-}"
    [[ -n "$state_dir" ]] || return 0

    # The run's own tree — set when the engine entered the run worktree. Falling
    # back to the engine root would re-create #963's bug (snapshotting the
    # operator's checkout instead of the tree under test), so require it.
    local _tree="${ZBUILD_REPO_ROOT:-}"
    [[ -n "$_tree" && -d "$_tree/scripts/lib" ]] || return 0

    local _snap="$state_dir/contract-lib-snapshot"
    local _reason="${_RUNNER_SELF_GRADE_REASON:-}"

    if [[ "${_RUNNER_SELF_GRADE:-0}" != "1" ]]; then
        if [[ "${ZBUILD_SELF_HOST:-0}" == "1" ]]; then
            _reason="operator"
        else
            local _hit
            _hit="$(_runner_design_targets_contract_lib \
                        "$state_dir" "$_tree/scripts/lib" 2>/dev/null || true)"
            [[ -n "$_hit" ]] || return 0
            _reason="design_wiring:$_hit"
        fi
        _RUNNER_SELF_GRADE=1
        _RUNNER_SELF_GRADE_REASON="$_reason"
    fi

    if _runner_snapshot_contract_libs "$_tree/scripts/lib" "$_snap"; then
        export ZBUILD_CONTRACT_LIB_DIR="$_snap"
        # Emit once per run, not once per dispatch — the refresh is routine, the
        # decision to self-grade is the operator-visible fact.
        if [[ "${_RUNNER_SELF_GRADE_ANNOUNCED:-0}" != "1" ]]; then
            _RUNNER_SELF_GRADE_ANNOUNCED=1
            eb_emit_event "selfhost.contract_lib.snapshot" \
                "dir=$_snap" "src=$_tree/scripts/lib" "reason=$_reason" 2>/dev/null || true
            info "self-grading: contract readers sourced from this run's tree ($_reason)"
        fi
        return 0
    fi

    warn "self-grading: contract-lib snapshot failed; readers fall back to the installed grammar"
    return 1
}

# Remove a run's own event log + lock siblings so --no-resume starts from a
# clean, un-interleaved log (run_id reuse can leave a stale events.jsonl here).
_runner_reset_event_artifacts() {
    local dir="$1"
    [[ -z "$dir" ]] && return 0
    rm -f "$dir/events.jsonl" "$dir/events.jsonl.lock" 2>/dev/null || true
}

# Clear the shared global-default event log + stale lock files. Only ad-hoc /
# killed invocations write here (isolated engine runs use runs/<run_id>/), so a
# leftover events.jsonl.lock is never held by a live engine run — but a deferred
# TERM-trap can leave one behind, and a stale lock would make a later run's
# `flock -w` block. --no-resume clears it proactively at startup rather than
# relying on any exit-time trap (#run-hygiene, #887).
_runner_clear_stale_global_event_artifacts() {
    # #1127: honor the ZBUILD_STATE_ROOT indirection so a fenced nested run
    # (test stage) clears ITS root, never the parent's shared global default.
    local g="${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}"
    rm -f "$g/events.jsonl" "$g/events.jsonl.lock" 2>/dev/null || true
}

# ─── _runner_worktree_record <state_dir> ─────────────────────────────────────
# Where a run records the tree it works in. ADR-052 renamed this from
# intake-worktree.txt — the engine writes it now, not intake — but a run started
# by an older engine may still be mid-flight, so the legacy name is read back.
_runner_worktree_record() {
    local state_dir="${1:-}"
    [[ -n "$state_dir" ]] || return 1
    if [[ -f "$state_dir/run-worktree.txt" ]]; then
        printf '%s\n' "$state_dir/run-worktree.txt"; return 0
    fi
    if [[ -f "$state_dir/intake-worktree.txt" ]]; then
        printf '%s\n' "$state_dir/intake-worktree.txt"; return 0
    fi
    return 1
}

# ─── _runner_enter_worktree <state_dir> <run_id> [wt_key] ────────────────────
# ADR-052 (#1640): put the runner in the run's own worktree BEFORE the first
# stage dispatches, so every stage inherits it and no stage has to know it exists.
#
# The predecessor design (#888) had intake create the worktree and cd into it.
# intake's cd and export die with its dispatch subshell, so every LATER stage fell
# back to `git rev-parse --show-toplevel` from the runner's untouched CWD — the
# main checkout, on whatever branch it held. build then committed there. Nothing
# refused, nothing warned; `pr_open` caught it at the very end of the run, or on a
# run that died earlier, nothing caught it at all (#1640: 3h49m of work lost in CI,
# and a stray commit on `main` locally).
#
# So the fix is not to notice intake's worktree after the fact — that keeps the
# engine coupled to one plugin's artifact and keeps a window where stages run in
# the wrong tree. The worktree is run infrastructure, acquired from run_id alone,
# exactly like state_dir. Being branch-free is what lets the engine own it: intake
# still decides the branch, and checks it out here.
#
# Ordering: called AFTER the engine's own bookkeeping (state, events, artifact
# restore, self-host snapshot — all of which belong in the main checkout) and
# BEFORE any stage dispatch.
#
# Fail-CLOSED throughout (ADR-001). A recorded worktree that has vanished, or an
# acquire that fails, both abort: continuing in the main checkout is precisely the
# damage this exists to prevent, and it is silent damage.
_runner_enter_worktree() {
    local state_dir="${1:-}" run_id="${2:-}" wt_key="${3:-}"
    # #141 (ADR-059 §2): the tree is keyed by the ISSUE, not the run, so every
    # run of an issue lands in the same tree and the #1658/#1869 branch
    # collision cannot arise. Falls back to run_id for a run with no identity,
    # which is the only case that still needs a per-run tree.
    [[ -n "$wt_key" ]] || wt_key="$run_id"

    # The main checkout stays addressable after the re-root. intake's dirty-tree
    # preflight targets it deliberately (a freshly-acquired worktree is always
    # clean, so preflighting THAT would be a vacuous check that silently made
    # worktree mode more permissive than the in-place path).
    #
    # An inherited ZBUILD_REPO_ROOT is honoured — callers legitimately use it to
    # target a repo other than $PWD (scripts/release.sh, most plugin tests). But a
    # value pointing at a LINKED worktree is a leak from an earlier run in the same
    # process tree, not a target: adopting it would make the preflight read a
    # pipeline-created tree (always clean) instead of the operator's (PR #1643
    # review). A linked worktree's git-dir sits under `.git/worktrees/<name>`,
    # which is portable to detect — unlike --path-format, which needs git >= 2.31.
    if [[ -z "${ZBUILD_MAIN_REPO_ROOT:-}" ]]; then
        local _mrr="${ZBUILD_REPO_ROOT:-}"
        if [[ -n "$_mrr" ]]; then
            local _gd; _gd="$(git -C "$_mrr" rev-parse --git-dir 2>/dev/null || true)"
            [[ "$_gd" == *"/.git/worktrees/"* ]] && _mrr=""
        fi
        [[ -n "$_mrr" ]] || _mrr="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
        export ZBUILD_MAIN_REPO_ROOT="$_mrr"
    fi

    # An already-recorded worktree wins over acquiring a new one, and wins even
    # when worktrees are now disabled: a resume of a worktree run must land in the
    # tree its earlier stages worked in, whatever the current env says.
    local rec wt=""
    if rec="$(_runner_worktree_record "$state_dir")"; then
        wt="$(<"$rec")"; wt="${wt%%$'\n'*}"
        if [[ -n "$wt" && ! -d "$wt" ]]; then
            error "the run's worktree is missing: $wt"
            error "  earlier stages worked there; continuing in the main checkout would use the wrong files."
            error "  recreate it, or start a fresh run with --no-resume."
            emit_event "pipeline.worktree.missing" "worktree=$wt" 2>/dev/null || true
            return 1
        fi
    fi

    if [[ -z "$wt" ]]; then
        declare -F zbuild_worktree_enabled >/dev/null 2>&1 || return 0
        zbuild_worktree_enabled || return 0
        # Needs a key to derive the path. The runner always supplies one; this
        # guards direct callers only.
        [[ -n "$wt_key" ]] || return 0
        if ! wt="$(zbuild_worktree_acquire "$wt_key" "$ZBUILD_MAIN_REPO_ROOT")"; then
            error "could not acquire the run's worktree (see above)"
            emit_event "pipeline.worktree.acquire_failed" "run_id=$run_id" "wt_key=$wt_key" 2>/dev/null || true
            return 1
        fi
        printf '%s\n' "$wt" > "$state_dir/run-worktree.txt"
    fi

    cd "$wt" || { error "cannot cd into the run's worktree: $wt"; return 1; }
    export ZBUILD_REPO_ROOT="$wt"
    info "Working in the run's worktree $wt"
    emit_event "pipeline.worktree.entered" "worktree=$wt" "run_id=$run_id" 2>/dev/null || true
    return 0
}

# Re-arm the runner's INT/TERM handlers after a nested orchestrator (cycle,
# parallel) calls `trap - INT TERM` to clear its own handler layer.
_runner_rearm_traps() {
    trap '_runner_signal_trap INT' INT
    trap '_runner_signal_trap TERM' TERM
}

# _runner_latest_run_dir_v <var> <state_root> — the per-run folder that
# <state_root>/latest points to, when it is inside <state_root> and holds a
# pipeline-state.json; else empty (#1805 DSENTR-2, ADR-059 §1). Both sides are
# real paths (pwd -P): a root reached through a symlink (/var on macOS, a
# linked home) is still the same root. A link out of the root is refused, as
# its state could run the work under another issue.
_runner_latest_run_dir_v() {
    local -n _rlr="$1"; _rlr=""
    local _rlr_root _rlr_dir
    [[ -L "$2/latest" ]] || return 0
    _rlr_root="$(cd "$2" 2>/dev/null && pwd -P)" || return 0
    _rlr_dir="$(cd "$2/latest" 2>/dev/null && pwd -P)" || return 0
    if [[ "$_rlr_dir" != "$_rlr_root"/* ]]; then
        warn "auto-resume: latest points outside the state root — ignored"
        return 0
    fi
    [[ -f "$_rlr_dir/pipeline-state.json" ]] && _rlr="$_rlr_dir"
    return 0
}

# ─── _runner_resume_rehydrate <issue> <state_dir> (#1805, ADR-006 §3.6) ─────
# Restore completed-stage artifacts from the git state branch into the
# artifact area before the dispatch loop runs. Non-fatal on restore failure;
# a still-absent artifact is caught by the dispatch loop's stale-artifact
# check which now exits 1 instead of warning-and-continuing (SPEC-2 / SPEC-9).
_runner_resume_rehydrate() {
    local _rr_issue="$1" _rr_state_dir="$2"
    local _rr_artifacts_dir="$_rr_state_dir/artifacts"
    local _rr_staging="$_rr_state_dir/resume-rehydrate.staging"
    rm -rf "$_rr_staging" 2>/dev/null || true
    _artifact_persist_restore "$_rr_issue" "$_rr_staging" || {
        warn "resume-rehydrate: git state restore failed for issue=$_rr_issue — artifacts not restored; dispatch loop will exit 1 for any missing primary artifact"
        rm -rf "${_rr_staging:?}" 2>/dev/null || true
        return 0
    }
    if [[ -d "$_rr_staging/artifacts" ]]; then
        _artifact_persist_put_back "$_rr_staging/artifacts" "$_rr_artifacts_dir" \
            || warn "resume-rehydrate: put_back failed for $_rr_artifacts_dir — partial restoration; dispatch loop will exit 1 for any missing primary artifact"
    fi
    rm -rf "${_rr_staging:?}" 2>/dev/null || true
    return 0
}

# ─── _runner_from_stage_preflight <issue> <stages_arr> <from_stage> <state_dir> <plugins_root> ─
# For --from-stage <s>: verify every stage before <s> has its primary artifact
# in ZBUILD_ARTIFACT_DIR (already restored by _runner_resume_rehydrate before
# this call). Exits 1 naming the missing stage in stderr. (SPEC-3, SPEC-4, ADR-006 §3.6)
_runner_from_stage_preflight() {
    local _fsp_issue="$1"
    local -n _fsp_stages="$2"
    local _fsp_from_stage="$3" _fsp_state_dir="$4" _fsp_plugins_root="$5"
    local _fsp_artifacts_dir="$_fsp_state_dir/artifacts"
    # A cycle id is not in active_stages[] (its leaves are): the stop point is
    # the cycle's first leaf, at any depth.
    local _fsp_stop_stage; _cycle_first_leaf_v _fsp_stop_stage "$_fsp_from_stage"
    # Verify every stage before the target has its primary artifact
    local _fsp_s _fsp_plugin_dir _fsp_manifest _fsp_prim_path _fsp_resolved
    for _fsp_s in "${_fsp_stages[@]}"; do
        [[ "$_fsp_s" == "$_fsp_stop_stage" ]] && break
        _fsp_plugin_dir=""; _fsp_manifest=""; _fsp_prim_path=""; _fsp_resolved=""
        _fsp_plugin_dir="$(_find_plugin_for_stage "$_fsp_s" "$_fsp_plugins_root" 2>/dev/null || true)"
        [[ -z "$_fsp_plugin_dir" ]] && continue
        _fsp_manifest="$_fsp_plugin_dir/manifest.yaml"
        _verdict_primary_output_path_v _fsp_prim_path "$_fsp_manifest" 2>/dev/null || true
        [[ -z "$_fsp_prim_path" ]] && continue
        _verdict_resolve_path_v _fsp_resolved "$_fsp_prim_path" "$_fsp_state_dir"
        # Security (#1805): reject paths outside artifact_dir to prevent manifest
        # path traversal from treating a system file as a valid artifact.
        [[ "$_fsp_resolved" == "${_fsp_artifacts_dir}"/* ]] || _fsp_resolved=""
        if [[ ! -s "$_fsp_resolved" ]]; then
            echo "error: --from-stage '$_fsp_from_stage': stage '$_fsp_s' has no restorable primary artifact" >&2
            return 1
        fi
    done
    return 0
}

main() {
    local issue="" goal="" dry_run=false template="simple"
    local resume_mode=false from_stage="" no_resume=false force=false
    # #963: self-host mode — redirect read-only contract-grammar libs to a
    # working-tree snapshot. Honors ZBUILD_SELF_HOST=1 (resolved after parse).
    local self_host=false

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --issue)
                [[ -z "${2:-}" ]] && { error "--issue requires a value"; _usage; return 1; }
                issue="$2"; shift 2 ;;
            --goal)
                [[ -z "${2:-}" ]] && { error "--goal requires a value"; _usage; return 1; }
                goal="$2"; shift 2 ;;
            --template)
                [[ -z "${2:-}" ]] && { error "--template requires a value"; _usage; return 1; }
                template="$2"; shift 2 ;;
            --dry-run)    dry_run=true;    shift ;;
            --resume)     resume_mode=true; shift ;;
            --no-resume)  no_resume=true;  shift ;;
            --force)      force=true;      shift ;;
            --self-host)  self_host=true;  shift ;;
            --from-stage)
                [[ -z "${2:-}" ]] && { error "--from-stage requires a value"; _usage; return 1; }
                from_stage="$2"; shift 2 ;;
            --help|-h)  _usage; return 0 ;;
            *) error "Unknown argument: $1"; _usage; return 1 ;;
        esac
    done

    # #963: ZBUILD_SELF_HOST=1 is equivalent to the --self-host flag.
    [[ "${ZBUILD_SELF_HOST:-0}" == "1" ]] && self_host=true
    # #2225: the run's resume intent reaches every stage as ZBUILD_RESUME —
    # 1 (reuse prior work) unless --no-resume, and ZBUILD_RESUME=0 in the
    # environment is the same as the flag. Each stage decides what reuse means
    # for it; hydrate restores nothing under 0.
    ZBUILD_RESUME="$(_runner_resume_intent "$no_resume")"
    export ZBUILD_RESUME
    [[ "$ZBUILD_RESUME" == "0" ]] && no_resume=true

    # If no --issue/--goal but ZBUILD_STATE_FILE is set, read issue from state
    # so that auto-resume can proceed without an explicit --issue flag (#1805).
    if [[ -z "$issue" && -z "$goal" && -n "${ZBUILD_STATE_FILE:-}" && -f "${ZBUILD_STATE_FILE}" ]]; then
        local _sf_issue
        _sf_issue="$(jq -r '.issue // ""' "${ZBUILD_STATE_FILE}" 2>/dev/null || true)"
        if [[ "$_sf_issue" =~ ^[0-9]+$ && "$_sf_issue" != "0" ]]; then
            issue="$_sf_issue"
        fi
    fi
    # Also try the latest link for the per-run layout when ZBUILD_STATE_FILE is
    # unset (ADR-059 §1 / #1805 DSENTR-2): state lives at runs/<run_id>/.
    if [[ -z "$issue" && -z "$goal" && -z "${ZBUILD_STATE_FILE:-}" ]]; then
        local _ls_dir _ls_issue
        _runner_latest_run_dir_v _ls_dir "${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
        if [[ -n "$_ls_dir" ]]; then
            _ls_issue="$(jq -r '.issue // ""' "$_ls_dir/pipeline-state.json" 2>/dev/null || true)"
            [[ "$_ls_issue" =~ ^[0-9]+$ && "$_ls_issue" != "0" ]] && issue="$_ls_issue"
        fi
    fi
    if [[ -z "$issue" && -z "$goal" ]]; then
        error "Must specify --issue <N> or --goal \"<text>\""
        _usage
        return 1
    fi

    local plugins_root="${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}"
    # #1614: fill the manifest cache HERE, in main()'s own shell. yaml_get was
    # 6,338 awk spawns per run (~13s of 27s); most call sites read it inside $( ),
    # and a cache written in a command substitution dies with that subshell — so
    # the fill has to happen in a shell that every later subshell descends from.
    # Cheap no-op when the cache is disabled or the root does not exist.
    if declare -F yaml_cache_prewarm >/dev/null 2>&1; then
        yaml_cache_prewarm "$plugins_root"
    fi
    local state_dir="${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}"
    # #887: when neither ZBUILD_STATE_DIR nor ZBUILD_STATE_FILE is set, a fresh
    # run roots its state under runs/<run_id>/ so concurrent runs never share a
    # state dir / artifacts. Explicit overrides (tests, CLI resume) win and skip
    # the re-root. Resolved here; applied once run_id is known (fresh-start block).
    local _state_is_default=false
    [[ -z "${ZBUILD_STATE_DIR:-}" && -z "${ZBUILD_STATE_FILE:-}" ]] && _state_is_default=true
    local template_file
    # Per-repo overrides live under the target repo's working tree (#653/#724
    # Copilot finding): use $PWD, not $_ZBUILD_ROOT (the install tree).
    if ! template_file="$(resolve_template_file "$template" "$PWD" 2>&1)"; then
        error "$template_file"
        return 1
    fi

    # Cross-check: ZBUILD_STATE_FILE vs --issue (issue #296 Δ-4)
    # Placed before --dry-run so dry-run also surfaces mismatches.
    # Fail-closed on corrupt state files (rather than letting get_state_field
    # silently return its default and skip the check).
    if [[ -n "${ZBUILD_STATE_FILE:-}" && -n "$issue" && "$issue" != "0" \
          && -f "${ZBUILD_STATE_FILE}" ]]; then
        if ! jq empty "${ZBUILD_STATE_FILE}" >/dev/null 2>&1; then
            error "ZBUILD_STATE_FILE='${ZBUILD_STATE_FILE}' is not valid JSON; refusing to honor it alongside --issue $issue (fail-closed)"
            return 1
        fi
        local _existing_issue
        _existing_issue="$(jq -r '.issue // ""' "${ZBUILD_STATE_FILE}" 2>/dev/null || true)"
        if [[ -n "$_existing_issue" && "$_existing_issue" != "null" \
              && "$_existing_issue" != "0" && "$_existing_issue" != "$issue" ]]; then
            error "ZBUILD_STATE_FILE points at run for issue $_existing_issue but --issue is $issue (mismatch); aborting to avoid silent override"
            return 1
        fi
    fi

    # Load template. All three failure modes fail closed (#1283, ADR-047 §6 — the
    # mechanic no longer carries a hardcoded built-in stage roster):
    #   - template FILE missing (resolve_template_file returns a non-existent
    #     path) → error, abort (rc=2).
    #   - file EXISTS but load_template fails → a genuine config error, e.g. an
    #     invalid merge_policy enum (#1057 review): surface its stderr (no
    #     2>/dev/null) and abort.
    #   - loads cleanly but defines no stages → malformed template, abort.
    local active_stages=()
    if [[ ! -f "$template_file" ]]; then
        # ADR-047 §6: fail-closed. The old built-in fallback list hardcoded stage
        # names (intake security-lens output — `output` was never a real stage) in
        # the mechanic. A run/preview needs a valid template; a missing one is a
        # config error, not a silent bogus roster. (No --template defaults to the
        # shipped `simple` template, which resolves; this branch fires only on an
        # explicitly-named template whose file is absent.)
        error "Template '$template' not found (no file at '$template_file'); cannot run without a valid template — check the --template name or install the template"
        return 1
    elif ! load_template "$template_file"; then
        error "Failed to load template '$template' (see error above); aborting"
        return 1
    elif [[ ${#_TPL_STAGES[@]} -gt 0 ]]; then
        active_stages=("${_TPL_STAGES[@]}")
        # #1826: _TPL_STAGES is an ARRAY and so cannot be exported, but the `map:`
        # arm dispatches through a generated standalone script that inherits only
        # the environment. This scalar is the resolved flow that script needs to
        # build the producer index. Flag-gated: unset by default.
        if true; then
            export ZBUILD_INPUTS_FLOW="${_TPL_STAGES[*]}"
        fi
        info "merge_policy: ${_TPL_MERGE_POLICY:-auto_unless_flagged}"
        # ADR-047 §5: resolvability preflight — the sole membership fence (the old
        # hardcoded-roster fence is deleted, #1299). Every leaf in the resolved
        # template flow MUST resolve to a plugin via resolve_stage_plugin
        # (role-then-id, ADR-042). An unresolved leaf ERRORS at load — fail-closed,
        # matching the strictness of the membership check it replaces. Runs HERE
        # (not in template.sh) because template.sh has no plugin resolver when
        # sourced standalone; dispatch.sh (resolve_stage_plugin) + ZBUILD_PLUGINS_ROOT
        # are both available in the runner.
        # NOT in --dry-run: dry-run is a plan PREVIEW that deliberately tolerates
        # unregistered plugins and reports each as "(no plugin registered)" — it
        # must not fail-closed on the very condition it exists to surface.
        # NOT in --resume: resume has its own preconditions (state-file existence,
        # aborted/complete status) that must decide first; the remaining stages it
        # re-dispatches each resolve fail-closed at dispatch time (the guarantee
        # holds, just at dispatch rather than load). The fresh-run path — where a
        # membership mistake is most likely and cheapest to catch — is enforced here.
        if ! $dry_run && ! $resume_mode \
            && ! _runner_validate_leaf_resolvability active_stages "$plugins_root"; then
            error "Failed to load template '$template' — a stage resolves to no plugin (see above); aborting"
            return 1
        fi
        # #2482 (ADR-001): every stage declares its own id prefix, checked before
        # any stage runs — a resumed run too (its stages write ids), not --dry-run.
        if [[ "${ZBUILD_CONTRACT_VALIDATOR:-enforce}" == enforce ]] && ! $dry_run \
            && ! zb_id_prefixes_check "$plugins_root"; then
            error "Failed to load template '$template' — a stage's id prefix is missing or shared (see above); aborting"
            return 1
        fi
    else
        # ADR-047 §6: fail-closed (was a hardcoded built-in roster). A template that
        # loads but declares zero stages is malformed — an empty pipeline can't run.
        error "Template '$template' defines no stages; cannot run an empty pipeline (the template is malformed)"
        return 1
    fi

    # ADR-020 (#496) pre-flight inter-stage data contract validator.
    # Runs BEFORE the --dry-run branch so dry-run also surfaces contract
    # violations. Default mode is `warn` for the first release; operators
    # opt into hard enforcement via ZBUILD_CONTRACT_VALIDATOR=enforce.
    # The validator returns 0 in warn mode regardless of violations and
    # 2 in enforce mode when at least one required input is unsatisfied.
    # Pre-flight state-file path defaults to the same target the runner
    # will later use; on enforce-failure the validator writes a minimal
    # state stub with status: preflight_failed (ADR-006 amendment).
    {
        local _cv_state_file_pf="${ZBUILD_STATE_FILE:-${ZBUILD_STATE_DIR:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}}/pipeline-state.json}"
        local _cv_stages_nl=""
        printf -v _cv_stages_nl '%s\n' "${active_stages[@]}"
        if ! _contract_validate_pipeline "$_cv_stages_nl" "$plugins_root" "$_cv_state_file_pf"; then
            error "Pre-flight contract validation failed (ZBUILD_CONTRACT_VALIDATOR=${ZBUILD_CONTRACT_VALIDATOR:-warn}). See above."
            # #525: pre-flight failure is a pipeline terminal — emit the
            # durable pipeline.end event FIRST (event-bus is fail-closed)
            # then the operator banner. run_id/issue may not yet be
            # established here; fall back to the CLI args / env / "-".
            _runner_run_id="${_runner_run_id:-${ZBUILD_RUN_ID:-preflight}}"
            _runner_issue="${_runner_issue:-${issue:-0}}"
            # Cache start time defensively so the duration token doesn't
            # render "?s" for preflight failures triggered very early.
            : "${_RUNNER_PIPELINE_START_MS:=$(_runner_now_ms)}"
            eb_emit_event "pipeline.end" "status=preflight_failed" \
                "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
            _render_pipeline_end "preflight_failed"
            return 1
        fi
    }

    # R4a (#1805): --from-stage needs an explicit --resume; an automatic
    # resume does not count. Checked before the persona preflight, so its
    # reason is the one shown.
    if [[ -n "$from_stage" ]] && ! $resume_mode; then
        error "--from-stage is only valid with --resume"
        _usage
        return 1
    fi
    # ADR-051 §warn-first (#1318): startup preflight — persona bindings + requires.plugins.
    # Routed through _runner_startup_preflight_gate (defined above) so the dry-run/resume
    # exemption logic is testable independently of the full pipeline startup sequence.
    if ! _runner_startup_preflight_gate "$dry_run" "$resume_mode"; then
        error "Startup preflight validation failed (ZBUILD_CONTRACT_VALIDATOR=${ZBUILD_CONTRACT_VALIDATOR:-warn}). See above."
        _runner_run_id="${_runner_run_id:-${ZBUILD_RUN_ID:-preflight}}"
        _runner_issue="${_runner_issue:-${issue:-0}}"
        : "${_RUNNER_PIPELINE_START_MS:=$(_runner_now_ms)}"
        eb_emit_event "pipeline.end" "status=preflight_failed" \
            "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
        _render_pipeline_end "preflight_failed"
        return 1
    fi

    # ADR-049 §Phase-1.1 (#1360): vision-document admission gate.
    # Runs BEFORE the --dry-run branch so dry-run also enforces vision conformance.
    # Mode resolves via vision_gate_mode: ZBUILD_VISION_GATE env > .zbuild/config.yaml
    # vision.gate > built-in default (enforce). Set either to `off` to skip the gate
    # entirely ("just run" without a vision document).
    {
        local _vg_mode; _vg_mode="$(vision_gate_mode)"
        if [[ "$_vg_mode" != "off" ]]; then
            local _vg_path=""
            _vg_path="$(load_vision_doc "$PWD" 2>/dev/null)" || true
            if [[ -z "$_vg_path" ]]; then
                local _vg_search_hint=".zbuild/vision.md"
                if [[ "$_vg_mode" == "enforce" ]]; then
                    error "Vision document not found (searched: $_vg_search_hint). Run: zbuild vision init"
                    _runner_run_id="${_runner_run_id:-${ZBUILD_RUN_ID:-preflight}}"
                    _runner_issue="${_runner_issue:-${issue:-0}}"
                    : "${_RUNNER_PIPELINE_START_MS:=$(_runner_now_ms)}"
                    eb_emit_event "pipeline.end" "status=preflight_failed" \
                        "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
                    _render_pipeline_end "preflight_failed"
                    return 1
                else
                    warn "Vision document not found (searched: $_vg_search_hint). Run: zbuild vision init"
                fi
            else
                local _vg_diag=""
                if ! _vg_diag="$(validate_vision_doc "$_vg_path" 2>&1)"; then
                    [[ -n "$_vg_diag" ]] && printf '%s\n' "$_vg_diag" >&2
                    if [[ "$_vg_mode" == "enforce" ]]; then
                        error "Vision document validation failed. Fix the issues above or run: zbuild vision init --condense"
                        _runner_run_id="${_runner_run_id:-${ZBUILD_RUN_ID:-preflight}}"
                        _runner_issue="${_runner_issue:-${issue:-0}}"
                        : "${_RUNNER_PIPELINE_START_MS:=$(_runner_now_ms)}"
                        eb_emit_event "pipeline.end" "status=preflight_failed" \
                            "run_id=$_runner_run_id" "issue=$_runner_issue" 2>/dev/null || true
                        _render_pipeline_end "preflight_failed"
                        return 1
                    else
                        warn "Vision document validation failed. Fix the issues above or run: zbuild vision init --condense"
                    fi
                fi
            fi
        fi
    }

    if $dry_run; then
        info "Pipeline plan (dry-run, template=$template) — issue=${issue:-} goal=${goal:-}"
        local stage roles_out role plugin_dir pd
        for stage in "${active_stages[@]}"; do
            # Intentional fail-open (dry-run display only; missing template/plugin not fatal here)
            roles_out="$(template_stage_roles "$stage" 2>/dev/null || true)"
            if [[ -z "$roles_out" ]]; then
                # Intentional fail-open: dry-run lookup; empty result displayed as "(no plugin registered)"
                plugin_dir="$(_find_plugin_for_stage "$stage" "$plugins_root" || true)"
                [[ -n "$plugin_dir" ]] \
                    && printf "  stage: %-20s → plugin: %s\n" "$stage" "$(basename "$plugin_dir")" \
                    || printf "  stage: %-20s → (no plugin registered)\n" "$stage"
            else
                while IFS= read -r role; do
                    [[ -z "$role" ]] && continue
                    # Intentional fail-open: dry-run role lookup; empty = display "(no plugin for role)"
                    pd="$(resolve_plugin_for_role "$role" "" "$plugins_root" 2>/dev/null || true)"
                    if [[ -z "$pd" ]]; then
                        # Role resolver found nothing; try direct ID match for display
                        # Intentional fail-open: display fallback only
                        pd="$(_find_plugin_for_stage "$stage" "$plugins_root" 2>/dev/null || true)"
                    fi
                    [[ -n "$pd" ]] \
                        && printf "  stage: %-20s role: %-20s → plugin: %s\n" "$stage" "$role" "$(basename "$pd")" \
                        || printf "  stage: %-20s role: %-20s → (no plugin for role)\n" "$stage" "$role"
                done <<< "$roles_out"
            fi
        done
        return 0
    fi

    # ADR-054 §11 (#1944): resolve the per-run wall-clock limit BEFORE creating
    # the state file so a misconfigured value aborts with no state artifact.
    # template_max_run_s() is available because load_template() ran above.
    if ! _runner_resolve_run_limit_s; then
        error "run limit is misconfigured — see above; aborting before any stage runs"
        return 1
    fi

    mkdir -p "$state_dir"
    # Honor ZBUILD_STATE_FILE when set (e.g. by `pipeline resume --run-id`)
    # Cross-check vs --issue happened earlier (before --dry-run); see #296 Δ-4.
    local state_file
    if [[ -n "${ZBUILD_STATE_FILE:-}" ]]; then
        state_file="$ZBUILD_STATE_FILE"
        state_dir="$(dirname "$state_file")"
    else
        state_file="$state_dir/pipeline-state.json"
    fi
    _runner_state_file="$state_file"

    # Validate --from-stage against active_stages now that we have the stage list.
    # Cycle IDs (from _TPL_CYCLES) are also valid targets: --from-stage <cycle-id>
    # skips all stages before the cycle and dispatches the cycle as the first unit.
    if [[ -n "$from_stage" ]]; then
        local _fs_valid=false _fs_s
        for _fs_s in "${active_stages[@]}"; do
            [[ "$_fs_s" == "$from_stage" ]] && { _fs_valid=true; break; }
        done
        # Also accept cycle IDs — cycles appear in _TPL_CYCLES, not _TPL_STAGES.
        if ! $_fs_valid && declare -p _TPL_CYCLES >/dev/null 2>&1; then
            local _fv_cyc
            for _fv_cyc in "${_TPL_CYCLES[@]}"; do
                [[ "$_fv_cyc" == "$from_stage" ]] && { _fs_valid=true; break; }
            done
        fi
        if ! $_fs_valid; then
            error "--from-stage '$from_stage' is not a known stage (active stages: ${active_stages[*]})"
            return 1
        fi
    fi

    # ── Resume / fresh-start policy ────────────────────────────────────────────
    if $resume_mode; then
        # Explicit --resume: check state exists and honour --force for aborted
        if [[ ! -f "$state_file" ]]; then
            error "No state file found at $state_file; cannot resume"
            return 1
        fi
        local existing_status
        existing_status="$(get_state_field "$state_file" '.status' '')"
        if [[ "$existing_status" == "aborted" ]] && ! $force; then
            error "Pipeline status is 'aborted'; use --force to resume anyway"
            return 1
        fi
        if [[ "$existing_status" == "complete" ]]; then
            warn "Pipeline status is 'complete'; starting fresh"
            resume_mode=false
        else
            # Restore run_id and issue from existing state
            _runner_run_id="$(get_state_field "$state_file" '.run_id' "$(date +%Y%m%d%H%M%S)-$$")"
            _runner_issue="$(get_state_field "$state_file" '.issue' '0')"
        fi
    elif ! $no_resume && [[ -f "$state_file" ]]; then
        # Auto-resume policy
        local recommendation
        recommendation="$(get_resume_recommendation "$state_file")"
        case "$recommendation" in
            auto_resume)
                info "Auto-resuming previous run (use --no-resume to force fresh start)"
                resume_mode=true
                _runner_run_id="$(get_state_field "$state_file" '.run_id' "$(date +%Y%m%d%H%M%S)-$$")"
                _runner_issue="$(get_state_field "$state_file" '.issue' '0')"
                ;;
            manual_resume_only)
                info "Previous run requires explicit --resume (or --force for aborted)"
                resume_mode=false
                ;;
            fresh_start|*)
                resume_mode=false
                ;;
        esac
    elif ! $no_resume && [[ -z "${ZBUILD_STATE_FILE:-}" && -L "$state_dir/latest" ]]; then
        # Auto-resume via latest symlink (per-run layout, ADR-059 §1 / #1805 DSENTR-2):
        # flat state file absent; follow latest to find the interrupted per-run state.
        # The link is resolved, and checked to stay in the root, before any read.
        local _lr_resolved_dir
        _runner_latest_run_dir_v _lr_resolved_dir "$state_dir"
        if [[ -n "$_lr_resolved_dir" ]]; then
            # Resolved path validated; read recommendation from resolved path (not symlink).
            local _lr_recommendation
            _lr_recommendation="$(get_resume_recommendation "$_lr_resolved_dir/pipeline-state.json")"
            case "$_lr_recommendation" in
                auto_resume)
                    info "Auto-resuming previous run via latest symlink (use --no-resume to force fresh start)"
                    state_dir="$_lr_resolved_dir"
                    state_file="$state_dir/pipeline-state.json"
                    _runner_state_file="$state_file"
                    resume_mode=true
                    # Sanitize run_id from state file (same as fresh-run path) to prevent
                    # path traversal via unsafe characters in report/state dir filenames.
                    local _lr_raw_run_id
                    _lr_raw_run_id="$(get_state_field "$state_file" '.run_id' "$(date +%Y%m%d%H%M%S)-$$")"
                    _runner_run_id="${_lr_raw_run_id//[^a-zA-Z0-9_.-]/}"
                    [[ -z "$_runner_run_id" ]] && _runner_run_id="$(date +%Y%m%d%H%M%S)-$$"
                    local _lr_raw_issue
                    _lr_raw_issue="$(get_state_field "$state_file" '.issue' '0')"
                    # Validate: issue number must be numeric to prevent injection into
                    # event-log key=value pairs and git branch-name construction.
                    [[ "$_lr_raw_issue" =~ ^[0-9]+$ ]] && _runner_issue="$_lr_raw_issue" || _runner_issue="0"
                    ;;
                manual_resume_only)
                    info "Previous run requires explicit --resume (or --force for aborted)"
                    resume_mode=false
                    ;;
                fresh_start|*)
                    resume_mode=false
                    ;;
            esac
        fi
    fi

    if ! $resume_mode; then
        # Guard: clear _ZBUILD_RESUME_ACTIVE so a subprocess runner that inherits a
        # stale `true` value from a parent resume run does not enter cycle-resume mode
        # on a fresh start, violating RQGUAR-1 (#1805).
        export _ZBUILD_RESUME_ACTIVE=false
        # Guard: clear _ZBUILD_FROM_STAGE_TARGET so a subprocess runner that
        # inherits it from a parent --from-stage run does not skip cycle
        # members on a fresh run (RQGUAR-1, #1805).
        export _ZBUILD_FROM_STAGE_TARGET=""
        # Sanitize ZBUILD_RUN_ID: strip characters unsafe in filenames (/, .., spaces, etc.)
        # to prevent path traversal when run_id is used in report-${run_id}.md filenames
        # AND in the per-run state dir below (#887). Generated BEFORE the re-root.
        local _raw_run_id="${ZBUILD_RUN_ID:-$(date +%Y%m%d%H%M%S)-$$}"
        _runner_run_id="${_raw_run_id//[^a-zA-Z0-9_.-]/}"
        # Fall back to generated ID if sanitization emptied the value
        [[ -z "$_runner_run_id" ]] && _runner_run_id="$(date +%Y%m%d%H%M%S)-$$"
        # #141: assigned HERE, not after init_state. The layout switch below
        # reads it to derive the run key, and it used to be set ~35 lines later
        # — so on a fresh run the switch always saw an EMPTY issue, produced an
        # empty key, and took the no-identity fallback. Every run since the
        # switch landed kept the flat shape and nothing said so
        # (`~/.zbuild/repos/` was never created). Resume paths above set it from
        # state and are unaffected.
        _runner_issue="${issue:-0}"
        # #887: default state → isolate under runs/<run_id>/ so concurrent runs
        # never share artifacts. run_id is path-sanitized above. Done before
        # init_state so the per-run state file is the one created.
        if $_state_is_default; then
            # #141 (ADR-059 §1): nest the run under its ISSUE (or goal), so
            # everything for an issue lives in one place:
            #   ~/.zbuild/repos/<owner>/<repo>/issues/<N>/runs/<run_id>/
            # A run with no identity keeps the flat shape — there is nothing to
            # nest it under. Resolved through core/state/layout.sh so the
            # reclaimers read the same definition the writer uses.
            local _rk=""
            if declare -F zbuild_run_key >/dev/null 2>&1; then
                _rk="$(zbuild_run_key "$_runner_issue" "${goal:-}" 2>/dev/null || true)"
            fi
            # An EMPTY key is a legitimate answer only for a run with neither an
            # issue nor a goal. If this run HAS an identity and the key came back
            # empty, the nesting silently degrades to the flat shape — which is
            # indistinguishable from the legitimate case and is exactly how the
            # ordering defect above survived undetected. Say so.
            if [[ -z "$_rk" ]] \
               && { [[ -n "$_runner_issue" && "$_runner_issue" != "0" ]] || [[ -n "${goal:-}" ]]; }; then
                warn "run key is empty despite issue='${_runner_issue}' goal='${goal:-}' — state will use the pre-#141 flat layout"
            fi
            if declare -F zbuild_layout_run_state_dir >/dev/null 2>&1; then
                state_dir="$(zbuild_layout_run_state_dir "$_rk" "$_runner_run_id")"
            else
                state_dir="${ZBUILD_STATE_ROOT:-$HOME/.zbuild/state}/runs/$_runner_run_id"
            fi
            mkdir -p "$state_dir"
            state_file="$state_dir/pipeline-state.json"
            _runner_state_file="$state_file"
        fi
        # --no-resume = explicit clean-slate. Rotate THIS run's own artifacts
        # (event log + locks in its state dir; may pre-exist when run_id is
        # reused) AND clear the stale shared global-default event log + lock
        # files. Ad-hoc/killed invocations leave those behind — a TERM-trap
        # deferred behind a foreground `wait` never removes the lock, so a
        # stale events.jsonl.lock could otherwise hang a later run's `flock -w`.
        # Clearing at STARTUP is the guarantee: it never depends on an
        # exit-time trap firing (#run-hygiene, #887).
        if $no_resume; then
            _runner_reset_event_artifacts "$state_dir"
            _runner_clear_stale_global_event_artifacts
        fi
        # Fresh start: clear any existing state at the (now per-run) path
        if [[ -f "$state_file" ]]; then
            rm -f "$state_file" "${state_file}.bak" "${state_file}.lock"
        fi
        # A refused state write means the ADR-006 resume contract has no origin
        # point — abort rather than run the whole pipeline in memory (#1773).
        # #1791: stamp the engine that will grade this run. ADR-023 froze it at
        # install time, so it cannot be recovered from the artifacts afterwards.
        _RUNNER_ENGINE_SHA="$(_runner_engine_sha)"
        _RUNNER_ENGINE_BRANCH="$(_runner_engine_branch)"
        if ! init_state "$state_file" "$_runner_run_id" "$_runner_issue" \
                        "$_RUNNER_ENGINE_SHA" "$_RUNNER_ENGINE_BRANCH"; then
            error "Cannot initialize pipeline state at $state_file; aborting before any stage runs"
            return 1
        fi
        # Persist goal so resume can reconstruct the correct runner args.
        # Use jq --arg to safely encode user-supplied goal (prevents JSON injection
        # from embedded quotes or other special characters in the goal string).
        if [[ -n "${goal:-}" ]]; then
            set_state_field "$state_file" '.goal' "$(jq -n --arg g "$goal" '$g')"
        fi
    fi

    _runner_ended=false
    # #525: cache the pipeline-start wall clock NOW (right after _runner_run_id
    # is established but before any plugin runs) so every pipeline.end emit
    # site — including the EXIT trap — can render a duration.
    _RUNNER_PIPELINE_START_MS="$(_runner_now_ms)"
    export ZBUILD_RUN_ID="$_runner_run_id"
    export ZBUILD_ISSUE="$_runner_issue"
    export ZBUILD_GOAL="${goal:-}"
    # ADR-052 (#1640): absolutize BEFORE anything derives a path from state_dir.
    # The runner cd's into the run's worktree further down, and a state_dir given
    # relative (an operator's `ZBUILD_STATE_DIR=state`) would silently resolve
    # against the new CWD from that point on — half the run's artifacts in one
    # place, half in another. Resolved here, once, while CWD is still the caller's.
    if [[ -n "$state_dir" && "$state_dir" != /* ]]; then
        state_dir="$(cd "$state_dir" 2>/dev/null && pwd)" || state_dir="$PWD/${state_dir#./}"
        state_file="$state_dir/$(basename "$state_file")"
        _runner_state_file="$state_file"
    fi
    # #618: child plugins need to see the resolved state_dir; without this
    # export the var is unset in plugin subshells.
    export ZBUILD_STATE_DIR="$state_dir"
    # #2252: the moment this run began. A file in a reused state dir, or in its
    # attempt archive, is THIS run's only if it is not older than this marker —
    # so a reader never mistakes an earlier run's leftover for this run's work.
    mkdir -p "$state_dir/runtime" 2>/dev/null || true
    : > "$state_dir/runtime/run-start" 2>/dev/null || true
    # #2589: a rejected-login marker belongs to the run that saw it; a resume
    # (its token since fixed) starts without it.
    rm -f "$state_dir/runtime/github-login-rejected" "$state_dir/runtime/github-login-401-seen" 2>/dev/null || true
    export ZBUILD_RUN_START_MARKER="$state_dir/runtime/run-start"
    # ADR-058 C10: one run-scoped temp root, resolved here because this is the
    # first point where state_dir is absolutized (ADR-052, just above) and the
    # same "expose to EVERY stage, one place" seam as the exports around it.
    #
    # §3's TMPDIR redirect at the dispatch seam is finer-grained and still wins
    # inside a dispatch. What this changes is the FALLBACK: every path where
    # that guard does not fire — a relative or empty state_file, an unsourceable
    # stage-scratch.sh, or engine code running between dispatches entirely — now
    # lands inside the job folder instead of /tmp. C9's measured evidence
    # (stage=intake path=/tmp/zb-route-redact-out.*) is exactly that class.
    #
    # Guarded on the directory EXISTING, which is load-bearing: a TMPDIR naming
    # a missing dir makes every mktemp in the run fail hard. zbuild_run_tmpdir
    # does the mkdir and returns nothing when there is no job folder, so the
    # unset case leaves TMPDIR exactly as the caller had it.
    _runner_run_tmp="$(zbuild_run_tmpdir 2>/dev/null || true)"
    if [[ -n "$_runner_run_tmp" && -d "$_runner_run_tmp" ]]; then
        export TMPDIR="$_runner_run_tmp"
    fi
    # ADR-043 (redaction by construction): the router self-redacts when a stage
    # did not redact itself. Expose the fixed scope-manifest path to EVERY stage
    # (one place) so route_to_model can resolve the manifest without any plugin
    # passing it. #2508: there is no per-run file list beside it — build has
    # none, and design names no files.
    export ZBUILD_SCOPE_MANIFEST="$state_dir/scope-manifest.md"
    # #887: events must follow the (possibly per-run) state dir, else two runs'
    # events interleave in one events.jsonl. event-bus.sh defaults all three
    # vars to $HOME/.zbuild/state at SOURCE time, so for the per-run default we
    # must FORCE + export them (a plain :- would keep the stale flat value).
    # An explicit state dir respects whatever events location is already set.
    if [[ -z "$_ZBUILD_EVENTS_PINNED" ]]; then
        # Operator did NOT pin events → follow the resolved state dir. This
        # covers fresh per-run (state_dir=runs/<id>) AND resume (state_dir
        # re-derived from ZBUILD_STATE_FILE's dirname), so a resumed run's
        # events stay in its per-run dir instead of leaking to the flat default.
        export ZBUILD_EVENTS_DIR="$state_dir"
        export ZBUILD_EVENTS_JSONL="$state_dir/events.jsonl"
    else
        # Operator pinned an events location → respect + export as-is.
        export ZBUILD_EVENTS_DIR ZBUILD_EVENTS_JSONL
    fi
    # #2131: the run-status comment sidecar — after the events path is fixed,
    # before the issue lock (so it never inherits the lock fd), from the target
    # repo (the runner has not entered the worktree yet). Never on a dry run.
    if [[ "$dry_run" != "true" ]]; then
        _runner_status_comment_spawn "$state_dir" "$ZBUILD_EVENTS_JSONL" "$PWD"
    fi
    # #887: latest-run pointer so `zbuild resume --latest` / `--attach` resolve
    # the most recent per-run dir without a scan. Only for the per-run default
    # (never pollute an explicit/test state dir). Atomic swap via ln -sfn.
    # #141: the prefix test was `<state_root>/runs/`, which stops matching the
    # moment a run nests under its issue — so `--resume-latest` would silently
    # stop working. Gate on "this is the default per-run dir" instead of on one
    # literal shape, and keep the symlink itself at the state root where every
    # reader already looks for it.
    if $_state_is_default; then
        ln -sfn "$state_dir" "$(zbuild_layout_state_root)/latest" 2>/dev/null || true
    fi

    # ADR-050 (amended): an earlier run's outputs are put back in their live
    # places by the hydrate stage, so there is no restored area to export — a
    # rerun of an issue continues it (ADR-068 §8).

    # #963: self-host — redirect the read-only acceptance-grammar libs that the
    # contract-reader stages (acceptance-gate, test_assessment, design) source to
    # a ONE-TIME snapshot of the TARGET working tree. This lets a dogfood of a
    # grammar-extending change read its OWN design with its OWN grammar, instead
    # of the installed (old) engine's reader mis-parsing it. Snapshotted into the
    # run's state dir so the installed engine tree stays immutable (ADR-023).
    # Non-self-host runs leave ZBUILD_CONTRACT_LIB_DIR unset → readers source from
    # the installed engine, unchanged.
    # #1783: the snapshot USED to be taken here — before the run entered its
    # worktree, from the operator's checkout, once. That is strictly too early:
    # build writes the change minutes later into a different tree, so the
    # snapshot never contained the fix and --self-host could not rescue the case
    # it was built for. Enablement and refresh now happen per dispatch, from the
    # run's own tree; see _runner_refresh_contract_snapshot.
    #
    # --self-host / ZBUILD_SELF_HOST=1 survives as the manual override, exported
    # here so the per-dispatch refresh sees it regardless of how it was given.
    if $self_host; then
        export ZBUILD_SELF_HOST=1
    fi

    # ADR-059 §4 (#1688/#1764): one run per issue, decided HERE — immediately
    # before the tree is entered, because the tree is what two runs of one issue
    # would corrupt once ADR-059 §2 re-keys it to the issue. Refusing costs a
    # run that has not started; not refusing costs a `.git/index`.
    #
    # A dead holder's lock is reaped by the acquire, so this never blocks on a
    # run that is already gone.
    # #1931: keyed on the RUN's identity, not on the issue number — a --goal run
    # has one too now, and two concurrent runs of the same goal would share a
    # tree for exactly the same reason two runs of one issue would.
    local _runner_lock_key=""
    if declare -F zbuild_run_key >/dev/null 2>&1; then
        _runner_lock_key="$(zbuild_run_key "$_runner_issue" "${goal:-}" 2>/dev/null || true)"
    fi
    if declare -F zbuild_run_cap_admit >/dev/null 2>&1; then
        if ! zbuild_run_cap_admit "$_runner_run_id" "$state_file"; then
            eb_emit_event "pipeline.refused.run_cap" \
                "run_id=$_runner_run_id" "blockers=${_ZBUILD_RUN_CAP_BLOCKERS:-unknown}" \
                2>/dev/null || true
            error "run cap reached — blockers: ${_ZBUILD_RUN_CAP_BLOCKERS:-unknown}"
            error "wait for a run to finish, or set ZBUILD_NO_RUN_CAP=1 to override (see ADR-059 §7)"
            return 1
        fi
    fi
    if [[ -n "$_runner_lock_key" ]]; then
        if ! zbuild_issue_lock_acquire "$_runner_lock_key" "$_runner_run_id" "$state_file"; then
            eb_emit_event "pipeline.refused.issue_locked" \
                "key=$_runner_lock_key" "holder=${_ZBUILD_ISSUE_LOCK_HOLDER:-unknown}" \
                2>/dev/null || true
            error "another run already holds $_runner_lock_key: ${_ZBUILD_ISSUE_LOCK_HOLDER:-unknown}"
            error "wait for it to finish, or set ZBUILD_NO_ISSUE_LOCK=1 to override (see ADR-059 §4)"
            # The exit trap that frees the cap slot is not set yet (#1932).
            zbuild_run_cap_release || true
            return 1
        fi
    fi
    # ADR-005 §1: the cross-machine claim, after the one-machine lock (which
    # refuses first) and before the tree, the branch and the first stage. The
    # run's own exit trap is set much later, so from here until then a small one
    # releases what the run holds; a signal meanwhile is held until the claim is
    # recorded, then ends the run through it.
    _RUNNER_EARLY_SIGNAL=""
    trap '_runner_early_exit_trap' EXIT
    trap '_RUNNER_EARLY_SIGNAL=1' INT TERM
    if ! zbuild_claim_acquire "${_runner_issue:-}" "$state_dir"; then
        if [[ -n "${_ZBUILD_CLAIM_REFUSED_WHY:-}" ]]; then
            # ADR-005 §5 (#2534 R4): no run holds it, but this one cannot tell.
            eb_emit_event "pipeline.refused.claimed" \
                "issue=${_runner_issue:-}" "holder=" "why=$_ZBUILD_CLAIM_REFUSED_WHY" 2>/dev/null || true
            printf 'zbuild: issue #%s: %s, so whether another run claimed it first cannot be told — the run does not start; run it again\n' \
                "${_runner_issue:-}" "$_ZBUILD_CLAIM_REFUSED_WHY" >&2
            return 1
        fi
        eb_emit_event "pipeline.refused.claimed" \
            "issue=${_runner_issue:-}" "holder=${_ZBUILD_CLAIM_THEIR_HOLDER:-unknown}" \
            2>/dev/null || true
        # printf '%s', not error(): error() echoes with -e, and the holder is
        # text another run wrote.
        printf 'zbuild: issue #%s is already claimed by another run: %s\n' \
            "${_runner_issue:-}" "${_ZBUILD_CLAIM_THEIR_HOLDER:-unknown}" >&2
        return 1
    fi
    # #2533 (ADR-005 §3, R5): a run with no status comment says its claim has no heartbeat.
    zbuild_claim_heartbeat_say "$_RUNNER_STATUS_COMMENT_PID"
    trap 'exit 1' INT TERM
    [[ -z "$_RUNNER_EARLY_SIGNAL" ]] || exit 1

    # ADR-052 (#1640): LAST thing before any stage runs. Everything above is
    # engine bookkeeping that belongs in the main checkout (state, events,
    # artifact restore, the self-host snapshot of the operator's working tree);
    # everything below is stage work, which belongs in the run's own tree.
    # #141: hand the worktree the run's IDENTITY key so one issue gets one
    # tree. Empty for a run with neither issue nor goal — the callee then keys
    # by run_id exactly as before.
    local _wt_key=""
    if declare -F zbuild_run_key >/dev/null 2>&1; then
        _wt_key="$(zbuild_run_key "$_runner_issue" "${goal:-}" 2>/dev/null || true)"
    fi
    if ! _runner_enter_worktree "$state_dir" "$_runner_run_id" "$_wt_key"; then
        zbuild_run_cap_release || true
        return 1
    fi
    # #2367: the engine sets the run's branch and starting commit, before any
    # stage (hydrate included) runs.
    if ! zbuild_run_branch_setup "$state_dir" "$_runner_issue" "${goal:-}" "$(template_branch)"; then
        # A remote that is not responding is an outage: the run can be resumed.
        if [[ -n "$ZBUILD_RUN_BRANCH_FETCH_FAILED" ]]; then
            error "could not fetch the run's branch '$ZBUILD_RUN_BRANCH_FETCH_FAILED' — the git remote is not responding"
            _set_pipeline_status "$state_file" "interrupted" 2>/dev/null || true
        else
            error "could not set up the run's branch (see above)"
            _set_pipeline_status "$state_file" "failed" 2>/dev/null || true
        fi
        zbuild_run_cap_release || true
        return 1
    fi

    # Mark pipeline as in_progress
    _set_pipeline_status "$state_file" "in_progress"

    # Write user-provided scope paths to scope-override.md in '+ <path>' format.
    # After the intake stage completes, these entries are appended to scope-manifest.md
    # so intake's platform detection is preserved alongside the operator override.
    if [[ -n "${ZBUILD_SCOPE_PATHS:-}" ]]; then
        write_scope_override "$state_dir" "$_runner_run_id"
        info "Scope override paths written to $state_dir/scope-override.md"
    fi

    # #612: SIGINT marker — set by the INT trap so the EXIT trap can record
    # `pipeline.aborted reason=sigint` durably (the trap itself runs in the
    # signal handler context; we centralize the state/event writes in EXIT).
    # Wave 15-F (#686): _RUNNER_ABORT_REASON records which signal fired
    # (sigint|sigterm) so the EXIT trap can emit reason=sigint vs reason=sigterm.
    # _RUNNER_SIGINT_RECEIVED is preserved (set on either signal) for backward
    # compatibility with any consumer keying off the legacy marker.
    _RUNNER_SIGINT_RECEIVED=0
    _RUNNER_ABORT_REASON=""

    # Wave 15-H (#688): flag-gated bash job-control + process-group signal
    # forwarding. Default OFF — flag-off behavior is byte-identical to today.
    # When ZBUILD_RUNNER_JOB_CONTROL=1:
    #   - `set -m` enables job control so every backgrounded child gets its
    #     own PGID equal to its PID;
    #   - the SIGINT/TERM trap walks `jobs -p` and TERM-then-KILL's each
    #     PGID, reaping whole subtrees (not just direct PIDs).
    # This is belt-and-suspenders to the existing per-site kills:
    #   - Wave 8 (#612) per-PID kill in the build plugin,
    #   - Wave 15-G (#687) PG-kill in the router around `setsid -w` claude.
    # Both stay as fallback; Wave 15-H adds wider coverage for any future
    # backgrounded children of the runner shell. Safety considerations:
    #   - `jobs -p` is empty when no backgrounded children exist → trap loop
    #     is a safe no-op (no spurious kills).
    #   - `set -m` makes bash auto-disown completed children; the existing
    #     synchronous foreground dispatch path (plugin_hook_call subshells)
    #     is unaffected because `wait` semantics on direct foreground
    #     children are preserved.
    #   - The runner's own PGID becomes its session leader's PGID; the
    #     test harness's kernel-pgrp delivery still reaches it.
    if [[ "${ZBUILD_RUNNER_JOB_CONTROL:-0}" == "1" ]]; then
        set -m
    fi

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
    # is the coupling ADR-047 forbids, and a silent no-op is how #1878's sibling
    # mechanism went uninvoked without anything noticing. The list now comes
    # from the template's `always_run:`, resolved by role through the same
    # `resolve_plugin_for_role` seam every dispatch strategy uses.
    #
    # Scope stays pinned to `release` for the teardown role: free live resources
    # and delete NOTHING, so a failed run keeps all of its evidence on disk.
    # `purge` is operator-only and unreachable from any run path.
    _runner_dispatch_always_run() {
        [[ -n "${_runner_state_file:-}" && -f "${_runner_state_file}" ]] || return 0
        [[ "${#_TPL_ALWAYS_RUN[@]}" -gt 0 ]] || return 0
        # #2607 (ADR-064 §4): an end-of-run step is no stage of the run. With
        # the last stage's step number still set, the status comment took it
        # for that stage starting again, and the stage's row lost its end.
        unset ZBUILD_STAGE_IO_SEQ_LABEL
        local plugins_root="${ZBUILD_PLUGINS_ROOT:-$_ZBUILD_ROOT/plugins}"
        local _ar_stage _ar_safe _ar_role _ar_to _ar_dir _ar_guard
        for _ar_stage in "${_TPL_ALWAYS_RUN[@]}"; do
            _ar_safe="${_ar_stage//-/_}"
            # Per-stage, not global: the trap can be reached more than once, and
            # there is now more than one always-run stage to keep track of.
            _ar_guard="_RUNNER_AR_DISPATCHED_${_ar_safe}"
            [[ "${!_ar_guard:-0}" == "1" ]] && continue
            printf -v "$_ar_guard" '%s' 1

            local _ar_roles_var="_TPL_STAGE_ROLES_${_ar_safe}"
            _ar_role="${!_ar_roles_var:-}"
            [[ -n "$_ar_role" ]] || continue
            # roles: is a list; an always-run stage takes the first.
            _ar_role="${_ar_role%%,*}"

            _ar_dir="$(resolve_plugin_for_role "$_ar_role" "" "$plugins_root" 2>/dev/null || true)"
            if [[ -z "$_ar_dir" || ! -d "$_ar_dir" ]]; then
                # LOUD, unlike the old `[[ -d ... ]] || return 0`. An always-run
                # stage that cannot be resolved has not run, and the operator
                # needs to know that rather than infer it from a missing effect.
                eb_emit_event "stage.always_run.unresolved" "stage=$_ar_stage" "role=$_ar_role" 2>/dev/null || true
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
            # group too, so cancelling it leaves no `sleep` behind. (#1801)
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
                ( set +m; sleep "$_ar_to"; zbuild_pg_kill "$_ar_pid" ) &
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
        # ADR-054 §11 (#1944): disarm the watchdog before dispatching always-run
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
        # ADR-054 §11 (#1944): capture the abort word BEFORE disarming the
        # sentinel — _zbuild_disarm_abort_sentinel clears both _ZB_ABORT_REASON
        # and the sentinel file. _RUNNER_ABORT_REASON is set by _runner_signal_trap
        # using first-wins semantics: if the watchdog wrote `timed_out` before the
        # signal fired, _runner_signal_trap's _zbuild_arm_abort_sentinel call saw it
        # and set _RUNNER_ABORT_REASON="timed_out". This survives the disarm.
        local _at_abort_word; _at_abort_word="${_RUNNER_ABORT_REASON:-}"
        # ADR-025 (Wave 15-B #684): the sentinel must be cleared on EVERY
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
    # #612 / Wave 15-F (#686): INT/TERM trap — flag the signal cause then
    # exit. Setting the marker + reason before exit lets the EXIT trap emit
    # `pipeline.aborted reason=<sigint|sigterm>`; `exit 1` triggers
    # _runner_abort_trap (EXIT) which writes state + events. The signal is in
    # that reason, not in the exit status (#1850, ADR-054 §4 — it was 130/143).
    # ADR-025 (Wave 15-B #684): record the abort word in the cross-subshell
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
                ( sleep 1
                  local _pg
                  for _pg in $_pgids_snapshot; do
                      kill -KILL -- "-$_pg" 2>/dev/null || true
                  done
                ) &
                disown $! 2>/dev/null || true
            fi
        fi
        # ADR-054 §11 (#1944): read back the ACTUAL abort reason after arming —
        # if the watchdog wrote `timed_out` before this signal fired, first-wins
        # preserves it; _RUNNER_ABORT_REASON must carry that, not the signal word.
        _RUNNER_ABORT_REASON="$(_zbuild_abort_reason)"
        # Not a clean 0: the parent sees the run failed; why is in the events.
        exit 1
    }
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
    local _DETECTED_PLATFORMS=()
    while IFS= read -r p; do
        [[ -n "$p" ]] && _DETECTED_PLATFORMS+=("$p")
    done < <(detect_platforms "$PWD" "$state_dir" 2>/dev/null)
    [[ ${#_DETECTED_PLATFORMS[@]} -eq 0 ]] && _DETECTED_PLATFORMS=("generic")

    if $resume_mode; then
        # ADR-025 (Wave 15-E #685): defensive sentinel cleanup at resume entry.
        # The normal SIGINT path's EXIT trap already disarms the sentinel
        # in `_runner_abort_trap`, but a hard kill (-9), host crash, or any
        # path that skipped the EXIT trap can leave a stale .abort.signal.
        # Without this disarm the first `_zbuild_check_abort` pre-flight in
        # the dispatch loop would observe the stale sentinel and abort the
        # resumed run immediately. Resume must always start from a clean
        # signal channel.
        _zbuild_disarm_abort_sentinel
        # ADR-006 §3.6 (#1805): restore completed-stage artifacts from the git
        # state branch before the dispatch loop, so complete stages have their
        # primary artifacts available. A still-absent artifact causes exit 1 at
        # the dispatch loop's stale-artifact check.
        _runner_resume_rehydrate "$_runner_issue" "$state_dir"
        # ADR-006 §3.6 (#1805): signal to cycle orchestrators that this is a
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
        local _eng_sha="${_RUNNER_ENGINE_SHA:-$(_runner_engine_sha)}"
        local _eng_br="${_RUNNER_ENGINE_BRANCH:-$(_runner_engine_branch)}"
        eb_emit_event "pipeline.start" "run_id=$_runner_run_id" "issue=$_runner_issue" \
            "engine_sha=$_eng_sha" "engine_branch=$_eng_br"
        info "Pipeline started — run_id=$_runner_run_id issue=${issue:-} goal=${goal:-} template=$template engine=${_eng_sha:0:7}(${_eng_br})"
    fi

    # ── ADR-054 §11 (#1944): arm the run-level watchdog ─────────────────────
    # The watchdog is a background subshell that sleeps for the resolved limit,
    # then writes `timed_out` to the abort sentinel and sends SIGTERM to the
    # runner and every process the runner started. The EXIT trap kills the
    # watchdog on clean exit.
    #
    # #2563 (ADR-054 §11): never the runner's process group. When the runner is
    # not a group leader, that group holds whatever started it — a `timeout`
    # wrapper, a CI step's shell — and a TERM to it ended the caller (Ubuntu
    # 26.04's `timeout` dies on it, 143) or the caller's whole test.
    # First-wins: the sentinel write happens BEFORE the signal, so if the
    # runner's SIGTERM trap calls _zbuild_arm_abort_sentinel "sigterm", ADR-025
    # first-wins preserves `timed_out` over that later write.
    local _RUNNER_SELF_PID="$$"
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
        sleep "$_wdg_lim" || exit 0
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
        sleep 10 || exit 0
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
    local skip_until_stage=""
    [[ -n "$from_stage" ]] && skip_until_stage="$from_stage"

    # ADR-006 §3.6 (#1805): when --from-stage is active, verify every stage
    # before the target has a restorable artifact before the dispatch loop runs.
    if [[ -n "$from_stage" ]]; then
        if ! _runner_from_stage_preflight "$_runner_issue" "active_stages" "$from_stage" "$state_dir" "$plugins_root"; then
            return 1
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
    local _template_has_cycle=0 _u
    if [[ ${#_TPL_DISPATCH_UNITS[@]} -gt 0 ]]; then
        for _u in "${_TPL_DISPATCH_UNITS[@]}"; do
            [[ "$_u" == cycle:* ]] && _template_has_cycle=1 && break
        done
    fi
    local _cycles_enabled_raw="${ZBUILD_CYCLES_ENABLED:-}"
    local _has_cycle_unit=0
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

    # ADR-039 (#1131): a parallel group is a first-class dispatch unit — it is
    # NOT behind ZBUILD_CYCLES_ENABLED (that flag gates cycle convergence only).
    # Detect any parallel:<gid> unit so the cycle-aware dispatch loop runs even
    # for a template that has parallel groups but no cycles.
    local _template_has_parallel=0 _pu
    if [[ ${#_TPL_DISPATCH_UNITS[@]} -gt 0 ]]; then
        for _pu in "${_TPL_DISPATCH_UNITS[@]}"; do
            [[ "$_pu" == parallel:* ]] && _template_has_parallel=1 && break
        done
    fi
    # issue #1295 (ADR-047 §2): likewise detect map:<gid> units.
    local _template_has_map=0
    if [[ ${#_TPL_DISPATCH_UNITS[@]} -gt 0 ]]; then
        for _pu in "${_TPL_DISPATCH_UNITS[@]}"; do
            [[ "$_pu" == map:* ]] && _template_has_map=1 && break
        done
    fi
    # Enter the dispatch-unit loop when cycles are active OR the template has a
    # parallel group with no cycles. When cycles exist but are env-disabled, the
    # legacy linear path stays authoritative (parallel members then degrade to
    # sequential dispatch there) so the cycle env-override is never weakened.
    local _run_dispatch_units=0
    if [[ $_has_cycle_unit -eq 1 ]]; then
        _run_dispatch_units=1
    elif [[ $_template_has_parallel -eq 1 && $_template_has_cycle -eq 0 ]]; then
        _run_dispatch_units=1
    elif [[ $_template_has_map -eq 1 && $_template_has_cycle -eq 0 ]]; then
        _run_dispatch_units=1
    fi

    # ─── _runner_note_unavailable_abort <state_dir> <manifest> <stage> <rc> ──
    # Records WHY the run is about to abort on `unavailable` so the abort can
    # name it (#2111): llm_rate_limited when the router saw a 429 (marker) or the
    # stage said so, else llm_unavailable; the detail is the reset text the
    # router surfaced. #2582 (ADR-054 §6): those words only when a model call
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
    # The run ends on a recorded abort (ADR-025); the word says how — it used to
    # be rc 6, 9, 10, 130 or 143, each read by its own copy of this block.
    # <unit> names where, as the event key: cycle=<id> | stage=<id> | parallel=<id>.
    #   llm_unavailable | llm_rate_limited | scope_too_large | stage_stopped:*
    #     → status aborted: something outside the work stopped it; resumable
    #     (ADR-050). stage_stopped (#2582): a stage, no model, said so.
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
                # ADR-054 §11 (#1944): run-level wall-clock limit exceeded.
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
                # "was this Ctrl-C / kill / an abort_when?" from the reason.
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


    # cycle_dispatch_stage hook — F1 uses the same per-stage path that the
    # legacy stage loop uses. Returns the stage's rc; the orchestrator owns the
    # iteration semantics. Sets _CYCLE_DISPATCH_VERDICT / _CYCLE_DISPATCH_STATUS
    # so the orchestrator can score until/plateau/divergence.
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
        # ADR-042: resolve role-then-id (uniform with leaf + parallel paths) so a
        # role-bound cycle member whose plugin id ≠ stage name resolves correctly.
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
        _cd_manifest="$_cd_plugin_dir/manifest.yaml"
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
        # verdict (e.g. "approve", "request_changes", "block") consumed by the
        # cycle orchestrator's exit_when / abort_when / until predicates which
        # compare against the RAW template-declared value. Without this
        # separate channel, exit_when on review.verdict==approve never matches
        # (the classifier collapses approve→pass) and build_review_cycle runs to
        # max_iterations instead of converging cleanly (dogfood
        # 20260605055348-2232 symptom: pipeline ran ~10m, review approved,
        # then external interruption — but the cycle was structurally
        # unconvergeable regardless of the interrupt). Diagnostic events
        # (stage.verdict.missing, pipeline.indicator.unknown_verdict) are
        # emitted by the CLASSIFIED runner_read_stage_verdict call above —
        # the raw call here is side-effect-free and won't duplicate them.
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

    # ADR-039 (#1131): parallel-group member dispatch hook. Mirrors
    # cycle_dispatch_stage's plugin invocation + verdict readback, but publishes
    # the _PARALLEL_DISPATCH_* channel so it can run concurrently in a member
    # subshell without racing the cycle channel. The member subshell reads these
    # globals (they are subshell-local copies — no cross-member contention) and
    # writes its private per-slot sidecars; the parent never reads this channel.
    parallel_dispatch_stage() {
        local _pd_stage="$1" _pd_state="$2"
        _PARALLEL_DISPATCH_VERDICT=""
        _PARALLEL_DISPATCH_VERDICT_RAW=""
        _PARALLEL_DISPATCH_STATUS=""
        _PARALLEL_DISPATCH_REASON=""
        local _pd_plugin_dir _pd_rc=0
        # ADR-042: resolve role-then-id (uniform with leaf + cycle paths) so a
        # role-bound parallel member whose plugin id ≠ stage name resolves (e.g.
        # every lens-* member binds role review_lens → plugins/agent/review-lens).
        _pd_plugin_dir="$(resolve_stage_plugin "$_pd_stage" "$plugins_root" 2>/dev/null || true)"
        if [[ -z "$_pd_plugin_dir" ]]; then
            _PARALLEL_DISPATCH_VERDICT="error"
            _PARALLEL_DISPATCH_VERDICT_RAW="error"
            _PARALLEL_DISPATCH_STATUS="failed"
            return 1
        fi
        # #1823: same pre-dispatch clear as the cycle path. Review finding — the
        # marker helper's contract says "MUST run before every dispatch" and this
        # boundary was not honouring it, so a parallel member inherited whatever
        # marker an earlier stage left; `throttled` retries, so one rate limit
        # could make an unrelated member's failure look retryable.
        #
        # Safe to clear concurrently because the marker path is keyed on
        # ZBUILD_CURRENT_STAGE, which the parallel orchestrator exports per
        # member. With one shared filename this clear would race — a member
        # could wipe a live sibling's marker.
        _router_clear_throttle_marker
        # #2265: restore the caller's errexit (see cycle_dispatch_stage).
        local _pd_had_e=0; case $- in *e*) _pd_had_e=1 ;; esac
        # ADR-025 pre-flight: a member that starts after an abort is recorded
        # does not make its model call (#1850 review).
        if ! _zbuild_check_abort; then
            _PARALLEL_DISPATCH_STATUS="failed"
            return 1
        fi
        set +e; plugin_hook_call "$_pd_plugin_dir" run "$_pd_stage" "$_pd_state"; _pd_rc=$?
        [[ $_pd_had_e -eq 1 ]] && set -e
        local _pd_manifest="$_pd_plugin_dir/manifest.yaml"
        # CLASSIFIED verdict (pass|warn|fail|…) — authoritative for the
        # .stage_verdicts contract + indicator glyph, recorded by the parent.
        # The readers run in this shell and share one parse of the result
        # (ADR-065 §5, round 9).
        runner_read_stage_verdict_v _PARALLEL_DISPATCH_VERDICT "$state_dir" "$_pd_manifest" "$_pd_stage" "$_pd_rc" 2>/dev/null \
            || _PARALLEL_DISPATCH_VERDICT="missing"
        # RAW verdict computed for the future aggregator (ADR-039 §4 group-verdict
        # collapse, a later issue); kept on its own channel so the predicate path
        # can consume the template-declared value verbatim, mirroring the cycle.
        runner_read_stage_verdict_raw_v _PARALLEL_DISPATCH_VERDICT_RAW "$state_dir" "$_pd_manifest" "$_pd_stage" "$_pd_rc" 2>/dev/null \
            || _PARALLEL_DISPATCH_VERDICT_RAW="missing"
        [[ -z "$_PARALLEL_DISPATCH_VERDICT_RAW" ]] && _PARALLEL_DISPATCH_VERDICT_RAW="missing"
        runner_read_stage_reason_v _PARALLEL_DISPATCH_REASON "$state_dir" "$_pd_manifest" "$_pd_stage" "$_pd_rc" 2>/dev/null \
            || _PARALLEL_DISPATCH_REASON=""
        # #2189: the same report record the cycle boundary keeps.
        local _pd_report
        runner_read_stage_report_v _pd_report "$state_dir" "$_pd_manifest" "$_pd_stage" "$_pd_rc" 2>/dev/null || _pd_report='{}'
        _runner_record_report "$state_dir" "$_pd_stage" "$_pd_report"
        if [[ $_pd_rc -eq 0 ]]; then
            _PARALLEL_DISPATCH_STATUS="complete"
        else
            _PARALLEL_DISPATCH_STATUS="failed"
        fi
        # #1823 (ADR-054 §4b): the same v2 gate the cycle boundary applies. Both
        # are stage-dispatch boundaries, and a contract that held at one of them
        # would mean a v2 stage's rc depended on which kind of group it happened
        # to be composed into. Review flagged the asymmetry as "presumably
        # deferred"; it was not deferred, it was the rule applied to one of two
        # call sites — the same gap as the throttle-marker clear on this very
        # function.
        #
        # This channel carries no disposition yet (ADR-039 §4 owns the parallel
        # group-verdict collapse), so nothing here reads the word a v2 stage
        # declared.
        #
        # #2439 (ADR-054 §6a): a member whose outcome says retry was already run
        # again inside plugin_hook_call, like every other stage.
        #
        # The narrowing below is still correct: every stage speaks v2 (#1850), so
        # it HAS somewhere else to say what its rc was carrying.
        dispatch_rc_narrow_v _pd_rc "$_pd_rc"
        return $_pd_rc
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

    # Issue OUT (ADR-039): per-member completion render hook — the parallel
    # sibling of cycle_iter_complete_hook. parallel-orchestrator.sh calls it (when
    # declared) once per member in the parent post-join loop (declaration order,
    # parent-serial → no subshell stdout interleave). Members are file-only (io:
    # [file]), so instead of streaming raw JSON each lens prints ONE
    # human-readable line. Resolves the shared artifact dir from main()'s
    # state_dir (dynamic scope at the orchestrator call site).
    parallel_member_complete_hook() {
        local _h_group="$1" _h_member="$2" _h_slot="$3" \
              _h_rc="$4" _h_verdict="$5" _h_status="$6"
        render_parallel_member_line "$_h_member" "${state_dir}/artifacts" \
            "$_h_rc" "$_h_verdict" "$_h_status"
    }
    parallel_group_complete_hook() {
        local _h_group="$1" _h_count="$2" _h_fail="$3"
        _render_parallel_group_complete "$_h_group" "$_h_count" "$_h_fail"
    }

    if [[ $_run_dispatch_units -eq 1 ]]; then
        local _unit _rc=0
        # #527: track non-zero cycle terminations across the dispatch loop so the
        # final pipeline_status write below reflects unconverged outcomes as
        # `failed` instead of silently overwriting them with `complete`.
        # rc∈{1,2,3} (max_iter/plateau/divergence) → cycle continued to review;
        # ADR-019 fail-closed coercion (#485) must remain authoritative, but the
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
        for (( _ui = 0; _ui < ${#_TPL_DISPATCH_UNITS[@]}; _ui++ )); do
            _unit="${_TPL_DISPATCH_UNITS[_ui]}"
            _runner_cardinal=$(( _runner_cardinal + 1 ))
            # #2611 (ADR-068 §3): a unit runs only when the stages it requires
            # passed; a unit a later one requires that did not pass ends the run
            # now, naming the later one — not after every unit between has run.
            local _rq_held=""
            if ! stage_requires_ahead "$state_file" "$_ui"; then _rq_held="$_STAGE_REQUIRES_HELD"
            elif ! stage_requires_gate "$state_file" "${_unit#*:}"; then _rq_held="${_unit#*:}"; fi
            if [[ -n "$_rq_held" ]]; then
                _set_pipeline_status "$state_file" "failed"
                _update_stage_status "$state_file" "$_rq_held" "failed"
                _runner_stage_stop_word_v _RUNNER_END_REASON "$_rq_held" \
                    "it requires ${_STAGE_REQUIRES_UNMET// /, } to pass, and it did not"
                eb_emit_event "pipeline.end" "status=failed" "stage=$_rq_held" "reason=$_RUNNER_END_REASON" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue" || true
                _render_pipeline_end "failed" "$_rq_held"
                _runner_ended=true
                error "Stage $_rq_held requires ${_STAGE_REQUIRES_UNMET// /, } to pass — the run stops here"
                return 1
            fi
            case "$_unit" in
                cycle:*)
                    local _cyc_id="${_unit#cycle:}"
                    # ADR-006 §3.6 / #1805 (SPEC-1/SPEC-3): resume / from-stage
                    # guards for the cycle dispatch unit, mirroring the stage:*
                    # arm above. A complete cycle is skipped on resume; a cycle
                    # that is not the from-stage target is skipped until the
                    # target is reached.
                    if $resume_mode && [[ -z "$skip_until_stage" ]]; then
                        local _du_cyc_status
                        # Read by the id as written (_update_stage_status), as
                        # the linear loop reads a stage's.
                        _du_cyc_status="$(get_state_field "$state_file" \
                            ".stage_statuses[\"$_cyc_id\"]" '' 2>/dev/null || true)"
                        if [[ "$_du_cyc_status" == "complete" ]]; then
                            # DSRHYD-2 / fail-closed (#1805): verify each cycle member's
                            # primary artifact is present after rehydration. Absent →
                            # exit 1, mirroring the stage:* arm's stale-artifact check.
                            local _dc_safe="${_cyc_id//-/_}"
                            local _dc_stages_var="_TPL_CYCLE_STAGES_${_dc_safe}"
                            local _dc_csv="${!_dc_stages_var:-}"
                            # Red-team-3: empty stage list means misconfigured cycle; fail
                            # closed since we cannot verify any member artifact.
                            if [[ -z "$_dc_csv" ]]; then
                                echo "error: resume: cycle '$_cyc_id' is marked complete but its stage list is empty — cannot verify artifacts; aborting" >&2
                                return 1
                            fi
                            local _dc_m _dc_plugin_dir _dc_manifest \
                                  _dc_prim _dc_resolved
                            IFS=',' read -ra _dc_members <<< "$_dc_csv"
                            for _dc_m in "${_dc_members[@]}"; do
                                [[ -z "$_dc_m" ]] && continue
                                _dc_plugin_dir=""; _dc_manifest=""; _dc_prim=""; _dc_resolved=""
                                _dc_plugin_dir="$(_find_plugin_for_stage \
                                    "$_dc_m" "$plugins_root" 2>/dev/null || true)"
                                [[ -z "$_dc_plugin_dir" ]] && continue
                                _dc_manifest="$_dc_plugin_dir/manifest.yaml"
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
                                    return 1
                                fi
                            done
                            info "Skipping already-complete cycle: $_cyc_id"
                            continue
                        fi
                    fi
                    if [[ -n "$skip_until_stage" ]]; then
                        if [[ "$_cyc_id" != "$skip_until_stage" ]] \
                           && ! _cycle_holds_stage "$_cyc_id" "$skip_until_stage"; then
                            info "Skipping cycle: $_cyc_id (awaiting $skip_until_stage)"
                            continue
                        fi
                        # #1805 (ADR-021): this cycle is <s> or holds it. The
                        # orchestrator starts there; everything after it runs,
                        # so the resume skip guard is off too (DSFSTG-3).
                        export _ZBUILD_FROM_STAGE_TARGET="$skip_until_stage"
                        skip_until_stage=""; resume_mode=false
                    fi
                    # #524: replace bare `info` with operator-visible cycle
                    # entry banner (heavy ═ + ▸ Entering + DIM trailer).
                    local _cyc_stages_csv=""
                    local _cyc_safe="${_cyc_id//-/_}"
                    local _cyc_stages_var="_TPL_CYCLE_STAGES_${_cyc_safe}"
                    local _cyc_max_var="_TPL_CYCLE_MAX_${_cyc_safe}"
                    _cyc_stages_csv="${!_cyc_stages_var:-}"
                    local _cyc_max="${!_cyc_max_var:-?}"
                    # #831: pass the optional operator-facing description so
                    # the banner can include it (renderer no-op when empty).
                    local _cyc_desc_var="_TPL_CYCLE_DESCRIPTION_${_cyc_safe}"
                    local _cyc_desc="${!_cyc_desc_var:-}"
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
                    local _cyc_outcome="${_CYCLE_LAST_OUTCOME:-}"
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
                    # unconverged → CONTINUE; review gate runs;
                    #               mark _RUNNER_CYCLE_UNCONVERGED=1 (max_iterations,
                    #               plateau, divergence). `on_max: halt` stops (#2241).
                    # interrupted → HALT; status=interrupted. Config invalid, blocked
                    #               (#528: upstream input structurally broken, review
                    #               does NOT run).
                    # failed      → HALT; status=failed. ADR-013: a blocking member
                    #               failed, or the loop ran out with tests failing.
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
                        return 1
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
                        return 1
                    fi
                    if [[ "$_cyc_outcome" == "unconverged" ]]; then
                        _RUNNER_CYCLE_UNCONVERGED=1
                        _RUNNER_CYCLE_UNCONVERGED_REASON="$_CYCLE_LAST_TERMINATED_REASON"
                        _RUNNER_CYCLE_UNCONVERGED_ID="$_cyc_id"
                        # #796 / ADR-021 v3 R1: capture on_max value for the
                        # final-status aggregator. _TPL_CYCLE_ON_MAX_<id> is
                        # populated by the template parser.
                        local _on_max_var="_TPL_CYCLE_ON_MAX_${_cyc_id//-/_}"
                        _RUNNER_CYCLE_UNCONVERGED_ON_MAX="${!_on_max_var:-abort}"
                        # Propagate the cycle's unconverged signal as the until-stage
                        # failure (typically `test`) so review's `_review_derive_test_status`
                        # sees an unambiguous failure. Without this, review's #485
                        # coercion may default to "unknown" depending on whether the
                        # test plugin wrote test-results.json before the cycle bailed.
                        # ADR-021 amendment (#527): runner sets stage_statuses[<until>]=failed
                        # so review's ADR-019 fail-closed gate has a clean signal.
                        local _until_stage_var="_TPL_CYCLE_UNTIL_STAGE_${_cyc_id//-/_}"
                        local _until_stage="${!_until_stage_var:-test}"
                        # #766: _update_stage_status may fail when the until-stage
                        # isn't yet in stage_statuses (e.g., it's a cycle member).
                        # Best-effort; the cycle.unconverged event below is the
                        # durable signal.
                        _update_stage_status "$state_file" "$_until_stage" "failed" || true
                        eb_emit_event "cycle.unconverged" \
                            "cycle_id=$_cyc_id" \
                            "iter=${_CYCLE_LAST_ITERATIONS:-0}" \
                            "reason=$_CYCLE_LAST_TERMINATED_REASON" \
                            "run_id=$_runner_run_id" "issue=$_runner_issue" \
                            2>/dev/null || true
                        # #938: gate the message on on_max so it matches the
                        # status _runner_compute_final_status computes (continue
                        # + downstream approve → complete, not failed).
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
                                return 1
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
                    ;;
                parallel:*)
                    # ADR-039 (#1131): a parallel stage group occupies ONE
                    # cardinal slot (like a cycle). Render the entry banner,
                    # publish the cardinal as ZBUILD_SEQ_PREFIX so members render
                    # `<cardinal>.<slot>` seq labels, then dispatch the group.
                    local _pg_id="${_unit#parallel:}"
                    local _pg_safe="${_pg_id//-/_}"
                    local _pg_flow_var="_TPL_PARALLEL_FLOW_${_pg_safe}"
                    local _pg_flow_csv="${!_pg_flow_var:-}"
                    local _pg_max_var="_TPL_PARALLEL_MAX_${_pg_safe}"
                    local _pg_max="${!_pg_max_var:-auto}"
                    eb_emit_event "stage.start" "stage=$_pg_id" \
                        || { _r=$?; warn "eb_emit_event stage.start failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
                    _RUNNER_STAGE_START_MS[$_pg_id]="$(_runner_now_ms)"
                    export ZBUILD_CURRENT_STAGE="$_pg_id"
                    _render_parallel_entry "$_pg_id" "$_pg_max" "$_pg_flow_csv"
                    export ZBUILD_SEQ_PREFIX="$_runner_cardinal"
                    # `&& _rc=0 || _rc=$?` captures the rc without tripping set -e.
                    parallel_group_run "$_pg_id" "$state_dir" "$state_file" && _rc=0 || _rc=$?
                    unset ZBUILD_SEQ_PREFIX
                    _runner_rearm_traps
                    # A signal mid-group: the group recorded the abort word and
                    # returned 1 (#1850 — it used to be 130/143).
                    if ! _zbuild_propagate_abort "$_rc"; then
                        _runner_end_on_abort "$state_file" "parallel=$_pg_id" || true
                        unset ZBUILD_CURRENT_STAGE
                        return 1
                    fi
                    if [[ $_rc -ne 0 ]]; then
                        # on_member_error=collect and a member failed, or a
                        # config error → halt the pipeline as failed.
                        _set_pipeline_status "$state_file" "failed"
                        eb_emit_event "pipeline.end" "status=failed" "parallel=$_pg_id" \
                            "run_id=$_runner_run_id" "issue=$_runner_issue"
                        _render_pipeline_end "failed"
                        _runner_ended=true
                        unset ZBUILD_CURRENT_STAGE
                        error "Parallel group $_pg_id failed (rc=$_rc)"
                        return 1
                    fi
                    _update_stage_status "$state_file" "$_pg_id" "complete"
                    _zbuild_state_set_stage_verdict "$state_file" "$_pg_id" "pass"
                    eb_emit_event "stage.complete" "stage=$_pg_id" "verdict=pass" \
                        || { _r=$?; warn "eb_emit_event stage.complete failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
                    # #1878: a parallel group is a stage boundary like any other.
                    _runner_snapshot_artifacts "$state_dir" "$_pg_id"
                    unset ZBUILD_CURRENT_STAGE
                    ;;
                map:*)
                    # issue #1295 (ADR-047 §2): a map group occupies ONE cardinal
                    # slot; map_group_run dispatches its elements.
                    local _mg_id="${_unit#map:}"
                    local _mg_safe="${_mg_id//-/_}"
                    local _mg_elems_var="_TPL_MAP_ELEMENTS_${_mg_safe}"
                    local _mg_elems_csv="${!_mg_elems_var:-}"
                    local _mg_max_var="_TPL_MAP_MAX_${_mg_safe}"
                    local _mg_max="${!_mg_max_var:-auto}"
                    eb_emit_event "stage.start" "stage=$_mg_id" \
                        || { _r=$?; warn "eb_emit_event stage.start failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
                    _RUNNER_STAGE_START_MS[$_mg_id]="$(_runner_now_ms)"
                    export ZBUILD_CURRENT_STAGE="$_mg_id"
                    _render_parallel_entry "$_mg_id" "$_mg_max" "$_mg_elems_csv"
                    # The group's row is its cardinal; each member's is
                    # <cardinal>.<n> (ADR-064 §4).
                    export ZBUILD_SEQ_PREFIX="$_runner_cardinal"
                    ZBUILD_STAGE_IO_SEQ_LABEL="$_runner_cardinal" \
                        eb_emit_event "parallel.group.start" "group=$_mg_id" 2>/dev/null || true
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
                        eb_emit_event "parallel.group.complete" "group=$_mg_id" \
                        "verdict=$(_map_group_verdict)" \
                        2>/dev/null || true
                    # #1850: an empty dimension returns 0 (outcome `empty`).
                    if [[ $_rc -ne 0 ]]; then
                        _set_pipeline_status "$state_file" "failed"
                        eb_emit_event "pipeline.end" "status=failed" "map=$_mg_id" \
                            "run_id=$_runner_run_id" "issue=$_runner_issue"
                        _render_pipeline_end "failed"
                        _runner_ended=true
                        unset ZBUILD_CURRENT_STAGE
                        error "map group '$_mg_id' failed (${_ZB_MAP_ERROR:-${_ZB_STRATEGY_OUTCOME:-failed}})"
                        return 1
                    fi
                    # #1753, #2611 (ADR-054 §4): a group a member of which did not
                    # pass ends the run here, as a failed leaf does — unless the
                    # template marks it `blocking: false` (ADR-013).
                    if [[ -n "${_ZB_MAP_NOT_PASSED:-}" && "$(template_stage_blocking "$_mg_id" 2>/dev/null)" != "false" ]]; then
                        _set_pipeline_status "$state_file" "failed"
                        _update_stage_status "$state_file" "$_mg_id" "failed"
                        _zbuild_state_set_stage_verdict "$state_file" "$_mg_id" "failed"
                        _runner_stage_stop_word_v _RUNNER_END_REASON "$_mg_id" "$_ZB_MAP_NOT_PASSED"
                        eb_emit_event "pipeline.end" "status=failed" "map=$_mg_id" "reason=$_RUNNER_END_REASON" \
                            "run_id=$_runner_run_id" "issue=$_runner_issue" || true
                        _render_pipeline_end "failed"
                        _runner_ended=true
                        unset ZBUILD_CURRENT_STAGE
                        error "map group '$_mg_id': run stopped — ${_ZB_MAP_NOT_PASSED:-a member did not pass}"
                        return 1
                    fi
                    _update_stage_status "$state_file" "$_mg_id" "complete"
                    _zbuild_state_set_stage_verdict "$state_file" "$_mg_id" "pass"
                    eb_emit_event "stage.complete" "stage=$_mg_id" "verdict=pass" \
                        || { _r=$?; warn "eb_emit_event stage.complete failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
                    # #1878: a map group is a stage boundary like any other.
                    _runner_snapshot_artifacts "$state_dir" "$_mg_id"
                    unset ZBUILD_CURRENT_STAGE
                    ;;
                stage:*)
                    local _ust="${_unit#stage:}"
                    # ADR-006 §3.6 / #1805 (SPEC-1): resume mode — skip stages
                    # already marked complete. Mirrors the linear-loop guard at
                    # the `for stage in active_stages` path below, so cyclic
                    # templates honour resume semantics for their leaf stages.
                    if $resume_mode && [[ -z "$skip_until_stage" ]]; then
                        local _du_stage_status
                        # Read by the id as written, as the linear loop does.
                        _du_stage_status="$(get_state_field "$state_file" \
                            ".stage_statuses[\"$_ust\"]" '' 2>/dev/null || true)"
                        if [[ "$_du_stage_status" == "complete" ]]; then
                            # SPEC-2 / fail-closed: verify the primary artifact
                            # is present after rehydration. Absent → exit 1.
                            local _du_plugin_dir="" _du_manifest="" \
                                  _du_prim_path="" _du_resolved=""
                            _du_plugin_dir="$(_find_plugin_for_stage \
                                "$_ust" "$plugins_root" 2>/dev/null || true)"
                            if [[ -n "$_du_plugin_dir" ]]; then
                                _du_manifest="$_du_plugin_dir/manifest.yaml"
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
                                        return 1
                                    fi
                                fi
                            fi
                            info "Skipping already-complete stage: $_ust"
                            continue
                        fi
                    fi
                    # ADR-006 §3.6 / #1805 (SPEC-3): --from-stage — skip leaf
                    # stages that precede the named target stage. Mirrors the
                    # skip_until_stage guard in the linear-loop path below.
                    if [[ -n "$skip_until_stage" && "$_ust" != "$skip_until_stage" ]]; then
                        info "Skipping stage: $_ust (awaiting $skip_until_stage)"
                        continue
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
                    local _sc; _sc="$(_stage_color "$_ust")"
                    local _ts; _ts="$(_runner_now_short)"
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
                            return 1
                        fi
                        _set_pipeline_status "$state_file" "interrupted"
                        eb_emit_event "stage.fail" "stage=$_ust" "rc=$_rc" \
                            || { _r=$?; warn "eb_emit_event stage.fail failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
                        # #2582 (ADR-054 §6): a stage whose outcome halts the
                        # run (misconfigured, broken) is named, with its reason.
                        # Only in the stage's own words: an engine code (router_…)
                        # keeps the words it had (ADR-068 §8).
                        local _ust_stop=""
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
                        return 1
                    fi
                    if _runner_leaf_contract_halt "$state_file" "$_ust" "${_CYCLE_DISPATCH_REASON:-}"; then
                        return 1
                    fi
                    if _runner_leaf_verdict_halt "$state_file" "$_ust" "${_CYCLE_DISPATCH_VERDICT:-pass}" \
                            "${_CYCLE_DISPATCH_VERDICT_RAW:-}"; then
                        return 1
                    fi
                    _update_stage_status "$state_file" "$_ust" "complete"
                    _zbuild_state_set_stage_verdict "$state_file" "$_ust" "${_CYCLE_DISPATCH_VERDICT:-pass}"
                    eb_emit_event "stage.complete" "stage=$_ust" "verdict=${_CYCLE_DISPATCH_VERDICT:-pass}" \
                        || { _r=$?; warn "eb_emit_event stage.complete failed (rc=$_r, continuing — disk/perm/lock?)"; true; }
                    # #1878: the LIVE leaf path. Under simple.yaml intake, plan,
                    # impact and pr complete here — the legacy loop's copy of this
                    # call has never executed for any shipped template (#1807).
                    _runner_snapshot_artifacts "$state_dir" "$_ust"
                    ;;
            esac
        done
        # #527: when any cycle terminated unconverged (rc∈{1,2,3}), the pipeline
        # outcome USED TO BE always `failed`. #796 / ADR-021 v3 R1 amends this:
        # on_max=continue MUST NOT propagate to terminal failure. The
        # aggregator now honors per-cycle on_max semantics + downstream
        # success. The cycle.unconverged event still fires for forensics.
        #
        # #2368: an unconverged loop is a run that did not pass. The `approve`
        # rescue is gone — no stage can write `approve` since #2366.
        local _downstream_success=1
        [[ "${_RUNNER_CYCLE_UNCONVERGED:-0}" -eq 1 ]] && _downstream_success=0

        local _final_status=""
        _runner_compute_final_status \
            "${_RUNNER_CYCLE_UNCONVERGED:-0}" \
            "$_RUNNER_CYCLE_UNCONVERGED_ON_MAX" \
            "$_downstream_success" \
            _final_status

        if [[ "$_final_status" == "failed" ]]; then
            _set_pipeline_status "$state_file" "failed"
            eb_emit_event "pipeline.end" "status=failed" \
                "cycle=$_RUNNER_CYCLE_UNCONVERGED_ID" \
                "reason=$_RUNNER_CYCLE_UNCONVERGED_REASON" \
                "run_id=$_runner_run_id" "issue=$_runner_issue"
            _runner_ended=true
            error "Pipeline failed — cycle '$_RUNNER_CYCLE_UNCONVERGED_ID' did not pass: the run $(run_end_words "$_RUNNER_CYCLE_UNCONVERGED_REASON" 0); run_id=$_runner_run_id"
            return 1
        fi

        # #1479: distinguish complete vs complete_unconverged for the final stamp.
        if [[ "$_final_status" == "complete_unconverged" ]]; then
            _set_pipeline_status "$state_file" "complete_unconverged"
            eb_emit_event "pipeline.end" "status=complete_unconverged" \
                "cycle=$_RUNNER_CYCLE_UNCONVERGED_ID" \
                "reason=$_RUNNER_CYCLE_UNCONVERGED_REASON" \
                "run_id=$_runner_run_id" "issue=$_runner_issue"
            _render_pipeline_end "complete_unconverged"
            _runner_ended=true
            warn "Pipeline complete_unconverged — cycle '$_RUNNER_CYCLE_UNCONVERGED_ID' did not converge (reason=$_RUNNER_CYCLE_UNCONVERGED_REASON), on_max=continue allowed fall-through"
            success "Pipeline complete_unconverged — run_id=$_runner_run_id"
            return 0
        fi

        _set_pipeline_status "$state_file" "complete"
        eb_emit_event "pipeline.end" "status=success" "run_id=$_runner_run_id" "issue=$_runner_issue"
        _render_pipeline_end "complete"
        _runner_ended=true
        success "Pipeline complete — run_id=$_runner_run_id"
        return 0
    fi

    local stage
    # #682 (Wave 15-D): cardinal counter for the legacy linear stage loop.
    # Increments per active stage; exported as ZBUILD_STAGE_IO_SEQ_LABEL so the
    # stage-io banner renders `seq=N` reflecting position in the pipeline rather
    # than the per-stage cardinal (which collides across stages on retries).
    local _runner_linear_cardinal=0
    for stage in "${active_stages[@]}"; do
        # ADR-025 (Wave 15-B #684) pre-flight: the sentinel may have been
        # armed by SIGINT or SIGTERM between iterations. Bail BEFORE spawning
        # the next stage so the abort observes within one stage boundary.
        # The post-flight check at the end of this loop body stays. The EXIT
        # trap emits pipeline.aborted with the recorded word (#686, #1850).
        if ! _zbuild_check_abort; then
            _RUNNER_SIGINT_RECEIVED=1
            _RUNNER_ABORT_REASON="$(_zbuild_abort_reason)"
            return 1
        fi
        _runner_linear_cardinal=$(( _runner_linear_cardinal + 1 ))
        # #2611 (ADR-068 §3): a linear template's stage honours requires: too.
        if ! stage_requires_gate "$state_file" "$stage"; then
            _set_pipeline_status "$state_file" "failed"
            _update_stage_status "$state_file" "$stage" "failed"
            _runner_stage_stop_word_v _RUNNER_END_REASON "$stage" \
                "it requires ${_STAGE_REQUIRES_UNMET// /, } to pass, and it did not"
            eb_emit_event "pipeline.end" "status=failed" "stage=$stage" "reason=$_RUNNER_END_REASON" \
                "run_id=$_runner_run_id" "issue=$_runner_issue" || true
            _render_pipeline_end "failed" "$stage"
            _runner_ended=true
            error "Stage $stage requires ${_STAGE_REQUIRES_UNMET// /, } to pass — the run stops here"
            return 1
        fi
        # When resuming, skip stages already marked complete unless --from-stage overrides
        if $resume_mode && [[ -z "$skip_until_stage" ]]; then
            local stage_status
            stage_status="$(get_state_field "$state_file" ".stage_statuses[\"$stage\"]" '')"
            if [[ "$stage_status" == "complete" ]]; then
                # #507: if the primary artifact has gone missing between runs
                # (operator deleted state/artifacts/, partial restore, etc.)
                # emit a stale-artifact warning so the operator sees a ⚠
                # instead of silently trusting the persisted status.
                local _sk_plugin_dir _sk_manifest="" _sk_prim_path="" _sk_resolved=""
                _sk_plugin_dir="$(_find_plugin_for_stage "$stage" "$plugins_root" 2>/dev/null || true)"
                if [[ -n "$_sk_plugin_dir" ]]; then
                    _sk_manifest="$_sk_plugin_dir/manifest.yaml"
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
                            return 1
                        fi
                    fi
                fi
                info "Skipping already-complete stage: $stage"
                continue
            fi
        fi

        # --from-stage: skip until we reach the named stage
        if [[ -n "$skip_until_stage" && "$stage" != "$skip_until_stage" ]]; then
            info "Skipping stage: $stage (awaiting $skip_until_stage)"
            continue
        fi
        # Once we reach the target stage, clear the skip gate
        skip_until_stage=""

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
        local _sc_color; _sc_color="$(_stage_color "$stage")"
        # #508: append "  (started HH:MM:SS UTC)" in DIM. Two-space separator
        # before the paren matches the metadata-trailer convention used by
        # stage-io banner footers. Timestamp text stays outside the color
        # escape so NO_COLOR strips ANSI but preserves the timestamp.
        local _sc_ts; _sc_ts="$(_runner_now_short)"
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

        # Intentional fail-open: missing/empty template roles = no-template path (handled below)
        local roles_out; roles_out="$(template_stage_roles "$stage" 2>/dev/null || true)"
        local strategy; strategy="$(template_stage_strategy "$stage" 2>/dev/null || echo "fanout")"
        local plugin_dir="" rc=0
        # #1850: a strategy's outcome word belongs to THIS stage's dispatch only.
        _ZB_STRATEGY_OUTCOME=""

        if [[ -z "$roles_out" ]]; then
            # No roles in template — resolve by stage ID (backward-compat).
            # Intentional fail-open: _find_plugin_for_stage returns non-zero when not found;
            # the empty-result branch below emits stage.fail and halts the pipeline (fail-closed).
            plugin_dir="$(_find_plugin_for_stage "$stage" "$plugins_root" || true)"
            if [[ -z "$plugin_dir" ]]; then
                _update_stage_status "$state_file" "$stage" "failed"
                _set_pipeline_status "$state_file" "interrupted"
                eb_emit_event "stage.fail" "stage=$stage" "reason=no_plugin"
                eb_emit_event "pipeline.end" "status=failed" "stage=$stage" \
                    "run_id=$_runner_run_id" "issue=$_runner_issue"
                _render_pipeline_end "failed" "$stage"
                _runner_ended=true
                error "No plugin registered for required stage '$stage'"
                return 1
            fi
            # ARCHITECTURE.md §2 artifact enforcement is fail-closed inside
            # plugin_hook_call itself (scan_plugin_outputs, #1803) — every declared
            # output, honouring required:false. #1906 retired the coarser per-stage
            # artifact check that used to run here: it gated on a field that no
            # longer exists and tested only the FIRST declared output.
            set +e; plugin_hook_call "$plugin_dir" run "$stage" "$state_file"; rc=$?; set -e
        else
            # Strategy dispatch via orch contract (ADR-011, issue #222).
            # Pool ID: stage-scoped, unique per run to prevent pool collision across stages.
            local pool_id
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
                return 1
            }

            # Allow _ZBUILD_STRATEGY_OVERRIDE for testing; normal path reads $strategy.
            local _effective_strategy="${_ZBUILD_STRATEGY_OVERRIDE:-$strategy}"

            rc=0
            case "$_effective_strategy" in
                composite)
                    set +e; _strategy_run_composite "$pool_id" "$stage" "$roles_out" "$state_file" "$plugins_root"; rc=$?; set -e
                    ;;
                sequential)
                    set +e; _strategy_run_sequential "$pool_id" "$stage" "$roles_out" "$state_file" "$plugins_root"; rc=$?; set -e
                    ;;
                map:*)
                    # map over a declared dimension (ADR-047): "map:lenses", "map:mutants", etc.
                    local _map_dim="${_effective_strategy#map:}"
                    set +e; _strategy_run_map "$pool_id" "$stage" "$roles_out" "$state_file" "$plugins_root" "$_map_dim"; rc=$?; set -e
                    ;;
                map)
                    # map with default dimension (platforms) — equivalent to fanout
                    set +e; _strategy_run_map "$pool_id" "$stage" "$roles_out" "$state_file" "$plugins_root" "platforms"; rc=$?; set -e
                    ;;
                *)
                    # fanout (default) — parallel dispatch
                    set +e; _strategy_run_fanout "$pool_id" "$stage" "$roles_out" "$state_file" "$plugins_root"; rc=$?; set -e
                    ;;
            esac

            # Outcome no_plugin means "no plugin found for any role" — fall back to
            # direct ID match (backward-compat for plugins named by stage ID rather
            # than role). A failed or partial run is an execution failure; the
            # fallback must NOT fire for those, or a failed role-based stage could
            # be silently masked by a passing stage-id plugin. #1850: the strategy
            # says which on _ZB_STRATEGY_OUTCOME, not on a private rc.
            if [[ $rc -ne 0 && "${_ZB_STRATEGY_OUTCOME:-}" == "no_plugin" ]]; then
                plugin_dir="$(_find_plugin_for_stage "$stage" "$plugins_root" || true)"
                if [[ -z "$plugin_dir" ]]; then
                    _update_stage_status "$state_file" "$stage" "failed"
                    _set_pipeline_status "$state_file" "interrupted"
                    eb_emit_event "stage.fail" "stage=$stage" "reason=no_plugin"
                    eb_emit_event "pipeline.end" "status=failed" "stage=$stage" \
                        "run_id=$_runner_run_id" "issue=$_runner_issue"
                    _render_pipeline_end "failed" "$stage"
                    _runner_ended=true
                    error "No plugin registered for required stage '$stage' (roles: $roles_out)"
                    return 1
                fi
                # Artifact enforcement runs inside plugin_hook_call (#1803/#1906).
                set +e; plugin_hook_call "$plugin_dir" run "$stage" "$state_file"; rc=$?; set -e
            fi
            # rc=0: the strategies dispatch generated work units that call
            # plugin_hook_call, so scan_plugin_outputs has already run per member.
        fi
        # #1850 (ADR-054 §4, ADR-025): the boundary reads the raw status once —
        # a stage killed by Ctrl-C or kill records the abort word, even when this
        # shell's own trap never fired (a harness that ignores SIGINT) — and the
        # rc narrows to 0/1 for everything after it.
        local _ls_word; _ls_word="$(dispatch_rc_signal_word "$rc")"
        [[ -n "$_ls_word" ]] && _zbuild_arm_abort_sentinel "$_ls_word"
        rc="$(dispatch_rc_narrow "$rc")"

        if [[ $rc -eq 0 ]]; then
            # #507: resolve verdict from the plugin's manifest-declared primary
            # output. Glyph + color reflect the actual verdict, not just rc=0.
            local _verdict_manifest="" _verdict_class="pass"
            # #1850: read the verdict from the plugin that actually RAN. A stage
            # dispatched by id (no roles, or roles no plugin provides — the rc 4
            # fallback above) has plugin_dir set; role resolution would find no
            # manifest for it, and "no manifest" is a failure now, not `unknown`.
            local _verdict_plugin_dir="${plugin_dir:-}"
            [[ -n "$_verdict_plugin_dir" ]] || \
                _verdict_plugin_dir="$(resolve_stage_plugin "$stage" "$plugins_root" 2>/dev/null || true)"
            if [[ -n "$_verdict_plugin_dir" ]]; then
                _verdict_manifest="$_verdict_plugin_dir/manifest.yaml"
            fi
            # Read the result once in this shell: the readers below, each in its own
            # $( ), inherit the parse instead of each parsing the file again (ADR-065 §5).
            local _vcr_state _vcr_contract _vcr_verdict _vcr_disp _vcr_reason _vcr_viol _vcr_path _vcr_present _vcr_kind
            _verdict_read_result "$state_dir" "$_verdict_manifest" "$stage" "0" _vcr 2>/dev/null || true
            _verdict_class="$(runner_read_stage_verdict "$state_dir" "$_verdict_manifest" "$stage" 0)"
            if _runner_leaf_contract_halt "$state_file" "$stage" \
                    "$(runner_read_stage_reason "$state_dir" "$_verdict_manifest" "$stage" 0 2>/dev/null || true)"; then
                return 1
            fi
            # The stage's own word is read only for a failing verdict: a passing
            # leaf costs no extra process (ADR-065 fork budget).
            if [[ "$_verdict_class" =~ ^(fail|error|block|scope_violation|corrupt_diff)$ ]] \
                    && _runner_leaf_verdict_halt "$state_file" "$stage" "$_verdict_class" \
                        "$(runner_read_stage_verdict_raw "$state_dir" "$_verdict_manifest" "$stage" 0 2>/dev/null || true)"; then
                return 1
            fi
            # Marked complete only once neither halt fired, as the dispatch-unit
            # loop does — a halting stage is never written `complete` (review #2342).
            _update_stage_status "$state_file" "$stage" "complete"
            # Persist verdict for observability/resume (schema-additive).
            _zbuild_state_set_stage_verdict "$state_file" "$stage" "$_verdict_class"
            eb_emit_event "stage.complete" "stage=$stage" "verdict=$_verdict_class"
            local _vg _vc _sc2 _cc_ts _cc_dur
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
            # Same manifest the verdict was read from: since the leaf loop
            # resolves role-then-id (#1770), one resolution serves both.
            if [[ -f "$state_dir/scope-override.md" && -n "$_verdict_manifest" ]] \
               && [[ "$(yaml_get "$_verdict_manifest" "capabilities.merges_scope_override" 2>/dev/null)" == "true" ]]; then
                local scope_manifest="$state_dir/scope-manifest.md"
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
            local _f1_ts _f1_dur
            _f1_ts="$(_runner_now_short)"
            _f1_dur="$(_runner_duration_token "$stage")"
            error "Stage $stage partially failed  ${DIM}(finished ${_f1_ts} · ${_f1_dur})${RESET}"
            return 1
        else
            _update_stage_status "$state_file" "$stage" "failed"
            # #2616 (ADR-054 §6): the linear path reads the stage's own word as a
            # loop's dispatch does — `unavailable` aborts, resumable, naming the
            # stage; misconfigured or broken is named with its reason.
            local _ln_dir _ln_manifest _ln_disp="" _ln_reason="" _ln_stop=""
            _ln_dir="${plugin_dir:-$(resolve_stage_plugin "$stage" "$plugins_root" 2>/dev/null || true)}"
            _ln_manifest="$_ln_dir/manifest.yaml"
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
                return 1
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
            local _f2_ts _f2_dur
            _f2_ts="$(_runner_now_short)"
            _f2_dur="$(_runner_duration_token "$stage")"
            error "Stage $stage failed (rc=$rc, finished ${_f2_ts} · ${_f2_dur})"
            return 1
        fi

        # ADR-015 v1 (#438): clear the current-stage env so subsequent code
        # running between stages doesn't accidentally tag artifacts.
        # #682: also unset the seq label so it doesn't leak across stages.
        unset ZBUILD_CURRENT_STAGE ZBUILD_STAGE_IO_SEQ_LABEL
    done

    _set_pipeline_status "$state_file" "complete"
    eb_emit_event "pipeline.end" "status=success" "run_id=$_runner_run_id" "issue=$_runner_issue"
    # #525: banner uses ADR-006 state enum "complete" while persisted event
    # payload remains "status=success" (existing consumer contract).
    _render_pipeline_end "complete"
    _runner_ended=true
    success "Pipeline complete — run_id=$_runner_run_id"
    return 0
}

# Only run main when executed directly, not when sourced for function access.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
