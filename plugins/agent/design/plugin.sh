#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  plugins/agent/design — Design stage agent (issue #754)                   ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Stage: design (ADR-013 T2). One writing call per try (ADR-068 §8): the
# engine re-runs the stage, never the stage itself.
# Produces: state/artifacts/design-records.json — the design as design's
# records (#2678, ADR-077): its decisions, its acceptance contract, its steps,
# its wiring; it names no test files (#2508, ADR-069 §11)
#
# Lifecycle:
#   design_stage_run         — derive paths, delegate to _design_stage_run_inner
#   _design_stage_run_inner  — the writing call in the record form, design's
#                              script check, its validator (lib/run.sh)
#   design_stage_cleanup     — no-op (the engine brackets the hook, #1705)
#
# legacy-citation: pipeline-stages-intake.sh:1004 (stage_design function)

[[ -n "${_ZBUILD_DESIGN_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_LOADED=1

# shellcheck source=../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]}"
# shellcheck source=../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-summary.sh"
_DESIGN_DIR="$_ZBUILD_PLUGIN_DIR"
_DESIGN_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../core/event-bus/event-bus.sh
source "$_DESIGN_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../../core/router/route.sh
source "$_DESIGN_ROOT/core/router/route.sh"
# shellcheck source=../../../core/output/stage-io.sh
source "$_DESIGN_ROOT/core/output/stage-io.sh"
# shellcheck source=../../../scripts/lib/prompt-overrides.sh
source "$_DESIGN_ROOT/scripts/lib/prompt-overrides.sh"
# shellcheck source=../../../scripts/lib/router-rc-classify.sh
source "$_DESIGN_ROOT/scripts/lib/router-rc-classify.sh"
# Persona resolver + stage/lens composition seam (#1304, #1324).
# shellcheck source=../../../core/plugin-registry/registry.sh
source "$_DESIGN_ROOT/core/plugin-registry/registry.sh"
# ADR-059 §6 (#1930): one owner/repo derivation, shared with release-tarball.sh.
# shellcheck source=../../../scripts/lib/identity.sh
source "$_DESIGN_ROOT/scripts/lib/identity.sh"
# #963: read-only grammar lib from _ZBUILD_CONTRACT_LIB_DIR (self-host redirect).
# shellcheck source=../../../scripts/lib/acceptance-block.sh
source "$_ZBUILD_CONTRACT_LIB_DIR/acceptance-block.sh"
# #2366: one outcome from the engine's list, through the one writer.
# shellcheck source=../../../scripts/lib/stage-result.sh
source "$_DESIGN_ROOT/scripts/lib/stage-result.sh"
# #2369: design checks its own records — by script, then by its validator.
# shellcheck source=./lib/checks.sh
source "$_DESIGN_DIR/lib/checks.sh"
# shellcheck source=./lib/summary.sh
source "$_DESIGN_DIR/lib/summary.sh"
# shellcheck source=./lib/run.sh
source "$_DESIGN_DIR/lib/run.sh"
# #2364: earlier work is found by what it contains, never by which stage made it.
# shellcheck source=../../../scripts/lib/earlier-output.sh
source "$_DESIGN_ROOT/scripts/lib/earlier-output.sh"

# _design_write_outcome <artifact_dir> <outcome> <reason> — design-verdict.json
# (#2366: one outcome from the engine's list), on every terminal exit path so
# the result is always on disk. Its findings are its records (#2678); the
# questions they hold open ride in it, as every stage's do (D-3: ADR-069 §12).
_design_write_outcome() {
    local dir="$1" outcome="$2" reason="$3"
    mkdir -p "$dir" 2>/dev/null || true
    # #2172: the design is stamped with WHEN and against WHICH commit it was
    # written, so a later run that inherits it can say what moved since.
    local _at _sha
    _at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    _sha="$(git -C "${ZBUILD_REPO_ROOT:-.}" rev-parse HEAD 2>/dev/null || true)"
    # #2189: the design REPORTS the files its contract wires, so the engine never
    # reads design's records by path to learn them. Only a passing design's.
    local _wiring="[]"
    if [[ "$outcome" == pass ]]; then
        local _wl; _wl="$(acceptance_list_wiring "$dir/design-records.json" 2>/dev/null || true)"
        _wiring="$(jq -Rnc '[inputs | select(length > 0 and . != "none")] | unique' <<< "$_wl" 2>/dev/null || true)"
        [[ -n "$_wiring" ]] || _wiring="[]"
    fi
    local _uq="{}"; zb_unclear_records_data_v _uq "$dir/design-records.json"
    stage_result_write "$dir/design-verdict.json" "$outcome" "$reason" \
        "$(jq -nc --arg at "$_at" --arg sha "$_sha" --argjson w "${_wiring:-[]}" --argjson uq "$_uq" --arg n "${_DESIGN_VAL_NOTES:-}" '{authored_at: $at, authored_at_commit: $sha, wiring_files: $w} + $uq
            + ($n | split("\n") | map(select(length > 0)) | if length > 0 then {notes: .} else {} end)')" 2>/dev/null \
        || warn "_design_write_outcome: failed to write design-verdict.json (outcome=$outcome)"
}

# ─── run ────────────────────────────────────────────────────────────────────
design_stage_run() {
    local state_file="${2:-}"
    if [[ -z "$state_file" ]]; then
        error "design_stage_run: state_file argument required"
        stage_summary_write "${ZBUILD_ARTIFACT_DIR:+$ZBUILD_ARTIFACT_DIR/design-summary.md}" "design" "error" \
            "the engine dispatched this stage with no state file, so it could not run" \
            "No work was attempted. This is an engine contract violation, not a fault in the change."
        return 1
    fi
    local state_dir; state_dir="$(dirname "$state_file")"
    local artifacts_dir="$state_dir/artifacts"
    mkdir -p "$artifacts_dir"

    # #2364: the scope manifest, found by what it contains among every earlier
    # output (ADR-055 §1). #2445: there is no plan stage; design writes the steps.
    local scope_manifest
    scope_manifest="$(earlier_scope_manifest "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null || true)"

    _design_stage_run_inner "$scope_manifest" "$artifacts_dir"
}


# _design_no_design <artifact_dir> <router_rc> — the writing call left no
# reply. The call's rc says why (shared mapping, #2225). Design's records stay
# as they were.
_design_no_design() {
    local artifact_dir="$1" rc="$2" _rv="" _rr="" disp="unusable" reason="no_reply" head
    if [[ "$rc" -ne 0 ]]; then
        _router_rc_classify "$rc" _rv _rr
        reason="${_rr:-router_rc_nonzero}"
        disp="$(router_reason_disposition "$reason")"
        [[ -n "$disp" ]] || disp="unavailable"
    fi
    case "$disp" in
        timed_out)    head="Design ran out of time before writing its records." ;;
        out_of_turns) head="Design ran out of turns before writing its records." ;;
        rate_limited) head="the model call was rate-limited" ;;
        *)            head="no design was written ($reason)" ;;
    esac
    error "_design_stage_run_inner: $head"
    _design_write_outcome "$artifact_dir" "$disp" "$reason"
    stage_summary_write "$artifact_dir/design-summary.md" "design" "error" "$head" "Design's records are as they were."
    emit_event "plugin.result" "outcome=$disp" "plugin=design" "reason=$reason" "rc=$rc"
}

# _design_show <records> <artifact_dir> — one block of the stage's log holding
# design's records as a person reads them (#825; #2678): stage-io trims it for
# the terminal. Best-effort: the log never changes the stage's fate.
_design_show() {
    local _st="${ZBUILD_CURRENT_STAGE:-design}" _out=""
    declare -F stage_io_begin >/dev/null 2>&1 || return 0
    _out="$(zb_rec_render_people "${ZBUILD_STATE_DIR:-${2%/*}}/saved" terminal "$1" 2>/dev/null)" || return 0
    stage_io_begin --stage "$_st" --kind computed --input "the records design keeps: $1" >/dev/null 2>&1 || return 0
    stage_io_end --stage "$_st" --kind computed --seq "${_STAGE_IO_LAST_SEQ:-}" --output "$_out" >/dev/null 2>&1 || true
}

# ─── cleanup ────────────────────────────────────────────────────────────────
