#!/usr/bin/env bash
# tests/unit/finding-answers-test.sh — every finding a stage is given gets an
# answer the engine can read, a "not mine" is not a dispute, and a finding that
# does not block still reaches the stages that fix it (ADR-068 §4, ADR-068 §4,
# ADR-067 §7).
#
# Why: on #1805 run 42374066107
# - test-author answered the lenses' code findings "nothing to do — fix: code,
#   not in test scope", and each lens was told a stage that had to act on them
#   said they were wrong;
# - build answered all 13 in prose, so none was kept, and its two disputes never
#   reached red-team;
# - the performance lens graded a finding low and passed, so no stage was given
#   it, and the next round graded the same finding medium and failed.
#
# (A1 retired, 2026-12-10: no engine code reads an answer's word from a reply
#  line any more — answers are records, read by record-reply.sh)
# H8 (moved from no-change-handoff-test.sh) the answer form says fixed is for
#    what the stage changed in this round, in any try (#2627; #2681: the record
#    form every stage that answers findings is shown)
# (A2 retired, #2679: every answer is a record in the answerer's file, and the
#  view joins it to the finding for every reader — record-view-test.sh V6)
# A3 a working call is told the three forms; a judging call is not (#2681: the
#    forms are the record form, in the stage's own part; the shared prompt holds
#    no ANSWER lines)
# (A4 retired, #2681: an answer is a record, kept until the finding changes, so
#  none is given again — the outcome is gone with the ANSWER lines)
# A5 what each answer means; a finding about your own output is yours (#2681:
#    in the record form)
# (B1-B3 and B6 retired, #2679: an answer is a record; one not given leaves the
#  finding open on the record and shown again — build-reply-form-test.sh BR2;
#  no result carries answers, so none is carried from one)
# (B4 retired, #2677/#2678: build answers in its records — an answer kept in
#  build-output.json, one not given left open and shown again:
#  plugins/agent/build/tests/build-reply-form-test.sh BR2, build-reply-form-test.sh.)
# B5 issue-acceptance and a lens are told the forms of the shared answer —
#    fixed, wrong, not-mine — for findings raised about their records (#2679)
# C1 a lens sends on every finding the change introduced; one below its fail
#    rule does not fail it, and still reaches the stage that fixes it, its
#    severity shown (#2679: its record, by build's take)
# (C2 retired, #2679: no output is marked; a finding's severity is its field)
# C3 a lens is shown its findings from last time, with their answers, and told
#    a finding keeps its grade unless it quotes what changed
# D1 an answer counts with the opening stage's name in front, or with the
#    finding copied as listed, "(opened by …)" and all (#2491: run 42439063480)
# D2 a stage is told a finding it does not answer stays open
# D3 no prompt still tells a stage to write the stage and number
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every finding a stage is given gets an answer (ADR-068 §4)"
setup_test_env "finding-answers"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
source "$REPO_ROOT/scripts/lib/stage-result.sh"
source "$REPO_ROOT/scripts/lib/judge.sh"
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_section "H8: fixed is for what the stage changed this round (#2627)"
_forms=""; zb_record_answer_form_v _forms "change finding"   # a stage that makes a kind (#2860)
assert_contains "[H8] fixed is for what the stage changed in this round, in any try" "$_forms" "Answer fixed for what you changed for it in this round, in this try or an earlier one"
assert_contains "[H8] ...and an earlier try's change is said to be one" "$_forms" "when an earlier try made the change, say so"
# #2681 correctness lens: a wrong answer sends a finding back to its raiser
# alone (config/records/finding.json repoints only not-mine), so a finding that
# holds but needs another kind's change is not-mine with that kind on fix:,
# never wrong because "your output is already right".
assert_contains "[H8] needs no change anywhere is wrong, and why" "$_forms" "If the finding needs no change anywhere, answer wrong, and say why."
assert_contains "[H8] another kind's change is not-mine, with that kind on fix:" "$_forms" "not-mine — it holds, and the change it needs is of another kind than yours: name that kind on the fix: line."
_h8_old=0; [[ "$_forms" == *"already right, answer wrong"* || "$_forms" == *"say who"* ]] && _h8_old=1
assert_eq "[H8] no answer is told to route by \"already right\" or by naming a stage" "0" "$_h8_old"

print_test_section "A3: a working call is told the forms; a judging call is not"
# #2681: the forms are each stage's record form, in its working call (here
# issue-acceptance's, as B5 builds it); the shared prompt a judging call is
# composed from holds none.
_a3w="$(export ZBUILD_CURRENT_STAGE=issue-acceptance; source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" >/dev/null 2>&1
        _ia_prompt "the issue" "<none>" "" "<no diff>" pass "" 2>/dev/null)"
assert_contains "[A3] a working call is told every finding gets an answer" "$_a3w" "<its id>: fixed — <what you changed>"
assert_contains "[A3] ...and the other two forms" "$_a3w" "<its id>: wrong — <why it does not hold>"
_own=$'## What you own\nWrite x.'
_judge="$(stage_prompt_compose_text --fresh "$_own" "THE THING" "- do not y" 2>/dev/null)"
_a3_j=1; [[ "$_judge" == *"<its id>:"* || "$_judge" == *"ANSWER <"* ]] && _a3_j=0
assert_eq "[A3] a judging call is not told to answer findings" "1" "$_a3_j"
assert_contains "[A3] (fixture) the judging prompt was composed" "$_judge" "THE THING"

print_test_section "A5: what each answer means"
# #1805 run 42488374386: build answered "not mine" for "needs no change",
# "needs a file outside my scope" and "a function is not sourced" — none of
# them another stage's work.
assert_contains "[A5] fixed means the stage changed its output" "$_forms" "fixed — you changed your output for it"
assert_contains "[A5] wrong covers a finding that needs no change" "$_forms" "wrong — it does not hold: nothing needs to change, in your output or anyone's"
assert_contains "[A5] not-mine is only another kind's change" "$_forms" "not-mine — it holds, and the change it needs is of another kind than yours"
assert_contains "[A5] a finding whose change is of your kind is yours" "$_forms" "A finding whose change is of your kind is yours, even when it needs a file you may not touch"
assert_contains "[A5] ...and a file you may not touch is asked for" "$_forms" "ask for it the way your instructions say"

print_test_section "B5: issue-acceptance"
(
    export ZBUILD_CURRENT_STAGE=issue-acceptance; source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" >/dev/null 2>&1
    _b5="$(_ia_prompt "the issue" "<none>" "" "<no diff>" pass "")"
    echo "B5|$([[ "$_b5" == *"<its id>: fixed — <what you changed>"* ]] && echo told)"
) > "$TEST_TEMP_DIR/b5.out" 2>/dev/null
assert_eq "[B5] issue-acceptance is told how to answer the findings it is given" "told" "$(grep '^B5|' "$TEST_TEMP_DIR/b5.out" | cut -d'|' -f2)"

print_test_section "C1-C3: a finding that does not block still travels"
source "$REPO_ROOT/core/plugin-registry/registry.sh"
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
ART="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ART"
printf 'diff --git a/a.sh b/a.sh\n+x=1\n' > "$ART/diff.patch"; printf 'scope: all\n' > "$TEST_TEMP_DIR/scope-manifest.md"
zb_test_change_record "$ART" > /dev/null
_lens() {  # <fail_on> <findings json>
    zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; printf '%s' "$2" > "$TEST_TEMP_DIR/lens-prompt"; zb_test_lens_lines "{\"score\":7,\"findings\":$_FINDINGS}" "$2"; return 0; }
    # #2754: its one output file holds its records too; a new try rewrites its verdict.
    rm -f "$ART/lens-performance-judged.json"
    zb_test_index_dir "$ART"
    ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_CURRENT_STAGE=lens-performance zb_test_dispatch_blocks lens-performance "${ART%/artifacts}" build
    ZBUILD_ARTIFACT_DIR="$ART" _FINDINGS="$2" _TPL_STAGE_FAIL_ON_lens_performance="$1" ZBUILD_CURRENT_STAGE=lens-performance \
        _review_lens_run_inner performance "$TEST_TEMP_DIR/scope-manifest.md" "$ART/diff.patch" "$ART/lens-performance-output.json" "$ART" >/dev/null 2>&1 || true
}
_low='[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"x=1","file":"a.sh","category":"x","severity":"low","line":1,"message":"an extra state write a round","introduced":true,"fix":"code"}]'
_lens "medium high critical" "$_low"
assert_eq "[C1] a low finding does not fail the lens" "pass" "$(jq -r '.outcome' "$ART/lens-performance-output.json" 2>/dev/null)"
export ZBUILD_CURRENT_STAGE=build   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/agent/build/plugin.sh" 2>/dev/null
_c1="$(zb_test_stage_shown build "$ART")"
assert_contains "[C1] ...but reaches the stage that fixes code" "$_c1" "an extra state write a round"
assert_contains "[C1] ...its severity shown" "$_c1" "severity: low"
_med='[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"x=1","file":"a.sh","category":"x","severity":"medium","line":1,"message":"two writes a round","introduced":true,"fix":"code"}]'
# A fresh lens: the test's finding codes repeat (F000), so last run's record would match it.
mv "$ART/lens-performance-output.json" "$TEST_TEMP_DIR/c1-low-output.json"
_lens "medium high critical" "$_med"
assert_eq "[C1] a medium finding fails it" "fail" "$(jq -r '.outcome' "$ART/lens-performance-output.json")"
# C3: last time's findings, with what was answered, come back to the lens.
_c3id="$(jq -r '[.records[] | select(.kind == "finding" and .text != null and (.text | contains("two writes")))][0].id' "$ART/lens-performance-output.json")"
# build's answer, by the records writer (zb_rec_answer, as build's take writes it).
zb_rec_answer "$ART/build-output.json" build "$(zb_rec_message engine build "$_c3id" "" "$ART/lens-performance-output.json")" "$_c3id" fixed "one write a round now" >/dev/null
_lens "medium high critical" "$_low"
_c3="$(cat "$TEST_TEMP_DIR/lens-prompt" 2>/dev/null)"
assert_contains "[C3] the lens is shown its findings from last time" "$_c3" "- $_c3id"
assert_contains "[C3] ...with what was answered" "$_c3" "one write a round now"
assert_contains "[C3] ...told how to answer one raised about them" "$_c3" "<its id>: fixed — <what you changed>"
assert_contains "[C3] ...and told a finding keeps its grade unless it quotes what changed" "$_c3" "A finding you report again keeps the grade you gave it, unless you quote what changed"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
