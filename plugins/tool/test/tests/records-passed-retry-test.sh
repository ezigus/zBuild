#!/usr/bin/env bash
# plugins/tool/test/tests/records-passed-retry-test.sh — a test file that runs
# to its end and passes closes its findings in any run, full or not
# (ADR-069 §6).
#
# Why: a retry runs only the files that failed and those naming a changed
# file. A finding about a file that retry ran and saw pass stayed open until a
# full run, so the round went back for a check already passing.
#
# PR1 [retry] a narrowed run that ran a file and saw it pass closes that
#             file's finding
# PR2 [retry] ...but not the finding of a file it did not run, nor of a file
#             whose own line says it failed, never built, or was skipped
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a test file that runs to its end and passes closes its findings in any run"
setup_test_env "test-records-passed-retry"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
export ZBUILD_CURRENT_STAGE=test

ART="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$ART"
OUT="$ART/test-output.json"; REC="$ART/test-output.json"; LINES="$TEST_TEMP_DIR/lines"
export ZBUILD_RUN_ID="run-a"
source "$REPO_ROOT/scripts/lib/record-file.sh"
_trw() { zb_test_index_dir "$2"; _test_records_write "$@"; }
_c=""; zb_rec_new_v _c "$ART/build-output.json" build change BUWORK "the change under test" '{"files": ["plugins/x/a.sh"]}' > /dev/null
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=(); _TEST_FP_CHECKED=(); _TEST_SLOW_TIMED=()
_try() {   # <try> <run_mode> — test's result and failures written by test's own writers from the result lines
    export ZBUILD_STAGE_TRY="$1"
    _test_write_result "$OUT" fail exited 1 0 1 "out" true "cmd" "" "$2" "" "" "" "" "" "" "$(_test_lines_findings "$LINES")" >/dev/null 2>&1
    _test_lines_passed_v _TEST_PASSED "$LINES"
    _trw test "$ART" "$OUT"
}
_open() { jq -r '[.records[] | select(.state == "open") | .fields.check] | sort | join("|")' "$REC"; }

# Try 1, the full suite: five files fail.
printf 'failed\ttests/a-test.sh\tc1\t\nfailed\ttests/b-test.sh\tb1\t\nfailed\ttests/d-test.sh\td1\t\nfailed\ttests/e-test.sh\te1\t\nfailed\ttests/f-test.sh\tf1\t\n' > "$LINES"
_try 1 full
assert_eq "[PR1] (setup) five findings open" "b1|c1|d1|e1|f1" "$(_open)"

# Try 2, a retry of some files: b ran to its end and passed; a still fails;
# d's own line says it never built; e was not run; f passed one check and
# skipped another.
printf 'failed\ttests/a-test.sh\tc1\t\npassed\ttests/b-test.sh\tb1\t\npassed\ttests/b-test.sh\ttests/b-test.sh\t\npassed\ttests/d-test.sh\td0\t\nnot-built\ttests/d-test.sh\td1\t\npassed\ttests/f-test.sh\tf0\t\nskipped\ttests/f-test.sh\tf1\t\n' > "$LINES"
_try 2 targeted
_o="$(_open)"
if [[ "|$_o|" == *"|b1|"* ]]; then assert_fail "[PR1] the file the retry ran and saw pass has its finding closed" "open: $_o"
else assert_pass "[PR1] the file the retry ran and saw pass has its finding closed"; fi
for _k in c1 d1 e1 f1; do
    if [[ "|$_o|" == *"|$_k|"* ]]; then assert_pass "[PR2] the still-failing, never-built, not-run and skipping files keep theirs: $_k"
    else assert_fail "[PR2] the still-failing, never-built, not-run and skipping files keep theirs: $_k" "open: $_o"; fi
done

print_test_results
