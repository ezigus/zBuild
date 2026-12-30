#!/usr/bin/env bash
# tests/unit/test-author-correspondence-test.sh — test-author's check that each
# assertion tests what its SPEC SAYS (#2034; #2370 moved it from the
# spec-correspondence stage into test-author; #2678: one call over its test
# records, answered in the record form).
#
# A passing test proves the implementation satisfies the ASSERTION, never that
# the assertion satisfies the SENTENCE. Measured before it was built: a
# three-word vocabulary called 6/15 merged pairs `mismatch` because it had
# nowhere to put "the right property, narrower than promised"; `partial` took
# false mismatches to 0/15. The vocabulary was the defect.
#
#   SPEC-1 the prompt carries the requirement TEXT and the test file to open
#   SPEC-2 and NO implementation (no diff, no build summary); a test record
#          that corresponds is noted holds, and no finding is raised
#   SPEC-3 a part of a SPEC its test falls short on is a finding naming it,
#          about the test record, with what would make it right
#   SPEC-8 a reply that judges nothing is never a pass: the outcome is
#          unusable, a word on the engine's outcome list
# (W1, F1 — the check sees the whole test file: it opens the file itself,
#  checks-see-source-test.sh. #2108, #2143, #2032, RA, DOC: the take asks for
#  what a reply leaves out and reads a failed call — stage-takes-topics,
#  test-author-reply-form-test.sh.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test-author checks its assertions against what each SPEC says (#2034)"
setup_test_env "test-author-correspondence"
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="correspondence" ZBUILD_STAGE_TRY=1

# The repository: a base commit, then this branch's test, tagged for DSTHNG-1.
R="$TEST_TEMP_DIR/repo"; A="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$R/tests" "$A"
git -C "$R" init -q -b main; git -C "$R" config user.email t@e.st; git -C "$R" config user.name t
git -C "$R" commit -q --allow-empty -m base; git -C "$R" checkout -q -b work
printf 'got="$(thing --empty; echo $?)"\nassert_eq "[DSTHNG-1] thing holds" "1" "$got"\n' > "$R/tests/acc-test.sh"
export ZBUILD_REPO_ROOT="$R"
D="$(zb_test_design "$A" $'DSTHNG: proposed — the thing holds on an empty input\ntype: spec\ntag: code\nrequirements: RQTHNG-1\nparts: When: thing runs with --empty\nparts: Then: it exits 1\nparts: Then: it prints nothing')"
zb_test_dispatch test-author "${A%/*}" design   # its inputs and blocks: design's output
# The implementation, beside the design, where a careless prompt builder would sweep it in.
printf 'diff --git a/thing b/thing\n+exit 1\n' > "$A/diff.patch"
printf '{"files_changed_count":3}\n' > "$A/build-output.json"
_ta_records_set "$A" add > /dev/null 2>&1
TR="$(jq -r '[.records[] | select(.kind == "test")][0].id // ""' "$A/test-author-output.json" 2>/dev/null)"
assert_eq "(fixture) test-author keeps a test record for the test file" "yes" "$([[ -n "$TR" ]] && echo yes || echo no)"

# The model, at the router: it records the prompt and answers with $REPLY.
REPLY=""; P="$TEST_TEMP_DIR/prompt.txt"
route_to_model() { cat >/dev/null; printf '%s' "$2" > "$P"; printf '%s\n' "$REPLY"; return 0; }
_check() { REPLY="$1"; : > "$P"; _ta_check "$D" "$R" T2 "$A" > /dev/null 2>&1; }

# ── SPEC-1 / SPEC-2 ──────────────────────────────────────────────────────────
_check "$TR: holds — it holds"
_p="$(tr -s '[:space:]' ' ' < "$P")"
assert_contains "[SPEC-1] the prompt names the requirement: its text is its record's, under Records (checks-see-source CS9)" "$_p" "- DSTHNG-1: the thing holds on an empty input; type: spec"
assert_contains "[SPEC-1] and the test file to open: its test record, under Records" "$_p" "tests/acc-test.sh"
assert_eq "[SPEC-2] the prompt carries NO diff" "0" "$(grep -c 'diff --git' "$P" || true)"
assert_eq "[SPEC-2] ...nor the build summary" "0" "$(grep -c 'files_changed_count' "$P" || true)"
assert_eq "[SPEC-2] a corresponding assertion: no finding" "0|" "$_TA_CHECK_OPEN|$_TA_CHECK_OUTCOME"
assert_eq "[SPEC-2] ...and the check was judged" "holds" \
    "$(jq -r --arg i "$TR" '[.answers[] | select(.id == $i and .by == "test-author")][-1].state // ""' "$A/test-author-output.json" 2>/dev/null)"

# ── SPEC-3 ───────────────────────────────────────────────────────────────────
# The file changes: its record moves, and the check judges it again.
printf 'assert_eq "[DSTHNG-1] thing holds" "1" "$(thing --empty; echo $?)"\n' > "$R/tests/acc-test.sh"
_ta_records_set "$A" add > /dev/null 2>&1
_check "TACHCK: open — DSTHNG-1's second Then is missing: it checks the exit code, never that nothing is printed — ACCEPTED IF: an assertion checks the output is empty
check: corresponds
about: $TR
quote: tests/acc-test.sh | assert_eq \"[DSTHNG-1] thing holds\" \"1\" \"\$(thing --empty; echo \$?)\""
_f3="$(jq -r '.records[] | select(.kind == "finding" and .fields.check == "validator:corresponds") | "\(.state)|\(.fields.about)|\(.text)"' "$A/test-author-output.json" 2>/dev/null)"
assert_contains "[SPEC-3] a part short of its SPEC is one finding" "$_f3" "open|$TR|"
assert_contains "[SPEC-3] ...headed with the SPEC, the part and why (#2480)" "$_f3" "DSTHNG-1's second Then is missing: it checks the exit code"
assert_contains "[SPEC-3] ...marking the part with why and what to do" "$_f3" "ACCEPTED IF: an assertion checks the output is empty"

# ── SPEC-8 ───────────────────────────────────────────────────────────────────
printf 'assert_eq "[DSTHNG-1] thing holds" "" "$(thing --empty)"\n' >> "$R/tests/acc-test.sh"
_ta_records_set "$A" add > /dev/null 2>&1
: > "$ZBUILD_EVENTS_JSONL"; _check "I am afraid I cannot help with that."
assert_eq "[SPEC-8] zero judgments is not a pass: unusable" "unusable" "$_TA_CHECK_OUTCOME"
assert_eq "[SPEC-8] ...with the one event every stage's failed check sends (ADR-068 §6)" "unusable" "$(jq -r 'select(.type == "stage.call_failed") | .data.disposition' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -n 1)"
assert_eq "[SPEC-8] ...and the word is on the engine's outcome list" "0" \
    "$( source "$REPO_ROOT/core/pipeline/verdict.sh" >/dev/null 2>&1; outcome_is_valid "$_TA_CHECK_OUTCOME"; echo $?)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
