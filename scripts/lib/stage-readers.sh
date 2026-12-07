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
declare -gA _ZB_READER_DONE=()

# zb_reader_load <kind> — load the reader of <kind>'s records, once a process:
# the one the engine handed on, else (a test, the command line, a hook the
# engine hands nothing) the one the manifest of the stage that creates the kind
# declares, read with no process; when self-grading, the run's tree's copy of
# it. rc 1 when no stage declares one.
zb_reader_load() {
    local kind="$1" f="" e m rel cr root
    [[ -n "${_ZB_READER_DONE[$kind]+x}" ]] && return 0
    for e in ${ZBUILD_STAGE_READERS:-}; do [[ "${e%%=*}" == "$kind" ]] && { f="${e#*=}"; break; }; done
    if [[ -z "$f" ]]; then
        declare -F zb_manifest_records_reader_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/manifest-records.sh"
        # The engine's plugins: a snapshot of the libraries (self-grading) is
        # not beside them, so the bootstrapped engine root comes first.
        root="${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_PLUGIN_ROOT:+$_ZBUILD_PLUGIN_ROOT/plugins}}"
        root="${root:-${BASH_SOURCE[0]%/*}/../../plugins}"
        for m in "$root"/*/*/manifest.yaml; do
            [[ -f "$m" ]] || continue
            cr=""; zb_manifest_records_v cr "$m" creates
            [[ " $cr " == *" $kind "* ]] || continue
            rel=""; zb_manifest_records_reader_v rel "$m"
            [[ -n "$rel" && "$rel" != /* && "/$rel/" != *"/../"* ]] && { f="${m%/manifest.yaml}/$rel"; break; }
        done
    fi
    # Self-grading (ZBUILD_CONTRACT_LIB_DIR, #963): a reader is read from the
    # run's own tree, as the contract's libraries are, so a change to a reader
    # grades its own run.
    if [[ -n "${ZBUILD_CONTRACT_LIB_DIR:-}" && -n "${ZBUILD_REPO_ROOT:-}" && "$f" == */plugins/*/*/* ]]; then
        rel="plugins/${f##*/plugins/}"
        [[ -f "$ZBUILD_REPO_ROOT/$rel" ]] && f="$ZBUILD_REPO_ROOT/$rel"
    fi
    [[ -n "$f" && -f "$f" ]] || return 1
    # shellcheck source=/dev/null
    source "$f" || return 1
    _ZB_READER_DONE[$kind]=1
}
