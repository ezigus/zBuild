#!/usr/bin/env bash
# Tests: plugins/agent/build — build stage agent (issues #341, #467): its stage contract: result_contract, inputs, interrupts, the router budget
# (split from build-test.sh, ADR-065; the shared fixture is build-stage-fixture.sh).
# shellcheck disable=SC2034,SC2154  # the variables this file and build-stage-fixture.sh share: set in one, read in the other
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"

print_test_header "plugin: build — its stage contract: result_contract, inputs, interrupts, the router budget"

setup_test_env "plugin-build-stage-run"
# shellcheck source=./build-stage-fixture.sh
source "$SCRIPT_DIR/build-stage-fixture.sh"

# ─── SPEC-8: manifest declares output: 1 (#2366) ─────────────────────
print_test_section "SPEC-8: build manifest declares output: 1 under provides"

_manifest_rc="$(grep -oE '^[[:space:]]+output:[[:space:]]*[0-9]+' "$PLUGIN_DIR/manifest.yaml" | grep -oE '[0-9]+')"
assert_eq "[SPEC-8] manifest provides.output == 1" "1" "$_manifest_rc"
if grep -q 'valid_verdicts' "$REPO_ROOT/config/stages/build.yaml"; then
    assert_fail "[SPEC-8] a contract-3 manifest declares no valid_verdicts" "found"
else
    assert_pass "[SPEC-8] a contract-3 manifest declares no valid_verdicts"
fi

# ─── SPEC-13: build_stage_run returns rc=1 when state_file absent ─────────────
print_test_section "SPEC-27: build_stage_run returns rc=1 when state_file argument is absent"

_S13_ARTIFACT_DIR="$TEST_TEMP_DIR/spec13-artifacts"
mkdir -p "$_S13_ARTIFACT_DIR"
set +e
ZBUILD_ARTIFACT_DIR="$_S13_ARTIFACT_DIR" build_stage_run "build" "" >/dev/null 2>&1
rc_s13=$?
set -e
assert_exit_code "[SPEC-27] build_stage_run returns rc=1 (not rc=2) when state_file absent" "1" "$rc_s13"
# ADR-054 §4: the result is owed on this path too, not only on the paths that
# reached a state dir. #2053/#2057 were both this defect class in another plugin.
_s13_summary="$_S13_ARTIFACT_DIR/build-output.json"
assert_file_exists "[SPEC-27] build-output.json written when state_file absent" "$_s13_summary"
assert_eq "[SPEC-27] state_file-absent summary has output: 1" \
    "1" "$(jq -r '.output // ""' "$_s13_summary" 2>/dev/null || echo "")"
assert_eq "[SPEC-27] state_file-absent summary has outcome:broken" \
    "broken" "$(jq -r '.outcome // ""' "$_s13_summary" 2>/dev/null || echo "")"
assert_eq "[SPEC-27] state_file-absent summary has reason:missing_state_file" \
    "missing_state_file" "$(jq -r '.reason // ""' "$_s13_summary" 2>/dev/null || echo "")"

# ─── SPEC-6/7: build_stage_run reads paths from ZBUILD_STAGE_INPUTS ───────────
print_test_section "SPEC-25/26: build_stage_run reads scope_manifest and plan from ZBUILD_STAGE_INPUTS"

STATE_DIR_SI="$TEST_TEMP_DIR/state_si"
mkdir -p "$STATE_DIR_SI"
# Custom paths — NOT the default locations build_stage_run would derive from state_dir.
mkdir -p "$TEST_TEMP_DIR/custom"
CUSTOM_SCOPE_SI="$TEST_TEMP_DIR/custom/scope-manifest.md"
CUSTOM_PLAN_SI="$TEST_TEMP_DIR/custom/plan.json"
cat > "$CUSTOM_SCOPE_SI" <<'EOF'
+ fixtures/
EOF
cat > "$CUSTOM_PLAN_SI" <<'EOF'
{
  "schema_version": 1,
  "goal": "ZBUILD_STAGE_INPUTS test",
  "files": ["fixtures/si-test.txt"],
  "steps": []
}
EOF

# ZBUILD_STAGE_INPUTS index pointing to the custom (non-default) paths.
STAGE_INPUTS_SI="$TEST_TEMP_DIR/stage-inputs.json"
mkdir -p "$TEST_TEMP_DIR/custom/artifacts"   # another run's folder, its scope manifest beside it
zb_test_stage_index "$STAGE_INPUTS_SI" "$TEST_TEMP_DIR/custom/artifacts"

STATEFILE_SI="$STATE_DIR_SI/state.json"
printf '{}' > "$STATEFILE_SI"
# NOTE: default paths ($STATE_DIR_SI/scope-manifest.md and $STATE_DIR_SI/artifacts/plan.json)
# do NOT exist — if ZBUILD_STAGE_INPUTS is NOT read, build_stage_run fails with rc=1.

REPO_SI="$(setup_build_repo "repo_si")"
export ZBUILD_REPO_ROOT="$REPO_SI"
export ZBUILD_STATE_DIR="$STATE_DIR_SI"
ZBUILD_RUN_START_COMMIT="$(git -C "$REPO_SI" rev-parse HEAD)"; export ZBUILD_RUN_START_COMMIT
MOCK_LOOP_EDIT_FILE="fixtures/si-test.txt"
MOCK_LOOP_EDIT_CONTENT="si-content"
MOCK_LOOP_ITERATIONS=1
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_RC=0

export ZBUILD_STAGE_INPUTS="$STAGE_INPUTS_SI"
set +e
build_stage_run "build" "$STATEFILE_SI" >/dev/null 2>&1
rc_si=$?
set -e
unset ZBUILD_STAGE_INPUTS

if [[ $rc_si -eq 0 ]]; then
    assert_pass "[SPEC-25] build_stage_run reads scope_manifest from ZBUILD_STAGE_INPUTS"
    assert_pass "[SPEC-26] build_stage_run reads plan path from ZBUILD_STAGE_INPUTS"
else
    assert_fail "[SPEC-25] build_stage_run reads scope_manifest from ZBUILD_STAGE_INPUTS (rc=$rc_si)"
    assert_fail "[SPEC-26] build_stage_run reads plan path from ZBUILD_STAGE_INPUTS (rc=$rc_si)"
fi

# SPEC-7 grep assertion: diff.patch references the file declared in the custom plan.
_si_diff="$STATE_DIR_SI/artifacts/diff.patch"
assert_contains "[SPEC-26] diff.patch from ZBUILD_STAGE_INPUTS run references si-test.txt" \
    "$(cat "$_si_diff" 2>/dev/null || true)" "si-test.txt"

MOCK_LOOP_EDIT_FILE=""
MOCK_LOOP_EDIT_CONTENT=""
MOCK_LOOP_ITERATIONS=1
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_RC=0

# ─── SPEC-14: SIGINT (router_rc=130) → rc=1 + disposition:interrupted in summary ─
print_test_section "SPEC-28: SIGINT (router_rc=130) → rc=1 + v2 disposition:interrupted in build-output.json"

ARTIFACT_DIR_S14="$TEST_TEMP_DIR/artifacts_s14"
mkdir -p "$ARTIFACT_DIR_S14"
PLAN_JSON_S14="$ARTIFACT_DIR_S14/plan.json"
cp "$PLAN_JSON_T3" "$PLAN_JSON_S14"
OUT_DIFF_S14="$ARTIFACT_DIR_S14/diff.patch"
OUT_SUMMARY_S14="$ARTIFACT_DIR_S14/build-output.json"

REPO_S14="$(setup_build_repo "repo_s14")"
export ZBUILD_REPO_ROOT="$REPO_S14"
MOCK_LOOP_RC=130
MOCK_LOOP_REASON="sigint"
MOCK_LOOP_ITERATIONS=1

set +e
_build_stage_run_inner \
    "$SCOPE_MANIFEST" \
    "$PLAN_JSON_S14" \
    "$OUT_DIFF_S14" \
    "$OUT_SUMMARY_S14" \
    "$ARTIFACT_DIR_S14" >/dev/null 2>&1
rc_s14=$?
set -e

assert_exit_code "[SPEC-28] SIGINT returns rc=1 (not rc=130)" "1" "$rc_s14"
assert_file_exists "[SPEC-28] build-output.json written on SIGINT path" "$OUT_SUMMARY_S14"
_s14_rc="$(jq -r '.output // ""' "$OUT_SUMMARY_S14" 2>/dev/null || echo "")"
_s14_disp="$(jq -r '.outcome // ""' "$OUT_SUMMARY_S14" 2>/dev/null || echo "")"
_s14_rsn="$(jq -r '.reason // ""' "$OUT_SUMMARY_S14" 2>/dev/null || echo "")"
assert_eq "[SPEC-28] SIGINT summary has output: 1" "1" "$_s14_rc"
assert_eq "[SPEC-28] SIGINT summary has outcome:interrupted" "interrupted" "$_s14_disp"
assert_eq "[SPEC-28] SIGINT summary has reason:sigint" "sigint" "$_s14_rsn"

MOCK_LOOP_RC=0
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_ITERATIONS=1

# ─── SPEC-15: empty args to _build_stage_run_inner returns rc=1 (not rc=2) ───
# ─── #2111: a rate-limited loop → disposition:unavailable (the run ends) ────
print_test_section "#2111: router_rate_limited → v2 disposition:unavailable + the reset text"
ARTIFACT_DIR_RL="$TEST_TEMP_DIR/artifacts_rl"; mkdir -p "$ARTIFACT_DIR_RL"
cp "$PLAN_JSON_T3" "$ARTIFACT_DIR_RL/plan.json"
REPO_RL="$(setup_build_repo "repo_rl")"
export ZBUILD_REPO_ROOT="$REPO_RL"
MOCK_LOOP_RC=1
MOCK_LOOP_REASON="router_rate_limited"
MOCK_LOOP_ITERATIONS=1
_ROUTE_LOOP_RATE_LIMIT_MESSAGE="LLM rate-limited — resets 3pm (UTC)"
set +e
_build_stage_run_inner "$SCOPE_MANIFEST" "$ARTIFACT_DIR_RL/plan.json" \
    "$ARTIFACT_DIR_RL/diff.patch" "$ARTIFACT_DIR_RL/build-output.json" "$ARTIFACT_DIR_RL" >/dev/null 2>&1
rc_rl=$?
set -e
assert_eq "[#2111] a rate-limited build declares outcome:rate_limited (#2187; not interrupted)" \
    "rate_limited" "$(jq -r '.outcome // ""' "$ARTIFACT_DIR_RL/build-output.json" 2>/dev/null || echo "")"
assert_eq "[#2111] reason names the rate limit" \
    "router_rate_limited" "$(jq -r '.reason // ""' "$ARTIFACT_DIR_RL/build-output.json" 2>/dev/null || echo "")"
assert_contains "[#2111] the reset text rides under data.rate_limit.message" \
    "$(jq -r '.data.rate_limit.message // ""' "$ARTIFACT_DIR_RL/build-output.json" 2>/dev/null || echo "")" "resets 3pm"
assert_eq "[#2111] rc stays in {0,1}" "1" "$rc_rl"
unset _ROUTE_LOOP_RATE_LIMIT_MESSAGE
MOCK_LOOP_RC=0
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_ITERATIONS=1

print_test_section "SPEC-29: _build_stage_run_inner empty required args returns rc=1"

set +e
_build_stage_run_inner "" "" "" "" >/dev/null 2>&1
rc_s15=$?
set -e
assert_exit_code "[SPEC-29] _build_stage_run_inner empty args returns rc=1 (not rc=2)" "1" "$rc_s15"

# ─── SPEC-16: _build_load_context reads design.md from ZBUILD_STAGE_INPUTS ───
print_test_section "SPEC-30: _build_load_context reads design's records from ZBUILD_STAGE_INPUTS"

ARTIFACT_DIR_S16="$TEST_TEMP_DIR/artifacts_s16"
mkdir -p "$ARTIFACT_DIR_S16"
PLAN_JSON_S16="$ARTIFACT_DIR_S16/plan.json"
cat > "$PLAN_JSON_S16" <<'EOF'
{
  "schema_version": 1,
  "goal": "SPEC-16 design path test",
  "files": ["fixtures/s16-test.txt"],
  "steps": []
}
EOF

# Design's records with a unique marker — not at the default artifact_dir location.
CUSTOM_DESIGN_S16="$(zb_test_design "$TEST_TEMP_DIR/custom_design_s16/artifacts" $'DSSXTN: proposed — SPEC-16-UNIQUE-DESIGN-ACCEPTANCE-TEXT-MARKER\ntype: spec\ntag: code\nrequirements: RQSXTN-1\nparts: When: it runs\nparts: Then: the s16 fixture exists')"

# The engine writer's index for that run, handed to build.
STAGE_INPUTS_S16="$TEST_TEMP_DIR/stage-inputs-s16.json"
zb_test_stage_index "$STAGE_INPUTS_S16" "design_records=$CUSTOM_DESIGN_S16"

REPO_S16="$(setup_build_repo "repo_s16")"
export ZBUILD_REPO_ROOT="$REPO_S16"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state_s16"
mkdir -p "$ZBUILD_STATE_DIR"
ZBUILD_RUN_START_COMMIT="$(git -C "$REPO_S16" rev-parse HEAD)"; export ZBUILD_RUN_START_COMMIT
MOCK_LOOP_EDIT_FILE=""
MOCK_LOOP_EDIT_CONTENT=""
MOCK_LOOP_ITERATIONS=1
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_RC=0

: > "$_CAPTURED_PROMPT_FILE"
set +e
(   # the engine's blocks as its dispatch writes them: the plan's records are drawn under Records
    export ZBUILD_STAGE_INPUTS="$STAGE_INPUTS_S16"
    zb_test_dispatch_blocks build "$ZBUILD_STATE_DIR" design
    _build_stage_run_inner \
        "$SCOPE_MANIFEST" \
        "$PLAN_JSON_S16" \
        "$ARTIFACT_DIR_S16/diff.patch" \
        "$ARTIFACT_DIR_S16/build-output.json" \
        "$ARTIFACT_DIR_S16" >/dev/null 2>&1
)
set -e

_s16_prompt="$(cat "$_CAPTURED_PROMPT_FILE")"
_m16="SPEC-16-UNIQUE-DESIGN-ACCEPTANCE-TEXT-MARKER"
assert_eq "[SPEC-30] design's records from ZBUILD_STAGE_INPUTS appear in build prompt: once, under Records" "1|1" \
    "$(grep -cF "$_m16" <<< "$_s16_prompt")|$(awk '/^## Records$/{on=1;next} /^## /{on=0} on' <<< "$_s16_prompt" | grep -cF "$_m16")"

MOCK_LOOP_EDIT_FILE=""
MOCK_LOOP_EDIT_CONTENT=""
MOCK_LOOP_ITERATIONS=1
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_RC=0

# ─── SPEC-20: plugin.sh contains no hardcoded input-path fallbacks ────────────
print_test_section "SPEC-20: plugin.sh has no hardcoded fallback constructions for input artifact paths"

# [guard] STRUCTURAL, not behavioural: this greps for the two constructions the
# migration deletes, so a plugin that hardcoded a DIFFERENT wrong path would still
# pass it. The behaviour — that the paths actually come from the engine's index —
# is proved by SPEC-25/26 (non-default paths are honoured) and SPEC-31 (no index is
# an error, not a silent fallback). SPEC-20 exists to keep the deleted lines from
# creeping back, and is only meaningful alongside those two.
_plugin_sh="$PLUGIN_DIR/plugin.sh"
# CHANGE assertion: at baseline, grep finds the literal construction → assert_fail.
# After removal, grep finds nothing → assert_pass.
_spec20_sm_lines="$(grep -v '^[[:space:]]*#' "$_plugin_sh" | grep 'state_dir/scope-manifest\.md' || true)"
if [[ -n "$_spec20_sm_lines" ]]; then
    assert_fail "[SPEC-20] plugin.sh has no hardcoded state_dir/scope-manifest.md construction" \
        "found: $_spec20_sm_lines"
else
    assert_pass "[SPEC-20] plugin.sh has no hardcoded state_dir/scope-manifest.md construction"
fi
_spec20_pl_lines="$(grep -v '^[[:space:]]*#' "$_plugin_sh" | grep 'artifacts_dir/plan\.json' || true)"
if [[ -n "$_spec20_pl_lines" ]]; then
    assert_fail "[SPEC-20] plugin.sh has no hardcoded artifacts_dir/plan.json construction" \
        "found: $_spec20_pl_lines"
else
    assert_pass "[SPEC-20] plugin.sh has no hardcoded artifacts_dir/plan.json construction"
fi

# ─── SPEC-31: no ZBUILD_STAGE_INPUTS is an engine contract violation, reported as one ─
# The negative counterpart of SPEC-25/26. Once the fallback path constructions are
# gone (SPEC-20) this is a REACHABLE production path, not a calling-convention slip,
# so it owes the same v2 result every other exit path owes (ADR-054 §4).
print_test_section "SPEC-31: build_stage_run with no ZBUILD_STAGE_INPUTS reports missing_stage_inputs"

STATE_DIR_NI="$TEST_TEMP_DIR/state_ni"
mkdir -p "$STATE_DIR_NI"
STATEFILE_NI="$STATE_DIR_NI/state.json"
printf '{}' > "$STATEFILE_NI"
REPO_NI="$(setup_build_repo "repo_ni")"
export ZBUILD_REPO_ROOT="$REPO_NI"
export ZBUILD_STATE_DIR="$STATE_DIR_NI"

unset ZBUILD_STAGE_INPUTS 2>/dev/null || true
set +e
build_stage_run "build" "$STATEFILE_NI" >/dev/null 2>&1
rc_ni=$?
set -e

assert_exit_code "[SPEC-31] build_stage_run returns rc=1 when ZBUILD_STAGE_INPUTS is absent" "1" "$rc_ni"
_ni_summary="$STATE_DIR_NI/artifacts/build-output.json"
assert_file_exists "[SPEC-31] build-output.json written when ZBUILD_STAGE_INPUTS is absent" "$_ni_summary"
assert_eq "[SPEC-31] stage-inputs-absent summary has output: 1" \
    "1" "$(jq -r '.output // ""' "$_ni_summary" 2>/dev/null || echo "")"
assert_eq "[SPEC-31] stage-inputs-absent summary has outcome:broken" \
    "broken" "$(jq -r '.outcome // ""' "$_ni_summary" 2>/dev/null || echo "")"
assert_eq "[SPEC-31] stage-inputs-absent summary has reason:missing_stage_inputs" \
    "missing_stage_inputs" "$(jq -r '.reason // ""' "$_ni_summary" 2>/dev/null || echo "")"

# ─── SPEC-21: the router budget is declared in the manifest, not only the template ─
# ADR-003 §5 (#1816). At the merge-base the manifest declares no `config.router`
# block at all, so manifest_router_knob returns empty for both knobs and these
# assertions fail; they pass only once the budget is written in the manifest.
print_test_section "SPEC-21: build declares its own router budget in the manifest"

# shellcheck source=../../../../core/plugin-registry/manifest-router-budget.sh
source "$REPO_ROOT/core/plugin-registry/manifest-router-budget.sh"
assert_eq "[SPEC-21] manifest declares config.router.timeout_s" \
    "900" "$(manifest_router_knob "$REPO_ROOT/config/stages/build.yaml" timeout_s)"
assert_eq "[SPEC-21] manifest declares config.router.max_turns" \
    "0" "$(manifest_router_knob "$REPO_ROOT/config/stages/build.yaml" max_turns)"
# [guard] build is a cycle member: the CYCLE re-drives a timeout, so the router
# must not also retry it, and only `plan` may opt into exhaustion retries
# (tests/unit/stage-checkpoint-test.sh SPEC-10).
assert_eq "[SPEC-21] manifest declares no router.retries" \
    "" "$(manifest_router_knob "$REPO_ROOT/config/stages/build.yaml" retries)"
assert_eq "[SPEC-21] manifest declares no router.retry_on_exhaustion" \
    "" "$(manifest_router_knob "$REPO_ROOT/config/stages/build.yaml" retry_on_exhaustion)"

# ─── Teardown ────────────────────────────────────────────────────────────────
_test_cleanup_hook() { cleanup_test_env; }
cleanup_test_env
print_test_results
exit $((FAIL > 0))
