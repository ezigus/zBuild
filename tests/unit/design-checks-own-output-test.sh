#!/usr/bin/env bash
# tests/unit/design-checks-own-output-test.sh — design checks its own design
# (#2369, ADR-069, ADR-067 §1).
#
# Why: a check that reads one stage's output belongs to that stage. design does
# its one model call, then checks the design by script (its structure, and that
# every numbered requirement is covered), then asks a second model call whether
# the SPECs cover what the issue asks. A design that fails cannot be used: the
# engine runs design again, handed what failed. Nothing goes back to the model
# inside the stage (ADR-067 §1 amended: a repeat there learns nothing).
#
# C1 [change] a structural failure: one design call, outcome unusable, and the
#             result carries the finding
# C2 [change] the coverage call says a requirement is uncovered: unusable, and
#             the finding names the requirement
# C3 [change] the coverage call is rate-limited: that is design's outcome
# C4 [guard]  a design that passes both checks: pass, one call of each
# C5 [change] a design that already fails a scripted check is still sent to
#             the coverage call (#2550: every try returns every problem), and a
#             coverage call that cannot run still never hides the scripted
#             findings the next run needs (review on PR #2399)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "design checks its own records and goes back to its model (#2369)"
setup_test_env "design-checks-own-output"

export ZBUILD_RUN_ID="design-checks-own-output" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

GOOD=$'DSDOCS: proposed — the docs say so\ntype: spec\ntag: no-code\nrequirements: RQWANT-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
NO_WIRING=$'DSDOCS: proposed — the docs say so\ntype: spec\ntag: no-code\nrequirements: RQWANT-1'

# Two model calls share route_to_model. The design call answers
# ${DESIGNS[n-1]}; the coverage call (the validator) answers ${JUDGE[n-1]}, with
# JUDGE_RC as its rc.
DESIGNS=(); JUDGE=(); JUDGE_RC=0
route_to_model() {
    local n
    if [[ "$2" != *"You are checking whether a PLAN"* ]]; then
        n=$(( $(cat "$TEST_TEMP_DIR/design-calls" 2>/dev/null || echo 0) + 1 ))
        printf '%s' "$n" > "$TEST_TEMP_DIR/design-calls"
        printf '%s\n' "$2" > "$TEST_TEMP_DIR/design-prompt-$n"
        printf '%s\n' "${DESIGNS[$((n - 1))]:-${DESIGNS[${#DESIGNS[@]}-1]}}"
        return 0
    fi
    n=$(( $(cat "$TEST_TEMP_DIR/judge-calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/judge-calls"
    printf '%s\n' "$2" > "$TEST_TEMP_DIR/judge-prompt-$n"
    printf '%s\n' "${JUDGE[$((n - 1))]:-${JUDGE[${#JUDGE[@]}-1]}}"
    return "$JUDGE_RC"
}

_run() {
    local d="$TEST_TEMP_DIR/run"
    rm -rf "$d" "$TEST_TEMP_DIR"/design-calls "$TEST_TEMP_DIR"/judge-calls \
        "$TEST_TEMP_DIR"/design-prompt-* "$TEST_TEMP_DIR"/judge-prompt-*
    mkdir -p "$d/state/artifacts"
    git -C "$d" init -q >/dev/null 2>&1
    export ZBUILD_REPO_ROOT="$d"
    export ZBUILD_EVENTS_JSONL="$d/state/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    _F_ART="$d/state/artifacts"
    printf 'scope: all\n' > "$d/state/scope-manifest.md"
    zb_test_stage_index "$d/state/stage-inputs.json" "intake_records=$(zb_test_requirements "$d/req/artifacts" '{"requirements":[{"id":"RQWANT-1","text":"the docs say so"}]}')"
    ZBUILD_STAGE_INPUTS="$d/state/stage-inputs.json" zb_test_dispatch_blocks design "$d/state" hydrate intake
    ZBUILD_STAGE_INPUTS="$d/state/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_F_ART" _design_stage_run_inner "$d/state/scope-manifest.md" "$_F_ART" >/dev/null 2>&1
    RC=$?
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$_F_ART/design-output.json" 2>/dev/null || echo MISSING)"
    # What the next try is shown: design's open findings, and the try's reason.
    FINDINGS="$(jq -r '.records[]? | select(.kind == "finding" and .state == "open") | .text' "$_F_ART/design-output.json" 2>/dev/null; jq -r '.reason // empty' "$_F_ART/design-output.json" 2>/dev/null)"
    CALLS="$(cat "$TEST_TEMP_DIR/design-calls" 2>/dev/null || echo 0)"
    JCALLS="$(cat "$TEST_TEMP_DIR/judge-calls" 2>/dev/null || echo 0)"
}

# ── C1 ───────────────────────────────────────────────────────────────────────
DESIGNS=("$NO_WIRING" "$GOOD"); JUDGE=($'RQWANT-1: holds — covered by DSDOCS-1\n\nDSDOCS-1: holds — it holds'); JUDGE_RC=0
_run
assert_eq "[C1] one design call: a failed check is not sent back to the model" "1" "$CALLS"
assert_eq "[C1] a design that fails a check is unusable" "unusable" "$OUTCOME"
assert_contains "[C1] the finding is kept for the next try" "$FINDINGS" "which existing file calls the new code"
assert_eq "[C1] ...about the requirements when it names no part (audit D5/F22, review on #2725)" "RQWANT-1" \
    "$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | .fields.about] | unique | join(" ")' "$_F_ART/design-output.json" 2>/dev/null)"

# ── C2 ───────────────────────────────────────────────────────────────────────
DESIGNS=("$GOOD"); # #2464 (ADR-067 §6): one line per item, the complaint quoted.
JUDGE=($'DSCOVR: open — RQWANT-1 is only half covered — ACCEPTED IF: it is accepted\ncheck: uncovered\nabout: RQWANT-1\nquote: the docs say so\n\nDSDOCS-1: holds — it holds'); JUDGE_RC=0
_run
assert_eq "[C2] an uncovered requirement: unusable" "unusable" "$OUTCOME"
assert_contains "[C2] the finding names what is uncovered" "$FINDINGS" 'RQWANT-1 is only half covered'
assert_contains "[C2] the coverage call is shown the SPECs" \
    "$(cat "$TEST_TEMP_DIR/judge-prompt-1" 2>/dev/null)" "- DSDOCS-1 (answer this): the docs say so"
assert_eq "[C2] still one design call" "1" "$CALLS"

# ── C3 ───────────────────────────────────────────────────────────────────────
DESIGNS=("$GOOD"); JUDGE=("rate limited"); JUDGE_RC=1
_router_rc_classify() { printf -v "$2" '%s' error; printf -v "$3" '%s' router_rate_limited; }
_run
assert_eq "[C3] a rate-limited coverage call is design's outcome" "rate_limited" "$OUTCOME"
unset -f _router_rc_classify

# ── C4 ───────────────────────────────────────────────────────────────────────
DESIGNS=("$GOOD"); JUDGE=($'RQWANT-1: holds — covered by DSDOCS-1\n\nDSDOCS-1: holds — it holds'); JUDGE_RC=0
_run
assert_eq "[C4] a design that passes both checks: pass" "pass" "$OUTCOME"
assert_eq "[C4] one design call" "1" "$CALLS"
assert_eq "[C4] one coverage call" "1" "$JCALLS"

# ── C5 ───────────────────────────────────────────────────────────────────────
DESIGNS=("$NO_WIRING"); JUDGE=("rate limited"); JUDGE_RC=1
_router_rc_classify() { printf -v "$2" '%s' error; printf -v "$3" '%s' router_rate_limited; }
_run
assert_eq "[C5] a failed scripted check: the coverage call still runs" "1" "$JCALLS"
assert_eq "[C5] ...the outcome is unusable" "unusable" "$OUTCOME"
assert_contains "[C5] ...and the result keeps the scripted finding" "$FINDINGS" "which existing file calls the new code"
assert_contains "[C5] ...and says coverage was not checked" "$FINDINGS" "coverage was not checked"
unset -f _router_rc_classify

cleanup_test_env
print_test_results
exit $((FAIL > 0))
