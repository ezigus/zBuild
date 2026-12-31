#!/usr/bin/env bash
# tests/unit/design-check-every-part-test.sh — design's check judges every part
# of the design against everything intake gave (#2567, ADR-069 §3).
#
# Why: on #1764 run 44417314654 the check was shown the issue's TERMS ("The
# engine calls its claim and release hooks through the plugin registry. The
# label calls live in the plugin, not in core/") and the steps "Create
# core/claim/claim.sh … wire into runner.sh", and answered "Steps: ok" on every
# try: its prompt held the terms against SPEC lines only, and asked the steps
# one thing, whether they built a new owner. A step carried from older designs
# ("… trigger the shape floor") had no requirement behind it and set off a loop.
#
# E1 [change] the prompt states one rule for every part — SPECs, steps,
#             decisions — against requirements, limits, terms and the issue's
#             words, new or carried over; and the problems a part is refused for
# E2 [change] a step that goes against the issue is a finding of the validator
#             about that step (check: contradicts) (#2678: design's records)
# E3 [change] a step no requirement needs is a finding about it (not-asked)
# E4 [change] a step quote that is not the step's words: the finding is kept, marked unchecked
# E5 [change] the decisions are judged: a decision that goes against the issue
#             is a finding about it
# E6 [change] each decision needs an answer; an answer without one is asked
#             again, naming it
# E7 [change] a step that builds a new owner where one exists is a finding
#             (new-owner), its quote a line of the existing owner, checked in
#             the code from before the change only: a file only the working
#             copy has is not taken: the finding is kept, marked unchecked
# E8 [guard]  a design with no decisions is asked about none
# E9 [change] a decisions-only change asks only about the decision again; the
#             requirements are not asked again, though they and the issue's
#             words are shown
# P1 [change] (#2472, ADR-067 §6) a bad line costs only its own item: the good
#             verdicts are kept though the check ends unusable, and the next try
#             asks only for what is missing
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design's check judges every part of the design (#2567)"
setup_test_env "design-check-every-part"

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-check-every-part" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

_P_FILE="$TEST_TEMP_DIR/prompt.txt"
route_to_model() { printf '%s' "$2" >> "$_P_FILE"; printf '%s' "$_REPLY"; return 0; }

XR="$TEST_TEMP_DIR/repo"; BASE="$TEST_TEMP_DIR/base"
mkdir -p "$XR/plugins/claim" "$BASE/plugins/claim"
printf 'claim_coordinator_claim() { gh issue edit "$1" --add-label "$2"; }\n' > "$BASE/plugins/claim/plugin.sh"
cp "$BASE/plugins/claim/plugin.sh" "$XR/plugins/claim/plugin.sh"
export _DESIGN_BASE_DIR="$BASE"

DESIGN='DSCLAI: proposed — the run adds the claimed label before the first stage
type: spec
tag: code
requirements: RQCLAM-1
parts: When: a run starts on an issue with no claimed label
parts: Then: the claimed label is on the issue

DSBRDG: proposed — Create core/claim/claim.sh: thin wiring bridge that adds zbuild:claimed
type: step
areas: core/claim/claim.sh
serves: DSCLAI-1
work: the change — serves DSCLAI-1

DSSHAP: proposed — Add core/claim/claim.sh to config/shape-change-paths.txt so future changes trigger the shape floor
type: step
areas: config/shape-change-paths.txt
serves: DSCLAI-1
work: the change — serves DSCLAI-1

DSWIRE: proposed — the runner
type: wiring
files: core/pipeline/runner.sh'
DECI=$'\n\nDSDECI: proposed — The claim lives in core/claim/claim.sh, which calls gh issue edit itself.\ntype: decision'
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req/artifacts" '{"requirements":[{"id":"RQCLAM-1","text":"the run adds the claimed label before the first stage"}]}')"
ISSUE='ISSUE-WORDS-2567: claim through the coordinator'
# The issue's words, as the run holds them: its text records, beside the requirements.
zb_test_issue_texts "$TEST_TEMP_DIR/req/artifacts" "$(jq -nc --arg b "$ISSUE" '{title: "Claim an issue", body: $b}')" > /dev/null
QCODE='plugins/claim/plugin.sh | claim_coordinator_claim() { gh issue edit "$1" --add-label "$2"; }'
TERMS='- **Claim coordinator:** the ADR-005 plugin kind. The engine calls its claim and release hooks through the plugin registry. The label calls (gh issue edit) live in the plugin, not in core/.'
OK=$'RQCLAM-1: holds — covered by DSCLAI-1\n\nDSCLAI-1: holds — it holds'
OKS=$'\n\nDSBRDG-1: holds — it holds\n\nDSSHAP-1: holds — it holds'
_f() { printf '\n\nDSCHCK: open — %s — ACCEPTED IF: it is accepted\ncheck: %s\nabout: %s\nquote: %s' "$1" "$2" "$3" "$4"; }
_unc() { jq -r '[.records[] | select(.kind == "finding" and (.fields.unchecked // "") != "") | .fields.about] | join(" ")' "$REC" 2>/dev/null; }
_fresh() { REC="$(zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/d.XXXXXX")" "$DESIGN${1-$DECI}")"; }
_run() { : > "$_P_FILE"; _REPLY="$1"; zb_test_design_blocks "$REC" "$RF"; ZBUILD_REPO_ROOT="$XR" _design_validate "$REC" "$RF" "$ISSUE" "" "$TERMS" T2
    FX="$(jq -r '[.records[] | select(.kind == "finding" and .state == "open" and (.fields.check // "" | startswith("validator:"))) | "\(.fields.about)|\(.fields.check)|\(.text)"] | join("\n")' "$REC" 2>/dev/null)"; }

print_test_section "E1: one rule for every part"
_fresh; _run "$OK$OKS"$'\n\nDSDECI-1: holds — it holds'
_P="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_contains "[E1] one rule: every part judged against everything intake gave" "$_P" \
    "Judge every part of the plan — each SPEC line, the steps and the decisions — against everything the issue gives you: its REQUIREMENTS, its LIMITS, its TERMS and its own words."
assert_contains "[E1] ...new or carried over" "$_P" "A part carried over from an earlier plan is judged the same as a new one."
assert_contains "[E1] ...a part no requirement needs" "$_P" "not-asked — the line commits to something the issue does not ask for"
assert_contains "[E1] ...a part against the issue" "$_P" "contradicts — the line cannot be true together with something else"
assert_contains "[E1] ...the steps and decisions are judged" "$_P" "Every SPEC, step and decision under TO JUDGE"
assert_contains "[E1] ...shown the decisions" "$_P" "The claim lives in core/claim/claim.sh, which calls gh issue edit itself."
assert_contains "[E1] ...terms held against any part" "$_P" "Any part of the plan that uses a term differently contradicts it."

print_test_section "E2-E4: the steps"
_fresh; _run "$OK"$'\n\nDSSHAP-1: holds — it holds\n\nDSDECI-1: holds — it holds'"$(_f "the step: the label calls belong in the plugin, not core/" contradicts DSBRDG-1 "Create core/claim/claim.sh: thin wiring bridge")"
assert_eq "[E2] a contradicting step is taken" "" "$_DESIGN_VAL_OUTCOME"
assert_contains "[E2] ...a finding about the step" "$FX" "DSBRDG-1|validator:contradicts|the step: the label calls belong in the plugin, not core/"
_fresh; _run "$OK"$'\n\nDSBRDG-1: holds — it holds\n\nDSDECI-1: holds — it holds'"$(_f "the step: no requirement asks for shape tests" not-asked DSSHAP-1 "to config/shape-change-paths.txt so future changes")"
assert_contains "[E3] a step no requirement needs is a finding about it" "$FX" "DSSHAP-1|validator:not-asked|the step: no requirement asks for shape tests"
_fresh; _run "$OK"$'\n\nDSBRDG-1: holds — it holds\n\nDSDECI-1: holds — it holds'"$(_f "w" not-asked DSSHAP-1 "no such step words")"
# Decision: kept unchecked — the take checks every quote by the places of its type and check; a finding whose quote fails is kept, marked unchecked.
assert_eq "[E4] a step quote not in the step: the finding is kept, marked unchecked" "|DSSHAP-1" "$_DESIGN_VAL_OUTCOME|$(_unc)"
assert_contains "[E4] ...and the re-ask names the quote" "$(cat "$_P_FILE")" "quote is not in DSSHAP-1's words"

print_test_section "P1: a bad line costs only its own item"
_fresh; _run "$OK"$'\n\nDSBRDG-1: holds — it holds\n\nDSDECI-1: holds — it holds'"$(_f "w" no-such-check DSSHAP-1 "to config/shape-change-paths.txt so future changes")"
assert_eq "[P1] one bad finding: the check ends unusable" "unusable" "$_DESIGN_VAL_OUTCOME"
_run $'DSSHAP-1: holds — it holds'
assert_eq "[P1] the next try asks only for what is missing; its good verdicts were kept" "|DSSHAP-1" \
    "$_DESIGN_VAL_OUTCOME|$(zb_test_marked "$(cat "$_P_FILE")")"

print_test_section "E5/E6: the decisions"
_fresh; _run "$OK$OKS$(_f "the decision: the terms put the label calls in the plugin" contradicts DSDECI-1 "which calls gh issue edit itself")"
assert_eq "[E5] a contradicting decision is taken" "" "$_DESIGN_VAL_OUTCOME"
assert_contains "[E5] ...a finding about it" "$FX" "DSDECI-1|validator:contradicts|the decision: the terms put the label calls in the plugin"
_fresh; _run "$OK$OKS"
assert_eq "[E6] no answer for the decision: the answer cannot be used" "unusable" "$_DESIGN_VAL_OUTCOME"
assert_contains "[E6] ...and the re-ask names it" "$(cat "$_P_FILE")" "DSDECI-1 has no answer"

print_test_section "E7: a new owner where one exists"
mkdir -p "$XR/core"; printf 'claim_now() { gh issue edit "$1"; }\n' > "$XR/core/new.sh"
_fresh; _run "$OK"$'\n\nDSSHAP-1: holds — it holds\n\nDSDECI-1: holds — it holds'"$(_f "the step: the plugin already adds the label" new-owner DSBRDG-1 "$QCODE")"
assert_eq "[E7] a new-owner finding quoting the existing owner is taken" "" "$_DESIGN_VAL_OUTCOME"
assert_contains "[E7] ...a finding about the step" "$FX" "DSBRDG-1|validator:new-owner|the step: the plugin already adds the label"
_fresh; _run "$OK"$'\n\nDSSHAP-1: holds — it holds\n\nDSDECI-1: holds — it holds'"$(_f "the step: core/new.sh already does it" new-owner DSBRDG-1 'core/new.sh | claim_now() { gh issue edit "$1"; }')"
# Decision: kept unchecked — a new-owner quote is checked in the code from before the change, by design's stage file.
assert_eq "[E7] ...a quote of a file only the working copy has is not taken: kept, marked unchecked" "|DSBRDG-1" "$_DESIGN_VAL_OUTCOME|$(_unc)"

print_test_section "E8: no decisions"
_fresh ""; _run "$OK$OKS"
assert_eq "[E8] no decisions: none is needed" "" "$_DESIGN_VAL_OUTCOME"

print_test_section "E9: kept answers"
_fresh; _run "$OK$OKS"$'\n\nDSDECI-1: holds — it holds'
# design rewords its decision (a field change: its words, as design edits its own).
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_apply "$REC" design '[{"op":"move","id":"DSDECI-1","to":"removed","at":"proposed","note":{"why":"reworded"}}]' > /dev/null )
REC="$(zb_test_design "$(dirname "$REC")" $'DSDECI: proposed — The claim lives in the plugin, which calls the plugin hooks.\ntype: decision')"
_run $'DSDECI-2: holds — it holds'
assert_eq "[E9] a decisions-only change: the kept answers stand" "" "$_DESIGN_VAL_OUTCOME"
assert_eq "[E9] ...only the decision is judged: the one record marked answer this" "DSDECI-2" "$(zb_test_marked "$(cat "$_P_FILE")")"
assert_contains "[E9] ...shown the decision" "$(cat "$_P_FILE")" "which calls the plugin hooks"
assert_contains "[E9] ...shown the requirements, though not asked" "$(cat "$_P_FILE")" "RQCLAM-1 (requirement): the run adds the claimed label before the first stage"
assert_contains "[E9] ...and the issue's own words" "$(cat "$_P_FILE")" "ISSUE-WORDS-2567: claim through the coordinator"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
