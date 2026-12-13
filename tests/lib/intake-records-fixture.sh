#!/usr/bin/env bash
# tests/lib/intake-records-fixture.sh — intake's requirement list as a later
# stage finds it (#2678): intake's own records file, made through intake's own
# reply path, never by hand.
#
# Sourced by tests; no set -euo pipefail.

# zb_test_requirements <dir> <list_json> — <dir>/intake-records.json holding
# the list ({requirements: [{id, text, limit?}], removed: [{id, text,
# reason}]}), made as intake makes it (#2678): the issue's texts kept by
# intake's writer, then a reply in the record form — each requirement a new
# record naming its part — taken by the shared take and held to intake's
# rules, and a second reply moving the removed ones. The list's ids must be the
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
      _zt_issue="$(jq -c '{title: "the issue", body: ([(.requirements // [])[], (.removed // [])[]] | map(.text | gsub("[\r\n]+"; " ")) | join("\n\n"))}' <<< "$list")" || exit 1
      _zt_texts=""; _ireq_texts_v _zt_texts "$_zt_issue"
      _ireq_texts_records_write "$dir/intake-records.json" "$_zt_texts" || exit 1
      _zt_reply="$(jq -r '[(.requirements // [])[], (.removed // [])[]] | to_entries[]
          | "\(.value.id | sub("-[0-9]+$"; "")): open — \(.value.text | gsub("[\r\n]+"; " "))\nsource: RQTEXT-1:\(.key + 2)"
            + (if .value.limit == true then "\nlimit: true" else "" end) + "\n"' <<< "$list")"
      _zt_rm="$(jq -r '(.removed // [])[] | "\(.id): removed — \(.reason // "removed")\n"' <<< "$list")"
      _IREQ_CALL=write _IREQ_FILE="$dir/intake-records.json" _IREQ_ISSUE="$(_ireq_issue_text "$_zt_issue")" _IREQ_NI="" _IREQ_LABELS=""
      _zt_st="{\"by\":\"intake\",\"prefix\":\"${_IREQ_PX:-RQ}\",\"creates\":[\"requirement\",\"finding\"]}"
      _zt_ask() { printf '%s\n' "$_zt_now"; }
      for _zt_now in "$_zt_reply" "$_zt_rm"; do
          [[ -n "${_zt_now//[[:space:]]/}" ]] || continue
          _zt_m=""; _zt_o=""; _zt_v=""
          _ireq_view_v _zt_m _zt_v "$dir/intake-records.json" _zt_o || exit 1
          zb_rec_reply_take "$dir/intake-records.json" "$_zt_m" "$_zt_st" _zt_ask "p" _ireq_hold > /dev/null || exit 1
      done
      _zt_want="$(jq -r '[(.requirements // [])[], (.removed // [])[]] | map(.id) | sort | join(" ")' <<< "$list")"
      _zt_got="$(jq -r '[.records[] | select(.kind == "requirement") | .id] | sort | join(" ")' "$dir/intake-records.json")"
      [[ "$_zt_want" == "$_zt_got" ]] || { printf 'zb_test_requirements: the list writes ids %s; the records file gives %s\n' "$_zt_want" "$_zt_got" >&2; exit 1; }
    ) >/dev/null || return 1
    [[ -s "$dir/intake-records.json" ]] || return 1
    printf '%s\n' "$dir/intake-records.json"
}

# zb_test_intake_result <dir> <issue text> [meta_json] — <dir>/intake-result.json
# as intake writes it on a pass (_intake_result_data_v, _intake_write_result):
# the issue text, and the input_fp, terms and issue ids [meta_json] carries
# (#2678: they are in intake's result, not its records). Prints the path.
zb_test_intake_result() {
    local dir="$1" text="$2" list="${3:-}" root
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs
      source "$root/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      _m="{}"; [[ -n "$list" ]] && _m="$(jq -c '{input_fp, terms, issue_ids} | with_entries(select(.value != null))' <<< "$list")"
      _d=""; _intake_result_data_v _d "$text" 1 null "" "[]" "[]" "$_m" && _intake_write_result "$dir" pass "took in the goal" "$_d" ) >/dev/null 2>&1
    printf '%s\n' "$dir/intake-result.json"
}

# zb_test_rules_object_source — the kinds' rules read from a copy whose
# requirement source is an object (ZBUILD_RECORD_RULES), for the tests that try
# the draws on a field of every JSON type: since #2678 no kind's field is one.
# Called before the record library is sourced.
zb_test_rules_object_source() {
    mkdir -p "$TEST_TEMP_DIR/rules" && cp "$REPO_ROOT"/config/records/*.json "$TEST_TEMP_DIR/rules/"
    jq '.fields.source.type = "object"' "$REPO_ROOT/config/records/requirement.json" > "$TEST_TEMP_DIR/rules/requirement.json"
    export ZBUILD_RECORD_RULES="$TEST_TEMP_DIR/rules"
}
