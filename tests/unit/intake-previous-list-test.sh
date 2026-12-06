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
# P7 [change] the check is shown a limit the writer removed, still open in the
#             list and named apart (#2678: the record form; a removed record
#             never comes back), and told to remove it saying how the issue
#             changed, or leave it when the issue still states it
# P8 [change] a removal that does not say how the issue changed is refused
# P9 [change] a limit the check leaves stands, under its own id, with its words
# P10 [change] each removed limit is the check's to remove by its own id: one
#             removed leaves the other standing
# P12 [change] a limit is kept once: removed twice, it is named once; its words
#             listed again as a limit under a new id, the old one is an
#             ordinary removal; a requirement with its words does not count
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
# each run (zb_test_intake_list).
_REQ="$TEST_TEMP_DIR/intake-list.json"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }

WRITE_REPLY=""; CHECK_REPLY="LOOP_COMPLETE"
route_to_model() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/calls"
    printf '%s' "$2" > "$TEST_TEMP_DIR/prompt-$n"
    # The check call is the one asked to check the list; a write call asked again
    # gets the write reply again, as a model asked again would answer the same.
    if [[ "$2" == *"check the list of requirements against the issue"* ]]; then printf '%s\n' "$CHECK_REPLY"
    else printf '%s\n' "$WRITE_REPLY"; fi
    return 0
}
_prev() {   # the list a last run left: one requirement per argument
    if [[ $# -eq 0 ]]; then rm -f "$_REQ" "$ARTIFACT_DIR/intake-records.json"; return; fi
    printf '%s\n' "$@" | jq -Rsc 'split("\n") | map(select(length > 0))
        | {schema_version: 1, source: "model", requirements: [to_entries[] | {id: "RQITEM-\(.key + 1)", text: .value}]}' | zb_test_seed_last "$ARTIFACT_DIR"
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
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once. (from P1)\nREQUIREMENT: RQITEM-2 Keep the exit code. (from P1)\nREMOVED: RQITEM-3 — the issue dropped it'
CHECK_REPLY=$'RQCNT: open — Say how many lines it printed.\nsource: P4'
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
_lacks "[P2] a removed requirement is not shown as a removed limit" "$(cat "$TEST_TEMP_DIR/prompt-2" 2>/dev/null)" "LIMITS THE WRITER REMOVED: "

# ── P3 ───────────────────────────────────────────────────────────────────────
_prev "Print each line once." "Keep the exit code." "Say how many lines it printed."
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once. (from P1)\nREQUIREMENT: RQITEM-2 Keep the exit code. (from P1)\nREQUIREMENT: RQITEM-3 Say how many lines it printed. (from P1)'
CHECK_REPLY='LOOP_COMPLETE'
_intake
assert_contains "[P3] a list the same as the last says so" "$SUM" "the same as the last run's"
assert_eq "[P3] ...nothing added or removed" "0 0" \
    "$(jq -r '"\(.data.requirements_changed.added | length) \(.data.requirements_changed.removed | length)"' "$RES" 2>/dev/null)"

# ── P4 ───────────────────────────────────────────────────────────────────────
_prev
_intake
_lacks "[P4] with no last list, the call is not told of one" "$(cat "$TEST_TEMP_DIR/prompt-1" 2>/dev/null)" "last run"
_lacks "[P4] ...and the summary reports no change" "$SUM" "last run"

# ── P5 / P7 ──────────────────────────────────────────────────────────────────
# The last list is intake's own: a run that wrote a requirement and a limit.
_prev
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once. (from P1)\nLIMIT: RQSCOP-1 Do not change the exit code. (from P1)'
CHECK_REPLY='LOOP_COMPLETE'
_intake
assert_eq "[P5] premise: the last list holds the limit" "RQSCOP-1" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .id] | first // empty' "$_REQ" 2>/dev/null)"
# The issue is edited: the limit is gone from its text.
_set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Say how many lines it printed.' 0
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once. (from P1)\nREMOVED: RQSCOP-1 — the issue no longer says it'
CHECK_REPLY='RQSCOP-1: removed — the issue dropped its second item'
_intake
assert_eq "[P5] premise: the edited issue was read again (a model call was made)" "yes" \
    "$([[ -s "$TEST_TEMP_DIR/prompt-1" ]] && echo yes || echo no)"
assert_eq "[P5] a limit the issue no longer states is removed by the check, and intake passes" "pass" \
    "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_eq "[P5] ...the list holds it no more" "" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .id] | first // empty' "$_REQ" 2>/dev/null)"
assert_contains "[P5] ...and the summary names the removal" "$SUM" "removed: RQSCOP-1"
_p2="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-2" 2>/dev/null)"
assert_contains "[P7] the check is shown the limit the writer removed, in the list" "$_p2" "RQSCOP-1: open — Do not change the exit code."
assert_contains "[P7] ...named apart as one the writer removed" "$_p2" "LIMITS THE WRITER REMOVED: RQSCOP-1"
assert_contains "[P7] ...and told to remove it, saying how the issue changed, or leave it" "$_p2" \
    "Move each to removed, saying how the issue changed, when the issue no longer states it; leave it as it is when the issue still does."

# ── P8 / P9 ──────────────────────────────────────────────────────────────────
_p89() {   # <check reply> — a last list with RQSCOP-1, then an edit that the writer reads as dropping it
    _set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Leave the exit code alone.' 0
    _prev
    WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once. (from P1)\nLIMIT: RQSCOP-1 Do not change the exit code. (from P1)'
    CHECK_REPLY='LOOP_COMPLETE'; _intake
    _set_gh_mock "Make the gate quieter" $'1. Print each line once, please.\n2. Leave the exit code alone.' 0
    WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once, please. (from P1)\nREMOVED: RQSCOP-1 — the issue no longer says it'
    CHECK_REPLY="$1"; _intake
}
_p89 'RQSCOP-1: removed'
assert_eq "[P8] a removal that does not say how the issue changed is refused" "unusable" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
_p89 'LOOP_COMPLETE'
assert_eq "[P9] a limit the check leaves stands: intake passes" "pass" "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_eq "[P9] ...the limit is in the list, under its own id, as a limit" "true" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .limit] | first // empty' "$_REQ" 2>/dev/null)"
assert_eq "[P9] ...and not among the removed" "" \
    "$(jq -r '[.removed[]? | select(.id == "RQSCOP-1") | .id] | first // empty' "$_REQ" 2>/dev/null)"
assert_eq "[P9] ...with its words" "Do not change the exit code." \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .text] | first // empty' "$_REQ" 2>/dev/null)"

# ── P10 / P12 ────────────────────────────────────────────────────────────────
_two() {   # <writer reply, run 2> <check reply, run 2> — a last list with two limits, neither in the issue's words
    _set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Leave the exit code alone.\n3. Stay out of the docs.' 0
    _prev
    WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once. (from P1)\nLIMIT: RQSCOP-1 Do not change the exit code. (from P1)\nLIMIT: RQOUT-1 Do not edit the docs. (from P1)'
    CHECK_REPLY='LOOP_COMPLETE'; _intake
    _set_gh_mock "Make the gate quieter" $'1. Print each line once, please.\n2. Leave the exit code alone.\n3. Stay out of the docs.' 0
    WRITE_REPLY="$1"; CHECK_REPLY="$2"; _intake
}
_W2=$'REQUIREMENT: RQITEM-1 Print each line once, please. (from P1)\nREMOVED: RQSCOP-1 — gone\nREMOVED: RQOUT-1 — gone'
_ids() { jq -r '[.requirements[]?.id] | join(" ")' "$_REQ" 2>/dev/null; }
_two "$_W2" 'RQSCOP-1: removed — the item went'
assert_eq "[P10] each removed limit is the check's to remove by its own id: one removed, the other left stands" "pass|RQITEM-1 RQOUT-1" \
    "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)|$(_ids)"
_two $'REQUIREMENT: RQITEM-1 Print each line once, please. (from P1)\nLIMIT: RQOUT-1 Do not edit the docs. (from P1)\nREMOVED: RQSCOP-1 — a\nREMOVED: RQSCOP-1 — b' 'LOOP_COMPLETE'
assert_eq "[P12] a limit removed twice and left by the check is kept once" "RQITEM-1 RQOUT-1 RQSCOP-1" "$(_ids | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
_p12="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-2" 2>/dev/null)"
assert_contains "[P12] ...and named once" "$_p12" "LIMITS THE WRITER REMOVED: RQSCOP-1 — the writer"
_two $'REQUIREMENT: RQITEM-1 Print each line once, please. (from P1)\nLIMIT: RQOUT-1 Do not edit the docs. (from P1)\nLIMIT: RQSCOP-2 Do not change the exit code. (from P1)\nREMOVED: RQSCOP-1 — reworded' 'LOOP_COMPLETE'
assert_eq "[P12] a removed limit whose words the writer lists again as a limit is not kept twice" "1" \
    "$(jq -r '[.requirements[]? | select(.text == "Do not change the exit code.")] | length' "$_REQ" 2>/dev/null)"
_two $'REQUIREMENT: RQITEM-1 Print each line once, please. (from P1)\nREQUIREMENT: RQITEM-2 Do not change the exit code. (from P1)\nLIMIT: RQOUT-1 Do not edit the docs. (from P1)\nREMOVED: RQSCOP-1 — now a requirement' 'LOOP_COMPLETE'
assert_eq "[P12] a removed limit whose words are only a requirement's is kept, as a limit" "true" \
    "$(jq -r '[.requirements[]? | select(.id == "RQSCOP-1") | .limit] | first // empty' "$_REQ" 2>/dev/null)"

# ── P6 ───────────────────────────────────────────────────────────────────────
_set_gh_mock "Make the gate quieter" $'1. Print each line once.\n2. Do not change the exit code.' 0
_prev
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once. (from P1)\nLIMIT: RQSCOP-1 Do not change the exit code. (from P1)'
CHECK_REPLY='LOOP_COMPLETE'
_intake
_set_gh_mock "Make the gate quieter" $'1. Print each line once, please.\n2. Do not change the exit code.' 0
WRITE_REPLY=$'REQUIREMENT: RQITEM-1 Print each line once, please. (from P1)\nREMOVED: RQSCOP-1 — the issue no longer says it'
_intake
assert_eq "[P6] a limit the issue still states is not removed: intake does not pass" "unusable" \
    "$(jq -r '.outcome // empty' "$RES" 2>/dev/null)"
assert_contains "[P6] ...saying the limit is still in the issue" "$(jq -r '.reason // empty' "$RES" 2>/dev/null)" "RQSCOP-1 is still in the issue"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
