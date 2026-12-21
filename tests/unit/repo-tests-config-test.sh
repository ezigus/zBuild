#!/usr/bin/env bash
# Tests: ADR-078 §1, §2, §3 — a repository declares its test commands in
# .zbuild/config.yaml, its results come as one line per test, and zBuild is one
# repository among others, with its own results command.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/repo-tests.sh
source "$REPO_ROOT/scripts/lib/repo-tests.sh"

print_test_header "repository tests — commands and result lines (ADR-078)"
setup_test_env "repo-tests-config"

# _absent <label> <text> <part> — passes when <text> does not hold <part>.
_absent() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi; }
# _repo <dir> <config text> — a repository whose .zbuild/config.yaml holds <config text>.
_repo() { mkdir -p "$1/.zbuild"; printf '%s\n' "$2" > "$1/.zbuild/config.yaml"; }

# ── RT1: all four keys declared; build may be "" ─────────────────────────────
R1="$TEST_TEMP_DIR/r1"
_repo "$R1" 'backends:
  memory: sqlite
test:
  build: ""
  run: make test
  run_some: make test FILES="{files}"
  results: ./results.sh
other:
  run: not this one'
rc=0; zb_repo_tests_load "$R1" || rc=$?
assert_eq "[RT1] a repository declaring all four keys loads" "0" "$rc"
assert_eq "[RT1] build declared empty is kept empty" "" "${ZB_RT[build]-unset}"
assert_eq "[RT1] run is read from the test block" "make test" "${ZB_RT[run]-}"
assert_eq "[RT1] run_some keeps its {files}" 'make test FILES="{files}"' "${ZB_RT[run_some]-}"
assert_eq "[RT1] results is read from the test block" "./results.sh" "${ZB_RT[results]-}"
R1Q="$TEST_TEMP_DIR/r1q"; mkdir -p "$R1Q/.zbuild"
cat > "$R1Q/.zbuild/config.yaml" <<'YAML'
test:
  build: 'make'
  run: "$X" foo "bar"
  run_some: 'a' {files} 'b'
  results: "./r.sh"
YAML
zb_repo_tests_load "$R1Q"
assert_eq "[RT1] a command that only starts and ends with a quote is kept whole" '"$X" foo "bar"' "${ZB_RT[run]-}"
assert_eq "[RT1] so is one in single quotes" "'a' {files} 'b'" "${ZB_RT[run_some]-}"
assert_eq "[RT1] a quoted value loses its quotes" "./r.sh" "${ZB_RT[results]-}"
assert_eq "[RT1] a single-quoted value loses its quotes" "make" "${ZB_RT[build]-}"

# ── RT2: a missing key makes the commands unusable, naming each one ──────────
R2="$TEST_TEMP_DIR/r2"
_repo "$R2" 'test:
  run: make test
  build: make'
rc=0; zb_repo_tests_load "$R2" || rc=$?
assert_eq "[RT2] a repository missing keys does not load" "1" "$rc"
assert_contains "[RT2] the problem names exactly the keys not declared" "$ZB_RT_PROBLEM" "test: needs run_some, results"
R2B="$TEST_TEMP_DIR/r2b"; mkdir -p "$R2B"
rc=0; zb_repo_tests_load "$R2B" || rc=$?
assert_eq "[RT2] a repository with no config does not load" "1" "$rc"
assert_contains "[RT2] with no config every key is named, with the file" "$ZB_RT_PROBLEM" ".zbuild/config.yaml: test: needs build, run, run_some, results"
R2C="$TEST_TEMP_DIR/r2c"
_repo "$R2C" 'test:
  run: make test
  run_some: make
  results: r
  # build: make'
rc=0; zb_repo_tests_load "$R2C" || rc=$?
assert_eq "[RT2] a commented-out key is not declared" "1" "$rc"

# ── RT3: run_some gets each file as its own word, never as shell text ────────
R3="$TEST_TEMP_DIR/r3"
_repo "$R3" 'test:
  build: ""
  run: printf "all\n"
  run_some: printf "<%s>\n" {files}
  results: true'
zb_repo_tests_load "$R3"
out="$(zb_repo_tests_cmd run_some "$R3" "a b-test.sh" 'x;touch pwned' "c-test.sh")"
assert_eq "[RT3] each file is one word, spaces kept, in the order given" $'<a b-test.sh>\n<x;touch pwned>\n<c-test.sh>' "$out"
assert_eq "[RT3] a file name is never run as a command" "no" "$([[ -e "$R3/pwned" ]] && echo yes || echo no)"
_repo "$R3" 'test:
  build: ""
  run: pwd -P
  run_some: printf "all\n"
  results: true'
zb_repo_tests_load "$R3"
assert_eq "[RT3] commands run in the repository" "$(cd "$R3" && pwd -P)" "$(zb_repo_tests_cmd run "$R3")"
_repo "$R3" 'test:
  build: ""
  run: printf "all\n"
  run_some: printf "all\n"
  results: true'
zb_repo_tests_load "$R3"
assert_eq "[RT3] a run_some without {files} runs as written" "all" "$(zb_repo_tests_cmd run_some "$R3" "a-test.sh")"

# ── RT4/RT5: the result form — one line per test, nothing else ───────────────
R4="$TEST_TEMP_DIR/r4"
_repo "$R4" 'test:
  build: ""
  run: true
  run_some: true
  results: cat lines.txt'
zb_repo_tests_load "$R4"
printf 'passed\ta_test.py\tsuite/a\nfailed\ta_test.py\tsuite/b\texpected 2, got 3\nskipped\tb_test.py\tsuite/c\nnot-built\tc_test.py\tsuite/d\tcannot import x\n' > "$R4/lines.txt"
rc=0; zb_repo_tests_results "$R4" "$TEST_TEMP_DIR/r4.out" || rc=$?
assert_eq "[RT4] the four statuses, each with its file, with and without a message, are read" "0" "$rc"
assert_eq "[RT4] every line is kept as written" "$(cat "$R4/lines.txt")" "$(cat "$TEST_TEMP_DIR/r4.out")"
for bad in $'passd\ta_test.py\tsuite/a' 'passed a_test.py suite/a' $'passed\ta_test.py' $'passed\t\tsuite/a' $'failed\ta_test.py\t\tno id'; do
    printf 'passed\ta_test.py\tsuite/ok\n%s\n' "$bad" > "$R4/lines.txt"
    rc=0; zb_repo_tests_results "$R4" "$TEST_TEMP_DIR/r4.out" || rc=$?
    assert_eq "[RT5] a line not in the form makes the result unusable: ${bad//$'\t'/<TAB>}" "1" "$rc"
    assert_contains "[RT5] the problem quotes the line: ${bad//$'\t'/<TAB>}" "$ZB_RT_PROBLEM" "$bad"
done
_repo "$R4" 'test:
  build: ""
  run: true
  run_some: true
  results: printf "passed\tx_test\tx\n"; exit 3'
zb_repo_tests_load "$R4"
rc=0; zb_repo_tests_results "$R4" "$TEST_TEMP_DIR/r4.out" || rc=$?
assert_eq "[RT5] a results command that exits non-zero makes the result unusable" "1" "$rc"
assert_contains "[RT5] the problem says how it exited" "$ZB_RT_PROBLEM" "exited 3"

# ── RT6/RT7: zBuild is one repository among others ───────────────────────────
rc=0; zb_repo_tests_load "$REPO_ROOT" || rc=$?
assert_eq "[RT6] zBuild's own config declares all four keys" "0" "$rc"

# zBuild's own commands, run on a repository of three test files: one that
# passes, one with a failing assertion, one that stops before its tagged
# assertion runs.
R7="$TEST_TEMP_DIR/r7"; mkdir -p "$R7/t"
mkdir -p "$R7/.zbuild"; cp "$REPO_ROOT/.zbuild/config.yaml" "$R7/.zbuild/config.yaml"
ln -s "$REPO_ROOT/scripts" "$R7/scripts"; ln -s "$REPO_ROOT/tests" "$R7/tests"
ISS="$(zb_test_issue)"
_head='set -euo pipefail; source "'"$REPO_ROOT"'/tests/lib/test-helpers.sh"'
T=$'\t'
printf '%s\nassert_pass "[#%s/RT-1] adds"\nprint_test_results\n' "$_head" "$ISS" > "$R7/t/good-test.sh"
printf '%s\nassert_pass "keeps"\nassert_fail "[#%s/RT-2] drops" "expected 1, got 2"\nprint_test_results\n' "$_head" "$ISS" > "$R7/t/bad-test.sh"
printf '%s\nassert_pass "first"\nmissing_function_of_the_new_code\nassert_pass "[#%s/RT-3] reaches"\nprint_test_results\n' "$_head" "$ISS" > "$R7/t/stops-test.sh"
zb_repo_tests_load "$R7"
# A test-file run of its own repository, as fixture runs are (ZBUILD_TESTS_DIR).
(export ZBUILD_TESTS_DIR="$R7/t"; zb_repo_tests_cmd run_some "$R7" t/good-test.sh t/bad-test.sh t/stops-test.sh > /dev/null 2>&1) || true
rc=0; zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r7.out" || rc=$?
assert_eq "[RT7] zBuild's results command prints a usable result" "0" "$rc"
got="$(cat "$TEST_TEMP_DIR/r7.out")"
assert_contains "[RT7] a passing assertion is a passed line, named by its file" "$got" "passed${T}t/good-test.sh${T}[#$ISS/RT-1] adds"
assert_contains "[RT7] a failing assertion is a failed line with its message" "$got" "failed${T}t/bad-test.sh${T}[#$ISS/RT-2] drops${T}expected 1, got 2"
assert_contains "[RT7] a file that exits non-zero is itself a failed line" "$got" $'failed\tt/stops-test.sh\tt/stops-test.sh\texited 127'
assert_contains "[RT7] ...whose message carries the end of what it printed: why it stopped" "$got" \
    $'failed\tt/stops-test.sh\tt/stops-test.sh\texited 127: '
assert_contains "[RT7] ...the shell's own reason among it" "$(grep $'^failed\tt/stops-test.sh\tt/stops-test.sh' <<< "$got")" "missing_function_of_the_new_code: command not found"
assert_contains "[RT7] a tagged assertion the file never reached is not-built" "$got" "not-built${T}t/stops-test.sh${T}[#$ISS/RT-3]"
assert_contains "[RT7] an assertion before the stop still passed" "$got" $'passed\tt/stops-test.sh\tfirst'
assert_contains "[RT7] a file that exits 0 is itself a passed line" "$got" $'passed\tt/good-test.sh\tt/good-test.sh\n'
_absent "[RT7] a passing file is no failed line" "$got" $'failed\tt/good-test.sh'

# A check of the suite that is no test file — the lint tier (`npm run lint`,
# declared in package.json) and the mutation run — is a test too: a failing
# lint is a failed line, never a run with nothing failed.
(cd "$R7" && ZBUILD_LINT_CMD='echo "bad.sh:3: SC2034 x unused"; false' bash scripts/run-tests.sh --tier lint > /dev/null 2>&1) || true
rc=0; zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r8.out" || rc=$?
got="$(cat "$TEST_TEMP_DIR/r8.out")"
assert_contains "[RT8] a failing lint tier is a failed line, its file the one that declares it" "$got" $'failed\tpackage.json\tlint\t'
assert_contains "[RT8] ...its message holds what the linter said" "$(grep $'^failed\tpackage.json' <<< "$got")" "SC2034 x unused"
mkdir -p "$TEST_TEMP_DIR/no-mutants"
(cd "$R7" && ZBUILD_MUTATION_DIR="$TEST_TEMP_DIR/no-mutants" bash scripts/run-tests.sh --tier mutation > /dev/null 2>&1) || true
rc=0; zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r8m.out" || rc=$?
assert_contains "[RT8] the mutation run is a line of its own, its file the mutation runner" "$(cat "$TEST_TEMP_DIR/r8m.out")" $'\tscripts/run-mutation.sh\tmutation'

cleanup_test_env
print_test_results  # exits with $FAIL
