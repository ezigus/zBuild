#!/usr/bin/env bash
# Tests: the repository check's findings act as every check's do (ADR-068 §4,
# ADR-077 §6), and each rule it is held to is in its prompt (ADR-069 §2).
#
#   RA1 [change]: the writing call answers a repository-check finding by its
#                 id, and the answer is taken
#   RA2 [change]: the writing call owes an answer on each open one
#   RA3 [change]: the repository check is shown its open finding with the
#                 answer, and judges its requirement again: holds closes the
#                 finding; the same finding raised again keeps it open
#   RA5 [change]: on an unchanged issue, intake keeps its list only while no
#                 repository-check finding is open: one open reaches the writing
#                 call
#   RA4 [change]: each rule the repository check's reply is refused by is in its
#                 prompt, in the refusal's words; a type it does not write is
#                 never shown it, and the refusal names that type (ADR-067 §5)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "intake's repository check: its findings answered, its rules told"
setup_test_env "intake-repo-check-answers"
# shellcheck source=./intake-test-lib.sh
source "$SCRIPT_DIR/intake-test-lib.sh"
set +e
# shellcheck source=./repo-check-fixture.sh
source "$SCRIPT_DIR/repo-check-fixture.sh"

# Every repository-check prompt, in order.
_LOG="$TEST_TEMP_DIR/repo-prompts"
_WCALLS="$TEST_TEMP_DIR/write-calls"
_route_call_claude() {
    [[ "$2" != *"THE REPOSITORY —"* ]] || printf '%s\n\x1e\n' "$2" >> "$_LOG"
    [[ "$2" != *"Your job: list every requirement"* ]] || printf 'x\n' >> "$_WCALLS"
    _ROUTE_RESPONSE="$(_model "$2")"; return 0
}
_nth() { awk -v n="$1" 'BEGIN{RS="\x1e\n"} NR==n' "$_LOG"; }
_flat() { tr '\n' ' ' <<< "$1" | tr -s ' '; }
_fstate() { jq -r --arg id "$1" '.records[]? | select(.id == $id) | .state' "$_R" 2>/dev/null; }
_answers() { jq -r --arg id "$1" '[.answers[]? | select(.id == $id) | .text] | join("|")' "$_R" 2>/dev/null; }

print_test_section "RA1–RA3: a repository-check finding answered by the writing call"
_setup ra
export ZBUILD_STAGE_TRY=1
: > "$_LOG"; _IC_ANSWER="$H_E"$'\n\n'"$DONE_S"; _run
assert_eq "[RA1] the repository check's finding is open" "open" "$(_fstate RQDONE-1)"
_m="" _v="" _ow=""; _ireq_view_v _m _v "$_R" _ow write
assert_contains "[RA2] the writing call owes it an answer" " $_ow " " RQDONE-1 "
_intake_reply 'RQDONE-1: wrong — the issue asks for the skip reason in the event too, which lib/check.sh does not write'
assert_contains "[RA1] the writing call's answer by its id is taken" "$(_answers RQDONE-1)" "the issue asks for the skip reason in the event too"
export ZBUILD_STAGE_TRY=2
: > "$_LOG"; _IC_ANSWER="$DONE_S"$'\n\n'"$H_E"; _run
_p="$(_flat "$(_nth 1)")"
assert_contains "[RA3] the next repository check is shown its finding" "$_p" "- RQDONE-1 (answer this"
assert_contains "[RA3] ...with the writing call's answer" "$_p" "the issue asks for the skip reason in the event too"
assert_contains "[RA3] ...and judges its requirement again" "$(_flat "$(_nth 1 | sed -n '/^ISSUE REQUIREMENTS/,$p')")" "RQSKIP-1"
assert_eq "[RA3] the same finding raised again: it stays open, one record" "open|1" \
    "$(_fstate RQDONE-1)|$(jq '[.records[] | select(.kind == "finding" and .fields.type == "already-true")] | length' "$_R")"
_intake_reply 'RQDONE-1: wrong — the event must carry the reason, and the check only logs it'
export ZBUILD_STAGE_TRY=3
: > "$_LOG"; _IC_ANSWER="$H_S"$'\n\n'"$H_E"; _run
assert_contains "[RA3] the third repository check is shown the second answer" "$(_flat "$(_nth 1)")" "the event must carry the reason, and the check only logs it"
assert_eq "[RA3] judged still needed on the answer: the finding closed" "closed" "$(_fstate RQDONE-1)"
unset ZBUILD_STAGE_TRY

print_test_section "RA5: an open repository-check finding reaches the writing call"
_body='Shape-floor events carry the reason.

Every shape_floor event has a reason.'
_set_gh_mock "Shape-floor events" "$_body" 0
_IR=$'RQEVNT: open — Every shape_floor event has a reason.\nsource: HYTEXT-1:3'
_S="$TEST_TEMP_DIR/ra5"; mkdir -p "$_S/repo/docs/adr"
cp "$TEST_TEMP_DIR/ra/repo/docs/adr/ADR-069.md" "$_S/repo/docs/adr/"
export ZBUILD_ISSUE="$_ZB_ID" ZBUILD_ARTIFACT_DIR="$ARTIFACT_DIR" ZBUILD_REPO_ROOT="$_S/repo"; unset ZBUILD_GOAL
_intake() {   # _intake <repo answer> — a new run's intake, on the records the last left
    _RN=$((${_RN:-0} + 1)); local -x ZBUILD_RUN_ID="ra5-$_RN"   # a new run: the repository check judges again
    : > "$_WCALLS"; _IC_ANSWER="$1"; _test_hydrate_run; zb_test_intake_run "$STATE_FILE" >/dev/null 2>&1
}
_intake "$H_E"; _intake "$H_E"
assert_eq "[RA5] setup: an unchanged issue, nothing open: the list kept, no writing call" "pass|0" \
    "$(jq -r .outcome "$ARTIFACT_DIR/intake-output.json")|$(grep -c x "$_WCALLS")"
_intake "$ADR_E"
assert_eq "[RA5] setup: the repository check raises a finding; intake fails" "fail" "$(jq -r .outcome "$ARTIFACT_DIR/intake-output.json")"
_R="$ARTIFACT_DIR/intake-output.json"
_IR='RQADR-1: wrong — the issue amends ADR-069 for these events'
_intake "$H_E"
assert_eq "[RA5] the same issue with that finding open: the writing call is asked, and answers it" "1|the issue amends ADR-069 for these events" \
    "$(grep -c x "$_WCALLS")|$(_answers RQADR-1)"
unset _IR

print_test_section "RA4: each rule it is held to is in its prompt"
# _told <label> <reply> <rule words> — the rule in the first prompt and in what the ask again adds.
_told() {
    _setup "ra4$RANDOM$RANDOM"; : > "$_LOG"; _IC_ANSWER="$2"; _IC_ANSWER_2="$H_E"$'\n\n'"$H_S"; _run
    local first again
    first="$(_nth 1)"; again="$(_nth 2)"
    assert_contains "[$1] told: $3" "$(_flat "$first")" "$3"
    assert_contains "[$1] ...and its refusal names it" "$(_flat "$(grep -vxF -f <(printf '%s\n' "$first") <<< "$again")")" "$3"
    # [id]: the refusal names the requirement it is about, whatever its words.
    [[ -z "${4:-}" ]] || assert_contains "[$1] ...about $4" "$(grep -vxF -f <(printf '%s\n' "$first") <<< "$again" | grep -F "$4" || true)" "$4"
}
_setup "ra4$RANDOM$RANDOM"; : > "$_LOG"; _IC_ANSWER=$'RQBAD: open — x — ACCEPTED IF: y\ntype: missing\nabout: RQSKIP-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip\n\n'"$H_E"; _IC_ANSWER_2="$H_E"$'\n\n'"$H_S"; _run
_ra4_1="$(_flat "$(_nth 1)")"; _ra4_2="$(_flat "$(grep -vxF -f <(printf '%s\n' "$(_nth 1)") <<< "$(_nth 2)")")"
assert_eq "[RA4] told its types: already-true shown, a check's missing never" "yes|no" \
    "$([[ "$_ra4_1" == *"- type already-true:"* ]] && echo yes || echo no)|$([[ "$_ra4_1" == *"- type missing:"* ]] && echo yes || echo no)"
assert_contains "[RA4] ...and its refusal names the type it does not write" "$_ra4_2" "RQBAD is of type missing, which you do not write here"
_told RA4 $'RQBAD: open — x — ACCEPTED IF: y\ntype: gone\nabout: RQNONE-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip\n\n'"$H_E"$'\n\n'"$H_S" \
    "a finding is about one requirement you were shown: about: <its id>"
_told RA4 $'RQSKIP-1: removed — not needed\n\n'"$H_E" \
    "the repository check judges each requirement it is shown, and asks a question about an ADR the issue cites that does not match; nothing else"
_told RA4 "$H_E" "gets your status by its id when it holds" RQSKIP-1
_told RA4 "$H_E"$'\n\n'"$DONE_S"$'\n\n'"${DONE_S/RQDONE/RQDTWO}" "two findings about one requirement" RQSKIP-1
_told RA4 $'RQCITE: open — the issue cites ADR-069 §9; ASSUMED: its words\ntype: question\nquote: words the issue never wrote\n\n'"$H_E"$'\n\n'"$H_S" \
    "copy the issue's own words"
_told RA4 "$H_E"$'\n\n'"$H_S"$'\n\n'"$DONE_S" "a finding of yours about it is its answer" RQSKIP-1
_told RA4 "${DONE_S%%quote: *}"$'\n\n'"$H_E" "quote: code: <file> | <a line of the code as it is now>"
_told RA4 "${DONE_S%%quote: *}quote: lib/check.sh | skip"$'\n\n'"$H_E" "copy one line of it, whole"
_told RA4 "${ADR_E/docs\/adr\/ADR-069.md/lib/check.sh}"$'\n\n'"$H_S" "code: <file> | <a line of an ADR, from docs/adr/>"
_told RA4 $'RQCITE: open — the issue cites ADR-069 §9; ASSUMED: its words\ntype: question\n\n'"$H_E"$'\n\n'"$H_S" \
    "quote: issue: <the issue's words, as they are>"
_told RA4 $'RQCITE: open — the issue cites ADR-069 §9\ntype: question\nquote: Shape-floor events carry the result\'s reason.\n\n'"$H_E"$'\n\n'"$H_S" \
    "ASSUMED: <the reading you act on>"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
