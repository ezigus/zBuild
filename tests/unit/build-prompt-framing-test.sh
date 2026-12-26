#!/usr/bin/env bash
# Tests: build prompt v2 framing — the design's steps / the job /
# CURRENT ITERATION FEEDBACK sections + iter N/MAX banner (#571).
#
# Verifies the three-section structure the LLM sees:
#   - Iter 1: banner + the design's steps + the job, NO FEEDBACK section.
#   - Iter 2+: same; prior-stage findings arrive as the router's STAGE
#     SUMMARIES block, not a composed section (#2124 retired the readers).
#   - Banner shows "iter N/MAX" accurately.
#   - the bespoke feedback readers are retired (#2124).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build prompt v2 framing (#571)"
setup_test_env "build-prompt-framing"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR"

# Capture the assembled prompt by mocking route_to_model_loop.
export _MOCK_ROUTE_CAPTURE="$TEST_TEMP_DIR/route-prompt.txt"

# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build

route_to_model_loop() {
    local _prompt_file="$2"
    [[ -f "$_prompt_file" ]] && cp "$_prompt_file" "$_MOCK_ROUTE_CAPTURE"
    _ROUTE_LOOP_ITERATIONS=1
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_INPUT_TOKENS=0
    _ROUTE_LOOP_OUTPUT_TOKENS=0
    return 0
}

# Surface max iter to header — route resolver returns 3 so banner reads "iter N/3".
_route_resolve_max_iterations() { echo 3; }

# Fresh git repo so the post-loop `git diff HEAD` capture works.
_FRAMING_REPO="$TEST_TEMP_DIR/framing-repo"
mkdir -p "$_FRAMING_REPO"
( cd "$_FRAMING_REPO" && git init -q && git config user.email t@t && git config user.name t \
    && echo seed > seed.txt && git add seed.txt && git commit -q -m seed ) >/dev/null
export ZBUILD_REPO_ROOT="$_FRAMING_REPO"

# Pass-through redaction (no manifest needed for framing tests).
apply_scope_redaction() {
    local in="$1" out="$2"
    cp "$in" "$out"
    return 0
}

artifact_dir="$TEST_TEMP_DIR/state/artifacts"
mkdir -p "$artifact_dir"
plan_path="$artifact_dir/plan.json"
cat > "$plan_path" <<'EOF'
{
  "title": "Framing fixture plan",
  "goal": "Verify prompt v2 framing sections",
  "steps": [
    {"id": 1, "description": "do thing", "files": ["a.sh"]}
  ]
}
EOF

scope_manifest="$TEST_TEMP_DIR/state/scope-manifest.md"
touch "$scope_manifest"

# ─── Iter 1 — no cycle context, no FEEDBACK section ─────────────────────────
unset ZBUILD_CYCLE_ITER ZBUILD_CYCLE_FEEDBACK_DIR
: > "$_MOCK_ROUTE_CAPTURE"

set +e
_build_stage_run_inner \
    "$scope_manifest" \
    "$plan_path" \
    "$artifact_dir/diff.patch" \
    "$artifact_dir/build-output.json" \
    "$artifact_dir" >/dev/null 2>&1
rc1=$?
set -e

assert_eq "F1: iter 1 build inner rc=0" "0" "$rc1"

iter1_prompt="$(cat "$_MOCK_ROUTE_CAPTURE" 2>/dev/null || echo '')"

# F2: no iteration banner — it told the model a different number from the
# loop it was in; the engine's rules state the budget (ADR-067 §2).
assert_eq "F2: iter 1 prompt carries no iteration banner" "0" \
    "$(grep -c 'ZBUILD BUILD' <<< "$iter1_prompt" || true)"
assert_eq "F2: iter 1 prompt opens with From the repo" "## From the repo" "${iter1_prompt%%$'\n'*}"

# F3: the design's steps, under a heading that says whose they are (the plan
# stage was merged into design: nothing build is shown is a plan or the issue)
assert_contains "F3: iter 1 has the design's steps section" "$iter1_prompt" \
    "### THE PLAN'S STEPS"
_f3_lp="$(tr '[:upper:]' '[:lower:]' <<< "$iter1_prompt")"
_f3_lp="${_f3_lp//design part/}"  # a kind's name is a record's name
if [[ "$_f3_lp" == *"the design"* ]]; then
    assert_fail "F3: build's prompt names no stage as an ordinary word (#2868: the plan, never the design)" "it says: the design"
else
    assert_pass "F3: build's prompt names no stage as an ordinary word (#2868: the plan, never the design)"
fi

# F4: What you own opens with build's job
assert_contains "F4: iter 1 states build's job" "$iter1_prompt" \
    "Your job is to edit the working tree"

# F5 (#2124): no per-iteration feedback section — findings arrive as the router's
# STAGE SUMMARIES block, never composed here.
if grep -qF "## CURRENT ITERATION FEEDBACK" <<< "$iter1_prompt"; then
    assert_fail "F5: the prompt composes no CURRENT ITERATION FEEDBACK section" \
        "found retired section"
else
    assert_pass "F5: the prompt composes no CURRENT ITERATION FEEDBACK section"
fi

# ─── Iter 2 — cycle context ─────────────────────────────────────────────────
export ZBUILD_CYCLE_ITER=2

: > "$_MOCK_ROUTE_CAPTURE"

set +e
_build_stage_run_inner \
    "$scope_manifest" \
    "$plan_path" \
    "$artifact_dir/diff.patch" \
    "$artifact_dir/build-output.json" \
    "$artifact_dir" >/dev/null 2>&1
rc2=$?
set -e

assert_eq "F6: iter 2 build inner rc=0" "0" "$rc2"

iter2_prompt="$(cat "$_MOCK_ROUTE_CAPTURE" 2>/dev/null || echo '')"

# F7: no iteration banner on iter 2 either
assert_eq "F7: iter 2 prompt carries no iteration banner" "0" \
    "$(grep -c 'iter 2/3' <<< "$iter2_prompt" || true)"

# F8: the design's steps + the job still present
assert_contains "F8: iter 2 has the design's steps section" "$iter2_prompt" \
    "### THE PLAN'S STEPS"
assert_contains "F8: iter 2 states build's job" "$iter2_prompt" \
    "Your job is to edit the working tree"

# F9–F11 (#2124): retired with the readers they exercised — see the guard below.

# ─── F12: _build_render_task_header emits banner with the loop's round ──────
# #2439: one model call per try, so there is no call count to show.
if declare -F _build_render_task_header >/dev/null 2>&1; then
    hdr="$(_build_render_task_header 2)"
    assert_contains "F12: header banner contains 'ZBUILD BUILD'" "$hdr" "ZBUILD BUILD"
    assert_contains "F12: header banner contains 'round 2'" "$hdr" "round 2"
else
    assert_fail "F12: _build_render_task_header helper must exist" "missing"
fi

# ─── #2124: the bespoke feedback readers are retired ─────────────────────────
# No shipped template wires test_assessment/review/acceptance feedback into
# build since #1979 — findings arrive as engine-collected STAGE SUMMARIES. The
# readers stayed, and so did three prompt sections nothing could ever fill;
# one of them ("ACCEPTANCE COVERAGE GAPS … add [SPEC-n] tags") instructed the
# builder to edit the testfiles #2022 forbids it to touch. Their presence is
# what misled the #1841 diagnosis into "feedback was never delivered".
print_test_section "#2124: retired feedback readers"
# #2508: _build_read_prior_assessment is retired too — it fed only the
# mechanical out-of-scope detection (scope expansion), and build has no file
# list left to widen (ADR-069 §5).
for _fn in _build_read_prior_review _build_read_prior_acceptance _build_read_prior_assessment; do
    if declare -F "$_fn" >/dev/null 2>&1; then
        assert_fail "[#2124] $_fn is retired" "still defined"
    else
        assert_pass "[#2124] $_fn is retired"
    fi
done
# Declared inputs are retired (ADR-067 §1, amended 2026-10-12): build reads
# test_failures_summary from the index of every stage's latest output.
assert_eq "[#2124] build declares no inputs: — test_failures_summary comes from the index" "" \
    "$(grep -E '^inputs:' "$REPO_ROOT/config/stages/build.yaml" || true)"
for _sec in "CURRENT ITERATION FEEDBACK" "PRIOR REVIEW FEEDBACK" "ACCEPTANCE COVERAGE GAPS"; do
    if grep -qF "$_sec" "$REPO_ROOT/plugins/agent/build/lib/prompt.sh"; then
        assert_fail "[#2124] prompt.sh no longer renders '$_sec'" "section still present"
    else
        assert_pass "[#2124] prompt.sh no longer renders '$_sec'"
    fi
done

# ─── #2138: a prior build that changed nothing is not "done" ──────────────────
# "verdict=pass and touched 0 file(s) … emit LOOP_COMPLETE immediately" was
# obeyed verbatim by iteration 1 of run 35355623656 on a red suite.
print_test_section "PRIOR BUILD is retired (ADR-067 §2)"
# Build's own latest summary reaches it under the engine's Previous work, like
# every stage's latest output; the build plugin no longer reads and words it.
if declare -F _build_read_prior_build_summary >/dev/null 2>&1; then
    assert_fail "[PB] the PRIOR BUILD reader is gone" "still defined"
else
    assert_pass "[PB] the PRIOR BUILD reader is gone"
fi
assert_eq "[PB] no prompt carries a PRIOR BUILD section" "0" \
    "$(grep -c '## PRIOR BUILD' <<< "$iter1_prompt$iter2_prompt" || true)"

# ─── (#2183) the prompt permits reporting a finding that does not reproduce ─
# It used to say "'nothing to do' is not an available answer" while a RESOLVE
# summary stood, so a builder holding a passing test had no way to say so.
print_test_section "#2183: a finding that does not reproduce can be reported"
# Read the shipped text directly: this is the prompt the stage sends, and the
# rule under test is a property of that text, not of how it is assembled.
_t2183="$(sed -n '/### Saying you are done/,/### Running tests/p' \
    "$REPO_ROOT/plugins/agent/build/lib/prompt.sh" 2>/dev/null || true)"
assert_contains "[#2183] premise: the section under test was read" "$_t2183" "LOOP_COMPLETE"
assert_contains "[#2183] the prompt tells it how to report a non-reproduction" \
    "$_t2183" "does not reproduce"
if grep -q "not an available answer" <<< "$_t2183"; then
    assert_fail "[#2183] the blanket ban on 'nothing to do' is gone" "still present"
else
    assert_pass "[#2183] the blanket ban on 'nothing to do' is gone"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
