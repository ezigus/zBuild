#!/usr/bin/env bash
# plugins/tool/test/tests/records-unit-test.sh — the test stage keeps its
# failures as records (#2677 R1/R3/R5, ADR-077).
#
# Why: test sent build one line per failing FILE ("(and N more failing checks
# in this file)"), so every check after the first was a count, not a thing
# anyone could answer. Now each failing check is one finding record in test's
# own records file, which it alone changes: a check that passes again is
# closed, one that fails again is a new record (D-3), an id never given twice.
#
# R1 [change] one finding per failing check: its text names the file and the
#             check; its fields the check, the file (and what the failure
#             points at), why (failure) and the log; ids are TE, a code from the
#             file and a number
# R2 [change] next try: a check that passes is closed, a new failure is new,
#             one still failing keeps its record, its why the current one; one
#             that fails again after it was closed is a new record (D-3, decided with the user 2026-12-15: a closed finding is never reopened)
# R6 [change] a record closes only when its check is seen to pass: a file
#             that did not run to its end (timed out, or stopped before its
#             own tally) keeps its checks' records open; a run where a
#             group of tests aborted (total: ABORTED) closes nothing of a
#             file that did not fail; and a file a
#             narrowed run did not run keeps its; a file failing with no
#             failing check is one record whatever its reason says
# R7 [change] two failures are never one record: the same check text twice in
#             a file, a | in a name, a path with a space
# R8 [change] a suite that did not run to its end closes nothing; an own
#             check's record closes only when that check measured its file
# R10 [change] each problem the acceptance check reports is a record (its
#             id and kind of problem; why, the check's own words), naming who
#             fixes it as the check says (the design, a test, the code); one
#             closes only on a try the check ran on, measured it and no
#             longer reports it; a suite check that happens to be named like
#             one is still the suite's
# R13 [audit A2] an overturned finding failing again is a new record
# R14 [audit A2] one claim (type, about, kinds, quote; f_same): once its file
#             has a test record, a failure is about it, a new record
# R15 [audit A2] an acceptance problem naming a file: its change record
# R12 [audit A2] a failing check is one finding, naming both kinds that may
#             fix it (fix: test change; decided with the user 2026-12-11),
#             about the test record of its file, else the change record of
#             what it points at, else no record; it quotes <file> | <check>,
#             and why it failed is its failure, so a new why is never a new
#             record
# R16 [audit B] (F29) the other stages' records are read only through the
#             input index: a test record in a file the index does not name is
#             not what a failure is about
# R17 [audit B] another stage's records file the index names that cannot be
#             read stops the write, naming it; so does an index without its
#             records files
# R9 [change] a records file test cannot use stops the run (severity
#             terminal), never a round sent back to build; it is refused
#             even on a try with nothing to change, whatever is wrong with it
#             (not JSON, cut short, a folder)
# R3 [change] test's own checks (an assertion file changed after its tests
#             were written, a test file far slower than the rest) are records
# R4 [change] one try's records are one write (one jq and one mv); a passing
#             try with no records file writes none
# R11 [change] test states its status on the tests and changes of the run
#             (#2677 R2, ADR-077 step 7): on a try whose suite ran to its end,
#             holds on each open one no failing check of its is about, once
#             for each move of it; none on the one a failing check's finding
#             names in its about (the finding is its status, ADR-077 §6), on a
#             closed one, or when the suite did not run to its end; its
#             manifest sees both kinds
# R5 [change] records that cannot be written fail the run, the reason in
#             zb_rec_status_line's words; a file that cannot be used is the
#             library's to name (rc 2), never a jq error
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test keeps its failures as records (#2677)"
setup_test_env "test-records"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test

ART="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$ART"
OUT="$ART/test-output.json"; REC="$ART/test-output.json"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_failures() {   # <failures-json> — test's result, written by test's writer
    if [[ "$1" == "[]" ]]; then _test_write_result "$OUT" pass completed 0 1 0 "out" true "cmd" "" full >/dev/null 2>&1
    else _test_write_result "$OUT" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" "$1" >/dev/null 2>&1; fi
}
_open() { jq -r '[.records[] | select(.state == "open") | "\(.id) \(.fields.check)"] | join("|")' "$REC"; }
# A change, written by its writer, for a failure that points at its file to be about.
source "$REPO_ROOT/scripts/lib/record-file.sh"
# The test stage's records write, its records files handed on as the dispatch
# hands them (a stage reads records only through its input index, D-3).
_trw() { zb_test_index_dir "$2"; _test_records_write "$@"; }
_withchange() { local _x=""; zb_rec_new_v _x "$1/build-output.json" build change BUWORK "the change under test" '{"files": ["plugins/x/a.sh"]}'; }
_withchange "$ART"
# The issue's text, by hydrate's own writer: what a failure about nothing else is about (D-3).
source "$REPO_ROOT/plugins/tool/hydrate/lib/texts.sh"
_hydrate_texts_write "$ART/hydrate-output.json" '{"title": "Guard the pipes", "body": "No pipe into grep -q."}' > /dev/null
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
# Both own checks measured something unless a test says otherwise.
_TEST_FP_CHECKED=(); _TEST_SLOW_TIMED=()

# ── R1 ───────────────────────────────────────────────────────────────────────
_failures '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"],
             "checks": [{"check": "no forbidden pipe", "detail": "found 1"}, {"check": "no bare head", "detail": ""}]},
            {"file": "tests/unit/state-test.sh", "reason": "timed out before finishing", "points_at": [], "checks": []}]'
_trw test "$ART" "$OUT"; _rc=$?
assert_eq "[R1] one record per failing check, and one for a file that failed with none" "0|3" "$_rc|$(jq '.records | length' "$REC")"
assert_eq "[R1] ids: test's prefix, a code from the file, a number" "TEGUAR-1 TEGUAR-2 TESTAT-1" "$(jq -r '[.records[].id] | join(" ")' "$REC")"
assert_eq "[R1] its type, as test's manifest declares it (#2677 step 5): a failing check" "failing-check|failing-check|failing-check" "$(jq -r '[.records[].fields.type] | join("|")' "$REC")"
assert_eq "[R1] its text names the file and the check" "tests/unit/guard-test.sh fails: no forbidden pipe" "$(jq -r '.records[0].text' "$REC")"
assert_eq "[R1] its fields: the check, the files (the test file and what it points at), its quote (the file and the check), why it failed, the log, the record it is about (no test record holds the file: the change it points at) and both kinds that may fix it" \
    "no forbidden pipe|tests/unit/guard-test.sh,plugins/x/a.sh|tests/unit/guard-test.sh | no forbidden pipe|found 1|$ART/test-output.log|BUWORK-1|test change" \
    "$(jq -r '.records[0] | ((.history // [])[0].quote // .fields.quote) as $q | .fields | "\(.check)|\(.files | join(","))|\($q)|\(.failure)|\(.log)|\(.about)|\(.fix)"' "$REC")"
assert_eq "[R1] no record of its file and nothing it points at: about the issue's text, never no record (D-3, decided with the user 2026-12-15)" "HYTEXT-1|test change" \
    "$(jq -r '.records[2].fields | "\(.about)|\(.fix)"' "$REC")"
assert_eq "[R1] a file with no failing check: one record for the file, its reason why" "tests/unit/state-test.sh fails|the file|timed out before finishing" \
    "$(jq -r '.records[2] | "\(.text)|\(.fields.check)|\(.fields.failure)"' "$REC")"
assert_eq "[R1] the file is sound by the rules" "0" "$(zb_rec_check "$REC" >/dev/null 2>&1; echo $?)"

# ── R2 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=2
_failures '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true,
             "checks": [{"check": "no bare head", "detail": ""}, {"check": "no sleep", "detail": "a sleep"}]}]'
_trw test "$ART" "$OUT"
assert_eq "[R2] still failing keeps its id; a new failure is new; passing ones are closed" \
    "TEGUAR-2 no bare head|TEGUAR-3 no sleep" "$(_open)"
assert_eq "[R2] ...closed, not removed" "closed closed" "$(jq -r '[.records[] | select(.id == "TEGUAR-1" or .id == "TESTAT-1") | .state] | join(" ")' "$REC")"
export ZBUILD_STAGE_TRY=3
_failures '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true,
             "checks": [{"check": "no forbidden pipe", "detail": "found 2"}]}]'
_trw test "$ART" "$OUT"
assert_eq "[R2] one that fails again after it was closed is a new record; the closed one stays closed" "TEGUAR-4 no forbidden pipe|closed" \
    "$(_open)|$(jq -r '.records[] | select(.id == "TEGUAR-1") | .state' "$REC")"
assert_eq "[R2] ...with the why it fails for now" "found 2" "$(jq -r '.records[] | select(.id == "TEGUAR-4") | .fields.failure' "$REC")"
export ZBUILD_STAGE_TRY=31
_failures '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true, "checks": [{"check": "no forbidden pipe", "detail": "found 3"}]}]'
_trw test "$ART" "$OUT"
assert_eq "[R2] one still failing for another why keeps its id, its why the current one" "TEGUAR-4 no forbidden pipe|found 3" \
    "$(jq -r '[.records[] | select(.state == "open") | "\(.id) \(.fields.check)|\(.fields.failure)"] | join(" ")' "$REC")"
assert_eq "[R2] ...no further record" "5" "$(jq '.records | length' "$REC")"

# ── R3 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
_failures '[]'
_TEST_FP_FINDINGS=("tests/unit/fp-test.sh was changed after its tests were written; the version its author wrote is restored")
_TEST_SLOW_FINDINGS=("tests/unit/slow-test.sh took 90 s — more than 5 times the slowest test file this change did not touch (a-test.sh, 2 s): make it, or the code it runs, faster")
_trw test "$ART" "$OUT"
assert_eq "[R3] test's own checks are records, each naming its file" \
    "TEFPX-1 an assertion file changed after its tests were written|TESLOW-1 a test file far slower than the rest" "$(_open)"
assert_eq "[R3] ...the check's words their why" "tests/unit/slow-test.sh took 90 s" "$(jq -r '.records[] | select(.id == "TESLOW-1") | .fields.failure' "$REC" | cut -c1-33)"
assert_eq "[R3] each own check's finding is of type own-check" "own-check|own-check" \
    "$(jq -r '[(.records[] | select(.id == "TESLOW-1") | .fields.type), (.records[] | select(.id == "TEFPX-1") | .fields.type)] | join("|")' "$REC")"
assert_eq "[R3] with no record of its file, about the issue's text (D-3); a slow file the test or the change to fix, a changed assertion file the change" "HYTEXT-1 test change|HYTEXT-1 change" \
    "$(jq -r '[(.records[] | select(.id == "TESLOW-1") | "\(.fields.about) \(.fields.fix)"), (.records[] | select(.id == "TEFPX-1") | "\(.fields.about) \(.fields.fix)")] | join("|")' "$REC")"
_TEST_SLOW_FINDINGS=("tests/unit/slow-test.sh took 90 s — x" "tests/unit/also-test.sh took 80 s — x")
_TEST_FP_FINDINGS=(); _TEST_FP_CHECKED=("tests/unit/fp-test.sh")
export ZBUILD_STAGE_TRY=41
_trw test "$ART" "$OUT"
assert_eq "[R3] a record is matched by its file and its check: two slow files are two records" \
    "TESLOW-1 a test file far slower than the rest|TEALSO-1 a test file far slower than the rest" "$(_open)"
# A slow file timed again is the same finding, its time the latest one (the
# round's input leaves a measured field out, ADR-021 §4).
_TEST_SLOW_FINDINGS=("tests/unit/slow-test.sh took 93 s — x" "tests/unit/also-test.sh took 80 s — x")
export ZBUILD_STAGE_TRY=42
_trw test "$ART" "$OUT"
assert_eq "[R3] a slow file timed again is the same finding, saying its new time" "tests/unit/slow-test.sh took 93 s — x" \
    "$(jq -r '.records[] | select(.id == "TESLOW-1") | .fields.failure' "$REC")"
_TEST_FP_CHECKED=()
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()

# ── R6 ───────────────────────────────────────────────────────────────────────
A6="$TEST_TEMP_DIR/r6a/artifacts"; mkdir -p "$A6"; _withchange "$A6"; O6="$A6/test-output.json"; R6F="$A6/test-output.json"
_w6() {   # <run_mode> <failures-json>
    _test_write_result "$O6" fail exited 1 0 1 "out" true "cmd" "" "$1" "" "" "" "" "" "" "$2" >/dev/null 2>&1
    _trw test "$A6" "$O6"; }
_o6() { jq -r '[.records[] | select(.state == "open") | .fields.check] | join("|")' "$R6F"; }
export ZBUILD_STAGE_TRY=61
_w6 full '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c1", "detail": ""}]},
           {"file": "tests/unit/b-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "b1", "detail": ""}]}]'
export ZBUILD_STAGE_TRY=62
_w6 full '[{"file": "tests/unit/a-test.sh", "reason": "timed out before finishing (last check that passed: c0)", "timed_out": true, "points_at": [], "checks": []},
           {"file": "tests/unit/b-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "b1", "detail": ""}]}]'
assert_eq "[R6] a file that timed out keeps its checks' records open, and is one record itself" "c1|b1|the file" "$(_o6)"
export ZBUILD_STAGE_TRY=63
_w6 full '[{"file": "tests/unit/a-test.sh", "reason": "timed out before finishing (last check that passed: c00)", "timed_out": true, "points_at": [], "checks": []},
           {"file": "tests/unit/b-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "b1", "detail": ""}]}]'
assert_eq "[R6] ...the same record whatever its reason says, its why the current one" "1|timed out before finishing (last check that passed: c00)" \
    "$(jq -r '[.records[] | select(.fields.check == "the file")] | "\(length)|\(.[0].fields.failure)"' "$R6F")"
export ZBUILD_STAGE_TRY=64
_w6 targeted '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "finished": true, "checks": [{"check": "c1", "detail": ""}]}]'
assert_eq "[R6] a narrowed run closes nothing of a file it did not run; a file it ran that finished closes what passed" "c1|b1" "$(_o6)"
export ZBUILD_STAGE_TRY=641
printf 'unit: 3/4 passed\ntotal: ABORTED — tier integration produced no result\n' > "$A6/test-output.log"
_w6 full '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "finished": true, "checks": [{"check": "c1", "detail": ""}]}]'
: > "$A6/test-output.log"
assert_eq "[R6] a run where a group of tests aborted closes nothing of a file that did not fail" "c1|b1" "$(_o6)"
export ZBUILD_STAGE_TRY=65
_w6 full '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c1", "detail": ""}, {"check": "c2", "detail": ""}], "finished": true}]'
export ZBUILD_STAGE_TRY=66
_w6 full '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c1", "detail": ""}], "finished": false}]'
assert_eq "[R6] a file that stopped early (no tally of its own) keeps the records of checks it never reached" "c1|c2" "$(_o6)"

# ── R7 ───────────────────────────────────────────────────────────────────────
A7="$TEST_TEMP_DIR/r7/artifacts"; mkdir -p "$A7"; _withchange "$A7"; O7="$A7/test-output.json"
export ZBUILD_STAGE_TRY=71
_test_write_result "$O7" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "returns 0", "detail": "got 1"}, {"check": "returns 0", "detail": "got 2"}]},
      {"file": "tests/p|q-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c", "detail": ""}]},
      {"file": "tests/p", "reason": "x", "points_at": [], "checks": [{"check": "q-test.sh|c", "detail": ""}]}]' >/dev/null 2>&1
_TEST_SLOW_FINDINGS=("tests/x 1-test.sh took 9 s" "tests/x 2-test.sh took 8 s"); _TEST_SLOW_FILES=("tests/x 1-test.sh" "tests/x 2-test.sh")
_trw test "$A7" "$O7"
_TEST_SLOW_FINDINGS=(); _TEST_SLOW_FILES=()
assert_eq "[R7] six failures, six records: a check failing twice, a | in a name, a path with a space" "6" "$(jq '.records | length' "$A7/test-output.json")"
assert_eq "[R7] ...each slow file named whole" "tests/x 1-test.sh|tests/x 2-test.sh" "$(jq -r '[.records[] | select(.fields.check == "a test file far slower than the rest") | .fields.files[0]] | join("|")' "$A7/test-output.json")"

# ── R8 ───────────────────────────────────────────────────────────────────────
A8="$TEST_TEMP_DIR/r8/artifacts"; mkdir -p "$A8"; _withchange "$A8"; O8="$A8/test-output.json"; R8F="$A8/test-output.json"
_o8() { jq -r '[.records[] | select(.state == "open") | .fields.check] | join("|")' "$R8F"; }
export ZBUILD_STAGE_TRY=81
_test_write_result "$O8" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c1", "detail": ""}]}]' >/dev/null 2>&1
_TEST_SLOW_FINDINGS=("tests/unit/s-test.sh took 99 s"); _TEST_SLOW_FILES=("tests/unit/s-test.sh")
_trw test "$A8" "$O8"; _TEST_SLOW_FINDINGS=(); _TEST_SLOW_FILES=()
export ZBUILD_STAGE_TRY=82
_test_write_result "$O8" error broken 127 "" "" "npm: command not found" true "cmd" "summary_unavailable" full >/dev/null 2>&1
_trw test "$A8" "$O8"
assert_eq "[R8] a suite that did not run to its end closes nothing" "c1|a test file far slower than the rest" \
    "$(_o8)"
export ZBUILD_STAGE_TRY=83
_test_write_result "$O8" fail exited 1 0 1 "out" true "cmd" "" targeted "" "" "" "" "" "" \
    '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c1", "detail": ""}]}]' >/dev/null 2>&1
_TEST_SLOW_TIMED=("tests/unit/other-test.sh"); _trw test "$A8" "$O8"
assert_eq "[R8] an own check that did not measure the file closes none of its records" "c1|a test file far slower than the rest" \
    "$(_o8)"
export ZBUILD_STAGE_TRY=84
_TEST_SLOW_TIMED=("tests/unit/s-test.sh"); _trw test "$A8" "$O8"; _TEST_SLOW_TIMED=()
assert_eq "[R8] ...one that measured it and found nothing closes it" "c1" "$(_o8)"
export ZBUILD_STAGE_TRY=85
_TEST_FP_FINDINGS=("tests/unit/fp-test.sh was changed after its tests were written"); _TEST_FP_FILES=("tests/unit/fp-test.sh")
_trw test "$A8" "$O8"; _TEST_FP_FINDINGS=(); _TEST_FP_FILES=()
export ZBUILD_STAGE_TRY=86
_TEST_FP_CHECKED=("tests/unit/other-test.sh"); _trw test "$A8" "$O8"
assert_eq "[R8] the fingerprint check that did not check the file closes none of its records" "c1|an assertion file changed after its tests were written" \
    "$(_o8)"
export ZBUILD_STAGE_TRY=87
_TEST_FP_CHECKED=("tests/unit/fp-test.sh"); _trw test "$A8" "$O8"; _TEST_FP_CHECKED=()
assert_eq "[R8] ...one that checked it and found it unchanged closes it" "c1" "$(_o8)"

# ── R9 ───────────────────────────────────────────────────────────────────────
A9="$TEST_TEMP_DIR/r9/artifacts"; mkdir -p "$A9"; printf '{"output": 1, "by": "test", "records": "x"}' > "$A9/test-output.json"
_test_write_result "$A9/test-output.json" pass completed 0 1 0 "out" true "cmd" "" full >/dev/null 2>&1
_trw test "$A9" "$A9/test-output.json" 2> "$A9/err"; _rc=$?
assert_eq "[R9] a records file test cannot use is refused even with nothing to change" "2|yes" "$_rc|$(grep -q 'is not a records file' "$A9/err" && echo yes || echo no)"
_n9=0
for _bad in "not json at all" '{"output": 1, "by": "test", "records": [' FOLDER '{}' '{' '[]'; do
    _n9=$((_n9 + 1)); _B="$TEST_TEMP_DIR/r9-$_n9"; mkdir -p "$_B"; cp "$A9/test-output.json" "$_B/"
    if [[ "$_bad" == FOLDER ]]; then rm -f "$_B/test-output.json"; mkdir "$_B/test-output.json"; else printf '%s' "$_bad" > "$_B/test-output.json"; fi
    _trw test "$_B" "$_B/test-output.json" 2>/dev/null; _rc=$?
    assert_eq "[R9] ...refused (rc 2) with nothing to change: ${_bad:0:12}" "2" "$_rc"
done
# That run stopping as terminal is pinned where the acceptance check runs for
# real: tests/integration/test-checks-own-run-test.sh R9.

# ── R10 ──────────────────────────────────────────────────────────────────────
A10="$TEST_TEMP_DIR/r10/artifacts"; mkdir -p "$A10"; O10="$A10/test-output.json"
_test_write_result "$O10" pass completed 0 1 0 "out" true "cmd" "" full >/dev/null 2>&1
export ZBUILD_STAGE_TRY=101
_TEST_AG=(); _TEST_AG_UNMEASURED=()
_test_acceptance_records "the acceptance check" "" "$(_ag_problems_json tautology:DSSPEC-1 untagged_spec:DSSPEC-2)" tautology:DSSPEC-1 untagged_spec:DSSPEC-2
_TEST_AG_RAN=1; _trw test "$A10" "$O10"
assert_eq "[R10] each problem the acceptance check reports is one record about its id, naming every kind the check says must change" \
    "DSSPEC-1: tautology|design-part test|DSSPEC-1|DSSPEC-2: untagged spec|test|DSSPEC-2" \
    "$(jq -r '[.records[] | "\(.text)|\(.fields.fix)|\(.fields.about)"] | join("|")' "$A10/test-output.json")"
assert_eq "[R10] ...of type acceptance" "acceptance|acceptance" "$(jq -r '[.records[].fields.type] | join("|")' "$A10/test-output.json")"
assert_contains "[R10] ...why, the check's own words" "$(jq -r '.records[] | select(.fields.about == "DSSPEC-2") | .fields.failure' "$A10/test-output.json")" "DSSPEC-2: no assertion in the test files carries its tag"
export ZBUILD_STAGE_TRY=102
_TEST_AG=(); _TEST_AG_RAN=0; _trw test "$A10" "$O10"
assert_eq "[R10] a try the check did not run on closes none of its records" "open open" "$(jq -r '[.records[].state] | join(" ")' "$A10/test-output.json")"
export ZBUILD_STAGE_TRY=103
_TEST_AG=(); _test_acceptance_records "the acceptance check" "" "$(_ag_problems_json untagged_spec:DSSPEC-2)" untagged_spec:DSSPEC-2
_TEST_AG_RAN=1; _trw test "$A10" "$O10"; _TEST_AG=(); _TEST_AG_RAN=0
assert_eq "[R10] ...one it ran on and no longer reports closes" "closed open" "$(jq -r '[.records[].state] | join(" ")' "$A10/test-output.json")"
export ZBUILD_STAGE_TRY=104
_TEST_AG=(); _TEST_AG_RAN=1; _TEST_AG_UNMEASURED=("DSSPEC-2"); _trw test "$A10" "$O10"
assert_eq "[R10] a problem the check reported but could not measure keeps its record open" "closed open" "$(jq -r '[.records[].state] | join(" ")' "$A10/test-output.json")"
export ZBUILD_STAGE_TRY=105
_TEST_AG_UNMEASURED=("*"); _trw test "$A10" "$O10"
assert_eq "[R10] ...and when it measured nothing it names, every record stays open" "closed open" "$(jq -r '[.records[].state] | join(" ")' "$A10/test-output.json")"
_TEST_AG_UNMEASURED=(); _TEST_AG_RAN=0
A11="$TEST_TEMP_DIR/r10b/artifacts"; mkdir -p "$A11"; _withchange "$A11"
_test_write_result "$A11/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/x-test.sh", "reason": "x", "points_at": [], "finished": true, "checks": [{"check": "acceptance: gate writes result", "detail": ""}]}]' >/dev/null 2>&1
export ZBUILD_STAGE_TRY=106; _trw test "$A11" "$A11/test-output.json"
_test_write_result "$A11/test-output.json" fail exited 1 0 1 "out" true "cmd" "" targeted "" "" "" "" "" "" \
    '[{"file": "tests/unit/y-test.sh", "reason": "x", "points_at": [], "finished": true, "checks": [{"check": "c", "detail": ""}]}]' >/dev/null 2>&1
export ZBUILD_STAGE_TRY=107; _TEST_AG_RAN=1; _trw test "$A11" "$A11/test-output.json"; _TEST_AG_RAN=0
assert_eq "[R10] a suite check named like an acceptance one is the suite's: a narrowed run that did not run it keeps it open" "open" \
    "$(jq -r '.records[] | select(.fields.check == "acceptance: gate writes result") | .state' "$A11/test-output.json")"

# ── R12 ──────────────────────────────────────────────────────────────────────
# Audit A2: a failing check is one finding naming both kinds that may fix it,
# about the test record of its file; it quotes the file and the check, and
# why it failed is its failure, so a new why is the same claim, never a new record.
A12b="$TEST_TEMP_DIR/r12/artifacts"; mkdir -p "$A12b"; _withchange "$A12b"; _t12=""
zb_rec_new_v _t12 "$A12b/test-author-output.json" test-author test TATEST "the test k" '{"file": "tests/unit/k-test.sh"}'
export ZBUILD_STAGE_TRY=121
_test_write_result "$A12b/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true, "checks": [{"check": "k1", "detail": "got 2"}]}]' >/dev/null 2>&1
_trw test "$A12b" "$A12b/test-output.json"
_r12() { jq -r '[.records[] | select(.state == "open") | "\(.id) \(.fields.about) \(.fields.fix) \(((.history // [])[0].quote // .fields.quote)) \(.fields.failure)"] | join("|")' "$A12b/test-output.json"; }
assert_eq "[R12] one finding, about the test record of its file (before the change it points at), both kinds to fix, quoting the file and the check, why in its failure" \
    "TEKXX-1 $_t12 test change tests/unit/k-test.sh | k1 got 2" "$(_r12)"
export ZBUILD_STAGE_TRY=122
_test_write_result "$A12b/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true, "checks": [{"check": "k1", "detail": "got 3"}]}]' >/dev/null 2>&1
_trw test "$A12b" "$A12b/test-output.json"
assert_eq "[R12] failing for another why: the same records, their failure the current one" \
    "TEKXX-1 $_t12 test change tests/unit/k-test.sh | k1 got 3" "$(_r12)"

# ── R13-R15 ──────────────────────────────────────────────────────────────────
_f13() { _test_write_result "$1/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true, "checks": [{"check": "k1", "detail": "got 2"}]}]' >/dev/null 2>&1
    _trw test "$1" "$1/test-output.json"; }
_st() { jq -r '[.records[] | "\(.id) \(.state) \(.fields.about)"] | join("|")' "$1/test-output.json"; }
A13="$TEST_TEMP_DIR/r13/artifacts"; mkdir -p "$A13"; _withchange "$A13"
export ZBUILD_STAGE_TRY=131; _f13 "$A13"
zb_rec_move "$A13/test-output.json" test TEKXX-1 overturned
export ZBUILD_STAGE_TRY=132; _f13 "$A13"
assert_eq "[R13] an overturned finding failing again is a new record; the overturned one stays" \
    "TEKXX-1 overturned BUWORK-1|TEKXX-2 open BUWORK-1" "$(_st "$A13")"
A14="$TEST_TEMP_DIR/r14/artifacts"; mkdir -p "$A14"; _withchange "$A14"
export ZBUILD_STAGE_TRY=141; _f13 "$A14"
_t14=""; zb_rec_new_v _t14 "$A14/test-author-output.json" test-author test TATEST "the test k" '{"file": "tests/unit/k-test.sh"}'
export ZBUILD_STAGE_TRY=142; _f13 "$A14"
assert_eq "[R14] once its file has a test record, the failure is about it: another claim, so a new record; the one about the change closes" \
    "TEKXX-1 closed BUWORK-1|TEKXX-2 open $_t14" "$(_st "$A14")"
_f14u() { _test_write_result "$1/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": false, "checks": [{"check": "k1", "detail": "got 2"}]}]' >/dev/null 2>&1
    _trw test "$1" "$1/test-output.json"; }
A14u="$TEST_TEMP_DIR/r14u/artifacts"; mkdir -p "$A14u"; _hydrate_texts_write "$A14u/hydrate-output.json" '{"title": "Guard the pipes", "body": "No pipe into grep -q."}' > /dev/null   # as in every run (D-3)
export ZBUILD_STAGE_TRY=143; _f14u "$A14u"; _withchange "$A14u"
export ZBUILD_STAGE_TRY=144; _f14u "$A14u"
assert_eq "[R14] ...in a file that did not run to its end too: the new claim replaces the old, one open" \
    "TEKXX-1 closed HYTEXT-1|TEKXX-2 open BUWORK-1" "$(_st "$A14u")"
A14s="$TEST_TEMP_DIR/r14s/artifacts"; mkdir -p "$A14s"
_test_write_result "$A14s/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": [], "finished": true, "checks": [{"check": "k one", "detail": ""}, {"check": "k  one", "detail": ""}]}]' >/dev/null 2>&1
export ZBUILD_STAGE_TRY=145; _trw test "$A14s" "$A14s/test-output.json"; _rc=$?
assert_eq "[R14] two checks that differ only in their spaces are one claim: one finding, the write taken" "0|1" \
    "$_rc|$(jq '.records | length' "$A14s/test-output.json" 2>/dev/null)"
# Decided with the user 2026-12-11: what a failure points at is part of its claim,
# so pointing elsewhere is a new finding; the old one closes.
A14p="$TEST_TEMP_DIR/r14p/artifacts"; mkdir -p "$A14p"; _withchange "$A14p"; _hydrate_texts_write "$A14p/hydrate-output.json" '{"title": "Guard the pipes", "body": "No pipe into grep -q."}' > /dev/null   # as in every run (D-3)
export ZBUILD_STAGE_TRY=146; _f13 "$A14p"
_test_write_result "$A14p/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": [], "finished": true, "checks": [{"check": "k1", "detail": "got 2"}]}]' >/dev/null 2>&1
export ZBUILD_STAGE_TRY=147; _trw test "$A14p" "$A14p/test-output.json"
assert_eq "[R14] the same check pointing elsewhere is another claim: a new finding, the old one closed" \
    "TEKXX-1 closed BUWORK-1|TEKXX-2 open HYTEXT-1" "$(_st "$A14p")"
A15="$TEST_TEMP_DIR/r15/artifacts"; mkdir -p "$A15"; _withchange "$A15"
_test_write_result "$A15/test-output.json" pass completed 0 1 0 "out" true "cmd" "" full >/dev/null 2>&1
export ZBUILD_STAGE_TRY=151; _TEST_AG=()
_test_acceptance_records "the acceptance check" "" "$(_ag_problems_json unclaimed_code:plugins/x/a.sh)" unclaimed_code:plugins/x/a.sh
_TEST_AG_RAN=1; _trw test "$A15" "$A15/test-output.json"; _TEST_AG=(); _TEST_AG_RAN=0
assert_eq "[R15] an acceptance problem naming a file is about that file's change record" "BUWORK-1" \
    "$(jq -r '[.records[].fields.about] | join("|")' "$A15/test-output.json")"

# ── R4 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=5
_failures '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c1", "detail": ""}, {"check": "c2", "detail": ""}, {"check": "c3", "detail": ""}]}]'
_shim="$TEST_TEMP_DIR/shim"; mkdir -p "$_shim"; _pl="$TEST_TEMP_DIR/execs.log"
for _b in jq mv mkdir; do
    _w="$(command -v "$_b")" || continue
    printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$_pl" "$_w" > "$_shim/$_b"; chmod +x "$_shim/$_b"
done
zb_test_index_dir "$ART"; : > "$_pl"; ( PATH="$_shim"; _test_records_write test "$ART" "$OUT" ) > /dev/null 2>&1; _rc=$?
assert_eq "[R4] a try's records are one write: two jq (the changes, the write) and one mv, nothing else" "0|jq jq mv" "$_rc|$(tr '\n' ' ' < "$_pl" | sed 's/ $//')"
_A2="$TEST_TEMP_DIR/pass/artifacts"; mkdir -p "$_A2"; jq -cn '{output: 1, outcome: "pass", reason: "r", data: {}}' > "$_A2/test-output.json"
_trw test "$_A2" "$_A2/test-output.json"
# #2754: the file holds its verdict; no records part is written after it.
assert_eq "[R4] a passing try with no records yet writes none" "no" "$(jq -r 'if has("records") or has("by") then "yes" else "no" end' "$_A2/test-output.json" 2>/dev/null)"

# ── R5 ───────────────────────────────────────────────────────────────────────
_A5="$TEST_TEMP_DIR/r5/artifacts"; mkdir -p "$_A5"; printf '{"output": 1, "by": "test", "records": "x"}' > "$_A5/test-output.json"
_failures '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": []}]'
# #2754: the result and its records are one file; its records part is not a list.
jq -c '. + {by: "test", records: "x"}' "$OUT" > "$_A5/test-output.json"
_trw test "$_A5" "$_A5/test-output.json" 2> "$_A5/err"; _rc=$?
assert_eq "[R5] a records file that cannot be used: rc 2, the library naming it" "2|yes" "$_rc|$(grep -q 'is not a records file' "$_A5/err" && echo yes || echo no)"
# A passing try that must close an open record, in a folder that cannot be written.
_A6="$TEST_TEMP_DIR/r6/artifacts"; mkdir -p "$_A6"; cp "$OUT" "$_A6/o.json"
_test_write_result "$_A6/o.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": []}]' >/dev/null 2>&1
_trw test "$_A6" "$_A6/o.json"
_test_write_result "$_A6/test-output.json" pass completed 0 1 0 "out" true "cmd" "" full >/dev/null 2>&1
# Rules the library cannot read (ZBUILD_RECORD_RULES, its folder for a test):
# the write fails (rc 3), the result itself is still written.
mkdir -p "$TEST_TEMP_DIR/no-rules"
ZBUILD_RECORD_RULES="$TEST_TEMP_DIR/no-rules" bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/plugins/tool/test/plugin.sh"
    _test_own_checks test "$2/state/pipeline-state.json" "$3/test-output.json" "$2"' _ "$REPO_ROOT" "$TEST_TEMP_DIR" "$_A6" >/dev/null 2>&1
_A5="$_A6"
_sl="$(zb_rec_status_line 3 "$_A5/test-output.json" test "" 2>/dev/null | cut -c1-30)"
assert_eq "[R5] ...its reason in zb_rec_status_line's words" "yes|yes" \
    "$([[ -n "$_sl" ]] && echo yes || echo no)|$([[ "$(jq -r '.reason' "$_A5/test-output.json")" == *"$_sl"* ]] && echo yes || echo no)"

# ── R11 ──────────────────────────────────────────────────────────────────────
A11="$TEST_TEMP_DIR/a11/artifacts"; mkdir -p "$A11"; OUT11="$A11/test-output.json"; REC11="$A11/test-output.json"
_ta=() ; _x=""
for _f in tests/a-test.sh tests/b-test.sh; do zb_rec_new_v _x "$A11/test-author-output.json" test-author test TATEST "the test $_f" "{\"file\": \"$_f\"}"; _ta+=("$_x"); done
_ca="" _cb="" _cd=""
zb_rec_new_v _ca "$A11/build-output.json" build change BUSTEP "the change to a.sh" '{"files": ["a.sh"]}'
zb_rec_new_v _cb "$A11/build-output.json" build change BUSTEP "the change to b.sh" '{"files": ["b.sh"]}'
zb_rec_new_v _cd "$A11/build-output.json" build change BUSTEP "a change done" '{"files": ["c.sh"]}'; zb_rec_move "$A11/build-output.json" build "$_cd" "done"
_holds() { jq -r '[(.answers // [])[] | select(.state == "holds") | .id] | sort | join(" ")' "$REC11"; }
_test_write_result "$OUT11" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/a-test.sh", "reason": "x", "points_at": ["a.sh"], "finished": true, "checks": [{"check": "no x", "detail": ""}]}]' >/dev/null 2>&1
_trw test "$A11" "$OUT11"; _rc=$?
assert_eq "[R11] holds on each open test and change no finding is about; none on the one it is about, nor on a closed one" \
    "0|$_ca $_cb ${_ta[1]}" "$_rc|$(_holds)"
assert_eq "[R11] ...each a sound answer, with the state it saw" "0|open open written" \
    "$(zb_rec_check "$REC11" >/dev/null 2>&1; echo $?)|$(jq -r '[(.answers // [])[] | select(.state == "holds") | .seen] | sort | join(" ")' "$REC11")"
export ZBUILD_STAGE_TRY=12
_trw test "$A11" "$OUT11"
assert_eq "[R11] stated once for each move: the next try says nothing again" "$_ca $_cb ${_ta[1]}" "$(_holds)"
zb_rec_move "$A11/build-output.json" build "$_cb" not-mine
_trw test "$A11" "$OUT11"
assert_eq "[R11] ...moved by its creator, it is stated again" "$_ca $_cb $_cb ${_ta[1]}" "$(_holds)"
A12="$TEST_TEMP_DIR/a12/artifacts"; mkdir -p "$A12"; cp "$A11/test-author-output.json" "$A11/build-output.json" "$A12/"
_test_write_result "$A12/test-output.json" pass completed 0 1 0 "out" true "cmd" "" full >/dev/null 2>&1
printf 'x\ntotal: ABORTED\n' > "$A12/test-output.log"
_trw test "$A12" "$A12/test-output.json"
assert_eq "[R11] a suite that did not run to its end states nothing" "" \
    "$(jq -r '[(.answers // [])[] | .id] | join(" ")' "$A12/test-output.json" 2>/dev/null)"
assert_eq "[R11] test's manifest answers tests and changes" "change test" \
    "$(source "$REPO_ROOT/scripts/lib/manifest-records.sh"; s=""; zb_manifest_records_v s "$REPO_ROOT/config/stages/test.yaml" answers; tr ' ' '\n' <<< "$s" | grep -E '^(change|test)$' | sort | tr '\n' ' ' | sed 's/ $//')"

unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_RECORDS ZBUILD_STAGE_INPUT_PATHS   # each section below hands on its own index
# ── R16 ──────────────────────────────────────────────────────────────────────
A16="$TEST_TEMP_DIR/r16/artifacts"; mkdir -p "$A16"; _withchange "$A16"; _t16=""
mkdir -p "$TEST_TEMP_DIR/r16-other/artifacts"; zb_rec_new_v _t16 "$TEST_TEMP_DIR/r16-other/artifacts/test-author-output.json" test-author test TATEST "the test k" '{"file": "tests/unit/k-test.sh"}'
zb_test_stage_index "$A16/index.json" "build_records=$A16/build-output.json"
export ZBUILD_STAGE_TRY=161
_test_write_result "$A16/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true, "checks": [{"check": "k1", "detail": "got 2"}]}]' >/dev/null 2>&1
ZBUILD_STAGE_INPUTS="$A16/index.json" _test_records_write test "$A16" "$A16/test-output.json"
_b16="$(jq -r '.records[0].id' "$A16/build-output.json")"
assert_eq "[R16] a test record in a file the index does not name is not what the failure is about: the change record is" \
    "$_b16" "$(jq -r '[.records[] | select(.state == "open")][0].fields.about' "$A16/test-output.json")"

unset ZBUILD_STAGE_RECORDS

# ── R17 ──────────────────────────────────────────────────────────────────────
# Another stage's records file the index names that cannot be read (cut
# short) stops the write, naming that file: never read as no records, so a
# failure is never written as about nothing (audit B). An index handed on
# without its records files is refused the same way.
A17="$TEST_TEMP_DIR/r17/artifacts"; mkdir -p "$A17"; _withchange "$A17"
printf '{"output":1,"by":"test-author","records":[' > "$A17/test-author-output.json"
zb_test_stage_index "$A17/index.json" "build_records=$A17/build-output.json" "test_author_records=$A17/test-author-output.json"
export ZBUILD_STAGE_TRY=171
_test_write_result "$A17/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file": "tests/unit/k-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true, "checks": [{"check": "k1", "detail": "got 2"}]}]' >/dev/null 2>&1
# #2754: test's verdict is in its one file; nothing written is no records part after it.
_v17="$(cat "$A17/test-output.json")"
_norec() { jq -r 'if has("records") or has("by") then "yes" else "no" end' "$1" 2>/dev/null || echo no; }
_e17="$(ZBUILD_STAGE_INPUTS="$A17/index.json" _test_records_write test "$A17" "$A17/test-output.json" 2>&1)"; _r17=$?
assert_eq "[R17] a records file of another stage cut short: the write fails as a file it cannot use (rc 2), nothing written" "2|no" \
    "$_r17|$(_norec "$A17/test-output.json")"
assert_contains "[R17] ...naming that file" "$_e17" "$A17/test-author-output.json"
A17b="$TEST_TEMP_DIR/r17b/artifacts"; mkdir -p "$A17b"; _withchange "$A17b"; cp "$A17/test-output.json" "$A17b/"
zb_test_stage_index "$A17b/index.json" "build_records=$A17b/build-output.json"; unset ZBUILD_STAGE_RECORDS
_e17="$(ZBUILD_STAGE_INPUTS="$A17b/index.json" _test_records_write test "$A17b" "$A17b/test-output.json" 2>&1)"; _r17=$?
assert_eq "[R17] an index without its records files: refused the same way" "2|no" \
    "$_r17|$(_norec "$A17b/test-output.json")"
assert_contains "[R17] ...saying so" "$_e17" "without its records files"
# JSON that is no records file — a result, an object with no records — is
# refused the same way, as every other stage's reader refuses it.
for _bad in '{"output":1,"verdict":"pass"}' '{}' '{"output":1,"by":"test-author","records":null}'; do
    printf '%s\n' "$_v17" > "$A17/test-output.json"; printf '%s' "$_bad" > "$A17/test-author-output.json"
    zb_test_stage_index "$A17/index.json" "build_records=$A17/build-output.json" "test_author_records=$A17/test-author-output.json"
    _e17="$(ZBUILD_STAGE_INPUTS="$A17/index.json" _test_records_write test "$A17" "$A17/test-output.json" 2>&1)"; _r17=$?
    assert_eq "[R17] JSON that is no records file ($_bad): refused, nothing written" "2|no" \
        "$_r17|$(_norec "$A17/test-output.json")"
    assert_contains "[R17] ...naming that file" "$_e17" "$A17/test-author-output.json"
done
unset ZBUILD_STAGE_RECORDS

print_test_results
exit $((FAIL > 0))
