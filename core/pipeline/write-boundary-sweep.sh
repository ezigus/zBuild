#!/usr/bin/env bash
# core/pipeline/write-boundary-sweep.sh — the shared places a dispatch may have
# written to: the watch list, the allow list, the sweep and the classifier
# (ADR-058 C9, C12). Sourced by core/pipeline/write-boundary.sh only; a
# companion file for the 500-line cap (ADR-076), not a separate mechanism.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZBUILD_WRITE_BOUNDARY_SWEEP_LOADED:-}" ]] && return 0
_ZBUILD_WRITE_BOUNDARY_SWEEP_LOADED=1

# ─── write_boundary_watch_list ───────────────────────────────────────────────
# Emit the watch-location list, one entry per line: "<path>[ maxdepth:<N>]".
# Three-tier override: ZBUILD_WRITE_BOUNDARY_WATCH env > ~/.zbuild/ > shipped default.
write_boundary_watch_list() {
    local -a _wwl=(); write_boundary_watch_list_v _wwl
    [[ ${#_wwl[@]} -eq 0 ]] || printf '%s\n' "${_wwl[@]}"
}

# write_boundary_watch_list_v <array> — the same entries into <array>, in this
# shell: the sweep reads them after every dispatch (ADR-065 §5).
write_boundary_watch_list_v() {
    local -n _wwo="$1"; _wwo=()
    local _cfg="${ZBUILD_WRITE_BOUNDARY_WATCH:-}"
    if [[ -z "$_cfg" ]]; then
        local _user="${HOME}/.zbuild/write-boundary-watch.txt"
        [[ -f "$_user" ]] && _cfg="$_user"
    fi
    [[ -z "$_cfg" ]] && _cfg="$_ZBUILD_WB_ROOT/config/write-boundary-watch.txt"

    if [[ -f "$_cfg" ]]; then
        while IFS= read -r _line; do
            [[ -z "$_line" || "$_line" =~ ^# ]] && continue
            local _wbe=""; _wb_expand_line_v _wbe "$_line"
            # Emit every configured entry, unconditionally. The shipped config
            # deliberately carries no system-temp root — see ADR-058 C9, "What
            # the sweep does not cover" — so the omission lives in the config an
            # operator can override, not in logic they cannot.
            _wwo+=("$_wbe")
        done < "$_cfg"
    else
        # Built-in defaults when config file is absent.
        _wwo+=("$HOME maxdepth:1" "$HOME/.zbuild" "${TMPDIR:-/tmp} maxdepth:1")
        [[ "${TMPDIR:-/tmp}" != "/tmp" ]] && _wwo+=("/tmp maxdepth:1")
        _wwo+=("$PWD maxdepth:1" "$_ZBUILD_WB_ROOT maxdepth:2")
    fi
}

# ─── write_boundary_allow_list <state_dir> ───────────────────────────────────
# Emit the allowed-root list. Engine-owned roots are always emitted from code
# (additive-only guarantee: no config file can remove them).
write_boundary_allow_list() {
    local _sd="${1:-}"

    # Engine-owned roots — always allowed, cannot be removed by any override.
    [[ -n "$_sd" ]] && printf '%s\n' "$_sd"
    if [[ -n "${ZBUILD_REPO_ROOT:-}" ]]; then
        printf '%s\n' "$ZBUILD_REPO_ROOT"
    else
        # Fallback: derive from git when ZBUILD_REPO_ROOT is not yet exported
        # (e.g. during in-place dispatch before the runner sets it, or in tests
        # that explicitly unset it).
        local _gr; _gr="$(git rev-parse --show-toplevel 2>/dev/null)" \
            && [[ -n "$_gr" ]] && printf '%s\n' "$_gr" || true
    fi
    local _sb="${ZBUILD_SCRATCH_ROOT:-$_sd}"
    [[ -n "$_sb" ]] && printf '%s\n' "${_sb%/}/scratch"
    # ADR-011 stores live under ~/.zbuild — but that path is a DEFAULT, not the
    # location. zbuild_layout_data_root's precedence (inlined in
    # core/event-bus/event-bus.sh, which deliberately sources almost nothing) is
    # ${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}, so the writer
    # FOLLOWS those two vars while this list used to name only the fallback.
    # They agree until something redirects the root — and
    # plugins/tool/test/plugin.sh redirects it on purpose
    # (ZBUILD_STATE_ROOT="$tmp/.zbuild-nested-state") to fence a nested run's
    # state. At that moment the engine's own event log became a stage violation,
    # which is the defect the event-bus exemption below already exists to
    # prevent for the unredirected case. Emit all three: additive, so an
    # override can never remove them.
    printf '%s\n' "$HOME/.zbuild"
    if [[ -n "${ZBUILD_STATE_ROOT:-}" ]]; then
        printf '%s\n' "$ZBUILD_STATE_ROOT"
    fi
    if [[ -n "${ZBUILD_DATA_ROOT:-}" ]]; then
        printf '%s\n' "$ZBUILD_DATA_ROOT"
    fi
    # The event bus's own files. With nothing pinned it falls back to an
    # ephemeral per-process dir under $TMPDIR (core/event-bus/event-bus.sh:37),
    # which resolves to /tmp on Linux where TMPDIR is unset — i.e. inside a
    # watched root. The engine writing its own event log during a dispatch is
    # not a stage writing out of bounds, and every emit_event on the path does
    # exactly that. /dev/null is the "JSONL only, no mirror" sentinel and has no
    # meaningful parent to allow.
    if [[ -n "${ZBUILD_EVENTS_DIR:-}" ]]; then
        printf '%s\n' "$ZBUILD_EVENTS_DIR"
    fi
    if [[ -n "${ZBUILD_EVENTS_JSONL:-}" && "${ZBUILD_EVENTS_JSONL}" != "/dev/null" ]]; then
        local _ejd="${ZBUILD_EVENTS_JSONL%/*}"
        [[ "$ZBUILD_EVENTS_JSONL" == */* ]] || _ejd="."
        printf '%s\n' "${_ejd:-/}"
    fi

    # Config additions (all tiers loaded — truly additive, not override).
    local _shipped="$_ZBUILD_WB_ROOT/config/write-boundary-allow.txt"
    local _user="${HOME}/.zbuild/write-boundary-allow.txt"
    local _env_cfg="${ZBUILD_WRITE_BOUNDARY_ALLOW:-}"
    for _cfg in "$_shipped" "$_user" "${_env_cfg:+$_env_cfg}"; do
        [[ -f "$_cfg" ]] || continue
        while IFS= read -r _line; do
            [[ -z "$_line" || "$_line" =~ ^# ]] && continue
            local _wbe=""; _wb_expand_line_v _wbe "$_line"
            printf '%s\n' "$_wbe"
        done < "$_cfg"
    done
}

# ─── write_boundary_sweep <marker_file> ─────────────────────────────────────
# Print paths of files written after <marker_file> in the watch locations.
write_boundary_sweep() {
    local _marker="$1"
    [[ -f "$_marker" ]] || return 0
    local _entry _path _depth
    # The watched folders of one depth are swept by one find (ADR-065 §5): it
    # ran once a folder, after every dispatch.
    local -a _wl=() _depths=()
    local -A _by_depth=()
    write_boundary_watch_list_v _wl
    for _entry in ${_wl[@]+"${_wl[@]}"}; do
        [[ -z "$_entry" || "$_entry" =~ ^# ]] && continue
        _path="${_entry%% maxdepth:*}"
        _path="${_path%% *}"
        _depth=3
        [[ "$_entry" =~ maxdepth:([0-9]+) ]] && _depth="${BASH_REMATCH[1]}"
        [[ -d "$_path" ]] || continue
        [[ -n "${_by_depth[$_depth]+x}" ]] || _depths+=("$_depth")
        _by_depth["$_depth"]+="$_path"$'\n'
    done
    local -a _paths=()
    for _depth in ${_depths[@]+"${_depths[@]}"}; do
        mapfile -t _paths <<< "${_by_depth[$_depth]%$'\n'}"
        # -type f: the sweep asks "did this stage drop a FILE where nothing
        # should be?" — the issue's own honesty argument for -maxdepth 1. A bare
        # directory entry cannot answer it. A directory's mtime changes whenever
        # ANY process creates a child inside it, and mtime does not carry
        # authorship, so directory hits are unattributable by construction: CI
        # flagged two other integration tests' mktemp -d dirs and a child
        # process's event dir, none of them written by the stage under check.
        # Restricting to regular files keeps the measured defect (a stage wrote
        # to /tmp) and drops the class that cannot be attributed.
        # A find that FAILS and a find that finds nothing are the same
        # observation once stderr and status are discarded — the fence reports
        # "clean" without having looked, and nothing records that it could not.
        #
        # Deliberately NOT fail-closed: find returns non-zero on a PARTIAL error
        # while still enumerating everything it could read, and on a real machine
        # `find $HOME -maxdepth 1` hits permission-denied on other users' entries
        # routinely. Halting on rc!=0 would resolve nearly every dispatch to
        # `broken` — terminal per verdict.sh:648-651. The defect is that the
        # failure is invisible, not that it is tolerated.
        local _ferr _frc
        # #2201: git's internals (.git/index.lock, packed refs, …) are written
        # by whatever process runs git — a concurrent test, a persist push — and
        # are never a stage's output. Blamed on the dispatching stage they made it
        # `broken`, which halts the run since #2197.
        _ferr="$(find "${_paths[@]}" -maxdepth "$_depth" -mindepth 1 \( -name .git -prune \) -o \( -type f -newer "$_marker" -print \) 2>&1 >&3)"
        _frc=$?
        if [[ $_frc -ne 0 ]]; then
            # Which folder failed (review #2475): each looked at again on its
            # own, its candidates already printed. Only on a failure.
            local _fp _fe _fr
            for _fp in "${_paths[@]}"; do
                if (( ${#_paths[@]} == 1 )); then _fe="$_ferr"; _fr=$_frc
                else
                    _fe="$(find "$_fp" -maxdepth "$_depth" -mindepth 1 \( -name .git -prune \) -o \( -type f -newer "$_marker" -print \) 2>&1 >/dev/null)"
                    _fr=$?
                fi
                (( _fr == 0 )) || _wb_report_degraded "sweep_failed" "path=$_fp" "rc=$_fr" "${_fe//$'\n'/ }"
            done
        fi
    done 3>&1
}

# ─── write_boundary_classify <candidate> <state_dir> <plugin_dir> ────────────
# Print: declared | allowed | violation
write_boundary_classify() { local _wbc; write_boundary_classify_v _wbc "$@"; printf '%s' "$_wbc"; }

# _wb_canon_v <var> <dir> — <dir> with every symlink resolved (pwd -P), or empty
# when it cannot be entered. Remembered for one check (write_boundary_check
# clears it): the same few directories are asked about for every file a stage
# wrote and every output it declares, each a `$( )` copy of the engine shell.
declare -gA _WB_CANON=()
_wb_canon_v() {
    if [[ -z "${_WB_CANON[$2]+x}" ]]; then
        _WB_CANON[$2]="$(cd "$2" 2>/dev/null && pwd -P)" || _WB_CANON[$2]=""
    fi
    printf -v "$1" '%s' "${_WB_CANON[$2]}"
}

# write_boundary_classify_v <var> <candidate> <state_dir> <plugin_dir> [allow]
# — the same, into <var>, with no subshell for the check's loop.
write_boundary_classify_v() {
    local -n _wbcv="$1"; shift
    local _cand="$1" _sd="${2:-}" _pd="${3:-}" _allow="${4:-}"

    # Resolve candidate to a canonical absolute path.
    # pwd -P, not pwd: on macOS /var is a symlink to /private/var, and the
    # allow roots arrive already canonicalised (git rev-parse --show-toplevel
    # returns /private/...). Bare pwd returns the LOGICAL path, so the candidate
    # and the root disagree and every in-place dispatch reports a false
    # violation. cleanup.sh:534-537 paid for this once already.
    # The directory and name by expansion, not dirname/basename: this runs for
    # every file a stage wrote and every output it declares (ADR-065 §5).
    local _cdir="${_cand%/*}" _cdc; [[ "$_cdir" == "$_cand" ]] && _cdir="."; _cdir="${_cdir:-/}"
    _wb_canon_v _cdc "$_cdir"
    local _cd="$_cand"; [[ -n "$_cdc" ]] && _cd="$_cdc/${_cand##*/}"

    # 1. Check declared outputs from plugin manifest.
    if [[ -n "$_pd" && -f "$_pd/manifest.yaml" ]]; then
        local _art="${_sd}/artifacts"
        local _rp _res
        while IFS=$'\t' read -r _rp _; do
            [[ -z "$_rp" ]] && continue
            _registry_resolve_output_path_v _res "$_rp" "$_sd" "$_art"
            local _rdir="${_res%/*}" _rdc; [[ "$_rdir" == "$_res" ]] && _rdir="."; _rdir="${_rdir:-/}"
            _wb_canon_v _rdc "$_rdir"
            local _cr="$_res"; [[ -n "$_rdc" ]] && _cr="$_rdc/${_res##*/}"
            local _dd="${_cr%/*}"; _dd="${_dd:-/}"
            if [[ "$_cd" == "$_cr" || "$_cd" == "${_dd}/"* ]]; then
                _wbcv=declared; return 0
            fi
        done < <(_registry_output_path_rows "$_pd/manifest.yaml")
    fi

    # 2. Check allowed areas.
    # The caller may hand in a precomputed allow list. write_boundary_allow_list
    # shells out to `git rev-parse --show-toplevel` when ZBUILD_REPO_ROOT is
    # unset, and the sweep can hand this function many candidates — recomputing
    # per candidate meant one git subprocess each. Computed here only when the
    # caller did not (direct callers, including the unit tests, pass nothing).
    [[ -z "$_allow" ]] && _allow="$(write_boundary_allow_list "$_sd")"
    local _ar _ca
    while IFS= read -r _ar; do
        [[ -z "$_ar" ]] && continue
        # An entry may name a FAMILY of files rather than a root. The Claude
        # CLI's own state file has an unbounded timestamped backup family
        # (.claude.json.backup-<stamp>), so no exact entry can cover it. The
        # directory part is canonicalised like every other root — on macOS /var
        # is a symlink to /private/var and the candidate arrives canonical — and
        # the pattern part is matched against it. Not a loophole: only entries
        # that actually carry a glob reach this arm.
        if [[ "$_ar" == *[*?]* ]]; then
            local _gd="${_ar%/*}" _gp="${_ar##*/}" _gc
            if [[ "$_gd" != "$_ar" && "$_gd" != *[*?]* ]]; then
                _wb_canon_v _gc "$_gd"; _gc="${_gc:-$_gd}"
                _ar="${_gc}/${_gp}"
            fi
            # The pattern must match the candidate ITSELF, and only within one
            # path segment: `*` in a [[ == ]] pattern also matches `/`, so a
            # bare `.claude.json*` match would hand over the whole subtree of a
            # directory named to fit it — `.claude.json.evil/secrets` reads as
            # allowed. Comparing the parent directories pins the glob to the
            # basename. A glob entry names files, not roots; an operator who
            # wants a subtree writes the root without a glob. An entry whose
            # DIRECTORY part carries a glob matches nothing here, which fails
            # closed — the safe direction for a fence.
            # shellcheck disable=SC2053  # the RHS glob is the point of this arm
            if [[ "$_cd" == $_ar && "${_cd%/*}" == "${_ar%/*}" ]]; then
                _wbcv=allowed; return 0
            fi
            continue
        fi
        _wb_canon_v _ca "$_ar"; _ca="${_ca:-$_ar}"
        # Candidate under an allowed root, OR the candidate is a strict ANCESTOR
        # of one. The ancestor arm is not a loophole: `find` reports directories,
        # and a directory's mtime changes when a child is created inside it — so
        # the state dir's own parent surfaces in the sweep whenever the state dir
        # lives under a watched root. That is the normal shape on Linux, where
        # TMPDIR is unset and everything lands under /tmp; the write it reflects
        # landed INSIDE an allowed root. A file can never be an ancestor, and a
        # genuinely stray directory (/tmp/newdir holding no allowed root) still
        # classifies as a violation.
        if [[ "$_cd" == "$_ca" || "$_cd" == "${_ca}/"* || "$_ca" == "${_cd}/"* ]]; then
            _wbcv=allowed; return 0
        fi
    done <<< "$_allow"

    _wbcv=violation
}
