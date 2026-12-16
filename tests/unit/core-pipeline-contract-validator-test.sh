#!/usr/bin/env bash
# tests/unit/core-pipeline-contract-validator-test.sh
# ADR-020 (#496) — unit tests for _contract_validate_pipeline.
#
#   TC-1:   a clean stage list passes
#   TC-3:   a violation is refused and named (always on, audit F25)
#   TC-4:   the refusal returns 1 and names the stage
#   TC-5:   a refusal writes the preflight_failed state stub, with reason
#           contract_violation
#   TC-6:   stage order decides nothing — no stage declares inputs
#   TC-10:  with nothing set, a violation is refused (there is no switch)
# The violation used throughout is a manifest still declaring inputs: — retired
# (ADR-055 §1, amended 2026-10-12), refused as INPUTS_RETIRED.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "core/pipeline/contract-validator — ADR-020 (#496)"
setup_test_env "contract-validator"

# Build a tiny plugin tree with minimal manifests
PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$PLUGINS_ROOT/agent/intake" "$PLUGINS_ROOT/agent/plan" "$PLUGINS_ROOT/agent/build" "$PLUGINS_ROOT/tool/test" "$PLUGINS_ROOT/agent/review"

cat > "$PLUGINS_ROOT/agent/intake/manifest.yaml" <<EOF
id: intake
name: Intake
kind: agent
version: 0.1.0
hooks:
  run: intake_run
requires:
  core: [redaction]
outputs:
  - id: scope_manifest
    type: file@1
    format: text
    path: \${state_dir}/scope-manifest.md
    required: true
  # ADR-055 §9 (#2000): every stage-bound plugin declares one summary.
  - id: intake_summary
    path: "\${artifact_dir}/intake-summary.md"
    type: intake-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/agent/intake/manifest.yaml"

cat > "$PLUGINS_ROOT/agent/plan/manifest.yaml" <<EOF
id: plan
name: Plan
kind: agent
version: 0.1.0
hooks:
  run: plan_run
requires:
  core: [redaction]
outputs:
  - id: plan
    type: file@1
    format: text
    path: \${artifact_dir}/plan.json
    required: true
  # ADR-055 §9 (#2000): every stage-bound plugin declares one summary.
  - id: plan_summary
    path: "\${artifact_dir}/plan-summary.md"
    type: plan-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/agent/plan/manifest.yaml"

cat > "$PLUGINS_ROOT/agent/build/manifest.yaml" <<EOF
id: build
name: Build
kind: agent
version: 0.1.0
hooks:
  run: build_run
requires:
  core: [redaction]
outputs:
  - id: diff_patch
    type: file@1
    format: text
    path: \${artifact_dir}/diff.patch
    required: true
  # ADR-055 §9 (#2000): every stage-bound plugin declares one summary.
  - id: build_summary
    path: "\${artifact_dir}/build-summary.md"
    type: build-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/agent/build/manifest.yaml"

cat > "$PLUGINS_ROOT/tool/test/manifest.yaml" <<EOF
id: test
name: Test
kind: tool
version: 0.1.0
hooks:
  run: test_run
outputs:
  - id: test_results
    type: file@1
    format: text
    path: \${artifact_dir}/test-results.json
    required: true
  # ADR-055 §9 (#2000): every stage-bound plugin declares one summary.
  - id: test_summary
    path: "\${artifact_dir}/test-summary.md"
    type: test-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/tool/test/manifest.yaml"

cat > "$PLUGINS_ROOT/agent/review/manifest.yaml" <<EOF
id: review
name: Review
kind: agent
version: 0.1.0
hooks:
  run: review_run
requires:
  core: [redaction]
outputs:
  - id: review
    type: file@1
    format: text
    path: \${artifact_dir}/review.json
    required: true
    terminal: true
  # ADR-055 §9 (#2000): every stage-bound plugin declares one summary.
  - id: review_summary
    path: "\${artifact_dir}/review-summary.md"
    type: review-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/agent/review/manifest.yaml"

# Source the validator
# shellcheck source=../../core/pipeline/contract-validator.sh
source "$REPO_ROOT/core/pipeline/contract-validator.sh"

STATE_FILE="$TEST_TEMP_DIR/state/pipeline-state.json"
mkdir -p "$(dirname "$STATE_FILE")"

# TC-1: Happy path — full standard stage list passes
rc=0
_contract_validate_pipeline "intake
plan
build
test
review" "$PLUGINS_ROOT" "$STATE_FILE" 2>/dev/null || rc=$?
assert_eq "TC-1: happy path passes" "0" "$rc"

# A stage written for the old contract: it still declares inputs.
mkdir -p "$PLUGINS_ROOT/agent/old-contract"
cat > "$PLUGINS_ROOT/agent/old-contract/manifest.yaml" <<EOF
id: old-contract
name: Legacy
kind: agent
version: 0.1.0
hooks:
  run: old_contract_run
requires:
  core: [redaction]
inputs:
  - id: plan
    required: true
outputs:
  - id: old_contract_out
    type: file@1
    format: text
    path: \${artifact_dir}/old-contract.json
    required: true
  - id: old_contract_summary
    path: "\${artifact_dir}/old-contract-summary.md"
    type: old-contract-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/agent/old-contract/manifest.yaml"

# TC-3: a violation is refused and named (always on, audit F25)
rc=0
err_out="$(_contract_validate_pipeline "intake
plan
old-contract" "$PLUGINS_ROOT" "$STATE_FILE" 2>&1)" || rc=$?
assert_eq "TC-3: a violation is refused (rc 1)" "1" "$rc"
assert_contains "TC-3: emits the structured error" "$err_out" "Pipeline cannot start"
assert_contains "TC-3: names the retired inputs" "$err_out" "INPUTS_RETIRED"

# TC-4: the refusal names the stage
rc=0
err_out="$(_contract_validate_pipeline "intake
plan
old-contract" "$PLUGINS_ROOT" "$STATE_FILE" 2>&1)" || rc=$?
assert_eq "TC-4: returns rc=1 on violation (#1850: was 2)" "1" "$rc"
assert_contains "TC-4: names the stage" "$err_out" "old-contract"

# TC-5: a refusal writes the preflight_failed state stub
if [[ -f "$STATE_FILE" ]]; then
    assert_eq "TC-5: state stub status=preflight_failed" "preflight_failed" "$(jq -r '.status' "$STATE_FILE" 2>/dev/null)"
    assert_eq "TC-5: state stub reason=contract_violation" "contract_violation" "$(jq -r '.reason' "$STATE_FILE" 2>/dev/null)"
else
    assert_fail "TC-5: state stub written" "no state file at $STATE_FILE"
fi
rm -f "$STATE_FILE"

# TC-6: order decides nothing — the clean set passes in any order.
rc=0
err_out="$(_contract_validate_pipeline "review
test
build
plan
intake" "$PLUGINS_ROOT" "$STATE_FILE" 2>&1)" || rc=$?
assert_eq "TC-6: reversed stage order passes" "0" "$rc"
rm -f "$STATE_FILE"

# TC-10: with no setting at all, a violation is refused (there is no switch,
# audit F25).
rc=0
_contract_validate_pipeline "intake
old-contract" "$PLUGINS_ROOT" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
assert_eq "TC-10: a violation is refused with nothing set (rc=1)" "1" "$rc"
rm -f "$STATE_FILE"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
