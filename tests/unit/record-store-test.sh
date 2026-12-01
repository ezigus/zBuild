#!/usr/bin/env bash
# tests/unit/record-store-test.sh — one record for every statement, with its
# state, kept as JSON (#2675, ADR-077).
#
# Why: on #1608 the stages talked past each other. issue-acceptance was shown
# answers to findings already closed; build and test-author had no way to say
# "this test must change"; a check left out lines it owed; an ANSWER naming an
# unknown id was dropped without a word. Each stage raised things in a form of
# its own, and what was open or closed was spread over a dozen files. ADR-077
# puts every statement in one record, in one store, with one set of rules.
#
# The store is made by its own writers (zb_rec_new and the rest), never by
# hand, except where a case is about a store the library did not write.
#
# R1  [change] a record holds an id, its kind, text, who wrote it, its state
#              and its history (state, by, run, try)
# R2  [change] ids are the kind's prefix and a number, never reused: removed
#              records count, and a later run continuing the store goes on
#              from the highest; two writers at once get two ids
# R3  [change] the six kinds and their states come from config/records.json;
#              an unknown kind, an empty text or no author is refused
# R4  [change] a state change follows the kind's moves: a move the rules do
#              not have is refused, and so is one by a stage the move does not
#              name; `raiser` is the stage that wrote the record
# R5  [change] fields: each kind's fields, each with who may set it; an unknown
#              field, a wrong type or the wrong stage is refused
# R6  [change] a message names the records it carries and those its reply owes
#              an answer for; an unknown id is refused; a reply that leaves an
#              owed id unanswered is named
# R7  [change] a requirement records the issue part it came from; when parts
#              of the issue change, the requirements from them go to rejudge
# R8  [change] the store is checked against the rules: a record of an unknown
#              kind or state, a duplicate id, or an id above its counter fails,
#              named; the rules themselves are consistent
# R9  [change] a refused change leaves the store as it was
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-store.sh
source "$REPO_ROOT/scripts/lib/record-store.sh"

print_test_header "one record for every statement (#2675, ADR-077)"
setup_test_env "record-store"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
S="$T/records.json"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_get() { zb_rec_get "$S" "$1" | jq -r "$2"; }   # <id> <jq filter>

# ── R1 ───────────────────────────────────────────────────────────────────────
_id=""; zb_rec_new_v _id "$S" requirement intake "The lint fails a file over 500 lines"
assert_eq "[R1] a new record gets an id of its kind" "REQ-1" "$_id"
assert_eq "[R1] it holds its kind" "requirement" "$(_get REQ-1 .kind)"
assert_eq "[R1] its text" "The lint fails a file over 500 lines" "$(_get REQ-1 .text)"
assert_eq "[R1] who wrote it" "intake" "$(_get REQ-1 .by)"
assert_eq "[R1] its kind's first state" "open" "$(_get REQ-1 .state)"
assert_eq "[R1] its history: the state, who, the run and the try" '{"state":"open","by":"intake","run":"run-a","try":1}' \
    "$(_get REQ-1 '.history[0] | tojson')"

# ── R2 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _id "$S" requirement intake "A second requirement"
assert_eq "[R2] the next of a kind is the next number" "REQ-2" "$_id"
zb_rec_new_v _id "$S" finding test "x-test.sh fails"
assert_eq "[R2] each kind counts on its own" "FND-1" "$_id"
zb_rec_move "$S" REQ-2 removed intake
zb_rec_new_v _id "$S" requirement intake "A third"
assert_eq "[R2] a removed record's id is never reused" "REQ-3" "$_id"
cp "$S" "$T/run-b.json"
ZBUILD_RUN_ID=run-b zb_rec_new_v _id "$T/run-b.json" requirement intake "In a later run"
assert_eq "[R2] a later run continuing the store goes on from the highest" "REQ-4" "$_id"
: > "$T/ids.out"
for _i in $(seq 1 20); do
    ( _x=""; zb_rec_new_v _x "$T/race.json" finding test "race $_i"; printf '%s\n' "$_x" >> "$T/ids.out" ) &
done
wait
assert_eq "[R2] twenty writers at once get twenty different ids" "20" "$(sort -u "$T/ids.out" | grep -c .)"
assert_eq "[R2] and the store holds all twenty" "20" "$(zb_rec_list "$T/race.json" | jq length)"

# ── R3 ───────────────────────────────────────────────────────────────────────
_kinds="$(jq -r '.kinds | keys | sort | join(" ")' "$REPO_ROOT/config/records.json")"
assert_eq "[R3] the six kinds" "change design-part finding issue-text requirement test" "$_kinds"
for _k in change design-part finding issue-text requirement test; do
    zb_rec_new_v _id "$S" "$_k" "$(jq -r --arg k "$_k" '.kinds[$k].moves[0].by[0] // "engine" | if . == "raiser" or . == "any" then "intake" else . end' "$REPO_ROOT/config/records.json")" "a $_k"
    assert_eq "[R3] a $_k record takes its kind's prefix" \
        "$(jq -r --arg k "$_k" '.kinds[$k].prefix' "$REPO_ROOT/config/records.json")" "${_id%-*}"
done
_before="$(cat "$S")"
zb_rec_new_v _id "$S" opinion intake "x" 2> "$T/r3.err"; _rc=$?
assert_eq "[R3] an unknown kind is refused" "1" "$_rc"
assert_contains "[R3] saying so" "$(cat "$T/r3.err")" "unknown kind opinion"
zb_rec_new_v _id "$S" requirement intake "" 2> "$T/r3b.err"; _rc=$?
assert_eq "[R3] an empty text is refused" "1" "$_rc"
zb_rec_new_v _id "$S" requirement "" "x" 2> "$T/r3c.err"; _rc=$?
assert_eq "[R3] a record with no author is refused" "1" "$_rc"
assert_eq "[R9] a refused write leaves the store as it was" "$_before" "$(cat "$S")"

# ── R4 ───────────────────────────────────────────────────────────────────────
ZBUILD_STAGE_TRY=2 zb_rec_move "$S" FND-1 closed test; _rc=$?
assert_eq "[R4] the stage that raised a finding closes it" "0" "$_rc"
assert_eq "[R4] its state changes" "closed" "$(_get FND-1 .state)"
assert_eq "[R4] the change joins its history, with the try" '{"state":"closed","by":"test","run":"run-a","try":2}' \
    "$(_get FND-1 '.history[-1] | tojson')"
zb_rec_new_v _id "$S" finding review-lens "a lens finding"
_before="$(cat "$S")"
zb_rec_move "$S" "$_id" closed build 2> "$T/r4.err"; _rc=$?
assert_eq "[R4] another stage may not close it" "1" "$_rc"
assert_contains "[R4] saying who may" "$(cat "$T/r4.err")" "may not move $_id from open to closed"
zb_rec_move "$S" REQ-1 met issue-acceptance 2> "$T/r4b.err"; _rc=$?
assert_eq "[R4] a move the rules do not have is refused (open to met skips covered)" "1" "$_rc"
zb_rec_move "$S" REQ-1 nonsense intake 2> "$T/r4c.err"; _rc=$?
assert_eq "[R4] an unknown state is refused" "1" "$_rc"
zb_rec_move "$S" REQ-99 removed intake 2> "$T/r4d.err"; _rc=$?
assert_eq "[R4] an unknown id is refused" "1" "$_rc"
assert_contains "[R4] saying so" "$(cat "$T/r4d.err")" "no record REQ-99"
assert_eq "[R9] the refused moves left the store as it was" "$_before" "$(cat "$S")"
zb_rec_move "$S" REQ-1 covered test-author; zb_rec_move "$S" REQ-1 met issue-acceptance; _rc=$?
assert_eq "[R4] a move the rules name, by the stage they name, is taken" "0" "$_rc"

# ── R5 ───────────────────────────────────────────────────────────────────────
zb_rec_field "$S" "$_id" severity '"high"' review-lens; _rc=$?
assert_eq "[R5] the raiser sets a finding's severity" "0" "$_rc"
assert_eq "[R5] it is kept" "high" "$(_get "$_id" .fields.severity)"
zb_rec_field "$S" "$_id" score '7' review-lens
assert_eq "[R5] a lens finding's score is a field" "7" "$(_get "$_id" .fields.score)"
zb_rec_field "$S" "$_id" proven 'false' review-lens
zb_rec_field "$S" "$_id" confirm_by '"run x-test.sh on main"' review-lens
assert_eq "[R5] a suspicion: proven no, and what would confirm it" "false|run x-test.sh on main" \
    "$(_get "$_id" '"\(.fields.proven)|\(.fields.confirm_by)"')"
_before="$(cat "$S")"
zb_rec_field "$S" "$_id" colour '"red"' review-lens 2> "$T/r5.err"; _rc=$?
assert_eq "[R5] an unknown field is refused" "1" "$_rc"
zb_rec_field "$S" "$_id" score '"high"' review-lens 2> "$T/r5b.err"; _rc=$?
assert_eq "[R5] a value of the wrong type is refused" "1" "$_rc"
zb_rec_field "$S" "$_id" severity '"low"' build 2> "$T/r5c.err"; _rc=$?
assert_eq "[R5] a stage the field does not name may not set it" "1" "$_rc"
zb_rec_field "$S" "$_id" severity 'not json' review-lens 2> "$T/r5d.err"; _rc=$?
assert_eq "[R5] a value that is not JSON is refused" "1" "$_rc"
assert_eq "[R9] the refused fields left the store as it was" "$_before" "$(cat "$S")"

# ── R6 ───────────────────────────────────────────────────────────────────────
_m="$(zb_rec_message "$S" test-author design "REQ-1 REQ-3" "REQ-3")"; _rc=$?
assert_eq "[R6] a message is made" "0" "$_rc"
assert_eq "[R6] it names who sends it, to whom, what it carries and what its reply owes" \
    '{"from":"test-author","to":"design","carries":["REQ-1","REQ-3"],"owes":["REQ-3"]}' "$(jq -c . <<< "$_m")"
zb_rec_message "$S" test-author design "REQ-1 REQ-77" "" > /dev/null 2> "$T/r6.err"; _rc=$?
assert_eq "[R6] a message carrying an unknown id is refused" "1" "$_rc"
assert_contains "[R6] naming it" "$(cat "$T/r6.err")" "REQ-77"
zb_rec_message "$S" test-author design "REQ-1" "REQ-3" > /dev/null 2> "$T/r6b.err"; _rc=$?
assert_eq "[R6] a reply may owe only what the message carries" "1" "$_rc"
_m2="$(zb_rec_message "$S" engine build "REQ-1 REQ-3 FND-1" "REQ-1 REQ-3 FND-1")"
_reply='{"from":"build","answers":[{"id":"REQ-3","answer":"done"},{"id":"FND-9","answer":"x"}]}'
assert_eq "[R6] the owed ids a reply leaves unanswered are named" "REQ-1 FND-1" "$(zb_rec_unanswered "$_m2" "$_reply")"
assert_eq "[R6] an id the reply answers that it does not owe is named apart" "FND-9" "$(zb_rec_unowed "$_m2" "$_reply")"

# ── R7 ───────────────────────────────────────────────────────────────────────
R="$T/r7.json"; _iss=""; _iss2=""; _ra=""; _rb=""
zb_rec_new_v _iss "$R" issue-text engine "## Goal\nA\n## Limits\nB"
zb_rec_new_v _ra "$R" requirement intake "from the goal" "{\"source\":{\"issue_text\":\"$_iss\",\"part\":\"Goal\"}}"
zb_rec_new_v _rb "$R" requirement intake "from the limits" "{\"source\":{\"issue_text\":\"$_iss\",\"part\":\"Limits\"}}"
assert_eq "[R7] a requirement records the issue part it came from" "$_iss|Limits" "$(zb_rec_get "$R" "$_rb" | jq -r '"\(.fields.source.issue_text)|\(.fields.source.part)"')"
zb_rec_new_v _iss2 "$R" issue-text engine "## Goal\nA\n## Limits\nC"
zb_rec_move "$R" "$_iss" superseded engine
_changed="$(zb_rec_issue_changed "$R" "$_iss2" "Limits")"
assert_eq "[R7] the requirements from the changed part are named" "$_rb" "$_changed"
assert_eq "[R7] and go to rejudge" "rejudge" "$(zb_rec_get "$R" "$_rb" | jq -r .state)"
assert_eq "[R7] one from an unchanged part keeps its state" "open" "$(zb_rec_get "$R" "$_ra" | jq -r .state)"

# ── R8 ───────────────────────────────────────────────────────────────────────
zb_rec_check "$S" > "$T/r8ok.out" 2>&1; _rc=$?
assert_eq "[R8] a store its writers made passes the check" "0" "$_rc"
jq '.records += [{"id":"OPN-1","kind":"opinion","text":"x","by":"x","state":"open","fields":{},"history":[]}]' "$S" > "$T/bad1.json"
zb_rec_check "$T/bad1.json" > "$T/r8a.out" 2>&1; _rc=$?
assert_eq "[R8] a record of an unknown kind fails" "1" "$_rc"
assert_contains "[R8] named" "$(cat "$T/r8a.out")" "OPN-1"
jq '(.records[] | select(.id == "REQ-3") | .state) = "lost"' "$S" > "$T/bad2.json"
zb_rec_check "$T/bad2.json" > "$T/r8b.out" 2>&1; _rc=$?
assert_eq "[R8] a state the kind does not have fails" "1" "$_rc"
assert_contains "[R8] named" "$(cat "$T/r8b.out")" "REQ-3"
jq '.records += [.records[0]]' "$S" > "$T/bad3.json"
zb_rec_check "$T/bad3.json" > "$T/r8c.out" 2>&1; _rc=$?
assert_eq "[R8] a duplicate id fails" "1" "$_rc"
jq '.next.REQ = 2' "$S" > "$T/bad4.json"
zb_rec_check "$T/bad4.json" > "$T/r8d.out" 2>&1; _rc=$?
assert_eq "[R8] an id at or above its counter fails (it could be minted again)" "1" "$_rc"
zb_rec_rules_check > "$T/r8e.out" 2>&1; _rc=$?
assert_eq "[R8] the rules are consistent: every move's states exist, every kind's first state too" "0" "$_rc"
jq '.kinds.test.moves += [{"from":["lost"],"to":"passing","by":["test"]}] | .kinds.change.initial = "begun"' \
    "$REPO_ROOT/config/records.json" > "$T/bad-rules.json"
_o="$(ZBUILD_RECORD_RULES="$T/bad-rules.json" bash -c 'source "$1"; zb_rec_rules_check' _ "$REPO_ROOT/scripts/lib/record-store.sh" 2>&1)"; _rc=$?
assert_eq "[R8] rules whose move names an unknown state fail" "1" "$_rc"
assert_contains "[R8] naming it" "$_o" "test: a move names unknown state lost"
assert_contains "[R8] and a first state that is not one of the kind's" "$_o" "change: first state begun"
assert_eq "[R8] a store that is not JSON fails" "1" "$(printf 'nope' > "$T/bad5.json"; zb_rec_check "$T/bad5.json" > /dev/null 2>&1; echo $?)"

print_test_results
