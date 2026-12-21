#!/usr/bin/env bash
# tests/unit/test-failure-detail-test.sh — a failing check's whole message is
# kept, however many lines it spans (#2460).
#
# Why: the test stage kept only the one line after a ✗. On #1805 a check printed
# "expected: 1, got: 1" with "3" on the next line — the value really was "1⏎3"
# — and the stage's findings and summary both read "expected: 1, got: 1", a
# pass. build spent long stretches of run 41489923219 on it. Now a check's
# message is its result line's message (ADR-078 §2), written by assert_fail.
#
# D1 [change] the result line and the finding for a failing file keep the whole
#             message of its first failing check, every continued line
# D2 [change] ...any message, not only one that says expected or got
# D3 [change] ...and say how many more tests in the file failed
# D4 [change] the summary keeps each failure's whole message, its lines together
# D5 [change] assert_fail prints a message or a label that spans lines on one
#             line, its line breaks shown as ⏎
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh" 2>/dev/null || true
print_test_header "a failing check's whole message is kept (#2460)"
setup_test_env "test-failure-detail"

# Two test files run by zBuild's own runner, their lines printed by its own
# results command (scripts/test-results.sh, ADR-078 §3): the writer's own data.
W="$TEST_TEMP_DIR/w"; mkdir -p "$W/tests"; ln -s "$REPO_ROOT/scripts" "$W/scripts"; ln -s "$REPO_ROOT/tests/lib" "$W/tests/lib"
_h="source $(printf '%q' "$REPO_ROOT/tests/lib/test-helpers.sh")"
printf '%s\nassert_pass "T1: fine"\nassert_fail "T4: both start at iter=1" %q\nassert_fail "T5: output names the file" "output missing: tests/x.sh"\nprint_test_results\n' \
    "$_h" $'expected: 1, got: 1\n3' > "$W/tests/a-test.sh"
printf '%s\nassert_fail "B1: prints the path" "output missing: /tmp/out"\nprint_test_results\n' "$_h" > "$W/tests/b-test.sh"
LINES="$TEST_TEMP_DIR/lines"
(cd "$W" && ZBUILD_TESTS_DIR="$W/tests" bash scripts/run-tests.sh --files tests/a-test.sh tests/b-test.sh >/dev/null 2>&1; bash scripts/test-results.sh > "$LINES") || true
assert_contains "[D1] the result line keeps every line of the message" "$(cat "$LINES")" $'failed\ttests/a-test.sh\tT4: both start at iter=1\texpected: 1, got: 1 ⏎ 3'

# shellcheck disable=SC2034  # set and read by _test_read_result
verdict="" passed="" failed="" reason="" _test_summary="" _findings_json="" _rel_paths=""
_TS_BUILD="" _TS_BROKEN=""
_test_read_result "$LINES"
_ra="$(jq -r '.[] | select(.file == "tests/a-test.sh") | .reason' <<< "$_findings_json")"
_rb="$(jq -r '.[] | select(.file == "tests/b-test.sh") | .reason' <<< "$_findings_json")"
assert_contains "[D1] the finding keeps the message's first line" "$_ra" "expected: 1, got: 1"
assert_contains "[D1] ...and its continued line" "$_ra" "expected: 1, got: 1 ⏎ 3"
assert_contains "[D2] any message is kept, not only expected/got" "$_rb" "output missing: /tmp/out"
assert_contains "[D3] it says how many more tests in the file failed (T5 and the file itself)" "$_ra" "2 more failing tests"

_sum="$TEST_TEMP_DIR/summary.md"
_test_emit_failures_summary "$_sum" fail 3 1 "$(_test_lines_failing "$LINES")" 1 >/dev/null 2>&1
_s="$(cat "$_sum" 2>/dev/null)"
assert_contains "[D4] the summary keeps a failure's lines together" "$_s" "T4: both start at iter=1 | expected: 1, got: 1 ⏎ 3"
assert_contains "[D4] ...for each failure" "$_s" "T5: output names the file | output missing: tests/x.sh"

_out="$( (FAIL=0; TOTAL=0; FAILURES=(); assert_fail $'label one\nlabel two' $'expected: 1\ngot: 1\n3') )"
assert_contains "[D5] a label that spans lines is printed on one line" "$_out" "label one ⏎ label two"
assert_contains "[D5] ...and so is its message" "$_out" "expected: 1 ⏎ got: 1 ⏎ 3"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
