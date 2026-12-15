#!/usr/bin/env bash
# tests/unit/review-lens-requirements-plain-test.sh — a review lens reads the
# change's requirements as sentences, not the acceptance block's raw keys (#2269).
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
# L1 [change] each requirement appears with what its tag means
# L2 [change] the WIRING file is named as "the existing file that calls the new code"
# L3 [change] no raw keys (`[change]:`, `WIRING:`, `TESTFILES:`) reach the lens
# L4 [guard]  each requirement's test files are still named (#2508: the files in
#             the repo's test folders that hold its tag)
# L6 [change] (#2525, ADR-069) a [doc] requirement is shown as a doc change
# L5 [change] (#2304, ADR-069) each status in plain words; a done one's evidence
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
zb_test_stage_index "$TEST_TEMP_DIR/si.json" "design_records=$D"
_ctx="$(ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/si.json" _rl_context "" 2>/dev/null)"

assert_contains "[L1] a [code] requirement says it is new behaviour" "$_ctx" "DSRSLT-1 (new behaviour):"
# #2304 (ADR-069): each status in plain words, and the evidence a done one names.
assert_contains "[L5] a [no-code] requirement says it changes no behaviour" "$_ctx" \
    "DSDOCS-1 (work that changes no behaviour):"
assert_contains "[L5] a [done] requirement says the code already does it" "$_ctx" \
    "DSDRYR-1 (already done — the code already does this): the dry run opens no PR"
assert_contains "[L6] a [doc] requirement says it is a doc change" "$_ctx" \
    "DSSDOC-1 (a doc change — no test checks it): the stage doc says where the result goes"
assert_contains "[L5] ...and names what shows it" "$_ctx" \
    "shown by: plugins/agent/x/plugin.sh | dry_run_guard"
if grep -qF 'must keep working' <<< "$_ctx"; then
    assert_fail "[L5] no requirement is called 'must keep working'" "found in the lens context"
else
    assert_pass "[L5] no requirement is called 'must keep working'"
fi
assert_contains "[L2] the WIRING file is named plainly" "$_ctx" "The existing file that calls the new code: plugins/agent/x/plugin.sh"
for _k in '[code]:' '[no-code]:' '[done]:' ' evidence: ' 'WIRING:' 'TESTFILES:'; do
    if grep -qF -- "$_k" <<< "$_ctx"; then
        assert_fail "[L3] the lens is not shown the raw key '$_k'" "found in the lens context"
    else
        assert_pass "[L3] the lens is not shown the raw key '$_k'"
    fi
done
assert_contains "[L4] DSRSLT-1's test file is named" "$_ctx" "checked by: tests/unit/x-test.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
