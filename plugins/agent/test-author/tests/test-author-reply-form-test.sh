#!/usr/bin/env bash
# test-author-reply-form-test.sh — test-author answers and reports in the one
# record reply form through the one take, and its check call is its validator
# over its test records (#2677, #2678, ADR-067 §5; decided with the user
# 2026-12-06: every rebuilt stage in the new shape).
#
# TR1 [change] its reply file in the record form: an answer to a finding raised
#              for it (fixed) is kept in its records; an ANSWER line is a form
#              problem, the call run again
#              a finding raised for it with no current answer is owed one: left
#              unanswered, it is asked again, naming it
# TR2 [change] a SPEC the code from before this change already meets is a
#              finding of its for design (type: already-done; no check names
#              it: its model raised it, ADR-077 §5), its quote
#              checked in that code; one whose quote is not there is asked
#              again, then kept, marked unchecked, the rest of the reply used
#              (ADR-077 §9: the one rule; its SPEC's test is still owed)
# TR3 [change] its check call notes each test record it finds right (holds) —
#              not judged again until its file changes (its digest) — or raises
#              a finding about it (corresponds, unasked), or about a SPEC no
#              test can prove (untestable, for design); one it does not raise
#              again is closed; a test record is judged again when a SPEC it
#              proves changes, or a file the design wires changes (#2579 R3,
#              #2477: the code its test exercises, opened or not)
# TR5 [change] (#2472, ADR-067 §6) a bad line of its check call costs only its
#              own item: the good verdicts are kept, a finding whose quote is
#              not found is kept unchecked, and the next check judges it
# TR6 [change] (#2467 T4) its check may raise a test that is not laid out in its
#              sections (check: sections), and (#2543 G7) one that leaves
#              something changed outside its sandbox (check: cleanup)
# TR7 [change] its reply is its reply file: a file it left empty is no answer
#              (LOOP_COMPLETE) — the call's last words, prose, are never read as
#              records
# TR9 [change] (#2678 review) a test record's digest covers every file the
#             design wires, not only the first; a wired path outside the
#             repository is never read
# TR10 [change] (ADR-067 §7, decided with the user 2026-12-07: as on main)
#             test-author answers its check's finding (wrong, saying why) with
#             the test unchanged: its check judges the test again, shown the
#             finding and the answer; accepting it, it closes the finding
# TR17 [audit A2] an already-done finding raised again is the same record (rec_raise)
# TR19 [guard] (ADR-077 §5) a finding of its script's checks (a tag, the real
#             checkout) is its check's: its writing call never closes it
# TR18 [change] (ADR-077 §5) test-author closes its already-done finding once
#             it no longer finds it, saying why: no longer open, it ends no
#             round
# TR20 [change] (ADR-068 §6, ADR-077 §9) a finding of its kept unchecked is
#             judged by its check call, though no test is: confirmed with a
#             quote it stands (and ends the round); overturned with one it is
#             dropped; with none unchecked, no check call is made
# TR13 [audit A2, F19] a finding its check overturned, raised again, is a new
#             record; the overturned one stays as it was
# TR11 [change] (review on #2718) an answer to its check's untestable finding
#             (about a SPEC, not a test record) brings the check back though no
#             test changed: it is shown the finding and the answer; silent on
#             the SPEC, the finding stands; holds on it, it closes (#2775)
# TR12 [change] (review on #2718) its check, shown test-author's answer, raises
#             the same finding again: the one finding stays open, never a second
# TR14 [change] (audit B) another stage's records file test-author cannot
#             read stops its take, naming that file
# TR21 [change] a problem with a record it was shown (a SPEC that does not ask
#             for what its decision speaks of) is a finding of its, judged by
#             what it says: kept for the kind it names to fix, never refused
#             as an already-met finding with no quote; one whose fix is its own
#             tests is refused, saying so; its prompt shows that form
# TR4 [change] (#2679) a lens's finding, in its records, is answered by its id
#              like any other: the answer is in test-author's records, where
#              the lens's check reads it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/judged-section.sh
source "$REPO_ROOT/tests/lib/judged-section.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
setup_test_env "test-author-reply-form"
export ZBUILD_RUN_ID="ta-reply-form" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test-author
set +e

R="$TEST_TEMP_DIR/repo"; A="$TEST_TEMP_DIR/art/artifacts"; mkdir -p "$R/scripts" "$R/tests/unit" "$A"
( cd "$R" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'read_flag() { flag="$1"; }\n' > scripts/zbuild && git add -A && git commit -q -m base
  git checkout -q -b feature
  printf '#!/usr/bin/env bash\nassert_eq "[DSFLAG-1] the flag is kept" 7 "$flag"\n' > tests/unit/flag-test.sh ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$R"
D="$(zb_test_design "$A" $'DSFLAG: proposed — the flag is kept\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: run with --flag 7\nparts: Then: 7 is kept\n\nDSWIRE: proposed — the CLI\ntype: wiring\nfiles: scripts/zbuild')"
REC="$A/test-author-output.json"; RF="$TEST_TEMP_DIR/ta-reply.txt"; PF="$TEST_TEMP_DIR/prompt.txt"
# The check, shown its records as dispatch draws them, in Records (ADR-067 §2);
# in a subshell, so the template it loads stays out of the calls after it.
_check_drawn() { ( zb_test_dispatch_blocks test-author "${A%/*}" design; _ta_check "$D" "$R" T2 "$A" ); }
_bf=""; ( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _bf "$A/build-output.json" build finding BUWRNG "the flag test cannot pass" '{"about": "DSSTEP-1", "fix": "test"}' >/dev/null )
_rec() { jq -r "$1" "$REC" 2>/dev/null; }
_take() {
    printf '%s\n' "$1" > "$RF"; printf 'the prompt\n' > "$PF"; : > "$TEST_TEMP_DIR/reasks"
    export _RE="${2:-$1}" RF; printf '%s\n' 'printf "%s\n" "$_RE" > "$RF"; printf "x\n" >> "$TEST_TEMP_DIR/reasks"' > "$TEST_TEMP_DIR/loop-hook.sh"
    MOCK_CLAUDE_PROMPT="$TEST_TEMP_DIR/ta-prompt-2"; export MOCK_CLAUDE_PROMPT TEST_TEMP_DIR
    install_loop_mock_claude "$TEST_TEMP_DIR/loop-hook.sh"
    zb_test_index_dir "$A"
    _TA_REPLY_FILE="$RF" _TA_BASE="$R" _TA_SPEC_IDS=" DSFLAG-1 " _ta_take "$R" "$A" "$PF" T2; printf '%s|%s' "$?" "${_TA_TAKE_FAIL:-}"
}

# ── TR1 ──────────────────────────────────────────────────────────────────────
_r="$(_take 'ANSWER BUWRNG-1: done — fixed' 'BUWRNG-1: fixed — the test reads the kept value now')"
assert_eq "[TR1] an ANSWER line: the call run again once; its answer in the record form kept" "0||1|fixed" \
    "$_r|$(grep -c x "$TEST_TEMP_DIR/reasks")|$(_rec '[.answers[] | select(.id == "BUWRNG-1")][0].state')"

( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _bf "$A/build-output.json" build finding BUOWED "the test reads the wrong value" '{"about": "DSSTEP-1", "fix": "test"}' >/dev/null )
_take 'LOOP_COMPLETE' 'BUOWED-1: fixed — it reads the kept value' > /dev/null
assert_contains "[TR1] a finding raised for it and left unanswered is asked for, naming it" "$(cat "$TEST_TEMP_DIR/ta-prompt-2" 2>/dev/null)" "BUOWED-1 is owed an answer and has none"

# ── TR2 ──────────────────────────────────────────────────────────────────────
_r="$(_take $'TADONE: open — DSFLAG-1 is already met by the code from before this change: it keeps the flag\nkind: finding\ntype: already-done\nabout: DSFLAG-1\nquote: scripts/zbuild | read_flag() { flag="$1"; }')"
assert_eq "[TR2] a SPEC already met: a finding of its, fixed in the design, its quote checked in the old code" "0||already-done||design-part|DSFLAG-1" \
    "$_r|$(_rec '[.records[] | select(.fields.type == "already-done")][0] | "\(.fields.type)|\(.fields.check // "")|\(.fields.fix)|\(.fields.about)"')"
_take $'TADONE: open — DSFLAG-1 is met already: it keeps the flag\nkind: finding\ntype: already-done\nabout: DSFLAG-1\nquote: scripts/zbuild |  read_flag() { flag="$1"; }' > /dev/null
assert_eq "[TR17] the same claim raised again (its quote spaced otherwise, its words new) is the one record (audit A2)" "1" \
    "$(_rec '[.records[] | select(.fields.type == "already-done")] | length')"
_r="$(_take $'TADONX: open — DSFLAG-1 is already met\nkind: finding\ntype: already-done\nabout: DSFLAG-1\nquote: scripts/zbuild | a line that is not there')"
# Decision: kept unchecked — the finding is kept, marked unchecked, for its check to judge.
assert_eq "[TR2] ...a quote not in the old code: asked again, then that finding kept unchecked, the reply used" "0||1|2|1" \
    "$_r|$(grep -c x "$TEST_TEMP_DIR/reasks")|$(_rec '[.records[] | select(.fields.type == "already-done")] | length')|$(_rec '[.records[] | select((.fields.unchecked // "") != "")] | length')"
# Its note reaching the result is shown by a whole run: test-author-already-done D3.
_tad="$(_rec '[.records[] | select(.fields.type == "already-done" and (.fields.unchecked // "") == "")][0].id')"
_tax="$(_rec '[.records[] | select(.fields.type == "already-done" and (.fields.unchecked // "") != "")][0].id')"
_d18=""; _ta_done_open_v _d18 "$A"
assert_eq "[TR18] (fixture) its open already-done finding ends the round" "DSFLAG-1" "$_d18"
_r="$(_take "$_tad: closed — design made DSFLAG-1 ask for a new flag the old code lacks")"
_d18=""; _ta_done_open_v _d18 "$A"
assert_eq "[TR18] test-author closes it, saying why: closed, and it ends no round" "0||closed|" \
    "$_r|$(_rec ".records[] | select(.id == \"$_tad\") | .state")|$_d18"

# ── TR21 ─────────────────────────────────────────────────────────────────────
_r="$(_take $'TAHAND: open — DSFLAG-1 does not ask that the flag is checked, though its decision speaks of it\nkind: finding\ntype: handed\nabout: DSFLAG-1\nfix: design-part')"
assert_eq "[TR21] a problem with a SPEC it was shown is kept, for the plan to change, asked nothing again" "0||0|handed|design-part|DSFLAG-1" \
    "$_r|$(grep -c x "$TEST_TEMP_DIR/reasks")|$(_rec '[.records[] | select(.fields.type == "handed")][0] | "\(.fields.type)|\(.fields.fix)|\(.fields.about)"')"
_take $'TAHANX: open — DSFLAG-1 is worded badly\nkind: finding\ntype: handed\nabout: DSFLAG-1\nfix: test' > /dev/null
assert_contains "[TR21] ...one whose fix is its own tests is refused, saying so" "$(cat "$TEST_TEMP_DIR/ta-prompt-2" 2>/dev/null)" \
    "TAHANX names test, a kind you make: fix your own records yourself, and name on fix: the kind that must change"
_i21=""; _ta_records_instructions_v _i21 "$RF"
_w21=$'TAHAND: open — <what is wrong with it>\nkind: finding\ntype: handed\nabout: <its id>\nfix: <the kind that must change'
assert_eq "[TR21] its prompt shows the form of a problem with a record it was shown" "yes" "$([[ "$_i21" == *"$_w21"* ]] && echo yes || echo no)"

# ── TR20 ─────────────────────────────────────────────────────────────────────
_route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s' "$2" > "$TEST_TEMP_DIR/tp"; _ROUTE_RESPONSE="$_JUDGE"; return 0; }
cp "$REC" "$TEST_TEMP_DIR/tr20.saved"
_JUDGE="$_tax: confirmed — the old code keeps the flag"$'\nquote: code-before: scripts/zbuild | read_flag() { flag="$1"; }'
: > "$TEST_TEMP_DIR/judged"; _ta_check "$D" "$R" T2 "$A"; _d18=""; _ta_done_open_v _d18 "$A"
assert_eq "[TR20] an unchecked finding of its: its check is called, though no test is judged; confirmed with a quote, it stands and ends the round" "1|confirmed||DSFLAG-1|" \
    "$(grep -c x "$TEST_TEMP_DIR/judged")|$(_rec ".records[] | select(.id == \"$_tax\") | \"\(.state)|\(.fields.unchecked // \"\")\"")|$_d18|$_TA_CHECK_OUTCOME"
cp "$TEST_TEMP_DIR/tr20.saved" "$REC"
_JUDGE="$_tax: overturned — design asks for a new flag the old code lacks"$'\nquote: code-before: scripts/zbuild | read_flag() { flag="$1"; }'
: > "$TEST_TEMP_DIR/judged"; _ta_check "$D" "$R" T2 "$A"; _d18=""; _ta_done_open_v _d18 "$A"
assert_eq "[TR20] overturned with a quote, it is dropped and ends no round" "1|overturned|" \
    "$(grep -c x "$TEST_TEMP_DIR/judged")|$(_rec ".records[] | select(.id == \"$_tax\") | .state")|$_d18"
: > "$TEST_TEMP_DIR/judged"; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR20] with no finding unchecked and no test to judge, no check call is made" "0" "$(grep -c x "$TEST_TEMP_DIR/judged")"

# ── TR3 ──────────────────────────────────────────────────────────────────────
_TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_tid="$(_rec '[.records[] | select(.kind == "test")][0].id')"
: > "$TEST_TEMP_DIR/judged"
_route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; _ROUTE_RESPONSE="$_JUDGE"; return 0; }
_JUDGE="$_tid: holds — it holds"
_ta_check "$D" "$R" T2 "$A"
assert_eq "[TR3] a test record for the test file; the check notes it holds; nothing open" "TATEST-1|1|0|" "$_tid|$(grep -c x "$TEST_TEMP_DIR/judged")|$_TA_CHECK_OPEN|$_TA_CHECK_OUTCOME"
_ta_check "$D" "$R" T2 "$A"
assert_eq "[TR3] ...not judged again while its file is the same" "1" "$(grep -c x "$TEST_TEMP_DIR/judged")"
printf 'assert_eq "[DSFLAG-1] the flag is printed" 7 "$out"\n' >> "$R/tests/unit/flag-test.sh"
_TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_JUDGE=$'TACHCK: open — the assertion checks the printed value, not the kept one — ACCEPTED IF: it checks the value is kept\ncheck: corresponds\nabout: '"$_tid"$'\nquote: tests/unit/flag-test.sh | assert_eq "[DSFLAG-1] the flag is printed" 7 "$out"'
_ta_check "$D" "$R" T2 "$A"
assert_eq "[TR3] its file changed: judged again; a finding about it (corresponds), open" "2|1|validator:corresponds" \
    "$(grep -c x "$TEST_TEMP_DIR/judged")|$_TA_CHECK_OPEN|$(_rec '[.records[] | select(.fields.check == "validator:corresponds")][0].fields.check')"
# A SPEC it proves changes (design edits its own part): judged again.
_JUDGE="$_tid: holds — it holds"
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_apply "$D" design '[{"op":"field","id":"DSFLAG-1","field":"parts","value":["When: run with --flag 8","Then: 8 is kept"]}]' > /dev/null )
: > "$TEST_TEMP_DIR/judged"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR3] a SPEC it proves changed: judged again" "1" "$(grep -c x "$TEST_TEMP_DIR/judged")"
# A file the design wires changes: judged again.
( cd "$R" && printf 'read_flag() { flag="$1"; echo kept; }\n' > scripts/zbuild )
: > "$TEST_TEMP_DIR/judged"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR3] a file the design wires changed: judged again" "1" "$(grep -c x "$TEST_TEMP_DIR/judged")"
: > "$TEST_TEMP_DIR/judged"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR3] ...and kept once judged" "0" "$(grep -c x "$TEST_TEMP_DIR/judged")"
printf '# changed\n' >> "$R/tests/unit/flag-test.sh"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_JUDGE=$'TACHCK: open — DSFLAG-1 cannot be proven: nothing shows the flag kept — ACCEPTED IF: it says what is printed\ncheck: untestable\nabout: DSFLAG-1\n\n'"$_tid: holds — it holds"
_ta_check "$D" "$R" T2 "$A"
assert_eq "[TR3] a SPEC no test can prove, for design; the corresponds finding not raised again is closed" "DSFLAG-1|closed" \
    "$_TA_CHECK_UNTESTABLE|$(_rec '[.records[] | select(.fields.check == "validator:corresponds")][0].state')"

# ── TR6 ──────────────────────────────────────────────────────────────────────
printf '# no sections\n' >> "$R/tests/unit/flag-test.sh"; _TA_SPEC_KEY="" _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s' "$2" > "$TEST_TEMP_DIR/tp"; _ROUTE_RESPONSE="$_JUDGE"; return 0; }
_JUDGE=$'TACHCK: open — the test has no Given, When and Then sections — ACCEPTED IF: it is laid out in its sections\ncheck: sections\nabout: '"$_tid"$'\nquote: tests/unit/flag-test.sh | # no sections'
_ta_check "$D" "$R" T2 "$A"
assert_contains "[TR6] the check is told it may raise a test not in its sections" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/tp")" "sections (its layout)"
assert_contains "[TR6] ...by the layout its rules give" "$(zb_test_judged_section "$TEST_TEMP_DIR/tp")" "# Then — an assertion for each of its Then lines"
assert_eq "[TR6] ...and such a finding is taken" "validator:sections" "$(_rec '[.records[] | select(.fields.check == "validator:sections" and .state == "open")][0].fields.check')"
assert_contains "[TR6] the check is told it may raise a test that leaves something changed" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/tp")" "cleanup (putting back what it changes)"
assert_contains "[TR6] ...by the cleanup its rules give" "$(zb_test_judged_section "$TEST_TEMP_DIR/tp")" "# Cleanup — putting back anything the test changes outside its own sandbox"
printf 'export ZB_ROUND=2\n' >> "$R/tests/unit/flag-test.sh"; _TA_SPEC_KEY="" _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_JUDGE=$'TACHCK: open — it exports ZB_ROUND and never unsets it — ACCEPTED IF: the test unsets ZB_ROUND at its end\ncheck: cleanup\nabout: '"$_tid"$'\nquote: tests/unit/flag-test.sh | export ZB_ROUND=2'
_ta_check "$D" "$R" T2 "$A"
assert_eq "[TR6] ...and such a finding is taken" "validator:cleanup" "$(_rec '[.records[] | select(.fields.check == "validator:cleanup" and .state == "open")][0].fields.check')"

# ── TR4 ──────────────────────────────────────────────────────────────────────
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_new_v _tf "$A/lens-tests-output.json" lens-tests finding LTTEST "flag-test checks nothing" '{"type":"finding","severity":"medium","introduced":true,"about": "DSSTEP-1", "fix": "test", "outcome": "no case of it happens"}' >/dev/null )
_r="$(_take $'LTTEST-1: fixed — it checks the kept value now\n\nLOOP_COMPLETE')"
assert_eq "[TR4] an answer to a lens's finding does not stop the take" "0|" "$_r"
assert_eq "[TR4] ...it is in test-author's records, where the lens's check reads it" "fixed|it checks the kept value now" \
    "$(_rec '[.answers[]? | select(.id == "LTTEST-1")][-1] | "\(.state)|\(.text)"')"

# ── TR5 ──────────────────────────────────────────────────────────────────────
printf '#!/usr/bin/env bash\nassert_eq "[DSFLAG-1] the flag is kept twice" 7 "$flag"\n' > "$R/tests/unit/flag2-test.sh"
printf '# again\n' >> "$R/tests/unit/flag-test.sh"
( cd "$R" && git add -A && git commit -qm tests ) >/dev/null 2>&1
_TA_SPEC_KEY="" _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_t2="$(_rec '[.records[] | select(.kind == "test" and .fields.file == "tests/unit/flag2-test.sh")][0].id')"
_route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s' "$2" > "$TEST_TEMP_DIR/tp"; _ROUTE_RESPONSE="$_JUDGE"; return 0; }
_JUDGE="$_tid: holds — it holds"$'\n\nTACHCK: open — it checks nothing — ACCEPTED IF: it checks the value\ncheck: corresponds\nabout: '"$_t2"$'\nquote: tests/unit/flag2-test.sh | a line that is not there'
: > "$TEST_TEMP_DIR/judged"; _ta_check "$D" "$R" T2 "$A"
# Decision: kept unchecked — the bad finding is kept, marked unchecked; the next check judges it.
_tu="$(_rec '[.records[] | select(.state == "open" and (.fields.unchecked // "") != "")][0].id')"
assert_eq "[TR5] one bad finding (its quote not in the file): kept, marked unchecked; the check is used" "|validator:corresponds" \
    "$_TA_CHECK_OUTCOME|$(_rec ".records[] | select(.id == \"$_tu\") | .fields.check")"
_JUDGE="$_tu: overturned — it checks the kept value"$'\nquote: test: tests/unit/flag2-test.sh | assert_eq "[DSFLAG-1] the flag is kept twice" 7 "$flag"'
: > "$TEST_TEMP_DIR/judged"; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR5] the next check is shown the unchecked finding, not the good verdict, and judges it" "|1|no|overturned" \
    "$_TA_CHECK_OUTCOME|$(grep -c x "$TEST_TEMP_DIR/judged")|$(grep -q "^$_tid: written" "$TEST_TEMP_DIR/tp" && echo yes || echo no)|$(_rec ".records[] | select(.id == \"$_tu\") | .state")"
_JUDGE="$_t2: holds — it holds"
: > "$TEST_TEMP_DIR/judged"; _ta_check "$D" "$R" T2 "$A"
# Its holds on the test is taken at once: the test was shown (one not shown is refused, and asked again).
assert_eq "[TR5] ...its finding overturned, the next check judges the test again" "|1" \
    "$_TA_CHECK_OUTCOME|$(grep -c x "$TEST_TEMP_DIR/judged")"

# ── TR7 ──────────────────────────────────────────────────────────────────────
_ROUTE_LOOP_LAST_RESPONSE=$'The tests are written.\nLOOP_COMPLETE'
: > "$RF"; printf 'the prompt\n' > "$PF"; : > "$TEST_TEMP_DIR/reasks"
printf '%s\n' 'printf "x\n" >> "$TEST_TEMP_DIR/reasks"' > "$TEST_TEMP_DIR/loop-hook.sh"; install_loop_mock_claude "$TEST_TEMP_DIR/loop-hook.sh"
zb_test_index_dir "$A"
_TA_REPLY_FILE="$RF" _TA_BASE="$R" _TA_SPEC_IDS=" DSFLAG-1 " _ta_take "$R" "$A" "$PF" T2 > /dev/null; _r="$?|${_TA_TAKE_FAIL:-}"
assert_eq "[TR7] an empty reply file with prose last words: taken as no answer, not asked again" "0||0" "$_r|$(grep -c x "$TEST_TEMP_DIR/reasks")"
unset _ROUTE_LOOP_LAST_RESPONSE

# ── TR9 ──────────────────────────────────────────────────────────────────────
A9="$TEST_TEMP_DIR/art9/artifacts"; mkdir -p "$A9"; printf 'other() { :; }\n' > "$R/scripts/other"
printf 'outside\n' > "$TEST_TEMP_DIR/outside.txt"
zb_test_design "$A9" $'DSFLAG: proposed — the flag is kept\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: run with --flag 7\nparts: Then: 7 is kept\n\nDSWIRE: proposed — the CLI\ntype: wiring\nfiles: scripts/zbuild, scripts/other, ../outside.txt' > /dev/null
_dg9() { local o=""; _TA_CONTRACT_DIR=""; zb_test_index_dir "$A9"; _ta_test_items_v o "$A9"; printf '%s' "${o#*wires:}"; }
_w1="$(_dg9)"; printf 'other() { echo changed; }\n' > "$R/scripts/other"; _w2="$(_dg9)"
assert_eq "[TR9] a change to the second wired file moves the digest" "yes" "$([[ -n "$_w1" && "$_w1" != "$_w2" ]] && echo yes || echo no)"
printf 'changed outside\n' > "$TEST_TEMP_DIR/outside.txt"
assert_eq "[TR9] ...a wired path outside the repository is never read" "$_w2" "$(_dg9)"

# ── TR10 ─────────────────────────────────────────────────────────────────────
printf '# TR10\n' >> "$R/tests/unit/flag-test.sh"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_route_call_claude() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s' "$2" > "$TEST_TEMP_DIR/tp10"; _ROUTE_RESPONSE="$_JUDGE"; return 0; }
_JUDGE=$'TACHCK: open — the TR10 assertion checks nothing the SPEC says — ACCEPTED IF: it checks the value is kept\ncheck: corresponds\nabout: '"$_tid"$'\nquote: tests/unit/flag-test.sh | # TR10'
_ta_check "$D" "$R" T2 "$A"
_f10="$(_rec '[.records[] | select(.fields.check == "validator:corresponds" and .state == "open" and (.text | contains("TR10")))][0].id')"
_r="$(_take "$_f10: wrong — that line is a comment marking the case; the assertion above it checks the kept value")"
assert_eq "[TR10] its answer to its own check's finding is taken" "0|" "$_r"
: > "$TEST_TEMP_DIR/judged"; _JUDGE="$_tid: holds — it holds"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_check_drawn
assert_eq "[TR10] the test unchanged, the answer unseen: judged again" "1" "$(grep -c x "$TEST_TEMP_DIR/judged")"
_tp10="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/tp10")"
assert_contains "[TR10] ...the check shown its finding" "$_tp10" "the TR10 assertion checks nothing the SPEC says"
assert_contains "[TR10] ...and test-author's answer" "$_tp10" "that line is a comment marking the case"
assert_eq "[TR10] accepting it, the check closes the finding" "closed" "$(jq -r --arg i "$_f10" '.records[] | select(.id == $i) | .state' "$REC")"

# ── TR11 ─────────────────────────────────────────────────────────────────────
( source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
  zb_stage_findings_set "$REC" test-author TACHCK "validator:untestable" "design-part" $'DSFLAG-1\x1fTR11: DSFLAG-1 cannot be proven by any test' keep ) > /dev/null 2>&1
_f11="$(jq -r '[.records[] | select(.kind == "finding" and .state == "open" and (.text | contains("TR11")))][0].id' "$REC")"
_r="$(_take "$_f11: wrong — the flag test reads the kept value back")"
: > "$TEST_TEMP_DIR/judged"; : > "$TEST_TEMP_DIR/tp10"; _JUDGE="LOOP_COMPLETE"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_check_drawn
# Silent on the SPEC it is asked about, it is asked again once (#2775).
assert_eq "[TR11] no test changed, the answer unseen: the check is called" "0||2" "$_r|$(grep -c x "$TEST_TEMP_DIR/judged")"
_tp11="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/tp10")"
assert_contains "[TR11] ...shown its finding" "$_tp11" "TR11: DSFLAG-1 cannot be proven by any test"
assert_contains "[TR11] ...and test-author's answer" "$_tp11" "the flag test reads the kept value back"
assert_eq "[TR11] a reply that says nothing of the SPEC leaves the finding open" "open" "$(jq -r --arg i "$_f11" '.records[] | select(.id == $i) | .state' "$REC")"
_JUDGE="DSFLAG-1: holds — the flag test reads the kept value back"; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR11] holds on the SPEC: the finding is closed" "closed" "$(jq -r --arg i "$_f11" '.records[] | select(.id == $i) | .state' "$REC")"

# ── TR12 ─────────────────────────────────────────────────────────────────────
printf '# TR12\n' >> "$R/tests/unit/flag-test.sh"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1
_JUDGE=$'TACHCK: open — TR12: the comment line proves nothing — ACCEPTED IF: it checks the value is kept\ncheck: corresponds\nabout: '"$_tid"$'\nquote: tests/unit/flag-test.sh | # TR12'
_ta_check "$D" "$R" T2 "$A"
_f12="$(jq -r '[.records[] | select(.state == "open" and (.text | contains("TR12")))][0].id' "$REC")"
_take "$_f12: wrong — the comment marks the case" > /dev/null
_TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR12] raised again after its answer: one open finding, the same one" "1|$_f12" \
    "$(jq -r '[.records[] | select(.state == "open" and (.text | contains("TR12")))] | "\(length)|\(.[0].id)"' "$REC")"

# ── TR13 ─────────────────────────────────────────────────────────────────────
# Audit A2 (F19): one its check overturned, raised again, is a new record.
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_move "$REC" test-author "$_f12" overturned '{"text": "overturned"}' > /dev/null ) || echo "fixture: the move to overturned was refused" >&2
printf '# TR13\n' >> "$R/tests/unit/flag-test.sh"; _TA_CONTRACT_DIR=""; _ta_records_set "$A" add >/dev/null 2>&1; _ta_check "$D" "$R" T2 "$A"
assert_eq "[TR13] raised again after it was overturned: a new open record; the overturned one as it was" "1|yes|overturned" \
    "$(jq -r --arg i "$_f12" '[.records[] | select(.state == "open" and (.text | contains("TR12")))] | "\(length)|\(if .[0].id != $i then "yes" else "no" end)"' "$REC")|$(jq -r --arg i "$_f12" '.records[] | select(.id == $i) | .state' "$REC")"

# ── TR14 ─────────────────────────────────────────────────────────────────────
cp "$A/build-output.json" "$TEST_TEMP_DIR/bu.keep"
printf '%s' '{"output":1,"by":"build","records":[' > "$A/build-output.json"
printf 'TAFLAG-1: written — the flag test\n' > "$RF"
zb_test_index_dir "$A"
_TA_TAKE_WHY=""; _TA_REPLY_FILE="$RF" _TA_BASE="$R" _TA_SPEC_IDS=" DSFLAG-1 " _ta_take "$R" "$A" "$PF" T2 > /dev/null 2>&1; _r="$?|${_TA_TAKE_FAIL:-}"
assert_eq "[TR14] a records file of build's test-author cannot read: its take is broken" "1|broken" "$_r"
assert_contains "[TR14] ...naming that file" "${_TA_TAKE_WHY:-}" "$A/build-output.json"
cp "$TEST_TEMP_DIR/bu.keep" "$A/build-output.json"

# ── TR19 ─────────────────────────────────────────────────────────────────────
_TA_CONTRACT_DIR=""; _ta_records_set "$A" all test "tests/unit/flag-test.sh line 2 runs a lint over the real checkout — a test runs a lint only on fixtures of its own" >/dev/null 2>&1
_t19="$(_rec '[.records[] | select(.kind == "finding" and .state == "open" and (.text | contains("runs a lint over the real checkout")))][0].id')"
_TA_TAKE_WHY=""; _take "$_t19: closed — it lints a fixture" > /dev/null 2>&1
assert_eq "[TR19] its script check's finding: its writing call may close it (one rule, #2863)" "TAREC-1|closed" \
    "$_t19|$(_rec ".records[] | select(.id == \"$_t19\") | .state")"

print_test_results
exit $((FAIL > 0))
