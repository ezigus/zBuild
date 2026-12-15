#!/usr/bin/env bash
# tests/unit/restore-outdated-records-test.sh — a saved records file whose maker
# no longer creates a kind it holds is not put back (audit D-2 review: intake's
# old issue-text records broke intake on every later run of an issue).
#
# RO1 [change] restored, a records file holding a kind its maker's stage file no
#     longer creates is dropped; one whose kinds its maker still creates is kept
# RO2 [change] (review) a maker whose stage file cannot be read: its file is kept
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
    printf 'id: %s\nkind: agent\nid_prefix: %s\nrecords:\n  creates: [%s]\noutputs:\n  - id: records\n    path: "${artifact_dir}/%s-records.json"\n    type: records.json@2\n' \
        "$1" "$2" "$3" "$1" > "$ZBUILD_PLUGINS_ROOT/$1/manifest.yaml"
    zb_test_stage_of "$ZBUILD_PLUGINS_ROOT/$1/manifest.yaml"
}
D="$TEST_TEMP_DIR/staging"; mkdir -p "$D"
_stage oldm OM "requirement, finding"; _stage keep KP "requirement"
( zb_rec_new_v _i "$D/oldm-records.json" oldm requirement OMREQ "a requirement" '{}' >/dev/null 2>&1
  zb_rec_new_v _i "$D/oldm-records.json" oldm finding OMFND "a finding" '{}' >/dev/null 2>&1
  zb_rec_new_v _i "$D/keep-records.json" keep requirement KPREQ "kept" '{}' >/dev/null 2>&1 )
assert_eq "[RO1] the old file holds both kinds" "requirement finding" "$(jq -r '[.records[].kind] | join(" ")' "$D/oldm-records.json" 2>/dev/null)"
# The stage changes: it no longer creates findings.
_stage oldm OM "requirement"

print_test_section "RO1: restored"
( _artifact_persist_drop_outdated_records "$D" )
assert_file_not_exists "[RO1] a file holding a kind its maker no longer creates is not put back" "$D/oldm-records.json"
assert_file_exists "[RO1] ...one its maker can still write is" "$D/keep-records.json"

print_test_section "RO2: a stage file that cannot be read"
_artifact_persist_drop_outdated_records "$D" >/dev/null 2>&1   # loads the index here
_m=""; _inputs_stage_manifest_v _m keep
chmod a-r "$_m"
( _artifact_persist_drop_outdated_records "$D" )
chmod u+r "$_m"
assert_file_exists "[RO2] its records are kept: nothing is known about what it creates" "$D/keep-records.json"

print_test_results
exit $((FAIL > 0))
