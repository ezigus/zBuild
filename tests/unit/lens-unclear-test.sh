#!/usr/bin/env bash
# tests/unit/lens-unclear-test.sh — a lens says what it finds unclear in the
# issue in the one form, and its own next call judges every question it
# carried (#2571 R3, ADR-069, ADR-069 §3).
#
# Why: a lens could only say the issue is wrong (`fix: issue`, which stops the
# run). An issue whose words could mean either of two things is not wrong: the
# lens picks a reading, judges by it, and says so.
#
# Since #2679 a question is a record of the lens's own (type question, the
# issue's words quoted under it), carried from round to round as its records
# are; it fails nothing. Since #2680 its result carries no copy of its
# questions (data.unclear, data.unclear_dropped): every report reads them from
# its records, read here with the shared reader (zb_unclear_from_records_v).
#
# LU1 [change] the lens is told the question's form, that it is no finding,
#              and that an issue that is wrong is still issue-text
# LU2 [change] a good question: the lens's verdict stands, and the question is
#              open in its records, with no copy in its result (#2680); its
#              record names the issue's text, so no stage that fixes code is sent it
# LU3 [change] a question with no ASSUMED, or whose quote is not in the issue,
#              is asked again, saying what is wrong
# LU4 [guard]  a finding that the issue is wrong still fails the lens (audit C3:
#              the engine, not the lens, stops the run)
# LU5 [change] the next call is shown each carried question; one it says
#              nothing about stays open; one it closes is dropped
#              (the old "no answer: asked again" is retired: a record stays
#              open until its maker closes it)
# LU6 [change] a lens whose call fails keeps the carried questions in its records
# LU7 [change] a question never makes the report unusable: still bad after the
#              one re-ask it is left out with a note, and the rest kept; a
#              re-ask answered worse leaves the first report
# LU8 [change] a carried question the lens closes is closed in its records,
#              with why and the issue's words it quoted (#2680: not its result)
# [#2640/SPEC-3] an answer in the block form the lens is asked for (the
#              record's line, its quote: under it) counts; one whose quote is
#              not in the issue leaves the question open and costs the review
#              nothing
# LU10 [change] (ADR-068 §4) a question kept unchecked (its quote not found
#              after the re-ask) is judged by the lens's check like a finding:
#              confirmed with the issue's words it stands, checked
# LU9 [change] (#2615, ADR-012) the lens never reads the checkout the suite
#             runs from: it reads the test's own repository
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "a lens's unclear points, in the one form, judged when carried (#2571)"
setup_test_env "lens-unclear"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" 2>/dev/null
# #2615: git and grep calls are logged; the checkout must never be read.
# The lens reads the test's own repository (ZBUILD_REPO_ROOT), from inside it.
_HR="$(setup_git_temp_repo lens-own-repo)"; export ZBUILD_REPO_ROOT="$_HR"; cd "$_HR" || exit 1
_SPY_LOG="$TEST_TEMP_DIR/spy.log"; zb_test_repo_spy "$_SPY_LOG"
set +e
zb_test_lens_jobs lu
assert_not_contains() {
    if grep -qF -- "$3" <<< "$2" 2>/dev/null; then assert_fail "$1" "output unexpectedly has: $3"; else assert_pass "$1"; fi
}

_RQ="$TEST_TEMP_DIR/calls"
_reset() { rm -rf "$_RQ"; mkdir -p "$_RQ"; printf '0' > "$_RQ/n"; printf '%s\n' "$@" > "$_RQ/replies"; }
# shellcheck disable=SC2329  # invoked by the sourced plugin
route_to_model() { zb_test_lens_check_answer "$2" && return 0
    local n r; n=$(( $(cat "$_RQ/n") + 1 )); printf '%s' "$n" > "$_RQ/n"
    printf '%s' "$2" > "$_RQ/prompt-$n.txt"
    r="$(sed -n "${n}p" "$_RQ/replies")"
    [[ "$r" == RC=* ]] && return "${r#RC=}"
    # A reply as the model writes it, its line breaks as \n (#2640).
    # ...and its status on each record it sees, nothing found against them.
    [[ "$r" == RAW:* ]] && { printf '%b\n\n' "${r#RAW:}"; zb_test_seen_holds "$2" "$PX"; return 0; }
    zb_test_lens_lines "$r" "$2"
}
_calls() { cat "$_RQ/n"; }
_flat() { tr -s '[:space:]' ' ' < "$1" 2>/dev/null; }

artifact_dir="$TEST_TEMP_DIR/artifacts"; mkdir -p "$artifact_dir"
scope="$TEST_TEMP_DIR/scope.md"; printf '+ core/\n' > "$scope"
evidence="$artifact_dir/diff.patch"
printf 'diff --git a/core/x.sh b/core/x.sh\n+ new line\n' > "$evidence"
# The issue as intake gives it: data.issue_text of its result.
zb_test_issue_output "$artifact_dir" "Add a flag. Refuse a missing config file. On a missing config file, exit with an error." >/dev/null
# The run's change and the issue's texts: what a finding and a question are about (audit D5/F22).
zb_test_change_record "$artifact_dir" core/x.sh > /dev/null
zb_test_requirements "$artifact_dir" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."},{"id":"RQCNFG-1","text":"Refuse a missing config file. On a missing config file, exit with an error."}]}' > /dev/null
out="$artifact_dir/lens-lu-output.json"
# As its dispatch runs it: the stage set, its blocks written (ADR-054, ADR-067 §2).
_lens() { local -x ZBUILD_CURRENT_STAGE="${ZBUILD_CURRENT_STAGE:-lens-lu}"; zb_test_index_dir "$artifact_dir"; ZBUILD_ARTIFACT_DIR="$artifact_dir" zb_test_dispatch_blocks lens-lu "${artifact_dir%/artifacts}" hydrate intake build; ZBUILD_ARTIFACT_DIR="$artifact_dir" _review_lens_run_inner lu "$scope" "$evidence" "$out" "$artifact_dir" >/dev/null 2>&1; }
_res() { jq -r "$1" "$out" 2>/dev/null || echo MISSING; }

PX=""; _rl_prefix_v PX lu
QL="UNCLEAR ${PX}CNFG-1 | \"Refuse a missing config file\" | exit with an error, or warn and go on | ASSUMED: exit with an error"
_q() {   # _q [quote] [assumed-part] — the question record, as the model writes it (RAW: its line breaks as \n)
    printf 'RAW:%sCNFG: open — exit with an error, or warn and go on%s — ACCEPTED IF: the issue says which\\ntype: question\\nquote: %s' \
        "$PX" "${2-; ASSUMED: exit with an error}" "${1:-Refuse a missing config file}"
}
_close() { printf 'RAW:%sCNFG-1: open — answered: the issue says to exit\\nquote: %s' "$PX" "${1:-exit with an error}"; }
_unc() { local u="[]" d="[]"; zb_unclear_from_records_v u d "$out"; jq -r '.[]' <<< "$u" 2>/dev/null; }
_dropped() { local u="[]" d="[]"; zb_unclear_from_records_v u d "$out"; jq -r "$1" <<< "$d" 2>/dev/null || echo MISSING; }
_copies() { _res '[.data.unclear // empty, .data.unclear_dropped // empty, .data.suspected // empty] | length'; }
_notes() { jq -r '(.data.notes // [])[]' "$out" 2>/dev/null; }
_fresh() { rm -f "$out" "${out%.json}"-*.json; }

print_test_section "LU1/LU2: a question"
_fresh; _reset "$(_q)"; _lens
_p="$(_flat "$_RQ/prompt-1.txt")"
assert_contains "[LU1] the lens is told the form" "$_p" "type: question quote: issue: <the issue's words, as they are>"
assert_contains "[LU1] ...and to say the reading it judged by" "$_p" "ASSUMED: <the reading you judged by>"
assert_contains "[LU1] ...that a question is no finding: an issue that could mean two things is not wrong" "$_p" \
    "An issue whose words could mean either of two things is not wrong: it is a question, not a finding about the issue."
assert_eq "[LU2] the lens passes" "pass" "$(_res .outcome)"
assert_eq "[LU2] ...on the first answer" "1" "$(_calls)"
assert_eq "[LU2] the question is open in the lens's records" "$QL" "$(_unc)"
assert_eq "[LU2] ...and its result carries no copy of it" "0" "$(_copies)"
assert_eq "[LU2] ...its record names the issue's text, so no stage that fixes code is sent it" "issue-text" \
    "$(jq -r '[.records[] | select(.fields.type == "question")][0] | .fields.fix' "$out" 2>/dev/null)"

print_test_section "LU3: a bad question is asked again"
_fresh; _reset "$(_q "" "")" "$(_q)"; _lens
assert_eq "[LU3] no ASSUMED: asked again" "2" "$(_calls)"
assert_contains "[LU3] ...saying so" "$(_flat "$_RQ/prompt-2.txt")" "has no ASSUMED"
assert_eq "[LU3] ...and the second answer's question is kept" "$QL" "$(_unc)"
_fresh; _reset "$(_q "Configs are optional")" "$(_q)"; _lens
assert_eq "[LU3] a quote not in the issue: asked again" "2" "$(_calls)"
assert_contains "[LU3] ...saying so" "$(_flat "$_RQ/prompt-2.txt")" "quote is not in the issue's words"

print_test_section "LU4: an issue that is wrong still fails the lens"
_fresh
_TPL_STAGE_FAIL_ON_lens_lu="high critical"; export ZBUILD_CURRENT_STAGE=lens_lu
_reset '{"score":2,"findings":[{"file":"core/x.sh","severity":"high","message":"the issue contradicts ADR-069","quote":"new line","trigger":"every run","accepted_if":"the issue agrees with ADR-069","introduced":true,"fix":"issue"}]}'
_lens
assert_eq "[LU4] an issue-text finding at a fail_on severity: fail, saying the issue is wrong" "fail|yes" \
    "$(_res .outcome)|$(grep -q "the issue itself is wrong" <<< "$(_res .reason)" && echo yes)"
unset ZBUILD_CURRENT_STAGE _TPL_STAGE_FAIL_ON_lens_lu

print_test_section "LU5: the carried question, in the next call"
_fresh; _reset "$(_q)"; _lens
_reset 'RAW:LOOP_COMPLETE'; _lens
assert_contains "[LU5] the next call is shown the carried question, in Records" "$(_flat "$_RQ/prompt-1.txt")" "- ${PX}CNFG-1: exit with an error"
assert_eq "[LU5] said nothing about: it stays open" "$QL" "$(_unc)"
_reset "$(_close)"; _lens
assert_eq "[LU5] closed: the question is dropped" "" "$(_unc)"

print_test_section "LU6: a failed call keeps the questions"
_fresh; _reset "$(_q)"; _lens
_reset "RC=1"; _lens
assert_eq "[LU6] the call failed: no pass" "no" "$([[ "$(_res .outcome)" == pass ]] && echo yes || echo no)"
assert_eq "[LU6] ...and its records keep the carried question" "$QL" "$(_unc)"
assert_eq "[LU6] ...with no copy in its result" "0" "$(_copies)"

print_test_section "LU7: a question never makes the report unusable"
_fresh; _reset "$(_q "" "")" "$(_q "" "")"; _lens
assert_eq "[LU7] a question still bad after the re-ask: asked once more, no more" "2" "$(_calls)"
assert_eq "[LU7] ...the report is kept: a pass" "pass" "$(_res .outcome)"
assert_eq "[LU7] ...the question is left out" "" "$(_unc)"
assert_contains "[LU7] ...and the result notes it" "$(_notes)" "${PX}CNFG is a question and has no ASSUMED"
_fresh; _reset "$(_q "" "")" "not the form at all"; _lens
assert_eq "[LU7] a re-ask answered worse: the first report stands" "pass" "$(_res .outcome)"
assert_eq "[LU7] ...after the one re-ask" "2" "$(_calls)"

print_test_section "LU10: a question kept unchecked is judged by the check"
_fresh; _reset "$(_q "the config is optional")" "$(_q "the config is optional")"
printf '%s\n' "${PX}CNFG-1: confirmed — the issue leaves it open" "quote: issue: On a missing config file, exit with an error." > "$TEST_TEMP_DIR/check-reply"
ZB_TEST_LENS_CHECK_REPLY="$TEST_TEMP_DIR/check-reply" _lens
assert_eq "[LU10] confirmed by the check, the question stands, checked" "confirmed|" \
    "$(_res '[.records[] | select(.id == "'"${PX}"'CNFG-1")][0] | "\(.state)|\(.fields.unchecked // "")"')"

print_test_section "LU8: a closed question is recorded"
_fresh; _reset "$(_q)"; _lens
_reset "$(_close)"; _lens
assert_eq "[LU8] closed in its records, by its id" "${PX}CNFG-1" "$(_dropped '.[0].id')"
assert_eq "[LU8] ...answered" "answered" "$(_dropped '.[0].verdict')"
assert_contains "[LU8] ...with why" "$(_dropped '.[0].why')" "the issue says to exit"
assert_eq "[LU8] ...the issue's words it quoted" "exit with an error" "$(_dropped '.[0].quote')"
assert_eq "[LU8] ...and the question it closed" "$QL" "$(_dropped '.[0].question')"
assert_eq "[LU8] ...and its result carries no copy" "0" "$(_copies)"

print_test_section "#2640: an answer in the block form the lens is asked for"
_fresh; _reset "$(_q)"; _lens
_reset "$(_close)"; _lens
assert_eq "[#2640/SPEC-3] a block-form answer is read: a pass" "pass" "$(_res .outcome)"
assert_eq "[#2640/SPEC-3] ...on the first answer" "1" "$(_calls)"
assert_eq "[#2640/SPEC-3] ...and the answered question is dropped" "" "$(_unc)"
_fresh; _reset "$(_q)"; _lens
_reset "$(_close "the design says exit at once")" "$(_close "the design says exit at once")"; _lens
assert_eq "[#2640/SPEC-3] a block whose quote is not in the issue: the review is kept" "pass" "$(_res .outcome)"
assert_eq "[#2640/SPEC-3] ...and the question kept open" "$QL" "$(_unc)"

print_test_section "LU9: the checkout is never read (#2615)"
assert_eq "[LU9] no git or grep call ran in the checkout the suite runs from" "" "$(zb_test_repo_spy_hits "$_SPY_LOG" "$REPO_ROOT")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
