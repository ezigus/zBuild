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
#              reopens a closed one found again
# TR3 [change] a try that ended before its checks ran (a report that ended the
#              round, a cut-off call) closes none
# TR4 [change] its answer to another stage's record is kept in its own file:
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
# TR10 [change] a before-run finding closes only when its file ran that try,
#              or the file is no longer a test file of the contract
# TR8 [change] a "not mine" to a record is not also handed to build's file
#              (test-author-code-result.json), which holds only those to a
#              finding of a stage not yet moved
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
R="$ART/test-author-records.json"
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
_rec() { jq -r --arg t "$1" '[.records[] | select(.text == $t)][0] | "\(.id)|\(.state)|\((.fields.kinds // []) | join(","))"' "$R"; }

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
assert_eq "[TR2] a closed one found again is reopened under its id" "TAREC-2|open|design-part" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"
assert_eq "[TR2] ...and the one fixed is closed" "TAREC-1|closed|test" "$(_rec "SPEC-1: the assertion checks the exit code, not the message")"

# ── TR3 ──────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
_TA_REC_LINES=("design"$'\x1f'"SPEC-3 already met by the code from before this change")
_ta_records_write "$ART" add
assert_eq "[TR3] a try that ended before its checks ran adds what it found" "TAREC-3|open|design-part" "$(_rec "SPEC-3 already met by the code from before this change")"
assert_eq "[TR3] ...and closes none" "TAREC-2|open|design-part" "$(_rec "SPEC-2 cannot be proven by any test: no output names the lock")"
_TA_REC_LINES=()
_ta_records_write "$ART" none
assert_eq "[TR3] a cut-off try changes none of its records" "TAREC-3|open|design-part" "$(_rec "SPEC-3 already met by the code from before this change")"

# ── TR4 ──────────────────────────────────────────────────────────────────────
# test's records, by test's own writer: one failing check.
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
_test_write_result "$ART/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/lock-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"LOCK-1","detail":"held"},{"check":"LOCK-2","detail":"held"},{"check":"LOCK-3","detail":"held"}]}]' >/dev/null 2>&1
_test_records_write test "$ART" "$ART/test-results.json"
_id1="$(jq -r '.records[] | select(.fields.check == "LOCK-1") | .id' "$ART/test-records.json")"
_id2="$(jq -r '.records[] | select(.fields.check == "LOCK-2") | .id' "$ART/test-records.json")"
_id3="$(jq -r '.records[] | select(.fields.check == "LOCK-3") | .id' "$ART/test-records.json")"
# The prompt as test-author is shown them: test's records (by the engine's
# drawing) and a lens finding by id; the answers by the stage's own reader.
_rl=""; zb_rec_render_lines_v _rl finding "" "$ART/test-records.json"
_prompt="$(cut -d $'\x1f' -f3 <<< "$_rl")"$'\n'"- RLREDTEAM-4 (opened by lens-red-team): no guard"$'\n'"- TAREC-3 (opened by test-author): SPEC-3 already met"
_shown_only="${_prompt//- $_id3 */}"
_reply="ANSWER $_id1: done — the assertion now waits for the release
ANSWER $_id2: not mine — the code must change: lib/lock.sh: the lock is never released
ANSWER $_id3: not mine — the design must change: SPEC-4 names no release
ANSWER RLREDTEAM-4: not mine — the code must change: lib/x.sh: no guard
ANSWER TAREC-3: wrong — the requirement is met only by new code"
_TA_ANSWERS=(); _ta_collect_answers "$_reply" "$_prompt"
_TA_REC_LINES=()
_ta_records_write "$ART" none
_ans() { jq -r --arg i "$1" '[.answers[] | select(.id == $i)][-1] | "\(.state)|\((.kinds // []) | join(","))|\(.text)"' "$R"; }
assert_eq "[TR4] done is kept as an answer on test's record, its text whole" "fixed||done — the assertion now waits for the release" "$(_ans "$_id1")"
assert_eq "[TR4] not mine naming the code is not-mine for the code" "not-mine|change|not mine — the code must change: lib/lock.sh: the lock is never released" "$(_ans "$_id2")"
assert_eq "[TR4] not mine naming the design is not-mine for the design" "not-mine|design-part|not mine — the design must change: SPEC-4 names no release" "$(_ans "$_id3")"

# ── TR5 ──────────────────────────────────────────────────────────────────────
assert_eq "[TR5] an answer to a finding no records file holds is not written there" "0" "$(jq '[.answers[] | select(.id == "RLREDTEAM-4")] | length' "$R")"
assert_eq "[TR5] ...nor one to its own record" "0" "$(jq '[.answers[] | select(.id == "TAREC-3")] | length' "$R")"
_n0="$(jq '.answers | length' "$R")"
_TA_ANSWERS=(); _ta_collect_answers "ANSWER $_id3: not mine — the design must change: x" "$_shown_only"
_ta_records_write "$ART" none
assert_eq "[TR5] ...nor one to a record its prompt did not show" "$_n0" "$(jq '.answers | length' "$R")"
_TA_ANSWERS=(); _ta_collect_answers "ANSWER $_id1:
ANSWER $_id2: I could not tell what this means
ANSWER $_id3: not mine — the test author must change it" "$_prompt"
_TA_REC_LINES=("test"$'\x1f'"SPEC-9: kept beside bad answers")
_ta_records_write "$ART" add; _rc=$?
assert_eq "[TR5] an empty answer, or one with no answer word, is not written, and never stops the write" "0|TAREC-4|open|test" "$_rc|$(_rec "SPEC-9: kept beside bad answers")"
assert_eq "[TR5] ...a not mine naming test-author itself names no one" "not-mine|" "$(_ans "$_id3" | cut -d'|' -f1,2)"
assert_eq "[TR5] ...and the empty and wordless ones are not there" "0|0" \
    "$(jq --arg i "$_id1" '[.answers[] | select(.id == $i and .text == "")] | length' "$R")|$(jq --arg i "$_id2" '[.answers[] | select(.id == $i and (.text | test("could not tell")))] | length' "$R")"

# ── TR6 ──────────────────────────────────────────────────────────────────────
assert_eq "[TR6] its records take a code of their own, not its routed outputs' TAFND" "0" "$(jq '[.records[] | select(.id | startswith("TAFND-"))] | length' "$R")"

# ── TR7 ──────────────────────────────────────────────────────────────────────
_ta_records_set "$ART" add design "SPEC-5 cannot be proven"$'\x1e'"SPEC-5: Given x"$'\x1e'"  G1: no test sees it"
assert_eq "[TR7] a finding written on several lines is kept on its lines" "SPEC-5 cannot be proven
SPEC-5: Given x
  G1: no test sees it" "$(jq -r '.records[] | select(.text | startswith("SPEC-5")) | .text' "$R")"

# ── TR8 ──────────────────────────────────────────────────────────────────────
_ta_write_code_findings "$ART" "ANSWER $_id2: not mine — the code must change: lib/lock.sh: never released"
assert_eq "[TR8] a not mine to a record is not handed to build's file too" "no" "$([[ -e "$ART/test-author-code-result.json" ]] && echo yes || echo no)"
_ta_write_code_findings "$ART" "ANSWER RLREDTEAM-4: not mine — the code must change: lib/x.sh: no guard"
assert_contains "[TR8] ...one to a finding of a stage not yet moved still is" "$(jq -r '[.data.findings[].text] | join(" ")' "$ART/test-author-code-result.json" 2>/dev/null)" "RLREDTEAM-4"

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
printf '# Design\n\n```acceptance\nDSFLAG-1[code]: the flag parses\n  When: it runs\n  Then: it is set\nDSFLAG-2[code]: its value prints\n  When: it runs\n  Then: it prints\n```\n' > "$A11/design.md"
_tr11() { jq -r '[.records[]? | select(.kind == "test") | "\(.fields.file)|\(.state)|\(.fields.requirements | join(","))|\(.fields.type)"] | join(";")' "$A11/test-author-records.json" 2>/dev/null; }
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

print_test_results
exit $((FAIL > 0))
