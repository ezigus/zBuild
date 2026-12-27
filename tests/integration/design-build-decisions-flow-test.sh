#!/usr/bin/env bash
# Integration: design's decisions (#2678: its decision records) flow to the PERSISTED build prompt
# artifact, in the right order (#916 / ADR-077).
#
# Unlike the unit test (which inspects the mock-router capture), this drives the
# build stage through real artifact paths and asserts the on-disk build-prompt.txt
# carries the ## THE PLAN'S DECISIONS section, sourced from a design.md as the design
# stage would emit it, AND that the section is ordered before ## ACCEPTANCE TESTS.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "design→build decision-prose flow (#916 / ADR-077)"
setup_test_env "design-build-decisions-flow-916"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_RUN_ID="design-build-flow-$$"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts"

# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build

# Mock the router loop so no real model runs; the prompt artifact is written
# before the loop is invoked, so we inspect it on disk after the run.
# shellcheck disable=SC2317
route_to_model_loop() {
    _ROUTE_LOOP_ITERATIONS=1
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_INPUT_TOKENS=0
    _ROUTE_LOOP_OUTPUT_TOKENS=0
    _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    return 0
}
# shellcheck disable=SC2317
_route_resolve_max_iterations() { echo 3; }
# shellcheck disable=SC2317
_route_loop_close_final_banner() { return 0; }
# shellcheck disable=SC2317
apply_scope_redaction() { local in="$1" out="$2"; [[ -f "$in" ]] && cp "$in" "$out"; return 0; }

_FLOW_REPO="$TEST_TEMP_DIR/flow-repo"
mkdir -p "$_FLOW_REPO"
( cd "$_FLOW_REPO" && git init -q && git config user.email t@t && git config user.name t \
    && echo seed > seed.txt && mkdir -p tests/unit \
    && printf 'assert "[DSFLOW-1] registers" 1 1\n' > tests/unit/build-design-decisions-test.sh \
    && git add -A && git commit -q -m seed ) >/dev/null
export ZBUILD_REPO_ROOT="$_FLOW_REPO"

ARTIFACT_DIR="$ZBUILD_STATE_DIR/artifacts"
PLAN_JSON="$ARTIFACT_DIR/design-output.json"
SCOPE_MANIFEST="$ZBUILD_STATE_DIR/scope-manifest.md"
DIFF_PATCH="$ARTIFACT_DIR/diff.patch"
SUMMARY_JSON="$ARTIFACT_DIR/build-output.json"
PROMPT_ARTIFACT="$ARTIFACT_DIR/build-prompt.txt"
touch "$SCOPE_MANIFEST"
unset ZBUILD_CYCLE_ITER ZBUILD_CYCLE_FEEDBACK_DIR

# Design's records as the design stage writes them (#2678): a decision and a
# SPEC (#2508: no test files — the acceptance test is found by its tag).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
mkdir -p "$ARTIFACT_DIR"
ZBUILD_RUN_ID=flow ZBUILD_STAGE_TRY=1 zb_test_design "$ARTIFACT_DIR" $'DSEVNT: proposed — Build MUST register the new event in config/event-schema.json — a UNIQUE_FLOW_MARKER directive.\ntype: decision\n\nDSFLOW: proposed — build registers the event\ntype: spec\ntag: code\nrequirements: RQFLOW-1\nparts: When: build runs\nparts: Then: the event is registered\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null

set +e
(   # the engine's blocks as its dispatch writes them: the plan's records are drawn under Records
    zb_test_stage_index "$ARTIFACT_DIR/idx.json" "design_records=$PLAN_JSON"; export ZBUILD_STAGE_INPUTS="$ARTIFACT_DIR/idx.json"
    zb_test_dispatch_blocks build "$ZBUILD_STATE_DIR" design
    _build_stage_run_inner "$SCOPE_MANIFEST" "$PLAN_JSON" "$DIFF_PATCH" \
        "$SUMMARY_JSON" "$ARTIFACT_DIR" >/dev/null 2>&1
)
rc=$?
set -e
assert_eq "IT1: _build_stage_run_inner rc=0" "0" "$rc"
assert_file_exists "IT1: build-prompt.txt artifact persisted" "$PROMPT_ARTIFACT"

prompt="$(cat "$PROMPT_ARTIFACT" 2>/dev/null || echo '')"

if grep -qF "## THE PLAN'S DECISIONS" <<< "$prompt"; then
    assert_pass "IT2: persisted build prompt carries ## THE PLAN'S DECISIONS"
else
    assert_fail "IT2: build-prompt.txt must contain ## THE PLAN'S DECISIONS" "not found"
fi
assert_eq "IT3: decision prose reached the persisted prompt: once, under Records" "1|1" \
    "$(grep -cF UNIQUE_FLOW_MARKER <<< "$prompt")|$(awk '/^## Records$/{on=1;next} /^## /{on=0} on' <<< "$prompt" | grep -cF UNIQUE_FLOW_MARKER)"

# Ordering: THE PLAN'S DECISIONS must appear BEFORE ACCEPTANCE TESTS.
dd_line="$(printf '%s\n' "$prompt" | grep -n "## THE PLAN'S DECISIONS" | sed -n 1p | cut -d: -f1)"
at_line="$(printf '%s\n' "$prompt" | grep -n "## ACCEPTANCE TESTS" | sed -n 1p | cut -d: -f1)"
if [[ -n "$dd_line" && -n "$at_line" && "$dd_line" -lt "$at_line" ]]; then
    assert_pass "IT4: THE PLAN'S DECISIONS ordered before ACCEPTANCE TESTS ($dd_line < $at_line)"
else
    assert_fail "IT4: THE PLAN'S DECISIONS must precede ACCEPTANCE TESTS" "dd=$dd_line at=$at_line"
fi

# Fenced content (the acceptance block) must NOT be duplicated into the
# decisions section; assert the in-fence content is excluded from prose.
# Boundary: slice between THE PLAN'S DECISIONS and ACCEPTANCE TESTS section lines
# (computed above) — NOT the next '## ', because the design prose itself carries
# '## Decision'/'## Context' headings that would truncate the slice early and
# make this check vacuously pass (Copilot review).
if [[ -n "$dd_line" && -n "$at_line" && "$dd_line" -lt "$at_line" ]]; then
    dd_section="$(printf '%s\n' "$prompt" | sed -n "$((dd_line + 1)),$((at_line - 1))p")"
else
    dd_section="$(printf '%s\n' "$prompt" | awk '/## THE PLAN\047S DECISIONS/{f=1;next} f{print}')"
fi
if grep -qF '```' <<< "$dd_section"; then
    assert_fail "IT5: decisions section must not contain a fenced block" "fence leaked: $dd_section"
else
    assert_pass "IT5: decisions section (THE PLAN'S DECISIONS..ACCEPTANCE TESTS) excludes fences"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
