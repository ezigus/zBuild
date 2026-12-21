#!/usr/bin/env bash
# Tests: ADR-069 (#922) — Level-2 baseline negative control: the exit codes and
# signals a run can end with (a timer, SIGKILL, SIGTERM ignored), and a SPEC's
# result from its tests' lines (ADR-078 §5). Split from acceptance-negctl-test.sh (ADR-065).
#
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

print_test_header "acceptance negctl — exit codes and signals (#922)"
setup_test_env "acceptance-negctl-signals"

GIT="$(command -v git)"

# _killrepo <name> <signal> — a repository whose run_some ends on <signal> sent
# to its own shell, before results; impl.sh is new on the branch.
_killrepo() {
    local r; r="$(setup_git_temp_repo "$1")"
    zb_fixture_repo_tests "$r"   # its test commands (ADR-078 §5)
    (
        cd "$r"
        sed -i.bak "s|^  run_some: .*|  run_some: bash -c 'kill -$2 \\\$\\\$' {files}|" .zbuild/config.yaml && mv .zbuild/config.yaml.bak "$TEST_TEMP_DIR/${1}.bak"
        "$GIT" commit -qam "a run that is killed"
        "$GIT" checkout -q -b feature
        mkdir -p tests
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
        printf '#!/usr/bin/env bash\n# [DSSPEC-1] killed run\nexit 0\n' > tests/k-test.sh
        "$GIT" add -A; "$GIT" commit -q -m "feat"
    ) >/dev/null 2>&1
    printf '%s' "$r"
}

# ── NC-O: [SPEC-1] a run killed by SIGKILL (137) is not measured ─────────────
# A run killed by SIGKILL after a -k kill-after sequence (or an OOM kill) is a
# run stopped before its end: interrupted (ADR-078 §5), never a result.
REPO_O="$(_killrepo negctl-repo-o KILL)"
zb_repo_tests_load "$REPO_O"
_rc_137=0; acceptance_spec_run "$REPO_O" "$TEST_TEMP_DIR/o.lines" "" 60 tests/k-test.sh || _rc_137=$?
assert_eq "[SPEC-1] a run killed by SIGKILL (137) is interrupted (rc 2), not a result" "2" "$_rc_137"
assert_contains "[SPEC-1] ...saying how it exited" "$ACC_RUN_PROBLEM" "exited 137"

# ── NC-P: [SPEC-2] a run whose test ignores SIGTERM is still stopped ──────────
# The loop traps SIGTERM (ignores it) and runs 30 sleep-1 iterations: with a
# 1 s bound the run is stopped, and the loop with it. (That the bound carries
# -k <grace> is NC-P2 here and S6 in timeout-cmd-sites-test.sh.)
# The guard must mirror what _acceptance_timeout_prefix actually resolves —
# gtimeout OR timeout.
if command -v gtimeout >/dev/null 2>&1 || command -v timeout >/dev/null 2>&1; then
    REPO_P="$(setup_git_temp_repo negctl-repo-p)"
    zb_fixture_repo_tests "$REPO_P"   # its test commands (ADR-078 §5)
    mkdir -p "$REPO_P/tests"
    cat > "$REPO_P/tests/trap-test.sh" <<'TEOF'
#!/usr/bin/env bash
# [DSSPEC-1] ignores SIGTERM
printf '%s' "$$" > .trap-test.pid
trap "" SIGTERM
for _i in {1..30}; do sleep 1 || true; done
TEOF
    zb_repo_tests_load "$REPO_P"
    _rc_spec2=0
    ZBUILD_NEGCTL_KILL_GRACE=1 acceptance_spec_run "$REPO_P" "$TEST_TEMP_DIR/p.lines" "" 1 tests/trap-test.sh 2>/dev/null || _rc_spec2=$?
    assert_eq "[SPEC-2] a run that ignores SIGTERM is stopped: interrupted (rc 2)" "2" "$_rc_spec2"
    # The run's process group is killed after it (zb_timeout_run): the test
    # that ignored SIGTERM is not left running.
    _tp="$(cat "$REPO_P/.trap-test.pid" 2>/dev/null || true)"
    assert_eq "[SPEC-2] ...and the test that ignored SIGTERM is not left running" "gone" \
        "$([[ -n "$_tp" ]] && ! kill -0 "$_tp" 2>/dev/null && echo gone || echo "running:${_tp:-no pid}")"
else
    assert_pass "[SPEC-2] skipped — neither gtimeout nor timeout available"
fi

# ── NC-P2: the kill grace is operator-tunable, not a hardcoded literal ────────
# _acceptance_timeout_prefix is the single place both acceptance gates build
# their bound, so assert the built argv directly — no process needs to be run.
ZBUILD_NEGCTL_KILL_GRACE=7 _acceptance_timeout_prefix 33
_TOUT_JOINED="${_ACCEPTANCE_TOUT[*]}"
if [[ "${_ACCEPTANCE_TIMEOUT_KILL_OK:-}" == "yes" ]]; then
    assert_eq "NC-P2: ZBUILD_NEGCTL_KILL_GRACE feeds -k in the built bound" \
        "-k 7 33" "${_TOUT_JOINED#* }"
else
    assert_pass "NC-P2: skipped — host timeout does not support -k"
fi

# ── NC-P3: a `timeout` without -k support degrades instead of failing every run
# A timeout binary lacking -k exits 125 on the unknown flag. 125 is not a
# timeout rc, so every bounded run would fall through to the ordinary control
# comparison and be reported as tautology/not_passing_at_head — silently
# condemning correct changes. The probe must catch that and drop back to the
# plain TERM-only bound.
_FAKE_BIN="$TEST_TEMP_DIR/fakebin"
mkdir -p "$_FAKE_BIN"
# Shadow BOTH names: the helper resolves gtimeout first, so stubbing only
# `timeout` would leave a coreutils host running the real gtimeout.
cat > "$_FAKE_BIN/gtimeout" <<'FEOF'
#!/usr/bin/env bash
[[ "$1" == "-k" ]] && { echo "timeout: invalid option -- 'k'" >&2; exit 125; }
exit 0
FEOF
chmod +x "$_FAKE_BIN/gtimeout"
cp "$_FAKE_BIN/gtimeout" "$_FAKE_BIN/timeout"
(
    PATH="$_FAKE_BIN:$PATH"
    unset _ACCEPTANCE_TIMEOUT_KILL_OK
    _acceptance_timeout_prefix 33
    # Only the flags matter here; the binary name varies by host.
    _joined="${_ACCEPTANCE_TOUT[*]}"
    printf '%s\n' "${_joined#* }" > "$TEST_TEMP_DIR/nok.out"
)
assert_eq "NC-P3: timeout without -k support → TERM-only bound, no -k in argv" \
    "33" "$(cat "$TEST_TEMP_DIR/nok.out")"

# ── NC-Q: [SPEC-4] a run killed by SIGKILL → NEGCTL ERROR interrupted, not
# not_passing_at_head (end-to-end through acceptance_negctl_check) ─────────────
DM_Q="$TEST_TEMP_DIR/designs/negctl-repo-q/design-output.json"
_design_at "$DM_Q" $'DSSPEC: proposed — killed run\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: killed run\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT_Q="$(acceptance_negctl_check "$DM_Q" "$REPO_O")"; set -e
assert_eq "[SPEC-4] a run killed by SIGKILL → NEGCTL ERROR interrupted:DSSPEC-1 (not not_passing_at_head)" \
    "NEGCTL ERROR interrupted:DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT_Q")"
assert_eq "[SPEC-4] it does not emit not_passing_at_head" \
    "" "$(grep 'not_passing_at_head' <<<"$OUT_Q")"

# ── NC-R: [SPEC-2] run-tests.sh also wires -k for SIGKILL escalation ─────────
# The same SIGTERM-ignoring defect can hang run-tests.sh per-file timeouts.
# Structural: scripts/run-tests.sh builds _rt_tout through the shared helper
# with its kill grace, which is what adds -k (#1752).
# In the reachability worktree, REPO_ROOT → worktree; run-tests.sh at baseline
# has no -k → grep returns 0 ≠ 1 → test flips → reachability gate passes.
# (Behavioural proof of the same wiring lives in run-tests-timeout-report-test.sh.)
assert_eq "[SPEC-2] run-tests.sh _rt_tout wires -k for SIGKILL escalation" "1" \
    "$(grep -cF '_acceptance_timeout_prefix "$_RT_FILE_TIMEOUT" "$_RT_KILL_GRACE"' "$REPO_ROOT/scripts/run-tests.sh")"

# ── NC-S…NC-U retired with [guard] (#2304, ADR-069).

# ── NC-V: [SPEC-3] a SPEC's result is its tests' lines, whatever the runner ──
# #1691/#1740: a SPEC is judged by its own tests, never by a line that only
# mentions its tag. No check reads ✓/✗ any more (ADR-078 §5): the result lines
# are the one form, for every runner.
LV="$TEST_TEMP_DIR/v.lines"
printf 'passed\ttests/a\t[SPEC-2] a held\nfailed\ttests/a\t[SPEC-2] b broke\n' > "$LV"
acceptance_spec_result_v LV_BOTH "$LV" SPEC-2
printf 'passed\ttests/a\t[SPEC-1] another SPEC\n' > "$LV"
acceptance_spec_result_v LV_NONE "$LV" SPEC-2
assert_eq "[SPEC-3] NC-V: a failed test outranks a passed one for the same SPEC → failed" "failed" "$LV_BOTH"
assert_eq "[SPEC-3] NC-V: no test of its own → untested, not a pass" "untested" "$LV_NONE"

cleanup_test_env
print_test_results  # exits with $FAIL
