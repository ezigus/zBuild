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

cleanup_test_env
print_test_results
exit $((FAIL > 0))
