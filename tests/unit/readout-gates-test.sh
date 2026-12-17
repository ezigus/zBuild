#!/usr/bin/env bash
# Tests: ADR-040 (#1135, EPIC #1129) — lint-gate / coverage-gate / mutation-gate.
# Thin read-out gates that consume the SHARED test-framework result
# (test-output.json from the test stage, #1133) and NEVER re-run any tool.
# Each gate's verdict must match the relevant field of a SYNTHETIC fixture:
#   - pass (nothing to check) when the file is absent or the block is skipped/missing (#2366)
#   - fail on lint fail / coverage below floor / mutation below floor
#   - pass otherwise
# Every gate always returns rc=0; the verdict lives in its own artifact.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../plugins/tool/lint-gate/plugin.sh
source "$REPO_ROOT/plugins/tool/lint-gate/plugin.sh"
# shellcheck source=../../plugins/tool/coverage-gate/plugin.sh
source "$REPO_ROOT/plugins/tool/coverage-gate/plugin.sh"
# shellcheck source=../../plugins/tool/mutation-gate/plugin.sh
source "$REPO_ROOT/plugins/tool/mutation-gate/plugin.sh"

print_test_header "read-out gates — lint/coverage/mutation (#1135, ADR-040)"
setup_test_env "readout-gates"

_test_cleanup_hook() { cleanup_test_env; }

# Per-case work dir + artifacts. Echoes <work>; its state file is <work>/state.json
# (the gate derives artifacts_dir as dirname(state_file)/artifacts).
# Usage: W="$(_mkwork <name>)"
_mkwork() {
    local name="$1"
    local work="$TEST_TEMP_DIR/$name"
    mkdir -p "$work/artifacts"
    printf '{}\n' > "$work/state.json"
    printf '%s' "$work"
}

# Write a synthetic test-output.json carrying ONLY the supplied block.
# Usage: _seed_results <work> <jq-object-string>
_seed_results() {
    local work="$1" block="$2"
    jq -n "$block" > "$work/artifacts/test-output.json"
}

# ─── lint-gate ────────────────────────────────────────────────────────────────

# L1: lint.status pass → outcome=pass
W="$(_mkwork lint-pass)"
_seed_results "$W" '{lint:{status:"pass",exit_code:0,summary:"clean"}}'
lint_gate_run "lint-gate" "$W/state.json" >/dev/null 2>&1
_rc=$?
assert_eq "[L1] lint pass: rc=0" "0" "$_rc"
assert_json_key "[L1] lint pass → outcome=pass" "$(cat "$W/artifacts/lint-gate-output.json")" '.outcome' "pass"

# L2: lint.status fail → outcome=fail
W="$(_mkwork lint-fail)"
_seed_results "$W" '{lint:{status:"fail",exit_code:2,summary:"3 errors"}}'
lint_gate_run "lint-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[L2] lint fail → outcome=fail" "$(cat "$W/artifacts/lint-gate-output.json")" '.outcome' "fail"

# L3: lint.status skipped → outcome=pass (nothing to check, #2366)
W="$(_mkwork lint-skipped)"
_seed_results "$W" '{lint:{status:"skipped",exit_code:null,summary:""}}'
lint_gate_run "lint-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[L3] lint skipped → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/lint-gate-output.json")" '.outcome' "pass"

# L4: no lint block → outcome=pass (nothing to check, #2366)
W="$(_mkwork lint-noblock)"
_seed_results "$W" '{coverage:{status:"measured",pct:50,floor:29}}'
lint_gate_run "lint-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[L4] missing lint block → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/lint-gate-output.json")" '.outcome' "pass"

# L5: test-output.json absent → outcome=pass (nothing to check, #2366)
W="$(_mkwork lint-absent)"
lint_gate_run "lint-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[L5] absent test-results → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/lint-gate-output.json")" '.outcome' "pass"

# ─── coverage-gate ────────────────────────────────────────────────────────────

# C1: measured, pct >= floor → pass
W="$(_mkwork cov-pass)"
_seed_results "$W" '{coverage:{status:"measured",pct:42.5,floor:29}}'
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
_rc=$?
assert_eq "[C1] coverage pass: rc=0" "0" "$_rc"
assert_json_key "[C1] measured pct>=floor → outcome=pass" "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "pass"

# C2: measured, pct < floor → fail
W="$(_mkwork cov-belowfloor-measured)"
_seed_results "$W" '{coverage:{status:"measured",pct:12.0,floor:29}}'
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[C2] measured pct<floor → outcome=fail" "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "fail"

# C3: status below_floor → fail (regardless of pct)
W="$(_mkwork cov-belowfloor-status)"
_seed_results "$W" '{coverage:{status:"below_floor",pct:5.0,floor:29}}'
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[C3] status below_floor → outcome=fail" "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "fail"

# C4: status skipped → skip
W="$(_mkwork cov-skipped)"
_seed_results "$W" '{coverage:{status:"skipped",pct:null,floor:29}}'
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[C4] status skipped → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "pass"

# C5: status error → skip
W="$(_mkwork cov-error)"
_seed_results "$W" '{coverage:{status:"error",pct:null,floor:29}}'
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[C5] status error → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "pass"

# C6: recorded floor wins over env default (pct=20 < recorded floor 50 → fail)
W="$(_mkwork cov-recorded-floor)"
_seed_results "$W" '{coverage:{status:"measured",pct:20.0,floor:50}}'
ZBUILD_COVERAGE_FLOOR=10 coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[C6] recorded floor wins → outcome=fail" "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "fail"
assert_json_key "[C6] recorded floor reported" "$(cat "$W/artifacts/coverage-gate-output.json")" '.data.floor' "50"

# C7: no coverage block → skip
W="$(_mkwork cov-noblock)"
_seed_results "$W" '{lint:{status:"pass"}}'
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[C7] missing coverage block → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "pass"

# ─── mutation-gate ────────────────────────────────────────────────────────────

# M1: measured, N >= floor → pass
W="$(_mkwork mut-pass)"
_seed_results "$W" '{mutation:{status:"measured",score:"20/22",floor:15}}'
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
_rc=$?
assert_eq "[M1] mutation pass: rc=0" "0" "$_rc"
assert_json_key "[M1] measured N>=floor → outcome=pass" "$(cat "$W/artifacts/mutation-gate-output.json")" '.outcome' "pass"

# M2: measured, N < floor → fail
W="$(_mkwork mut-fail)"
_seed_results "$W" '{mutation:{status:"measured",score:"5/22",floor:15}}'
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[M2] measured N<floor → outcome=fail" "$(cat "$W/artifacts/mutation-gate-output.json")" '.outcome' "fail"

# M3: status skipped → skip
W="$(_mkwork mut-skipped)"
_seed_results "$W" '{mutation:{status:"skipped",score:null,floor:0}}'
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[M3] status skipped → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/mutation-gate-output.json")" '.outcome' "pass"

# M4: default floor 0 → any measured score passes
W="$(_mkwork mut-default-floor)"
_seed_results "$W" '{mutation:{status:"measured",score:"0/22",floor:0}}'
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[M4] default floor 0 → outcome=pass" "$(cat "$W/artifacts/mutation-gate-output.json")" '.outcome' "pass"

# M5: no mutation block → skip
W="$(_mkwork mut-noblock)"
_seed_results "$W" '{lint:{status:"pass"}}'
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[M5] missing mutation block → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/mutation-gate-output.json")" '.outcome' "pass"

# M6: test-output.json absent → skip
W="$(_mkwork mut-absent)"
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[M6] absent test-results → outcome=pass (nothing to check, #2366)" "$(cat "$W/artifacts/mutation-gate-output.json")" '.outcome' "pass"

# ─── SPEC-2: result JSON is contract 3 (#2366): one outcome, no disposition ───
W="$(_mkwork rg-spec2-lint)"
_seed_results "$W" '{lint:{status:"pass"}}'
lint_gate_run "lint-gate" "$W/state.json" >/dev/null 2>&1
_J="$(cat "$W/artifacts/lint-gate-output.json")"
assert_json_key "[SPEC-2] lint-gate → output: 1" "$_J" '.output' "3"
assert_json_key "[SPEC-2] lint-gate → no disposition (contract 3)" "$_J" 'has("disposition")' "false"

W="$(_mkwork rg-spec2-cov)"
_seed_results "$W" '{coverage:{status:"measured",pct:50,floor:29}}'
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
_J="$(cat "$W/artifacts/coverage-gate-output.json")"
assert_json_key "[SPEC-2] coverage-gate → output: 1" "$_J" '.output' "3"
assert_json_key "[SPEC-2] coverage-gate → no disposition (contract 3)" "$_J" 'has("disposition")' "false"

W="$(_mkwork rg-spec2-mut)"
_seed_results "$W" '{mutation:{status:"measured",score:"10/10",floor:0}}'
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
_J="$(cat "$W/artifacts/mutation-gate-output.json")"
assert_json_key "[SPEC-2] mutation-gate → output: 1" "$_J" '.output' "3"
assert_json_key "[SPEC-2] mutation-gate → no disposition (contract 3)" "$_J" 'has("disposition")' "false"

# ─── SPEC-5: coverage/lint/mutation resolve test_results via ZBUILD_STAGE_INPUTS
_si_dir="$TEST_TEMP_DIR/si"
mkdir -p "$_si_dir"/{lt,cv,mg}/artifacts

jq -n '{lint:{status:"pass"}}' > "$_si_dir/lt/artifacts/test-output.json"
_lt_si="$TEST_TEMP_DIR/lt-si.json"
zb_test_stage_index "$_lt_si" "test_results=$_si_dir/lt/artifacts/test-output.json"
W="$(_mkwork rg-spec5-lint)"
# No test-output.json in artifacts dir — path must come from ZBUILD_STAGE_INPUTS.
ZBUILD_STAGE_INPUTS="$_lt_si" lint_gate_run "lint-gate" "$W/state.json" >/dev/null 2>&1
unset ZBUILD_STAGE_INPUTS
assert_json_key "[SPEC-5] lint-gate reads test_results from ZBUILD_STAGE_INPUTS → outcome=pass" \
    "$(cat "$W/artifacts/lint-gate-output.json")" '.outcome' "pass"

jq -n '{coverage:{status:"measured",pct:80,floor:29}}' > "$_si_dir/cv/artifacts/test-output.json"
_cv_si="$TEST_TEMP_DIR/cv-si.json"
zb_test_stage_index "$_cv_si" "test_results=$_si_dir/cv/artifacts/test-output.json"
W="$(_mkwork rg-spec5-cov)"
ZBUILD_STAGE_INPUTS="$_cv_si" coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
unset ZBUILD_STAGE_INPUTS
assert_json_key "[SPEC-5] coverage-gate reads test_results from ZBUILD_STAGE_INPUTS → outcome=pass" \
    "$(cat "$W/artifacts/coverage-gate-output.json")" '.outcome' "pass"

jq -n '{mutation:{status:"measured",score:"10/10",floor:0}}' > "$_si_dir/mg/artifacts/test-output.json"
_mg_si="$TEST_TEMP_DIR/mg-si.json"
zb_test_stage_index "$_mg_si" "test_results=$_si_dir/mg/artifacts/test-output.json"
W="$(_mkwork rg-spec5-mut)"
ZBUILD_STAGE_INPUTS="$_mg_si" mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
unset ZBUILD_STAGE_INPUTS
assert_json_key "[SPEC-5] mutation-gate reads test_results from ZBUILD_STAGE_INPUTS → outcome=pass" \
    "$(cat "$W/artifacts/mutation-gate-output.json")" '.outcome' "pass"

# ─── #2640: an empty field stays empty, and the next one stays in its place ──
# Read as tab-separated, `measured<TAB><TAB>60` gave the score the floor's value
# and left the floor empty, so the gate fell back to the default floor.
# The blocks are written by the test stage's own writer (framework-result.sh),
# under data as a v2 result carries them: a score or pct it has none of is null.
# shellcheck source=../../scripts/lib/framework-result.sh
source "$REPO_ROOT/scripts/lib/framework-result.sh"
W="$(_mkwork mutation-no-score)"
jq -n --argjson m "$(_fr_emit_mutation measured "" 60)" '{output: 1, outcome:"pass", reason:"ran", data:{mutation:$m}}' \
    > "$W/artifacts/test-output.json"
mutation_gate_run "mutation-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[#2640/SPEC-4] mutation: no score reads as no score" "$(cat "$W/artifacts/mutation-gate-output.json")" '.data.score' ""
assert_json_key "[#2640/SPEC-4] ...and the recorded floor stays the floor" "$(cat "$W/artifacts/mutation-gate-output.json")" '.data.floor' "60"
assert_contains "[#2640/SPEC-4] ...which its reason names" "$(jq -r '.reason' "$W/artifacts/mutation-gate-output.json")" "floor 60"
W="$(_mkwork coverage-no-pct)"
jq -n --argjson c "$(_fr_emit_coverage measured "" 50)" '{output: 1, outcome:"pass", reason:"ran", data:{coverage:$c}}' \
    > "$W/artifacts/test-output.json"
coverage_gate_run "coverage-gate" "$W/state.json" >/dev/null 2>&1
assert_json_key "[#2640/SPEC-4] coverage: no pct reads as no pct" "$(cat "$W/artifacts/coverage-gate-output.json")" '.data.pct' ""
assert_json_key "[#2640/SPEC-4] ...and the recorded floor stays the floor" "$(cat "$W/artifacts/coverage-gate-output.json")" '.data.floor' "50"
assert_contains "[#2640/SPEC-4] ...which its reason names" "$(jq -r '.reason' "$W/artifacts/coverage-gate-output.json")" "50"

# ─── Results ─────────────────────────────────────────────────────────────────

print_test_results
