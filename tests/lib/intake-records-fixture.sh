#!/usr/bin/env bash
# tests/lib/intake-records-fixture.sh — intake's requirement list as a later
# stage finds it (#2678): intake's own records file, written with intake's own
# writer (_ireq_records_write), never by hand.
#
# Sourced by tests; no set -euo pipefail.

# zb_test_requirements <dir> <list_json> — <dir>/intake-records.json holding
# the list ({requirements: [{id, text, limit?}], removed: [{id, text,
# reason}]}), in a subshell so intake's definitions stay out of the caller.
# Prints the file's path; rc 1 when it could not be written.
zb_test_requirements() {
    local dir="$1" list="$2" root
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( source "$root/plugins/agent/intake/lib/records.sh" >/dev/null 2>&1
      _ireq_records_write "$dir/intake-records.json" "$list" ) >/dev/null 2>&1 \
        && [[ -s "$dir/intake-records.json" ]] || return 1
    printf '%s\n' "$dir/intake-records.json"
}

# zb_test_intake_list <artifact_dir> [out] — the list intake wrote, read back
# from its records file with intake's own reader (_ireq_records_list_v), into
# [out] (default: <TEST_TEMP_DIR or artifact_dir>/intake-list.json), so a test
# reads .requirements / .removed as before. Prints the path; an empty file when
# intake wrote no list.
zb_test_intake_list() {
    local art="$1" out="${2:-${TEST_TEMP_DIR:-$1}/intake-list.json}" root
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    ( source "$root/plugins/agent/intake/lib/records.sh" >/dev/null 2>&1
      _l=""; _ireq_records_list_v _l "$art/intake-records.json"; printf '%s' "$_l" ) > "$out" 2>/dev/null
    printf '%s\n' "$out"
}

# zb_test_intake_result <dir> <issue text> [list_json] — <dir>/intake-result.json
# as intake writes it on a pass (_intake_result_data_v, _intake_write_result):
# the issue text, and the list's input_fp, terms and issue ids when [list_json]
# carries them (#2678: they are in intake's result, not its records). Prints
# the path.
zb_test_intake_result() {
    local dir="$1" text="$2" list="${3:-}" root
    root="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"
    mkdir -p "$dir"
    ( source "$root/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      _m="{}"; [[ -n "$list" ]] && _intake_req_meta_v _m "$list"
      _d=""; _intake_result_data_v _d "$text" 1 null "" "[]" "[]" "$_m" && _intake_write_result "$dir" pass "took in the goal" "$_d" ) >/dev/null 2>&1
    printf '%s\n' "$dir/intake-result.json"
}

# zb_test_seed_last <artifact_dir> — the list on stdin ({requirements,
# removed, input_fp?, terms?, issue_ids?}) as the last run left it: intake's
# records (a fresh file) and its result's meta, both by intake's own writers.
zb_test_seed_last() {
    local art="$1" list; list="$(cat)"
    rm -f "$art/intake-records.json"
    zb_test_requirements "$art" "$list" >/dev/null || { printf 'zb_test_seed_last: intake could not write the list: %s\n' "$list" >&2; return 1; }
    zb_test_intake_result "$art" "x" "$list" >/dev/null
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
