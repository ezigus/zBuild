#!/usr/bin/env bash
# tests/lib/intake-records-fixture.sh — intake's requirement list as a later
# stage finds it (#2678): intake's own records file, made through intake's own
# reply path, never by hand.
#
# Sourced by tests; no set -euo pipefail.

# zb_test_requirements <dir> <list_json> — <dir>/intake-output.json holding
# the list ({requirements: [{id, text, limit?}], removed: [{id, text,
# reason}]}), made as intake makes it (#2678): the issue's texts kept by
# hydrate's writer in <dir>/hydrate-output.json (audit D2/D3), then a reply in the record form — each requirement a new
# record naming its part — taken by the shared take and held to intake's
# rules, and a second reply moving the removed ones; intake's holds on the
# text, as intake states it. The list's ids must be the
# ones the records file gives (each code's numbers 1, 2, … in order): one that
# is not fails the fixture, naming it. In a subshell so intake's definitions
# stay out of the caller. Prints the file's path; rc 1 when it could not be
# written.
zb_test_requirements() {
    local dir="$1" list="$2" root
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs
      source "$root/plugins/agent/intake/plugin.sh" >/dev/null 2>&1 || exit 1
      source "$root/plugins/tool/hydrate/lib/texts.sh" >/dev/null 2>&1 || exit 1
      _zt_issue="$(jq -c '{title: "the issue", body: ([(.requirements // [])[], (.removed // [])[]] | map(.text | gsub("[\r\n]+"; " ")) | join("\n\n"))}' <<< "$list")" || exit 1
      ( export ZBUILD_CURRENT_STAGE=hydrate; _hydrate_texts_write "$dir/hydrate-output.json" "$_zt_issue" ) || exit 1
      _ireq_rejudge_write "$dir/intake-output.json" "$dir/hydrate-output.json" || exit 1
      # Each requirement's source is the text now in force (an earlier one is superseded).
      _zt_tx="$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current") | .id][0] // empty' "$dir/hydrate-output.json")"
      [[ -n "$_zt_tx" ]] || exit 1
      _zt_reply="$(jq -r --arg tx "$_zt_tx" '[(.requirements // [])[], (.removed // [])[]] | to_entries[]
          | "\(.value.id | sub("-[0-9]+$"; "")): open — \(.value.text | gsub("[\r\n]+"; " "))\nsource: \($tx):\(.key + 2)"
            + (if .value.limit == true then "\nlimit: true" else "" end) + "\n"' <<< "$list")"
      _zt_rm="$(jq -r '(.removed // [])[] | "\(.id): removed — \(.reason // "removed")\n"' <<< "$list")"
      export ZBUILD_ROUTE_CALL=main; _IREQ_FILE="$dir/intake-output.json" _IREQ_TEXTS="$dir/hydrate-output.json" _IREQ_ISSUE="$(_ireq_issue_text "$_zt_issue")" _IREQ_NI="" _IREQ_LABELS=""
      _zt_st="{\"by\":\"intake\",\"prefix\":\"${_IREQ_PX:-RQ}\",\"creates\":[\"requirement\",\"finding\"]}"
      _zt_ask() { printf '%s\n' "$_zt_now"; }
      for _zt_now in "$_zt_reply" "$_zt_rm"; do
          [[ -n "${_zt_now//[[:space:]]/}" ]] || continue
          _zt_m=""; _zt_o=""; _zt_v=""
          _ireq_view_v _zt_m _zt_v "$dir/intake-output.json" _zt_o || exit 1
          zb_rec_reply_take "$dir/intake-output.json" "$_zt_m" "$_zt_st" _zt_ask "p" _ireq_hold > /dev/null || exit 1
      done
      # Intake states holds on the text it took in (audit D2/D3).
      _ireq_texts_hold "$dir/intake-output.json" "$dir/hydrate-output.json" || exit 1
      _zt_want="$(jq -r '[(.requirements // [])[], (.removed // [])[]] | map(.id) | sort | join(" ")' <<< "$list")"
      _zt_got="$(jq -r '[.records[] | select(.kind == "requirement") | .id] | sort | join(" ")' "$dir/intake-output.json")"
      [[ "$_zt_want" == "$_zt_got" ]] || { printf 'zb_test_requirements: the list writes ids %s; the records file gives %s\n' "$_zt_want" "$_zt_got" >&2; exit 1; }
    ) >/dev/null || return 1
    [[ -s "$dir/intake-output.json" ]] || return 1
    printf '%s\n' "$dir/intake-output.json"
}

# zb_test_issue_texts <dir> <issue_json> — <dir>/hydrate-output.json holding
# the issue's texts ({title, body}) as hydrate keeps them (audit D2/D3), made by
# hydrate's own writer; an issue that changed is a new text, the old one
# superseded. Prints the path; rc 1 when it could not be written.
zb_test_issue_texts() {
    local dir="$1" root
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( export ZBUILD_CURRENT_STAGE=hydrate; unset ZBUILD_STAGE_FILE
      source "$root/plugins/tool/hydrate/lib/texts.sh" >/dev/null 2>&1 || exit 1
      _HYDRATE_PX=HY _hydrate_texts_write "$dir/hydrate-output.json" "$2" ) >/dev/null 2>&1 || return 1
    printf '%s\n' "$dir/hydrate-output.json"
}

# zb_test_intake_result <dir> <issue text> [meta_json] — <dir>/intake-output.json
# as intake writes it on a pass (_intake_result_data_v, _intake_write_result):
# the issue text, and the input_fp and issue ids [meta_json] carries
# (#2678: they are in intake's result, not its records). Prints the path.
zb_test_intake_result() {
    local dir="$1" text="$2" list="${3:-}" root
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs
      source "$root/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      _m="{}"; [[ -n "$list" ]] && _m="$(jq -c '{input_fp, issue_ids} | with_entries(select(.value != null))' <<< "$list")"
      _d=""; _intake_result_data_v _d "$text" 1 null "" "$_m" && _intake_write_result "$dir" pass "took in the goal" "$_d" ) >/dev/null 2>&1
    printf '%s\n' "$dir/intake-output.json"
}

# zb_test_rules_object_source — the kinds' rules read from a copy whose
# requirement source is an object (ZBUILD_RECORD_RULES), for the tests that try
# the draws on a field of every JSON type: since #2678 no kind's field is one.
# Called before the record library is sourced.
zb_test_rules_object_source() {
    mkdir -p "$TEST_TEMP_DIR/rules" && zb_test_record_rules "$TEST_TEMP_DIR/rules"
    jq '.fields.source.type = "object"' "$(zb_test_rule_file requirement)" > "$TEST_TEMP_DIR/rules/requirement.json"
    export ZBUILD_RECORD_RULES="$TEST_TEMP_DIR/rules"
}

# zb_test_intake_holds <prompt> — what a model that finds nothing wrong answers
# intake's check (audit E, F15): holds on each requirement Records marks
# answer this (a record with its source: field). A stand-in, never intake's
# own code: it reads only the prompt the model is sent.
zb_test_intake_holds() {
    local l
    while IFS= read -r l; do
        [[ "$l" =~ ^-\ ([A-Z0-9]+-[0-9]+)\ \([^\)]*answer\ this[^\)]*\):\ .*\;\ source:\  ]] && printf '%s: holds — it holds\n\n' "${BASH_REMATCH[1]}"
    done <<< "$1"
    return 0
}

# zb_test_intake_blocks <dir> [issue json] — intake's blocks as its dispatch
# writes them, for a test that calls intake's writing or check functions
# directly: its own output in <dir> (ADR-067 §2) and, given the issue, the
# issue's text records written there first (zb_test_issue_texts) and in its
# inputs, handed on by the engine's own writer from a run folder in <dir>
# that holds a copy of them, made at each call.
zb_test_intake_blocks() {
    export ZBUILD_CURRENT_STAGE=intake ZBUILD_ARTIFACT_DIR="$1"
    local _ix=""
    if [[ -n "${2:-}" ]]; then
        zb_test_issue_texts "$1" "$2" > /dev/null || return 1
        mkdir -p "$1/run/artifacts" || return 1
        cp "$1/hydrate-output.json" "$1/run/artifacts/hydrate-output.json" || return 1
        zb_test_stage_index "$1/run/ix.json" "hydrate_output=$1/run/artifacts/hydrate-output.json" || return 1
        _ix="$1/run/ix.json"
    fi
    ZBUILD_STAGE_INPUTS="$_ix" zb_test_dispatch_blocks intake "${1%/*}"
}

# zb_test_intake_run <state_file> — intake_run as its dispatch runs it: the
# engine's blocks written first (ADR-067 §2), hydrate run before it, its
# output in intake's inputs.
zb_test_intake_run() {
    local -x ZBUILD_CURRENT_STAGE=intake
    zb_test_stage_index "${1%/*}/intake-ix.json" "${1%/*}/artifacts" || return 1
    local -x ZBUILD_STAGE_INPUTS="${1%/*}/intake-ix.json"
    zb_test_dispatch_blocks intake "${1%/*}" hydrate || return 1
    intake_run intake "$1"
}

# zb_test_repo_holds <prompt> — what a model that finds nothing wrong answers
# intake's repository check (audit E): holds on each record Records marks
# answer this. A stand-in: it reads only the prompt the model is sent.
zb_test_repo_holds() {
    local l
    while IFS= read -r l; do
        [[ "$l" =~ ^-\ ([A-Z0-9]+-[0-9]+)\ \([^\)]*answer\ this[^\)]*\):\  ]] && printf '%s: holds — still needed\n\n' "${BASH_REMATCH[1]}"
    done <<< "$1"
    return 0
}
