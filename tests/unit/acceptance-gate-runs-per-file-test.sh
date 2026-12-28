#!/usr/bin/env bash
# tests/unit/acceptance-gate-runs-per-file-test.sh — #2110
# The acceptance gate judges every SPEC from ONE baseline run and ONE HEAD run
# of its test files (one run_some a side, ADR-078 §5). It used to run the whole file twice PER SPEC: 19 SPECs
# bound to one 129s file = 38 executions = 68 minutes per gate pass (#1840).
# It also bounds each run by the file's MEASURED time, not a flat 60s.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# _design_at <records-file> <records> — design's records, by design's own reply
# path (#2678), written afresh at <records-file> (beside the repo, never in it).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design_at() { rm -f "$1"; zb_test_design "${1%/*}" "$2" > /dev/null || echo "fixture: design refused the records for $1" >&2; }
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"
# shellcheck source=../../scripts/lib/acceptance-reachability.sh
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"

print_test_header "acceptance gate — one baseline + one HEAD run per file (#2110)"
setup_test_env "negctl-runs-per-file"
GIT="$(command -v git)"

# The repository's runner (ADR-078 §5) counts every file it runs, by its
# absolute path, then runs it for real.
COUNT="$TEST_TEMP_DIR/runs.count"; : > "$COUNT"
REPO="$(setup_git_temp_repo runs-per-file)"   # main @ seed (baseline)
zb_fixture_repo_tests "$REPO" "$COUNT"   # its test commands (ADR-078 §5)
(
    cd "$REPO"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    cat > impl.sh <<'EOS'
#!/usr/bin/env bash
feature_a() { return 0; }
feature_b() { return 0; }
EOS
    # One file, five [code] SPECs; one already-done SPEC in a second file.
    cat > tests/one-test.sh <<'EOS'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
ok() { printf '  ✓ %s\n' "$1"; }; bad() { printf '  ✗ %s\n' "$1"; FAIL=1; }
FAIL=0
if [[ -f "$impl" ]]; then source "$impl"; fi
declare -F feature_a >/dev/null && ok "[DSSPEC-1] feature_a exists" || bad "[DSSPEC-1] feature_a exists"
declare -F feature_b >/dev/null && ok "[DSSPEC-2] feature_b exists" || bad "[DSSPEC-2] feature_b exists"
declare -F feature_a >/dev/null && ok "[DSSPEC-3] feature_a callable" || bad "[DSSPEC-3] feature_a callable"
declare -F feature_b >/dev/null && ok "[DSSPEC-4] feature_b callable" || bad "[DSSPEC-4] feature_b callable"
declare -F feature_a >/dev/null && ok "[DSSPEC-5] a and b" || bad "[DSSPEC-5] a and b"
exit "$FAIL"
EOS
    # The done SPEC has its own file, so the test can see it is never run
    # (#2304, ADR-069 §6).
    printf '#!/usr/bin/env bash\necho "  ✓ [DSSPEC-6] bash still works"\nexit 0\n' > tests/guard-test.sh
    chmod +x tests/one-test.sh tests/guard-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: impl + one tagged test file"
)
DM="$TEST_TEMP_DIR/designs/${REPO##*/}/design-output.json"
_design_at "$DM" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSSPEC: proposed — feature_b exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_b exists\n\nDSSPEC: proposed — feature_a callable\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a callable\n\nDSSPEC: proposed — feature_b callable\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_b callable\n\nDSSPEC: proposed — a and b\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: a and b\n\nDSSPEC: proposed — bash still works\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: tests/guard-test.sh | my_feature() { return 0; }\nparts: When: it runs\nparts: Then: bash still works\n\nDSWIRE: proposed — impl.sh\ntype: wiring\nfiles: impl.sh'

export ZBUILD_NEGCTL_ARTIFACT_DIR="$TEST_TEMP_DIR/artifacts"; mkdir -p "$ZBUILD_NEGCTL_ARTIFACT_DIR"

# ─── [#2110-1] negctl: 6 SPECs on one file = exactly 2 executions ──────────
: > "$COUNT"
set +e; OUT="$(acceptance_negctl_check "$DM" "$REPO")"; RC=$?; set -e
for n in 1 2 3 4 5; do
    assert_eq "[#2110-1] SPEC-$n is a valid control" "NEGCTL PASS DSSPEC-$n" "$(grep "SPEC-$n\$" <<<"$OUT" || true)"
done
assert_eq "[#2110-1] SPEC-6 is already done, so it is not run" "NEGCTL SKIP DSSPEC-6 already_done" "$(grep 'SPEC-6' <<<"$OUT" || true)"
assert_eq "[#2110-1] negctl rc=0" "0" "$RC"
assert_eq "[#2110-1] one-test.sh was executed exactly twice (baseline + head), not per SPEC" \
    "2" "$(grep -c '/tests/one-test.sh$' "$COUNT" || true)"
assert_eq "[#2110-1] the done SPEC's file was never executed" \
    "0" "$(grep -c '/tests/guard-test.sh$' "$COUNT" || true)"
assert_eq "[#2110-1] two executions in total for 6 SPECs over 2 files" "2" "$(wc -l < "$COUNT" | tr -d ' ')"
# The diagnostic logs keep each run's result lines: one log a side (ADR-078 §5).
for n in 1 5; do
    assert_contains "[#2110-1] the baseline log holds DSSPEC-$n's result there" \
        "$(cat "$ZBUILD_NEGCTL_ARTIFACT_DIR/negctl/negctl-base.log")" "failed	tests/one-test.sh	[DSSPEC-$n]"
    assert_contains "[#2110-1] the head log holds DSSPEC-$n's result there" \
        "$(cat "$ZBUILD_NEGCTL_ARTIFACT_DIR/negctl/negctl-head.log")" "passed	tests/one-test.sh	[DSSPEC-$n]"
done
assert_eq "[#2110-1] the done SPEC's file is in no run log" "0" \
    "$(cat "$ZBUILD_NEGCTL_ARTIFACT_DIR"/negctl/*.log | grep -c 'guard-test' || true)"

# ─── [#2110-4] two files whose paths differ only by '/' vs '_' never share a memo ─
(
    cd "$REPO"
    mkdir -p tests/a
    printf '#!/usr/bin/env bash\n# [DSSPEC-7]\nexit 0\n' > tests/a/b-test.sh
    printf '#!/usr/bin/env bash\n# [DSSPEC-7]\nexit 7\n' > tests/a_b-test.sh
    chmod +x tests/a/b-test.sh tests/a_b-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "collision fixtures"
)
_acceptance_run_cache_begin
zb_repo_tests_load "$REPO"
acceptance_spec_run "$REPO" "$TEST_TEMP_DIR/r1" "" 60 tests/a/b-test.sh || true
acceptance_spec_run "$REPO" "$TEST_TEMP_DIR/r2" "" 60 tests/a_b-test.sh || true
v1=""; v2=""
acceptance_spec_result_v v1 "$TEST_TEMP_DIR/r1" DSSPEC-7; acceptance_spec_result_v v2 "$TEST_TEMP_DIR/r2" DSSPEC-7
assert_eq "[#2110-4] tests/a/b-test.sh runs and gives its own result" "passed" "$v1"
assert_eq "[#2110-4] tests/a_b-test.sh gives ITS result, not a replay of the other file's" "failed" "$v2"
rm -rf "${_ACCEPTANCE_RUN_CACHE_DIR:-}"; unset _ACCEPTANCE_RUN_CACHE_DIR

# ─── [#2110-2] reachability: the HEAD run happens once per file, not per target ──
_design_at "$DM" $'DSSPEC: proposed — feature_a exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature_a exists\n\nDSWIRE: proposed — impl.sh, tests/one-test.sh\ntype: wiring\nfiles: impl.sh, tests/one-test.sh'
: > "$COUNT"
set +e; ROUT="$(acceptance_reachability_check "$DM" "$REPO")"; set -e
assert_contains "[#2110-2] impl.sh is load-bearing" "$ROUT" "REACHABILITY PASS impl.sh"
head_runs="$(grep -c "/${REPO##*/}/tests/" "$COUNT" || true)"
assert_eq "[#2110-2] the HEAD run of the file happened once across 2 WIRING targets" "1" "$head_runs"

# ─── [#2110-3] per-file bound from the measured test time ──────────────────
# The test stage records `file <ms> <abs-path>`; the gate's bound for that file
# is max(stage bound, 3× measured), never below the stage bound, clamped.
export ZBUILD_NEGCTL_TIMING_LOG="$TEST_TEMP_DIR/test-timing.log"
printf 'file 129000 /some/staging/dir/tests/one-test.sh\n' > "$ZBUILD_NEGCTL_TIMING_LOG"
assert_eq "[#2110-3] a 129s file gets a 387s bound when the stage bound is 60" \
    "387" "$(ZBUILD_NEGCTL_TIMEOUT=60 _acceptance_file_timeout tests/one-test.sh 60)"
assert_eq "[#2110-3] an unmeasured file keeps the stage bound" \
    "60" "$(_acceptance_file_timeout tests/other-test.sh 60)"
assert_eq "[#2110-3] with no declared timing input the stage bound stands" \
    "60" "$(ZBUILD_NEGCTL_TIMING_LOG='' _acceptance_file_timeout tests/one-test.sh 60)"
assert_eq "[#2110-3] a tiny measured time never lowers the stage bound" \
    "60" "$(printf 'file 800 /x/tests/fast-test.sh\n' > "$ZBUILD_NEGCTL_TIMING_LOG"; _acceptance_file_timeout tests/fast-test.sh 60)"
assert_eq "[#2110-3] the bound is clamped at the test stage's own per-file ceiling (480)" \
    "480" "$(printf 'file 400000 /x/tests/slow-test.sh\n' > "$ZBUILD_NEGCTL_TIMING_LOG"; _acceptance_file_timeout tests/slow-test.sh 60)"
assert_eq "[#2888] a check of the suite is bound by its own measured time (check <ms> <file>)" \
    "270" "$(printf 'check 90000 package.json\n' > "$ZBUILD_NEGCTL_TIMING_LOG"; _acceptance_file_timeout package.json 60)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
