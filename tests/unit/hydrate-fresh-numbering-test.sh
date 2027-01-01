#!/usr/bin/env bash
# tests/unit/hydrate-fresh-numbering-test.sh — a run that starts from nothing
# keeps each stage's record numbering from the saved work, and nothing else of
# it (ADR-077 §4, ADR-021 §6 §7): no number is given twice, so a new record is
# never taken for the one an earlier test was written for.
#
# FN1 [no resume] a run started with --no-resume: the saved records file is put
#     back holding no record and no result, and the next record its maker
#     writes takes the number after the highest its code had; no other saved
#     output is put back
# FN2 [other code] a new run whose saved work was taken at other code: the same
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../plugins/tool/hydrate/plugin.sh
source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"

print_test_header "a run that starts from nothing keeps each stage's record numbering"
setup_test_env "zb-hydrate-fresh-numbering"

_ZB_ID="$(zb_test_issue)"
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch" ZBUILD_RUN_ID=r ZBUILD_STAGE_TRY=1
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
mkdir -p "$ZBUILD_STAGE_SCRATCH" "$ZBUILD_EVENTS_DIR"
# Hydrate reads the issue on every run: GitHub, faked.
# shellcheck source=../lib/gh-issue-fake.sh
source "$REPO_ROOT/tests/lib/gh-issue-fake.sh"; _set_gh_mock "an issue" "its body" 0

# One stage of the run, mk, whose records file is its output.
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins" ZBUILD_INPUTS_FLOW="mk"
mkdir -p "$ZBUILD_PLUGINS_ROOT/mk"
printf 'id: mk\nkind: agent\nid_prefix: MK\nrecords:\n  creates: [requirement]\noutputs:\n  - id: mk_records\n    path: "${artifact_dir}/mk-output.json"\n    type: stage-output.json@1\n' \
    > "$ZBUILD_PLUGINS_ROOT/mk/manifest.yaml"
zb_test_stage_of "$ZBUILD_PLUGINS_ROOT/mk/manifest.yaml"

# Real repositories and a real bare remote: the subject is what git holds.
_REMOTE="$TEST_TEMP_DIR/remote.git"; _AUTHOR="$TEST_TEMP_DIR/author"
git init -q --bare "$_REMOTE" 2>/dev/null
mkdir -p "$_AUTHOR"
(
    cd "$_AUTHOR" || exit 1
    git init -q -b main .
    git config user.email t@e.st; git config user.name t
    git remote add origin "$_REMOTE"
    : > f; git add f; git commit -q -m init
    git push -q -u origin main
) >/dev/null 2>&1

# The earlier run: mk wrote three records and its result, and a plan was kept.
_A="$TEST_TEMP_DIR/author-state/artifacts"; mkdir -p "$_A"
( for _t in one two three; do zb_rec_new_v _i "$_A/mk-output.json" mk requirement MKREQ "requirement $_t" '{}' >/dev/null 2>&1; done
  stage_result_write "$_A/mk-output.json" pass "three requirements" '{}' >/dev/null 2>&1 )
printf 'prior plan\n' > "$_A/plan.json"
assert_eq "[SETUP] the saved file holds three records and its result" "MKREQ-1 MKREQ-2 MKREQ-3|pass" \
    "$(jq -r '([.records[].id] | join(" ")) + "|" + (.outcome // "")' "$_A/mk-output.json" 2>/dev/null)"
_seed_rc=0
( cd "$_AUTHOR" && ZBUILD_REPO_ROOT="$_AUTHOR" _artifact_persist_snapshot "${_A%/*}" "$_ZB_ID" \
    && _artifact_persist_push "$_ZB_ID" ) >"$TEST_TEMP_DIR/seed.log" 2>&1 || _seed_rc=$?
assert_exit_code "[SETUP] the earlier run saved and pushed" "0" "$_seed_rc"

_clone() {
    git clone -q --branch main "$_REMOTE" "$1" 2>/dev/null
    git -C "$1" config user.email t@e.st; git -C "$1" config user.name t
}
# _hydrate <clone> <state> [resume] — one run's hydrate, in the clone.
_hydrate() {
    mkdir -p "$2/artifacts"; : > "$ZBUILD_EVENTS_JSONL"
    ( cd "$1" && ZBUILD_RESUME="${3:-1}" ZBUILD_REPO_ROOT="$1" ZBUILD_ISSUE_NUMBER="$_ZB_ID" ZBUILD_STATE_DIR="$2" \
        ZBUILD_ARTIFACT_DIR="$2/artifacts" hydrate_run hydrate "" ) >/dev/null 2>&1 || true
}
# _fresh <label> <state> — what a run that starts from nothing holds.
_fresh() {
    local f="$2/artifacts/mk-output.json" id=""
    assert_eq "[$1] the saved records file holds no record and no result" "0|none" \
        "$(jq -r '"\(.records | length)|\(.outcome // "none")"' "$f" 2>/dev/null)"
    assert_file_not_exists "[$1] ...and no other saved output is put back" "$2/artifacts/plan.json"
    ( zb_rec_new_v id "$f" mk requirement MKREQ "a new requirement" '{}' >/dev/null 2>&1; printf '%s' "$id" ) > "$TEST_TEMP_DIR/$1.id"
    assert_eq "[$1] the next record takes the number after the highest its code had" "MKREQ-4" "$(cat "$TEST_TEMP_DIR/$1.id")"
}

# ─── FN1 ─────────────────────────────────────────────────────────────────────
print_test_section "FN1: a run started with --no-resume"
_clone "$TEST_TEMP_DIR/nr"
_hydrate "$TEST_TEMP_DIR/nr" "$TEST_TEMP_DIR/nr-state" 0
_fresh FN1 "$TEST_TEMP_DIR/nr-state"

# ─── FN2 ─────────────────────────────────────────────────────────────────────
print_test_section "FN2: saved work taken at other code"
( cd "$_AUTHOR" && printf 'newer\n' > g && git add g && git commit -q -m newer && git push -q origin main ) >/dev/null 2>&1
_clone "$TEST_TEMP_DIR/newer"
_hydrate "$TEST_TEMP_DIR/newer" "$TEST_TEMP_DIR/newer-state"
assert_contains "[FN2] (setup) the saved work was taken at other code" \
    "$(jq -r '.reason' "$TEST_TEMP_DIR/newer-state/artifacts/hydrate-output.json" 2>/dev/null)" "the saved work was taken at other code"
_fresh FN2 "$TEST_TEMP_DIR/newer-state"

cleanup_test_env
