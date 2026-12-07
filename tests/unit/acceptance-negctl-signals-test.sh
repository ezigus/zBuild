#!/usr/bin/env bash
# Tests: ADR-036 (#922) — Level-2 baseline negative control: the exit codes and
# signals a TESTFILE can end with (a timer, SIGKILL, SIGTERM ignored), and the
# log scan's runner gate. Split from acceptance-negctl-test.sh (ADR-076).
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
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

# ── NC-O: [SPEC-1] rc=137 (SIGKILL) is classified as an infra timeout ────────
# Before this change, _negctl_is_timeout_rc did not recognise rc=137. A process
# killed by SIGKILL after a -k kill-after sequence (or an OOM kill) would have
# been misclassified as not_passing_at_head instead of an infrastructure timeout.
# The probe a negctl run makes before it reads an exit code: whether this
# host's timeout takes -k (timeout-cmd.sh).
_acceptance_timeout_prefix 1
set +e; _negctl_is_timeout_rc 137; _rc_137=$?; set -e
assert_eq "[SPEC-1] _negctl_is_timeout_rc 137 → true (SIGKILL = infra timeout)" \
    "0" "$_rc_137"

# ── NC-P: [SPEC-2] _negctl_run SIGTERM-ignoring TESTFILE is escalated to SIGKILL
# The loop traps SIGTERM (ignores it) and runs 30 sleep-1 iterations.
# At HEAD  (-k 1, timeout 1): SIGTERM at 1s ignored; SIGKILL at 2s → rc=137.
# At baseline (no -k, timeout 1): SIGTERM ignored; bash loops to completion (≈30s)
# and exits 0 — assertion "137" vs "0" fails at baseline, proves the wiring.
# The guard must mirror what _acceptance_timeout_prefix actually resolves —
# gtimeout OR timeout. Checking only `timeout` would silently drop this coverage
# on a macOS coreutils host, which is exactly where the bound is exercised.
if command -v gtimeout >/dev/null 2>&1 || command -v timeout >/dev/null 2>&1; then
    _trap_sh="$TEST_TEMP_DIR/trap-sigterm-loop.sh"
    cat > "$_trap_sh" <<'TEOF'
#!/usr/bin/env bash
trap "" SIGTERM
for _i in {1..30}; do sleep 1 || true; done
TEOF
    chmod +x "$_trap_sh"
    _rc_spec2=0
    ZBUILD_NEGCTL_TIMEOUT=1 ZBUILD_NEGCTL_KILL_GRACE=1 \
        _negctl_run "$_trap_sh" "$TEST_TEMP_DIR" 2>/dev/null || _rc_spec2=$?
    assert_eq "[SPEC-2] _negctl_run SIGTERM-ignoring TESTFILE escalated to SIGKILL (rc=137)" \
        "137" "$_rc_spec2"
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

# ── NC-Q: [SPEC-4] a TESTFILE that exits rc=137 → NEGCTL ERROR timeout, not
# not_passing_at_head (end-to-end through acceptance_negctl_check) ─────────────
# Simulates a process killed by SIGKILL (-k kill-after or OOM).
# At baseline (137 unrecognised): rc_base=137 unrecognised → not_passing_at_head.
# At HEAD   (137 in classifier): both runs classified as timeout → ERROR timeout.
REPO_Q="$(setup_git_temp_repo negctl-repo-q)"
(
    cd "$REPO_Q"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] sigkill-rc fixture\nexit 137\n' > tests/sigkill-test.sh
    chmod +x tests/sigkill-test.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: rc=137 fixture"
)
DM_Q="$TEST_TEMP_DIR/designs/${REPO_Q##*/}/design-records.json"
_design_at "$DM_Q" $'DSSPEC: proposed — sigkill-rc fixture\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: sigkill-rc fixture\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT_Q="$(acceptance_negctl_check "$DM_Q" "$REPO_Q")"; RC_Q=$?; set -e
assert_eq "[SPEC-4] rc=137 TESTFILE → NEGCTL ERROR timeout:DSSPEC-1 (not not_passing_at_head)" \
    "NEGCTL ERROR timeout:DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT_Q")"
assert_eq "[SPEC-4] rc=137 TESTFILE does not emit not_passing_at_head" \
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

# ── NC-S…NC-U retired with [guard] (#2304, ADR-069): they tested how the guard
# arm attributed a shared file's failure. Per-SPEC attribution for code SPECs is
# the #1969 scan, exercised through _negctl_spec_log_check below.

# ── NC-V: [SPEC-3] the log scan is gated on the default bash runner ──────────────
# #1691 rejected assertion parsing because ZBUILD_ACCEPTANCE_RUN_CMD (#1478) can
# point negctl at pytest/jest/cargo, which emit nothing like ✓/✗. #1740 accepted
# the mechanism only if gated on the default runner. Under a custom runner a
# SPEC keeps the file-rc verdict.
LOGDIR_V="$(mktemp -d)"
printf '  \xe2\x9c\x93 [SPEC-2] held\n' > "$LOGDIR_V/cap.log"
set +e
_negctl_spec_log_check "$LOGDIR_V/cap.log" "SPEC-2"; LV_DEFAULT=$?
ZBUILD_ACCEPTANCE_RUN_CMD="pytest {files}" \
    _negctl_spec_log_check "$LOGDIR_V/cap.log" "SPEC-2"; LV_CUSTOM=$?
# A tag that appears only in a comment/header carries no ✓ or ✗ — not evidence
# that it held, so it must stay inconclusive rather than clear the rc.
printf '# [DSSPEC-2] this is a comment, not an assertion result\n' > "$LOGDIR_V/bare.log"
_negctl_spec_log_check "$LOGDIR_V/bare.log" "SPEC-2"; LV_BARE=$?
# Both markers present for the same SPEC → ✗ wins.
printf '  \xe2\x9c\x93 [SPEC-2] a held\n  \xe2\x9c\x97 [SPEC-2] b broke\n' > "$LOGDIR_V/both.log"
_negctl_spec_log_check "$LOGDIR_V/both.log" "SPEC-2"; LV_BOTH=$?
set -e
assert_eq "[SPEC-3] NC-V: default bash runner → ✓-marked tag reads as 'held' (1)" "1" "$LV_DEFAULT"
assert_eq "[SPEC-3] NC-V: custom ZBUILD_ACCEPTANCE_RUN_CMD → inconclusive (2), file rc governs" "2" "$LV_CUSTOM"
assert_eq "[SPEC-3] NC-V: tag present but unmarked → inconclusive (2), not a pass" "2" "$LV_BARE"
assert_eq "[SPEC-3] NC-V: ✗ outranks ✓ for the same SPEC → failed (0)" "0" "$LV_BOTH"
rm -rf "$LOGDIR_V"

cleanup_test_env
print_test_results  # exits with $FAIL
