#!/usr/bin/env bash
# tests/unit/record-view-test.sh — every stage's records seen together, with
# every answer to each, and the messages made from them (#2677, ADR-077 §5,
# §5, §6).
#
# Why: each stage keeps its own file and answers others' records in it, so
# where a record stands is its raiser's file and every answer in every other
# file. The view joins them; a message carries records from it. Every answer is
# shared (decided with the user): none is dropped, none wins. Files are made by
# the library's writers.
#
# V1 [change] the view holds every record with every answer to it from every
#             file, each answer naming its stage, in the order the files are
#             given
# V2 [change] two files of one stage, two files sharing a prefix, an id two
#             files hold, and a file that cannot be used are rc 2, named
#             — two files holding their verdicts alone are none of these (#2754)
# V3 [change] a message names who it comes from and goes to, what it carries
#             and owes, and each carried record's state and kind; an unknown
#             id, or an owed one it does not carry, is refused; ids are never
#             file patterns
# V4 [change] the owed ids a reply leaves unanswered, and those it answers
#             without owing, are named; a reply it cannot read answers nothing
# V6 [change] an answer joins the record it answered only: raised in the same
#             stamp (born), so an id given again after a file
#             is put back never takes the old record's answers or status
# V5 [change] a record's statuses: each stage's latest answer given after the
#             raiser's latest change (named by that change's stamp, so one lost
#             in a put-back never matches), kept apart, never merged; no record
#             carries a verdict or a settled mark (decided with the user,
#             2026-12-05: there are no verdicts)
# V9 [change] (#2678; audit A2: a status, no notes) a stage's "holds" on a
#             record (rec_held) stands while the record is as it was judged:
#             its words said again keep it; new words, a move or a field
#             change do not
# V10 [change] (ADR-067 §7, decided with the user 2026-12-07) a record its
#             check refused counts as judged while it is unchanged — unless the
#             stage answered that finding and the check has not seen the answer
#             yet; once the check judged it again with the answer before it
#             (zb_stage_validator_judged), it counts as judged again; an answer
#             is told apart by what it says, never by its run and try (a try
#             starts at 1 on each dispatch), so the same answer again is seen
# V8 [change] the open findings no stage of the run can take (zb_rec_done_v's
#             third list): a finding whose kind to fix no stage of the run
#             creates, with that kind (#2677 step 4); one a stage takes is not there,
#             nor a closed one
# V7 [change] the done rule (zb_rec_done_v): a record is done when every stage
#             that sees its kind, its raiser aside, has stated its status on it
#             since its latest change, and no open finding names it (one that
#             needs its kind changed, naming no record of that kind, names
#             every one of it, and a not-mine answer re-points it, as routing
#             does); one not
#             done names the stages it waits on — its raiser first, when the
#             record is in a state its kind says the raiser owes a move from
#             (raiser_owes: a requirement in rejudge, audit D2/D3); a finding
#             is open until its raiser closes it; a closed record is neither
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"

print_test_header "every stage's records seen together (#2677, ADR-077)"
setup_test_env "record-view"
# The test stages it writes as, declared as a manifest declares a stage (audit F6).
zb_test_record_stages lens:RL:finding review_lenses:RL:finding,requirement judge:JU:finding

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
# Ids the writers set by name (zb_rec_new_v), declared here for shellcheck.
_c1="" _f1="" _f2="" _r1="" _t1="" _old="" _new="" _d1="" _o4="" _n4="" _bg="" _rr="" _rn=""
_yes() { "$@" && echo yes || echo no; }
TE="$T/records-test.json"; BU="$T/records-build.json"; TA="$T/records-test-author.json"
zb_rec_new_v _f1 "$TE" test finding TELOCK "the lock is not released"
zb_rec_new_v _f2 "$TE" test finding TEFAST "the suite is slower"
zb_rec_new_v _c1 "$BU" build change BUTRAP "release the lock in the trap"
_ans() { local _f="$1" _b="$2" _i="$3" _w="$4" _t="$5" _n="${6:-{\}}"; shift 6
    zb_rec_answer "$_f" "$_b" "$(zb_rec_message engine "$_b" "$_i" "$_i" "$@")" "$_i" "$_w" "$_t" "$_n"; }   # <file> <by> <id> <word> <text> <note> <raiser files…>
_ans "$BU" build "$_f1" fixed "released in the EXIT trap" '{"why": "the trap runs on every exit"}' "$TE"
_ans "$TA" test-author "$_f1" wrong "the test may be wrong too" '{}' "$TE"

# ── V1 ───────────────────────────────────────────────────────────────────────
_v="$(zb_rec_view "$TE" "$BU" "$TA")"; _rc=$?
assert_eq "[V1] every record of every file, in the order the files are given" "0|TELOCK-1 TEFAST-1 BUTRAP-1" "$_rc|$(jq -r '[.[].id] | join(" ")' <<< "$_v")"
assert_eq "[V1] a record keeps its raiser and its own state: answers never change it" "test|open" "$(jq -r '.[0] | "\(.by)|\(.state)"' <<< "$_v")"
assert_eq "[V1] every answer to it from every file, each naming its stage" \
    "build fixed open released in the EXIT trap|test-author wrong open the test may be wrong too" \
    "$(jq -r '.[0].answers | map("\(.by) \(.state) \(.seen) \(.text)") | join("|")' <<< "$_v")"
assert_eq "[V1] an answer keeps its why" "the trap runs on every exit" "$(jq -r '.[0].answers[0].why' <<< "$_v")"
assert_eq "[V1] a record no one answered has none" "[]" "$(jq -c '.[1].answers' <<< "$_v")"
_v2="$(zb_rec_view "$TA" "$BU" "$TE")"
assert_eq "[V1] answers follow the order of the files too" "test-author build" "$(jq -r '[.[] | select(.id == "TELOCK-1") | .answers[].by] | join(" ")' <<< "$_v2")"
_none="$(zb_rec_view "$T/records-none.json")"; _rc=$?
assert_eq "[V1] a file not there yet is a stage with no records" "0|[]" "$_rc|$_none"

# ── V2 ───────────────────────────────────────────────────────────────────────
TE2="$T/records-test-again.json"; zb_rec_new_v _x "$TE2" test finding TEOTHR "a second file of test"
zb_rec_view "$TE" "$TE2" > /dev/null 2> "$T/v2.err"; _rc=$?
assert_eq "[V2] two files of one stage are the caller's fault: rc 3, named" "3|yes" "$_rc|$(_yes grep -q "$TE and $TE2 both hold test's records" "$T/v2.err")"
# #2754: two stages' files that hold their verdicts alone hold no records: no clash.
_vo1="$T/vo-a-output.json"; _vo2="$T/vo-b-output.json"
stage_result_write "$_vo1" pass "a" > /dev/null; stage_result_write "$_vo2" pass "b" > /dev/null
assert_eq "[V2] (setup) each holds its verdict alone" "pass|pass" "$(jq -r .outcome "$_vo1" 2>/dev/null)|$(jq -r .outcome "$_vo2" 2>/dev/null)"
_vo="$(zb_rec_view "$_vo1" "$_vo2" "$TE" 2> "$T/v2v.err")"; _rc=$?
assert_eq "[V2] two files holding a verdict alone: no records, no clash (#2754)" "0|$(jq '.records | length' "$TE")" "$_rc|$(jq 'length' <<< "$_vo" 2>/dev/null)"
# Written under a manifest that, at the time, gave the lens test's prefix.
LN="$T/records-lens.json"
( TEST_TEMP_DIR="$T/alt-px"; zb_test_record_stages review_lenses:TE:finding; zb_rec_new_v _x "$LN" review_lenses finding TEBUGS "a lens using test's prefix" )
zb_rec_view "$TE" "$LN" > /dev/null 2> "$T/v2b.err"; _rc=$?
assert_eq "[V2] two files whose records share a prefix: rc 3, named" "3|yes" "$_rc|$(_yes grep -q "test and review_lenses both give ids starting TE" "$T/v2b.err")"
_bad="$T/records-bad.json"; printf '{not json' > "$_bad"
zb_rec_view "$TE" "$_bad" > /dev/null 2> "$T/v2c.err"; _rc=$?
assert_eq "[V2] a file that cannot be used is rc 2, named, with what to do" "2|yes" "$_rc|$(_yes grep -q "$_bad is not a records file.*zb_rec_check" "$T/v2c.err")"
# An id two files hold: only a file the library did not write can, so one is
# written by hand with a record of another prefix after its own.
_two="$T/records-two.json"; jq -c '.records += [.records[0] | .id = "BUTRAP-1"]' "$TE" > "$_two"
zb_rec_view "$_two" "$BU" > /dev/null 2> "$T/v2e.err"; _rc=$?
assert_eq "[V2] an id two files hold: rc 3, named" "3|yes" "$_rc|$(_yes grep -q "BUTRAP-1 is held by $_two and $BU" "$T/v2e.err")"
printf '' > "$T/records-empty.json"
zb_rec_view "$TE" "$T/records-empty.json" > /dev/null 2> "$T/v2d.err"; _rc=$?
assert_eq "[V2] an empty file is one that cannot be used" "2" "$_rc"

# ── V3 ───────────────────────────────────────────────────────────────────────
_m="$(zb_rec_message engine build "$_f1 $_c1" "$_f1" "$TE" "$BU" "$TA")"; _rc=$?
assert_eq "[V3] a message names sender, receiver, what it carries and owes" \
    '0|engine|build|["TELOCK-1","BUTRAP-1"]|["TELOCK-1"]' "$_rc|$(jq -r '"\(.from)|\(.to)|\(.carries | tojson)|\(.owes | tojson)"' <<< "$_m")"
assert_eq "[V3] and each carried record's state and kind, as the view holds them" \
    '{"TELOCK-1":"open","BUTRAP-1":"open"}|{"TELOCK-1":"finding","BUTRAP-1":"change"}' "$(jq -c '.seen, .kinds' <<< "$_m" | paste -sd '|' -)"
zb_rec_message engine build "TENOPE-1" "" "$TE" > /dev/null 2> "$T/v3.err"; _rc=$?
assert_eq "[V3] an unknown record is refused" "1|yes" "$_rc|$(_yes grep -q 'a message carries no unknown record: TENOPE-1' "$T/v3.err")"
# A kind retired since: the record written by the library under rules that still had it.
_old="$T/rules-old"; mkdir -p "$_old"; cp "$REPO_ROOT"/config/records/*.json "$_old/"; cp "$_old/finding.json" "$_old/lens-note.json"
_uk="$T/records-unknownkind.json"
( TEST_TEMP_DIR="$T/alt-kind"; zb_test_record_stages lens:LN:lens-note )
ZBUILD_PLUGINS_ROOT="$T/alt-kind/rec-plugins" ZBUILD_STAGES_ROOT="$T/alt-kind/stages" ZBUILD_RECORD_RULES="$_old" bash -c 'source "$1"; zb_rec_new_v _x "$2" lens lens-note LNKIND "a kind retired since"' _ "$REPO_ROOT/scripts/lib/record-file.sh" "$_uk"
zb_rec_message engine build "LNKIND-1" "" "$_uk" > /dev/null 2> "$T/v3k.err"; _rc=$?
assert_eq "[V3] a record whose kind the rules lack is not carried: the rules are short of it, rc 3, never a file to put back" "3|yes|no" \
    "$_rc|$(_yes grep -q 'the rules have no kind lens-note (LNKIND-1)' "$T/v3k.err")|$(_yes grep -q 'put back' "$T/v3k.err")"
zb_rec_move "$_uk" lens LNKIND-1 fixed 2> "$T/v3m.err"; _rc=$?
assert_eq "[V3] a move on it says the rules have no such kind" "1|yes" "$_rc|$(_yes grep -q 'the rules have no kind lens-note' "$T/v3m.err")"
zb_rec_field "$_uk" lens LNKIND-1 check '"x"' 2> "$T/v3f.err"; _rc=$?
assert_eq "[V3] so does a field on it" "1|yes" "$_rc|$(_yes grep -q 'the rules have no kind lens-note' "$T/v3f.err")"
_us="$T/records-unknownstate.json"; zb_rec_new_v _x "$_us" lens finding RLSTAT "a state hand-edited"
jq -c '.records[0].state = "weird"' "$_us" > "$_us.x" && mv "$_us.x" "$_us"
zb_rec_message engine build "RLSTAT-1" "" "$_us" > /dev/null 2> "$T/v3s.err"; _rc=$?
assert_eq "[V3] nor a record in a state the rules lack: the file and the rules disagree, rc 3, never a file to put back" "3|yes|no" \
    "$_rc|$(_yes grep -q 'the rules have no state weird for a finding (RLSTAT-1)' "$T/v3s.err")|$(_yes grep -q 'put back' "$T/v3s.err")"
zb_rec_message engine build "$_f1" "$_f2" "$TE" > /dev/null 2> "$T/v3b.err"; _rc=$?
assert_eq "[V3] an owed record the message does not carry is refused" "1|yes" "$_rc|$(_yes grep -q 'a reply may owe only what the message carries: TEFAST-1' "$T/v3b.err")"
_mo="$(zb_rec_message engine test-author "$_c1" "$_c1" "$BU")"; _rc=$?
assert_eq "[V3] another stage may be owed a change: its status on it (every kind is answered holds)" '0|["BUTRAP-1"]' "$_rc|$(jq -c .owes <<< "$_mo")"
_mo="$(zb_rec_message engine build "$_c1" "$_c1" "$BU")"; _rc=$?
assert_eq "[V3] its raiser may be owed it: a move of its own record pays it" '0|["BUTRAP-1"]' "$_rc|$(jq -c .owes <<< "$_mo")"
_m="$(zb_rec_message engine build "$_f1"$'\n'"$_f2" "" "$TE")"
assert_eq "[V3] ids split on a newline as on a space" '["TELOCK-1","TEFAST-1"]' "$(jq -c .carries <<< "$_m")"
( cd "$T" && : > TELOCK-1x && zb_rec_message engine build "TELOCK-*" "" "$TE" > /dev/null 2> "$T/v3c.err" ); _rc=$?
assert_eq "[V3] an id is never a file pattern" "1|yes" "$_rc|$(_yes grep -q 'unknown record: TELOCK-\*' "$T/v3c.err")"
zb_rec_message engine build "$_f1" "" "$TE" "$_bad" > /dev/null 2> "$T/v3d.err"; _rc=$?
assert_eq "[V3] a file that cannot be used is rc 2, as in the view" "2" "$_rc"

# ── V4 ───────────────────────────────────────────────────────────────────────
_m="$(zb_rec_message engine build "$_f1 $_f2" "$_f1 $_f2" "$TE")"
assert_eq "[V4] the owed ids a reply leaves unanswered are named" "TEFAST-1" "$(zb_rec_unanswered "$_m" '{"answers": [{"id": "TELOCK-1"}]}')"
assert_eq "[V4] the ids it answers without owing are named" "TEXTRA-1" "$(zb_rec_unowed "$_m" '{"answers": [{"id": "TELOCK-1"}, {"id": "TEXTRA-1"}]}')"
_esc="$(printf '\033]52;c;Zm9v\007')"
assert_eq "[V4] only text in an id's form is printed as an id: control sequences in a reply's ids are not" "TEXTRA-1" \
    "$(zb_rec_unowed "$_m" "$(jq -cn --arg e "$_esc" '{answers: [{id: "TELOCK-1"}, {id: "TEXTRA-1"}, {id: $e}]}')")"
for _bm in '{}' '{"owes": "TELOCK-1"}' '{"owes": [1]}' '[]' '"x"'; do
    zb_rec_unanswered "$_bm" '{"answers": []}' > /dev/null 2> "$T/v4b.err"; _rc=$?
    assert_eq "[V4] a message that is not one zb_rec_message makes ($_bm) is refused, never read as owing nothing" "1|yes" "$_rc|$(_yes grep -q 'make it with zb_rec_message' "$T/v4b.err")"
done
assert_eq "[V4] an id with a trailing newline is no id" "" "$(zb_rec_unowed "$_m" '{"answers": [{"id": "TEXTRA-1\n"}]}')"
zb_rec_unowed "$_m" 'not json' > /dev/null 2> "$T/v4u.err"; _rc=$?
assert_eq "[V4] zb_rec_unowed refuses a reply it cannot read" "1|yes" "$_rc|$(_yes grep -q 'a reply it cannot read' "$T/v4u.err")"
for _bm in '{"carries": ["TELOCK-1"]}' '{"owes": "TELOCK-12"}' 'nope' '{"owes": [1]}' '[]' '"x"'; do
    zb_rec_unowed "$_bm" '{"answers": [{"id": "TELOCK-1"}]}' > /dev/null 2> "$T/v4c.err"; _rc=$?
    assert_eq "[V4] zb_rec_unowed refuses a message that is not one zb_rec_message makes ($_bm)" "1|yes" "$_rc|$(_yes grep -q 'make it with zb_rec_message' "$T/v4c.err")"
done
_out="$(zb_rec_unanswered "$_m" 'not json' 2> "$T/v4.err")"; _rc=$?
assert_eq "[V4] a reply it cannot read answers nothing: every owed id, and rc 1" "1|TELOCK-1 TEFAST-1" "$_rc|$_out"

# ── V5 ───────────────────────────────────────────────────────────────────────
TA2="$T/records-ta2.json"; TS="$T/records-ts.json"; QA="$T/records-qa.json"
zb_rec_new_v _t1 "$TA2" test-author test TAFILE "the lock test" '{"file": "tests/lock-test.sh"}'
IN5="$T/records-in5.json"; zb_rec_new_v _r1 "$IN5" intake requirement RQREQQ "a requirement held here for the case"
assert_eq "[V5] no answer yet: no status" "[]" "$(zb_rec_view "$TA2" | jq -c '.[0].statuses')"
_ans "$TS" test "$_t1" holds "looked at it" '{}' "$TA2"
ZBUILD_STAGE_TRY=2 _ans "$TS" test "$_t1" holds "looked again" '{}' "$TA2"
_v5="$(zb_rec_view "$TA2" "$IN5" "$TS" "$QA")"
assert_eq "[V5] the stage's latest status, with who gave it, the run and the try" '[{"state":"holds","by":"test","run":"run-a","try":2}]' \
    "$(jq -c '.[0].statuses' <<< "$_v5")"
assert_eq "[V5] the raiser's own state is kept beside it" "written" "$(jq -r '.[0].state' <<< "$_v5")"
assert_eq "[V5] no record carries a verdict or a settled mark any more" "no" "$(jq -r 'if any(.[]; has("verdicts") or has("settled")) then "yes" else "no" end' <<< "$_v5")"
_ans "$QA" issue-acceptance "$_r1" holds "checked" '{}' "$IN5"
assert_eq "[V5] another stage's status on it" "holds|issue-acceptance" "$(zb_rec_view "$TA2" "$IN5" "$TS" "$QA" | jq -r '.[1] | "\(.statuses[0].state)|\(.statuses[0].by)"')"
# A move by the raiser (re-judging after the issue changed) voids the statuses
# given before it: they stay as answers, but the record must be looked at again.
zb_rec_move "$IN5" intake "$_r1" rejudge
assert_eq "[V5] after the raiser moves it, an older status no longer counts; the answer is kept" "rejudge|[]|yes" \
    "$(zb_rec_view "$TA2" "$IN5" "$TS" "$QA" | jq -r '.[1] | "\(.state)|\(.statuses | tojson)|\(if any(.answers[]; .state == "holds") then "yes" else "no" end)"')"
zb_rec_move "$IN5" intake "$_r1" open
assert_eq "[V5] moved back to open, the old status still does not count" "[]" "$(zb_rec_view "$TA2" "$IN5" "$TS" "$QA" | jq -c '.[1].statuses')"
_ans "$QA" issue-acceptance "$_r1" holds "checked again" '{}' "$IN5"
assert_eq "[V5] a status given since counts again" "holds" "$(zb_rec_view "$TA2" "$IN5" "$TS" "$QA" | jq -r '.[1].statuses[0].state')"
zb_rec_field "$IN5" intake "$_r1" tag '"added after the status"'
assert_eq "[V5] a field the raiser fills after a status voids it too" "[]" "$(zb_rec_view "$TA2" "$IN5" "$TS" "$QA" | jq -c '.[1].statuses')"
_ans "$QA" issue-acceptance "$_r1" holds "checked with its tag" '{}' "$IN5"
zb_rec_field "$IN5" intake "$_r1" tag '"added after the status"'
assert_eq "[V5] a field set to the value it holds changes nothing: the status stands" "holds" "$(zb_rec_view "$TA2" "$IN5" "$TS" "$QA" | jq -r '.[1].statuses[0].state')"
# Two stages' statuses: kept apart, whatever order the files come in.
BD="$T/records-bd.json"; TB="$T/records-tb.json"; DS="$T/records-ds.json"
zb_rec_new_v _d1 "$DS" design design-part DSSTEP "step one"
_ans "$BD" build "$_d1" holds "built" '{}' "$DS"
_ans "$TB" test-author "$_d1" holds "the tests agree" '{}' "$DS"
assert_eq "[V5] both stages' statuses kept apart, in either file order" "build:holds test-author:holds|build:holds test-author:holds" \
    "$(zb_rec_view "$DS" "$BD" "$TB" | jq -r '.[0] | [.statuses[] | "\(.by):\(.state)"] | join(" ")')|$(zb_rec_view "$DS" "$TB" "$BD" | jq -r '.[0] | [.statuses[] | "\(.by):\(.state)"] | join(" ")')"
zb_rec_apply "$DS" design "[{\"op\": \"note\", \"id\": \"$_d1\", \"at\": \"proposed\", \"note\": {\"text\": \"still proposed\"}}]" > /dev/null
assert_eq "[V5] a note by the raiser is no move: the statuses stand" "build:holds test-author:holds" "$(zb_rec_view "$DS" "$BD" "$TB" | jq -r '.[0] | [.statuses[] | "\(.by):\(.state)"] | join(" ")')"

# An answer keeps the state its stage was shown, whatever it is.
zb_rec_move "$TE" test "$_f2" confirmed
_ans "$BU" build "$_f2" fixed "seen confirmed" '{}' "$TE"
assert_eq "[V6] an answer keeps the state its stage was shown, not the kind's first" "confirmed" "$(jq -r '.answers[-1].seen' "$BU")"

TA4="$T/records-ta4.json"; TS4="$T/records-ts4.json"
zb_rec_new_v _x "$TA4" test-author test TATXTA "first"; cp "$TA4" "$T/ta4.saved"
_t60="$(printf 'x%.0s' $(seq 1 70))"
zb_rec_new_v _o4 "$TA4" test-author test TATXTA "${_t60}A"
_ans "$TS4" test "$_o4" holds "looked at it" '{}' "$TA4"
cp "$T/ta4.saved" "$TA4"; zb_rec_new_v _n4 "$TA4" test-author test TATXTA "${_t60}B"
assert_eq "[V6] an id given again with a text that differs only after character 60 takes no old status" "$_o4|[]" \
    "$_n4|$(zb_rec_view "$TA4" "$TS4" | jq -c --arg i "$_n4" '.[] | select(.id == $i) | .statuses')"

_big="$T/records-big.json"; zb_rec_new_v _bg "$_big" test finding TEBIGG "$(printf 'y%.0s' $(seq 1 5000))"
assert_eq "[V6] a message names each carried record by its stamp: it does not grow with the record's text" "yes" \
    "$( (( $(zb_rec_message engine build "$_bg" "" "$_big" | wc -c) < 600 )) && echo yes || echo no)"

# A note after a move: statuses voided by the move stay voided, and one given
# after the move stands.
IN2="$T/records-in2.json"; JD2="$T/records-jd2.json"
zb_rec_new_v _rn "$IN2" intake requirement RQNOTE "a requirement"
_ans "$JD2" judge "$_rn" holds "checked" '{}' "$IN2"; zb_rec_move "$IN2" intake "$_rn" rejudge
zb_rec_apply "$IN2" intake "[{\"op\": \"note\", \"id\": \"$_rn\", \"at\": \"rejudge\", \"note\": {\"text\": \"looking again\"}}]" > /dev/null
assert_eq "[V5] a note after a move does not bring back the statuses the move voided" "[]" "$(zb_rec_view "$IN2" "$JD2" | jq -c '.[0].statuses')"
_ans "$JD2" judge "$_rn" holds "checked again" '{}' "$IN2"
zb_rec_apply "$IN2" intake "[{\"op\": \"note\", \"id\": \"$_rn\", \"at\": \"rejudge\", \"note\": {\"text\": \"seen\"}}]" > /dev/null
assert_eq "[V5] a status given after the move stands through a later note" "holds" "$(zb_rec_view "$IN2" "$JD2" | jq -r '.[0].statuses[0].state')"
_pipe="$T/records-pipe.json"; mkfifo "$_pipe"
zb_rec_view "$TE" "$_pipe" > /dev/null 2> "$T/v2p.err"; _rc=$?
assert_eq "[V2] a pipe among the files: rc 2, move it aside" "2|yes" "$_rc|$(_yes grep -q 'records-pipe.json is not a plain file: move it aside' "$T/v2p.err")"

# A move lost in a put-back never comes back: an answer names the stamp of the
# move it judged, not a count of moves.
IR="$T/records-ir.json"; JD="$T/records-jd.json"
zb_rec_new_v _rr "$IR" intake requirement RQBACK "a requirement"; zb_rec_move "$IR" intake "$_rr" rejudge; cp "$IR" "$T/ir.saved"
zb_rec_move "$IR" intake "$_rr" open; _ans "$JD" judge "$_rr" holds "checked" '{}' "$IR"
zb_rec_move "$IR" intake "$_rr" rejudge; cp "$T/ir.saved" "$IR"; zb_rec_move "$IR" intake "$_rr" open
assert_eq "[V5] after a put-back and the same number of moves again, the old status still does not count" "[]" \
    "$(zb_rec_view "$IR" "$JD" | jq -c '.[0].statuses')"

# ── V6 ───────────────────────────────────────────────────────────────────────
# A file put back from its saved copy gives an id again: an answer to the old
# record must not become the new one's, nor its status.
TA3="$T/records-ta3.json"; TS3="$T/records-ts3.json"
zb_rec_new_v _x "$TA3" test-author test TATSTA "the first test"; cp "$TA3" "$T/ta3.saved"
zb_rec_new_v _old "$TA3" test-author test TATSTA "a test the snapshot never saw"
_ans "$TS3" test "$_old" holds "looked at it" '{}' "$TA3"
cp "$T/ta3.saved" "$TA3"
zb_rec_new_v _new "$TA3" test-author test TATSTA "a new test, never run"
_v6="$(zb_rec_view "$TA3" "$TS3")"
assert_eq "[V6] the id is given again, but the old answer and its status stay off the new record" "$_old|[]|[]" \
    "$_new|$(jq -c --arg i "$_new" '.[] | select(.id == $i) | .answers' <<< "$_v6")|$(jq -c --arg i "$_new" '.[] | select(.id == $i) | .statuses' <<< "$_v6")"
assert_eq "[V6] the message names the record it carries by its stamp" "yes" \
    "$(_yes test "$(zb_rec_message engine test "$_new" "" "$TA3" | jq -r --arg i "$_new" '.of[$i]')" == "$(jq -r --arg i "$_new" '.records[] | select(.id == $i) | .born' "$TA3")")"

# ── V7 ───────────────────────────────────────────────────────────────────────
# The done rule (decided with the user, 2026-12-05). Seen by: each kind and the
# stages of the run that see it, made by its writer (zb_records_seen_v) from
# the stages' manifests.
_seen_plg() {   # <dir> <id:kinds>… — a fixture plugins folder: each stage's manifest, seeing those kinds
    local _d="$1" _s; shift
    for _s in "$@"; do mkdir -p "$_d/agent/${_s%%:*}"
        printf 'id: %s\nkind: agent\nrecords:\n  sees: [%s]\n' "${_s%%:*}" "${_s#*:}" > "$_d/agent/${_s%%:*}/manifest.yaml"; done
        zb_test_stage_of "$_d/agent/${_s%%:*}/manifest.yaml"
}
PLG7="$T/plugins7"; _seen_plg "$PLG7" intake:requirement design:requirement test-author:requirement build:finding
IN7="$T/r7-intake.json"; DE7="$T/r7-design.json"; TA7="$T/r7-ta.json"; TE7="$T/r7-test.json"
_q1="" _q2="" _q3="" _fi=""
zb_rec_new_v _q1 "$IN7" intake requirement RQFLAG "add a flag"
zb_rec_new_v _q2 "$IN7" intake requirement RQBOTH "print its value"
zb_rec_new_v _q3 "$IN7" intake requirement RQGONE "a requirement taken back"; zb_rec_move "$IN7" intake "$_q3" removed
SEEN7=""; zb_records_seen_v SEEN7 "$PLG7" design test-author intake build
_done7() { local _d _w _n; zb_rec_done_v _d _w _n "$SEEN7" "" "$IN7" "$DE7" "$TA7" "$TE7" || { echo "rc $?"; return; }; printf '%s|%s' "$(echo $_d)" "$(echo "${_w//$'\n'/;}")"; }
assert_eq "[V7] no stage has stated its status: nothing done, each waits on the stages that see its kind, its raiser aside; a removed one is neither" \
    "|RQFLAG-1 design test-author;RQBOTH-1 design test-author" "$(_done7)"
_ans "$DE7" design "$_q1" holds "checked" '{}' "$IN7"
assert_eq "[V7] one stage has stated it: it waits on the other" "|RQFLAG-1 test-author;RQBOTH-1 design test-author" "$(_done7)"
_ans "$TA7" test-author "$_q1" holds "checked" '{}' "$IN7"
assert_eq "[V7] every stage that sees its kind has stated it since its latest change: done" "RQFLAG-1|RQBOTH-1 design test-author" "$(_done7)"
zb_rec_move "$IN7" intake "$_q1" rejudge
assert_eq "[V7] a change starts it over; in a state its raiser owes a move from (rejudge), it waits on its raiser too (audit D2/D3)" \
    "|RQFLAG-1 intake design test-author;RQBOTH-1 design test-author" "$(_done7)"
zb_rec_move "$IN7" intake "$_q1" open
_ans "$DE7" design "$_q1" holds "checked again" '{}' "$IN7"; _ans "$TA7" test-author "$_q1" holds "checked again" '{}' "$IN7"
zb_rec_new_v _fi "$TE7" test finding TEFLAG "the flag's test fails" "$(jq -cn --arg i "$_q1" '{about: $i, fix: "requirement"}')"
assert_eq "[V7] an open finding that names it keeps it from done, and the finding is open itself" "|RQBOTH-1 design test-author" "$(_done7)"
_ans "$DE7" design "$_fi" fixed "fixed" '{}' "$TE7"
assert_eq "[V7] another stage's answer does not close a finding: still not done" "|RQBOTH-1 design test-author" "$(_done7)"
zb_rec_move "$TE7" test "$_fi" closed
assert_eq "[V7] its raiser closes the finding: the record is done, and a closed finding is neither" "RQFLAG-1|RQBOTH-1 design test-author" "$(_done7)"
zb_records_seen_v SEEN7 "$PLG7" build
assert_eq "[V7] a kind no stage of the run sees waits on none: done once no open finding names it" "RQFLAG-1 RQBOTH-1|" "$(_done7)"
zb_records_seen_v SEEN7 "$PLG7"
assert_eq "[V7] nothing seen by any stage: the same" "RQFLAG-1 RQBOTH-1|" "$(_done7)"
_fk=""; zb_rec_new_v _fk "$TE7" test finding TEKIND "a requirement must change" "$(jq -cn --arg i "$_q2" '{about: $i, fix: "requirement"}')"
assert_eq "[V7] an open finding holds back only the record it is about (audit D5, A2)" "RQFLAG-1|" "$(_done7)"
zb_rec_move "$TE7" test "$_fk" closed
_fn=""; zb_rec_new_v _fn "$TE7" test finding TENMIN "the flag's test cannot pass" "$(jq -cn --arg i "$_q1" '{about: $i, fix: "test"}')"
_ans "$DE7" design "$_fn" not-mine "the requirement must change" '{"fix": "requirement"}' "$TE7"
assert_eq "[V7] a not-mine answer re-points who acts, not what it holds back: only the record it is about (audit D5)" "RQBOTH-1|" "$(_done7)"
# (review on #2725) An entry's kind is who acts, not what it holds back: a
# change entry about a requirement holds back that requirement, not every
# change record of the run.
zb_rec_move "$TE7" test "$_fn" closed
BU7="$T/v7b/artifacts"; mkdir -p "$BU7"; _ch7="$(zb_test_change_record "$BU7" core/flag.sh)"
_fc=""; zb_rec_new_v _fc "$TE7" test finding TECHNG "the flag is not added" "$(jq -cn --arg i "$_q1" '{about: $i, fix: "change"}')"
_d7b=""; _w7b=""; _n7b=""; zb_rec_done_v _d7b _w7b _n7b "$SEEN7" "" "$IN7" "$DE7" "$TA7" "$TE7" "$BU7/build-output.json"
assert_eq "[V7] a finding about a requirement, the change to fix, holds back that requirement, not the run's change records (audit D5)" \
    "$_ch7 RQBOTH-1" "$(printf '%s\n' $_d7b | sort | paste -sd' ' -)"

# ── V8 ───────────────────────────────────────────────────────────────────────
PLG8="$T/plugins8"
for _s in test-author:TA:test build:BU:change test:TE:finding; do
    mkdir -p "$PLG8/agent/${_s%%:*}"; _r="${_s#*:}"
    printf 'id: %s\nid_prefix: %s\nkind: agent\nrecords:\n  creates: [%s]\n' "${_s%%:*}" "${_r%%:*}" "${_r#*:}" > "$PLG8/agent/${_s%%:*}/manifest.yaml"
    zb_test_stage_of "$PLG8/agent/${_s%%:*}/manifest.yaml"
done
MK8=""; zb_records_makers_v MK8 "$PLG8" test-author build test
TE8="$T/r8-test.json"; _g1="" _g2="" _g3=""
zb_rec_new_v _g1 "$TE8" test finding TEDSGN "no design part covers it" '{"about": "DSSTEP-1", "fix": "design-part"}'
zb_rec_new_v _g2 "$TE8" test finding TETEST "no test proves it" '{"about": "DSSTEP-1", "fix": "test"}'
zb_rec_new_v _g3 "$TE8" test finding TEGONE "closed, no design part" '{"about": "DSSTEP-1", "fix": "design-part"}'; zb_rec_move "$TE8" test "$_g3" closed
_d8="" _w8="" _n8=""; zb_rec_done_v _d8 _w8 _n8 "" "$MK8" "$TE8"; _rc=$?
assert_eq "[V8] an open finding whose fix no stage of the run creates is named, with them; one a stage takes is not, nor a closed one" \
    "0|$_g1 design-part" "$_rc|$_n8"

# ── V9 ───────────────────────────────────────────────────────────────────────
_c9=""; BU9="$T/records-build-9.json"; zb_rec_new_v _c9 "$BU9" build change BUSTEP "not needed: the old code reads it"
zb_rec_apply "$BU9" build '[{"op":"move","id":"'"$_c9"'","to":"done","at":"open"}]' > /dev/null
_held() { jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'. as $d | .records[0] | if rec_held($d; "validator:") then "held" else "not" end' "$BU9"; }
_note9() { zb_rec_apply "$BU9" build '[{"op":"reword","id":"'"$_c9"'","at":"done","note":{"text":"'"$1"'"}}]' > /dev/null; }
_hold9() { zb_rec_answer "$BU9" build "$(zb_rec_message engine build "$_c9" "" "$BU9")" "$_c9" holds "checked" > /dev/null; }
_hold9
assert_eq "[V9] its stage's holds: held" "held" "$(_held)"
_note9 "not needed: the old code reads it"
assert_eq "[V9] its words said again keep it" "held" "$(_held)"
_note9 "not needed: the tests pass"
assert_eq "[V9] new words do not" "not" "$(_held)"
_hold9
zb_rec_apply "$BU9" build '[{"op":"field","id":"'"$_c9"'","field":"quote","value":"x | y"}]' > /dev/null
assert_eq "[V9] ...nor does a field change" "not" "$(_held)"

# ── V10 ──────────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
_c10="" _f10=""; BU10="$T/records-build-10.json"
zb_rec_new_v _c10 "$BU10" build change BUSTEP "the lock released in the trap" '{"step":"DSSTEP-1"}'
zb_rec_apply "$BU10" build '[{"op":"move","id":"'"$_c10"'","to":"done","at":"open"}]' > /dev/null
_lm10="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[0] | rec_lastmove' "$BU10")"
zb_rec_new_v _f10 "$BU10" build finding BUCHCK "step DSSTEP-1 is not done" '{"type":"own-check","check":"validator:step","about": "'"$_c10"'", "fix": "change"}'
_held10() { jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'. as $d | .records[0] | if rec_held($d; "validator:") then "held" else "not" end' "$BU10"; }
# What the step check raised: the finding's claim, by the library's own f_claim (audit A2).
_seen10() { zb_stage_validator_judged "$BU10" build "validator:" "$(jq "${ZB_REC_RULES_ARGS[@]}" -c "$ZB_REC_JQ"'[.records[] | select(.kind == "finding") | {about: .fields.about, check: .fields.check, claim: f_claim}]' "$BU10")"; }
_seen10   # the check judged the change and refused it, by the writer
assert_eq "[V10] refused and unchanged: judged" "held" "$(_held10)"
zb_rec_answer "$BU10" build "$(zb_rec_message engine build "$_c10 $_f10" "" "$BU10")" "$_f10" wrong "the step is done: the trap releases it" '{}' "$BU10" > /dev/null
assert_eq "[V10] ...answered by the stage, the check has not seen the answer: not judged" "not" "$(_held10)"
_seen10
assert_eq "[V10] ...once the check judged it again with the answer before it: judged" "held" "$(_held10)"
# The same run and try in a later round (the try starts at 1 on each dispatch).
zb_rec_answer "$BU10" build "$(zb_rec_message engine build "$_c10 $_f10" "" "$BU10")" "$_f10" wrong "a new reason the check has not seen" '{}' "$BU10" > /dev/null
assert_eq "[V10] a new answer in the same run and try, the check has not seen it: not judged" "not" "$(_held10)"
_seen10
zb_rec_answer "$BU10" build "$(zb_rec_message engine build "$_c10 $_f10" "" "$BU10")" "$_f10" wrong "a new reason the check has not seen" '{}' "$BU10" > /dev/null
assert_eq "[V10] ...the same answer again, already seen: judged (not asked again)" "held" "$(_held10)"

print_test_results
