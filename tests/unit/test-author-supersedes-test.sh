#!/usr/bin/env bash
# tests/unit/test-author-supersedes-test.sh — an existing check that this change
# makes wrong has an owner (#2243).
#
# Why: #1842. Its design said an old check (the [SPEC-3] forbidden-word grep in
# review-aggregator-test.sh) becomes wrong under the change. Those files also
# held this issue's SPEC tests, so build could not edit them (read-only, and
# restored), and test-author never saw the design's steps — its prompt held the
# SPEC sentences and paths only, and said another tag must "never change". No
# stage could make the edit, so build built the word `verdict` from two printf
# calls to slip past the old grep.
#
# The fix keeps stages apart: design states, as a FACT ABOUT THE CHANGE, which
# existing checks it makes wrong (#2678: a supersedes record of design's); updating
# them to the new behaviour is part of test-author's job, as writing the new
# ones is. Only the listed checks become editable.
#
# S1 [change] acceptance_list_supersedes reads design's supersedes records:
#             path, tag, why; absolute and ../ paths are refused, and the
#             prompt says to leave such a part; none → nothing
# S2 [change] test-author's prompt lists those checks and says to update them
# S3 retired (#2439): the loop's context paths went with the loop of calls —
#             they only scoped what a later call was shown; one call per try
#             has no later call
# S4 [guard]  with no block, the prompt carries no such section and the
#             "another tag: never change" rule stands
# S5 [change] design is told it can write a supersedes record
# S6 [change] every supersedes record is read, not only the first (review #2247)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"

print_test_header "an existing check this change makes wrong has an owner (#2243)"
setup_test_env "test-author-supersedes"
unset ZBUILD_ISSUE 2>/dev/null || true

D="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$D" "$TEST_TEMP_DIR/repo/tests"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="supersedes" ZBUILD_STAGE_TRY=1
_supr() { printf '\n\nDSSUPR: proposed — %s\ntype: supersedes\npath: %s\ntag: %s' "$3" "$1" "$2"; }
# _design [with] [more] — design's records in $D, by design's own reply path.
_design() {
    local r=$'DSREPT: proposed — the report carries a v2 verdict\ntype: spec\ntag: code\nrequirements: RQREPT-1\nparts: When: the report is written\nparts: Then: it carries a v2 verdict'
    [[ "${1:-}" == with ]] && r+="$(_supr tests/old-test.sh '[SPEC-3]' "\`verdict\` is now the v2 result's status key, not a merge decision")$(_supr /etc/passwd '[SPEC-9]' "absolute — refused")$(_supr ../outside-test.sh '[SPEC-8]' "traversal — refused")"
    [[ "${2:-}" == more ]] && r+="$(_supr tests/other-test.sh '[SPEC-4]' "a second record")"
    rm -f "$D/design-output.json"
    zb_test_design "$D" "$r" > /dev/null || echo "fixture: design refused the records" >&2
    return 0
}

print_test_section "S1: the records"
_design with
_sup="$(acceptance_list_supersedes "$D/design-output.json" 2>/dev/null)"
assert_eq "[S1] one listed check, as path<TAB>tag<TAB>why" \
    $'tests/old-test.sh\t[SPEC-3]\t`verdict` is now the v2 result\'s status key, not a merge decision' "$_sup"
_design
assert_eq "[S1] no block → nothing" "" "$(acceptance_list_supersedes "$D/design-output.json" 2>/dev/null)"

# _author — run test-author with a stubbed loop that records its prompt and args.
_author() {
    (
        export ZBUILD_ARTIFACT_DIR="$D" ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo"
        export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events.jsonl"
        # shellcheck source=../../plugins/agent/test-author/plugin.sh
        source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
        route_to_model_loop() {
            cp "$2" "$TEST_TEMP_DIR/prompt.txt"; printf '%s\n' "$@" > "$TEST_TEMP_DIR/args.txt"
            _ROUTE_LOOP_TERMINATED_REASON=done_sentinel; return 0
        }
        _ta_commit_testfiles() { return 0; }
        zb_test_dispatch test-author "$TEST_TEMP_DIR/state" design
        cd "$TEST_TEMP_DIR/repo" && test_author_run test-author "$TEST_TEMP_DIR/state/pipeline-state.json"
    ) >/dev/null 2>&1
}

_design with more
assert_contains "[S6] a second supersedes block is read too" "$(acceptance_list_supersedes "$D/design-output.json" 2>/dev/null)" "tests/other-test.sh"

print_test_section "S2/S3: test-author with a supersedes block"
_design with; _author
_p="$(cat "$TEST_TEMP_DIR/prompt.txt" 2>/dev/null)"
assert_contains "[S2] the prompt shows the check this change makes wrong: its record, under Records" "$_p" "tests/old-test.sh"
assert_contains "[S2] ...with why" "$_p" "is now the v2 result's status key"
assert_contains "[S2] ...and says to update it to the new behaviour" "$_p" "EXISTING CHECKS THIS CHANGE MAKES WRONG"
assert_contains "[S1] a refused path is never one to change: the prompt says to leave it" "$(tr -s '[:space:]' ' ' <<< "$_p")" "A part whose path is absolute, or climbs out with ../, is refused: leave it."

print_test_section "S4: no block"
_design; _author
_p4="$(cat "$TEST_TEMP_DIR/prompt.txt" 2>/dev/null)"
if grep -qF 'EXISTING CHECKS THIS CHANGE MAKES WRONG' <<< "$_p4"; then
    assert_fail "[S4] no section without a block" "present"
else
    assert_pass "[S4] no section without a block"
fi
# #2308: reworded so it no longer fights the checks the author is told to update.
assert_contains "[S4] the other-tag rule stands" "$_p4" "belongs to other work: leave it as it is"

print_test_section "S5: design is told"
assert_contains "[S5] design's instructions describe the supersedes block" \
    "$(cat "$REPO_ROOT/plugins/agent/design/lib/prompt-text.sh")" $'type: supersedes\npath: <the test file>\ntag: <the assertion\'s tag>'

cleanup_test_env
print_test_results
exit $((FAIL > 0))
