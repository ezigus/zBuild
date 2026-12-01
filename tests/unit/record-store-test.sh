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
# R10 [change] each kind says who may create its records; `raiser` and `any`
#              are not stages and may not be who writes; with no flock, or a
#              store that is empty or not a store, nothing is written; a
#              store whose counter is missing or behind still mints above
#              its highest id (review on #2675)
# R11 [change] a write runs three programs (flock, jq, mv) however many
#              records it writes: zb_rec_apply writes a batch at once, all or
#              none; the store is kept compact (review on #2675)
# R12 [change] a broken store is told apart from a missing record (rc 2);
#              each write keeps a copy of the store it wrote in <store>.bak,
#              and zb_rec_restore puts it back, keeping the broken one aside
# R13 [change] text of any length is stored as written; fields that are not
#              JSON are refused, said plainly; a refused move names the moves
#              there are from that state
# R14 [change] a change's names (kind, by, text, id, to, field) are text, or
#              it is refused, never read as a broken store; a store file that
#              is null or holds two values is broken; restore refuses a sound
#              store and moves each counter past every id the broken file
#              still shows (review round 2 on #2675)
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
ZBUILD_STAGE_TRY=abc zb_rec_new_v _id "$T/try.json" finding test "a try that is not a number"
assert_eq "[R1] a try that is not a number is kept as 0" "0" "$(zb_rec_get "$T/try.json" FND-1 | jq -r '.history[0].try')"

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
assert_eq "[R2] and its history names that run" "run-b" "$(zb_rec_get "$T/run-b.json" REQ-4 | jq -r '.history[0].run')"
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
_has() { jq -e --arg k "$1" --arg w "$2" --arg x "$3" '.kinds[$k][$w] | if type == "array" then index($x) != null else has($x) end' "$REPO_ROOT/config/records.json" > /dev/null; }
for _st in "requirement covered" "requirement met" "requirement untestable" "requirement removed" "requirement rejudge" \
           "design-part done" "design-part wrong" "design-part not-mine" "change done" "change wrong" "change not-mine" \
           "test held-pass" "finding answered" "finding assumed" "finding confirmed" "finding overturned" "finding closed"; do
    _has ${_st% *} states "${_st#* }" && _ok=yes || _ok=no
    assert_eq "[R3] a ${_st% *} has the state ${_st#* } (issue R3)" "yes" "$_ok"
done
for _fd in "finding severity" "finding score" "finding proven" "finding confirm_by" "finding quote" "finding check" \
           "issue-text verdict" "requirement limit" "requirement tag" "requirement source" "requirement evidence"; do
    _has ${_fd% *} fields "${_fd#* }" && _ok=yes || _ok=no
    assert_eq "[R3] a ${_fd% *} has the field ${_fd#* } (issue R3)" "yes" "$_ok"
done
assert_eq "[R3] issue-check sets an issue text's verdict" '["issue-check"]' "$(jq -c '.kinds."issue-text".fields.verdict.by' "$REPO_ROOT/config/records.json")"
for _k in change design-part finding issue-text requirement test; do
    zb_rec_new_v _id "$S" "$_k" "$(jq -r --arg k "$_k" '.kinds[$k].create[0] | if . == "any" then "test" else . end' "$REPO_ROOT/config/records.json")" "a $_k"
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
assert_contains "[R4] and naming the moves there are" "$(cat "$T/r4.err")" "moves from open: answered (any), assumed (any), closed (raiser)"
zb_rec_move "$S" REQ-1 met issue-acceptance 2> "$T/r4b.err"; _rc=$?
assert_eq "[R4] a move the rules do not have is refused (open to met skips covered)" "1" "$_rc"
assert_contains "[R4] saying there is no such move" "$(cat "$T/r4b.err")" "no move for REQ-1 from open to met"
zb_rec_move "$S" REQ-1 nonsense intake 2> "$T/r4c.err"; _rc=$?
assert_eq "[R4] an unknown state is refused" "1" "$_rc"
assert_contains "[R4] saying the kind has no such state" "$(cat "$T/r4c.err")" "a requirement has no state nonsense"
zb_rec_move "$S" REQ-99 removed intake 2> "$T/r4d.err"; _rc=$?
assert_eq "[R4] an unknown id is refused" "1" "$_rc"
assert_contains "[R4] saying so" "$(cat "$T/r4d.err")" "no record REQ-99"
assert_eq "[R9] the refused moves left the store as it was" "$_before" "$(cat "$S")"
zb_rec_move "$S" REQ-1 covered test-author; zb_rec_move "$S" REQ-1 met issue-acceptance; _rc=$?
assert_eq "[R4] a move the rules name, by the stage they name, is taken" "0" "$_rc"
_fa=""; _ru=""; _dp=""
zb_rec_new_v _fa "$S" finding test "a finding any stage may answer"
zb_rec_move "$S" "$_fa" answered build; _rc=$?
assert_eq "[R4] any stage answers a finding (a move naming any)" "0" "$_rc"
zb_rec_field "$S" "$_fa" answer '"fixed in x.sh"' build; _rc=$?
assert_eq "[R4] and sets its answer" "0" "$_rc"
zb_rec_new_v _ru "$S" requirement intake "made untestable, then testable again"
zb_rec_move "$S" "$_ru" untestable test-author; zb_rec_move "$S" "$_ru" covered test-author; _rc=$?
assert_eq "[R4] an untestable requirement can be covered again" "0" "$_rc"
zb_rec_move "$S" "$_ru" open test-author; _rc=$?
assert_eq "[R4] a covered requirement goes back to open when its test goes" "0" "$_rc"
zb_rec_new_v _dp "$S" design-part design "a step build has done"
zb_rec_move "$S" "$_dp" "done" build; _rc=$?
assert_eq "[R4] build marks a design part done" "0" "$_rc"
zb_rec_move "$S" "$_dp" wrong test-author; _rc=$?
assert_eq "[R4] test-author says a done design part is wrong (its test must change)" "0" "$_rc"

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
assert_contains "[R5] saying the kind has no such field" "$(cat "$T/r5.err")" "a finding has no field colour"
zb_rec_field "$S" "$_id" score '"high"' review-lens 2> "$T/r5b.err"; _rc=$?
assert_eq "[R5] a value of the wrong type is refused" "1" "$_rc"
zb_rec_field "$S" "$_id" severity '"low"' build 2> "$T/r5c.err"; _rc=$?
assert_eq "[R5] a stage the field does not name may not set it" "1" "$_rc"
zb_rec_field "$S" "$_id" severity 'not json' review-lens 2> "$T/r5d.err"; _rc=$?
assert_eq "[R5] a value that is not JSON is refused" "1" "$_rc"
assert_contains "[R5] saying so" "$(cat "$T/r5d.err")" "the value of severity is not JSON"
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
for _bad in '{"answers":["FND-1"]}' '[]' 'not json' '{"answers":[{"id":"REQ-3"},"x"]}'; do
    _u="$(zb_rec_unanswered "$_m2" "$_bad" 2> "$T/r6c.err")"; _rc=$?
    assert_eq "[R6] a reply it cannot read ($_bad) fails" "1" "$_rc"
    assert_eq "[R6] …leaving every owed id unanswered" "REQ-1 REQ-3 FND-1" "$_u"
done
zb_rec_unowed "$_m2" 'not json' > /dev/null 2>&1; _rc=$?
assert_eq "[R6] the unowed check fails on a reply it cannot read too" "1" "$_rc"
assert_eq "[R6] ids split the same on a newline as on a space" '["REQ-1","REQ-3"]' \
    "$(zb_rec_message "$S" engine build $'REQ-1\nREQ-3' "REQ-3" | jq -c .carries)"
mkdir -p "$T/globdir" && : > "$T/globdir/FND-1"
( cd "$T/globdir" || exit 1; zb_rec_message "$S" engine build 'FND-?' '' > /dev/null 2>&1 ); _rc=$?
assert_eq "[R6] an id is taken as written, never as a file pattern" "1" "$_rc"

# ── R7 ───────────────────────────────────────────────────────────────────────
R="$T/r7.json"; _iss=""; _iss2=""; _ra=""; _rb=""; _cm=""; _rc2=""; _rx=""
zb_rec_new_v _iss "$R" issue-text engine "## Goal\nA\n## Limits\nB"
zb_rec_new_v _ra "$R" requirement intake "from the goal" "{\"source\":{\"issue_text\":\"$_iss\",\"part\":\"Goal\"}}"
zb_rec_new_v _rb "$R" requirement intake "from the limits" "{\"source\":{\"issue_text\":\"$_iss\",\"part\":\"Limits\"}}"
assert_eq "[R7] a requirement records the issue part it came from" "$_iss|Limits" "$(zb_rec_get "$R" "$_rb" | jq -r '"\(.fields.source.issue_text)|\(.fields.source.part)"')"
zb_rec_new_v _iss2 "$R" issue-text engine "## Goal\nA\n## Limits\nC"
zb_rec_move "$R" "$_iss" superseded engine; _rc=$?
assert_eq "[R7] the old text is superseded" "0" "$_rc"
zb_rec_new_v _cm "$R" issue-text engine "a comment"
zb_rec_new_v _rc2 "$R" requirement intake "from a comment's Limits" "{\"source\":{\"issue_text\":\"$_cm\",\"part\":\"Limits\"}}"
zb_rec_new_v _rx "$R" requirement intake "removed earlier" "{\"source\":{\"issue_text\":\"$_iss\",\"part\":\"Limits\"}}"
zb_rec_move "$R" "$_rx" removed intake
assert_eq "[R7] with no changed parts nothing moves" "" "$(zb_rec_issue_changed "$R" "$_iss" "$_iss2")"
zb_rec_issue_changed "$R" ISS-99 "$_iss2" Limits > /dev/null 2> "$T/r7.err"; _rc=$?
assert_eq "[R7] an unknown issue text is refused" "1" "$_rc"
_changed="$(zb_rec_issue_changed "$R" "$_iss" "$_iss2" "Limits")"
assert_eq "[R7] the requirements from the changed part are named" "$_rb" "$_changed"
assert_eq "[R7] and go to rejudge" "rejudge" "$(zb_rec_get "$R" "$_rb" | jq -r .state)"
assert_eq "[R7] one from an unchanged part keeps its state" "open" "$(zb_rec_get "$R" "$_ra" | jq -r .state)"
assert_eq "[R7] the move is the engine's, in its history" "engine" "$(zb_rec_get "$R" "$_rb" | jq -r '.history[-1].by')"
assert_eq "[R7] one from the same part of another text keeps its state" "open" "$(zb_rec_get "$R" "$_rc2" | jq -r .state)"
assert_eq "[R7] a removed one stays removed" "removed" "$(zb_rec_get "$R" "$_rx" | jq -r .state)"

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
jq '.next.REQ = ([.records[] | select(.kind == "requirement") | .id | split("-")[1] | tonumber] | max)' "$S" > "$T/bad4.json"
zb_rec_check "$T/bad4.json" > "$T/r8d.out" 2>&1; _rc=$?
assert_eq "[R8] an id at its counter fails (it could be minted again)" "1" "$_rc"
assert_contains "[R8] named" "$(cat "$T/r8d.out")" "at or above its counter"
jq '(.records[] | select(.id == "REQ-3") | .id) = "DES-1"' "$S" > "$T/bad6.json"
zb_rec_check "$T/bad6.json" > "$T/r8f.out" 2>&1; _rc=$?
assert_contains "[R8] an id that is not its kind's fails, named" "$(cat "$T/r8f.out")" "DES-1: not a requirement id"
jq '(.records[] | select(.id == "REQ-3") | .fields.colour) = "red"' "$S" > "$T/bad7.json"
zb_rec_check "$T/bad7.json" > "$T/r8g.out" 2>&1
assert_contains "[R8] a field the kind does not have fails, named" "$(cat "$T/r8g.out")" "REQ-3: a requirement has no field colour"
zb_rec_rules_check > "$T/r8e.out" 2>&1; _rc=$?
assert_eq "[R8] the rules are consistent: every move's states exist, every kind's first state too" "0" "$_rc"
jq '.kinds.test.moves += [{"from":["lost"],"to":"passing","by":["test"]}] | .kinds.change.initial = "begun"
    | .kinds.change.prefix = "REQ" | .kinds.test.moves[0].by = [] | .kinds.finding.fields.score.type = "decimal"' \
    "$REPO_ROOT/config/records.json" > "$T/bad-rules.json"
_o="$(ZBUILD_RECORD_RULES="$T/bad-rules.json" bash -c 'source "$1"; zb_rec_rules_check' _ "$REPO_ROOT/scripts/lib/record-store.sh" 2>&1)"; _rc=$?
assert_eq "[R8] rules whose move names an unknown state fail" "1" "$_rc"
assert_contains "[R8] naming it" "$_o" "test: a move names unknown state lost"
assert_contains "[R8] and a first state that is not one of the kind's" "$_o" "change: first state begun"
assert_contains "[R8] and a prefix two kinds share" "$_o" "prefix REQ used twice"
assert_contains "[R8] and a move that names no one" "$_o" "test: a move to passing names no one"
assert_contains "[R8] and a field type that is not JSON's" "$_o" "finding: field score needs a JSON type"
_o="$(jq '.kinds.test.create = [] | .kinds.test.fields.file.by = []' "$REPO_ROOT/config/records.json" > "$T/bad-rules2.json"
      ZBUILD_RECORD_RULES="$T/bad-rules2.json" bash -c 'source "$1"; zb_rec_rules_check' _ "$REPO_ROOT/scripts/lib/record-store.sh" 2>&1)"
assert_contains "[R8] and a kind naming no one who may create it" "$_o" "test: names no one who may create it"
assert_contains "[R8] and a field naming no one who may set it" "$_o" "test: field file needs a JSON type and who may set it"
assert_eq "[R8] a store that is not JSON fails" "1" "$(printf 'nope' > "$T/bad5.json"; zb_rec_check "$T/bad5.json" > /dev/null 2>&1; echo $?)"

# ── R10 ──────────────────────────────────────────────────────────────────────
_before="$(cat "$S")"
zb_rec_new_v _id "$S" issue-text review-lens "a fake issue body" 2> "$T/r10a.err"; _rc=$?
assert_eq "[R10] only those its kind names create a record (a lens may not write issue text)" "1" "$_rc"
assert_contains "[R10] saying so" "$(cat "$T/r10a.err")" "review-lens may not create a issue-text"
zb_rec_new_v _id "$S" requirement review-lens "x" 2> /dev/null; _rc=$?
assert_eq "[R10] nor a lens a requirement" "1" "$_rc"
zb_rec_move "$S" "$_fa" closed raiser 2> "$T/r10b.err"; _rc=$?
assert_eq "[R10] raiser is not a stage: it may not be who moves" "1" "$_rc"
zb_rec_field "$S" "$_fa" severity '"low"' any 2> /dev/null; _rc=$?
assert_eq "[R10] nor any" "1" "$_rc"
_fo=""; zb_rec_new_v _fo "$S" finding test "an open finding any stage may answer"
_before="$(cat "$S")"
zb_rec_move "$S" "$_fo" answered any 2> "$T/r10e.err"; _rc=$?
assert_eq "[R10] any may not be who moves, even a move any stage may make" "1" "$_rc"
assert_contains "[R10] saying any is not a stage" "$(cat "$T/r10e.err")" "any is not a stage"
zb_rec_new_v _id "$S" finding any "written by any" 2> /dev/null; _rc=$?
assert_eq "[R10] nor create, though any stage may create a finding" "1" "$_rc"
assert_eq "[R9] the refused writes left the store as it was" "$_before" "$(cat "$S")"
jq 'del(.next)' "$S" > "$T/nonext.json"
zb_rec_new_v _id "$T/nonext.json" finding test "a store with no counter"
_hi="$(jq -r '[.records[] | select(.kind == "finding") | .id | split("-")[1] | tonumber] | max' "$S")"
assert_eq "[R10] a store with no counter mints above its highest id" "FND-$((_hi + 1))" "$_id"
jq '.next.REQ = 1' "$S" > "$T/behind.json"
zb_rec_new_v _id "$T/behind.json" requirement intake "a store whose counter is behind"
assert_eq "[R10] a counter behind the store's ids is not believed" "yes" \
    "$([[ "$(zb_rec_get "$T/behind.json" "$_id" | jq -r .text)" == "a store whose counter is behind" ]] && \
       (( $(jq '[.records[] | select(.id == "'"$_id"'")] | length' "$T/behind.json") == 1 )) && echo yes || echo no)"
: > "$T/empty.json"
zb_rec_new_v _id "$T/empty.json" finding test "into an empty file" 2> "$T/r10c.err"; _rc=$?
assert_contains "[R10] saying the store is empty" "$(cat "$T/r10c.err")" "it is empty"
assert_contains "[R10] and that no earlier store is kept" "$(cat "$T/r10c.err")" "no earlier store is kept"
assert_eq "[R10] the empty file is left empty" "no" "$([[ -s "$T/empty.json" ]] && echo yes || echo no)"
_rl=0; zb_rec_list "$T/empty.json" > /dev/null 2>&1 || _rl=$?
assert_eq "[R12] an empty store file lists as broken" "2" "$_rl"
assert_eq "[R10] an empty store file is refused, never started again" "1" "$_rc"
printf '{"x":1}' > "$T/notstore.json"
zb_rec_new_v _id "$T/notstore.json" finding test "x" 2> /dev/null; _rc=$?
assert_eq "[R10] a file that is not a store is refused" "1" "$_rc"
assert_eq "[R10] and left as it was" '{"x":1}' "$(cat "$T/notstore.json")"
zb_rec_new_v _id "$S" finding test "fields that are not an object" '["x"]' 2> /dev/null; _rc=$?
assert_eq "[R10] fields that are not an object are refused" "1" "$_rc"
mkdir -p "$T/noflock-bin"
for _b in jq mkdir mv rm cat bash dirname; do _w="$(command -v "$_b")" && ln -sf "$_w" "$T/noflock-bin/$_b"; done
# shellcheck disable=SC2123  # a PATH with no flock on purpose
( PATH="$T/noflock-bin"; zb_rec_new_v _x "$T/noflock.json" finding test "with no flock" ) 2> "$T/r10d.err"; _rc=$?
assert_eq "[R10] with no flock nothing is written" "1" "$_rc"
assert_contains "[R10] saying flock is required" "$(cat "$T/r10d.err")" "flock is required"
assert_eq "[R10] and no store appears" "no" "$([[ -s "$T/noflock.json" ]] && echo yes || echo no)"
( cd "$T" || exit 1; zb_rec_new_v _x rel.json finding test "a store named without a folder" ); _rc=$?
assert_eq "[R10] a store named without a folder is the working folder's file" "0|yes" "$_rc|$([[ -f "$T/rel.json" ]] && echo yes || echo no)"
assert_eq "[R5] list takes a kind" "requirement" "$(zb_rec_list "$S" requirement | jq -r '[.[].kind] | unique | join(" ")')"
assert_eq "[R5] and a state" "removed" "$(zb_rec_list "$S" requirement removed | jq -r '[.[].state] | unique | join(" ")')"

# ── R11 ──────────────────────────────────────────────────────────────────────
_shim="$T/shim"; mkdir -p "$_shim"; : > "$T/execs.log"
for _b in jq flock mv; do
    _w="$(command -v "$_b")" || continue
    printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$T/execs.log" "$_w" > "$_shim/$_b"
    chmod +x "$_shim/$_b"
done
_count_execs() { : > "$T/execs.log"; ( PATH="$_shim"; "$@" ) > /dev/null 2>&1; _c=0; while IFS= read -r _; do _c=$((_c + 1)); done < "$T/execs.log"; printf '%s' "$_c"; }
_X="$T/r11.json"; zb_rec_new_v _id "$_X" finding test "first"
assert_eq "[R11] a new record is three programs: flock, jq, mv" "3" "$(_count_execs zb_rec_new_v _id "$_X" finding test "second")"
assert_eq "[R11] and with only those three to run, it keeps its .bak whole" "$(cat "$_X")" "$(cat "$_X.bak")"
assert_eq "[R11] a move is three" "3" "$(_count_execs zb_rec_move "$_X" FND-1 answered build)"
assert_eq "[R11] a field is three" "3" "$(_count_execs zb_rec_field "$_X" FND-1 answer '"done"' build)"
_ops="$(jq -cn '[range(25) | {op: "new", kind: "finding", by: "test", text: "batch \(.)"}]
    + [{op: "move", id: "FND-2", to: "answered", by: "build"}, {op: "field", id: "FND-2", field: "answer", value: "x.sh", by: "build"}]')"
assert_eq "[R11] twenty-seven changes in one batch are three programs too" "3" "$(_count_execs zb_rec_apply "$_X" "$_ops")"
_out="$(zb_rec_apply "$_X" '[{"op":"new","kind":"finding","by":"test","text":"a"},{"op":"move","id":"FND-1","to":"closed","by":"test"}]')"; _rc=$?
assert_eq "[R11] a batch prints the id of each change, one a line, in order" "0|FND-28|FND-1" "$_rc|${_out//$'\n'/|}"
assert_eq "[R11] and every change landed" "closed|25|answered|x.sh" \
    "$(jq -r '[.records[] | select(.id == "FND-1")][0].state as $a | [.records[] | select(.text | startswith("batch"))] as $b
        | [.records[] | select(.id == "FND-2")][0] as $c | "\($a)|\($b | length)|\($c.state)|\($c.fields.answer)"' "$_X")"
_before="$(cat "$_X")"
zb_rec_apply "$_X" '[{"op":"new","kind":"finding","by":"test","text":"ok"},{"op":"move","id":"FND-2","to":"closed","by":"lens"},{"op":"new","kind":"nope","by":"test","text":"x"}]' 2> "$T/r11.err"; _rc=$?
assert_eq "[R11] a batch with a refused change writes none of it" "1|yes" "$_rc|$([[ "$(cat "$_X")" == "$_before" ]] && echo yes || echo no)"
assert_contains "[R11] naming the change refused, counted from 1" "$(cat "$T/r11.err")" "change 2: lens may not move FND-2 from answered to closed"
zb_rec_apply "$_X" 'not json' 2> "$T/r11b.err"; _rc=$?
assert_eq "[R11] changes that are not JSON are refused" "1" "$_rc"
assert_contains "[R11] saying so" "$(cat "$T/r11b.err")" "the changes are not a JSON list"
zb_rec_apply "$_X" '{"op":"new"}' 2> /dev/null; _rc=$?
assert_eq "[R11] nor a JSON value that is not a list" "1" "$_rc"
zb_rec_apply "$_X" '{"op":"new"}' 2> "$T/r11d.err"
assert_contains "[R11] …said as such, never as a broken store" "$(cat "$T/r11d.err")" "the changes are not a JSON list"
zb_rec_apply "$_X" '[1]' 2> "$T/r11e.err"
assert_contains "[R11] a change that is not an object is refused, named" "$(cat "$T/r11e.err")" "change 1: not a change"
_bak="$(cat "$_X.bak")"
assert_eq "[R12] a refused write leaves .bak as it was" "$(cat "$_X")" "$_bak"
_out="$(zb_rec_apply "$_X" '[{"op":"new","kind":"requirement","by":"intake","text":"r","fields":{"limit":true,"tag":"code"}},
    {"op":"field","id":"REQ-1","field":"limit","value":false,"by":"intake"}]')"
assert_eq "[R11] a batch new keeps its fields, and a batch field sets false" '{"limit":false,"tag":"code"}' \
    "$(zb_rec_get "$_X" REQ-1 | jq -c .fields)"
zb_rec_apply "$_X" '[{"op":"burn","id":"FND-1"}]' 2> "$T/r11c.err"; _rc=$?
assert_contains "[R11] an unknown change is refused, named" "$(cat "$T/r11c.err")" "change 1: no change burn"
_lines=0; while IFS= read -r _; do _lines=$((_lines + 1)); done < "$_X"
assert_eq "[R11] the store is kept compact, on one line" "1" "$_lines"

# ── R12 ──────────────────────────────────────────────────────────────────────
_B="$T/r12.json"; zb_rec_new_v _id "$_B" finding test "kept"
zb_rec_new_v _id "$_B" finding test "next"
_prev="$(cat "$_B")"
assert_eq "[R12] each write keeps a copy of the store it wrote in .bak" "$_prev" "$(cat "$_B.bak")"
printf '{"schema":1,"rec' > "$_B"
zb_rec_get "$_B" FND-1 2> "$T/r12a.err"; _rc=$?
assert_eq "[R12] reading a broken store is rc 2, not a missing record" "2" "$_rc"
assert_contains "[R12] saying the store is broken" "$(cat "$T/r12a.err")" "$_B is not a record store"
zb_rec_list "$_B" > /dev/null 2>&1; _rc=$?
assert_eq "[R12] listing it is rc 2, not an empty list" "2" "$_rc"
zb_rec_message "$_B" engine build FND-1 FND-1 > /dev/null 2>&1; _rc=$?
assert_eq "[R12] a message over it is rc 2, not an unknown record" "2" "$_rc"
printf '{"schema":1,"records":{}}' > "$T/r12b.json"
zb_rec_list "$T/r12b.json" > /dev/null 2>&1; _rc=$?
assert_eq "[R12] a store whose records are not a list is broken too" "2" "$_rc"
zb_rec_get "$S" FND-999 > /dev/null 2>&1; _rc=$?
assert_eq "[R12] a missing record in a sound store is rc 1" "1" "$_rc"
zb_rec_new_v _id "$_B" finding test "onto a broken store" 2> "$T/r12c.err"; _rc=$?
assert_eq "[R12] writing to a broken store is refused" "1" "$_rc"
assert_contains "[R12] naming the store it replaced" "$(cat "$T/r12c.err")" "$_B.bak"
_broken="$(cat "$_B")"
zb_rec_restore "$_B"; _rc=$?
assert_eq "[R12] restore puts the kept store back" "0|$_prev" "$_rc|$(cat "$_B")"
assert_eq "[R12] keeping the broken one aside" "$_broken" "$(cat "$_B.bad")"
zb_rec_new_v _id "$_B" finding test "after the restore"
assert_eq "[R12] and the store is written again, past every id it had" "FND-3" "$_id"
printf 'not a store' > "$T/r12d.json"; printf 'nor this' > "$T/r12d.json.bak"
zb_rec_restore "$T/r12d.json" 2> /dev/null; _rc=$?
assert_eq "[R12] a kept store that is broken too is not put back" "1|not a store" "$_rc|$(cat "$T/r12d.json")"

# ── R13 ──────────────────────────────────────────────────────────────────────
_big="é"; while (( ${#_big} < 600000 )); do _big+="$_big"; done; _big="${_big:0:600000}"
zb_rec_new_v _id "$T/r13.json" issue-text engine "$_big"; _rc=$?
assert_eq "[R13] a text past the one-argument limit (1.2 MB) is stored" "0|600000" \
    "$_rc|$(zb_rec_get "$T/r13.json" "$_id" | jq -r '.text | length')"
zb_rec_new_v _id "$T/r13.json" finding test $'ends in a newline\n'
assert_eq "[R13] a text is stored as written, its last newline too" '"ends in a newline\n"' \
    "$(zb_rec_get "$T/r13.json" "$_id" | jq -c .text)"
zb_rec_new_v _id "$T/r13.json" requirement intake "x" '{"limit": tru}' 2> "$T/r13.err"; _rc=$?
assert_eq "[R13] fields that are not JSON are refused" "1" "$_rc"
assert_contains "[R13] said plainly" "$(cat "$T/r13.err")" "the fields are not JSON"
zb_rec_new_v _id "$T/r13.json" requirement intake "from open"
zb_rec_move "$T/r13.json" "$_id" met issue-acceptance 2> "$T/r13b.err"
assert_contains "[R13] a refused move names the moves there are" "$(cat "$T/r13b.err")" \
    "moves from open: covered (test-author), untestable (test-author, design), removed (intake), rejudge (engine)"

# ── R14 ──────────────────────────────────────────────────────────────────────
_Q="$T/r14.json"; zb_rec_new_v _id "$_Q" finding lens-a "raised by lens-a"
zb_rec_new_v _id "$_Q" requirement intake "a requirement" '{"source":{"issue_text":"ISS-1","part":"Goal"}}'
_before="$(cat "$_Q")"
for _op in '{"op":"move","id":"FND-1","to":"closed","by":["raiser"]}' \
           '{"op":"field","id":"REQ-1","field":"source","value":{"part":"Z"},"by":["raiser"]}' \
           '{"op":"new","kind":"finding","by":"test","text":["not","text"]}' \
           '{"op":"new","kind":["finding"],"by":"test","text":"x"}' \
           '{"op":"field","id":"REQ-1","field":["source"],"value":1,"by":"intake"}' \
           '{"op":"move","id":["FND-1"],"to":"closed","by":"lens-a"}'; do
    zb_rec_apply "$_Q" "[$_op]" > /dev/null 2> "$T/r14.err"; _rc=$?
    assert_eq "[R14] a change whose names are not text is refused: $_op" "1" "$_rc"
    assert_contains "[R14] …said as a refused change, not a broken store" "$(cat "$T/r14.err")" "change 1:"
done
assert_eq "[R14] and none of them landed" "$_before" "$(cat "$_Q")"
_N="$T/r14n.json"; zb_rec_new_v _id "$_N" finding test "one"; zb_rec_new_v _id "$_N" finding test "two"
printf 'null\n' > "$_N"
zb_rec_new_v _id "$_N" finding test "onto null" 2> "$T/r14n.err"; _rc=$?
assert_eq "[R14] a store file holding null is broken, never started again" "1|" "$_rc|$_id"
assert_contains "[R14] said so" "$(cat "$T/r14n.err")" "is not a record store"
_D="$T/r14d.json"; zb_rec_new_v _id "$_D" finding test "one"
_one="$(cat "$_D")"; printf '%s\n%s\n' "$_one" "$_one" > "$_D"
zb_rec_check "$_D" > /dev/null 2>&1; _rc=$?
assert_eq "[R14] a store holding two values fails the check" "1" "$_rc"
zb_rec_new_v _id "$_D" finding test "onto two values" 2> /dev/null; _rc=$?
assert_eq "[R14] and is not written to" "1" "$_rc"
zb_rec_list "$_D" > /dev/null 2>&1; _rc=$?
assert_eq "[R14] and lists as broken" "2" "$_rc"
_H="$T/r14h.json"; zb_rec_new_v _id "$_H" finding test "one"; zb_rec_new_v _id "$_H" finding test "two"
_sound="$(cat "$_H")"
zb_rec_restore "$_H" 2> "$T/r14h.err"; _rc=$?
assert_eq "[R14] restore refuses a sound store" "1|$_sound" "$_rc|$(cat "$_H")"
assert_contains "[R14] saying there is nothing to restore" "$(cat "$T/r14h.err")" "is sound: nothing to put back"
printf '%s' "${_sound:0:${#_sound}-20}" > "$_H"
zb_rec_restore "$_H"; _rc=$?
zb_rec_new_v _id "$_H" finding test "after the restore"
assert_eq "[R14] after a restore no id the broken file shows is minted again" "0|FND-3" "$_rc|$_id"
printf '1 {"schema":1,"next":{},"records":[]}' > "$_H.bak"; printf 'broken' > "$_H"
zb_rec_restore "$_H" 2> /dev/null; _rc=$?
assert_eq "[R14] a kept store holding two values is not put back" "1|broken" "$_rc|$(cat "$_H")"

print_test_results
