#!/usr/bin/env bash
# tests/unit/intake-requirements-model-test.sh — intake writes the issue's
# requirement list with a model call, and a second model call checks it caught
# everything (#2445, ADR-069 §2).
#
# Why: intake took only the issue's checkbox lines. An issue that wrote its
# requirements as a numbered list or as prose became one requirement — #2443's
# own five changes reached every later check as a single R-1. A model reads the
# issue as a person would; a second call checks the list against the issue. Both
# are given only the issue, and one turn each, so neither reads the code.
#
# I1 [change] a numbered list in the issue becomes one requirement per item,
#             each a record numbered from intake's records (#2678)
# I2 [change] (audit E, F15) the check never changes the list: an item it
#             misses is a finding of the check's (type missing, quoting the
#             issue's words, about the issue text); the writing call is asked
#             again, shown it and owing it an answer, and adds the item; the
#             check, judging again and no longer finding it, closes it
# I3 [change] the first call is given the issue and asked for every requirement
#             it states; it is told it is given only the issue and may not read
#             any file
# I4 [change] the second call is given the issue and the list, and asked what
#             the list misses, as findings, never to correct the list itself
# I9 [change] (F15) a finding the check still raises after the writing call's
#             second turn ends intake unusable, naming it
# I10 [change] (F15) a check that writes a requirement itself is asked again,
#             then unusable: the check only judges
# I11 [change] (F15) the check owes a status on every requirement: holds, or a
#             finding about it; one with neither is asked for again, naming it,
#             then intake ends unusable
# I12 [change] (F14, F15) a check finding left out for its quote is not
#             judged: intake ends unusable naming it, never passes
# I13 [change] (F14) a finding raised again with a bad quote is left out, and
#             never closes the finding it repeats
# I5 [change] each call has one turn (intake's manifest: max_turns 1), so it
#             cannot open the code
# I6 [change] a call that fails ends intake with that call's outcome, so the
#             engine can run it again; no list is written
# I7 [change] checkbox scraping is gone: an issue of checkboxes gets exactly the
#             model's list
# I8 [change] an answer that still breaks a rule after it is asked again ends
#             intake saying which rule (#2550 lens review: "ended unusable"
#             alone said nothing)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "intake writes the requirements with a model, and checks them (#2445)"
setup_test_env "intake-requirements-model"
# shellcheck source=../../plugins/agent/intake/tests/intake-test-lib.sh
source "$REPO_ROOT/plugins/agent/intake/tests/intake-test-lib.sh"
set +e
# #2678: intake keeps its list as records; each assertion reads them.
_REQ="$ARTIFACT_DIR/intake-output.json"
_reqs() { jq -r '[.records[]? | select(.kind == "requirement" and .state != "removed") | '"$1"'] | join("'"${2:- }"'")' "$_REQ" 2>/dev/null || echo MISSING; }

# The model: the writing call answers $WRITE_REPLY, the check $CHECK_REPLY;
# FAIL_CALL=n makes call n fail with rc 124.
# WRITE_REPLY_2 / CHECK_REPLY_2: each call's later answers (else the first).
WRITE_REPLY=""; WRITE_REPLY_2=""; CHECK_REPLY="HOLDS"; CHECK_REPLY_2=""; FAIL_CALL=0
route_to_model() {
    # Audit E: the repository check finds every requirement still needed; it is
    # not one of the calls counted here.
    [[ "$2" == *"THE REPOSITORY —"* ]] && { zb_test_repo_holds "$2"; return 0; }
    local n k; n=$(( $(cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/calls"
    printf '%s' "$2" > "$TEST_TEMP_DIR/prompt-$n"
    [[ "$FAIL_CALL" == "$n" ]] && return 124
    printf -v k '%s' write; [[ "$2" == *"check the list of requirements"* ]] && k=check
    printf 'x\n' >> "$TEST_TEMP_DIR/$k-calls"
    if [[ "$k" == check ]]; then
        # HOLDS: a check that finds nothing wrong (F15: holds on each requirement).
        local _cr="$CHECK_REPLY"; [[ "$(wc -l < "$TEST_TEMP_DIR/check-calls")" -gt 1 ]] && _cr="${CHECK_REPLY_2:-$CHECK_REPLY}"
        [[ "$_cr" == HOLDS ]] && { zb_test_intake_holds "$2"; return 0; }
        if [[ "$(wc -l < "$TEST_TEMP_DIR/check-calls")" -gt 1 ]]; then printf '%s\n' "${CHECK_REPLY_2:-$CHECK_REPLY}"; else printf '%s\n' "$CHECK_REPLY"; fi
    elif [[ "$(wc -l < "$TEST_TEMP_DIR/write-calls")" -gt 1 ]]; then printf '%s\n' "${WRITE_REPLY_2:-$WRITE_REPLY}"
    else printf '%s\n' "$WRITE_REPLY"; fi
    return 0
}
_intake() {
    rm -f "$_REQ" "$ARTIFACT_DIR/hydrate-output.json" "$TEST_TEMP_DIR"/calls "$TEST_TEMP_DIR"/prompt-* "$TEST_TEMP_DIR"/*-calls
    unset ZBUILD_GOAL 2>/dev/null || true
    export ZBUILD_ISSUE="$_ZB_ID"
    _test_hydrate_run
    zb_test_intake_run "$STATE_FILE" >/dev/null 2>&1
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null || echo MISSING)"
}

_body='The gate prints every line twice.

1. Print each line once.
2. Keep the exit code.
3. Say how many lines it printed.'
_set_gh_mock "Make the gate quieter" "$_body" 0

# ── I1 / I3 / I4 ─────────────────────────────────────────────────────────────
WRITE_REPLY=$'RQPRNT: open — Print each line once.\nsource: HYTEXT-1:3\n\nRQEXIT: open — Keep the exit code.\nsource: HYTEXT-1:4'
# The check finds the third item missing: a finding, the list unchanged by it.
CHECK_REPLY=$'RQMISS: open — the list misses the third item — ACCEPTED IF: a requirement in the issue\'s words for it\nkind: finding\ntype: missing\nquote: Say how many lines it printed.\n\nRQPRNT-1: holds — it holds\n\nRQEXIT-1: holds — it holds'
CHECK_REPLY_2='HOLDS'
WRITE_REPLY_2=$'RQCNT: open — Say how many lines it printed.\nsource: HYTEXT-1:5\n\nRQMISS-1: fixed — RQCNT is the third item'
_intake
assert_eq "[I1] intake passes" "pass" "$OUTCOME"
assert_eq "[I1] the list is intake's records (#2678)" "intake" "$(jq -r '.by' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null || echo MISSING)"
assert_eq "[I1][I2] one requirement per item, numbered from intake's records, the missing one added by the writing call" "RQPRNT-1 RQEXIT-1 RQCNT-1" "$(_reqs .id)"
assert_eq "[I1] RQPRNT-1 is the first item's words" "Print each line once." "$(jq -r '.records[] | select(.id == "RQPRNT-1") | .text' "$_REQ" 2>/dev/null)"
assert_eq "[I2] the check's finding: missing, about the issue text, for the requirement kind, closed once the check no longer finds it" "missing|HYTEXT-1|requirement|closed" \
    "$(jq -r '[.records[] | select(.kind == "finding" and .fields.type == "missing")][0] | "\(.fields.type)|\(.fields.about)|\(.fields.fix)|\(.state)"' "$_REQ" 2>/dev/null)"
assert_eq "[I2] the calls: write, check, write again, check again" "4|2|2" "$(cat "$TEST_TEMP_DIR/calls")|$(wc -l < "$TEST_TEMP_DIR/write-calls" | tr -d ' ')|$(wc -l < "$TEST_TEMP_DIR/check-calls" | tr -d ' ')"
_p3="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-3" 2>/dev/null)"
assert_contains "[I2] the writing call's second turn is shown the finding" "$_p3" "- RQMISS-1 (answer this): the list misses the third item"
assert_contains "[I2] ...and told to answer it" "$_p3" "make the change it asks for, then answer it by its id"
assert_eq "[I2] ...which it gave: fixed" "fixed" "$(jq -r '[.answers[]? | select(.id == "RQMISS-1")] | last | .state' "$_REQ" 2>/dev/null)"
_p1="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-1" 2>/dev/null)"
assert_contains "[I3] the first call is given the issue" "$_p1" "Keep the exit code."
assert_contains "[I3] ...and asked for every requirement it states" "$_p1" "every requirement this issue states"
assert_contains "[I3] ...told it is given only the issue and may read no file" "$_p1" "Do not read any file"
_p2="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-2" 2>/dev/null)"
assert_contains "[I4] the check is given the issue" "$_p2" "Say how many lines it printed."
assert_contains "[I4] ...and the list" "$_p2" "Print each line once."
assert_contains "[I4] ...and asked for findings, never to correct the list itself (F15)" "$_p2" "Never change the list yourself"

# ── I9 / I10 ─────────────────────────────────────────────────────────────────
WRITE_REPLY_2=$'RQCNT: open — Say how many lines it printed.\nsource: HYTEXT-1:5'
_intake
assert_contains "[I2] a second turn that leaves the finding unanswered is asked again, naming it" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-4" 2>/dev/null)" "RQMISS-1 is owed an answer"
CHECK_REPLY_2="$CHECK_REPLY"; WRITE_REPLY_2=$'RQMISS-1: wrong — the third item is not a requirement'
_intake
assert_eq "[I9] a finding the check still raises after the second turn: unusable" "unusable" "$OUTCOME"
assert_contains "[I9] ...naming it" "$(jq -r '.reason' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)" "RQMISS-1"
CHECK_REPLY=$'RQCNT: open — Say how many lines it printed.\nsource: HYTEXT-1:5\n\nRQPRNT-1: holds — it holds\n\nRQEXIT-1: holds — it holds'; CHECK_REPLY_2=""; WRITE_REPLY_2=""
_intake
assert_eq "[I10] a check that writes a requirement: asked again, then unusable" "3|unusable" "$(cat "$TEST_TEMP_DIR/calls")|$OUTCOME"
assert_contains "[I10] ...saying the check only judges" "$(jq -r '.reason' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)" "never changes the list"
CHECK_REPLY='HOLDS'

# ── I11 / I12 / I13 ──────────────────────────────────────────────────────────
WRITE_REPLY=$'RQPRNT: open — Print each line once.\nsource: HYTEXT-1:3\n\nRQEXIT: open — Keep the exit code.\nsource: HYTEXT-1:4\n\nRQCNT: open — Say how many lines it printed.\nsource: HYTEXT-1:5'
WRITE_REPLY_2=""; CHECK_REPLY='LOOP_COMPLETE'; CHECK_REPLY_2=""
_intake
assert_contains "[I11] a check that states nothing is asked again, naming each requirement it owes" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-3" 2>/dev/null)" "RQEXIT-1 is owed an answer"
assert_eq "[I11] ...still none: unusable" "unusable" "$OUTCOME"
CHECK_REPLY=$'RQPRNT-1: holds — it holds\n\nRQEXIT-1: holds — it holds\n\nRQCNT-1: holds — it holds'
_intake
assert_eq "[I11] a status on each: intake passes" "pass" "$OUTCOME"
WRITE_REPLY=$'RQPRNT: open — Print each line once.\nsource: HYTEXT-1:3\n\nRQEXIT: open — Keep the exit code.\nsource: HYTEXT-1:4'
CHECK_REPLY=$'RQMISS: open — the list misses the count — ACCEPTED IF: a requirement for it\nkind: finding\ntype: missing\nquote: Report the count of printed lines.\n\nRQPRNT-1: holds — it holds\n\nRQEXIT-1: holds — it holds'
_intake
assert_eq "[I12] a missing finding left out for its quote: intake does not pass" "unusable" "$OUTCOME"
assert_contains "[I12] ...naming what was not judged" "$(jq -r '.reason' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)" "not judged"
CHECK_REPLY=$'RQMISS: open — the list misses the third item — ACCEPTED IF: a requirement for it\nkind: finding\ntype: missing\nquote: Say how many lines it printed.\n\nRQPRNT-1: holds — it holds\n\nRQEXIT-1: holds — it holds'
CHECK_REPLY_2=$'RQMISX: open — the list still misses the count — ACCEPTED IF: a requirement for it\nkind: finding\ntype: missing\nquote: Report the count of printed lines.\n\nRQPRNT-1: holds — it holds\n\nRQEXIT-1: holds — it holds'
WRITE_REPLY_2=$'RQMISS-1: wrong — the third item is not a requirement'
_intake
assert_eq "[I13] the first finding, raised again with a bad quote, is not closed by it" "open" \
    "$(jq -r '.records[] | select(.id == "RQMISS-1") | .state' "$_REQ" 2>/dev/null)"
assert_eq "[I13] ...and intake does not pass" "unusable" "$OUTCOME"
CHECK_REPLY='HOLDS'; CHECK_REPLY_2=""; WRITE_REPLY_2=""

# ── I5 ───────────────────────────────────────────────────────────────────────
assert_eq "[I5] each call has one turn" "1" \
    "$(awk '/^  router:/ { r = 1; next } r && /^    max_turns:/ { print $2; exit } r && /^  [^ ]/ { exit }' \
        "$REPO_ROOT/config/stages/intake.yaml")"

# ── I6 ───────────────────────────────────────────────────────────────────────
FAIL_CALL=1; _intake; FAIL_CALL=0
assert_eq "[I6] a call that times out ends intake timed_out" "timed_out" "$OUTCOME"
assert_eq "[I6] ...and no requirement is written" "" "$(_reqs .id 2>/dev/null)"

# ── I7 ───────────────────────────────────────────────────────────────────────
# Behaviour, not text: an issue made only of checkboxes gets exactly the list
# the model wrote — nothing scraped from the body joins it (review on #2446).
_set_gh_mock "Checkbox issue" $'- [ ] first box\n- [x] second box' 0
WRITE_REPLY=$'RQREAD: open — what the model read\nsource: HYTEXT-1:2'; CHECK_REPLY='HOLDS'
_intake
assert_eq "[I7] the list is the model's alone; no checkbox is scraped into it" "what the model read" "$(_reqs .text '|')"

# ── I8 ───────────────────────────────────────────────────────────────────────
WRITE_REPLY=$'RQNCI: open — a CI status check\nsource: HYTEXT-1:9\nlimit: true'
CHECK_REPLY='HOLDS'
_intake
assert_eq "[I8] an answer that breaks a rule twice: unusable" "unusable" "$OUTCOME"
assert_contains "[I8] ...and the reason names the rule the last answer broke" "$(jq -r '.reason' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)" 'RQNCI names HYTEXT-1:9, which the issue does not have'

cleanup_test_env
print_test_results
exit $((FAIL > 0))
