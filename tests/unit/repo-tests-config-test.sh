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
R1N="$TEST_TEMP_DIR/r1n"
_repo "$R1N" 'test:
  results: ./real.sh
  extra:
    results: printf "passed\tx\ty\n"
  run: make test'
zb_repo_tests_load "$R1N" || true
assert_eq "[RT1] a key nested deeper in the test block is not one of its keys" "./real.sh" "${ZB_RT[results]-}"
R1C="$TEST_TEMP_DIR/r1c"; mkdir -p "$R1C/.zbuild"
cat > "$R1C/.zbuild/config.yaml" <<'YAML'
test:   # how this repository is tested
  build: ""   # nothing to build
  run: "make test"   # all of it
  run_some: make test FILES='{files}' # some
  results: ./r.sh #the lines
YAML
rc=0; zb_repo_tests_load "$R1C" || rc=$?
assert_eq "[RT1] a comment after test: leaves its keys declared" "0" "$rc"
assert_eq "[RT1] a comment after a quoted value is not part of it" "" "${ZB_RT[build]-unset}"
assert_eq "[RT1] ...nor after a quoted command" "make test" "${ZB_RT[run]-}"
assert_eq "[RT1] ...nor after an unquoted one" "make test FILES='{files}'" "${ZB_RT[run_some]-}"
assert_eq "[RT1] ...however little space it has" "./r.sh" "${ZB_RT[results]-}"
_repo "$R1C" 'test:
  build: ""
  run: # filled in later
  run_some: make
  results: r'
rc=0; zb_repo_tests_load "$R1C" || rc=$?
assert_contains "[RT1] a key whose value is only a comment is not declared" "$ZB_RT_PROBLEM" "needs run"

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
assert_contains "[RT2] ...and it is named, with the file" "$ZB_RT_PROBLEM" ".zbuild/config.yaml: test: needs build"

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
printf 'passed\ta_test.py\tsuite/a\n\n\nfailed\ta_test.py\tsuite/b\n' > "$R4/lines.txt"
rc=0; zb_repo_tests_results "$R4" "$TEST_TEMP_DIR/r4e.out" || rc=$?
assert_eq "[RT4] empty lines are ignored" "0" "$rc"
assert_eq "[RT4] ...and two tests are read" "2" "$ZB_RT_COUNT"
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
assert_eq "[RT7] a file that exits 0 is itself a passed line" "1" "$(grep -cx $'passed\tt/good-test.sh\tt/good-test.sh' <<< "$got" || true)"
_absent "[RT7] a passing file is no failed line" "$got" $'failed\tt/good-test.sh'

# A skipped file, a label repeated, a nested run, a file that times out.
printf '%s\nskip_unless_capable "no such tool here" false\nassert_pass "never"\n' "$_head" > "$R7/t/skip-test.sh"
printf '%s\nassert_pass "dup"\nassert_pass "dup"\nprint_test_results\n' "$_head" > "$R7/t/dup-test.sh"
printf '%s\nassert_pass "ran"\nskip_unless_capable "the rest needs a tool" false\n' "$_head" > "$R7/t/partskip-test.sh"
printf '%s\n(cd %q && ZBUILD_TESTS_DIR=%q bash scripts/run-tests.sh --files t/good-test.sh) >/dev/null 2>&1 || true\nassert_pass "outer"\nprint_test_results\n' "$_head" "$R7" "$R7/t" > "$R7/t/nest-test.sh"
# The same, with a temp folder of its own, as a test tier gives it (#2871): it
# still keeps none, so it never clears a results folder another run writes to.
printf '%s\nmkdir -p "$TMPDIR/own"\n(cd %q && TMPDIR="$TMPDIR/own" ZBUILD_TESTS_DIR=%q bash scripts/run-tests.sh --files t/good-test.sh) >/dev/null 2>&1 || true\nassert_eq "inner kept none" "" "$(cd %q && TMPDIR="$TMPDIR/own" bash scripts/test-results.sh)"\nprint_test_results\n' "$_head" "$R7" "$R7/t" "$R7" > "$R7/t/nest2-test.sh"
# It marks when it hangs; its limit is then fired (ADR-012 §3), never waited out.
_HUNG7="$TEST_TEMP_DIR/hung7"
printf '%s\nassert_pass "before"\n: > %q\nsleep 600\n' "$_head" "$_HUNG7" > "$R7/t/hang-test.sh"
_r7run() (export ZBUILD_TESTS_DIR="$R7/t" ZBUILD_TEST_FILE_TIMEOUT=600; # A run inside a run, in another folder, keeps its own results.
R7o="$TEST_TEMP_DIR/r7o"; mkdir -p "$R7o/t" "$R7o/.zbuild"; cp "$R7/.zbuild/config.yaml" "$R7o/.zbuild/"
ln -s "$REPO_ROOT/scripts" "$R7o/scripts"; ln -s "$REPO_ROOT/tests" "$R7o/tests"; cp "$R7/t/good-test.sh" "$R7o/t/"
printf '%s\nmkdir -p "$TMPDIR/own3"\n(cd %q && TMPDIR="$TMPDIR/own3" ZBUILD_TESTS_DIR=%q bash scripts/run-tests.sh --files t/good-test.sh) >/dev/null 2>&1 || true\nassert_contains "inner in another folder kept its own" "$(cd %q && TMPDIR="$TMPDIR/own3" bash scripts/test-results.sh)" "passed\tt/good-test.sh"\nprint_test_results\n' "$_head" "$R7o" "$R7o/t" "$R7o" > "$R7/t/nest3-test.sh"
zb_repo_tests_cmd run_some "$R7" t/skip-test.sh t/partskip-test.sh t/dup-test.sh t/nest-test.sh t/nest2-test.sh t/nest3-test.sh t/hang-test.sh > /dev/null 2>&1)
zb_test_run_firing "$_HUNG7" test-file-hang-test.sh _r7run > /dev/null 2>&1 || true
zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r7b.out" || true
got="$(cat "$TEST_TEMP_DIR/r7b.out")"
assert_contains "[RT7] a file that skips is a skipped line" "$got" $'skipped\tt/skip-test.sh\tt/skip-test.sh'
assert_contains "[RT7] ...and its reason is a skipped test of it" "$got" $'skipped\tt/skip-test.sh\tno such tool here'
assert_contains "[RT7] a file that ran a test, then skipped the rest, is a passed line" "$got" $'passed\tt/partskip-test.sh\tt/partskip-test.sh'
assert_contains "[RT7] a label repeated in a file is numbered" "$got" $'passed\tt/dup-test.sh\tdup (2)'
assert_contains "[RT7] a run inside a test file keeps no results: the outer file's lines stand" "$got" $'passed\tt/nest-test.sh\touter'
_absent "[RT7] ...and the inner run's file is no line of this run" "$got" "t/good-test.sh"
assert_contains "[#2871/RT7] a run inside a run of the same repository keeps no results, whatever its temp folder" "$got" $'passed\tt/nest2-test.sh\tinner kept none'
assert_contains "[#2871/RT7] a run inside a run, in another folder, keeps its own results" "$got" $'passed\tt/nest3-test.sh\tinner in another folder kept its own'
assert_contains "[RT7] [#1613/SPEC-5] a file that times out is a failed line that says it timed out" "$got" $'failed\tt/hang-test.sh\tt/hang-test.sh\texited 124 (timed out'

# A run that ends with a tier giving no result is a failed line: the result
# never reads as a pass for want of the tier that died (#1662). It holds in the
# test stage too, which runs the suite with ZBUILD_TIER_CONCURRENCY=0
# (plugins/tool/test/lib/suite.sh): #1602 run 51497239104 failed RT10 there.
_rt10_tc="${ZBUILD_TIER_CONCURRENCY-unset}"; export ZBUILD_TIER_CONCURRENCY=0
R10="$TEST_TEMP_DIR/r10"; mkdir -p "$R10/tt/unit" "$R10/tt/integration" "$R10/.zbuild" "$TEST_TEMP_DIR/no-mutants10"
cp "$REPO_ROOT/.zbuild/config.yaml" "$R10/.zbuild/"; ln -s "$REPO_ROOT/scripts" "$R10/scripts"; ln -s "$REPO_ROOT/tests" "$R10/tests"
printf '%s\nassert_pass "ok"\nprint_test_results\n' "$_head" > "$R10/tt/unit/ok-test.sh"
printf '%s\nassert_fail "bad" "x"\nprint_test_results\n' "$_head" > "$R10/tt/integration/bad-test.sh"
# The tier that dies is one of the tiers run side by side: its own run clears
# the serial switch it was handed.
(cd "$R10" && env -u ZBUILD_TIER_CONCURRENCY ZBUILD_TESTS_DIR="$R10/tt" ZBUILD_LINT_CMD="" ZBUILD_MUTATION_DIR="$TEST_TEMP_DIR/no-mutants10" \
    _ZBUILD_TEST_ABORT_TIER=integration bash scripts/run-tests.sh --tier all > /dev/null 2>&1) || true
zb_repo_tests_load "$R10"; zb_repo_tests_results "$R10" "$TEST_TEMP_DIR/r10.out" || true
assert_contains "[RT10] a tier that gave no result is a failed line" "$(cat "$TEST_TEMP_DIR/r10.out")" $'failed\tscripts/run-tests.sh\ttier integration\t'
if [[ "$_rt10_tc" == unset ]]; then unset ZBUILD_TIER_CONCURRENCY; else export ZBUILD_TIER_CONCURRENCY="$_rt10_tc"; fi
(cd "$R10" && ZBUILD_TESTS_DIR="$R10/tt" bash scripts/run-tests.sh --tier integration > /dev/null 2>&1) || true
zb_repo_tests_results "$R10" "$TEST_TEMP_DIR/r10b.out" || true
assert_contains "[RT10] a tier run alone that ends with a failing file: the file fails" "$(cat "$TEST_TEMP_DIR/r10b.out")" $'failed\ttt/integration/bad-test.sh'
assert_contains "[RT10] ...and the run, which reached its end, passes" "$(cat "$TEST_TEMP_DIR/r10b.out")" $'passed\tscripts/run-tests.sh\trun'

# A run killed outright (no trap runs) is a failed line too: the run is a check
# of its own, failed when it starts and passed only when it ends.
# A FIFO nothing writes to: a wait that sleeps, not spins.
mkfifo "$TEST_TEMP_DIR/wait"; exec 9<>"$TEST_TEMP_DIR/wait"
R11="$TEST_TEMP_DIR/r11"; mkdir -p "$R11/t" "$R11/.zbuild"; cp "$REPO_ROOT/.zbuild/config.yaml" "$R11/.zbuild/"
ln -s "$REPO_ROOT/scripts" "$R11/scripts"; ln -s "$REPO_ROOT/tests" "$R11/tests"
printf '%s\nassert_pass "ok"\nprint_test_results\n' "$_head" > "$R11/t/a-test.sh"
printf '%s\nprintf "%%s" "$$" > %q\nexec sleep 300\n' "$_head" "$TEST_TEMP_DIR/r11.pid" > "$R11/t/b-test.sh"
(cd "$R11" && ZBUILD_TESTS_DIR="$R11/t" ZBUILD_TEST_PARALLEL_JOBS=0 exec bash scripts/run-tests.sh --files t/a-test.sh t/b-test.sh > /dev/null 2>&1) &
_r11=$!
for _i in $(seq 1 200); do [[ -s "$TEST_TEMP_DIR/r11.pid" ]] && break; read -r -t 0.05 -u 9 || true; done
kill -9 "$_r11" 2>/dev/null || true; kill -9 "$(cat "$TEST_TEMP_DIR/r11.pid" 2>/dev/null)" 2>/dev/null || true; wait "$_r11" 2>/dev/null || true
zb_repo_tests_load "$R11"; zb_repo_tests_results "$R11" "$TEST_TEMP_DIR/r11.out" || true
assert_contains "[RT11] setup: the file that finished is a line" "$(cat "$TEST_TEMP_DIR/r11.out")" $'passed\tt/a-test.sh\tok'
assert_contains "[RT11] a run killed before it ended is a failed line" "$(cat "$TEST_TEMP_DIR/r11.out")" $'failed\tscripts/run-tests.sh\trun\t'
assert_contains "[RT11] a file that never finished is a failed line" "$(cat "$TEST_TEMP_DIR/r11.out")" $'failed\tt/b-test.sh\tt/b-test.sh\texited 1: it never finished'
(cd "$R11" && ZBUILD_TESTS_DIR="$R11/t" bash scripts/run-tests.sh --tier unit --coverage-trace > /dev/null 2>&1) || true
zb_repo_tests_results "$R11" "$TEST_TEMP_DIR/r11e.out" || true
assert_contains "[RT11] a run that gave up before its end is a failed line" "$(cat "$TEST_TEMP_DIR/r11e.out")" $'failed\tscripts/run-tests.sh\trun\t'
: > "$TEST_TEMP_DIR/r11.pid"
(cd "$R11" && ZBUILD_TESTS_DIR="$R11/t" ZBUILD_TEST_PARALLEL_JOBS=0 exec bash scripts/run-tests.sh --files t/a-test.sh t/b-test.sh > /dev/null 2>&1) &
_r11=$!
for _i in $(seq 1 200); do [[ -s "$TEST_TEMP_DIR/r11.pid" ]] && break; read -r -t 0.05 -u 9 || true; done
kill -TERM "$_r11" 2>/dev/null || true; kill -9 "$(cat "$TEST_TEMP_DIR/r11.pid" 2>/dev/null)" 2>/dev/null || true; wait "$_r11" 2>/dev/null || true
zb_repo_tests_results "$R11" "$TEST_TEMP_DIR/r11t.out" || true
assert_contains "[RT11] a run stopped by a signal is a failed line" "$(cat "$TEST_TEMP_DIR/r11t.out")" $'failed\tscripts/run-tests.sh\trun\t'
rc=0; (cd "$R7" && ZBUILD_TESTS_DIR="$R7/t" bash scripts/run-tests.sh --files t/good-test.sh > /dev/null 2>&1) || rc=$?
zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r11b.out" || true
assert_contains "[RT11] a run that ended is a passed line" "$(cat "$TEST_TEMP_DIR/r11b.out")" $'passed\tscripts/run-tests.sh\trun'

# run_some runs a file as run does: the environment a tier gives it, so a file
# run alone passes or fails as it does in the whole suite.
printf '#!/usr/bin/env bash\nprintf "%%s|%%s" "${ZBUILD_RUN_TESTS_ACTIVE:-}" "$TMPDIR" > %q\n' "$TEST_TEMP_DIR/r12.env" > "$R7/t/env-test.sh"
(cd "$R7" && unset ZBUILD_RUN_TESTS_ACTIVE && ZBUILD_TESTS_DIR="$R7/t" bash scripts/run-tests.sh --files t/env-test.sh > /dev/null 2>&1) || true
_e="$(cat "$TEST_TEMP_DIR/r12.env" 2>/dev/null)"
assert_eq "[RT12] a file run through run_some sees ZBUILD_RUN_TESTS_ACTIVE, as under run" "1" "${_e%%|*}"
assert_eq "[RT12] ...and a TMPDIR of the run's own, not the caller's" "own" \
    "$([[ -n "${_e#*|}" && "${_e#*|}" != "${TMPDIR:-}" ]] && echo own || echo "caller's: ${_e#*|}")"

# A file's lines are what its own shell counted: an assertion made on purpose in
# a subshell or a child bash (a test of the helpers themselves) counts nowhere,
# so it is no line of the file's.
R9="$TEST_TEMP_DIR/r9"; mkdir -p "$R9/t" "$R9/.zbuild"; cp "$REPO_ROOT/.zbuild/config.yaml" "$R9/.zbuild/"
ln -s "$REPO_ROOT/scripts" "$R9/scripts"; ln -s "$REPO_ROOT/tests" "$R9/tests"
printf '%s\n( assert_fail "made to fail in a subshell" "x" ) >/dev/null\nbash -c %q >/dev/null 2>&1 || true\nassert_pass "counted"\nprint_test_results\n' \
    "$_head" "source $REPO_ROOT/tests/lib/test-helpers.sh; assert_fail 'made to fail in a child' x" > "$R9/t/probe-test.sh"
(export ZBUILD_TESTS_DIR="$R9/t"; zb_repo_tests_cmd run_some "$R9" t/probe-test.sh > /dev/null 2>&1) || true
zb_repo_tests_load "$R9"; zb_repo_tests_results "$R9" "$TEST_TEMP_DIR/r9.out" || true
got="$(cat "$TEST_TEMP_DIR/r9.out")"
assert_contains "[RT9] the file passed" "$got" $'passed\tt/probe-test.sh\tt/probe-test.sh'
assert_contains "[RT9] what its own shell counted is a line" "$got" $'passed\tt/probe-test.sh\tcounted'
_absent "[RT9] an assertion failed in a subshell is no line" "$got" "made to fail in a subshell"
_absent "[RT9] an assertion failed in a child bash is no line" "$got" "made to fail in a child"

# A check of the suite that is no test file — the lint tier (`npm run lint`,
# declared in package.json) and the mutation run — is a test too: a failing
# lint is a failed line, never a run with nothing failed.
(cd "$R7" && ZBUILD_TESTS_DIR="$R7/t" ZBUILD_LINT_CMD='echo "bad.sh:3: SC2034 x unused"; false' bash scripts/run-tests.sh --tier lint > /dev/null 2>&1) || true
rc=0; zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r8.out" || rc=$?
got="$(cat "$TEST_TEMP_DIR/r8.out")"
assert_contains "[RT8] a failing lint tier is a failed line, its file the one that declares it" "$got" $'failed\tpackage.json\tlint\t'
assert_contains "[RT8] ...its message holds what the linter said" "$(grep $'^failed\tpackage.json' <<< "$got")" "SC2034 x unused"
# A failing check's file is the one to re-run (ADR-078 §4): run_some given it runs the check.
(export ZBUILD_TESTS_DIR="$R7/t"; ZBUILD_LINT_CMD='echo "bad.sh:4: SC2154 y unset"; false' zb_repo_tests_cmd run_some "$R7" package.json > /dev/null 2>&1) || true
rc=0; zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r8s.out" || rc=$?
assert_contains "[RT8] run_some given package.json runs the lint check again" "$(cat "$TEST_TEMP_DIR/r8s.out")" "SC2154 y unset"
rc=0; (export ZBUILD_TESTS_DIR="$R7/t"; ZBUILD_LINT_CMD=true zb_repo_tests_cmd run_some "$R7" package.json > "$TEST_TEMP_DIR/r8p.log" 2>&1) || rc=$?
assert_eq "[RT8] a re-run of a passing lint alone exits 0, no test file failing" "0" "$rc"
_absent "[RT8] ...and names no failing file" "$(cat "$TEST_TEMP_DIR/r8p.log")" "FAIL unknown"
_absent "[RT7] results hold the last run only: no line of the run before it" "$(cat "$TEST_TEMP_DIR/r8s.out")" "t/bad-test.sh"
mkdir -p "$TEST_TEMP_DIR/no-mutants"
(cd "$R7" && ZBUILD_TESTS_DIR="$R7/t" ZBUILD_MUTATION_DIR="$TEST_TEMP_DIR/no-mutants" bash scripts/run-tests.sh --tier mutation > /dev/null 2>&1) || true
rc=0; zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r8m.out" || rc=$?
(export ZBUILD_TESTS_DIR="$R7/t" ZBUILD_MUTATION_DIR="$TEST_TEMP_DIR/no-mutants"; zb_repo_tests_cmd run_some "$R7" scripts/run-mutation.sh > /dev/null 2>&1) || true
zb_repo_tests_results "$R7" "$TEST_TEMP_DIR/r8ms.out" || true
assert_contains "[RT8] run_some given the mutation runner runs the mutation check again" "$(cat "$TEST_TEMP_DIR/r8ms.out")" $'\tscripts/run-mutation.sh\tmutation'
assert_contains "[RT8] the mutation run is a line of its own, its file the mutation runner" "$(cat "$TEST_TEMP_DIR/r8m.out")" $'\tscripts/run-mutation.sh\tmutation'

cleanup_test_env
print_test_results  # exits with $FAIL
