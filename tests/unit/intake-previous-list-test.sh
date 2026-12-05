#!/usr/bin/env bash
# tests/unit/intake-previous-list-test.sh — intake starts from its last list,
# keeps its latest, and says what changed (#2460, ADR-070 §2).
#
# Why: over the same issue text intake listed 17, 15, 15, 14 and 16
# requirements in successive runs of #1805 — its check call finds different
# misses each time — and said nothing. On run 41546214211 it added R-15 and
# R-16; design's carried-over work did not cover them and design's first try
# failed its checks, ten minutes spent finding out.
#
# P1 [change] the writing call is shown the list from the last run, and told it
#             is a starting point, not the whole issue: read the whole issue
#             for requirements the old list does not have (#2569 R6: on #1764
#             run 44530053809 intake copied its 19 old requirements and missed
#             the new R6)
# P2 [change] a list that differs from the last says what was added and what was
#             removed, in intake's result and in its summary
# P3 [change] a list the same as the last says so
# P4 [guard]  with no list from a last run there is nothing to start from and no
#             change to report
# P5 [change] a limit from the last list that the issue no longer states can be
#             removed: its REMOVED line is counted against the limits (#1608 run
#             46297173695: both tries were refused as dropping LMSCOP-1 though
#             each said REMOVED: LMSCOP-1 — <why>)
# P6 [change] a limit the issue still states cannot be removed: its REMOVED line
#             is refused while the limit's words are in the issue
# P7 [change] the check call is shown removed limits apart, each with its words,
#             and must answer each: GONE: <id> — <how the issue changed>, or
#             STILL: <id> when the issue still states it
# P8 [change] a check reply that does not answer a removed limit is refused
# P9 [change] STILL: <id> keeps the limit, under its own id and with its words
# P10 [change] each removed limit is answered by its own id: an answer for one
#             answers no other, and a STILL for an id not asked keeps nothing
# P11 [change] an answer is read as the reply's other labels are: a bullet, bold
#             or a closing full stop aside; nothing else after the id
# P12 [change] a limit is kept once: removed twice and answered STILL, or answered
#             STILL while the writer lists the same words as a limit under a new
#             id; a requirement with its words does not count, it stays a limit
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "intake starts from its last list and says what changed (#2460)"
setup_test_env "intake-previous-list"
# shellcheck source=../../plugins/agent/intake/tests/intake-test-lib.sh
source "$REPO_ROOT/plugins/agent/intake/tests/intake-test-lib.sh"
set +e
# #2678: intake keeps its list as records; _REQ is that list read back after
# each run (zb_test_intake_list), _LAST the old-form list a test seeds as the
# last run's, which intake reads when it has no records file yet.
_REQ="$TEST_TEMP_DIR/intake-list.json"; _LAST="$ARTIFACT_DIR/requirements.json"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }

WRITE_REPLY=""; CHECK_REPLY="MISSING: none"
route_to_model() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/calls"
    printf '%s' "$2" > "$TEST_TEMP_DIR/prompt-$n"
    # The check call is the one asked to check the list; a write call asked again
    # gets the write reply again, as a model asked again would answer the same.
    if [[ "$2" == *"check a list of requirements against the issue"* ]]; then printf '%s\n' "$CHECK_REPLY"
    else printf '%s\n' "$WRITE_REPLY"; fi
    return 0
}
_prev() {   # the list a last run left: one requirement per argument
    if [[ $# -eq 0 ]]; then rm -f "$_REQ" "$_LAST" "$ARTIFACT_DIR/intake-records.json"; return; fi
    printf '%s\n' "$@" | jq -Rsc 'split("\n") | map(select(length > 0))
        | {schema_version: 1, source: "model", requirements: [to_entries[] | {id: "RQITEM-\(.key + 1)", text: .value}]}' > "$_LAST"; rm -f "$ARTIFACT_DIR/intake-records.json"
}
_intake() {
    rm -f "$TEST_TEMP_DIR"/calls "$TEST_TEMP_DIR"/prompt-*
    unset ZBUILD_GOAL 2>/dev/null || true
    export ZBUILD_ISSUE="$_ZB_ID"
    intake_run "intake" "$STATE_FILE" >/dev/null 2>&1
    zb_test_intake_list "$ARTIFACT_DIR" "$_REQ" >/dev/null
    RES="$ARTIFACT_DIR/intake-result.json"; SUM="$(cat "$ARTIFACT_DIR/intake-summary.md" 2>/dev/null)"
}

_set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Keep the exit code.\n3. Say how many lines it printed.' 0

# ── P1 / P2 ──────────────────────────────────────────────────────────────────
_prev "Print each line once." "Keep the exit code." "Exit 2 on a bad flag."
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once.\nREQUIREMENT: RQITEM-2 Keep the exit code.\nREMOVED: RQITEM-3 — the issue dropped it'
CHECK_REPLY='MISSING: RQCNT-1 Say how many lines it printed.'
_intake
_p1="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-1" 2>/dev/null)"
assert_contains "[P1] the writing call is shown the last run's list" "$_p1" "Exit 2 on a bad flag."
assert_contains "[P1] ...told it is a starting point, not the whole issue" "$_p1" "a starting point, not the whole issue"
assert_contains "[P1] ...and to read the whole issue for requirements the old list does not have" "$_p1" \
    "read the whole issue for every requirement it states, and add each one the old list does not have"
assert_eq "[P2] the result names what was added" "Say how many lines it printed." \
    "$(jq -r '.data.requirements_changed.added[]?.text' "$RES" 2>/dev/null)"
assert_eq "[P2] ...and what was removed" "Exit 2 on a bad flag." \
    "$(jq -r '.data.requirements_changed.removed[]?.text' "$RES" 2>/dev/null)"
assert_contains "[P2] the summary says the list changed" "$SUM" "changed since the last run"
assert_contains "[P2] ...naming the addition" "$SUM" "added: RQCNT-1 Say how many lines it printed."
assert_contains "[P2] ...and the removal" "$SUM" "removed: RQITEM-3 Exit 2 on a bad flag. — the issue dropped it"
_lacks "[P2] a removed requirement is not shown as a removed limit" "$(cat "$TEST_TEMP_DIR/prompt-2" 2>/dev/null)" "REMOVED LIMITS"

# ── P3 ───────────────────────────────────────────────────────────────────────
_prev "Print each line once." "Keep the exit code." "Say how many lines it printed."
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once.\nREQUIREMENT: RQITEM-2 Keep the exit code.\nREQUIREMENT: RQITEM-3 Say how many lines it printed.'
CHECK_REPLY='MISSING: none'
_intake
assert_contains "[P3] a list the same as the last says so" "$SUM" "the same as the last run's"
assert_eq "[P3] ...nothing added or removed" "0 0" \
    "$(jq -r '"\(.data.requirements_changed.added | length) \(.data.requirements_changed.removed | length)"' "$RES" 2>/dev/null)"

# ── P4 ───────────────────────────────────────────────────────────────────────
_prev
_intake
_lacks "[P4] with no last list, the call is not told of one" "$(cat "$TEST_TEMP_DIR/prompt-1" 2>/dev/null)" "last run"
_lacks "[P4] ...and the summary reports no change" "$SUM" "last run"

# ── P5 ───────────────────────────────────────────────────────────────────────
# The last list is intake's own: a run that wrote a requirement and a limit.
_prev
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once.\nLIMIT: RQSCOP-1 Do not change the exit code.'
CHECK_REPLY='MISSING: none'
_intake
assert_eq "[P5] premise: the last list holds the limit" "RQSCOP-1" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .id] | first // empty' "$_REQ" 2>/dev/null)"
# The issue is edited: the limit is gone from its text.
_set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Say how many lines it printed.' 0
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once.\nREMOVED: RQSCOP-1 — the issue no longer says it'
CHECK_REPLY=$'MISSING: none\nGONE: RQSCOP-1 — the issue dropped its second item'
_intake
assert_eq "[P5] premise: the edited issue was read again (a model call was made)" "yes" \
    "$([[ -s "$TEST_TEMP_DIR/prompt-1" ]] && echo yes || echo no)"
assert_eq "[P5] a limit the issue no longer states is removed, and intake passes" "pass" \
    "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_eq "[P5] ...the list holds it no more" "" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .id] | first // empty' "$_REQ" 2>/dev/null)"
assert_contains "[P5] ...and the summary names the removal" "$SUM" "removed: RQSCOP-1"
_p2="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-2" 2>/dev/null)"
assert_contains "[P7] the check call is shown the removed limit apart" "$_p2" "REMOVED LIMITS"
_p2rl="${_p2#*REMOVED LIMITS}"
assert_contains "[P7] ...with its words, under that heading" "$_p2rl" "- RQSCOP-1 — Do not change the exit code."
assert_contains "[P7] ...and must answer it GONE, with how the issue changed" "$_p2rl" "GONE: <id> — <how the issue changed>"
assert_contains "[P7] ...or STILL, when the issue still states it" "$_p2rl" "STILL: <id>"
_pl=" LMOLD-1 RQSCOP-1 "; _rl=""
( _IREQ_PREV_LIMS="$_pl"; declare -A _IREQ_PREV_TEXT=([LMOLD-1]="Do not x." [RQSCOP-1]="Do not y."); _ireq_rmlim_block_v _rl "LMOLD-1"; printf '%s' "$_rl" ) > "$TEST_TEMP_DIR/rl"
assert_eq "[P7] an old LM-id limit, given an RQ id (#2678), is not shown as removed" "" "$(cat "$TEST_TEMP_DIR/rl")"

# ── P8 / P9 ──────────────────────────────────────────────────────────────────
_p89() {   # <check reply> — a last list with RQSCOP-1, then an edit that the writer reads as dropping it
    _set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Leave the exit code alone.' 0
    _prev
    WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once.\nLIMIT: RQSCOP-1 Do not change the exit code.'
    CHECK_REPLY='MISSING: none'; _intake
    _set_gh_mock "Make the gate quieter" $'1. Print each line once, please.\n2. Leave the exit code alone.' 0
    WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once, please.\nREMOVED: RQSCOP-1 — the issue no longer says it'
    CHECK_REPLY="$1"; _intake
}
_p89 'MISSING: none'
assert_eq "[P8] a check reply that does not answer the removed limit is refused" "unusable" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_contains "[P8] ...saying which limit to answer" "$(jq -r '.reason // empty' "$RES" 2>/dev/null)" "RQSCOP-1"
_p89 $'MISSING: none\nGONE: RQSCOP-1'
assert_eq "[P8] a GONE line that does not say how the issue changed is refused" "unusable" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_contains "[P8] ...saying the how is missing" "$(jq -r '.reason // empty' "$RES" 2>/dev/null)" "GONE: line for RQSCOP-1 does not say how the issue changed"
_p89 $'MISSING: none\nSTILL: RQSCOP-1'
assert_eq "[P9] STILL keeps the limit: intake passes" "pass" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_eq "[P9] ...the limit is in the list, under its own id, as a limit" "true" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .limit] | first // empty' "$_REQ" 2>/dev/null)"
assert_eq "[P9] ...and not among the removed" "" \
    "$(jq -r '[.removed[]? | select(.id == "RQSCOP-1") | .id] | first // empty' "$_REQ" 2>/dev/null)"
assert_eq "[P9] ...with its words" "Do not change the exit code." \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .text] | first // empty' "$_REQ" 2>/dev/null)"

# ── P10 – P12 ────────────────────────────────────────────────────────────────
_two() {   # <writer reply, run 2> <check reply, run 2> — a last list with two limits, neither in the issue's words
    _set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Leave the exit code alone.\n3. Stay out of the docs.' 0
    _prev
    WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once.\nLIMIT: RQSCOP-1 Do not change the exit code.\nLIMIT: RQOUT-1 Do not edit the docs.'
    CHECK_REPLY='MISSING: none'; _intake
    _set_gh_mock "Make the gate quieter" $'1. Print each line once, please.\n2. Leave the exit code alone.\n3. Stay out of the docs.' 0
    WRITE_REPLY="$1"; CHECK_REPLY="$2"; _intake
}
_W2=$'REQUIREMENT: RQITEM-1 Print each line once, please.\nREMOVED: RQSCOP-1 — gone\nREMOVED: RQOUT-1 — gone'
_ids() { jq -r '[.requirements[]?.id] | join(" ")' "$_REQ" 2>/dev/null; }
_two "$_W2" $'MISSING: none\nGONE: RQSCOP-1 — the item went'
assert_eq "[P10] an answer for one removed limit does not answer another" "unusable" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_contains "[P10] ...the other is named" "$(jq -r '.reason // empty' "$RES" 2>/dev/null)" "removed limit RQOUT-1 is not answered"
_two "$_W2" $'MISSING: none\nGONE: RQSCOP-1 — the item went\nSTILL: RQOUT-1\nSTILL: RQNEW-1\nSTILL: RQITEM-9'
assert_eq "[P10] GONE for one and STILL for the other: intake passes" "pass" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_eq "[P10] ...only the STILL limit is kept; an id not asked keeps nothing" "RQITEM-1 RQOUT-1" "$(_ids)"
_two "$_W2" $'MISSING: none\n- GONE: RQSCOP-1 — the item went\n**STILL:** RQOUT-1.'
assert_eq "[P11] a bulleted GONE and a bold STILL with a full stop are read" "pass" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_eq "[P11] ...and the STILL limit is kept" "RQITEM-1 RQOUT-1" "$(_ids)"
_two "$_W2" $'MISSING: none\nGONE: RQSCOP-1 — the item went\nSTILL: RQOUT-1x'
assert_eq "[P11] an id with more after it is not read as that id" "unusable" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
_two $'REQUIREMENT: RQITEM-1 Print each line once, please.\nLIMIT: RQOUT-1 Do not edit the docs.\nREMOVED: RQSCOP-1 — a\nREMOVED: RQSCOP-1 — b' $'MISSING: none\nSTILL: RQSCOP-1'
assert_eq "[P12] a limit removed twice and answered STILL is kept once" "RQITEM-1 RQOUT-1 RQSCOP-1" "$(_ids | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
_p12="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-2" 2>/dev/null)"; _p12="${_p12#*REMOVED LIMITS}";
_p12k="${_p12//- RQSCOP-1 —/@}"; _p12k="${_p12k//[^@]/}"
assert_eq "[P12] ...and asked about once" "1" "${#_p12k}"
_two $'REQUIREMENT: RQITEM-1 Print each line once, please.\nLIMIT: RQOUT-1 Do not edit the docs.\nLIMIT: RQSCOP-2 Do not change the exit code.\nREMOVED: RQSCOP-1 — reworded' $'MISSING: none\nSTILL: RQSCOP-1'
assert_eq "[P12] a STILL limit whose words the list already has is not kept twice" "1" \
    "$(jq -r '[.requirements[]? | select(.text == "Do not change the exit code.")] | length' "$_REQ" 2>/dev/null)"
_two $'REQUIREMENT: RQITEM-1 Print each line once, please.\nREQUIREMENT: RQITEM-2 Do not change the exit code.\nLIMIT: RQOUT-1 Do not edit the docs.\nREMOVED: RQSCOP-1 — now a requirement' $'MISSING: none\nSTILL: RQSCOP-1'
assert_eq "[P12] a STILL limit whose words are only a requirement's is kept, as a limit" "true" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .limit] | first // empty' "$_REQ" 2>/dev/null)"

# ── P6 ───────────────────────────────────────────────────────────────────────
_set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Do not change the exit code.' 0
_prev
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once.\nLIMIT: RQSCOP-1 Do not change the exit code.'
CHECK_REPLY='MISSING: none'
_intake
_set_gh_mock "Make the gate quieter" $'1. Print each line once, please.\n2. Do not change the exit code.' 0
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once, please.\nREMOVED: RQSCOP-1 — the issue no longer says it'
_intake
assert_eq "[P6] a limit the issue still states is not removed: intake does not pass" "unusable" \
    "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_contains "[P6] ...saying the limit is still in the issue" "$(jq -r '.reason // empty' "$RES" 2>/dev/null)" "RQSCOP-1 is still in the issue"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
