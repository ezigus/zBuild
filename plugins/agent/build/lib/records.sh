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
# shellcheck source=../../../../scripts/lib/stage-readers.sh
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-readers.sh"

# _build_findings_about_v <var> <artifact_dir> <findings> — each finding that
# names no record gets the records it is about (audit D5/F22, decided with the
# user 2026-12-10: never none): one naming a file ("<file>:" or "at <file>")
# held by a change record, those change records; one naming a test file that a
# test record holds ("<file> still fails"), that test record; any other, the
# first design step of this try (_BUILD_STEP_IDS): one finding, one record. One jq over its own records and
# the records files the input index names (F29);
# a records file it cannot read is rc 1, named in _BUILD_REC_FAIL.
_build_findings_about_v() {
    local -n _bfa="$1"; local art="${2%/}"
    local -a rf=()
    [[ "$3" == *$'\n\x1f'* || "$3" == $'\x1f'* ]] || { _bfa="$3"; return 0; }
    # Its own file it reads itself; others' only through the input index (F29).
    local -a _bc=(); zb_stage_index_records_v _bc "$art" || { _BUILD_REC_FAIL="$_ZB_ABOUT_WHY"; return 1; }
    zb_stage_records_only_v rf "$art/build-output.json" ${_bc[@]+"${_bc[@]}"}
    # With none, jq reads /dev/null: never stdin.
    (( ${#rf[@]} )) || rf=(/dev/null)
    # Changes and tests read with their makers' readers (ADR-077).
    zb_reader_load change && zb_reader_load test || { _BUILD_REC_FAIL="a records reader cannot be loaded"; return 1; }
    _bfa="$(jq -rn --arg items "$3" --arg steps "${_BUILD_STEP_IDS:- }" "$ZB_CHANGE_JQ$ZB_TEST_JQ"'
        ([inputs | objects | (.records // [])[]? | objects]) as $all
        | ($steps | split(" ") | map(select(. != ""))) as $st
        | [$items | split("\n")[] | select(. != "") | split("\u001f") | .[0] as $a | (.[1:] | join(" ")) as $t
           | if $a != "" then "\($a)\u001f\($t)"
             else ([$all[] | select(ch) | select(any(ch_files[]; . as $x | $t | contains(" at \($x)") or contains(" \($x):") or startswith("\($x)"))) | .id]) as $ch
             | ([$all[] | select(ts) | select(ts_file as $x | $x != "" and ($t | contains("\($x) still fails"))) | .id]) as $ts
             | (if ($ts | length) > 0 then $ts elif ($ch | length) > 0 then $ch else $st[0:1] end) as $ab
             | "\($ab | join(" "))\u001f\($t)" end] | join("\n")' ${rf[@]+"${rf[@]}"} 2>/dev/null)" || {
        # A file it cannot read is named, never read as "about nothing".
        _BUILD_REC_FAIL="what a finding is about could not be read"
        zb_stage_records_bad ${rf[@]+"${rf[@]}"} && _BUILD_REC_FAIL="$_ZB_ABOUT_WHY"
        return 1; }
    [[ -z "$_bfa" ]] || _bfa+=$'\n'
}

# _build_findings_set <artifact_dir> <all|add> <findings> [check] — a check's
# findings this try (<findings>: one a line, "<about><US><text>"; [check]:
# change-check, or secret) in build-output.json. `add`: none is closed (the
# checks did not run to the end). A write that fails sets _BUILD_REC_FAIL to
# what the status line says (zb_rec_status_line, in the library's words), rc 1.
_build_findings_set() {
    local art="${1%/}" rc=0 msg="" err keep=""
    _BUILD_REC_FAIL=""
    [[ -n "$art" ]] || return 0
    [[ "$2" == all ]] || keep=1
    err="${art%/*}/runtime/build-records.err"
    [[ -d "${err%/*}" ]] || err=/dev/null
    local items="${3:-}"
    [[ -z "$items" ]] || _build_findings_about_v items "$art" "$items" || return 1
    # was: the check's former name, whose findings in earlier records are its own.
    local ck="${4:-change-check}" was="${4:-change-check}"
    [[ "$ck" == change-check ]] && was=build-check
    zb_stage_findings_set "$art/build-output.json" build "${_BUILD_PX:-BU}CHCK" "$ck" change "$items" "$keep" "$was" 2> "$err" || rc=$?
    (( rc == 0 )) && return 0
    [[ -r "$err" ]] && { IFS= read -r -d '' msg < "$err" || true; }
    declare -F zb_rec_status_line >/dev/null 2>&1 || {
        # shellcheck source=../../../../scripts/lib/record-render.sh
        source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-render.sh"
    }
    _BUILD_REC_FAIL="$(zb_rec_status_line "$rc" "$art/build-output.json" build "$msg")"
    return 1
}
