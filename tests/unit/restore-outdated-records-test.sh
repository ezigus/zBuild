#!/usr/bin/env bash
# tests/unit/restore-outdated-records-test.sh — a saved record of a kind its
# maker no longer creates is not put back (audit D-2 review: intake's old
# issue-text records broke intake on every later run of an issue).
#
# RO1 [change] (rewritten in D-3, decided with the user 2026-12-15: no id is
#     given twice) restored, a records file keeps its records of the kinds its
#     maker still creates and its numbering; only those of a kind it no longer
#     creates are dropped; a file whose kinds its maker still creates is unchanged
# RO2 [change] (review) a maker whose stage file cannot be read: its file is kept
# RO3 [change] (D-3) the files are the run's records outputs, never found by a
#     file name: a file no stage of the run declares is not touched
# RO4 [change] (D-3 review, SRE) a restored file its maker cannot use (a
#     finding in the form before A2) is not put back, and the restore says so
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

print_test_header "a saved records file its maker can no longer write is not put back"
setup_test_env "restore-outdated-records"
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins" ZBUILD_RUN_ID=r ZBUILD_STAGE_TRY=1
_stage() {   # <id> <prefix> <creates>
    mkdir -p "$ZBUILD_PLUGINS_ROOT/$1"
    printf 'id: %s\nkind: agent\nid_prefix: %s\nrecords:\n  creates: [%s]\noutputs:\n  - id: %s_records\n    path: "${artifact_dir}/%s-records.json"\n    type: records.json@2\n' \
        "$1" "$2" "$3" "$1" "$1" > "$ZBUILD_PLUGINS_ROOT/$1/manifest.yaml"
    zb_test_stage_of "$ZBUILD_PLUGINS_ROOT/$1/manifest.yaml"
}
D="$TEST_TEMP_DIR/staging/artifacts"; mkdir -p "$D"
export ZBUILD_INPUTS_FLOW="oldm keep"
_stage oldm OM "requirement, finding"; _stage keep KP "requirement"; _stage gone GN "finding"
( zb_rec_new_v _i "$D/oldm-records.json" oldm requirement OMREQ "a requirement" '{}' >/dev/null 2>&1
  zb_rec_new_v _i "$D/oldm-records.json" oldm finding OMFND "a finding" '{}' >/dev/null 2>&1
  zb_rec_new_v _i "$D/keep-records.json" keep requirement KPREQ "kept" '{}' >/dev/null 2>&1
  zb_rec_new_v _i "$D/gone-records.json" gone finding GNFND "not in the run" '{}' >/dev/null 2>&1 )
_stage gone GN "requirement"   # gone no longer creates findings, and is not in the run
_keep0="$(cat "$D/keep-records.json")"
assert_eq "[RO1] the old file holds both kinds" "requirement finding" "$(jq -r '[.records[].kind] | join(" ")' "$D/oldm-records.json" 2>/dev/null)"
# The stage changes: it no longer creates findings.
_stage oldm OM "requirement"

print_test_section "RO1: restored"
( _artifact_persist_drop_outdated_records "$D" )
assert_eq "[RO1] the file is kept, with only the records of kinds its maker still creates" "OMREQ-1" \
    "$(jq -r '[.records[].id] | join(" ")' "$D/oldm-records.json" 2>/dev/null)"
assert_eq "[RO1] ...and its numbering: the dropped record's id is never given again" "2" \
    "$(jq -r '.next.OMFND // 0' "$D/oldm-records.json" 2>/dev/null)"
assert_eq "[RO1] a file whose kinds its maker still creates is unchanged" "$_keep0" "$(cat "$D/keep-records.json")"
assert_eq "[RO3] a file no stage of the run declares is not touched" "GNFND-1" \
    "$(jq -r '[.records[].id] | join(" ")' "$D/gone-records.json" 2>/dev/null)"

print_test_section "RO2: a stage file that cannot be read"
_artifact_persist_drop_outdated_records "$D" >/dev/null 2>&1   # loads the index here
_m=""; _inputs_stage_manifest_v _m keep
chmod a-r "$_m"
( _artifact_persist_drop_outdated_records "$D" )
chmod u+r "$_m"
assert_file_exists "[RO2] its records are kept: nothing is known about what it creates" "$D/keep-records.json"

print_test_section "RO4: a file in the form before A2"
export ZBUILD_INPUTS_FLOW="pre"; _stage pre PR "finding"
( zb_rec_new_v _i "$D/pre-records.json" pre finding PRFND "an old finding" '{}' >/dev/null 2>&1 )
jq '.records[0].fields.kinds = ["change"]' "$D/pre-records.json" > "$D/pre.tmp" && mv "$D/pre.tmp" "$D/pre-records.json"
_ro4="$( ( _artifact_persist_drop_outdated_records "$D" ) 2>&1 )"
assert_eq "[RO4] its maker could not use it: it is not put back" "no" "$([[ -e "$D/pre-records.json" ]] && echo yes || echo no)"
assert_contains "[RO4] ...and the restore says so, naming the file" "$_ro4" "pre-records.json"

print_test_results
exit $((FAIL > 0))
