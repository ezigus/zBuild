#!/usr/bin/env bash
# tests/unit/build-prompt-summary-marker-test.sh — build's stop rule points at
# the heading the stage summaries actually use (#2292).
#
# Why: #2271 replaced the "fix these findings" / RESOLVE framing with one
# heading for every failing stage (`— its findings, to answer`). Build's prompt
# and context still said "emit LOOP_COMPLETE … if no STAGE SUMMARY is marked
# RESOLVE" — a marker that no longer exists, so build was told nothing was red
# even while checks failed (the #2138 class, reintroduced). Found monitoring
# #2032 run 37262224567 on engine 33ba7d5.
#
# M1 [change] the composed build prompt never says RESOLVE
# M2 [change] it names the section the engine's block actually uses for earlier
#             stages (Previous work), and a failing stage there by its verdict
# M3 [change] finishing with no change requires answering each finding
#             (`wrong` with a reason) or reporting it not reproduced
# M4 (retired, ADR-067 §2): there is no separate prior-attempt context any
#             more — build's own latest summary is under Previous work
# M5 [change] the plain-prompt lint refuses RESOLVE in model-facing text
# M6 [change] the run-status comment and the cycle banner do not label their
#             count RESOLVE
# M7 [change] one answer vocabulary: the prompt asks for `wrong — not
#             reproduced: <path>` and offers no separate NOT_REPRODUCED form
#             (#2322: the router did not know that word, so the answer was lost)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"
print_test_header "build's stop rule points at the real summary heading (#2292)"
setup_test_env "build-prompt-summary-marker"

# The heading the summary block emits for a failing stage — read, not assumed.
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh" >/dev/null 2>&1 || true
S="$TEST_TEMP_DIR/state"; PR="$TEST_TEMP_DIR/plugins"; mkdir -p "$S/artifacts" "$PR/tool/chk"
printf 'id: chk\nkind: tool\nprovides:\n  role: chk\n  output: 1\noutputs:\n  - id: chk-summary\n    path: ${artifact_dir}/chk-summary.md\n    format: markdown\n    required: false\n    summary: true\n    topic: tests\n' > "$PR/tool/chk/manifest.yaml"; zb_test_stage_of "$PR/tool/chk/manifest.yaml"
printf '## chk — fail\n\n- a problem\n' > "$S/artifacts/chk-summary.md"
printf '{"stage_statuses":{"chk":"failed"},"stage_verdicts":{"chk":"fail"}}\n' > "$S/pipeline-state.json"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh" >/dev/null 2>&1 || true
_blk="$( _TPL_STAGES=(chk); _stage_block_previous_work build "$S" "$PR" "$(_inputs_resolve_stage build "$PR" "$S")" "$S" 2>/dev/null )"
_heading="$(grep -E '^An earlier output \(verdict: fail\)' <<< "$_blk")"
assert_contains "fixture: a failing stage's heading was read" "$_heading" "(verdict: fail)"

# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" 2>/dev/null || true
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build
# The stop rule lives in the instructions; the body carries the rest.
_out="$TEST_TEMP_DIR/prompt.txt"
_instr="$(_build_compose_instructions "lib/a.sh" 2>/dev/null)"
_build_compose_prompt_body "$_out" "== HEADER ==" "PLAN" "$_instr" "" "tests/x-test.sh" \
    "$(printf 'SPEC-1\ta requirement')" 1 >/dev/null 2>&1 || true
PROMPT="$(cat "$_out" 2>/dev/null)"
assert_contains "fixture: the build prompt was composed" "$PROMPT" "LOOP_COMPLETE"

if grep -qF 'RESOLVE' <<< "$PROMPT"; then
    assert_fail "[M1] the build prompt never says RESOLVE" "$(grep -F RESOLVE <<< "$PROMPT" | sed -n 1,2p)"
else
    assert_pass "[M1] the build prompt never says RESOLVE"
fi
assert_contains "[M2] it names the section earlier stages arrive in" "$PROMPT" "under Previous work"
assert_contains "[M2] …and what a failed result there shows" "$PROMPT" "A failed result under Previous work"
assert_contains "[M3] finishing with no change needs each finding answered" "$PROMPT" "wrong — "
if grep -qF 'NOT_REPRODUCED' <<< "$PROMPT"; then
    assert_fail "[M7] the build prompt offers no separate NOT_REPRODUCED form" "$(grep -F NOT_REPRODUCED <<< "$PROMPT")"
else
    assert_pass "[M7] the build prompt offers no separate NOT_REPRODUCED form"
fi
assert_contains "[M7] it asks for wrong, with not reproduced as the reason" "$PROMPT" \
    "wrong — not reproduced: <the path you ran>"

R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/config" "$R/plugins/x"
printf '%s\n' 'cat <<EOF' 'If no summary is marked RESOLVE, stop.' 'EOF' > "$R/plugins/x/a.sh"
printf 'plugins/x/a.sh\n' > "$R/config/model-facing-sources.txt"
bash "$REPO_ROOT/scripts/lib/lint-plain-prompts.sh" "$R" >/dev/null 2>&1; _lrc=$?
assert_eq "[M5] the plain-prompt lint refuses RESOLVE" "1" "$_lrc"

mapfile -t _ep_cycle_orchestrator < <(zb_test_engine_parts "$REPO_ROOT" core/pipeline/cycle-orchestrator.sh)
_m6="$(grep -nE 'RESOLVE' "$REPO_ROOT/scripts/lib/run-status-render.sh" "${_ep_cycle_orchestrator[@]}" 2>/dev/null \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
assert_eq "[M6] the run-status comment and cycle banner do not say RESOLVE" "" "$_m6"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
