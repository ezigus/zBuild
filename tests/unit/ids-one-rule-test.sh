#!/usr/bin/env bash
# tests/unit/ids-one-rule-test.sh — one numbering rule for a stage's ids
# (#2550, ADR-069 §1, ADR-070 §1; #2678, ADR-077 §4: the records file gives
# every id).
#
# Why: on #1764 run 43735596812 design's prompt said a new SPEC's number is one
# past the highest "in any test file", and a dropped SPEC gets REMOVED "so its
# id is never used again". The check counts only the last design that passed.
# Try 2 wrote REMOVED lines for try 1's ids and numbered DSNCI-3; the check said
# "use DSNCI-1", and a try was lost on the prompt's own rule.
#
# In the record form a model writes a code and never a number: the stage's
# records file gives each new record the next number, so the prompt and a check
# cannot disagree about it. What that rule needed from the repository stays:
#
# (N1–N3, N5 retired, #2678: no prompt gives a number and no check holds an id
#  to one — record-file-test.sh F1, F9; intake's records: intake-records tests.)
# N4 [change] design's prompt says a new record has a code and no number, and
#             states no rule of its own ("in any test file", "never used again")
# N6 [change] a test tag is the id alone (#2520), so an id another piece of
#             work tagged in the repository's tests is taken: design's take
#             numbers a new record past it
# N7 [change] a tag this branch added is its own (ADR-069 §11): it is read from
#             the commit the branch started from, so the branch's tags are not
#             counted as taken
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "one numbering rule: the records file gives every id (#2550, #2678)"
setup_test_env "ids-one-rule"
export ZBUILD_RUN_ID="ids-one-rule" ZBUILD_STAGE_TRY=1
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it holds: $3"; else assert_pass "$1"; fi; }

# ── N4: design's prompt ──────────────────────────────────────────────────────
print_test_section "N4: design states the one rule"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
_pt="$(set +u; reply_copy="$TEST_TEMP_DIR/design-reply.txt" _design_prompt_text 2>/dev/null | tr '\n' ' ')"   # the prompt design sends
assert_contains "[N4] a new record has a code and no number" "$_pt" "A new record has a code and no number"
_lacks "[N4] no 'in any test file'" "$_pt" "in any test file"
_lacks "[N4] no 'never used again' for every dropped SPEC" "$_pt" "so its id is never used again"

# ── N6: ids tagged in the repository's tests ─────────────────────────────────
print_test_section "N6: an id tagged in the tests is taken"
FIX="$TEST_TEMP_DIR/fix"; mkdir -p "$FIX/tests"
git -C "$FIX" init -q -b main >/dev/null 2>&1
printf 'assert_eq "[DSCLM-5] other work" 1 1\n' > "$FIX/tests/other-test.sh"
git -C "$FIX" add tests/other-test.sh >/dev/null 2>&1
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m other >/dev/null 2>&1
_new() {   # <dir> — design's records made by its take, in the repo $FIX; prints the new SPEC's id
    ZB_TEST_DESIGN_REPO="$FIX" zb_test_design "$1" $'DSCLM: proposed — the claim is read\ntype: spec\ntag: doc\nrequirements: RQCLM-1' > /dev/null || return
    jq -r '.records[] | select(.text == "the claim is read") | .id' "$1/design-records.json"
}
assert_eq "[N6] design's take numbers a new SPEC past the id tagged in the tests" "DSCLM-6" "$(_new "$TEST_TEMP_DIR/d6")"
assert_eq "[N6] ...a code no test tags starts at 1" "DSOTHR-1" \
    "$(ZB_TEST_DESIGN_REPO="$FIX" zb_test_design "$TEST_TEMP_DIR/d6b" $'DSOTHR: proposed — x\ntype: decision' > /dev/null; jq -r '.records[0].id' "$TEST_TEMP_DIR/d6b/design-records.json")"

# ── N7: a tag this branch added is its own ───────────────────────────────────
print_test_section "N7: on a branch, the count is the default branch's"
git -C "$FIX" checkout -q -b feature >/dev/null 2>&1
printf 'assert_eq "[DSCLM-9] this branch" 1 1\n' > "$FIX/tests/mine-test.sh"
git -C "$FIX" add tests/mine-test.sh >/dev/null 2>&1
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q -m mine >/dev/null 2>&1
assert_eq "[N7] on a branch, the count is the default branch's: a tag the branch added is not taken" "DSCLM-6" "$(_new "$TEST_TEMP_DIR/d7")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
