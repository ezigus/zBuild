#!/usr/bin/env bash
# tests/unit/owed-status-test.sh — every stage that sees a kind owes its status
# on each record of it shown in full (ADR-077, decided with the user
# 2026-12-14): the shared reply reader asks it again for one it left out, and a
# finding excuses only the record it is about.
#
# Why: the owed status was checked only in the lenses' and issue-acceptance's
# own rules, and any one finding excused every owed status; build, test-author,
# design, issue-check and the test stage were never asked again, so a record
# they skipped kept the loop going a whole round.
#
# OS1 [change] build is shown design's part (build sees design-part) and
#     replies with no status on it: a problem naming it, so it is asked again
# OS2 [change] its status on it: no problem
# OS3 [change] a finding about the part instead: no problem
# OS4 [change] a finding about another record: the part is still owed
# OS5 [change] a finding whose about the stage's hold fills in (a lens's, from
#     its quote) excuses the record the hold names: the take writes it, asked once
# OS6 [change] ...and a hold that names another record leaves the part owed:
#     the take asks again, naming it
# OS7 [change] an open finding of its own, raised before, about a part: that
#     part is not due again while the finding stands; the other still is
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"
print_test_header "every stage owes its status on what it sees (ADR-077)"
setup_test_env "owed-status"

T="$(cd "$TEST_TEMP_DIR" && pwd)"; A="$T/artifacts"; mkdir -p "$A"
export ZBUILD_RUN_ID="run-o" ZBUILD_STAGE_TRY=1 ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
unset ZBUILD_STAGE_RECORDS
# The run's who-sees-what and makers, as the engine makes them from its stages' files.
ZBUILD_RECORDS_SEEN="" ZBUILD_RECORDS_MAKERS=""
zb_records_seen_v ZBUILD_RECORDS_SEEN "$ZBUILD_PLUGINS_ROOT" "$REPO_ROOT/config/stages/design.yaml" "$REPO_ROOT/config/stages/build.yaml"
zb_records_makers_v ZBUILD_RECORDS_MAKERS "$ZBUILD_PLUGINS_ROOT" "$REPO_ROOT/config/stages/design.yaml" "$REPO_ROOT/config/stages/build.yaml"
export ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
_dp="" _rq=""
zb_rec_new_v _dp "$A/design-records.json" design design-part DSFLAG "read the flag once" '{"type": "decision"}' > /dev/null
zb_rec_new_v _rq "$A/design-records.json" design design-part DSHELP "print help on -h" '{"type": "decision"}' > /dev/null
ST='{"by":"build","prefix":"BU","creates":["finding","change"]}'
_msg="" _files=()
zb_stage_msg_v _msg _files build "$REPO_ROOT/config/stages/build.yaml" "$A/build-records.json"
_probs() { local _o="" _p=""; zb_rec_reply_ops_v _o _p "$A/build-records.json" "$_msg" "$ST" "$1"; printf '%s' "$_p"; }
_owed() { if grep -qF "$1 is owed your status" <<< "$2"; then echo yes; else echo no; fi; }
_fnd() { printf 'BUFLAG: open — %s\ntype: own-check\nabout: %s\nfix: design-part\ncheck: the step\nquote: core/x.sh | x' "$2" "$1"; }

assert_eq "[OS1] (fixture) both parts are due build's status" "$_dp $_rq" "$(jq -r '.due | join(" ")' <<< "$_msg")"
_p1="$(_probs "LOOP_COMPLETE")"
assert_eq "[OS1] no status on a part it sees: asked again, naming it" "yes|yes" "$(_owed "$_dp" "$_p1")|$(_owed "$_rq" "$_p1")"
_p2="$(_probs "$_dp: holds — read once in main"$'\n'"$_rq: holds — -h prints it")"
assert_eq "[OS2] its status on each: nothing owed" "no|no" "$(_owed "$_dp" "$_p2")|$(_owed "$_rq" "$_p2")"
_p3="$(_probs "$(_fnd "$_dp" "the part reads it twice")"$'\n\n'"$_rq: holds — -h prints it")"
assert_eq "[OS3] a finding about the part instead: nothing owed" "no|no" "$(_owed "$_dp" "$_p3")|$(_owed "$_rq" "$_p3")"
_p4="$(_probs "$(_fnd "$_rq" "help is not asked for")")"
assert_eq "[OS4] a finding about another record: the part is still owed" "yes|no" "$(_owed "$_dp" "$_p4")|$(_owed "$_rq" "$_p4")"

# A stand-in hold as a lens's: each new finding is about the record named in
# _HOLD_ABOUT (a lens reads it off its quote).
_hold() { _ZB_REC_HOLD_OPS="$(jq -c --arg a "$_HOLD_ABOUT" 'map(if .op == "new" then .fields.about = $a else . end)' <<< "$1")"; }
_ask() { printf x >> "$T/calls"; printf 'BUFLAG: open — the part reads it twice\ntype: own-check\nfix: design-part\ncheck: the step\nquote: core/x.sh | x\n\n%s: holds — -h prints it' "$_rq"; }
_take() { : > "$T/calls"; zb_rec_reply_take "$A/build-records.json" "$_msg" "$ST" _ask "the prompt" _hold > /dev/null 2>&1; _tk="$?|$(wc -c < "$T/calls" | tr -d ' ')"; }
_HOLD_ABOUT="$_dp"; _take; _o5="$_tk"
assert_eq "[OS5] the hold names the part: written, asked once" "0|1" "$_o5"
assert_eq "[OS5] ...the finding is about the part" "$_dp" "$(jq -r '[.records[] | select(.kind == "finding")][0].fields.about' "$A/build-records.json")"
mv "$A/build-records.json" "$T/os5-records.json"
_HOLD_ABOUT="$_rq"; _take; _o6="$_tk"
assert_eq "[OS6] the hold names another record: asked again, then unusable" "2|2" "$_o6"
assert_eq "[OS6] ...naming the part" "yes" "$(_owed "$_dp" "$_ZB_REC_TAKE_WHY")"

_f7=""; zb_rec_new_v _f7 "$A/build-records.json" build finding BUSEEN "the part reads it twice" \
    "$(jq -cn --arg a "$_dp" '{about: $a, fix: "design-part"}')" > /dev/null
_m7="" _fl7=(); zb_stage_msg_v _m7 _fl7 build "$REPO_ROOT/config/stages/build.yaml" "$A/build-records.json"
assert_eq "[OS7] its own open finding about the part: only the other is due" "$_rq" "$(jq -r '.due | join(" ")' <<< "$_m7")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
