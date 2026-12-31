#!/usr/bin/env bash
# tests/unit/check-sees-removed-test.sh — a check judges its findings about a
# record that was removed (#2775, ADR-068 §6).
#
# Why: on run 50431245069 (#2662) design's check raised two findings about the
# step DSTEST-1. Design removed the step, as the check asked, and answered both
# "fixed". The check was given only the parts still proposed, so it never judged
# those findings again; they stayed open and design ran out of tries.
#
# G1 [change] design's check is shown a part design removed that one of its
#             open findings is about, marked removed, and is asked to judge it
# G2 [change] ...not raised again, the finding closes
# G3 [guard]  ...raised again, it stays open
# G4 [change] the check is told when such a finding stands
# G5 [guard]  ...and only when it judges such a record
# G6 [change] a removed part whose finding was raised again is not asked about
#             again, nor the rule shown, until design answers the finding again
# G8 [change] when the reply asked again is refused and the first kept, what
#             the first said decides what closes
# G7 [change] a reply that says nothing of the removed part does not close its
#             finding: the part is asked about again
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a check judges its findings about a removed record (#2775)"
setup_test_env "check-sees-removed"

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="check-sees-removed" ZBUILD_STAGE_TRY=1 ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-054)
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"
mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

_P_FILE="$TEST_TEMP_DIR/prompt.txt"
# Faked at the model's wrapper, under the router and redaction (ADR-012).
# _REPLY2, when set, answers the second call of a check (it is asked again).
_route_call_claude() {
    printf '%s' "$2" >> "$_P_FILE"; printf 'x\n' >> "$_P_FILE.n"
    local _n; _n="$(wc -l < "$_P_FILE.n" | tr -d ' ')"
    if [[ -n "${_REPLY2:-}" && "$_n" == 2 ]]; then _ROUTE_RESPONSE="$_REPLY2"; else _ROUTE_RESPONSE="$_REPLY"; fi
    return 0
}

DESIGN='DSCLAI: proposed — the run adds the claimed label before the first stage
type: spec
tag: code
requirements: RQCLAM-1
parts: When: a run starts on an issue with no claimed label
parts: Then: the claimed label is on the issue

DSBRDG: proposed — Add the claimed label in the claim plugin
type: step
areas: plugins/claim/plugin.sh
serves: DSCLAI-1
work: the change — serves DSCLAI-1

DSTEST: proposed — Add a test that the claimed label is added by the claim plugin
type: step
areas: tests/unit/claim-test.sh
serves: DSCLAI-1
work: the change — serves DSCLAI-1

DSWIRE: proposed — the runner
type: wiring
files: core/pipeline/runner.sh'
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req/artifacts" '{"requirements":[{"id":"RQCLAM-1","text":"the run adds the claimed label before the first stage"}]}')"
OK=$'RQCLAM-1: holds — covered by DSCLAI-1\n\nDSCLAI-1: holds — it holds\n\nDSBRDG-1: holds — it holds'
DUP=$'\n\nDSCHCK: open — the step: the issue asks for no test of its own — ACCEPTED IF: no step adds only a test\ncheck: not-asked\nabout: DSTEST-1\nquote: Add a test that the claimed label is added'
_run() { : > "$_P_FILE"; : > "$_P_FILE.n"; _REPLY="$1"; zb_test_design_blocks "$REC" "$RF"; _design_validate "$REC" "$RF" "ISSUE-WORDS-2775: claim" "" "" T2
    FX="$(jq -r '[.records[] | select(.kind == "finding" and (.fields.check // "" | startswith("validator:"))) | "\(.fields.about)|\(.state)"] | join(" ")' "$REC" 2>/dev/null)"; }

# Try 1: the check finds DSTEST-1 a duplicate. Try 2: design removes it and answers.
_try2() {
    REC="$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$DESIGN")"
    _run "$OK$DUP"
    ZBUILD_STAGE_TRY=2 zb_test_design "$(dirname "$REC")" $'DSTEST-1: removed — the same as DSBRDG-1\n\nDSCHCK-1: fixed — DSTEST-1 removed: DSBRDG-1 adds the label' > /dev/null
}

print_test_section "G1-G3: design's check and a removed part"
_try2
assert_eq "[G1] try 1: the finding about DSTEST-1 is open" "DSTEST-1|open" "$FX"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_lacks "[G5] with no removed part to judge, the rule is not in the prompt" "$(tr -s '[:space:]' ' ' < "$_P_FILE")" "A record shown as removed"
ZBUILD_STAGE_TRY=2 _run $'DSTEST-1: holds — removed: DSBRDG-1 alone adds the label'
_P="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_eq "[G1] the removed part is to be judged: marked answer this" "yes" "$([[ " $(zb_test_marked "$(cat "$_P_FILE")") " == *" DSTEST-1 "* ]] && echo yes || echo no)"
assert_contains "[G1] ...shown removed" "$(cat "$_P_FILE")" "- DSTEST-1 (removed — the same as DSBRDG-1; answer this): Add a test that the claimed label is added by the claim plugin"
assert_contains "[G1] ...with design's answer" "$(cat "$_P_FILE")" "DSTEST-1 removed: DSBRDG-1 adds the label"
assert_eq "[G2] not raised again: the finding closes" "DSTEST-1|closed" "$FX"
_try2
ZBUILD_STAGE_TRY=2 _run "${DUP#$'\n\n'}"
assert_eq "[G3] raised again: it stays open, the reply used" "DSTEST-1|open|" "$FX|$_DESIGN_VAL_OUTCOME"
# A later try changes another part: the held removed part is not asked about.
ZBUILD_STAGE_TRY=3 zb_test_design "$(dirname "$REC")" $'DSDECI: proposed — The claim plugin adds the label itself.\ntype: decision' > /dev/null
ZBUILD_STAGE_TRY=3 _run $'DSDECI-1: holds — it holds'
_P6="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_eq "[G6] a removed part judged since: not marked answer this" "no" "$([[ " $(zb_test_marked "$(cat "$_P_FILE")") " == *" DSTEST-1 "* ]] && echo yes || echo no)"
_lacks "[G6] ...nor the rule" "$_P6" "A record shown as removed"
ZBUILD_STAGE_TRY=4 zb_test_design "$(dirname "$REC")" $'DSCHCK-1: fixed — DSTEST-1 is removed; DSBRDG-1 alone adds the label' > /dev/null
ZBUILD_STAGE_TRY=4 _run $'DSTEST-1: holds — removed: DSBRDG-1 alone adds the label'
assert_eq "[G6] design answers again: judged, and the finding closes" "DSTEST-1|closed" "$FX"

print_test_section "G7: a reply silent on the removed part"
_try2
ZBUILD_STAGE_TRY=2 _run $'DSCLAI-1: holds — it holds'
assert_eq "[G7] a reply that says nothing of the removed part does not close its finding" "DSTEST-1|open" "$FX"
ZBUILD_STAGE_TRY=2 _run $'DSTEST-1: holds — removed'
assert_eq "[G7] ...it is asked about again: marked answer this" "yes" "$([[ " $(zb_test_marked "$(cat "$_P_FILE")") " == *" DSTEST-1 "* ]] && echo yes || echo no)"

print_test_section "G4: the check is told when it stands"
assert_contains "[G4] the rule is in the check's prompt" "$_P" \
    "A record shown as removed is to be judged because a finding of yours is about it. The finding stands only if removing the record left the problem in place: then raise it again. Otherwise answer <its id>: holds, and the finding is closed."

print_test_section "G8: the reply asked again is refused; the first is kept"
_try2
# The first reply's finding names no ACCEPTED IF (asked again); the second
# holds DSTEST-1 and raises another finding about it too (refused).
_REPLY2=$'DSTEST-1: holds — removed\n\nDSCHCK: open — another claim — ACCEPTED IF: none\ncheck: not-asked\nabout: DSTEST-1\nquote: the claimed label is added by the claim plugin' ZBUILD_STAGE_TRY=2 \
    _run $'DSCHCK: open — still a test of its own\ncheck: not-asked\nabout: DSTEST-1\nquote: Add a test that the claimed label is added'
assert_eq "[G8] the kept reply gave no verdict on the removed part: its finding stays open" "2|DSTEST-1|open" "$(wc -l < "$_P_FILE.n" | tr -d ' ')|$FX"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
