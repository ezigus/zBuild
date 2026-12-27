#!/usr/bin/env bash
# tests/unit/review-lens-requirements-plain-test.sh — a review lens reads the
# change's requirements as records in Records, each field named, never the
# acceptance block's raw keys (#2269; ADR-067 §2).
#
# Why: lenses got the acceptance block verbatim — `SPEC-1[change]:`, `WIRING:`,
# `TESTFILES:` — keys written for the engine's parser, with no word on what the
# tags mean. A reviewer judging a change against requirements it cannot read
# judges the keys, not the requirements. Every lens still gets everything; it is
# rendered so a reader can use it.
#
# Note on order: this test was written after the review-lens change (an ordering
# slip, recorded in the #2269 PR); it was confirmed to fail against main's code.
#
# L1 [change] each requirement appears with its tag (Records describes what a
#             tag is, with the kinds)
# L2 [change] the wiring record names the file that calls the new code
# L3 [change] no raw keys (`[change]:`, `WIRING:`, `TESTFILES:`) reach the lens
# L4 [guard]  each requirement's test files are still named, by the test
#             records that hold it
# L6 [change] (#2525, ADR-069) a [doc] requirement is shown as one, by its tag
# L5 [change] (#2304, ADR-069) each status by its tag; a done one's evidence
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a review lens reads the requirements as sentences (#2269)"
setup_test_env "review-lens-requirements-plain"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1

# #2508: a requirement's test files are found by its tag in the repo's test
# folders — a git repo of its own, so the engine's tests are not searched.
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/tests/unit"; git -C "$R" init -q
printf 'assert "[DSRSLT-1] it writes" 1 1\n' > "$R/tests/unit/x-test.sh"
printf 'assert "[DSDOCS-1] the docs say" 1 1\n' > "$R/tests/unit/y-test.sh"
export ZBUILD_REPO_ROOT="$R"
# Design's records (#2678), by design's own reply path.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
D="$(ZBUILD_RUN_ID=lens-plain ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design/artifacts" $'DSRSLT: proposed — the stage writes its result on every exit\ntype: spec\ntag: code\nrequirements: RQRSLT-1\nparts: When: it exits\nparts: Then: its result is written\n\nDSDOCS: proposed — the docs describe the result file\ntype: spec\ntag: no-code\nrequirements: RQRSLT-1\nparts: When: the docs are read\nparts: Then: they describe it\n\nDSDRYR: proposed — the dry run opens no PR\ntype: spec\ntag: done\nrequirements: RQRSLT-1\nevidence: plugins/agent/x/plugin.sh | dry_run_guard\nparts: When: a dry run runs\nparts: Then: no PR is opened\n\nDSSDOC: proposed — the stage doc says where the result goes\ntype: spec\ntag: doc\nrequirements: RQRSLT-1\n\nDSWIRE: proposed — x\ntype: wiring\nfiles: plugins/agent/x/plugin.sh')"
# A test-author test record for DSRSLT-1, by the records writer.
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
TA="$TEST_TEMP_DIR/design/artifacts/test-author-output.json"
_t=""; zb_rec_new_v _t "$TA" test-author test TARSLT "the result test" '{"type":"test-file","file":"tests/unit/x-test.sh","requirements":["DSRSLT-1"]}' >/dev/null
# lens-scope's Records, as the engine draws it from its stage file's kinds.
_ctx="$(zb_test_records_of lens-scope "$D" "$TA" 2>/dev/null)"
_line() { grep -F -- "- $1" <<< "$_ctx"; }

assert_contains "[L1] a [code] requirement is shown with its tag" "$(_line DSRSLT-1)" "tag: code"
assert_contains "[L5] a [no-code] requirement is shown with its tag" "$(_line DSDOCS-1)" "tag: no-code"
assert_contains "[L5] a [done] requirement is shown with its tag" "$(_line DSDRYR-1)" "tag: done"
assert_contains "[L6] a [doc] requirement is shown with its tag" "$(_line DSSDOC-1)" "tag: doc"
assert_contains "[L5] ...and names what shows it" "$(_line DSDRYR-1)" "plugins/agent/x/plugin.sh | dry_run_guard"
if grep -qF 'must keep working' <<< "$_ctx"; then
    assert_fail "[L5] no requirement is called 'must keep working'" "found in the lens's Records"
else
    assert_pass "[L5] no requirement is called 'must keep working'"
fi
assert_contains "[L2] the wiring record names the file that calls the new code" "$(_line DSWIRE-1)" "plugins/agent/x/plugin.sh"
for _k in '[code]:' '[no-code]:' '[done]:' 'WIRING:' 'TESTFILES:'; do
    if grep -qF -- "$_k" <<< "$_ctx"; then
        assert_fail "[L3] the lens is not shown the raw key '$_k'" "found in the lens's Records"
    else
        assert_pass "[L3] the lens is not shown the raw key '$_k'"
    fi
done
assert_contains "[L4] DSRSLT-1's test file is named, by its test record" "$(_line "$_t")" "tests/unit/x-test.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
