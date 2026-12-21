#!/usr/bin/env bash
# tests/unit/negctl-env-isolation-test.sh
# The acceptance-gate's negative-control sandbox does not leak runner state (#1644).
#
# The run of a SPEC's test files (acceptance_spec_run, ADR-078 §5) is a child
# of the pipeline, so without
# scrubbing it inherits the runner's environment. When it does, unrelated
# assertions in that TESTFILE fail and the gate reports a false
# `not_passing_at_head` — rejecting a correct change. That has happened four
# times, each time discovered the same way and patched by adding one more
# variable to a hand-maintained list:
#
#   #983   test-runner parallelism knobs   (a fork-bomb)
#   #1211  ZBUILD_STAGE_IO_FD              (banners escaping via inherited fd 3)
#   #1567  ZBUILD_STAGE_IO_SEQ_LABEL       (a test asserting a fresh banner)
#   #1644  ZBUILD_RUN_ID                   (flips the router into its in-a-run
#                                            branch; 21 assertions fail in any
#                                            TESTFILE that calls it)
#
# SPEC-2 is the one that matters: it pins the GENERAL property, so a fifth
# variable cannot repeat the series. A test that only checked ZBUILD_RUN_ID would
# pass against a one-line patch and teach us nothing.
#
# SPEC-1[change]: ZBUILD_RUN_ID does not reach the TESTFILE
# SPEC-2[change]: NO runner variable reaches it — including one invented here
# SPEC-3[guard]: the user-shell environment (PATH, HOME) still does
set -uo pipefail
# Not `set -e`: assert_fail returns non-zero when called without a detail arg,
# which under -e aborts before print_test_results — a failing test that exits 0.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

for _dep in scripts/lib/helpers.sh tests/lib/test-helpers.sh scripts/lib/acceptance-negctl.sh tests/lib/repo-tests-fixture.sh; do
    if [[ ! -f "$REPO_ROOT/$_dep" ]]; then
        printf 'negctl-env-isolation-test: required dependency missing: %s\n' \
            "$REPO_ROOT/$_dep" >&2
        exit 2
    fi
done
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"

print_test_header "negctl sandbox env isolation (#1644)"
setup_test_env "negctl-env-isolation"

# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh" 2>/dev/null
set +e   # acceptance-negctl's sibling libs may set -e; this file asserts on rc

if ! declare -F acceptance_spec_run >/dev/null 2>&1; then
    assert_fail "[SPEC-1] acceptance_spec_run must be defined" "not found after sourcing"
    cleanup_test_env; print_test_results; exit 1
fi

# A repository whose probe test records the environment it was handed.
_R="$(setup_git_temp_repo negctl-env-repo)"
zb_fixture_repo_tests "$_R"   # its test commands (ADR-078 §5)
mkdir -p "$_R/tests"
_PROBE="$_R/tests/probe-test.sh"
_SEEN="$TEST_TEMP_DIR/seen.env"
cat > "$_PROBE" <<PROBE
#!/usr/bin/env bash
# [DSPROB-1] the environment it was handed
env > "$_SEEN"
exit 0
PROBE
zb_repo_tests_load "$_R"

# Runner state as the pipeline would export it, plus one variable invented for
# this test — nothing in the implementation can know its name, so passing SPEC-2
# requires a scrub that generalizes rather than a list that enumerates.
export ZBUILD_RUN_ID="leak-probe-run-id"
export ZBUILD_A_VARIABLE_INVENTED_BY_THIS_TEST="leak-probe-generic"
export _TPL_STAGE_INVENTED_BY_THIS_TEST="leak-probe-tpl"

acceptance_spec_run "$_R" "$TEST_TEMP_DIR/probe.lines" "" 60 tests/probe-test.sh >/dev/null 2>&1

if [[ ! -s "$_SEEN" ]]; then
    assert_fail "[SPEC-1] the probe TESTFILE must have run" "no env captured at $_SEEN"
    cleanup_test_env; print_test_results; exit 1
fi

# ─── SPEC-1: the specific variable that caused #1644 ────────────────────────
if grep -q '^ZBUILD_RUN_ID=' "$_SEEN"; then
    assert_fail "[SPEC-1] ZBUILD_RUN_ID must not reach the TESTFILE" \
        "$(grep '^ZBUILD_RUN_ID=' "$_SEEN")"
else
    assert_pass "[SPEC-1] ZBUILD_RUN_ID does not reach the TESTFILE"
fi

# ─── SPEC-2: the general property — no runner state at all ─────────────────
# This is what distinguishes a scrub from a patch. The invented variables above
# cannot be in any enumerated list, so only a wildcard scrub passes here.
_leaked="$(grep -E '^(ZBUILD_|_TPL_)' "$_SEEN" | cut -d= -f1 | tr '\n' ' ')"
if [[ -z "$_leaked" ]]; then
    assert_pass "[SPEC-2] no ZBUILD_*/_TPL_* runner state reaches the TESTFILE"
else
    assert_fail "[SPEC-2] the sandbox must scrub ALL runner state, not a known list" \
        "leaked: $_leaked"
fi

# ─── SPEC-3[guard]: the sandbox is not over-scrubbed ───────────────────────
# A TESTFILE still needs a usable shell. Scrubbing PATH would make every test
# fail for the opposite reason — an invariant, so it holds at the merge-base too.
if grep -q '^PATH=' "$_SEEN"; then
    assert_pass "[SPEC-3] PATH still reaches the TESTFILE"
else
    assert_fail "[SPEC-3] PATH must survive the scrub" "no PATH in captured env"
fi
if grep -q '^HOME=' "$_SEEN"; then
    assert_pass "[SPEC-3] HOME still reaches the TESTFILE"
else
    assert_fail "[SPEC-3] HOME must survive the scrub" "no HOME in captured env"
fi

# ─── [#2108] the reachability runner takes the same scrub (closes #1782) ─────
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh" 2>/dev/null
set +e
_RR="$(setup_git_temp_repo negctl-env-reach)"
zb_fixture_repo_tests "$_RR"   # its test commands (ADR-078 §5)
_SEEN_R="$TEST_TEMP_DIR/seen-reach.env"
(
    cd "$_RR" || exit 1
    git checkout -q -b feature; mkdir -p tests
    printf '#!/usr/bin/env bash\nnew_feature() { return 0; }\n' > impl.sh
    cat > tests/probe-test.sh <<PROBE
#!/usr/bin/env bash
# [DSPROB-1] the environment it was handed
env > "$_SEEN_R"
[[ -f impl.sh ]]
PROBE
    git add -A; git commit -q -m "feat: impl + probe"
)
export ZBUILD_STAGE_TRY=1
_DR="$(zb_test_design "$TEST_TEMP_DIR/design-reach" $'DSPROB: proposed — the environment it was handed\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the environment it was handed\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"
export ZBUILD_RUN_ID="leak-probe-run-id"
acceptance_reachability_check "$_DR" "$_RR" >/dev/null 2>&1
_leaked_r="$(grep -E '^(ZBUILD_|_TPL_)' "$_SEEN_R" 2>/dev/null | cut -d= -f1 | tr '\n' ' ')"
if [[ -s "$_SEEN_R" && -z "$_leaked_r" ]]; then
    assert_pass "[#2108] no ZBUILD_*/_TPL_* runner state reaches a reachability TESTFILE"
else
    assert_fail "[#2108] reachability must scrub like negctl (#1782)" "leaked: ${_leaked_r:-<probe did not run>}"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
