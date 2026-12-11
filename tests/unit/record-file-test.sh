#!/usr/bin/env bash
# tests/unit/record-file-test.sh — each stage keeps its own records, by the
# engine's standards (#2675, #2677, ADR-077 §1–§5).
#
# Why: one store every stage wrote made the engine's rules a list of stages,
# and one file a monolith (decided with the user, #2677). A stage's records
# are its own file, which only it writes; other stages answer in theirs. The
# files here are made by the library's own writers, never by hand, except
# where a case is about a file the library did not write.
#
# F1 [change] a record holds its id, kind, text, raiser, state, fields and its
#             history (state, by, run, try)
# F2b [change] a raiser may give the number of a new id: exactly the next one,
#              one more than the highest its code ever had (#2678)
# F2 [change] an id is the stage's prefix, a code and a number: each code
#             counts on its own, a removed id is never given again, a counter
#             missing or behind is not believed, 15 digits and no more; a code
#             of another prefix than the file's, or not of the form, is refused
# F3 [change] a file holds one stage's records: a write by another is refused
# F4 [change] the raiser moves, notes and sets fields by its kind's rules; a
#             refused change is named, lists the moves there are, and leaves
#             the file as it was
# F5 [change] an answer to another stage's record, made from the message that
#             carried it: one of its kind's words, the state seen, the record it
#             answered (raised when, its text) and the text kept, with run and
#             try; an answer to one's own record, to a record not carried, a word
#             the kind lacks, or a message zb_rec_message did not make is refused
# F6 [change] a batch is all or none, naming the change refused; a write is one
#             jq and one mv (mkdir once for a new folder); text of any length
#             and markdown are stored as written
# F7 [change] a file that cannot be used (a link among them) is rc 2 to read
#             and to write; a write the disk or the setup refuses is rc 3,
#             naming zb_rec_check and the saved copy, never started again; an
#             empty file is such a file; zb_rec_check names each fault
# F8 [change] (#2678) the file says when what it asks last changed ("asked":
#             the stamp of that write): a record's words, state or fields; never
#             an answer, a finding, or a note that leaves the words as they were
# F9 [change] (#2550, #2678) a new record given the highest number its code
#             has taken elsewhere ("taken": the repository's test tags) is
#             numbered past it, and its counter goes on from there
# F10 [change] (audit D5/F22, 2026-12-10) a finding holds one entry per kind
#             that must change: its kind (one of the rules'), the records it
#             is about (their ids, never none) and its own text, nothing more;
#             a finding has no about of its own; a file holding a bad entry
#             fails zb_rec_check, named
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

print_test_header "each stage keeps its own records (#2677, ADR-077)"
setup_test_env "record-file"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
F="$T/records-test.json"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_get() { zb_rec_get "$1" "$2" | jq -r "$3"; }   # <file> <id> <jq filter>
_yes() { "$@" && echo yes || echo no; }

# ── F1 ───────────────────────────────────────────────────────────────────────
_id=""; zb_rec_new_v _id "$F" test finding TELOCK "the lock is not released"
assert_eq "[F1] a new record's id is the code and its first number" "TELOCK-1" "$_id"
assert_eq "[F1] it holds its kind, text, raiser, first state and fields" \
    "finding|the lock is not released|test|open|{}" "$(_get "$F" TELOCK-1 '"\(.kind)|\(.text)|\(.by)|\(.state)|\(.fields | tojson)"')"
assert_eq "[F1] it is stamped once, when made" "string" "$(_get "$F" TELOCK-1 '.born | type')"
assert_eq "[F1] its history starts with its first state, by, run and try" \
    '[{"state":"open","by":"test","run":"run-a","try":1}]' "$(_get "$F" TELOCK-1 '.history | map(del(.stamp)) | tojson')"
assert_eq "[F1] the file names its stage and holds no answers yet" "2|test|[]" "$(jq -r '"\(.schema)|\(.by)|\(.answers | tojson)"' "$F")"
ZBUILD_STAGE_TRY=x zb_rec_new_v _id "$F" test finding TELOCK "a try that is not a number"
assert_eq "[F1] a try that is not a number is kept as 0" "0" "$(_get "$F" TELOCK-2 '.history[0].try')"
assert_eq "[F1] no two records share a stamp; its making's history entry carries its stamp" "yes|yes" \
    "$(_yes test "$(_get "$F" TELOCK-1 .born)" != "$(_get "$F" TELOCK-2 .born)")|$(_yes test "$(_get "$F" TELOCK-1 '.history[0].stamp')" == "$(_get "$F" TELOCK-1 .born)")"
_BS="$T/records-batch.json"; zb_rec_apply "$_BS" test '[{"op":"new","kind":"finding","code":"TEBATC","text":"a"},{"op":"new","kind":"finding","code":"TEBATC","text":"b"}]' > /dev/null
assert_eq "[F1] two records made in one batch do not share a stamp" "2" "$(jq '[.records[].born] | unique | length' "$_BS")"
zb_rec_new_v _id "$F" test finding TEFAST "slow" '{"severity": "high", "score": 3}'
assert_eq "[F1] fields given with a new record are kept, typed" "high|3" "$(_get "$F" TEFAST-1 '"\(.fields.severity)|\(.fields.score)"')"

# ── F2 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _id "$F" test finding TELOCK "third"
assert_eq "[F2] the next number of the same code" "TELOCK-3" "$_id"
assert_eq "[F2] another code counts on its own" "TEFAST-1" "$(_get "$F" TEFAST-1 .id)"
zb_rec_new_v _id "$F" test test TEFILE "a test record of the same stage" '{"file": "tests/x-test.sh"}'
assert_eq "[F2] the kind is named, never read from the id" "TEFILE-1|test" "$_id|$(_get "$F" TEFILE-1 .kind)"
zb_rec_move "$F" test TEFILE-1 removed
zb_rec_new_v _id "$F" test test TEFILE "after a removal"
assert_eq "[F2] a removed record's id is never given again" "TEFILE-2" "$_id"
jq -c '.next = {}' "$F" > "$F.x" && mv "$F.x" "$F"
zb_rec_new_v _id "$F" test finding TELOCK "counter gone"
assert_eq "[F2] a missing counter is not believed: the next id is above the file's" "TELOCK-4" "$_id"
# F2b: a raiser that numbers its own ids gives the number (#2678): exactly the
# next one — one more than the highest that code ever had; any other is refused,
# naming the one to give.
_GN="$T/records-given.json"
_new() { zb_rec_apply "$_GN" test "$(jq -nc --argjson n "$1" '[{op: "new", kind: "finding", code: "TEGIVN", num: $n, text: "given"}]')"; }
assert_eq "[F2b] the next number is taken (1 on a new code)" "TEGIVN-1" "$(_new 1)"
_rc=0; _err="$(_new 3 2>&1)" || _rc=$?
assert_eq "[F2b] a number past the next (a gap) is refused, naming the next" "1|yes" "$_rc|$([[ "$_err" == *"give TEGIVN-2"* ]] && echo yes)"
_rc=0; _new 1 >/dev/null 2>&1 || _rc=$?
assert_eq "[F2b] a number given before is refused" "1" "$_rc"
assert_eq "[F2b] then the next is taken" "TEGIVN-2" "$(_new 2)"
assert_eq "[F2b] two given in one write, each the next" "TEGIVN-3 TEGIVN-4" \
    "$(zb_rec_apply "$_GN" test '[{"op":"new","kind":"finding","code":"TEGIVN","num":3,"text":"a"},{"op":"new","kind":"finding","code":"TEGIVN","num":4,"text":"b"}]' | tr '\n' ' ' | sed 's/ $//')"
_rc=0; zb_rec_apply "$_GN" test '[{"op":"new","kind":"finding","code":"TEGIVN","num":5,"text":"a"},{"op":"new","kind":"finding","code":"TEGIVN","num":7,"text":"b"}]' >/dev/null 2>&1 || _rc=$?
assert_eq "[F2b] ...a gap inside one write is refused, nothing written" "1|4" "$_rc|$(jq '.records | length' "$_GN")"
assert_eq "[F2b] a record the file numbers goes on from a given one" "TEGIVN-5" "$(zb_rec_apply "$_GN" test '[{"op":"new","kind":"finding","code":"TEGIVN","text":"next"}]')"
for _bad in '"6"' 6.0 6.5 1000000000000000; do
    _rc=0; _err="$(zb_rec_apply "$_GN" test "[{\"op\":\"new\",\"kind\":\"finding\",\"code\":\"TEGIVN\",\"num\":$_bad,\"text\":\"x\"}]" 2>&1)" || _rc=$?
    assert_eq "[F2b] a number not written as the next (${_bad}) is refused, naming the next" "1|yes" "$_rc|$([[ "$_err" == *"give TEGIVN-6"* ]] && echo yes)"
done
_B15="$T/records-given-15.json"; zb_rec_apply "$_B15" test '[{"op":"new","kind":"finding","code":"TEBIGN","text":"first"}]' >/dev/null
jq -c '.next.TEBIGN = 999999999999999' "$_B15" > "$_B15.x" && mv "$_B15.x" "$_B15"
assert_eq "[F2b] 15 digits, when it is the next, is taken" "TEBIGN-999999999999999" \
    "$(zb_rec_apply "$_B15" test '[{"op":"new","kind":"finding","code":"TEBIGN","num":999999999999999,"text":"fifteen digits"}]')"
jq -c '.next.TELOCK = 2' "$F" > "$F.x" && mv "$F.x" "$F"
zb_rec_new_v _id "$F" test finding TELOCK "counter behind"
assert_eq "[F2] nor one behind the file's ids" "TELOCK-5" "$_id"
ZBUILD_RUN_ID="run-b" zb_rec_new_v _id "$F" test finding TELOCK "a later run"
assert_eq "[F2] a later run continuing the file goes on from the highest, its history naming that run" "TELOCK-6|run-b" "$_id|$(_get "$F" "$_id" '.history[0].run')"
_before="$(cat "$F")"
zb_rec_new_v _id "$F" test finding BULOCK "another stage's prefix" 2> "$T/f2.err"; _rc=$?
assert_eq "[F2] a code of another prefix than the file's is refused, the file unchanged" "1|yes" "$_rc|$(_yes test "$(cat "$F")" == "$_before")"
assert_contains "[F2] saying whose prefix the file holds" "$(cat "$T/f2.err")" "BULOCK: this file's records start with TE"
for _c in TELK TELOCKED telock "TELOCK"$'\n' 1ELOCK; do
    zb_rec_new_v _id "$F" test finding "$_c" "bad code" 2> "$T/f2b.err"; _rc=$?
    assert_eq "[F2] code ${_c@Q} not of the form is refused, saying what a code is" "1|yes" \
        "$_rc|$(_yes grep -q 'a code is two capital letters and 3 or 4 capital letters or digits, a letter first' "$T/f2b.err")"
done
_G="$T/records-big.json"
zb_rec_new_v _id "$_G" test finding TEBIGG "first"
jq -c '.next.TEBIGG = 999999999999999' "$_G" > "$_G.x" && mv "$_G.x" "$_G"
zb_rec_new_v _id "$_G" test finding TEBIGG "the last 15-digit id"
assert_eq "[F2] the last 15-digit id is given" "TEBIGG-999999999999999" "$_id"
zb_rec_new_v _id "$_G" test finding TEBIGG "one past" 2> "$T/f2c.err"; _rc=$?
assert_eq "[F2] and the next refused, saying the code's ids are used up" "1|yes" "$_rc|$(_yes grep -q 'TEBIGG ids are used up (15 digits)' "$T/f2c.err")"

# ── F3 ───────────────────────────────────────────────────────────────────────
_before="$(cat "$F")"
zb_rec_new_v _id "$F" build change TECHNG "build writing test's file" 2> "$T/f3.err"; _rc=$?
assert_eq "[F3] a write by another stage is refused, the file unchanged" "1|yes" "$_rc|$(_yes test "$(cat "$F")" == "$_before")"
assert_contains "[F3] saying a stage writes only its own records" "$(cat "$T/f3.err")" "$F holds test's records, not build's: a stage writes only its own"
zb_rec_move "$F" build TELOCK-1 closed 2> "$T/f3b.err"; _rc=$?
assert_eq "[F3] another stage cannot move a record in it either" "1|yes" "$_rc|$(_yes grep -q "holds test's records, not build's" "$T/f3b.err")"
for _b in "" "Build" "two words" raiser any engine; do
    zb_rec_new_v _id "$T/f3-${#_b}.json" "$_b" finding TEWHOO "who writes" 2> "$T/f3c.err"; _rc=$?
    assert_eq "[F3] ${_b@Q} is not a stage name, refused" "1|yes" "$_rc|$(_yes grep -q 'is not a stage name' "$T/f3c.err")"
done

# ── F4 ───────────────────────────────────────────────────────────────────────
zb_rec_move "$F" test TELOCK-1 closed '{"text": "fixed in the trap", "why": "the trap releases it"}'
assert_eq "[F4] the raiser moves its record along its kind's moves" "closed" "$(_get "$F" TELOCK-1 .state)"
assert_eq "[F4] the move joins the history with what was said" "closed|test|fixed in the trap|the trap releases it" \
    "$(_get "$F" TELOCK-1 '.history[-1] | "\(.state)|\(.by)|\(.text)|\(.why)"')"
_before="$(cat "$F")"
zb_rec_move "$F" test TELOCK-2 superseded 2> "$T/f4.err"; _rc=$?
assert_eq "[F4] a state the kind lacks is refused, the file unchanged" "1|yes" "$_rc|$(_yes test "$(cat "$F")" == "$_before")"
assert_contains "[F4] saying so" "$(cat "$T/f4.err")" "a finding has no state superseded"
zb_rec_move "$F" test TELOCK-1 confirmed 2> "$T/f4b.err"; _rc=$?
assert_eq "[F4] a move the kind does not have is refused" "1" "$_rc"
assert_contains "[F4] naming the moves there are from that state" "$(cat "$T/f4b.err")" "no move for TELOCK-1 from closed to confirmed; moves from closed: open"
zb_rec_move "$F" test TENONE-1 closed 2> "$T/f4c.err"; _rc=$?
assert_eq "[F4] an unknown record is refused, named" "1|yes" "$_rc|$(_yes grep -q 'no record TENONE-1' "$T/f4c.err")"
zb_rec_apply "$F" test '[{"op": "note", "id": "TELOCK-2", "at": "open", "note": {"text": "still open: no trap yet"}}]' > /dev/null
assert_eq "[F4] a note keeps the state and joins the history, marked and stamped" "open|true|still open: no trap yet|string" \
    "$(_get "$F" TELOCK-2 '"\(.state)|\(.history[-1].noted)|\(.history[-1].text)|\(.history[-1].stamp | type)"')"
zb_rec_apply "$F" test '[{"op": "note", "id": "TELOCK-2", "at": "closed", "note": {"text": "x"}}]' 2> "$T/f4d.err"; _rc=$?
assert_eq "[F4] a note on a state the record has left is refused" "1|yes" "$_rc|$(_yes grep -q 'TELOCK-2 is open now, not closed' "$T/f4d.err")"
zb_rec_field "$F" test TELOCK-2 severity '"medium"'
assert_eq "[F4] the raiser sets a field of its kind" "medium" "$(_get "$F" TELOCK-2 .fields.severity)"
zb_rec_field "$F" test TELOCK-2 colour '"red"' 2> "$T/f4e.err"; _rc=$?
assert_eq "[F4] an unknown field is refused, named" "1|yes" "$_rc|$(_yes grep -q 'a finding has no field colour' "$T/f4e.err")"
zb_rec_field "$F" test TELOCK-2 score '"high"' 2> "$T/f4f.err"; _rc=$?
assert_eq "[F4] a value of the wrong type is refused, named" "1|yes" "$_rc|$(_yes grep -q 'finding field score takes a number, not a string' "$T/f4f.err")"
zb_rec_field "$F" test TELOCK-2 score 'not json' 2> "$T/f4g.err"; _rc=$?
assert_eq "[F4] a value that is not JSON is refused, said plainly" "1|yes" "$_rc|$(_yes grep -q 'the value of score is not JSON' "$T/f4g.err")"
zb_rec_field "$F" test TELOCK-2 files '{"id": "X", "kind": "finding"}' 2> "$T/f4h.err"; _rc=$?
assert_eq "[F4] a field shaped like a record is refused" "1" "$_rc"
zb_rec_field "$F" test TELOCK-2 score 'NaN' 2> "$T/f4i.err"; _rc=$?
assert_eq "[F4] a number JSON cannot keep is refused, never stored as null" "1|null" "$_rc|$(_get "$F" TELOCK-2 '.fields.score')"
_deep="$(jq -cn 'reduce range(65) as $i ("x"; [.])')"
zb_rec_field "$F" test TELOCK-2 files "$_deep" 2> "$T/f4j.err"; _rc=$?
assert_eq "[F4] a value nested past 64 levels is refused" "1|yes" "$_rc|$(_yes grep -q 'nested more than 64 levels' "$T/f4j.err")"

# ── F5 ───────────────────────────────────────────────────────────────────────
B="$T/records-build.json"
_m5="$(zb_rec_message engine build TELOCK-2 TELOCK-2 "$F")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 fixed "released in the EXIT trap" '{"quote": "scripts/lib/x.sh | trap release EXIT"}'
assert_eq "[F5] an answer is kept in the answering stage's own file, its kind and the state seen from the message" \
    "TELOCK-2|finding|fixed|open|released in the EXIT trap|build|run-a|1|scripts/lib/x.sh | trap release EXIT" \
    "$(jq -r '.answers[0] | "\(.id)|\(.kind)|\(.state)|\(.seen)|\(.text)|\(.by)|\(.run)|\(.try)|\(.quote)"' "$B")"
assert_eq "[F5] it names the record it answered by the record's stamp, never its text" "yes|no" \
    "$(_yes test "$(jq -r '.answers[0].of' "$B")" == "$(_get "$F" TELOCK-2 .born)")|$(_yes grep -q 'a try that is not a number' <<< "$(jq -r '.answers[0].of' "$B")")"
assert_eq "[F5] the answered record is untouched: only its raiser changes it" "open" "$(_get "$F" TELOCK-2 .state)"
zb_rec_answer "$B" build "$_m5" TELOCK-2 fixed "and again, a later try"
assert_eq "[F5] a stage may answer the same record again" "2" "$(jq '.answers | length' "$B")"
zb_rec_answer "$F" test "$_m5" TELOCK-2 fixed "my own" 2> "$T/f5.err"; _rc=$?
assert_eq "[F5] an answer to one's own record is refused" "1|yes" "$_rc|$(_yes grep -q "TELOCK-2 is test's own record: move or note it" "$T/f5.err")"
# A file put back from a copy older than a message: its stage still answers none of its own.
_pb="$T/putback.json"; zb_rec_new_v _id "$_pb" test finding TEFIND "one"; zb_rec_new_v _id "$_pb" test finding TEFIND "two"
_mpb="$(zb_rec_message engine test "TEFIND-2" "" "$_pb")"; jq -c 'del(.records[1]) | .next.TEFIND = 2' "$_pb" > "$_pb.x" && mv "$_pb.x" "$_pb"
zb_rec_answer "$_pb" test "$_mpb" TEFIND-2 fixed "mine once" 2> "$T/f5p.err"; _rc=$?
assert_eq "[F5] an id of the stage's own prefix is never answered, though its file no longer holds it" "1|yes" \
    "$_rc|$(_yes grep -q "TEFIND-2 is test's own record: move or note it" "$T/f5p.err")"
_id2=""; _pn="$T/putback-new.json"; zb_rec_answer "$_pn" test "$_mpb" TEFIND-2 fixed "a new file knows no prefix yet" > /dev/null
zb_rec_new_v _id "$_pn" test finding TEFIND "a"; zb_rec_new_v _id2 "$_pn" test finding TEFIND "b"; _rc=$?
assert_eq "[F5] a new record never takes an id the file already holds an answer to" "0|TEFIND-3 TEFIND-4" "$_rc|$_id $_id2"
# #2677 step 4: "not mine" re-points a finding: to the records it names
# (about, their ids) or, with none, to the kinds that must change (kinds).
zb_rec_answer "$B" build "$_m5" TELOCK-2 not-mine "the design must change: no test can see the lock" '{"kinds": ["design-part"]}'
assert_eq "[F5] a finding may be answered not-mine, re-pointing it to a kind (kinds)" "not-mine|design-part" \
    "$(jq -r '.answers[-1] | "\(.state)|\(.kinds | join(","))"' "$B")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 not-mine "TELOCK-1's test is the one to change" '{"about": ["TELOCK-1"]}'
assert_eq "[F5] ...or to the records it names (about)" "not-mine|TELOCK-1" "$(jq -r '.answers[-1] | "\(.state)|\(.about | join(","))"' "$B")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 not-mine "x" '{"kinds": [{"kind": "the Design!", "about": ["DSSTEP-1"], "text": "fix it"}]}' 2> "$T/f5f.err"; _rc=$?
assert_eq "[F5] kinds that are no kind of the rules are refused, said so" "1|yes" \
    "$_rc|$(_yes grep -q "an answer's kinds name kinds of the rules" "$T/f5f.err")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 not-mine "x" '{"about": ["not an id"]}' 2> "$T/f5a.err"; _rc=$?
assert_eq "[F5] about that names no record id is refused, said so" "1|yes" \
    "$_rc|$(_yes grep -q "an answer's about names record ids" "$T/f5a.err")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 not-mine "x" '{"fix": "design"}' 2> "$T/f5x.err"; _rc=$?
assert_eq "[F5] who fixes it (fix) is no longer kept: refused as a note key" "1|yes" \
    "$_rc|$(_yes grep -q "keeps only text, why, accepted_if, quote, about and kinds" "$T/f5x.err")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 closed "not a word" 2> "$T/f5b.err"; _rc=$?
assert_eq "[F5] a word the kind does not answer with is refused, naming its words" "1|yes" \
    "$_rc|$(_yes grep -q 'a finding is answered fixed, wrong or not-mine, not closed' "$T/f5b.err")"
_ch="$T/records-build-change.json"; zb_rec_new_v _id "$_ch" build change BUTRAP "release the lock in the trap"
zb_rec_answer "$T/records-test-ch.json" test "$(zb_rec_message engine test "$_id" "" "$_ch")" "$_id" wrong "the trap is set late" 2> "$T/f5w.err"; _rc=$?
assert_eq "[F5] a change is answered holds only: wrong is refused, sending its writer to a finding (no verdicts, decided 2026-12-05)" "1|yes" \
    "$_rc|$(_yes grep -q 'a change is answered holds, not wrong: raise a finding to say it is wrong' "$T/f5w.err")"
zb_rec_answer "$T/records-test-ch.json" test "$(zb_rec_message engine test "$_id" "" "$_ch")" "$_id" holds "checked" 2> "$T/f5w2.err"; _rc=$?
assert_eq "[F5] a stage's status on a change, holds, is kept" "0|holds" "$_rc|$(jq -r '.answers[-1].state' "$T/records-test-ch.json")"
zb_rec_answer "$B" build "$_m5" TELOCK-1 fixed "not carried" 2> "$T/f5c.err"; _rc=$?
assert_eq "[F5] an answer to a record the message does not carry is refused" "1|yes" "$_rc|$(_yes grep -q 'TELOCK-1 is not in the message' "$T/f5c.err")"
_m5b="$(zb_rec_message engine build "TELOCK-2 TELOCK-1" "TELOCK-2" "$F")"
zb_rec_answer "$B" build "$_m5b" TELOCK-1 fixed "carried, not owed" 2> "$T/f5i.err"; _rc=$?
assert_eq "[F5] a record the message shows but does not owe may be answered (decided with the user)" "0|TELOCK-1" "$_rc|$(jq -r '.answers[-1].id' "$B")"
zb_rec_answer "$B" build '{"carries": ["TELOCK-2"]}' TELOCK-2 fixed "a hand-made message" 2> "$T/f5d.err"; _rc=$?
assert_eq "[F5] a message zb_rec_message did not make is refused" "1|yes" "$_rc|$(_yes grep -q 'make it with zb_rec_message' "$T/f5d.err")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 fixed "" 2> "$T/f5e.err"; _rc=$?
assert_eq "[F5] an answer needs its text" "1|yes" "$_rc|$(_yes grep -q 'an answer needs its text' "$T/f5e.err")"
zb_rec_answer "$B" build "$_m5" TELOCK-2 fixed "a note key it does not keep" '{"colour": "red"}' 2> "$T/f5g.err"; _rc=$?
assert_eq "[F5] an answer keeps only why, accepted if, quote, about and kinds besides its text" "1|yes" \
    "$_rc|$(_yes grep -q 'an answer keeps only text, why, accepted_if, quote, about and kinds' "$T/f5g.err")"
_before="$(cat "$B")"
for _op in '{"op": "answer", "id": "TELOCK-2", "kind": "finding", "state": "answered", "seen": "open", "after": "x", "text": "no of"}' \
           '{"op": "answer", "id": "TELOCK-2", "kind": "finding", "state": "answered", "seen": "open", "of": "x", "text": "no after"}' \
           '{"op": "answer", "id": "TELOCK-2", "kind": "finding", "state": "answered", "of": "x", "after": "x", "text": "no seen"}' \
           '{"op": "answer", "id": "TELOCK-2", "kind": "finding", "state": "answered", "seen": "shut", "of": "x", "after": "x", "text": "a seen the kind lacks"}'; do
    zb_rec_apply "$B" build "[$_op]" > /dev/null 2>&1; _rc=$?
    assert_eq "[F5] an answer change missing what names its record or its seen is refused through apply, the file usable (${_op:62:24})" "1|yes|0" \
        "$_rc|$(_yes test "$(cat "$B")" == "$_before")|$(zb_rec_list "$B" > /dev/null 2>&1; echo $?)"
done
# Rules naming a field no file may hold (the rules lint refuses them, RL4): the gate on every write still holds.
_GR="$T/rules-gate"; mkdir -p "$_GR"; cp "$REPO_ROOT"/config/records/*.json "$_GR/"
jq '.fields["Bad-Name"] = {"type": "string"}' "$REPO_ROOT/config/records/finding.json" > "$_GR/finding.json"
_GW="$T/records-gate.json"; zb_rec_new_v _id "$_GW" test finding TEGATE "first"
_before="$(cat "$_GW")"
ZBUILD_RECORD_RULES="$_GR" bash -c 'source "$1"; zb_rec_field "$2" test TEGATE-1 Bad-Name "\"x\""' _ "$REPO_ROOT/scripts/lib/record-file.sh" "$_GW" 2> "$T/f5gw.err"; _rc=$?
assert_eq "[F5] a change that would leave the file unusable is refused, nothing written" "1|yes|yes" \
    "$_rc|$(_yes test "$(cat "$_GW")" == "$_before")|$(_yes grep -q 'the change would leave the file unusable' "$T/f5gw.err")"
zb_rec_apply "$B" build '[{"op": "answer", "id": "*", "state": "answered", "text": "x"}]' > "$T/f5h.out" 2> "$T/f5h.err"; _rc=$?
assert_eq "[F5] an answer's id that is no id is refused, and nothing is globbed" "1||yes" "$_rc|$(cat "$T/f5h.out")|$(_yes grep -q 'is not an id' "$T/f5h.err")"
zb_rec_apply "$B" build '[{"op": "answer", "id": "TELOCK-2\n", "state": "answered", "text": "x"}]' > /dev/null 2> "$T/f5n.err"; _rc=$?
assert_eq "[F5] an answer's id with a trailing newline is no id" "1|yes" "$_rc|$(_yes grep -q 'is not an id' "$T/f5n.err")"

# ── F6 ───────────────────────────────────────────────────────────────────────
_shim="$T/shim"; mkdir -p "$_shim"; : > "$T/execs.log"
for _b in jq mv mkdir flock; do
    _w="$(command -v "$_b")" || continue
    printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$T/execs.log" "$_w" > "$_shim/$_b"
    chmod +x "$_shim/$_b"
done
# Only the counted programs are on PATH: any other program the call starts
# fails it, so each count also asserts the call went through and said nothing.
_execs() { : > "$T/execs.log"; local _r; ( PATH="$_shim"; "$@" ) > /dev/null 2> "$T/execs.err"; _r=$?
    printf '%s%s' "$(tr '\n' ' ' < "$T/execs.log")" "$( (( _r )) && printf ' rc=%s' "$_r")$( [[ -s "$T/execs.err" ]] && printf ' stderr=%s' "$(head -c 80 "$T/execs.err")")"; }
X="$T/records-x.json"; zb_rec_new_v _id "$X" test finding TEITEM "first"
assert_eq "[F6] a new record is one jq and one mv" "jq mv " "$(_execs zb_rec_new_v _id "$X" test finding TEITEM "second")"
assert_eq "[F6] a move is one jq and one mv" "jq mv " "$(_execs zb_rec_move "$X" test TEITEM-1 closed)"
_m6="$(zb_rec_message engine build TEITEM-1 TEITEM-1 "$X")"
assert_eq "[F6] an answer is one jq and one mv" "jq mv " "$(_execs zb_rec_answer "$T/records-y.json" build "$_m6" TEITEM-1 fixed "x")"
assert_eq "[F6] a file in a folder not made yet adds mkdir, once" "mkdir jq mv |jq mv " \
    "$(_execs zb_rec_new_v _id "$T/newdir/records.json" test finding TEITEM x)|$(_execs zb_rec_new_v _id "$T/newdir/records.json" test finding TEITEM y)"
_ops="$(jq -cn '[range(25) | {op: "new", kind: "finding", code: "TEITEM", text: "batch \(.)"}]
    + [{op: "move", id: "TEITEM-2", to: "closed"}, {op: "field", id: "TEITEM-2", field: "check", value: "lint"}]')"
assert_eq "[F6] twenty-seven changes in one batch are one jq and one mv too" "jq mv " "$(_execs zb_rec_apply "$X" test "$_ops")"
_out="$(zb_rec_apply "$X" test '[{"op":"new","kind":"finding","code":"TEITEM","text":"a"},{"op":"move","id":"TEITEM-3","to":"closed"}]')"; _rc=$?
assert_eq "[F6] a batch prints the id of each change, one a line, in order" "0|TEITEM-28|TEITEM-3" "$_rc|${_out//$'\n'/|}"
_before="$(cat "$X")"
zb_rec_apply "$X" test '[{"op":"new","kind":"finding","code":"TEITEM","text":"ok"},{"op":"move","id":"TEITEM-4","to":"shut"}]' 2> "$T/f6.err"; _rc=$?
assert_eq "[F6] a batch with a refused change writes none of it" "1|yes" "$_rc|$(_yes test "$(cat "$X")" == "$_before")"
assert_contains "[F6] naming the change refused, counted from 1" "$(cat "$T/f6.err")" "change 2: a finding has no state shut"
zb_rec_apply "$X" test '[{"op":"move","id":"TEITEM-4","to":"shut"},{"op":"new","kind":"finding","code":"TEITEM","text":"ok"}]' 2> "$T/f6b.err"; _rc=$?
assert_eq "[F6] a change refused first in a batch is named too, rc 1, nothing written" "1|yes" "$_rc|$(_yes grep -q 'change 1: a finding has no state shut' "$T/f6b.err")"
_gm="$T/gonemove.json"; zb_rec_new_v _id "$_gm" test finding TEGONE "x"; jq -c '.records[0].state = "gone"' "$_gm" > "$_gm.x" && mv "$_gm.x" "$_gm"
zb_rec_move "$_gm" test TEGONE-1 closed 2> "$T/f4g.err"; _rc=$?
assert_eq "[F4] a move on a record in a state the rules lack names the rules, not the move" "1|yes" "$_rc|$(_yes grep -q 'the rules have no state gone for a finding' "$T/f4g.err")"
# Each refusal of a change, named (F4): one record of test's to refuse changes on.
_R="$T/refusals.json"; zb_rec_new_v _id "$_R" test finding TEREFS "a record" && zb_rec_field "$_R" test TEREFS-1 severity '"high"'
while IFS='|' read -r _ops _want; do
    _before="$(cat "$_R")"
    zb_rec_apply "$_R" test "$_ops" > /dev/null 2> "$T/f4r.err"; _rc=$?
    assert_eq "[F4] refused, named, the file as it was: $_want" "1|yes|yes" "$_rc|$(_yes grep -qF "$_want" "$T/f4r.err")|$(_yes test "$(cat "$_R")" == "$_before")"
done <<'ROWS'
[{"op":"new","kind":"finding","code":"TEREFS","text":""}]|a record needs its text
[{"op":"new","kind":"finding","code":"TEREFS","text":"x","fields":{"nosuch":1}}]|a finding has no field nosuch
[{"op":"move","id":"TEREFS-1","at":"confirmed","to":"closed"}]|TEREFS-1 is open now, not confirmed
[{"op":"field","id":"TEREFS-1","field":"severity","value":"low","fresh":true}]|severity of TEREFS-1 is set already
[{"op":"note","id":"TEGONE-1","at":"open","note":{"text":"x"}}]|no record TEGONE-1
[{"op":"field","id":"TEGONE-1","field":"severity","value":"low"}]|no record TEGONE-1
[{"op":"answer","id":"BUOTHR-1","state":"answered","seen":"open","of":"x","after":"x","text":"t"}]|no kind
[{"op":"answer","id":"BUOTHR-1","kind":"finding","state":"answered","of":"x","after":"x","text":"t"}]|an answer names the state it saw
["not an object"]|not a change
[{"op":"move","id":5,"to":"closed"}]|its id must be text
ROWS
zb_rec_apply "$X" test 'not json' 2> "$T/f6b.err"; _rc=$?
assert_eq "[F6] changes that are not a JSON list are refused" "1|yes" "$_rc|$(_yes grep -q 'the changes are not a JSON list' "$T/f6b.err")"
zb_rec_apply "$X" test '[{"op": "drop", "id": "TEITEM-1"}]' 2> "$T/f6c.err"; _rc=$?
assert_eq "[F6] an unknown change is refused" "1|yes" "$_rc|$(_yes grep -q 'no change drop' "$T/f6c.err")"
_long="$(printf 'line %s with `code`, *marks* and <b>html</b>\n' $(seq 1 20000))"
zb_rec_new_v _id "$X" test finding TEITEM "$_long"
assert_eq "[F6] text of any length, with markdown, is stored as written" "yes" "$(_yes test "$(_get "$X" "$_id" .text)" == "$_long")"
assert_eq "[F6] the file is one compact line" "1" "$(wc -l < "$X" | tr -d ' ')"

# ── F7 ───────────────────────────────────────────────────────────────────────
_bad() {   # <name> <content> <what zb_rec_check names>
    local _p="$T/bad-$1.json"
    printf '%s' "$2" > "$_p"
    zb_rec_get "$_p" TEITEM-1 > /dev/null 2> "$T/f7.err"; local _g=$?
    zb_rec_list "$_p" > /dev/null 2>> "$T/f7.err"; local _l=$?
    zb_rec_new_v _id "$_p" test finding TEITEM "x" 2>> "$T/f7.err"; local _w=$?
    zb_rec_apply "$_p" test '[{"op": "new", "kind": "finding", "code": "TEITEM", "text": "x"}]' > /dev/null 2>> "$T/f7.err"; local _a=$?
    assert_eq "[F7] $1: rc 2 to get, list and write, left as it was" "2|2|2|2|yes" "$_g|$_l|$_w|$_a|$(_yes test "$(cat "$_p")" == "$2")"
    assert_contains "[F7] $1: naming zb_rec_check and the saved copy, never a new file" "$(cat "$T/f7.err")" \
        "put back its saved copy (the run's state branch) once zb_rec_check finds it sound: never start it again, which would give its ids again"
    zb_rec_check "$_p" > "$T/f7c.out" 2>&1; local _c=$?
    assert_eq "[F7] $1: zb_rec_check names the fault" "1|yes" "$_c|$(_yes grep -qF "$3" "$T/f7c.out")"
}
_good="$(cat "$F")"
_bad empty "" "is empty"
_bad notjson "{not json" "is not a records file"
_bad twovalues "$_good$_good" "is not a records file"
_bad oldschema "$(jq -c '.schema = 1' <<< "$_good")" "schema is not 2"
_bad noby "$(jq -c 'del(.by)' <<< "$_good")" "names no stage (by)"
_bad records "$(jq -c '.records = {}' <<< "$_good")" "its records must be a list"
_bad answers "$(jq -c '.answers = null' <<< "$_good")" "its answers must be a list"
_bad noid "$(jq -c '.records[0] |= del(.id)' <<< "$_good")" "a record: its fields must be an object and its history a list, with a text id and kind"
_bad dupid "$(jq -c '.records += [.records[0]]' <<< "$_good")" "TELOCK-1: a duplicate id"
_bad counter "$(jq -c '.next.TELOCK = 1.5' <<< "$_good")" "counter TELOCK is not a whole number of at most 10^15"
_bad ansby "$(jq -c '.answers = [{"by": "build", "id": "BUXXXX-1", "kind": "finding", "state": "answered", "seen": "open", "of": "x", "after": "x", "text": "t"}]' <<< "$_good")" "an answer to BUXXXX-1: by build, not this file's test"
_bad ansown "$(jq -c '.answers = [{"by": "test", "id": "TELOCK-1", "kind": "finding", "state": "answered", "seen": "open", "of": "x", "after": "x", "text": "t"}]' <<< "$_good")" "an answer to TELOCK-1: the file's own record"
_bad ansof "$(jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "kind": "finding", "state": "answered", "seen": "open", "after": "x", "text": "t"}]' <<< "$_good")" "an answer to BUXXXX-1: it names no record it answered (of, after)"
_bad ansafter "$(jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "kind": "finding", "state": "answered", "seen": "open", "of": "x", "text": "t"}]' <<< "$_good")" "an answer to BUXXXX-1: it names no record it answered (of, after)"
_bad anskind "$(jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "state": "answered", "seen": "open", "of": "x", "after": "x", "text": "t"}]' <<< "$_good")" "an answer to BUXXXX-1: unknown kind null"
_bad anskind5 "$(jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "kind": 5, "state": "answered", "seen": "open", "of": "x", "after": "x", "text": "t"}]' <<< "$_good")" "an answer to BUXXXX-1: unknown kind 5"
_bad ansstate "$(jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "kind": "finding", "state": ["answered"], "seen": "open", "of": "x", "after": "x", "text": "t"}]' <<< "$_good")" "an answer to BUXXXX-1: its state and seen must be text"
_bad id16 "$(jq -c '.records[0].id = "TELOCK-0000000000000001"' <<< "$_good")" "not an id of the form"
_bad idnl "$(jq -c '.records[0].id += "\n"' <<< "$_good")" "not an id of the form"
jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "kind": "finding", "state": "answered", "seen": "ghp_x", "of": "x", "after": "x", "text": "t"}]' <<< "$_good" > "$T/seenword.json"
zb_rec_check "$T/seenword.json" > "$T/seenword.out" 2>&1; _rc=$?
assert_eq "[F7] zb_rec_check names an answer whose seen is no state of its kind (the gate before a put-back)" "1|yes" \
    "$_rc|$(_yes grep -qF 'an answer to BUXXXX-1: seen ghp_x is no state of a finding' "$T/seenword.out")"
jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "kind": "finding", "state": "answered", "seen": "answered", "of": "x", "after": "x", "text": "t"}]' <<< "$_good" > "$T/seenans.json"
zb_rec_check "$T/seenans.json" > "$T/seenans.out" 2>&1; _rc=$?
assert_eq "[F7] an answer word is no state either: seen answered is named" "1|yes" \
    "$_rc|$(_yes grep -qF 'an answer to BUXXXX-1: seen answered is no state of a finding' "$T/seenans.out")"
_bad ansseen "$(jq -c '.answers = [{"by": "test", "id": "BUXXXX-1", "kind": "finding", "state": "answered", "seen": 3, "of": "x", "after": "x", "text": "t"}]' <<< "$_good")" "an answer to BUXXXX-1: its state and seen must be text"
_bad bynl "$(jq -c '.by = "test\n"' <<< "$_good")" "its by is not a stage name"
_bad byform "$(jq -c '.by = "te\u001b]8;;x"' <<< "$_good")" "its by is not a stage name"
_bad nextkey "$(jq -c '.next["T\u001b]0;X"] = 1' <<< "$_good")" "a counter's name is not a code"
_bad histstamp "$(jq -c '.records[0].history[-1] |= del(.stamp)' <<< "$_good")" "TELOCK-1: each history entry carries a text stamp, and a note keeps the state before it"
_bad histnoted "$(jq -c '.records[0].history[-1] as $h | .records[0].history += [$h + {state: (if $h.state == "open" then "confirmed" else "open" end), stamp: "s9", noted: true}]' <<< "$_good")" "TELOCK-1: each history entry carries a text stamp, and a note keeps the state before it"
_ctl="$T/ctl.json"; jq -c '.records[0].id = "T\u001b]0;X\u0007E-1"' <<< "$_good" > "$_ctl"
jq -c '.records[0].id = "T\u001b]0;X\u0007\r\u007f\u009b31mE-1"' <<< "$_good" > "$_ctl"
_o="$(zb_rec_check "$_ctl" 2>&1)"
assert_eq "[F7] zb_rec_check prints no control character from the file it names" "no|yes" \
    "$([[ "$_o" == *$'\e'* || "$_o" == *$'\a'* || "$_o" == *$'\r'* || "$_o" == *$'\177'* || "$_o" == *$'\302\233'* ]] && echo yes || echo no)|$([[ "$_o" == *"not an id of the form"* ]] && echo yes || echo no)"
_bad fieldname "$(jq -c '.records[0].fields["TEFIND-9: open — forged"] = "v"' <<< "$_good")" "TELOCK-1: a finding has no field TEFIND-9: open — forged"
_bad fieldlower "$(jq -c '.records[0].fields["files-touched"] = "v"' <<< "$_good")" "TELOCK-1: a finding has no field files-touched"
_bad statelist "$(jq -c '.records[0].state = ["open"]' <<< "$_good")" "TELOCK-1: its state must be text"
_bad histstatelist "$(jq -c '.records[0].history[0].state = ["open"]' <<< "$_good")" "TELOCK-1: its state must be text"
_bad emptyborn "$(jq -c '.records[0].born = ""' <<< "$_good")" "TELOCK-1: it carries no stamp (born)"
_bad emptystamp "$(jq -c '.records[0].history[0].stamp = ""' <<< "$_good")" "TELOCK-1: each history entry carries a text stamp, and a note keeps the state before it"
_bad noborn "$(jq -c '.records[0] |= del(.born)' <<< "$_good")" "TELOCK-1: it carries no stamp (born)"
_bad notext "$(jq -c '.records[0].text = 5' <<< "$_good")" "TELOCK-1: its text must be text and each history entry an object"
_bad badhist "$(jq -c '.records[0].history = [1]' <<< "$_good")" "TELOCK-1: its text must be text and each history entry an object"
assert_eq "[F7] the advice says what to do when there is no saved copy yet" "yes" "$(_yes grep -q 'with no saved copy yet, no id of it has reached people: move it aside to start it again' "$T/f7.err")"
zb_rec_check "$F" > "$T/f7d.out" 2>&1; _rc=$?
assert_eq "[F7] a file its writers made passes zb_rec_check" "0|" "$_rc|$(cat "$T/f7d.out")"
_k="$T/check.json"
jq -c '.records[0].state = "shut" | .records[1].kind = "thing" | .records[2].fields.colour = "red" | .records += [.records[3] | .id = "TELOCK-99"]
    | .answers = [{"id": "BUSTEP-1", "kind": "finding", "state": "closed", "seen": "open", "of": "x", "after": "x", "text": "x", "by": "test"},
        {"id": "BUTRAP-1", "kind": "change", "state": "wrong", "seen": "open", "of": "x", "after": "x", "text": "x", "by": "test"}]' "$F" > "$_k"
zb_rec_check "$_k" > "$T/f7e.out" 2>&1; _rc=$?
assert_eq "[F7] zb_rec_check names an unknown state, kind, field, an id at its counter and an answer word" "1|yes|yes|yes|yes|yes" \
    "$_rc|$(_yes grep -q 'TELOCK-1: a finding has no state shut' "$T/f7e.out")|$(_yes grep -q 'unknown kind thing' "$T/f7e.out")|$(_yes grep -q 'a finding has no field colour' "$T/f7e.out")|$(_yes grep -q 'TELOCK-99: at or above its counter' "$T/f7e.out")|$(_yes grep -q 'an answer to BUSTEP-1: a finding is answered fixed, wrong or not-mine, not closed' "$T/f7e.out")"
assert_eq "[F7] zb_rec_check names an answer to a change that is not holds" "yes" "$(_yes grep -q 'an answer to BUTRAP-1: a change is answered holds, not wrong: raise a finding' "$T/f7e.out")"
jq -c '.records += [.records[0] | .id = "BULOCK-1"]' "$F" > "$_k"
zb_rec_check "$_k" > "$T/f7f.out" 2>&1; _rc=$?
assert_eq "[F7] zb_rec_check names a record of another prefix" "1|yes" "$_rc|$(_yes grep -q 'BULOCK-1: this file.s records start with TE' "$T/f7f.out")"
ln -s "$T/nothing-there" "$T/records-dangling.json"
zb_rec_new_v _id "$T/records-dangling.json" test finding TEITEM "through a link to nothing" 2> "$T/f7h.err"; _rc=$?
assert_eq "[F7] a link to nothing at the file's path is rc 2, never started again" "2|yes|no" \
    "$_rc|$(_yes test -L "$T/records-dangling.json")|$(_yes test -e "$T/nothing-there")"
mkdir -p "$T/real"; cp "$X" "$T/real/records-linked.json"; ln -s "$T/real/records-linked.json" "$T/records-linked.json"
zb_rec_new_v _id "$T/records-linked.json" test finding TEITEM "through a working link" 2> "$T/f7i.err"; _rc=$?
assert_eq "[F7] any link at the file's path is rc 2, left as it is" "2|yes" "$_rc|$(_yes test -L "$T/records-linked.json")"
mkdir -p "$T/ro"; zb_rec_new_v _id "$T/ro/records.json" test finding TEITEM "first"; chmod 555 "$T/ro"
if [[ -w "$T/ro" ]]; then echo "  (F7: running as a user who writes any folder; the read-only folder is not tried)"
else
    zb_rec_new_v _id "$T/ro/records.json" test finding TEITEM "second" 2> "$T/f7j.err"; _rc=$?
    assert_eq "[F7] a write the disk refuses is rc 3, saying why, never a refused change" "3|yes" "$_rc|$(_yes grep -qi 'permission denied' "$T/f7j.err")"
fi
chmod 755 "$T/ro"
ZBUILD_RECORD_RULES="$T/no-rules" bash -c 'source "$1"; zb_rec_new_v x "$2" test finding TEITEM "y"' _ "$REPO_ROOT/scripts/lib/record-file.sh" "$T/records-z.json" 2> "$T/f7k.err"; _rc=$?
assert_eq "[F7] no rules to read is rc 3, said, never a refused change" "3|yes" "$_rc|$(_yes grep -q "no record rules in $T/no-rules" "$T/f7k.err")"
zb_rec_check "$T/records-linked.json" > "$T/f7l.out" 2>&1; _rc=$?
assert_eq "[F7] zb_rec_check names a link at the path" "1|yes" "$_rc|$(_yes grep -q 'is a link: a records file is a plain file' "$T/f7l.out")"
mkfifo "$T/records-fifo.json"
zb_rec_new_v _id "$T/records-fifo.json" test finding TEITEM "x" 2> "$T/f7p.err"; _rc=$?
assert_eq "[F7] a pipe or other non-plain file at the path: rc 2, move it aside" "2|yes" "$_rc|$(_yes grep -q "records-fifo.json is not a plain file: move it aside" "$T/f7p.err")"
mkdir -p "$T/records-folder.json"
zb_rec_new_v _id "$T/records-folder.json" test finding TEITEM "x" 2> /dev/null; _w=$?; zb_rec_get "$T/records-folder.json" TEITEM-1 > /dev/null 2>&1; _g=$?
assert_eq "[F7] a folder at the path: rc 2 to write and read" "2|2" "$_w|$_g"
cp "$X" "$T/records-shut.json"; chmod 000 "$T/records-shut.json"
if [[ -r "$T/records-shut.json" ]]; then echo "  (F7: running as a user who reads any file; the unreadable file is not tried)"
else zb_rec_new_v _id "$T/records-shut.json" test finding TEITEM "x" 2> /dev/null; _rc=$?
    assert_eq "[F7] an unreadable file: rc 2 to write" "2" "$_rc"; fi
chmod 600 "$T/records-shut.json"
: > "$T/not-a-folder"
zb_rec_new_v _id "$T/not-a-folder/records.json" test finding TEITEM "x" 2> "$T/f7m.err"; _rc=$?
assert_eq "[F7] a folder it cannot make: rc 3, saying why" "3|yes" "$_rc|$(_yes grep -q "could not make $T/not-a-folder" "$T/f7m.err")"
mkdir -p "$T/records-x2.json.tmp"; cp "$X" "$T/records-x2.json"
zb_rec_new_v _id "$T/records-x2.json" test finding TEITEM "x" 2> /dev/null; _rc=$?
assert_eq "[F7] a folder at <file>.tmp: rc 3" "3" "$_rc"
cp "$X" "$T/records-x3.json"; ln "$T/records-x3.json" "$T/records-x3.json.tmp"
zb_rec_new_v _id "$T/records-x3.json" test finding TEITEM "x" 2> /dev/null; _rc=$?
assert_eq "[F7] another name of the file at <file>.tmp: rc 3, the file untouched" "3|yes" "$_rc|$(_yes cmp -s "$X" "$T/records-x3.json")"
ln -s "$T/elsewhere" "$X.tmp"
zb_rec_new_v _id "$X" test finding TEITEM "through a link" 2> "$T/f7g.err"; _rc=$?
assert_eq "[F7] a link at <file>.tmp is rc 3, never written through" "3|no" "$_rc|$(_yes test -e "$T/elsewhere")"

_shj="$T/shim-jq"; mkdir -p "$_shj"; printf '#!/bin/bash\nexit 127\n' > "$_shj/jq"; chmod +x "$_shj/jq"
( PATH="$_shj:$PATH"; zb_rec_get "$F" TELOCK-1 > /dev/null 2>&1; echo "$?|$(zb_rec_get "$T/records-absent.json" TELOCK-1 > /dev/null 2>&1; echo $?)|$(zb_rec_view "$F" > /dev/null 2>&1; echo $?)" ) > "$T/f7jq.out"
assert_eq "[F7] a jq that fails on a read is rc 3, never \"no such record\" (rc 1): get, on a file not there, the view" "3|3|3" "$(cat "$T/f7jq.out")"
# A write starts one subshell, jq's command substitution: the write to .tmp and
# the move run in place. Counted on a file really written.
: > "$T/f7.pids"; _FX="$T/records-fresh.json"; zb_rec_new_v _id "$_FX" test finding TEITEM "first"
( _main=$BASHPID; set -T; trap 'printf "%s\n" "$BASHPID" >> "$T/f7.pids"' DEBUG
  zb_rec_new_v _id "$_FX" test finding TEITEM "counted"; echo "$?" > "$T/f7.rc"; trap - DEBUG; set +T
  sort -u "$T/f7.pids" | grep -cv "^$_main\$" > "$T/f7.forks" )
assert_eq "[F7] a write that lands starts one subshell, jq's: none for the write to .tmp or the move" "0|1|TEITEM-2" "$(cat "$T/f7.rc")|$(tr -d ' ' < "$T/f7.forks")|$(_get "$_FX" TEITEM-2 .id)"
( PATH="$_shj:$PATH"; zb_rec_new_v _id "$_FX" test finding TEITEM "jq fails" > /dev/null 2>&1; echo "$?" ) > "$T/f7jw.out"
assert_eq "[F7] a jq that fails on a write is rc 3" "3" "$(cat "$T/f7jw.out")"

# ── F8 ───────────────────────────────────────────────────────────────────────
F8="$T/f8/design-records.json"; mkdir -p "$T/f8"
_ask() { jq -r '.asked // ""' "$F8" 2>/dev/null; }
zb_rec_new_v _id "$F8" design design-part DSASKD "it works" '{"type": "decision"}'; _a1="$(_ask)"
assert_eq "[F8] a new record sets it" "yes" "$([[ -n "$_a1" ]] && echo yes || echo no)"
zb_rec_apply "$F8" design '[{"op": "note", "id": "DSASKD-1", "at": "proposed", "note": {"text": "holds — checked"}}]' > /dev/null || echo "fixture: the status note was refused" >&2
_f8f=""; zb_rec_new_v _f8f "$F8" design finding DSCHCK "DSASKD-1 is vague" '{"type": "own-check", "check": "validator:vague", "kinds": [{"kind": "design-part", "about": ["DSASKD-1"], "text": "say what it does"}]}'
_f8t=""; zb_rec_new_v _f8t "$T/f8/test-records.json" test finding TEASKD "it fails" '{"kinds": [{"kind": "design-part", "about": ["DSASKD-1"], "text": "the design must say it"}]}'
zb_rec_answer "$F8" design "$(zb_rec_message engine design "$_f8t" "" "$T/f8/test-records.json")" "$_f8t" fixed "DSASKD-1 says it now" > /dev/null
assert_eq "[F8] a status note, a finding and an answer leave it as it was" "$_a1" "$(_ask)"
zb_rec_apply "$F8" design '[{"op": "note", "id": "DSASKD-1", "at": "proposed", "note": {"text": "it works, and says how"}}]' > /dev/null || echo "fixture: the note was refused" >&2; _a2="$(_ask)"
assert_eq "[F8] a note that changes the words moves it" "moved" "$([[ -n "$_a2" && "$_a2" != "$_a1" ]] && echo moved || echo "same: $_a2")"
zb_rec_move "$F8" design DSASKD-1 removed '{"text": "folded"}' > /dev/null || echo "fixture: the move was refused" >&2
assert_eq "[F8] ...and so does a move" "moved" "$([[ "$(_ask)" != "$_a2" ]] && echo moved || echo same)"

# ── F9 ───────────────────────────────────────────────────────────────────────
F9="$T/f9/design-records.json"; mkdir -p "$T/f9"
_f9="$(zb_rec_apply "$F9" design '[{"op": "new", "kind": "design-part", "code": "DSCLM", "text": "one", "fields": {"type": "decision"}, "taken": 5}]' 2>&1)"
assert_eq "[F9] a new record whose code has taken 5 elsewhere is DSCLM-6" "DSCLM-6" "$_f9"
zb_rec_new_v _id "$F9" design design-part DSCLM "two" '{"type": "decision"}'
assert_eq "[F9] ...and the next one goes on from it" "DSCLM-7" "$_id"
_f9="$(zb_rec_apply "$F9" design '[{"op": "new", "kind": "design-part", "code": "DSCLM", "text": "three", "fields": {"type": "decision"}, "taken": 2}]' 2>&1)"
assert_eq "[F9] a taken number below the next changes nothing" "DSCLM-8" "$_f9"

# ── F10 ──────────────────────────────────────────────────────────────────────
F10="$T/f10/test-records.json"; mkdir -p "$T/f10"
_e1='{"kind": "test", "about": ["TSLOCK-2"], "text": "TS-2 checks the exit code only"}'
_e2='{"kind": "change", "about": ["CHLOCK-3"], "text": "CH-3 never prints the message"}'
zb_rec_new_v _id "$F10" test finding TEENTR "the message is not checked" "{\"kinds\": [$_e1, $_e2]}"
assert_eq "[F10] a finding with an entry per kind is kept, each its kind, about and text" \
    'test|TSLOCK-2|TS-2 checks the exit code only;change|CHLOCK-3|CH-3 never prints the message' \
    "$(_get "$F10" TEENTR-1 '[.fields.kinds[] | "\(.kind)|\(.about | join(","))|\(.text)"] | join(";")')"
_f10() {   # <label> <entry json> <expected error part>
    local _o; _o="$(zb_rec_new_v _id "$F10" test finding TEENTR "bad" "{\"kinds\": [$2]}" 2>&1)"
    assert_eq "[F10] $1: refused, named" "1|yes" "$?|$([[ "$_o" == *"$3"* ]] && echo yes || echo "no: $_o")"
}
_f10 "an entry about no record" '{"kind": "test", "about": [], "text": "x"}' "names the ids of the records it is about, one at least"
_f10 "an entry with no about" '{"kind": "test", "text": "x"}' "holds about, kind, text, no more and no less"
_f10 "an entry about something that is no id" '{"kind": "test", "about": ["the lock"], "text": "x"}' "names the ids of the records it is about"
_f10 "an entry naming no kind of the rules" '{"kind": "code", "about": ["CHLOCK-3"], "text": "x"}' "names a kind of the rules"
_f10 "an entry with no text" '{"kind": "test", "about": ["TSLOCK-2"], "text": " "}' "is its text"
_f10 "an entry with more" '{"kind": "test", "about": ["TSLOCK-2"], "text": "x", "who": "build"}' "no more and no less"
_f10 "an entry that is no object" '"test"' "is an object of about, kind, text"
_o="$(zb_rec_new_v _id "$F10" test finding TEENTR "bad" '{"about": ["TSLOCK-2"]}' 2>&1)"
assert_eq "[F10] a finding's own about is refused: its entries say what it is about" "1|yes" "$?|$([[ "$_o" == *"a finding has no field about"* ]] && echo yes || echo "no: $_o")"
jq '.records[0].fields.kinds[0].about = []' "$F10" > "$T/f10/bad.json"
_o="$(zb_rec_check "$T/f10/bad.json")"
assert_eq "[F10] a file holding an entry about no record fails the check, named" "1|yes" "$?|$([[ "$_o" == *"TEENTR-1: a finding kinds item's about names the ids of the records it is about, one at least"* ]] && echo yes || echo "no: $_o")"

print_test_results
