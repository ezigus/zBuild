#!/usr/bin/env bash
# tests/unit/requirement-status-test.sh — every requirement has one status, read
# from its tag (#2304, ADR-069 §1).
#
# Why: design will tag each requirement `[code]`, `[no-code]` or `[done]`. The
# parser matched tags with `[a-z]+`, so `SPEC-2[no-code]:` did not look like a
# requirement at all and was silently dropped from every list.
#
# S1 a `[no-code]` requirement is listed and read like any other
# S2 the status of each tag, and a missing id (#2678: an old tag, no tag or
#    an unknown one cannot be written: design's take refuses it)
# S3 `[done]` names its evidence after ` evidence: `; the requirement text
#    stops before it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"

print_test_header "requirement status — [code], [no-code], [done] (#2304, ADR-069 §1)"
setup_test_env "requirement-status"

# Design's records (#2678), by design's own reply path. A SPEC with an old tag,
# no tag or a tag nobody knows cannot be written: design's take refuses it
# (doc-status-test.sh D4).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
DM="$(ZBUILD_RUN_ID=status ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design" $'DSGATE: proposed — the gate fails when the file is missing\ntype: spec\ntag: code\nrequirements: RQGATE-1\nparts: When: the file is missing\nparts: Then: the gate fails\n\nDSREAD: proposed — the README explains the new flag\ntype: spec\ntag: no-code\nrequirements: RQGATE-1\nparts: When: the README is read\nparts: Then: it explains the flag\n\nDSLOAD: proposed — the loader already reads the file\ntype: spec\ntag: done\nrequirements: RQGATE-1\nevidence: scripts/lib/x.sh | load_the_file\nparts: When: it loads\nparts: Then: it reads the file\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"

print_test_section "S1: a [no-code] requirement is listed"
assert_eq "[S1] every requirement id is listed, [no-code] included" \
    "DSGATE-1 DSREAD-1 DSLOAD-1" \
    "$(acceptance_list_spec_ids "$DM" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "[S1] the operator readout shows the [no-code] requirement's text" \
    "the README explains the new flag" "$(acceptance_spec_desc "$DM" DSREAD-1)"

print_test_section "S2: the status of each tag"
assert_eq "[S2] [code] → code"           "code"            "$(acceptance_spec_status "$DM" DSGATE-1)"
assert_eq "[S2] [no-code] → no-code"     "no-code"         "$(acceptance_spec_status "$DM" DSREAD-1)"
assert_eq "[S2] [done] → done"           "done"            "$(acceptance_spec_status "$DM" DSLOAD-1)"
assert_eq "[S2] an id the block does not have → empty" "" "$(acceptance_spec_status "$DM" DSGATE-99)"
assert_eq "[S2] SPEC-10 is not read from SPEC-1's line" "" \
    "$(acceptance_spec_status "$DM" DSGATE-10)"

print_test_section "S3: evidence and requirement text"
assert_eq "[S3] [done] evidence is listed one item per line" \
    "scripts/lib/x.sh | load_the_file" "$(acceptance_spec_evidence "$DM" DSLOAD-1)"
assert_eq "[S3] the requirement text stops before the evidence" \
    "the loader already reads the file" "$(acceptance_spec_text "$DM" DSLOAD-1)"
assert_eq "[S3] a requirement with no evidence has none" "" "$(acceptance_spec_evidence "$DM" DSGATE-1)"
assert_eq "[S3] the text of a [no-code] requirement is read" \
    "the README explains the new flag" "$(acceptance_spec_text "$DM" DSREAD-1)"
assert_eq "[S3] the text of a requirement with no evidence is unchanged" \
    "the gate fails when the file is missing" "$(acceptance_spec_text "$DM" DSGATE-1)"

cleanup_test_env
print_test_results
