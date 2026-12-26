#!/usr/bin/env bash
# tests/unit/design-one-call-test.sh — design makes one model call per run,
# and a design that fails its checks is run again by the engine, its findings
# kept for the next try (ADR-067 §1 amended).
#
# Why: #1944 run 38883031887 made 12 design calls in two rounds and wrote
# nothing. Each call started from scratch with the same prompt, because a call
# that ran out of time deleted design.md — the last good design never reached
# the next try. A repeat inside the stage had nothing new to work from.
#
# D1 [change] one model call per run, even when its design fails a check
# D2 [change] a design that fails its checks is `unusable` (the engine re-runs
#             the stage), and its findings are design's open records, which the
#             next try is shown (#2678: design's records — no working copy and
#             no separate last good design: the records are always the newest)
# D8 [change] the prompt says which findings are design's: only those a
#             change to the design would fix
# D9 [guard]  a call cut off after writing records that pass still counts
# D10 [change] each shipped template runs design at most 3 times (retry: 2),
#             and a design that still fails ends the run (stop_run_on_fail)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design makes one call per run (ADR-067 §1)"
setup_test_env "design-one-call"

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
export ZBUILD_RUN_ID="design-one-call" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

GOOD=$'DSWORK: proposed — the docs say so\ntype: spec\ntag: no-code\nrequirements: RQWORK-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
NO_WIRING=$'DSWORK: proposed — the docs say so\ntype: spec\ntag: no-code\nrequirements: RQWORK-1'

# The model: the design call writes WRITE to the reply file its prompt names
# and returns RC (124: ran out of time); the validator answers that it holds.
WRITE=""; RC=0
route_to_model() {
    if [[ "$2" == *"You are checking whether a PLAN"* ]]; then
        printf 'RQWORK-1: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n'; return 0
    fi
    local n t
    n=$(( $(cat "$TEST_TEMP_DIR/design-calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/design-calls"
    printf '%s\n' "$2" > "$TEST_TEMP_DIR/design-prompt-$n"
    t="$(grep -m1 -oE '/[^ ]*design-reply\.txt' <<< "$2")"
    [[ -n "$WRITE" && -n "$t" ]] && printf '%s\n' "$WRITE" > "$t"
    return "$RC"
}

_fresh() {
    local d="$TEST_TEMP_DIR/run"
    rm -rf "$d"; mkdir -p "$d/state/artifacts"
    git -C "$d" init -q >/dev/null 2>&1
    export ZBUILD_REPO_ROOT="$d"
    export ZBUILD_EVENTS_JSONL="$d/state/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    _F_ART="$d/state/artifacts"
    printf 'scope: all\n' > "$d/state/scope-manifest.md"
    zb_test_stage_index "$d/state/stage-inputs.json" "intake_records=$(zb_test_requirements "$d/req/artifacts" '{"requirements":[{"id":"RQWORK-1","text":"the docs say so"}]}')"
    export ZBUILD_STAGE_INPUTS="$d/state/stage-inputs.json"
}
_run() {
    rm -f "$TEST_TEMP_DIR"/design-calls "$TEST_TEMP_DIR"/design-prompt-*
    _design_stage_run_inner "$TEST_TEMP_DIR/run/state/scope-manifest.md" "$_F_ART" >/dev/null 2>&1
    STAGE_RC=$?
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$_F_ART/design-output.json" 2>/dev/null || echo MISSING)"
    FINDINGS="$(jq -r '.records[]? | select(.kind == "finding" and .state == "open") | .text' "$_F_ART/design-output.json" 2>/dev/null)"
    CALLS="$(cat "$TEST_TEMP_DIR/design-calls" 2>/dev/null || echo 0)"
}

# ── D1 + D2 ──────────────────────────────────────────────────────────────────
_fresh; WRITE="$NO_WIRING"; RC=0
_run
assert_eq "[D1] one model call, though its design fails a check" "1" "$CALLS"
assert_eq "[D2] a design that fails its checks is unusable" "unusable" "$OUTCOME"
assert_contains "[D2] its finding is design's open record" "$FINDINGS" "which existing file calls the new code"
# #2470 (ADR-067 §8): the summary says where the findings are, never copies them.
assert_contains "[D2] the summary says where the findings are (#2866: no stage named)" "$(cat "$_F_ART/design-summary.md" 2>/dev/null)" "The findings are the plan's open records"
# shellcheck source=../lib/stage-named.sh
source "$REPO_ROOT/tests/lib/stage-named.sh"
assert_eq "[#2866/DN2] a failed try's summary and its reason name no stage" "|" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "$(tail -n +2 "$_F_ART/design-summary.md" 2>/dev/null)")|$(zb_test_other_stage_words "$REPO_ROOT" "$(jq -r '.reason // ""' "$_F_ART/design-output.json" 2>/dev/null)")"

# ── D8 ───────────────────────────────────────────────────────────────────────
assert_contains "[D8] the prompt says a finding is design's only if a design change would fix it" \
    "$(cat "$TEST_TEMP_DIR/design-prompt-1" 2>/dev/null)" "only if changing the plan would fix it"

# ── D9 ───────────────────────────────────────────────────────────────────────
_fresh; WRITE="$GOOD"; RC=124
_run
assert_eq "[D9] cut off after writing records that pass: pass" "pass" "$OUTCOME"

# ── D10 ──────────────────────────────────────────────────────────────────────
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
for _tpl in simple deployed; do
    _TPL_STAGES=(); _TPL_CYCLES=()
    load_template "$REPO_ROOT/config/templates/$_tpl.yaml" >/dev/null 2>&1
    assert_eq "[D10] $_tpl: the engine re-runs design twice (3 runs in all)" "2" "$(template_stage_retry design)"
    assert_eq "[D10] $_tpl: a design that still fails ends the run" "design" \
        "$(printenv _TPL_CYCLE_STOP_RUN_build_test_cycle || true)"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
