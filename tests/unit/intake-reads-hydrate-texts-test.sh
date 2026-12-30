#!/usr/bin/env bash
# tests/unit/intake-reads-hydrate-texts-test.sh — intake takes the issue from
# hydrate's issue-text records, never from GitHub (audit D2/D3, decided with
# the user 2026-12-14; ADR-077 §2).
#
# Why: hydrate now reads the issue at the start of every run and keeps each
# version as an issue-text record of its own. Intake sees issue-text: it writes
# requirements naming hydrate's parts, moves one whose words an edit took away
# to rejudge (only the raiser changes its record), and states holds on the text
# it took in — so the loop does not wait on intake again until the text changes.
#
# I1 [change] intake makes no call to GitHub, keeps no issue text of its own,
#    and its requirement names the part of hydrate's text it came from
# I2 [change] intake states holds on the issue text it took in
# I3 [change] after an edit: the requirement whose words are gone is judged
#    again (here removed), the new one names the new text, holds on the new text
# I4 [change] an issue run with no issue text from hydrate: intake stops,
#    misconfigured, saying no stage read the issue
# I5 [change] an offline smoke run (hydrate read a placeholder): intake goes on
#    with the placeholder as its goal and writes no list (no issue words)
# I6 [change] a --goal run: hydrate keeps the goal as the run's text; intake
#    states holds on it (so the loop does not wait on intake again) and writes
#    no list, as on a goal run before
# I8 [guard] a sentence naming another item ends intake's run with that reason
#    (ADR-069 §2): the run's own wiring, not the result's writer alone
# I7 [guard] (D-3, audit D2) in the loop, the engine's own skip check: with the
#    issue's text unchanged nothing waits on intake; an edit (hydrate's new
#    text) wakes it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "intake reads hydrate's issue texts (audit D2/D3)"
setup_test_env "intake-reads-hydrate"

# shellcheck source=../../plugins/agent/intake/tests/intake-test-lib.sh
source "$REPO_ROOT/plugins/agent/intake/tests/intake-test-lib.sh"
# shellcheck source=../../plugins/tool/hydrate/plugin.sh
source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh"
export ZBUILD_RESUME=0 ZBUILD_RUN_ID=run-i ZBUILD_STAGE_TRY=1 MOCK_GH_LOG="$TEST_TEMP_DIR/gh.log"
REPO="$(setup_git_temp_repo intake-hydrate-repo)"
unset ZBUILD_GOAL 2>/dev/null || true
export ZBUILD_ISSUE="$_ZB_ID"
IR="$ARTIFACT_DIR/intake-output.json"
_hydrate() { ( cd "$REPO" && ZBUILD_CURRENT_STAGE=hydrate hydrate_run hydrate "$STATE_FILE" ) > /dev/null 2>&1; }
_intake() { : > "$MOCK_GH_LOG"; zb_test_intake_run "$STATE_FILE" > "$TEST_TEMP_DIR/in.out" 2>&1; IN_RC=$?; }
_reqs() { jq -r '[.records[] | select(.kind == "requirement") | "\(.id) \(.state) \(.fields.source | join(","))"] | join("; ")' "$IR" 2>/dev/null; }
_holds() { jq -r '[.answers[] | select(.kind == "issue-text" and .state == "holds") | .id] | unique | join(" ")' "$IR" 2>/dev/null; }

print_test_section "I1/I2: the first run"
_set_gh_mock "Read the flag once" $'The tool reads --flag.' 0
_hydrate
_intake
assert_eq "[I1] intake passed" "0|pass" "$IN_RC|$(jq -r '.outcome' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)"
assert_eq "[I1] no call to GitHub" "" "$(cat "$MOCK_GH_LOG")"
assert_eq "[I1] intake keeps no issue text" "0" "$(jq '[.records[] | select(.kind == "issue-text")] | length' "$IR" 2>/dev/null)"
assert_eq "[I1] its requirement names hydrate's part" "RQGOAL-1 open HYTEXT-1:1" "$(_reqs)"
assert_eq "[I2] intake states holds on the text it took in" "HYTEXT-1" "$(_holds)"

print_test_section "I3: an edited issue"
_set_gh_mock "Read the flag twice" $'The tool reads --flag.' 0
_hydrate
_intake
assert_eq "[I3] intake passed" "0" "$IN_RC"
assert_eq "[I3] the old requirement judged again and removed; the new one names the new text" \
    "RQGOAL-1 removed HYTEXT-2:1; RQGOAL-2 open HYTEXT-2:1" "$(_reqs)"
assert_eq "[I3] holds on the new text" "HYTEXT-1 HYTEXT-2" "$(_holds)"

print_test_section "I7: the loop runs intake only when something waits on it"
_unw() {   # the engine's skip check for intake, over the run's real stage files
    ( source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh" >/dev/null 2>&1
      _TPL_STAGES=(hydrate intake design test-author build test); unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
      export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
      # shellcheck disable=SC2034  # read by _cycle_member_unwaited_v (cycle-state.sh)
      state_dir="$STATE_DIR"
      _u=""; _cycle_member_unwaited_v _u intake
      if [[ -n "$_u" ]]; then printf '%s' "$_u"; else _w=""; zb_loop_waits_v _w "$ZBUILD_PLUGINS_ROOT" "$STATE_DIR" intake; printf 'waits: %s' "$_w"; fi )
}
assert_eq "[I7] the issue's text unchanged: nothing waits on intake" "nothing waits on it" "$(_unw)"
_set_gh_mock "Read the flag three times" $'The tool reads --flag.' 0
_hydrate
assert_contains "[I7] the issue edited: intake waits on hydrate's new text" "$(_unw)" "HYTEXT-3"

print_test_section "I4: no issue text"
mv "$ARTIFACT_DIR/hydrate-output.json" "$TEST_TEMP_DIR/hr.json"
mv "$ARTIFACT_DIR/hydrate-output.json" "$TEST_TEMP_DIR/hres.json"
_intake
assert_eq "[I4] intake stops misconfigured" "1|misconfigured" "$IN_RC|$(jq -r '.outcome' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)"
assert_contains "[I4] ...saying no stage read the issue" "$(jq -r '.reason' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)" "issue #$ZBUILD_ISSUE was not read"

print_test_section "I5: a placeholder"
rm -f "$IR"; _set_gh_mock "x" "y" 1
ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1 _hydrate
_intake
assert_eq "[I5] intake passes with the placeholder goal and no list" "0|pass|true|0" \
    "$IN_RC|$(jq -r '"\(.outcome)|\(.data.no_requirements)"' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)|$(jq '[.records[]? | select(.kind == "requirement")] | length' "$IR" 2>/dev/null || echo 0)"
assert_contains "[I5] ...its goal the placeholder" "$(cat "$STATE_DIR/intake.md" 2>/dev/null)" "GitHub issue #$ZBUILD_ISSUE"

print_test_section "I6: a --goal run"
mv "$ARTIFACT_DIR/hydrate-output.json" "$TEST_TEMP_DIR/hr5.json" 2>/dev/null; rm -f "$IR" "$ARTIFACT_DIR/hydrate-output.json"
( export ZBUILD_ISSUE=0 ZBUILD_GOAL="Print each line once."; _hydrate; _intake; printf '%s' "$IN_RC" > "$TEST_TEMP_DIR/i6rc" )
assert_eq "[I6] intake passes on the goal, writes no list, and holds the goal's text" "0|true|0|HYTEXT-1" \
    "$(cat "$TEST_TEMP_DIR/i6rc")|$(jq -r '.data.no_requirements' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)|$(jq '[.records[]? | select(.kind == "requirement")] | length' "$IR" 2>/dev/null || echo 0)|$(_holds)"

print_test_section "I8: a sentence naming another item ends intake's run with that reason"
mv "$ARTIFACT_DIR/hydrate-output.json" "$TEST_TEMP_DIR/hr6.json" 2>/dev/null; rm -f "$IR" "$ARTIFACT_DIR/hydrate-output.json"
_set_gh_mock "Add a flag" $'- R1: Add a --flag option.\n\nSee R1 above.' 0
_hydrate
# The model, at the router (as intake-test-lib's): the writing call copies the
# issue's sentence, finding its part under Records.
route_to_model() {
    if [[ "$2" == *"check the list of requirements"* ]]; then zb_test_intake_holds "$2"; return 0; fi
    if [[ "$2" == *"THE REPOSITORY —"* ]]; then zb_test_repo_holds "$2"; return 0; fi
    local _l _t="" _n=""
    while IFS= read -r _l; do
        [[ "$_l" =~ ^-\ ([A-Z]{2}TEXT-[0-9]+)[^:]*:\ .*\[([0-9]+)\]\ See\ R1\ above\. ]] && { _t="${BASH_REMATCH[1]}"; _n="${BASH_REMATCH[2]}"; break; }
    done <<< "$2"
    printf 'RQSEER: open — See R1 above.\nsource: %s:%s\n' "$_t" "$_n"
}
_intake
assert_eq "[I8] intake ends the run failed, saying the sentence names another item" "fail|yes" \
    "$(jq -r '.outcome' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null)|$(jq -r '.reason' "$ARTIFACT_DIR/intake-output.json" 2>/dev/null | grep -qF 'names another item by its label (R1)' && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
