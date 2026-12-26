#!/usr/bin/env bash
# Unit: build consumes design's DECISIONS (#916 / ADR-077; #2678: design's
# decision records).
#
# Design's "build must do X" directives were silently dropped (the design↔build
# divergence seen across #866/#867). Build injects a ## THE PLAN'S DECISIONS section
# from design's decision records.
#
# D1: a decision → prompt contains the ## THE PLAN'S DECISIONS header.
# D2: prompt contains the decision's words.
# D3: no design → no ## THE PLAN'S DECISIONS section (omit guard).
# D4: a design with no decision → no section.
# D5: every decision is read, none dropped after the first.
# D6: the cap (_BUILD_DESIGN_DECISIONS_MAX_LINES) is honored.
# H:  _build_read_design_decisions returns empty for a design with no decision,
#     and for an absent file.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build design-decisions injection (#916 / ADR-077)"
setup_test_env "build-design-decisions-916"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_RUN_ID="build-design-decisions-$$"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts"

export _MOCK_ROUTE_CAPTURE="$TEST_TEMP_DIR/route-prompt.txt"

# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build

# shellcheck disable=SC2317
route_to_model_loop() {
    local _prompt_file="$2"
    [[ -f "$_prompt_file" ]] && cp "$_prompt_file" "$_MOCK_ROUTE_CAPTURE"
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

_DD_REPO="$TEST_TEMP_DIR/dd-repo"
mkdir -p "$_DD_REPO"
( cd "$_DD_REPO" && git init -q && git config user.email t@t && git config user.name t \
    && echo seed > seed.txt && git add seed.txt && git commit -q -m seed ) >/dev/null
export ZBUILD_REPO_ROOT="$_DD_REPO"

ARTIFACT_DIR="$ZBUILD_STATE_DIR/artifacts"
PLAN_JSON="$ARTIFACT_DIR/plan.json"
SCOPE_MANIFEST="$ZBUILD_STATE_DIR/scope-manifest.md"
DIFF_PATCH="$ARTIFACT_DIR/diff.patch"
SUMMARY_JSON="$ARTIFACT_DIR/build-output.json"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_STAGE_TRY=1
SPEC=$'DSDECS: proposed — x\ntype: spec\ntag: no-code\nrequirements: RQDECS-1'
cat > "$PLAN_JSON" <<'JSON'
{ "title": "design decisions", "files": ["plugins/agent/build/plugin.sh"] }
JSON
touch "$SCOPE_MANIFEST"
unset ZBUILD_CYCLE_ITER ZBUILD_CYCLE_FEEDBACK_DIR

_run_build() {
    : > "$_MOCK_ROUTE_CAPTURE"
    set +e
    _build_stage_run_inner "$SCOPE_MANIFEST" "$PLAN_JSON" "$DIFF_PATCH" \
        "$SUMMARY_JSON" "$ARTIFACT_DIR" >/dev/null 2>&1
    set -e
    cat "$_MOCK_ROUTE_CAPTURE" 2>/dev/null || true
}

# ─── D1 / D2: a decision → section + its words injected ──────────────────────
D1="$(zb_test_design "$ARTIFACT_DIR" "$SPEC"$'\n\nDSDECI: proposed — Build must register the new event in config/event-schema.json before LOOP_COMPLETE.\ntype: decision')"
prompt="$(_run_build)"
assert_contains "D1: prompt contains the ## THE PLAN'S DECISIONS header" "$prompt" "## THE PLAN'S DECISIONS"
assert_contains "D2: prompt contains the decision's words" "$prompt" "register the new event in config/event-schema.json"

# ─── D3: no design → no THE PLAN'S DECISIONS section ─────────────────────────────
mv "$D1" "$TEST_TEMP_DIR/d1-output.json"
prompt="$(_run_build)"
if grep -qF "## THE PLAN'S DECISIONS" <<< "$prompt"; then
    assert_fail "D3: no THE PLAN'S DECISIONS section when there is no design" "section present"
else
    assert_pass "D3: THE PLAN'S DECISIONS section omitted when there is no design"
fi

# ─── D4: a design with no decision → no section ──────────────────────────────
D4="$(zb_test_design "$ARTIFACT_DIR" "$SPEC")"
prompt="$(_run_build)"
if grep -qF "## THE PLAN'S DECISIONS" <<< "$prompt"; then
    assert_fail "D4: no section when the design has no decision" "section present"
else
    assert_pass "D4: THE PLAN'S DECISIONS omitted when the design has no decision"
fi
mv "$D4" "$TEST_TEMP_DIR/d4-output.json"

# ─── D5: every decision is read ──────────────────────────────────────────────
D5="$(zb_test_design "$TEST_TEMP_DIR/d5" "$SPEC"$'\n\nDSDECI: proposed — the first decision\ntype: decision\n\nDSDECI: proposed — the decision after it\ntype: decision')"
d5_out="$(_build_read_design_decisions "$D5" 2>/dev/null || true)"
assert_contains "D5: the first decision is read" "$d5_out" "the first decision"
assert_contains "D5: ...and the one after it" "$d5_out" "the decision after it"

# ─── D6: the cap is honored ──────────────────────────────────────────────────
_d6="$SPEC"; for i in $(seq 1 40); do _d6+=$'\n\n'"DSDECI: proposed — decision line $i"$'\ntype: decision'; done
D6="$(zb_test_design "$TEST_TEMP_DIR/d6" "$_d6")"
d6_out="$(_BUILD_DESIGN_DECISIONS_MAX_LINES=5 _build_read_design_decisions "$D6" 2>/dev/null || true)"
d6_lines="$(grep -c 'decision line' <<< "$d6_out" || true)"
if [[ "$d6_lines" -ge 1 && "$d6_lines" -le 5 ]]; then
    assert_pass "D6: the cap is honored (${d6_lines} <= 5 lines)"
else
    assert_fail "D6: the cap must bound the output" "got $d6_lines lines"
fi

# ─── H: helper returns empty for a design with no decision / an absent file ──
h_out="$(_build_read_design_decisions "$TEST_TEMP_DIR/d4-output.json" 2>/dev/null || true)"
assert_eq "H: helper returns empty for a design with no decision" "" "${h_out//[[:space:]]/}"
h_absent="$(_build_read_design_decisions "$TEST_TEMP_DIR/does-not-exist.json" 2>/dev/null || true)"
assert_eq "H: helper returns empty for an absent design" "" "${h_absent//[[:space:]]/}"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
