#!/usr/bin/env bash
# Tests: build plugin assembles its prompt with design's steps (#470; #2678: design's records)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build plugin prompt rendering (#470)"
setup_test_env "plugin-build-render"

# Sandbox state/events so build plugin's emits don't escape.
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR"

# #467: build now calls route_to_model_loop (ADR-027 Pattern 2). Mock the loop
# entry point and capture the prompt-file contents that the plugin assembled.
export _MOCK_ROUTE_CAPTURE="$TEST_TEMP_DIR/route-prompt.txt"

# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build

route_to_model_loop() {
    # Args: tier prompt_file cwd max_iterations [flags...]
    local _prompt_file="$2"
    [[ -f "$_prompt_file" ]] && cp "$_prompt_file" "$_MOCK_ROUTE_CAPTURE"
    _ROUTE_LOOP_ITERATIONS=1
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_INPUT_TOKENS=0
    _ROUTE_LOOP_OUTPUT_TOKENS=0
    return 0
}

# Ensure repo root for diff capture points at a fresh git repo.
_RENDER_REPO="$TEST_TEMP_DIR/render-repo"
mkdir -p "$_RENDER_REPO"
( cd "$_RENDER_REPO" && git init -q && git config user.email t@t && git config user.name t \
    && echo seed > seed.txt && git add seed.txt && git commit -q -m seed ) >/dev/null
export ZBUILD_REPO_ROOT="$_RENDER_REPO"

# Stub apply_scope_redaction to be pass-through (no manifest required).
apply_scope_redaction() {
    local in="$1" out="$2"
    cp "$in" "$out"
    return 0
}

# ── Fixture: design's records, one step (#2678) ──
artifact_dir="$TEST_TEMP_DIR/state/artifacts"
mkdir -p "$artifact_dir"
design_records="$artifact_dir/design-output.json"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
ZBUILD_RUN_ID=render ZBUILD_STAGE_TRY=1 zb_test_design "$artifact_dir" $'DSONE: proposed — it works\ntype: spec\ntag: code\nrequirements: RQONE-1\nparts: When: it runs\nparts: Then: it works\n\nDSSTEP: proposed — step one\ntype: step\nareas: a.sh\nserves: DSONE-1\nwork: the change — serves DSONE-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null

# A test this branch wrote for DSONE-1, found by its tag: committed on a work
# branch, as test-author leaves it (ADR-069 §4).
mkdir -p "$_RENDER_REPO/tests"; printf 'assert_eq "[DSONE-1] it works" 1 1\n' > "$_RENDER_REPO/tests/one-test.sh"
( cd "$_RENDER_REPO" && git checkout -q -b work && git add tests && git commit -q -m tests ) >/dev/null

scope_manifest="$TEST_TEMP_DIR/state/scope-manifest.md"
touch "$scope_manifest"

# ── Run the inner build function ──
set +e
_build_stage_run_inner \
    "$scope_manifest" \
    "$design_records" \
    "$artifact_dir/diff.patch" \
    "$artifact_dir/build-output.json" \
    "$artifact_dir" >/dev/null 2>&1
rc=$?
set -e

# ─── IB1: build inner returns 0 with mocked router ───────────────────────────
assert_eq "IB1 build inner rc=0 with empty diff" "0" "$rc"

# ─── IB2: captured prompt contains markdown heading, not raw JSON ────────────
captured="$(cat "$_MOCK_ROUTE_CAPTURE" 2>/dev/null || echo '')"
# #2590 (ADR-069): the steps by their own ids, as the step check names them —
# replacing the plan's markdown rendering (#470). Its words and areas are its
# record's, under Records (build-told-rules TB3, ADR-067 §2).
assert_contains "IB2 prompt says where the steps are" "$captured" "the design-part records of type step, under Records"
_ib2="$(awk '/^## What you judge against$/{on=1;next} /^## /{on=0} on' <<< "$captured")"
if [[ "$_ib2" == *"step one"* || "$_ib2" == *DSSTEP-1* ]]; then assert_fail "IB2 ...neither its words nor its id in build's own section" "$_ib2"; else assert_pass "IB2 ...neither its words nor its id in build's own section"; fi

# ─── IB3: raw JSON shape is NOT in the prompt ────────────────────────────────
if grep -qF '"title": "Test plan"' <<< "$captured"; then
    assert_fail "IB3 raw plan.json content not in prompt" "raw JSON leaked"
else
    assert_pass "IB3 raw plan.json content not in prompt"
fi

# ─── IB4: the tag is the SPEC's own id ──────────────────────────────────────
# #2678: design's ids are DS<code>-n; a SPEC-1 the design does not have tells
# build the wrong tag.
assert_contains "IB4 each SPEC's assertions are labelled with its own id" "$captured" \
    "labelled with its tag, [<its id>]"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
