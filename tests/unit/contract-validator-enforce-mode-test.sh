#!/usr/bin/env bash
# tests/unit/contract-validator-enforce-mode-test.sh
# Wave 12-E (#664) — default mode flip from warn → enforce.
#
# A manifest with a required input whose source: stage:X has no declared
# producer must:
#   - return rc=1 in default (no env override) mode  [enforce is default]
#     (#1850, ADR-054 §4: was rc=2; the refusal is named by the preflight_failed
#     status and the pipeline.preflight.* events, not by the number)
#   - and so whatever ZBUILD_CONTRACT_VALIDATOR holds: the switch is gone
#     (audit F25, 2026-12-15)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "contract-validator — enforce-by-default (Wave 12-E, #664)"
setup_test_env "cv-enforce-default"

PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$PLUGINS_ROOT/agent/consumer"

# A consumer that depends on stage:nonexistent — no producer in the template.
cat > "$PLUGINS_ROOT/agent/consumer/manifest.yaml" <<'EOF'
id: consumer
name: Consumer
kind: agent
version: 0.1.0
hooks:
  run: consumer_run
inputs:
  - id: phantom_artifact
    type: file
    source: stage:nonexistent
    required: true
outputs:
  - id: consumer_out
    type: file
    path: ${artifact_dir}/consumer.json
    required: true
EOF
zb_test_stage_of "$PLUGINS_ROOT/agent/consumer/manifest.yaml"

# shellcheck source=../../core/pipeline/contract-validator.sh
source "$REPO_ROOT/core/pipeline/contract-validator.sh"

STATE_FILE="$TEST_TEMP_DIR/state/pipeline-state.json"
mkdir -p "$(dirname "$STATE_FILE")"

# TC-1: Default mode (env unset) is now enforce → rc=1 on violation
rc=0
err_out="$(_contract_validate_pipeline "consumer" "$PLUGINS_ROOT" "$STATE_FILE" 2>&1)" || rc=$?
assert_eq "TC-1: default (unset) mode is enforce — rc=1 on missing producer" "1" "$rc"
assert_contains "TC-1: structured error emitted" "$err_out" "Pipeline cannot start"

# TC-2: state stub is written in default (enforce) mode
if [[ -f "$STATE_FILE" ]]; then
    status_val="$(jq -r '.status' "$STATE_FILE" 2>/dev/null || echo "")"
    assert_eq "TC-2: state stub status=preflight_failed in default mode" \
        "preflight_failed" "$status_val"
else
    assert_fail "TC-2: state stub written in default mode" "no state file"
fi
rm -f "$STATE_FILE"

# [#1888] No setting weakens the gate (audit F25, 2026-12-15: the switch is
# gone): whatever ZBUILD_CONTRACT_VALIDATOR holds — the old warn and off, a
# typo, a trailing space — the same violation is refused and the stub written.
for _mode in warn off enfoce Enforce "enforce "; do
    rm -f "$STATE_FILE"; rc=0
    ZBUILD_CONTRACT_VALIDATOR="$_mode" _contract_validate_pipeline "consumer" \
        "$PLUGINS_ROOT" "$STATE_FILE" >/dev/null 2>&1 || rc=$?
    assert_eq "[#1888] ZBUILD_CONTRACT_VALIDATOR='$_mode' does not weaken the gate (rc=1)" "1" "$rc"
    assert_eq "[#1888] ...and the stub is written ('$_mode')" "preflight_failed" "$(jq -r '.status // empty' "$STATE_FILE" 2>/dev/null)"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
