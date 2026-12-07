#!/usr/bin/env bash
# tests/unit/stage-record-answers-test.sh — a stage's answers to other stages'
# records, as the changes its records file takes (#2677, ADR-077; decided with
# the user 2026-12-04: "not mine" takes the path "done" takes). One helper,
# used by every stage that answers records (test-author, build).
#
# SA1 [change] done is fixed, wrong is wrong; not mine is not-mine, re-pointed
#              to the kind its words name (the code's change, the design's
#              design part, the test; #2677 step 4)
# SA2 [change] "the test is wrong:" or "the test must change:" (the phrase
#              with its colon, as build read it before records, in any marks)
#              names the test: not-mine for the test, whatever word it came
#              with; the phrase without its colon changes nothing
# SA3 [change] a not mine naming the answering stage's own work re-points it nowhere
# SA4 [change] only a real answer to a record its prompt showed, that another
#              stage's records file holds, is a change: not one with no answer
#              word, to an id no records file holds, to one not shown, or to
#              one of its own records
# SA5 [change] its text is the answer whole, on one line
# SA6 [change] holds is a stage's status on a record that is not a finding (a
#              requirement, a test): kept (#2677 step 7); a word a record's
#              kind does not take (holds to a finding, done to a requirement) is
#              no change
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# J1 [change] an answer to a finding of a stage that keeps no records yet is
#             taken out of the reply with the kinds: line under it (#2679's
#             bridge): the rest of the reply holds only the stage's own records
# J2 [change] a not mine naming a kind reaches the stages that fix it: the
#             answering stage's output on that kind's findings topic holds the
#             finding, its text read from its stage's result, and the answer
#             (as build's build-tests output did before records, ADR-068 §6)
# J3 [change] a try whose answers hand nothing on leaves no such output from
#             an earlier try
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage's answers to records (#2677)"
setup_test_env "stage-record-answers"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

ART="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ART"
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
for c in A B C D E F G; do zb_rec_new_v _id "$ART/test-records.json" test finding TELOCK "tests/lock-test.sh fails: LOCK-$c"; done
# Build's own record, to answer by mistake.
_own=""
zb_rec_new_v _own "$ART/build-records.json" build finding BUREC "step 1 is not done"
_rl=""; zb_rec_render_lines_v _rl finding "" "$ART/test-records.json" "$ART/build-records.json"
_prompt="$(cut -d $'\x1f' -f3 <<< "$_rl")"$'\n'"- RLREDTEAM-4 (opened by lens-red-team): no guard"
_reply="ANSWER TELOCK-1: done — the lock is released in the EXIT trap
ANSWER TELOCK-2: wrong — it already holds: see lib/lock.sh
ANSWER TELOCK-3: not mine — the design must change: SPEC-4 names no release
ANSWER TELOCK-4: not mine — the test must change: tests/lock-test.sh: it waits on the wrong file
ANSWER TELOCK-5: wrong — the test is wrong: tests/lock-test.sh: it reads a stale pid
ANSWER TELOCK-6: not mine — the code must change: lib/x.sh
ANSWER TELOCK-7: I could not tell what this means
ANSWER RLREDTEAM-4: not mine — the design must change: no guard asked for
ANSWER $_own: wrong — it is done"
_ans=(); zb_answers_finish _ans "$_prompt" "$_reply"
_ops=""; zb_stage_answer_ops_v _ops "$ART" build code _ans
_op() { jq -r --arg i "$1" '[.[] | select(.id == $i)] | if length == 0 then "none" else .[0] | "\(.state)|\((.note.kinds // []) | join(","))" end' <<< "$_ops"; }

assert_eq "[SA1] done is fixed" "fixed|" "$(_op TELOCK-1)"
assert_eq "[SA1] wrong is wrong" "wrong|" "$(_op TELOCK-2)"
assert_eq "[SA1] not mine naming the design is not-mine, re-pointed to the design part" "not-mine|design-part" "$(_op TELOCK-3)"
assert_eq "[SA1] not mine naming the test is not-mine for the test" "not-mine|test" "$(_op TELOCK-4)"
assert_eq "[SA2] \"the test is wrong\" is not-mine for the test, given with wrong" "not-mine|test" "$(_op TELOCK-5)"
assert_eq "[SA3] build's not mine naming the code (its own work) names no one" "not-mine|" "$(_op TELOCK-6)"
assert_eq "[SA4] a line with no answer word is no change" "none" "$(_op TELOCK-7)"
assert_eq "[SA4] ...nor one to an id no records file holds" "none" "$(_op RLREDTEAM-4)"
assert_eq "[SA4] ...nor one to its own record" "none" "$(_op "$_own")"
# The phrase names the test only where the reason starts with it: an answer
# naming the design first, or a "wrong" that only mentions it, keeps its own.
_ans=(); zb_answers_finish _ans "$_prompt" "ANSWER TELOCK-1: not mine — the design must change: SPEC-4 names no release; once it does the test must change too
ANSWER TELOCK-2: wrong — lib/lock.sh already releases it; nothing here says the test is wrong"
zb_stage_answer_ops_v _ops "$ART" build code _ans
assert_eq "[SA2] a not mine naming the design first stays the design's, though it later says the test must change" "not-mine|design-part" "$(_op TELOCK-1)"
assert_eq "[SA2] a wrong that only mentions \"the test is wrong\" stays wrong" "wrong|" "$(_op TELOCK-2)"
# A finding of a stage not yet moved, its id shaped as a record's: no change,
# and the write is not stopped.
_ans=(); zb_answers_finish _ans "$_prompt"$'\n'"- DSFND-1 (opened by design): no step for it" "ANSWER DSFND-1: not mine — the design must change: x"
zb_stage_answer_ops_v _ops "$ART" build code _ans; _rc=$?
assert_eq "[SA4] an answer to a finding no records file holds, its id shaped as a record's, is no change and stops nothing" "0|[]" "$_rc|$_ops"
# Its own record, though another stage's file names it (an answer to it).
_mo="$(zb_rec_message engine test-author "$_own" "" "$ART/build-records.json")"
zb_rec_answer "$ART/test-author-records.json" test-author "$_mo" "$_own" answered "seen"
_ans=(); zb_answers_finish _ans "$_prompt" "ANSWER $_own: wrong — it is done"
zb_stage_answer_ops_v _ops "$ART" build code _ans; _rc=$?
assert_eq "[SA4] its own record is never answered, though another stage's file names it" "0|[]" "$_rc|$_ops"
# The shapes models write it in, as build read them before records (#2649:
# marks, the reason first, no dash, no answer word): each names the test.
for _shape in "**wrong —** the test is wrong: tests/lock-test.sh: stale pid" \
              "wrong — lib/lock.sh already releases it, so the test is wrong: tests/lock-test.sh asserts the old pid" \
              "wrong (the test is wrong: tests/lock-test.sh: stale pid)" \
              "Wrong. The test must change: tests/lock-test.sh waits on the wrong file" \
              "the test is wrong: tests/lock-test.sh: stale pid" \
              "not-mine — the test must change: tests/lock-test.sh: stale pid" \
              "Fixed — the test is wrong: tests/lock-test.sh: stale pid" \
              "(wrong) the test is wrong: tests/lock-test.sh: stale pid"; do
    _ans=(); zb_answers_finish _ans "$_prompt" "ANSWER TELOCK-3: $_shape"
    zb_stage_answer_ops_v _ops "$ART" build code _ans
    assert_eq "[SA2] \"$_shape\" names the test" "not-mine|test" "$(_op TELOCK-3)"
done
_ans=(); zb_answers_finish _ans "$_prompt" "ANSWER TELOCK-3: wrong — the test is wrongly named, the code is fine"
zb_stage_answer_ops_v _ops "$ART" build code _ans
assert_eq "[SA2] ...\"wrongly named\" is no such phrase" "wrong|" "$(_op TELOCK-3)"
_ans=(); zb_answers_finish _ans "$_prompt" "ANSWER TELOCK-3: done — the test is wrong: tests/lock-test.sh: stale pid"
zb_stage_answer_ops_v _ops "$ART" build code _ans
assert_eq "[SA2] \"the test is wrong\" given with done names the test too" "not-mine|test" "$(_op TELOCK-3)"
_ans=(); zb_answers_finish _ans "${_prompt//- TELOCK-1 */}" "ANSWER TELOCK-1: done — x"
zb_stage_answer_ops_v _ops "$ART" build code _ans
assert_eq "[SA4] ...nor one to a record its prompt did not show" "[]" "$_ops"
_ans=(); zb_answers_finish _ans "$_prompt" "ANSWER TELOCK-1: done — line one
    line two"
zb_stage_answer_ops_v _ops "$ART" build code _ans
assert_eq "[SA5] its text is the answer whole, on one line" "done — line one line two" "$(jq -r '.[0].text' <<< "$_ops")"
zb_rec_apply "$ART/build-records.json" build "$_ops" > /dev/null; _rc=$?
assert_eq "[SA5] ...and the records file takes the changes" "0|1" "$_rc|$(jq '[.answers[] | select(.id == "TELOCK-1")] | length' "$ART/build-records.json")"

# ── SA6 ──────────────────────────────────────────────────────────────────────
_rq=""; zb_rec_new_v _rq "$ART/intake-records.json" intake requirement RQFLAG "add a flag"
_rl6=""; zb_rec_render_lines_v _rl6 "finding requirement" "" "$ART/test-records.json" "$ART/intake-records.json"
_p6="$(cut -d $'\x1f' -f3 <<< "$_rl6")"
_ans=(); zb_answers_finish _ans "$_p6" "ANSWER $_rq: holds — the change adds the flag to the parser
ANSWER TELOCK-1: holds — looks good"
_ops=""; zb_stage_answer_ops_v _ops "$ART" build code _ans
assert_eq "[SA6] holds to a requirement is kept, its status" "holds|" "$(_op "$_rq")"
assert_eq "[SA6] holds to a finding is no change: a finding is answered done, wrong or not mine" "none" "$(_op TELOCK-1)"
_ans=(); zb_answers_finish _ans "$_p6" "ANSWER $_rq: done — added"
_ops=""; zb_stage_answer_ops_v _ops "$ART" build code _ans
assert_eq "[SA6] done to a requirement is no change: its kind takes holds" "none" "$(_op "$_rq")"

# ── J1–J3: answers to findings of stages that keep no records yet ────────────
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"
J="$TEST_TEMP_DIR/j"; mkdir -p "$J"
_jf="$(printf 'a missing config file is skipped\n' | stage_findings_json "$J" IAFND)"
stage_result_write "$J/issue-acceptance-result.json" fail "unmet" "{\"findings\":$_jf}" > /dev/null
_jid="$(jq -r '.data.findings[0].id' "$J/issue-acceptance-result.json")"
_jr="$(zb_stage_judge_answers_take "$_jid: not-mine — the test must change: tests/cfg-test.sh expects the old message
kinds: test

BUSTEP: done — reads the config
step: DSSTEP-1" "$_jid" "$J/build-judge-answers.txt")"
assert_eq "[J1] the answer and its kinds: line are taken out; the stage's own record stays" $'BUSTEP: done — reads the config\nstep: DSSTEP-1' "$(sed '/^$/d' <<< "$_jr")"
assert_contains "[J1] ...and the answer is kept" "$(cat "$J/build-judge-answers.txt")" "$_jid: not mine — the test must change"
_jt="$(jq -r '[.data.findings[].text] | join("|")' "$J/build-test-result.json" 2>/dev/null)"
assert_contains "[J2] a not mine naming the test reaches the test's findings: the finding" "$_jt" "a missing config file is skipped"
assert_contains "[J2] ...and the answer" "$_jt" "build answered not mine: the test must change: tests/cfg-test.sh expects the old message"
assert_eq "[J2] ...on no other topic" "no|no" "$([[ -e "$J/build-design-result.json" ]] && echo yes || echo no)|$([[ -e "$J/build-code-result.json" ]] && echo yes || echo no)"
zb_stage_judge_answers_take "$_jid: fixed — the config is refused now" "$_jid" "$J/build-judge-answers.txt" > /dev/null
assert_eq "[J3] a later try that hands nothing on leaves no test output" "no" "$([[ -e "$J/build-test-result.json" ]] && echo yes || echo no)"

print_test_results
exit $((FAIL > 0))
