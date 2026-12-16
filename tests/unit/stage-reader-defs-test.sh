#!/usr/bin/env bash
# tests/unit/stage-reader-defs-test.sh — each stage's reader says, as jq
# definitions, which of its records are which (decided with the user
# 2026-12-07; ADR-077 amendment): another stage puts them in its own jq
# program, so reading them costs no process of its own. Records are made with
# the writer's own code (zb_rec_new_v, zb_rec_move).
#
# RD1 [change] the requirement reader (ZB_REQUIREMENT_JQ): rq (a requirement), rq_open (open
#             or to be judged again), rq_listed (rq_open and not a limit); the
#             issue-text reader (ZB_ISSUE_TEXT_JQ): it_current (the text in force)
# RD2 [change] the design-part reader (ZB_DESIGN_PART_JQ): dp (a design part)
# RD3 [change] the change reader (ZB_CHANGE_JQ): ch (a change)
# RD4 [change] the test reader (ZB_TEST_JQ): ts (a test)
# Named by kind, never by stage: a stage names no other stage (ADR-055 §1).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/stage-readers.sh
source "$REPO_ROOT/scripts/lib/stage-readers.sh"
print_test_header "each stage's reader says which of its records are which (#2678)"
setup_test_env "stage-reader-defs"
unset ZBUILD_STAGE_READERS ZBUILD_PLUGINS_ROOT 2>/dev/null || true
export ZBUILD_RUN_ID=rd ZBUILD_STAGE_TRY=1

# One records file per stage: a stage writes only its own.
F="$TEST_TEMP_DIR/intake-records.json"
_n() { local _o="" _f="$TEST_TEMP_DIR/$1-records.json"; zb_rec_new_v _o "$_f" "$@" >/dev/null 2>&1; printf '%s' "$_o"; }
r_open="$(_n intake requirement RQOPEN "it opens")"
r_limit="$(_n intake requirement RQLIMT "Do not close" '{"limit": true}')"
r_gone="$(_n intake requirement RQGONE "it went")"; zb_rec_move "$F" intake "$r_gone" removed >/dev/null 2>&1
r_again="$(_n intake requirement RQAGIN "judge it again")"; zb_rec_move "$F" intake "$r_again" rejudge >/dev/null 2>&1
# The issue's texts are hydrate's (audit D2/D3).
t_now="$(_n hydrate issue-text HYTEXT "the text" '{"type": "body", "form": "body", "parts": []}')"
t_old="$(_n hydrate issue-text HYOLDT "an old text" '{"type": "body", "form": "body", "parts": []}')"; zb_rec_move "$TEST_TEMP_DIR/hydrate-records.json" hydrate "$t_old" superseded >/dev/null 2>&1
d_one="$(_n design design-part DSONE "a part" '{"type": "decision"}')"
c_one="$(_n build change BUONE "a change" '{"type": "step-work", "step": "DSONE-1", "files": ["a.sh"]}')"
s_one="$(_n test-author test TAONE "a test" '{"type": "test-file", "file": "t.sh", "requirements": []}')"
for _v in r_open r_limit r_gone r_again t_now t_old d_one c_one s_one; do
    [[ -n "${!_v}" ]] || { assert_fail "[RD] the writer made $_v" "zb_rec_new_v made nothing"; }
done
_ids() { jq -rs "$1"'[.[].records[] | select('"$2"') | .id] | join(" ")' "$TEST_TEMP_DIR"/*-records.json 2>/dev/null; }

print_test_section "RD1: intake's"
zb_reader_load requirement; assert_eq "[RD1] intake's reader loads for a requirement" "0" "$?"
assert_eq "[RD1] rq: every requirement" "$r_open $r_limit $r_gone $r_again" "$(_ids "${ZB_REQUIREMENT_JQ:-}" rq)"
assert_eq "[RD1] rq_open: open or to be judged again" "$r_open $r_limit $r_again" "$(_ids "${ZB_REQUIREMENT_JQ:-}" rq_open)"
assert_eq "[RD1] rq_listed: ...and not a limit" "$r_open $r_again" "$(_ids "${ZB_REQUIREMENT_JQ:-}" rq_listed)"
zb_reader_load issue-text; assert_eq "[RD1] hydrate's reader loads for an issue text" "0" "$?"
assert_eq "[RD1] it_current: the issue text in force, never a superseded one" "$t_now" "$(_ids "${ZB_ISSUE_TEXT_JQ:-}" it_current)"

print_test_section "RD2–RD4: design's, build's, test-author's"
zb_reader_load design-part; assert_eq "[RD2] dp: a design part" "$d_one" "$(_ids "${ZB_DESIGN_PART_JQ:-}" dp)"
zb_reader_load change; assert_eq "[RD3] ch: a change" "$c_one" "$(_ids "${ZB_CHANGE_JQ:-}" ch)"
zb_reader_load test; assert_eq "[RD4] ts: a test" "$s_one" "$(_ids "${ZB_TEST_JQ:-}" ts)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
