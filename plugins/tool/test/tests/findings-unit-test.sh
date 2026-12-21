#!/usr/bin/env bash
# plugins/tool/test/tests/findings-unit-test.sh — the test stage names what to
# fix: every failing file with a one-line reason, and the file(s) a failure
# POINTS AT, so the engine can route the finding to whoever owns them. The
# failures are the repository's result lines (ADR-078 §2, §4).
#
# Why: #1845 run 36274909946 lost four iterations to a lint guard that failed
# on a line test-author wrote (validate-test.sh:333). The result named only the
# guard file, `about` was null, so the finding went to build — which may not
# edit test-author's files — and every rebuild changed 0 files. A second file
# died after `✓ T1` with no ✗ at all, and every downstream stage was left to
# guess why.
#
# F1  a guard failure: the failing file, its failing test and message as the
#     reason, and the file its message names (path:line) under points_at
# F2  the result carries data.failures and no findings list: each failing
#     check is one of test's records (#2677; #2271: no top-level `about`)
# F3  the stage summary opens with a "Failing files" section: file — reason
# F4  a failing test's message is part of the reason
# F5  a file that exits non-zero with no failing test says so — its own
#     failed line — never an empty reason
# F7  points_at never names the failing file itself, a path that does not
#     exist in the tree, or a path outside it; a path the run printed from its
#     staging folder names the repository's file
# F8  the result never carries a top-level `about`
# F12 (#2677) each failing check of a file is listed with its own detail
#     (checks), so each can be its own record
# F13 (#2677) a file says whether it ran to its end (finished: none of its
#     tests is not-built), so its checks that did not run are not taken as passing
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "plugin: test stage names what to fix (failing files, reasons, findings)"

setup_test_env "test-stage-findings"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

ARTIFACT_DIR="$TEST_TEMP_DIR/state/artifacts"
mkdir -p "$ARTIFACT_DIR"
export ZBUILD_ARTIFACT_DIR="$ARTIFACT_DIR"

# A target repo holding the files the result lines name.
REPO="$TEST_TEMP_DIR/repo"
export ZBUILD_REPO_ROOT="$REPO"
mkdir -p "$REPO/tests/unit" "$REPO/plugins/x/tests"
printf '#!/usr/bin/env bash\n' > "$REPO/tests/unit/guard-test.sh"
printf '#!/usr/bin/env bash\n' > "$REPO/tests/unit/state-test.sh"
printf '#!/usr/bin/env bash\n' > "$REPO/plugins/x/tests/authored-test.sh"
git -C "$REPO" init -q
git -C "$REPO" add -A
git -C "$REPO" -c user.name="zbuild-test" -c user.email="test@zbuild" commit -q -m init

# The results command prints the lines the run left; the run writes them from
# its staging copy ($PWD), so a path in a message carries the staging prefix a
# real run's does. Tabs separate the columns (ADR-078 §2).
T=$'\t'
RUN="{ printf 'failed${T}tests/unit/guard-test.sh${T}all tiers free of the forbidden-pipe antipattern${T}found 1: %s/plugins/x/tests/authored-test.sh:12: and tests/unit/guard-test.sh:3: and plugins/x/tests/missing-test.sh:9: and /etc/hosts:1:\\n' \"\$PWD\"
  printf 'failed${T}tests/unit/guard-test.sh${T}second check${T}expected: 0, got: 1\\n'
  printf 'passed${T}tests/unit/state-test.sh${T}T1: run-aaa exits 0\\n'
  printf 'failed${T}tests/unit/state-test.sh${T}tests/unit/state-test.sh${T}exited 127\\n'
  printf 'not-built${T}tests/unit/state-test.sh${T}[#1845/S2]\\n'; } > .zb-results; exit 1"
mkdir -p "$REPO/.zbuild"
printf 'test:\n  build: ""\n  run: %s\n  run_some: %s\n  results: cat .zb-results\n' "bash .zb-run.sh" "bash .zb-run.sh" > "$REPO/.zbuild/config.yaml"
printf '%s\n' "$RUN" > "$REPO/.zb-run.sh"
git -C "$REPO" add -A
git -C "$REPO" -c user.name="zbuild-test" -c user.email="test@zbuild" commit -q -m "test commands"

source "$REPO_ROOT/plugins/tool/test/plugin.sh"

: > "$ARTIFACT_DIR/diff.patch"
OUT_JSON="$ARTIFACT_DIR/test-output.json"
set +e
_test_run_inner "$ARTIFACT_DIR/diff.patch" "$REPO" "$OUT_JSON"
set -e
assert_eq "precondition: the result lines read as a failing run" "fail" "$(jq -r '.outcome' "$OUT_JSON")"

_of() { jq -r --arg f "$1" ".data.failures[] | select(.file == \$f) | $2" "$OUT_JSON" 2>/dev/null; }

print_test_section "F1/F2: the result names the failing file, why, and what it points at"
assert_contains "[F1] the reason is the failing test" "$(_of tests/unit/guard-test.sh .reason)" "all tiers free of the forbidden-pipe antipattern"
assert_eq "[F1] points_at is the file its message names" "plugins/x/tests/authored-test.sh" "$(_of tests/unit/guard-test.sh '.points_at | join(",")')"
assert_eq "[F2] the failing file is in failures, and the result holds no findings list" "tests/unit/guard-test.sh|null" \
    "$(jq -r '[(.data.failures[0].file), (.findings | tostring)] | join("|")' "$OUT_JSON" 2>/dev/null)"

print_test_section "F3: the summary opens with what to fix"
_sum="$(cat "$ARTIFACT_DIR/test-failures-summary.md" 2>/dev/null || true)"
assert_contains "[F3] a Failing files section" "$_sum" "## Failing files"
assert_contains "[F3] file — reason" "$_sum" "tests/unit/guard-test.sh — all tiers free of the forbidden-pipe antipattern"
assert_contains "[F3] and the file it points at" "$_sum" "points at: plugins/x/tests/authored-test.sh"

print_test_section "F4/F5/F7: reasons and what they point at"
assert_contains "[F4] the message is part of the reason" "$(_of tests/unit/guard-test.sh .reason)" "found 1:"
assert_contains "[F5] a file that stopped says so" "$(_of tests/unit/state-test.sh .reason)" "exited 127"
_pts="$(_of tests/unit/guard-test.sh '.points_at | join(",")')"
if [[ "$_pts" == *missing-test.sh* || "$_pts" == */etc/hosts* ]]; then
    assert_fail "[F7] no missing file, nothing outside the tree" "$_pts"
else
    assert_pass "[F7] no missing file, nothing outside the tree"
fi
if [[ "$(_of tests/unit/guard-test.sh '.points_at | join(",")')" == *guard-test.sh* ]]; then
    assert_fail "[F7] points_at never names the failing file itself" "$(_of tests/unit/guard-test.sh '.points_at')"
else
    assert_pass "[F7] points_at never names the failing file itself"
fi

print_test_section "F12/F13: each check, and whether the file ran to its end"
assert_eq "[F12] each failing check of the file, with its own detail" \
    "all tiers free of the forbidden-pipe antipattern|second check:expected: 0, got: 1" \
    "$(_of tests/unit/guard-test.sh '[.checks[0].check, (.checks[1] | "\(.check):\(.detail)")] | join("|")')"
assert_eq "[F13] a file with a not-built test did not finish; one without did" "false|true" \
    "$(_of tests/unit/state-test.sh .finished)|$(_of tests/unit/guard-test.sh .finished)"

print_test_section "F8: the result sets no owner of its own"
assert_eq "[F8] no about" "null" "$(jq -r '.about' "$OUT_JSON" 2>/dev/null || echo "<unparseable>")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
