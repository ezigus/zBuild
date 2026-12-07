#!/usr/bin/env bash
# plugins/agent/build/lib/records.sh — what build's own checks find, kept in
# its records file as every stage keeps a check's findings (#2677, #2678,
# ADR-077; zb_stage_findings_set).
#
# Build's model writes its change records and its answers in the record form
# (reply.sh); its checks — the step check, the trace check, the changes put
# back, the secret check (kept apart, check: secret) — keep what they find here:
# a finding of build's, kind change, closed by the check that raised it once it
# no longer finds it, on a try whose checks ran to the end.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_BUILD_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/stage-record-answers.sh
declare -F zb_stage_findings_set >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-record-answers.sh"

# _build_findings_set <artifact_dir> <all|add> <findings> [check] — a check's
# findings this try (<findings>: one a line, "<about><US><text>"; [check]:
# build-check, or secret) in build-records.json. `add`: none is closed (the
# checks did not run to the end). A write that fails sets _BUILD_REC_FAIL to
# what the status line says (zb_rec_status_line, in the library's words), rc 1.
_build_findings_set() {
    local art="${1%/}" rc=0 msg="" err keep=""
    _BUILD_REC_FAIL=""
    [[ -n "$art" ]] || return 0
    [[ "$2" == all ]] || keep=1
    err="${art%/*}/runtime/build-records.err"
    [[ -d "${err%/*}" ]] || err=/dev/null
    zb_stage_findings_set "$art/build-records.json" build "${_BUILD_PX:-BU}CHCK" "${4:-build-check}" change "${3:-}" "$keep" 2> "$err" || rc=$?
    (( rc == 0 )) && return 0
    [[ -r "$err" ]] && { IFS= read -r -d '' msg < "$err" || true; }
    declare -F zb_rec_status_line >/dev/null 2>&1 || {
        # shellcheck source=../../../../scripts/lib/record-render.sh
        source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
    }
    _BUILD_REC_FAIL="$(zb_rec_status_line "$rc" "$art/build-records.json" build "$msg")"
    return 1
}
