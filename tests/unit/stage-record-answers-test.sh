#!/usr/bin/env bash
# tests/unit/stage-record-answers-test.sh — a stage's answers to the findings of
# stages that keep no records yet (#2679's bridge; #2677, ADR-077, ADR-068 §6).
#
# (SA1–SA6 retired, #2678: a stage answers records through its take, a not mine
#  naming its kinds — test-author-reply-form-test.sh, build-reply-form-test.sh,
#  design-records-test.sh DR6; zb_stage_answer_ops_v, which read the old answer
#  lines, is gone.)
# J1 [change] an answer to a finding of a stage that keeps no records yet is
#             taken out of the reply with the kinds: line under it (#2679's
#             bridge): the rest of the reply holds only the stage's own records
# J2 [change] a not mine naming a kind reaches the stages that fix it: the
#             answering stage's output on that kind's findings topic holds the
#             finding, its text read from its stage's result, and the answer
#             (as build's build-tests output did before records, ADR-068 §6)
# J3 [change] a try whose answers hand nothing on leaves no such output from
#             an earlier try
# J4 [change] (#2678 review) the lines under an answer — why, accepted if,
#             quote, kinds, in any case — go with it, never left in the reply
#             with no record above them
# J5 [change] a try that answers none of them leaves no hand-off of an earlier
#             try either
# J6 [change] one records file that cannot be read hides no other stage's
#             finding, and is named on stderr
# J7 [change] one result that cannot be read hides no other result's finding ids
# J8 [change] (ADR-065) records files that hold no finding are read with no jq
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage's answers to findings of stages that keep no records yet (#2678)"
setup_test_env "stage-record-answers"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1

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

# ── J4 / J5 ──────────────────────────────────────────────────────────────────
_jr="$(zb_stage_judge_answers_take "$_jid: fixed — the parser trims now
quote: scripts/lib/x.sh | foo=1
Why: it was not trimmed

$_jid: not-mine — the test checks the old words
Kinds: test

BUSTEP: done — trims
step: DSSTEP-1" "$_jid" "$J/b4-judge-answers.txt")"
assert_eq "[J4] the lines under an answer go with it; the stage's own record stays" $'BUSTEP: done — trims\nstep: DSSTEP-1' "$(sed '/^$/d' <<< "$_jr")"
assert_contains "[J4] ...the answer keeps its quote" "$(cat "$J/b4-judge-answers.txt")" "$_jid: done — the parser trims now — quote: scripts/lib/x.sh | foo=1"
assert_eq "[J4] ...a Kinds: line in capitals hands the not mine on" "yes" "$([[ -s "$J/b4-test-result.json" ]] && echo yes || echo no)"
zb_stage_judge_answers_take "BUSTEP: done — trims
step: DSSTEP-1" "$_jid" "$J/b4-judge-answers.txt" > /dev/null
assert_eq "[J5] a try that answers none of them leaves no earlier hand-off" "no" "$([[ -e "$J/b4-test-result.json" ]] && echo yes || echo no)"

# ── J6 / J7 ──────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
K="$TEST_TEMP_DIR/k"; mkdir -p "$K"; _kf=""
zb_rec_new_v _kf "$K/review-records.json" review finding RVSRE "no event on failure" '{"kinds":["change"],"about":["BU0001-1"]}'
printf '{"schema":2,' > "$K/zbroken-records.json"
_ki="" _ko=""; _kfs=()
zb_stage_routed_v _ki _kfs "$K" build "change" BU _ko 2> "$TEST_TEMP_DIR/k.err"
assert_eq "[J6] one records file that cannot be read hides no other stage's finding" "$_kf|$_kf" "$_ki|$_ko"
assert_contains "[J6] ...and it is named" "$(cat "$TEST_TEMP_DIR/k.err")" "zbroken-records.json"
printf '{"stage":"x","data":{"findings":[{"id":"ZZ' > "$J/zbroken-result.json"
_kj=""; zb_stage_judge_ids_v _kj "$J" 2> /dev/null
assert_contains "[J7] one result that cannot be read hides no other result's finding ids" " $_kj " " $_jid "

# ── J8 ───────────────────────────────────────────────────────────────────────
L8="$TEST_TEMP_DIR/l8"; mkdir -p "$L8"; _l8=""
zb_rec_new_v _l8 "$L8/design-records.json" design design-part DSPART "a part" '{"type":"decision"}'
: > "$TEST_TEMP_DIR/jqn"
_r8="$( jq() { printf x >> "$TEST_TEMP_DIR/jqn"; command jq "$@"; }
    _i8="" _o8=""; _f8=(); zb_stage_routed_v _i8 _f8 "$L8" build "change" BU _o8; printf '%s|%s' "$_i8" "$_o8" )"
assert_eq "[J8] records files that hold no finding: none routed, no jq" "||0" "$_r8|$(wc -c < "$TEST_TEMP_DIR/jqn" | tr -d ' ')"

print_test_results
exit $((FAIL > 0))
