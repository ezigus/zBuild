#!/usr/bin/env bash
# tests/unit/test-author-records-test.sh — test-author keeps what it raises and
# its answers to other stages' records in its own records file (#2677, ADR-077;
# decided with the user 2026-12-04).
#
# Why: test-author's findings were a list in its result and two routed files
# (design, code). A list cannot say a finding was fixed, and "not mine" needed
# a file per receiver. Now each finding is a record test-author alone closes,
# and "done" and "not mine" alike are answers on the record they answer.
#
# TR1 [change] each finding of its own is a record naming who fixes it (fix:
#              test, or design for a SPEC no test can prove)
# TR2 [change] a try whose checks ran to the end closes each of its records it
#              did not find again, keeps the id of one it found again, and
#              raises a closed one found again as a new record (D-3, decided with the user 2026-12-15: a closed finding is never reopened)
# TR3 [change] a try that ended before its checks ran (a report that ended the
#              round, a cut-off call) closes none
# (TR4, TR5: test-author's answers are written by its take, which keeps only a
#  real answer to a record it was shown — test-author-reply-form-test.sh,
#  stage-record-answers-test.sh.)
# TR4 [retired] its answer to another stage's record is kept in its own file:
#              done (or wrong) answered, not mine not-mine naming who fixes it
#              when it says (code, design); the answer's text is whole
# TR5 [change] only a real answer to a record it was shown is written: not one
#              to an id no records file holds (a stage not moved yet), to its
#              own record, to one not in its prompt, with no answer word, or
#              empty — and such a line never stops the write; a "not mine"
#              naming test-author itself names no one
# TR6 [change] its records take a code of their own (TAREC), never the one its
#              routed outputs number from (TAFND): one id, one finding
# TR7 [change] a finding written on several lines is kept on its lines
# TR13 [audit A2] a finding is about one record: the test record of its file,
#              else the SPEC its text names first, else none (never guessed)
# TR15 [audit A2] its findings are matched by the one claim (f_same): its
#              type, record, kinds and quote (the file and what it found)
# TR14 [audit A2, F19] an overturned finding found again is a new record
# TR10 [change] a before-run finding closes only when its file ran that try,
#              or the file is no longer a test file of the contract
# (TR8 retired, #2679: the answers bridge it checked is gone — every stage
#  that raises findings keeps them as records.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test-author keeps its findings and answers as records (#2677)"
setup_test_env "test-author-records"
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

ART="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ART"
R="$ART/test-author-output.json"
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
# The contract's SPECs: what a finding of its own checks is about, with no test record of its file.
_TA_SPEC_IDS=" DSSPEC-1 DSSPEC-2 "
_rec() { jq -r --arg t "$1" '[.records[] | select(.text == $t)][-1] | "\(.id)|\(.state)|\(.fields.fix)"' "$R"; }   # the newest of that text

# ── TR1 ──────────────────────────────────────────────────────────────────────
_TA_REC_LINES=("test"$'\x1f'"SPEC-1: the assertion checks the exit code, not the message" \
               "design"$'\x1f'"SPEC-2 cannot be proven by any test: no output names the lock")
_ta_records_write "$ART" all
assert_eq "[TR1] its finding about a test is a record it fixes itself" "TAREC-1|open|test" "$(_rec "SPEC-1: the assertion checks the exit code, not the message")"
assert_eq "[TR1] each is of type own-check, as its manifest declares (#2677 step 5)" "own-check" "$(jq -r '[.records[].fields.type] | unique | join(",")' "$R")"
assert_eq "[TR1] ...one only design can fix names design" "TAREC-2|open|design-part" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"

# ── TR2 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=2
_TA_REC_LINES=("test"$'\x1f'"SPEC-1: the assertion checks the exit code, not the message")
_ta_records_write "$ART" all
assert_eq "[TR2] one found again keeps its id" "TAREC-1|open|test" "$(_rec "SPEC-1: the assertion checks the exit code, not the message")"
assert_eq "[TR2] one not found again on a try whose checks ran is closed" "TAREC-2|closed|design-part" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"
export ZBUILD_STAGE_TRY=3
_TA_REC_LINES=("design"$'\x1f'"SPEC-2 cannot be proven by any test: no output names the lock")
_ta_records_write "$ART" all
assert_eq "[TR2] a closed one found again is a new record; the closed one stays closed" "TAREC-3|open|design-part|closed" \
    "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")|$(jq -r '.records[] | select(.id == "TAREC-2") | .state' "$R")"
assert_eq "[TR2] ...and the one fixed is closed" "TAREC-1|closed|test" "$(_rec "SPEC-1: the assertion checks the exit code, not the message")"

# ── TR3 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
_TA_REC_LINES=("design"$'\x1f'"SPEC-3 already met by the code from before this change")
_ta_records_write "$ART" add
assert_eq "[TR3] a try that ended before its checks ran adds what it found" "TAREC-4|open|design-part" "$(_rec "SPEC-3 already met by the code from before this change")"
assert_eq "[TR3] ...and closes none" "TAREC-3|open|design-part" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"
_TA_REC_LINES=()
_ta_records_write "$ART" none
assert_eq "[TR3] a cut-off try changes none of its records" "TAREC-4|open|design-part" "$(_rec "SPEC-3 already met by the code from before this change")"

# ── TR4 ──────────────────────────────────────────────────────────────────────
# test's records, by test's own writer: one failing check.
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
_test_write_result "$ART/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/lock-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"LOCK-1","detail":"held"},{"check":"LOCK-2","detail":"held"},{"check":"LOCK-3","detail":"held"}]}]' >/dev/null 2>&1
_test_records_write test "$ART" "$ART/test-output.json"
_id1="$(jq -r '.records[] | select(.fields.check == "LOCK-1") | .id' "$ART/test-output.json")"
_id2="$(jq -r '.records[] | select(.fields.check == "LOCK-2") | .id' "$ART/test-output.json")"
_id3="$(jq -r '.records[] | select(.fields.check == "LOCK-3") | .id' "$ART/test-output.json")"
# ── TR6 ──────────────────────────────────────────────────────────────────────
assert_eq "[TR6] its records take a code of their own, not its routed outputs' TAFND" "0" "$(jq '[.records[] | select(.id | startswith("TAFND-"))] | length' "$R")"

# ── TR7 ──────────────────────────────────────────────────────────────────────
_ta_records_set "$ART" add design "SPEC-5 cannot be proven"$'\x1e'"SPEC-5: Given x"$'\x1e'"  G1: no test sees it"
assert_eq "[TR7] a finding written on several lines is kept on its lines" "SPEC-5 cannot be proven
SPEC-5: Given x
  G1: no test sees it" "$(jq -r '.records[] | select(.text | startswith("SPEC-5")) | .text' "$R")"

# ── TR9 ──────────────────────────────────────────────────────────────────────
# TR9: a before-run finding is matched by what it found, never by its log tail
# alone: the same finding with a new tail keeps its id; another finding for the
# same file is a record of its own.
_TA_BEFORE_RAN=("tests/a-test.sh")
_nl="SPEC-7: no line tagged [SPEC-7] appeared in tests/a-test.sh's output on the code from before this change"
_TA_REC_FILE=(["$_nl: tail one"]="tests/a-test.sh"); _ta_records_set "$ART" add test "$_nl: tail one"
_TA_REC_FILE=(["$_nl: tail two"]="tests/a-test.sh"); _ta_records_set "$ART" add test "$_nl: tail two"
assert_eq "[TR9] the same before-run finding with a new log tail keeps its record" "1" "$(jq --arg t "$_nl" '[.records[] | select(.text | startswith($t))] | length' "$R")"
_pp="SPEC-7: tests/a-test.sh passes on the code from before this change — a requirement that needs code must have a test that fails there"
_TA_REC_FILE=(["$_pp"]="tests/a-test.sh"); _ta_records_set "$ART" add test "$_pp"
assert_eq "[TR9] ...another finding for the same file and SPEC is a record of its own" "open" "$(jq -r --arg t "$_pp" '.records[] | select(.text == $t) | .state' "$R")"
_fo="SPEC-7: tests/a-test.sh fails on the code from before this change, which the design says already does this — the test or the [done] is wrong"
_TA_REC_FILE=(["$_fo. It said: got /tmp/a"]="tests/a-test.sh"); _ta_records_set "$ART" add test "$_fo. It said: got /tmp/a"
_TA_REC_FILE=(["$_fo. It said: got /tmp/b"]="tests/a-test.sh"); _ta_records_set "$ART" add test "$_fo. It said: got /tmp/b"
assert_eq "[TR9] ...as is a failing test's finding with new words from the test" "1" "$(jq --arg t "$_fo" '[.records[] | select(.text | startswith($t))] | length' "$R")"

# ── TR10 ─────────────────────────────────────────────────────────────────────
# TR10: a before-run finding closes only when its file was run that try, or
# its file is no longer one of the contract's test files (nothing will run it
# again); a file still listed but not run keeps it open.
_old="SPEC-8: tests/old-test.sh passes on the code from before this change — a requirement that needs code must have a test that fails there"
_TA_REC_FILE=(["$_old"]="tests/old-test.sh"); _ta_records_set "$ART" add test "$_old"
_TA_BEFORE_RAN=("tests/new-test.sh"); _TA_BEFORE_LISTED=("tests/old-test.sh" "tests/new-test.sh"); _TA_REC_FILE=()
_ta_records_set "$ART" all
assert_eq "[TR10] a file still listed but not run this try keeps its before-run record open" "open" "$(jq -r --arg t "$_old" '.records[] | select(.text == $t) | .state' "$R")"
_TA_BEFORE_LISTED=("tests/new-test.sh")
_ta_records_set "$ART" all
assert_eq "[TR10] ...one no longer a test file of the contract is closed" "closed" "$(jq -r --arg t "$_old" '.records[] | select(.text == $t) | .state' "$R")"

# ── TR13 / TR14 ──────────────────────────────────────────────────────────────
# Audit A2: a finding is about one record. With no test record of its file, it
# is about the SPEC its text names first, else no record.
_TA_REC_FILE=(); _ta_records_set "$ART" add design "DSSPEC-2: no output shows the lock"
assert_eq "[TR13] a finding with no file is about the one SPEC its text names, and names the kind to fix" "DSSPEC-2|design-part" \
    "$(jq -r '.records[] | select(.text == "DSSPEC-2: no output shows the lock") | "\(.fields.about)|\(.fields.fix)"' "$R")"
_ta_records_set "$ART" add test "the tests share one folder"
assert_eq "[TR13] ...one naming no SPEC is about no record, never one guessed" "null|test" \
    "$(jq -r '.records[] | select(.text == "the tests share one folder") | "\(.fields.about)|\(.fields.fix)"' "$R")"
# F19: one overturned, found again, is a new record; the overturned one as it was.
_ov="$(jq -r '.records[] | select(.text == "the tests share one folder") | .id' "$R")"
zb_rec_move "$R" test-author "$_ov" overturned '{"text": "overturned"}' > /dev/null || echo "fixture: the move to overturned was refused" >&2
_ta_records_set "$ART" add test "the tests share one folder"
assert_eq "[TR14] an overturned finding found again is a new record; the overturned one as it was" "2|overturned|open" \
    "$(jq -r '[.records[] | select(.text == "the tests share one folder")] | "\(length)|\(.[0].state)|\(.[1].state)"' "$R")"
_ta_records_set "$ART" add test "the tests share one temp file"
assert_eq "[TR15] another finding about no record, the same kind to fix, is another record" "2" \
    "$(jq '[.records[] | select(.state == "open" and (.text | startswith("the tests share one")))] | length' "$R")"
assert_eq "[TR15] ...each quoting what it found" "the tests share one folder|the tests share one temp file" \
    "$(jq -r '[.records[] | select(.state == "open" and (.text | startswith("the tests share one"))) | ((.history // [])[0].quote // .fields.quote)] | join("|")' "$R")"

# ── TR11 ─────────────────────────────────────────────────────────────────────
# #2677 step 7: a test record for each test file of the acceptance contract,
# naming the SPECs it proves, matched by its file; one no longer in the
# contract is removed.
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
R11="$TEST_TEMP_DIR/repo11"; A11="$TEST_TEMP_DIR/a11"; mkdir -p "$R11/tests/unit" "$A11"
git -C "$R11" init --quiet; git -C "$R11" config user.email t@example.com; git -C "$R11" config user.name t
_iss="$(zb_test_issue)"
_t1="$(ZBUILD_ISSUE="$_iss" acceptance_spec_tag DSFLAG-1)"; _t2="$(ZBUILD_ISSUE="$_iss" acceptance_spec_tag DSFLAG-2)"
printf 'assert "%s parses" 1 1\nassert "%s prints" 1 1\n' "$_t1" "$_t2" > "$R11/tests/unit/flag-test.sh"
printf 'assert "%s prints" 1 1\n' "$_t2" > "$R11/tests/unit/print-test.sh"
git -C "$R11" add -A && git -C "$R11" commit --quiet -m base
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
zb_test_design "$A11" $'DSFLAG: proposed — the flag parses\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: it runs\nparts: Then: it is set\n\nDSFLAG: proposed — its value prints\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: it runs\nparts: Then: it prints' > /dev/null
_tr11() { jq -r '[.records[]? | select(.kind == "test") | "\(.fields.file)|\(.state)|\(.fields.requirements | join(","))|\(.fields.type)"] | join(";")' "$A11/test-author-output.json" 2>/dev/null; }
( export ZBUILD_REPO_ROOT="$R11" ZBUILD_ISSUE="$_iss"; _TA_ANSWERS=(); _TA_REC_LINES=(); _ta_records_write "$A11" all )
assert_eq "[TR11] a test record for each test file, naming the SPECs it proves" \
    "tests/unit/flag-test.sh|written|DSFLAG-1,DSFLAG-2|test-file;tests/unit/print-test.sh|written|DSFLAG-2|test-file" "$(_tr11)"
printf 'assert "%s parses" 1 1\n' "$_t1" > "$R11/tests/unit/flag-test.sh"; git -C "$R11" commit --quiet -am "one spec"
( export ZBUILD_REPO_ROOT="$R11" ZBUILD_ISSUE="$_iss"; _TA_ANSWERS=(); _TA_REC_LINES=(); _ta_records_write "$A11" all )
assert_eq "[TR11] a file whose SPECs change: its record names them now" \
    "tests/unit/flag-test.sh|written|DSFLAG-1|test-file;tests/unit/print-test.sh|written|DSFLAG-2|test-file" "$(_tr11)"
git -C "$R11" rm --quiet tests/unit/print-test.sh && git -C "$R11" commit --quiet -m gone
( export ZBUILD_REPO_ROOT="$R11" ZBUILD_ISSUE="$_iss"; _TA_ANSWERS=(); _TA_REC_LINES=(); _ta_records_write "$A11" all )
assert_eq "[TR11] a file no longer in the contract: its record removed; the other kept" \
    "tests/unit/flag-test.sh|written|DSFLAG-1|test-file;tests/unit/print-test.sh|removed|DSFLAG-2|test-file" "$(_tr11)"

# ── TR12 ─────────────────────────────────────────────────────────────────────
# The test files of the contract are found once a try: the result written
# after the records reads them from the records write, starting no git of its
# own for them (performance lens, #2677). git is real, its calls counted.
SH12="$TEST_TEMP_DIR/sh12"; mkdir -p "$SH12"; _rg="$(command -v git)"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/calls"\nexec "%s" "$@"\n' "$SH12" "$_rg" > "$SH12/git"; chmod +x "$SH12/git"
_scans() { local n=0 l; while IFS= read -r l; do [[ "$l" == *" ls-files "* ]] && n=$((n + 1)); done < "$SH12/calls" 2>/dev/null; : > "$SH12/calls"; printf '%s' "$n"; }
( export ZBUILD_REPO_ROOT="$R11" ZBUILD_ISSUE="$_iss" PATH="$SH12:$PATH"; _TA_CONTRACT_DIR=""; _TA_ANSWERS=(); _TA_REC_LINES=(); _ta_records_write "$A11" all )
_one="$(_scans)"
( export ZBUILD_REPO_ROOT="$R11" ZBUILD_ISSUE="$_iss" PATH="$SH12:$PATH"; _TA_CONTRACT_DIR=""; _TA_ANSWERS=(); _TA_REC_LINES=()
  _ta_records_write "$A11" all; _ta_write_result "$A11" pass "ok" > /dev/null 2>&1 )
assert_eq "[TR12] after the records write, the result lists the test files no second time" "yes|$_one" "$([[ "$_one" -gt 0 ]] && echo yes)|$(_scans)"

# ── TR16 ─────────────────────────────────────────────────────────────────────
# Its reason names its test files as they are named: a name holding & is kept
# (bash 5.2 reads & in a replacement as the matched text).
printf 'assert "%s parses" 1 1\n' "$_t1" > "$R11/tests/unit/a&b-test.sh"; git -C "$R11" add -A && git -C "$R11" commit --quiet -m amp
( export ZBUILD_REPO_ROOT="$R11" ZBUILD_ISSUE="$_iss"; _TA_ANSWERS=(); _TA_REC_LINES=()
  _ta_records_write "$A11" all; _ta_write_result "$A11" pass "@files@; ok" > /dev/null 2>&1 )
assert_contains "[TR16] the reason names a test file holding & as it is named" "$(jq -r '.reason' "$A11/test-author-output.json")" "tests/unit/a&b-test.sh"

print_test_results
exit $((FAIL > 0))
