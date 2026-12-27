#!/usr/bin/env bash
# tests/unit/own-record-lists-test.sh — audit F30 (#2745, decided with the user
# 2026-12-15): the short lists a stage is shown of its own records that are no
# longer open (ADR-077).
#
# [F30] "Removed, never bring back": only records in a state its kind file
#       declares gone (removed, superseded)
# [F30] "Done, leave as is": its finished changes
# [F30] "Judged wrong — raise again only with new evidence": its overturned
#       findings, each with the check's reason, so a wrong finding is not
#       raised again round after round
# [F30] a fixed (closed) finding is on no list: a problem that comes back is
#       raised again, as a new record (D-3)
# [F30] each list shows at most 40, then how many more
# [F30] every kind file declares its gone states, each one of its closed
#       states; the rules check refuses one that does not
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage's lists of its own closed records (audit F30)"
setup_test_env "own-record-lists"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
# shellcheck source=../../scripts/lib/record-check.sh
source "$REPO_ROOT/scripts/lib/record-check.sh"

_no() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "unexpected: $3"; else assert_pass "$1"; fi; }
A="$TEST_TEMP_DIR/art"; mkdir -p "$A"
BU="$A/build-output.json" RQ="$A/intake-output.json"
MK="change:build finding:build requirement:intake @BU:build @RQ:intake"

# build: a change done, a finding overturned, one fixed.
_cd="" _fw="" _ff=""
zb_rec_new_v _cd "$BU" build change BUSTEP "add the flag" '{"step": "1"}'
zb_rec_move "$BU" build "$_cd" "done" > /dev/null
zb_rec_new_v _fw "$BU" build finding BUFIND "the flag is never read" '{"about": "DSSTEP-1", "fix": "change"}'
zb_rec_move "$BU" build "$_fw" overturned '{"text": "the reader takes it at start-up"}' > /dev/null
zb_rec_new_v _ff "$BU" build finding BUFIND "the flag has no help line" '{"about": "DSSTEP-1", "fix": "change"}'
zb_rec_move "$BU" build "$_ff" closed > /dev/null

_B=""; zb_rec_render_sections_v _B build "" "$MK" "" "" "" "$BU"
assert_contains "[F30] a finished change: Done, leave as is" "$_B" "Done, leave as is: $_cd"
assert_contains "[F30] an overturned finding: judged wrong, with the check's reason" "$_B" \
    "Judged wrong — raise again only with new evidence:"$'\n'"  · $_fw — the reader takes it at start-up"
_no "[F30] a fixed finding is on no list" "$_B" "$_ff"
_no "[F30] nothing of build's is never-bring-back (nothing of it is gone)" "$_B" "never bring back"

# intake: requirements removed — 45, so the list stops at 40.
for _i in $(seq 1 45); do
    _r=""; zb_rec_new_v _r "$RQ" intake requirement RQMANY "requirement $_i"
    zb_rec_move "$RQ" intake "$_r" removed '{"why": "the issue no longer asks"}' > /dev/null
done
_I=""; zb_rec_render_sections_v _I intake "" "$MK" "" "" "" "$RQ"
_gone="$(sed -n '/^Removed, never bring back:$/,/^[^ ]/p' <<< "$_I")"
assert_contains "[F30] a removed requirement: Removed, never bring back, with its words and why" "$_gone" "  · RQMANY-1 — requirement 1 (removed: the issue no longer asks)"
assert_eq "[F30] the list shows 40" "40" "$(grep -c '^  · RQMANY-' <<< "$_gone")"
assert_contains "[F30] ...then how many more" "$_gone" "(5 more)"

# The reason shown is the check's, from the move that judged it wrong: the
# stage's own words said again in that state do not replace it (red-team on
# #2745).
zb_rec_apply "$BU" build "$(jq -cn --arg id "$_fw" '[{op: "reword", id: $id, at: "overturned", note: {text: "the check misread it; the flag is never read"}}]')" > /dev/null
_B2=""; zb_rec_render_sections_v _B2 build "" "$MK" "" "" "" "$BU"
assert_contains "[F30] the judged-wrong reason stays the check's" "$_B2" "  · $_fw — the reader takes it at start-up"
_no "[F30] ...not the stage's own words said again" "$_B2" "the check misread it"

# Every kind file declares its gone states, each a closed state.
zb_test_record_rules "$TEST_TEMP_DIR/rules-tree"
for _k in "$TEST_TEMP_DIR/rules-tree"/*.json; do
    assert_eq "[F30] ${_k##*/} declares its gone states, each closed" "yes" \
        "$(jq -r '. as $d | if (.gone | type) == "array" and all(.gone[]; . as $g | ($d.closed | index($g)) != null) then "yes" else "no" end' "$_k")"
done
RULES="$TEST_TEMP_DIR/rules"; mkdir -p "$RULES"; zb_test_record_rules "$RULES"
jq 'del(.gone)' "$(zb_test_rule_file requirement)" > "$RULES/requirement.json"
_rc=0; _out="$(ZBUILD_RECORD_RULES="$RULES" bash -c 'source "$1/scripts/lib/record-file.sh"; source "$1/scripts/lib/record-check.sh"; zb_rec_rules_check "$2"/*.json' _ "$REPO_ROOT" "$RULES" 2>&1)" || _rc=$?
assert_eq "[F30] a kind file without its gone states is refused" "no" "$([[ $_rc -eq 0 ]] && echo yes || echo no)"
assert_contains "[F30] ...naming it" "$_out" "requirement"

cleanup_test_env
print_test_results
