#!/usr/bin/env bash
# tests/unit/test-output-reader-test.sh — every failing test file reaches a
# stage (#2573 R1/R2), now through the repository's result lines (ADR-078 §2,
# §4): the test stage reads no test output at all.
#
# Why: on #1764 run 44782866204, tests/e2e/claim-race-test.sh and the parity
# golden failed in both rounds and no stage was told: the test stage read the
# suite's output with a pattern, and `e2e: FAIL <path>` and a relative path both
# slipped past it. A result line names its file whatever the suite printed.
#
# TR1 [R1] every file with a failed line is a finding, with its failing test
# TR3 [R1] the red set (the files the next rerun targets) holds every failing file
# TR4 [R1] each finding keeps its failing test's message
# TR6 [R1] the counts are the lines': every failed and not-built line counts
# TR7 [R2] no code outside the shared reader reads `<suite>: FAIL <path>` or
#          `<suite>: N/M passed` with a pattern of its own
# TR12 a path with a space is the whole path (#2210)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every failing test file reaches a stage (#2573)"
setup_test_env "test-output-reader"

# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

U=plugins/claim-coordinator/github-labels/tests/claim-coordinator-unit-test.sh
RACE=tests/e2e/claim-race-test.sh
PAR=tests/e2e/parity-local-vs-ci-test.sh
SP="tests/has space-test.sh"
LINES="$TEST_TEMP_DIR/lines"; T=$'\t'
printf '%s\n' \
    "passed${T}$U${T}claim_coordinator_claim → rc=0" \
    "failed${T}$U${T}claimed label contains 'claimed:' prefix${T}zbuild:claimed" \
    "failed${T}$RACE${T}3-way race must produce ≤1 winner${T}got 3 winners" \
    "failed${T}$PAR${T}event sequence matches golden snapshot" \
    "not-built${T}$PAR${T}[#1764/S2]" \
    "failed${T}$SP${T}spaced" \
    "passed${T}tests/unit/a-test.sh${T}adds" > "$LINES"

_files() { jq -r '[.[].file] | sort | join(",")' <<< "$1" 2>/dev/null; }
_reason() { jq -r --arg f "$2" '.[] | select(.file == $f) | .reason' <<< "$1" 2>/dev/null; }

# shellcheck disable=SC2034  # set and read by _test_read_result
verdict="" passed="" failed="" reason="" _test_summary="" _findings_json="" _rel_paths=""
_TS_BUILD="" _TS_BROKEN=""
_test_read_result "$LINES"

print_test_section "TR1/TR12: every failing file is a finding"
assert_eq "[TR1] the unit file, both e2e files and [TR12] the spaced path, whole" \
    "$(printf '%s\n' "$U" "$RACE" "$PAR" "$SP" | sort | paste -sd, -)" "$(_files "$_findings_json")"
assert_contains "[TR1] claim-race's reason is its failing test" "$(_reason "$_findings_json" "$RACE")" "3-way race must produce"
assert_contains "[TR1] parity's reason is its failing test" "$(_reason "$_findings_json" "$PAR")" "event sequence matches golden snapshot"

print_test_section "TR3: the red set holds every failing file"
assert_eq "[TR3] every failing file, once each" "$(printf '%s\n' "$U" "$RACE" "$PAR" "$SP" | sort)" "$(sort <<< "$_rel_paths")"

print_test_section "TR4: each finding keeps its failing test's message"
assert_contains "[TR4] claim-race's message" "$(_reason "$_findings_json" "$RACE")" "got 3 winners"
assert_contains "[TR4] the unit file's message" "$(_reason "$_findings_json" "$U")" "zbuild:claimed"

print_test_section "TR6: the counts are the lines'"
assert_eq "[TR6] five failing tests (a not-built one too), two passed, a fail" "fail|2|5" "$verdict|$passed|$failed"

print_test_section "TR7: no stage reads test output with a pattern of its own"
_off="" _nscan=0
while IFS= read -r _path; do
    case "$_path" in
        scripts/lib/test-output-read.sh|scripts/run-tests.sh) continue ;;  # the reader; the writer
        tests/*|plugins/*/*/tests/*|legacy-DoNotUse/*) continue ;;
    esac
    while IFS= read -r _l; do
        [[ "$_l" =~ ^[0-9]+:[[:space:]]*# ]] && continue
        [[ "$_l" =~ ^[0-9]+:[[:space:]]*(printf|echo)[[:space:]] ]] && continue  # a writer of such a line
        _off+="$_path:$_l"$'\n'
    done < <(/usr/bin/grep -nF -e 'FAIL|TIMEOUT' -e 'TIMEOUT|FAIL' -e ': (FAIL' -e ': FAIL ' -e '/[0-9]+ passed' \
        "$REPO_ROOT/$_path" 2>/dev/null || true)
    _nscan=$((_nscan + 1))
done < <(git -C "$REPO_ROOT" ls-files -- 'core/*.sh' 'scripts/*.sh' 'plugins/*.sh')
assert_eq "[TR7] the scan read the engine's files" "1" "$(( _nscan > 100 ))"
assert_eq "[TR7] no reader of its own outside scripts/lib/test-output-read.sh" "" "$_off"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
