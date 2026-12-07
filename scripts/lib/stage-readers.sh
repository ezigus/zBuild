#!/usr/bin/env bash
# scripts/lib/stage-readers.sh — how a stage reads another stage's records:
# with the creator's own reader (decided with the user 2026-12-07; ADR-077).
#
# A stage whose records carry meaning of their own keeps its reader in its own
# plugin and declares it in its manifest (records: reader: <file>). The engine
# hands every stage each flow stage's reader, keyed by kind: in the input index
# (readers) and, to read with no process, in ZBUILD_STAGE_READERS ("kind=path
# ..."). This file knows no stage.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_STAGE_READERS_LOADED:-}" ]] && return 0
_ZB_STAGE_READERS_LOADED=1
declare -gA _ZB_READER_DONE=() _ZB_READER_MAP=()   # key -> 1 loaded, 0 failed (fails every call); key -> reader
_ZB_READER_MAP_BUILT=""

# Every reader the manifests declare, key -> path, read once a process: the
# fallback when nothing is handed on (a hook other than run, a test).
_zb_reader_map_build() {
    [[ -n "$_ZB_READER_MAP_BUILT" ]] && return 0
    _ZB_READER_MAP_BUILT=1
    local root m rs k p
    declare -F zb_manifest_readers_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/manifest-records.sh"
    # The engine's plugins: a snapshot of the libraries (self-grading) is not
    # beside them, so the bootstrapped engine root comes first.
    root="${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_PLUGIN_ROOT:+$_ZBUILD_PLUGIN_ROOT/plugins}}"
    root="${root:-${_ZBUILD_ROOT:+$_ZBUILD_ROOT/plugins}}"
    root="${root:-${BASH_SOURCE[0]%/*}/../../plugins}"
    for m in "$root"/*/*/manifest.yaml; do
        [[ -f "$m" ]] || continue
        rs=""; zb_manifest_readers_v rs "$m" || continue
        while read -r _ k p; do
            [[ -n "$k" && -z "${_ZB_READER_MAP[$k]:-}" ]] && _ZB_READER_MAP[$k]="$p"
        done <<< "$rs"
    done
}
# The kinds whose reader did not load, space separated: the dispatch runs no
# hook of a stage with one (core/plugin-registry/hook-call-once.sh), so a
# reader that did not load never reads as no records.
_ZB_READER_ERRORS="${_ZB_READER_ERRORS:-}"

# zb_reader_load <key> — load the reader of a kind's records or of a named
# result, once a process:
# the one the engine handed on (ZBUILD_STAGE_READERS, kind=path, one a line),
# else (a test, the command line, a hook the engine hands nothing, a handed
# file gone) the one the manifest of the stage that creates the kind declares,
# read with no process; when self-grading, the run's tree's copy of it. rc 1,
# named on stderr and in _ZB_READER_ERRORS, when none loads.
zb_reader_load() {
    local kind="$1" f="" e rel
    case "${_ZB_READER_DONE[$kind]:-}" in 1) return 0 ;; 0) return 1 ;; esac
    while IFS= read -r e; do [[ "${e%%=*}" == "$kind" ]] && { f="${e#*=}"; break; }; done <<< "${ZBUILD_STAGE_READERS:-}"
    [[ -n "$f" && -f "$f" ]] || f=""
    if [[ -z "$f" ]]; then
        _zb_reader_map_build
        f="${_ZB_READER_MAP[$kind]:-}"
    fi
    # Self-grading (ZBUILD_CONTRACT_LIB_DIR, #963): where this file itself came
    # from the snapshot (the stages that grade with the contract's libraries:
    # design, test), a reader is read from the run's own tree, so a
    # change to a reader grades its own run. A stage on the engine's own
    # libraries (build, pr-open, issue-acceptance) keeps the engine's reader.
    if [[ -n "${ZBUILD_CONTRACT_LIB_DIR:-}" && -n "${ZBUILD_REPO_ROOT:-}" && "$f" == */plugins/*/*/* \
          && "${BASH_SOURCE[0]%/*}" == "${ZBUILD_CONTRACT_LIB_DIR%/}" ]]; then
        rel="plugins/${f##*/plugins/}"
        [[ -f "$ZBUILD_REPO_ROOT/$rel" ]] && f="$ZBUILD_REPO_ROOT/$rel"
    fi
    # shellcheck source=/dev/null
    if [[ -n "$f" && -f "$f" ]] && source "$f"; then
        _ZB_READER_DONE[$kind]=1; return 0
    fi
    _ZB_READER_DONE[$kind]=0; _ZB_READER_ERRORS+=" $kind"
    printf 'zb_reader_load: the reader for %s did not load (%s)\n' "$kind" "${f:-no stage declares one}" >&2
    return 1
}
