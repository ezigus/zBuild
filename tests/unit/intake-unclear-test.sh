#!/usr/bin/env bash
# tests/unit/intake-unclear-test.sh — intake says what it finds unclear in the
# issue in the one form, and its own check judges every question it carried
# (#2571 R3, ADR-069 §2, ADR-069 §3).
#
# Why: intake paraphrased an unclear requirement silently, so nobody could see
# which reading the list went on with, and nothing ever asked again whether the
# issue had since settled it.
#
# IU1 [change] intake's writing call is told the question's record form
#              (#2678: the reply form) and the rule
# IU2 [change] a good question is a finding in intake's records (#2678), open
#              under its own id; intake's result carries no copy of it (#2680)
# IU3 [change] a question with no ASSUMED, or whose quote is not in the issue, is
#              asked again with intake's re-ask, saying what is wrong
# IU4 [change] a question still bad after the re-ask does not stop the run: it is
#              left out, and intake's result notes it
# IU5 [change] the check is shown each open question as a record, and how to
#              close it
# IU6 [change] closed answered (the issue's words that answer it): the question
#              is closed in intake's records, its answer and the issue's words in
#              its history, as every stage records one it retires; no copy in
#              intake's result (#2680)
# IU7 [change] left as it is: the question is kept; closed not needed: it is
#              dropped, and recorded
# IU8 [change] a question the check does not close is kept, never lost
# IU9 [change] an answer whose quote is not the issue's words is asked again;
#              still not, that close is left out with a note and the question
#              stays open, the rest kept (audit E, F14: the one rule)
# IU13 [change] (ADR-077 §9) no hold reads a close's words to decide about its
#              quote: words that are not the issue's, quoting the issue, close
#              it; not needed, quoting words not in the issue, is asked again
# IU10 [change] an unchanged issue asks no model, and keeps the questions
# IU11 [change] a try whose requirement call fails keeps the questions in its
#              records, for the next try (#2680: no copy in its result)
# IU12 [change] a pass that writes no requirement list (the issue could not be
#              read, and a placeholder goal is allowed) keeps the questions
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "intake's unclear points, in the one form, judged by its check (#2571)"
setup_test_env "intake-unclear"
# shellcheck source=../../plugins/agent/intake/tests/intake-test-lib.sh
source "$REPO_ROOT/plugins/agent/intake/tests/intake-test-lib.sh"
set +e
# #2678: intake keeps its list as records; nothing reads a list back.
_REQ="$TEST_TEMP_DIR/no-list.json"
_RES="$ARTIFACT_DIR/intake-output.json"

# The writing call gets WRITE_REPLY, then WRITE_REPLY_2 on a re-ask; the check
# gets CHECK_REPLY, then CHECK_REPLY_2. A failing writer: WRITE_RC.
WRITE_REPLY=""; WRITE_REPLY_2=""; CHECK_REPLY=""; CHECK_REPLY_2=""; WRITE_RC=0
route_to_model() {
    [[ "$2" == *"THE REPOSITORY —"* ]] && { zb_test_repo_holds "$2"; return 0; }   # audit E: the repository check finds every requirement still needed
    local n w c; n=$(( $(cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/calls"
    printf '%s' "$2" > "$TEST_TEMP_DIR/prompt-$n"
    if [[ "$2" == *"check the list of requirements"* ]]; then
        c=$(( $(cat "$TEST_TEMP_DIR/checks" 2>/dev/null || echo 0) + 1 )); printf '%s' "$c" > "$TEST_TEMP_DIR/checks"
        printf '%s' "$2" > "$TEST_TEMP_DIR/check-$c"
        # F15: holds on each requirement shown, beside what it finds.
        if (( c == 1 )); then printf '%s\n\n' "$CHECK_REPLY"; else printf '%s\n\n' "${CHECK_REPLY_2:-$CHECK_REPLY}"; fi
        zb_test_intake_holds "$2"
        return 0
    fi
    [[ "$WRITE_RC" -eq 0 ]] || return "$WRITE_RC"
    w=$(( $(cat "$TEST_TEMP_DIR/writes" 2>/dev/null || echo 0) + 1 )); printf '%s' "$w" > "$TEST_TEMP_DIR/writes"
    printf '%s' "$2" > "$TEST_TEMP_DIR/write-$w"
    if (( w == 1 )); then printf '%s\n' "$WRITE_REPLY"; else printf '%s\n' "${WRITE_REPLY_2:-$WRITE_REPLY}"; fi
    return 0
}
# _intake [keep|fresh] — one intake run. Intake's records carry its questions
# from run to run (#2678); "fresh" starts with none. "keep" also leaves the
# last list, so an unchanged issue is kept with no model call.
_intake() {
    [[ "${1:-}" == fresh ]] && rm -f "$ARTIFACT_DIR/intake-output.json" "$ARTIFACT_DIR/hydrate-output.json"
    [[ "${1:-}" == keep ]] || rm -f "$_REQ"
    rm -f "$TEST_TEMP_DIR"/calls "$TEST_TEMP_DIR"/checks "$TEST_TEMP_DIR"/writes \
        "$TEST_TEMP_DIR"/prompt-* "$TEST_TEMP_DIR"/check-* "$TEST_TEMP_DIR"/write-*
    unset ZBUILD_GOAL 2>/dev/null || true
    export ZBUILD_ISSUE="$_ZB_ID"
    _test_hydrate_run
    zb_test_intake_run "$STATE_FILE" >/dev/null 2>&1
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$_RES" 2>/dev/null || echo MISSING)"
    CALLS="$(cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0)"
    WRITES="$(cat "$TEST_TEMP_DIR/writes" 2>/dev/null || echo 0)"
    CHECKS="$(cat "$TEST_TEMP_DIR/checks" 2>/dev/null || echo 0)"
}
# #2680: intake's questions are its records, read with the shared reader; its
# result carries no copy (_copies).
_REC="$ARTIFACT_DIR/intake-output.json"
_unclear() { local u="[]" d="[]"; zb_unclear_from_records_v u d "$_REC"; jq -r '.[]' <<< "$u" 2>/dev/null; }
_closed() { local u="[]" d="[]"; zb_unclear_from_records_v u d "$_REC"; jq -r "$1" <<< "$d" 2>/dev/null || echo MISSING; }
_copies() { jq -r '[.data.unclear // empty, .data.unclear_dropped // empty] | length' "$_RES" 2>/dev/null; }
_notes() { jq -r '(.data.notes // [])[]' "$_RES" 2>/dev/null; }
_flat() { tr -s '[:space:]' ' ' < "$1" 2>/dev/null; }

BODY='## Required behavior

- **R1.** The report lists every open item.
- **R2.** Old items are dropped after a week.'
_set_gh_mock "Tidy the report" "$BODY" 0
REQS=$'RQRPT: open — The report lists every open item.\nsource: HYTEXT-1:3\n\nRQAGE: open — Old items are dropped after a week.\nsource: HYTEXT-1:4'
Q=$'RQASKQ: open — a week since opened, or a week since last updated; ASSUMED: a week since last updated\nkind: finding\ntype: question\nquote: Old items are dropped after a week'
# The question as intake keeps it: a finding under its own id (#2678).
QR='UNCLEAR RQASKQ-1 | "Old items are dropped after a week" | a week since opened, or a week since last updated | ASSUMED: a week since last updated'

# ── IU1 / IU2 ────────────────────────────────────────────────────────────────
print_test_section "IU1/IU2: raised in the one form, kept in the result"
WRITE_REPLY="$REQS"$'\n\n'"$Q"; CHECK_REPLY='LOOP_COMPLETE'
_intake fresh
assert_contains "[IU1] the writing call is told the question's record form" "$(_flat "$TEST_TEMP_DIR/write-1")" \
    "RQASKQ: open — <the readings you see>; ASSUMED: <the reading you act on> kind: finding type: question quote: issue: <the issue's words, as they are>"
assert_contains "[IU1] ...and to act on the reading it picks" "$(_flat "$TEST_TEMP_DIR/write-1")" "Pick one reading and act on it"
assert_eq "[IU2] intake passes" "pass" "$OUTCOME"
assert_eq "[IU2] the question is in intake's records, open, under its own id" "$QR" "$(_unclear)"
assert_eq "[IU2] ...and intake's result carries no copy of it" "0" "$(_copies)"
assert_eq "[IU2] ...on the first answer" "1" "$WRITES"

# ── IU3 / IU4 ────────────────────────────────────────────────────────────────
print_test_section "IU3/IU4: a bad line is asked again"
rm -f "$_RES"
WRITE_REPLY="$REQS"$'\n\nRQASKQ: open — opened, or last updated\nkind: finding\ntype: question\nquote: Old items are dropped after a week'
WRITE_REPLY_2="$REQS"$'\n\n'"$Q"
_intake fresh
assert_eq "[IU3] a question with no ASSUMED is asked again" "2" "$WRITES"
assert_contains "[IU3] ...saying it has no ASSUMED" "$(_flat "$TEST_TEMP_DIR/write-2")" "has no ASSUMED"
assert_eq "[IU3] ...and the good line of the second answer is kept" "$QR" "$(_unclear)"

rm -f "$_RES"
WRITE_REPLY="$REQS"$'\n\nRQASKQ: open — opened, or last updated; ASSUMED: last updated\nkind: finding\ntype: question\nquote: Stale items vanish'
WRITE_REPLY_2="$REQS"$'\n\n'"$Q"
_intake fresh
assert_eq "[IU3] a quote not in the issue is asked again" "2" "$WRITES"
assert_contains "[IU3] ...saying the words are not the issue's" "$(_flat "$TEST_TEMP_DIR/write-2")" "RQASKQ's quote is not in the issue's words: \"Stale items vanish\""

rm -f "$_RES"
WRITE_REPLY="$REQS"$'\n\nRQASKQ: open — opened, or last updated; ASSUMED: last updated\nkind: finding\ntype: question\nquote: Stale items vanish'
WRITE_REPLY_2=""
_intake fresh
assert_eq "[IU4] still bad after the re-ask: the run is not stopped" "pass" "$OUTCOME"
# Decision: kept unchecked — the question is kept, marked unchecked, for intake's check to judge.
assert_contains "[IU4] ...the question is kept" "$(_unclear)" "RQASKQ-1 | \"Stale items vanish\""
assert_eq "[IU4] ...marked unchecked" "1" "$(jq -r '[.records[] | select(.kind == "finding" and (.fields.unchecked // "") != "")] | length' "$_REC" 2>/dev/null)"
assert_contains "[IU4] ...and intake's result notes it" "$(_notes)" "Stale items vanish"

# ── IU5 / IU6 ────────────────────────────────────────────────────────────────
print_test_section "IU5/IU6: a carried question the issue now answers"
rm -f "$_RES"; WRITE_REPLY="$REQS"$'\n\n'"$Q"; WRITE_REPLY_2=""; CHECK_REPLY='LOOP_COMPLETE'; CHECK_REPLY_2=""
_intake fresh
BODY2="$BODY"'

## Terms
- **Old item:** an item not updated for a week.'
_set_gh_mock "Tidy the report" "$BODY2" 0
WRITE_REPLY='LOOP_COMPLETE'
CHECK_REPLY='RQASKQ-1: closed — answered: an item not updated for a week'
_intake
assert_contains "[IU5] the check is shown the carried question, as a record" "$(_flat "$TEST_TEMP_DIR/check-1")" \
    '- RQASKQ-1: a week since opened, or a week since last updated; ASSUMED: a week since last updated'
assert_contains "[IU5] ...and how to close it" "$(_flat "$TEST_TEMP_DIR/check-1")" "<its id>: closed — answered: <how the issue answers it> quote: issue: <the issue's words, as they are>"
assert_eq "[IU6] intake passes" "pass" "$OUTCOME"
assert_eq "[IU6] the answered question is no longer open" "" "$(_unclear)"
assert_eq "[IU6] closed in intake's records, by its id" "RQASKQ-1" "$(_closed '.[0].id')"
assert_eq "[IU6] ...with how it was retired" "answered" "$(_closed '.[0].verdict')"
assert_eq "[IU6] ...the issue's words that answer it" "an item not updated for a week" "$(_closed '.[0].why')"
# A quote belongs to the words it was given with (ADR-077 §9): the question's
# with the question; the answer gave none.
assert_contains "[IU6] ...the question's own words, with the question" "$(_closed '.[0].question')" '"Old items are dropped after a week"'
assert_eq "[IU6] ...the answer quoted nothing" "" "$(_closed '.[0].quote')"
assert_eq "[IU6] ...and the question it retired" "$QR" "$(_closed '.[0].question')"
assert_eq "[IU6] ...and intake's result carries no copy" "0" "$(_copies)"
assert_eq "[IU6] ...once: not again in its notes" "" "$(_notes | grep -F 'RQASKQ-1' || true)"

# ── IU7 ──────────────────────────────────────────────────────────────────────
print_test_section "IU7: left is kept, not needed is dropped"
_set_gh_mock "Tidy the report" "$BODY" 0
rm -f "$_RES"; WRITE_REPLY="$REQS"$'\n\n'"$Q"; CHECK_REPLY='LOOP_COMPLETE'
_intake fresh
_set_gh_mock "Tidy the report" "$BODY"$'\n- **R3.** The report is sorted.' 0
WRITE_REPLY=$'RQSRT: open — The report is sorted.\nsource: HYTEXT-2:5'
CHECK_REPLY='LOOP_COMPLETE'
_intake
assert_eq "[IU7] left as it is: the question stays open" "$QR" "$(_unclear)"
assert_eq "[IU7] ...the check asked once" "1" "$CHECKS"
_set_gh_mock "Tidy the report" '- **R1.** The report lists every open item.' 0
WRITE_REPLY=$'RQAGE-1: removed — the issue dropped it\n\nRQSRT-1: removed — the issue dropped it'
CHECK_REPLY='RQASKQ-1: closed — not needed: the requirement about old items is gone from the issue'
_intake
assert_eq "[IU7] not needed: the question is no longer open" "" "$(_unclear)"
assert_eq "[IU7] ...and recorded so" "not needed" "$(_closed '.[0].verdict')"
assert_eq "[IU7] ...with its why" "the requirement about old items is gone from the issue" "$(_closed '.[0].why')"

# ── IU8 / IU9 ────────────────────────────────────────────────────────────────
print_test_section "IU8/IU9: a question is never lost; a bad answer is asked again"
_set_gh_mock "Tidy the report" "$BODY" 0
rm -f "$_RES"; WRITE_REPLY="$REQS"$'\n\n'"$Q"; CHECK_REPLY='LOOP_COMPLETE'; CHECK_REPLY_2=""
_intake fresh
_set_gh_mock "Tidy the report" "$BODY2" 0
WRITE_REPLY='LOOP_COMPLETE'; CHECK_REPLY='LOOP_COMPLETE'
_intake
assert_eq "[IU8] a question the check does not close is kept, never lost" "pass|$QR" "$OUTCOME|$(_unclear)"
CHECK_REPLY=$'RQASKQ-1: closed — answered: they expire weekly\nquote: items expire on Sundays'
CHECK_REPLY_2='LOOP_COMPLETE'
_set_gh_mock "Tidy the report" "$BODY"$'\n\nSee the Terms.' 0
_intake
assert_eq "[IU9] an answer whose quote is not the issue's words is asked again" "2" "$CHECKS"
assert_contains "[IU9] ...saying so" "$(_flat "$TEST_TEMP_DIR/check-2")" "RQASKQ-1's quote is not in the issue's words"
assert_eq "[IU9] ...and the question is not dropped on it" "$QR" "$(_unclear)"
CHECK_REPLY_2="$CHECK_REPLY"
_set_gh_mock "Tidy the report" "$BODY"$'\n\nSee the Terms again.' 0
_intake
assert_eq "[IU9] still not the issue's words: that close is left out, the question kept open, intake passes (F14)" "pass|$QR" "$OUTCOME|$(_unclear)"
assert_contains "[IU9] ...with a note saying why: the close is left out" "$(jq -r '.data.notes // [] | join("|")' "$_RES" 2>/dev/null)" "RQASKQ-1's quote is not in the issue's words: \"items expire on Sundays\" — copy the issue's own words — left out"

# ── IU10 / IU11 ──────────────────────────────────────────────────────────────
print_test_section "IU10/IU11: an unchanged issue, and a failed try"
_intake keep
assert_eq "[IU10] an unchanged issue asks no model" "0" "$CALLS"
assert_eq "[IU10] ...and keeps the question" "$QR" "$(_unclear)"
_set_gh_mock "Tidy the report" "$BODY"$'\n- **R4.** Something new.' 0
WRITE_RC=1
_intake
assert_eq "[IU11] the requirement call fails: intake does not pass" "not pass" "$([[ "$OUTCOME" == pass || "$OUTCOME" == MISSING ]] && echo "$OUTCOME" || echo 'not pass')"
assert_eq "[IU11] ...and its records keep the question for the next try" "$QR" "$(_unclear)"
assert_eq "[IU11] ...with no copy in its result" "0" "$(_copies)"
WRITE_RC=0

_set_gh_mock "Tidy the report" "$BODY" 0
rm -f "$_RES"; WRITE_REPLY="$REQS"$'\n\n'"$Q"; CHECK_REPLY='LOOP_COMPLETE'; CHECK_REPLY_2=""
_intake fresh
_set_gh_mock "Tidy the report" "$BODY" 1
export ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1
_intake
unset ZBUILD_ISSUE_ALLOW_PLACEHOLDER
assert_eq "[IU12] the issue could not be read: a placeholder pass" "pass" "$OUTCOME"
assert_eq "[IU12] ...which keeps the question for the next try" "$QR" "$(_unclear)"
_set_gh_mock "Tidy the report" "$BODY" 0

# ── IU13 ─────────────────────────────────────────────────────────────────────
print_test_section "IU13: a close's words are never read for its quote"
_set_gh_mock "Tidy the report" "$BODY" 0
rm -f "$_RES"; WRITE_REPLY="$REQS"$'\n\n'"$Q"; CHECK_REPLY='LOOP_COMPLETE'; CHECK_REPLY_2=""
_intake fresh
WRITE_REPLY='LOOP_COMPLETE'
CHECK_REPLY=$'RQASKQ-1: closed — not needed: the moon decides\nquote: items expire on Sundays'
CHECK_REPLY_2='LOOP_COMPLETE'
_set_gh_mock "Tidy the report" "$BODY"$'\n\nSee the Terms once more.' 0
_intake
assert_contains "[IU13] not needed, quoting words not in the issue: asked again" "$(_flat "$TEST_TEMP_DIR/check-2" 2>/dev/null)" "RQASKQ-1's quote is not in the issue's words"
assert_eq "[IU13] ...and the question stays open" "$QR" "$(_unclear)"
CHECK_REPLY=$'RQASKQ-1: closed — answered: the second rule says a week\nquote: Old items are dropped after a week'
_set_gh_mock "Tidy the report" "$BODY"$'\n\nSee the Terms at last.' 0
_intake
assert_eq "[IU13] words that are not the issue's, quoting the issue: closed" "|answered" "$(_unclear)|$(_closed '.[0].verdict')"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
