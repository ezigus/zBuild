#!/usr/bin/env bash
# plugins/tool/test/tests/records-about-test.sh — a test failure's finding is
# about the record it points at, and test withholds its status on exactly the
# records its findings are about (ADR-077 §6: a finding counts as a status on a
# record only when its about names that record).
#
# Why: on #1762 run 51106280091 the package's lint failed on a line of a test
# file test-author wrote. The finding's about was chosen by the failing file
# alone (package.json), so it named the issue's text; but test withheld its
# status on the test record of the file the failure pointed at. That test
# record was owed a status no one gave, and test was asked again each round.
#
# RA1 [change] a failure whose file has no record, pointing at a test file
#              that has one, is about that test record
# RA2 [change] test withholds its status on exactly the records its findings
#              are about: every other open test and change gets holds, so none
#              is left owed
# RA3 [guard]  a failing test file that has a record, pointing at another
#              test file, is about its own record, whatever order they were made in
# RA4 [change] a failing file with a removed record and a live one: the
#              finding is about the live one, which gets no holds
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a failure's finding is about what it points at; test's status follows (ADR-077 §6)"
setup_test_env "test-records-about"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
export ZBUILD_CURRENT_STAGE=test ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
# shellcheck source=../../../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../hydrate/lib/texts.sh
source "$REPO_ROOT/plugins/tool/hydrate/lib/texts.sh"
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=(); _TEST_FP_CHECKED=(); _TEST_SLOW_TIMED=()

A="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$A"; OUT="$A/test-output.json"
# The issue's text, the test file test-author wrote, and build's change — each by its writer.
_hydrate_texts_write "$A/hydrate-output.json" '{"title": "One install path", "body": "Only install.sh installs."}' > /dev/null
_t="" _c=""
zb_rec_new_v _t "$A/test-author-output.json" test-author test TATEST "the one install path test" '{"type": "test-file", "file": "tests/unit/one-install-path-test.sh", "requirements": ["DSSPEC-1"]}'
zb_rec_new_v _c "$A/build-output.json" build change BUSTEP "the installer change" '{"files": ["install.sh"]}'
zb_test_index_dir "$A"
# The package's lint fails, pointing at a line of the test file.
_test_write_result "$OUT" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "package.json", "reason": "lint", "points_at": ["tests/unit/one-install-path-test.sh"], "finished": true, "checks": [{"check": "lint", "detail": "lint-test-real-tree"}]}]' >/dev/null 2>&1
_test_records_write test "$A" "$OUT"; _rc=$?

# ── RA1 ──────────────────────────────────────────────────────────────────────
assert_eq "[RA1] the failure's finding is about the test record it points at" "0|$_t" \
    "$_rc|$(jq -r '[.records[] | select(.kind == "finding")][0].fields.about' "$OUT")"

# ── RA2 ──────────────────────────────────────────────────────────────────────
# Each open test and change, and test's word on it: holds, or a finding about it.
_said() { jq -rn --slurpfile o "$OUT" --slurpfile t "$A/test-author-output.json" --slurpfile b "$A/build-output.json" \
    '[($t[0].records + $b[0].records)[] | .id as $i
      | "\($i)=\(if any($o[0].records[]; .kind == "finding" and .fields.about == $i) then "finding" elif any(($o[0].answers // [])[]; .id == $i and .state == "holds") then "holds" else "none" end)"] | join(" ")'; }
assert_eq "[RA2] every open test and change has test's word: holds, or a finding about it; none is left owed" "$_t=finding $_c=holds" "$(_said)"

# ── RA3 ──────────────────────────────────────────────────────────────────────
A3="$TEST_TEMP_DIR/ra3/artifacts"; mkdir -p "$A3"; O3="$A3/test-output.json"
_hydrate_texts_write "$A3/hydrate-output.json" '{"title": "One install path", "body": "Only install.sh installs."}' > /dev/null
_tb="" _ta=""
zb_rec_new_v _tb "$A3/test-author-output.json" test-author test TABTST "the b test" '{"type": "test-file", "file": "tests/unit/b-test.sh", "requirements": ["DSSPEC-1"]}'
zb_rec_new_v _ta "$A3/test-author-output.json" test-author test TAATST "the a test" '{"type": "test-file", "file": "tests/unit/a-test.sh", "requirements": ["DSSPEC-2"]}'
zb_test_index_dir "$A3"
_test_write_result "$O3" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/a-test.sh", "reason": "assertion", "points_at": ["tests/unit/b-test.sh"], "finished": true, "checks": [{"check": "a", "detail": "x"}]}]' >/dev/null 2>&1
_test_records_write test "$A3" "$O3"
assert_eq "[RA3] the failing test file's finding is about its own record" "$_ta" \
    "$(jq -r '[.records[] | select(.kind == "finding")][0].fields.about' "$O3")"

# ── RA4 ──────────────────────────────────────────────────────────────────────
A4="$TEST_TEMP_DIR/ra4/artifacts"; mkdir -p "$A4"; O4="$A4/test-output.json"
_hydrate_texts_write "$A4/hydrate-output.json" '{"title": "One install path", "body": "Only install.sh installs."}' > /dev/null
_old="" _new=""
zb_rec_new_v _old "$A4/test-author-output.json" test-author test TAFTST "the f test" '{"type": "test-file", "file": "tests/unit/f-test.sh", "requirements": ["DSSPEC-1"]}'
zb_rec_move "$A4/test-author-output.json" test-author "$_old" removed > /dev/null
zb_rec_new_v _new "$A4/test-author-output.json" test-author test TAFTST "the f test" '{"type": "test-file", "file": "tests/unit/f-test.sh", "requirements": ["DSSPEC-1"]}'
zb_test_index_dir "$A4"
_test_write_result "$O4" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/f-test.sh", "reason": "assertion", "finished": true, "checks": [{"check": "f", "detail": "x"}]}]' >/dev/null 2>&1
_test_records_write test "$A4" "$O4"
assert_eq "[RA4] the finding is about the live record, which gets no holds" "$_new|0" \
    "$(jq -r '[.records[] | select(.kind == "finding")][0].fields.about' "$O4")|$(jq --arg i "$_new" '[(.answers // [])[] | select(.id == $i and .state == "holds")] | length' "$O4")"

print_test_results
