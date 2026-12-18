#!/usr/bin/env bash
# core/pipeline/write-boundary.sh — post-dispatch write-boundary enforcement (#1809, ADR-058 C9)
#
# The functions: mark, watch_list, allow_list, sweep, classify, violation_recorded,
# and check (watch_list, allow_list, sweep and classify in write-boundary-sweep.sh). Wire write_boundary_mark before plugin.$hook_name.start in lifecycle.sh,
# and write_boundary_check as a sibling of scan_plugin_outputs in the rc=0 run branch.
# Both are guarded on state_file being an absolute path.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZBUILD_WRITE_BOUNDARY_LOADED:-}" ]] && return 0
_ZBUILD_WRITE_BOUNDARY_LOADED=1
# A stage's file and the plugin it runs (ADR-054).
# shellcheck source=/dev/null
declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../plugin-registry/manifest-index.sh"

_ZBUILD_WB_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZBUILD_WB_ROOT="$(cd "$_ZBUILD_WB_DIR/../.." && pwd)"

# #1809 (ADR-058 C9): the SAME resolver scan_plugin_outputs uses. Two copies of
# this logic is how the two halves of the boundary drift apart.
# shellcheck source=../plugin-registry/output-paths.sh
source "$_ZBUILD_WB_ROOT/core/plugin-registry/output-paths.sh"
# ADR-058 C12: the run's own worktree, judged by git content. A companion
# file for the 500-line cap (review on #2211), not a separate mechanism.
# shellcheck source=./write-boundary-repo.sh
source "$_ZBUILD_WB_DIR/write-boundary-repo.sh"
# The watch list, allow list, sweep and classifier: a companion file for the
# 500-line cap (ADR-065), not a separate mechanism.
# shellcheck source=./write-boundary-sweep.sh
source "$_ZBUILD_WB_DIR/write-boundary-sweep.sh"

# ─── _wb_expand_line <line> ──────────────────────────────────────────────────
# Expand ${VAR} and ${VAR:-default} in a config line. Plain references go first
# and innermost-first, so a nested default like ${CLAUDE_CONFIG_DIR:-${HOME}/.claude}
# is brace-free by the time the defaulted form is matched. One expander for both
# lists: the watch and allow lists carried near-identical copies, and the
# defaulted form was handled by a hardcoded substitution PER TOKEN — three of
# them — so every new default form needed a fourth and any variable an operator
# chose themselves expanded to nothing (#1952).
_wb_expand_line() { local _wbel; _wb_expand_line_v _wbel "$1"; printf '%s' "$_wbel"; }
_wb_expand_line_v() {   # <var> <line>: the same, into <var>, with no subshell
    local _wbx_out="$1" _exp="$2" _v _d _tok _rep _n=0
    while [[ $_n -lt 16 ]]; do
        _n=$((_n + 1))
        if [[ "$_exp" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\} ]]; then
            _v="${BASH_REMATCH[1]}"
            # An unset plain reference cannot be resolved. Stop rather than
            # expand it to the empty string, which would silently rewrite the
            # entry into a filesystem-root path.
            [[ -z "${!_v+x}" ]] && break
            _tok="${BASH_REMATCH[0]}"; _rep="${!_v}"
        elif [[ "$_exp" =~ \$\{([A-Za-z_][A-Za-z0-9_]*):-([^{}]*)\} ]]; then
            _v="${BASH_REMATCH[1]}"; _d="${BASH_REMATCH[2]}"
            _tok="${BASH_REMATCH[0]}"; _rep="${!_v:-$_d}"
        else
            break
        fi
        # Slice, not ${var//pat/rep}: a pattern built from config data would
        # treat * and ? in a value as globs. Quoting inside %% / # keeps the
        # token literal while the bare * stays a wildcard.
        _exp="${_exp%%"$_tok"*}${_rep}${_exp#*"$_tok"}"
    done
    printf -v "$_wbx_out" '%s' "$_exp"
}

# Keyed on stage + element: nested teardown, map elements and parallel members
# share one state file, so a shared filename lets a sibling's mark move this
# dispatch's window past writes that already happened. Same hazard the throttle
# marker was keyed for at runner.sh:2543-2552 (#1823).
_wb_marker_path() { local _wmp; _wb_marker_path_v _wmp "$@"; printf '%s' "$_wmp"; }
_wb_marker_path_v() {   # <var> <state_dir> [stage]
    local _sd="$2" _key="${3:-}"
    _key="${_key//[^A-Za-z0-9._-]/_}"
    if [[ -z "$_key" ]]; then
        printf -v "$1" '%s/runtime/write-boundary.marker' "$_sd"
    else
        printf -v "$1" '%s/runtime/write-boundary.%s.marker' "$_sd" "$_key"
    fi
}

# Return only once a new file would be STRICTLY newer than <reference>. Linux
# stamps inode times from a coarse clock that advances once per tick, so a write
# in the marker's own tick gets an identical mtime and `find -newer` skips it —
# 222 of 222 ubuntu sweep misses looked exactly like that (#1956). Bounded, so a
# stopped clock cannot wedge a run; no-op where the clock is fine-grained.
_wb_clock_advance_past() {
    local _ref="$1" _probe="${1}.tick.$$" _n=0
    [[ -e "$_ref" ]] || return 0
    while [[ $_n -lt 200 ]]; do
        if ! : > "$_probe" 2>/dev/null; then
            # Same class this whole file is about: the window is left open at
            # the marker's own tick, so returning quietly would hide it.
            _wb_report_degraded "window_unbounded" "ref=$_ref" "probe not creatable"
            return 0
        fi
        if [[ "$_probe" -nt "$_ref" ]]; then
            rm -f "$_probe" 2>/dev/null || true
            return 0
        fi
        _n=$((_n + 1))
        sleep 0.001 2>/dev/null || true
    done
    rm -f "$_probe" 2>/dev/null || true
    _wb_report_degraded "window_unbounded" "ref=$_ref" "clock did not advance in 200 probes"
    return 0
}

# One path for "the fence could not do its job". Three channels because each is
# the only one some caller has: stderr, the sink for callers that discard it,
# and the event stream for anything reading the run afterwards.
_wb_report_degraded() {
    local _kind="$1"; shift
    printf 'write-boundary %s: %s\n' "$_kind" "$*" >&2
    if [[ -n "${ZBUILD_WRITE_BOUNDARY_LOG:-}" ]]; then
        printf '%s %s\n' "$_kind" "$*" >> "$ZBUILD_WRITE_BOUNDARY_LOG" 2>/dev/null || true
    fi
    if declare -F emit_event >/dev/null 2>&1; then
        emit_event "stage.write_boundary.${_kind}" "$@" || true
    fi
}

# ─── write_boundary_mark <state_file> ────────────────────────────────────────
# Touch the per-dispatch marker. No-op when state_file is empty or relative.
write_boundary_mark() {
    local state_file="${1:-}" _stage="${2:-}"
    [[ "$state_file" == /* ]] || return 0
    # Runs every dispatch: the shell does what dirname, mkdir, touch and rm
    # did, and a program runs only to word a failure (ADR-065 §5).
    local state_dir="${state_file%/*}"; [[ -n "$state_dir" ]] || state_dir="/"
    local _marker; _wb_marker_path_v _marker "$state_dir" "$_stage"
    local _err
    if [[ ! -d "${state_dir}/runtime" ]] && ! _err="$(mkdir -p "${state_dir}/runtime" 2>&1)"; then
        _wb_report_degraded "mark_failed" "dir=${state_dir}/runtime" "${_err//$'\n'/ }"
        return 0
    fi
    # A snapshot that was never taken is not a clean dispatch: write_boundary_check
    # returns 0 before sweeping anything when the marker is absent. `: >` sets
    # the mtime as touch does (the marker is always empty).
    if ! { : > "$_marker"; } 2>/dev/null; then
        _err="$( { : > "$_marker"; } 2>&1)"
        _wb_report_degraded "mark_failed" "marker=$_marker" "${_err//$'\n'/ }"
        return 0
    fi
    # Close the window the stage would otherwise write inside undetected.
    _wb_clock_advance_past "$_marker"
    # C12: what the run's own worktree held before this dispatch, by content.
    # Always taken (the stage's manifest is read at check time); absent when
    # there is no engine-owned worktree, which leaves the repository check off.
    local _repo
    [[ -e "${_marker}.repo" ]] && rm -f "${_marker}.repo" 2>/dev/null
    # A new dispatch of the stage is judged on its own: an earlier attempt's
    # undo does not follow it (the offence COUNT does — see write_boundary_check).
    local _rev; _rev="${state_dir}/runtime/write-boundary-reverted.$(_wb_stage_key "$_stage")"
    [[ -e "$_rev" ]] && rm -f "$_rev" 2>/dev/null
    if _wb_repo_root_v _repo; then
        if ! _wb_repo_snapshot "$_repo" keep > "${_marker}.repo" 2>/dev/null; then
            rm -f "${_marker}.repo" 2>/dev/null || true
            _wb_report_degraded "mark_failed" "repo=$_repo" "worktree snapshot failed"
        fi
    fi
}

# ─── write_boundary_violation_recorded <state_dir> <stage> ──────────────────
# Mark the violation and emit the declared event.
write_boundary_violation_recorded() {
    local _sd="$1" _stage="${2:-}" _path="${3:-}"
    [[ -d "${_sd}/runtime" ]] || mkdir -p "${_sd}/runtime" 2>/dev/null || true
    # The marker carries the offending path as its content. Only its EXISTENCE
    # is load-bearing (verdict.sh tests -f), so the body is free to be evidence:
    # `broken` is terminal, and the state dir is what survives the run.
    printf '%s\n' "$_path" > "${_sd}/runtime/write-boundary-violated" 2>/dev/null || true
    # The offending path, on both channels. A run that halts naming no path
    # leaves the operator with nothing to act on, and the disposition is
    # `broken` — terminal, not retryable — so there is no second chance to
    # observe it. `path=` is a data field on an already-declared event, so the
    # event NAME set is unchanged and the sequence goldens are untouched.
    printf 'write-boundary violation: stage=%s wrote outside every allowed area: %s\n' \
        "$_stage" "$_path" >&2
    # ZBUILD_WRITE_BOUNDARY_LOG: an append-only sink for the same line, for
    # contexts that discard the dispatch's stderr. Most integration tests send
    # the runner's stderr to /dev/null, so a halt there reports only a non-zero
    # rc and the operator (or CI) never learns which path caused it. Off unless
    # the variable is set; failure to write is ignored, since a diagnostic must
    # never be the reason a run behaves differently.
    if [[ -n "${ZBUILD_WRITE_BOUNDARY_LOG:-}" ]]; then
        printf 'stage=%s path=%s\n' "$_stage" "$_path" \
            >> "$ZBUILD_WRITE_BOUNDARY_LOG" 2>/dev/null || true
    fi
    if declare -F emit_event >/dev/null 2>&1; then
        emit_event "stage.write_boundary.violated" "stage=${_stage}" "path=${_path}" || true
    fi
}

# ─── ADR-058 C12: attribute by ownership, never by time ─────────────────────
# `find -newer` records WHEN a file was written, never WHO wrote it. Every place
# the sweep watches — $HOME, ~/.zbuild, the engine's own tree, and any root an
# operator adds — is shared with other processes: other runs, other tests, the
# Claude CLI, git, npm. So a sweep hit there can never be attributed to the
# dispatch that happened to be running, and a boundary that halts on it hands
# any passing process the power to kill a run (#1839, #1952, #2201, and #1845's
# per-run-state-isolation: a nested build blamed for another test's
# cost-ledger lock). The C10 settle-window witness tried to recover authorship
# from timing; timing cannot supply it, so it is gone.
#
# What CAN be attributed is a change to the run's OWN worktree: ADR-059's issue
# lock makes it exclusive to this run, and git records exactly what changed. So:
#   - a sweep hit in a watched place is RECORDED (stderr, the log sink, and
#     stage.write_boundary.unattributable reason=shared_location) and never halts;
#   - a stage whose manifest does not declare capabilities.writes_repository and
#     changes the worktree's content during its dispatch is a violation.

# ─── _wb_unattributable_recorded <state_dir> <stage> <path> <reason> ────────
# Record a write the boundary cannot attribute to the stage. Deliberately NOT
# silent and deliberately NOT a violation: nothing is lost (all three channels
# carry it), and it never resolves the stage to `broken`.
_wb_unattributable_recorded() {
    local _sd="$1" _stage="${2:-}" _path="${3:-}" _reason="${4:-shared_location}"
    printf 'write-boundary: stage=%s saw a write in a shared location (recorded, not attributable to the stage): %s\n' \
        "$_stage" "$_path" >&2
    if [[ -n "${ZBUILD_WRITE_BOUNDARY_LOG:-}" ]]; then
        printf 'unattributable stage=%s path=%s reason=%s\n' "$_stage" "$_path" "$_reason" \
            >> "$ZBUILD_WRITE_BOUNDARY_LOG" 2>/dev/null || true
    fi
    if declare -F emit_event >/dev/null 2>&1; then
        emit_event "stage.write_boundary.unattributable" "stage=${_stage}" \
            "path=${_path}" "reason=${_reason}" || true
    fi
}

# ─── write_boundary_check <plugin_dir> <state_file> <stage> ──────────────────
# Returns 1 on an ATTRIBUTABLE violation — a change to the run's own worktree by
# a stage that does not declare it writes the repository — and 0 otherwise.
# Sweep hits outside the allowed areas are recorded, never returned (C12).
# First line guards on empty state_file.
write_boundary_check() {
    local _pd="$1" _sf="${2:-}" _stage="${3:-}" _wb_stf=""
    _inputs_stage_manifest_v _wb_stf "$_stage" 2>/dev/null || _wb_stf=""   # ADR-054
    [[ -z "$_sf" ]] && return 0
    [[ "$_sf" == /* ]] || return 0
    local _sd="${_sf%/*}"; [[ -n "$_sd" ]] || _sd="/"
    local _marker; _wb_marker_path_v _marker "$_sd" "$_stage"
    # Fall back to the unkeyed name so a dispatch marked by an older engine
    # mid-upgrade still gets swept rather than silently skipped.
    [[ -f "$_marker" ]] || _marker="${_sd}/runtime/write-boundary.marker"
    [[ -f "$_marker" ]] || return 0

    # 1. Observe: shared places are recorded, never judged.
    local _allow; _allow="$(write_boundary_allow_list "$_sd")"
    local _cand _cls
    _WB_CANON=()
    while IFS= read -r _cand; do
        [[ -z "$_cand" ]] && continue
        write_boundary_classify_v _cls "$_cand" "$_sd" "$_wb_stf" "$_allow"
        [[ "$_cls" == "violation" ]] && _wb_unattributable_recorded "$_sd" "$_stage" "$_cand" "shared_location"
    done <<< "$(write_boundary_sweep "$_marker")"

    # 2. Judge: the run's own worktree, by content, for a non-writer.
    local _snap="${_marker}.repo" _repo
    [[ -f "$_snap" ]] || return 0
    _wb_declares_repo_writes "$_pd" && return 0
    _wb_repo_root_v _repo || return 0
    local _changed
    _changed="$(_wb_repo_changed "$_snap" "$_repo")"
    [[ -n "$_changed" ]] || return 0
    # Every changed path, not only the first: `broken` is terminal, so naming
    # one per retry makes an operator pay a run per file (review on #2211).
    local _list; _list="$(_wb_repo_changed_list "$_repo" "$_changed")"

    _wb_repo_undo_and_judge "$_snap" "$_repo" "$_sd" "$_stage" "$_changed" "$_list" "${4:-0}"
}

# _wb_stage_key <stage> — one path component, the key the verdict reader uses.
_wb_stage_key() {
    if declare -F zbuild_stage_key >/dev/null 2>&1; then zbuild_stage_key "$@"; return; fi
    local _k="${1:-stage}"; printf '%s' "${_k//[^A-Za-z0-9._-]/_}"
}
