#!/usr/bin/env bash
# Part of: core/pipeline/runner.sh — sourced by it.
# core/pipeline/runner-self-grade.sh — the contract-reader seam: when a run
# grades itself with its own contract readers, and the snapshot it reads them
# from (#963, #1783, #1752; ADR-057 §1). Moved out of runner.sh, which sources
# it, so runner.sh shrinks (ADR-065 §6).
#
# Sourced library: inherits the runner's shell options.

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
# Copy every top-level <src_lib>/*.sh into the run's state dir (ADR-057 §1). A
# lib sourced by a lib resolves against the SNAPSHOT dir, so the snapshot must
# be a self-contained root whatever form the `source` line takes. #1752 run
# 37920468204 copied only the closure: a new sibling loaded via `$(cd …)` was
# left out, the gates failed to load, and the acceptance check passed having
# checked nothing. The kinds' definitions go in records/. The
# subdirectories (signing/, versioning/) are not copied:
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
    # The kinds' definitions the record libraries read (audit A2), as the tree
    # has them: finding in config/records, each other kind beside the stage file
    # that names it (record-rules.sh), each copied under its kind's name.
    local -a _rules=()
    declare -F zb_record_rules_files_v >/dev/null 2>&1 || source "$src_lib/record-rules.sh" || return 1
    zb_record_rules_files_v _rules "$src_lib/../../config/stages" "$src_lib/../../config/records"
    if (( ${#_rules[@]} )); then
        { [[ -d "$snapshot_dir/records" ]] || mkdir "$snapshot_dir/records"; } && cp -f "${_rules[@]}" "$snapshot_dir/records/" 2>/dev/null || return 1
    fi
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
        # A stage's reader of its records is part of the contract (ADR-077:
        # plugins/<kind>/<id>/lib/reader*.sh, decided with the user 2026-12-07).
        if [[ "$_t" =~ ^plugins/[^/]+/[^/]+/lib/reader[^/]*\.sh$ ]]; then
            printf '%s\n' "$_t"; return 0
        fi
        # Otherwise only a target UNDER the lib dir counts; a same-named file
        # elsewhere in the repo is not this seam.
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
