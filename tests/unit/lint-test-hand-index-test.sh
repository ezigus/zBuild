#!/usr/bin/env bash
# tests/unit/lint-test-hand-index-test.sh — a test hands a stage its input index
# only as the engine's own writer makes it (_inputs_stage_env, through
# zb_test_index_dir / zb_test_stage_index), never written by hand (ADR-077).
#
# A hand-written index holds what its author assumed: output names no stage
# file declares, paths no run keeps, records files the writer would not list.
# One way to make an index, for every test; a test that needs a damaged input
# damages the writer's output after it is made.
#
# HI1 [code] a test writing an index as a JSON literal ("inputs":{) is refused, by file and line
# HI2 [code] a test building one in jq (inputs: {), or patching one (.inputs.x =), is refused, with no line that excuses it
# HI3 [code] a test using zb_test_stage_index / zb_test_index_dir, and reading .inputs, is clean
# HI4 [code] npm run lint runs it over the tree
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "lint: a test's input index is the engine writer's (ADR-077)"
setup_test_env "lint-test-hand-index"

LINT="$REPO_ROOT/scripts/lib/lint-test-hand-index.sh"
assert_file_exists "[setup] the lint exists" "$LINT"

# The offenders are put together here, so this file holds none itself.
_K=inputs
_root() {  # <name> <test file body> → a fake repo root holding one test file
    local r="$TEST_TEMP_DIR/$1"
    mkdir -p "$r/plugins/agent/x/tests"
    printf '%s\n' '#!/usr/bin/env bash' "$2" > "$r/plugins/agent/x/tests/x-test.sh"
    printf '%s' "$r"
}

R1="$(_root literal "printf '{\"$_K\":{\"design\":\"%s\"}}\\n' \"\$D\" > \"\$S/stage-inputs.json\"")"
_rc=0; _out="$(bash "$LINT" "$R1" 2>&1)" || _rc=$?
assert_eq "[HI1] a hand-written index literal is refused" "1" "$_rc"
assert_contains "[HI1] ...naming the file and line" "$_out" "plugins/agent/x/tests/x-test.sh:2"

R2="$(_root jq "jq -n --arg p \"\$P\" '{$_K:{test_results:\$p}}' > \"\$I\"  # hand-index-ok: a reader test
jq -n '{$_K: {}}' > \"\$I\"")"
_rc=0; _out="$(bash "$LINT" "$R2" 2>&1)" || _rc=$?
assert_eq "[HI2] one built in jq is refused, whatever the line says" "1" "$_rc"
assert_contains "[HI2] ...the first" "$_out" "x-test.sh:2"
assert_contains "[HI2] ...and the empty one" "$_out" "x-test.sh:3"

R2b="$(_root patch "jq --arg n \"\$N\" '.$_K.lens_sre = \$n' \"\$I\" > \"\$J\"")"
_rc=0; _out="$(bash "$LINT" "$R2b" 2>&1)" || _rc=$?
assert_eq "[HI2] an index patched in place (.inputs.x = …) is refused" "1" "$_rc"
assert_contains "[HI2] ...naming it" "$_out" "x-test.sh:2"

R3="$(_root helper 'zb_test_stage_index "$S/stage-inputs.json" "design_records=$A/design-records.json"
zb_test_index_dir "$A"
jq -r ".inputs.design_records" "$ZBUILD_STAGE_INPUTS"
# a comment may say {"inputs":{}} is what the writer makes')"
_rc=0; _out="$(bash "$LINT" "$R3" 2>&1)" || _rc=$?
assert_eq "[HI3] a test using the writer, and reading its index, is clean" "0" "$_rc"

assert_contains "[HI4] npm run lint runs it over the tree" \
    "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "bash scripts/lib/lint-test-hand-index.sh"

cleanup_test_env
print_test_results
