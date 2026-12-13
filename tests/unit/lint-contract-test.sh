#!/usr/bin/env bash
# tests/unit/lint-contract-test.sh — scripts/lib/lint-contract.sh behaviour.
#
# The lint checks what a STAGE declares it writes (ADR-020 §D, ADR-055 §9) and
# that it declares no inputs (ADR-055 §1, amended 2026-10-12). A stage is a
# stage file (ADR-078 §1) whose plugin writes a stage result
# (provides.result_contract); its plugin's manifest is code only (§2).
#
#   TC-1: a clean pair of stages passes
#   TC-2: a stage declaring inputs: is refused (INPUTS_RETIRED)
#   TC-3: a stage with no primary output is refused
#   TC-4: a stage with no summary output is refused (SUMMARY_MISSING)
#   TC-5: a stage whose plugin writes no stage result is not linted
#   TC-6: npm run lint runs it
#   TC-7: the stage file is what is checked, and named (ADR-078 §2)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "scripts/lib/lint-contract.sh — what a stage declares it writes"
setup_test_env "lint-contract"

PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$PLUGINS_ROOT/agent/intake" "$PLUGINS_ROOT/agent/plan"

# The test's own stages root, holding only its stages.
SR="$TEST_TEMP_DIR/stages"; mkdir -p "$SR"
_lint() { ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT" ZBUILD_STAGES_ROOT="$SR" bash "$REPO_ROOT/scripts/lib/lint-contract.sh" 2>&1; }

# _code <dir> <id> [kind] [result_contract] — a plugin's manifest: code only.
_code() {
    { printf 'id: %s\nname: %s\nkind: %s\nversion: 0.1.0\nhooks:\n  run: r\nrequires:\n  core: [redaction]\n' "$2" "$2" "${3:-agent}"
      if [[ "${4:-yes}" == yes ]]; then printf 'provides:\n  result_contract: 3\n'; fi; } > "$1/manifest.yaml"
}
_code "$PLUGINS_ROOT/agent/intake" intake
_code "$PLUGINS_ROOT/agent/plan" plan

# _plan_stage [extra-top-level-yaml] [primary:true|false] [summary:true|false]
_plan_stage() {
    local extra="${1:-}" primary="${2:-true}" summary="${3:-true}"
    {
        printf 'id: plan\nruns: plan\n'
        [[ -n "$extra" ]] && printf '%s\n' "$extra"
        cat <<EOF
outputs:
  - id: plan
    type: plan.json@1
    format: json
    path: \${artifact_dir}/plan.json
    required: true
EOF
        [[ "$primary" == "true" ]] && printf '    primary: true\n'
        if [[ "$summary" == "true" ]]; then
            cat <<EOF
  - id: plan_summary
    path: "\${artifact_dir}/plan-summary.md"
    type: plan-summary.md@1
    format: markdown
    required: true
    summary: true
EOF
        fi
    } > "$SR/plan.yaml"
}

cat > "$SR/intake.yaml" <<EOF
id: intake
runs: intake
outputs:
  - id: scope_manifest
    type: scope-manifest.md@1
    format: markdown
    path: \${state_dir}/scope-manifest.md
    required: true
    primary: true
  - id: intake_summary
    path: "\${artifact_dir}/intake-summary.md"
    type: intake-summary.md@1
    format: markdown
    required: true
    summary: true
EOF

# TC-1
_plan_stage
rc=0; out="$(_lint)" || rc=$?
assert_eq "TC-1: clean fixture passes (rc=0)" "0" "$rc"

# TC-2
_plan_stage $'inputs:\n  - id: scope_manifest'
rc=0; out="$(_lint)" || rc=$?
assert_eq "TC-2: a stage declaring inputs: is refused (rc=1)" "1" "$rc"
assert_contains "TC-2: diagnostic says inputs are retired" "$out" "INPUTS_RETIRED"

# TC-3
_plan_stage "" false true
rc=0; out="$(_lint)" || rc=$?
assert_eq "TC-3: a stage with no primary output is refused (rc=1)" "1" "$rc"
assert_contains "TC-3: diagnostic names primary" "$out" "primary: true"

# TC-4
_plan_stage "" true false
rc=0; out="$(_lint)" || rc=$?
assert_eq "TC-4: a stage with no summary output is refused (rc=1)" "1" "$rc"
assert_contains "TC-4: diagnostic names SUMMARY_MISSING" "$out" "SUMMARY_MISSING"

# TC-5
_plan_stage
mkdir -p "$PLUGINS_ROOT/tool/backend"
_code "$PLUGINS_ROOT/tool/backend" backend tool no
printf 'id: backend\nruns: backend\noutputs:\n  - id: backend_out\n    path: ${state_dir}/backend.md\n' > "$SR/backend.yaml"
rc=0; out="$(_lint)" || rc=$?
assert_eq "TC-5: a stage whose plugin writes no stage result is not linted (rc=0)" "0" "$rc"
rm -rf "$PLUGINS_ROOT/tool/backend" "$SR/backend.yaml"

# TC-7: the stage file is checked; a code-only manifest is not (ADR-078 §2).
_plan_stage "" true false
rc=0; out="$(_lint)" || rc=$?
assert_contains "TC-7: the diagnostic names the stage file" "$out" "stages/plan.yaml"
_plan_stage
rc=0; out="$(_lint)" || rc=$?
assert_eq "TC-7: code-only manifests and whole stage files pass (rc=0)" "0" "$rc"

# TC-6
assert_contains "TC-6: npm run lint runs it over the tree (#2615: never this test)" \
    "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "bash scripts/lib/lint-contract.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
