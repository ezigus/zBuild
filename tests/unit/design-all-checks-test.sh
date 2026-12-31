#!/usr/bin/env bash
# tests/unit/design-all-checks-test.sh — design runs every check each try and
# returns every finding at once (#2550, ADR-069).
#
# Why: on #1764 run 43735596812 try 2 failed design's numbering check, so its
# coverage check was not run; the gap it would have named (RQCLM-1) was first
# reported on try 3, the last. A try that returns one problem when there are
# two costs a whole try.
#
# C1 [change] a design that fails a script check is still sent to the coverage
#             check (its validator), and the try keeps both findings open
#             (#2678: design's open records)
# C2 [change] when the coverage call cannot be run, the script findings are
#             still kept, the try is unusable (so it is run again), and its
#             result says coverage was not checked
# C3 [guard]  a design that passes every script check and whose coverage call
#             cannot be run still ends saying the coverage check could not run
# C4 [change] an issue whose items are all limits still gets the coverage
#             check, which is how a SPEC that builds one is caught (lens review)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "design returns every problem each try (#2550)"
setup_test_env "design-all-checks"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
set +e

# The requirement list (#2678: intake's records, made through intake's own reply path).
REQ="$TEST_TEMP_DIR/requirements.json"
printf '%s\n' '{"requirements":[{"id":"RQCLM-1","text":"Add the claimed label."},{"id":"RQHLD-1","text":"Name the holder in the progress comment."}]}' > "$REQ"
# #2678: design finds the list as intake's records.
rm -f "$TEST_TEMP_DIR/req/artifacts/intake-output.json"; zb_test_requirements "$TEST_TEMP_DIR/req/artifacts" "$(cat "$REQ")" >/dev/null

FIX="$TEST_TEMP_DIR/fix"; ART="$FIX/state/artifacts"; mkdir -p "$ART"
git -C "$FIX" init -q >/dev/null 2>&1
printf 'scope: all\n' > "$FIX/state/scope-manifest.md"
zb_test_stage_index "$FIX/state/stage-inputs.json" "intake_records=$TEST_TEMP_DIR/req/artifacts/intake-output.json"

# _design <reply> <coverage reply|FAIL> — one design try: the design call
# answers <reply>; the coverage call answers <coverage reply>, or fails.
N=0
_design() {
    N=$((N + 1)); export ZBUILD_STAGE_TRY="$N"
    rm -f "$ART/design-output.json" "$TEST_TEMP_DIR/cov-called"
    ( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
      export _DRAFT="$1" _COV="$2"
      route_to_model() {
          if [[ "$2" == *"You are checking whether a PLAN"* ]]; then
              : > "$TEST_TEMP_DIR/cov-called"
              [[ "$_COV" == FAIL ]] && return 124
              printf '%s\n' "$_COV"; return 0
          fi
          printf '%s\n' "$_DRAFT"; return 0
      }
      export ZBUILD_REPO_ROOT="$FIX" ZBUILD_STAGE_INPUTS="$FIX/state/stage-inputs.json"
      _design_stage_run_inner "$FIX/state/scope-manifest.md" "$ART" ) >/dev/null 2>&1
}
_findings() { jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | .text] | join("\n")' "$ART/design-output.json" 2>/dev/null; }

# A design that covers RQCLM-1 only: the script check finds RQHLD-1 uncovered.
DRAFT='DSCLM: proposed — the label is added before the first stage
type: spec
tag: doc
requirements: RQCLM-1

DSSTEP: proposed — add the label
type: step
areas: core/pipeline/runner.sh
serves: DSCLM-1
work: the change — serves DSCLM-1

DSWIRE: proposed — none
type: wiring
files: none'
COV='RQCLM-1: holds — covered by DSCLM-1

RQHLD-1: holds — no SPEC needed

DSCOVR: open — the label is added, but nothing says by whom — ACCEPTED IF: the SPEC says who adds the label
check: how
about: DSCLM-1
quote: the label is added

DSSTEP-1: holds — it holds'

# ── C1 ───────────────────────────────────────────────────────────────────────
print_test_section "C1: a failed script check does not hide the coverage check"
_design "$DRAFT" "$COV"
assert_eq "[C1] the coverage check was asked" "yes" "$([[ -e "$TEST_TEMP_DIR/cov-called" ]] && echo yes || echo no)"
_f="$(_findings)"
assert_contains "[C1] the try keeps the script finding" "$_f" "requirement RQHLD-1 from the issue is not covered by any SPEC"
assert_contains "[C1] ...and the coverage finding" "$_f" "nothing says by whom"
assert_eq "[C1] ...and is unusable, so it is run again" "unusable" "$(jq -r '.outcome' "$ART/design-output.json" 2>/dev/null)"

# ── C2 ───────────────────────────────────────────────────────────────────────
print_test_section "C2: a coverage call that cannot run keeps the script findings"
rm -f "$ART/design-output.json"
_design "$DRAFT" FAIL
_f="$(_findings)"
assert_contains "[C2] the script finding is kept" "$_f" "requirement RQHLD-1 from the issue is not covered by any SPEC"
assert_contains "[C2] ...the result says coverage was not checked" "$(jq -r '.reason' "$ART/design-output.json" 2>/dev/null)" "coverage was not checked"
assert_eq "[C2] ...and the try is unusable" "unusable" "$(jq -r '.outcome' "$ART/design-output.json" 2>/dev/null)"

# ── C3 ───────────────────────────────────────────────────────────────────────
print_test_section "C3: a clean design whose coverage call cannot run"
rm -f "$ART/design-output.json"
CLEAN="${DRAFT/requirements: RQCLM-1/requirements: RQCLM-1, RQHLD-1}"
_design "$CLEAN" FAIL
assert_contains "[C3] it ends saying the coverage check could not run" "$(jq -r '.reason' "$ART/design-output.json" 2>/dev/null)" "coverage_check_failed"

# ── C4 ───────────────────────────────────────────────────────────────────────
print_test_section "C4: limits and no requirement"
printf '%s\n' '{"requirements":[{"id":"RQNCI-1","text":"Do not build a CI status check.","limit":true}]}' > "$REQ"
# #2678: design finds the list as intake's records.
rm -f "$TEST_TEMP_DIR/req/artifacts/intake-output.json" "$ART/design-output.json"; zb_test_requirements "$TEST_TEMP_DIR/req/artifacts" "$(cat "$REQ")" >/dev/null
_design "${CLEAN//requirements: RQCLM-1, RQHLD-1/requirements: RQNCI-1}" 'DSCLM-1: holds — it holds

DSSTEP-1: holds — it holds'
assert_eq "[C4] the coverage check was asked" "yes" "$([[ -e "$TEST_TEMP_DIR/cov-called" ]] && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
