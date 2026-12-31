#!/usr/bin/env bash
# Tests: ADR-069 (#922) — Level-2 baseline negative-control.
# Builds a temp git repo whose default branch (main) is the baseline (no impl)
# and whose HEAD (feature) adds the implementation + [SPEC-n]-tagged tests, then
# asserts acceptance_negctl_check distinguishes load-bearing from tautological.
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

print_test_header "acceptance negctl — Level-2 baseline negative control (#922)"
setup_test_env "acceptance-negctl"

GIT="$(command -v git)"
REPO="$(setup_git_temp_repo negctl-repo)"   # main @ seed (baseline state)
zb_fixture_repo_tests "$REPO"   # its test commands (ADR-078 §5)

# ── Build the feature HEAD: impl + 4 tagged tests ─────────────────────────────
(
    cd "$REPO"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    # implementation present only at HEAD
    printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh

    # SPEC-1 — load-bearing: requires impl.sh (absent at baseline → fails there)
    cat > tests/nc-a-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-1] feature is implemented
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
# shellcheck disable=SC1090
source "$impl"; my_feature
EOF

    # SPEC-2 — tautological: passes regardless of impl
    cat > tests/nc-b-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-2] something is fine
exit 0
EOF

    # SPEC-3 — broken stub: fails at baseline AND head (never passes)
    cat > tests/nc-c-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-3] not yet implemented
exit 1
EOF

    # SPEC-4 — #844-class tautology: reads an uninitialized assoc-array key and
    # compares to its own default; true at baseline AND head (inert).
    cat > tests/nc-d-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-4] cross-run state persists
declare -A _CYCLE_TIMEOUT_RUN_CROSS=()
val="${_CYCLE_TIMEOUT_RUN_CROSS[build-test/build]:-0}"
[[ "$val" == "0" ]] && exit 0 || exit 1
EOF

    chmod +x tests/*.sh impl.sh
    "$GIT" add -A
    "$GIT" commit -q -m "feat: impl + tagged tests"
)

# design.md naming the 4 SPECs (their tests are found by tag, #2508)
DM="$TEST_TEMP_DIR/designs/${REPO##*/}/design-output.json"
_design_at "$DM" $'DSSPEC: proposed — feature is implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature is implemented\n\nDSSPEC: proposed — something is fine\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: something is fine\n\nDSSPEC: proposed — not yet implemented\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: not yet implemented\n\nDSSPEC: proposed — cross-run state persists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: cross-run state persists\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

set +e
OUT="$(acceptance_negctl_check "$DM" "$REPO")"; RC=$?
set -e

# ── Assertions ────────────────────────────────────────────────────────────────
assert_eq "NC-A: load-bearing SPEC-1 → PASS" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT")"
assert_eq "NC-B: tautological SPEC-2 → FAIL tautology" \
    "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'SPEC-2' <<<"$OUT")"
assert_eq "NC-C: broken stub SPEC-3 → FAIL not_passing_at_head" \
    "NEGCTL FAIL DSSPEC-3 not_passing_at_head" "$(grep 'SPEC-3' <<<"$OUT")"
assert_eq "NC-D: #844-class tautology SPEC-4 → FAIL tautology" \
    "NEGCTL FAIL DSSPEC-4 tautology" "$(grep 'SPEC-4' <<<"$OUT")"
assert_eq "overall rc=1 (≥1 spec failed the control)" "1" "$RC"

# ── NC-E: no_impl_delta when merge-base == HEAD (commit on main, no branch) ────
REPO2="$(setup_git_temp_repo negctl-repo2)"
zb_fixture_repo_tests "$REPO2"   # its test commands (ADR-078 §5)
(
    cd "$REPO2"
    mkdir -p tests
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] x\nexit 0\n' > tests/x-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "on main"
)
DM2="$TEST_TEMP_DIR/designs/${REPO2##*/}/design-output.json"
_design_at "$DM2" $'DSSPEC: proposed — x\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: x\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT2="$(acceptance_negctl_check "$DM2" "$REPO2")"; RC2=$?; set -e
assert_eq "[SPEC-2] NC-E: merge-base==HEAD → per-SPEC SKIP no_impl_delta" \
    "NEGCTL SKIP DSSPEC-1 no_impl_delta" "$(grep 'SPEC-1' <<<"$OUT2")"
assert_eq "[SPEC-2] NC-E: skip is not a failure (rc=0)" "0" "$RC2"

# ── NC-F…NC-F7 retired with [guard] (#2304, ADR-069). A done or no-code
# requirement is not run at all: tests/unit/acceptance-negctl-status-test.sh.

# ── NC-G: a test that outlives ZBUILD_NEGCTL_TIMEOUT → INFRA, not a violation ──
# (ADR-069 #1188) A timeout on either run is a run stopped before its end:
# interrupted (ADR-078 §5), NEVER not_passing_at_head — and it must not
# spuriously satisfy the control.
if command -v timeout >/dev/null 2>&1; then
    REPO4="$(setup_git_temp_repo negctl-repo4)"
    zb_fixture_repo_tests "$REPO4"   # its test commands (ADR-078 §5)
    (
        cd "$REPO4"
        "$GIT" checkout -q -b feature
        mkdir -p tests
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
        # A tagged test that hangs, saying so; its limit (`acceptance`) is fired.
        printf '#!/usr/bin/env bash\n# [DSSPEC-1] slow feature\n: > %q\nexec sleep 600\n' "$TEST_TEMP_DIR/nc-hung" > tests/slow-test.sh
        chmod +x tests/slow-test.sh impl.sh
        "$GIT" add -A; "$GIT" commit -q -m "feat: slow tagged test"
    )
    DM4="$TEST_TEMP_DIR/designs/${REPO4##*/}/design-output.json"
    _design_at "$DM4" $'DSSPEC: proposed — slow feature\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: slow feature\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
    # Base, then head: each run's limit is fired once its test hangs.
    _nc4() { ZBUILD_NEGCTL_TIMEOUT=600 acceptance_negctl_check "$DM4" "$REPO4" > "$TEST_TEMP_DIR/nc4.out"; }
    set +e
    zb_test_run_firing "$TEST_TEMP_DIR/nc-hung" acceptance,acceptance _nc4; RC4=$?
    set -e
    OUT4="$(cat "$TEST_TEMP_DIR/nc4.out")"
    assert_eq "NC-G: timeout → NEGCTL ERROR interrupted:DSSPEC-1 (infra, not not_passing_at_head)" \
        "NEGCTL ERROR interrupted:DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT4")"
    assert_eq "NC-G: timeout is not classified not_passing_at_head" \
        "" "$(grep 'not_passing_at_head' <<<"$OUT4")"
    assert_eq "NC-G: timeout yields overall rc=1 (gate records it)" "1" "$RC4"

    # ── NC-H: with ZBUILD_NEGCTL_ARTIFACT_DIR set, a diagnostic log is captured ──
    LOGDIR="$TEST_TEMP_DIR/negctl-logs"
    _nc5() { ZBUILD_NEGCTL_TIMEOUT=600 ZBUILD_NEGCTL_ARTIFACT_DIR="$LOGDIR" acceptance_negctl_check "$DM4" "$REPO4" >/dev/null 2>&1; }
    set +e
    zb_test_run_firing "$TEST_TEMP_DIR/nc-hung" acceptance,acceptance _nc5; RC5=$?
    set -e
    assert_eq "NC-H: the run ends on its fired limits (not the test's bound 124, nor a missed fire 125)" "1" "$RC5"
    [[ -f "$LOGDIR/negctl/negctl-base.log" && -f "$LOGDIR/negctl/negctl-head.log" ]] \
        && assert_pass "NC-H: negctl-base.log and negctl-head.log written for diagnosis" \
        || assert_fail "NC-H: expected negctl-base.log and negctl-head.log" "missing"
else
    assert_pass "NC-G: skipped (no 'timeout' binary available)"
fi

# ── NC-I: a non-bash runner (python3) — the repository's run_some (ADR-078 §5) ─
# [SPEC-1] load-bearing python3 spec → NEGCTL PASS with python3 runner
# [SPEC-2] tautological python3 spec → NEGCTL FAIL tautology (not not_passing_at_head)
if command -v python3 >/dev/null 2>&1; then
    REPO5="$(setup_git_temp_repo negctl-repo5)"
    zb_fixture_repo_tests "$REPO5"   # its test commands (ADR-078 §5)
    (
        cd "$REPO5"
        "$GIT" checkout -q -b feature
        mkdir -p tests
        # implementation present only at HEAD (python-flavor fixture)
        printf '#!/usr/bin/env bash\nmy_py_feature() { return 0; }\n' > impl_py.sh

        # SPEC-1 fixture — load-bearing: checks impl_py.sh exists; Python syntax
        # fails under bash so the old hardcoded-bash runner can't execute it.
        cat > tests/py-lb-test.py <<'PYEOF'
#!/usr/bin/env python3
# [DSSPEC-1] load-bearing python spec
import os, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.exit(0 if os.path.exists(os.path.join(root, 'impl_py.sh')) else 1)
PYEOF

        # SPEC-2 fixture — tautological: always exits 0; Python syntax fails under bash.
        cat > tests/py-taut-test.py <<'PYEOF'
#!/usr/bin/env python3
# [DSSPEC-2] tautological python spec
import sys
sys.exit(0)
PYEOF

        chmod +x tests/py-lb-test.py tests/py-taut-test.py impl_py.sh
        "$GIT" add -A
        "$GIT" commit -q -m "feat: python testfile fixtures"
    )

    DM5="$TEST_TEMP_DIR/designs/${REPO5##*/}/design-output.json"
    _design_at "$DM5" $'DSSPEC: proposed — load-bearing python spec\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: load-bearing python spec\n\nDSSPEC: proposed — tautological python spec\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: tautological python spec\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

    set +e
    OUT5="$(acceptance_negctl_check "$DM5" "$REPO5")"
    RC5=$?
    set -e

    assert_eq "[SPEC-1] non-bash runner: load-bearing py spec → NEGCTL PASS DSSPEC-1" \
        "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT5")"
    assert_eq "[SPEC-2] non-bash runner: tautological py spec → NEGCTL FAIL DSSPEC-2 tautology" \
        "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'SPEC-2' <<<"$OUT5")"
else
    assert_pass "[SPEC-1] skipped — python3 not available in this environment"
    assert_pass "[SPEC-2] skipped — python3 not available in this environment"
fi

# (NC-J — a runner template's {files} — went with the template: the
#  repository's run_some takes its files as words, never shell text, RT3 in
#  tests/unit/repo-tests-config-test.sh, ADR-078 §1.)

# ── NC-K: [SPEC-1][SPEC-2] test-only diff → NEGCTL SKIP no_prod_delta ────────────
# The feature branch adds only a file under tests/ (no production code). At
# baseline (before the fix), negctl would spin up a worktree and emit
# NEGCTL FAIL tautology; with the fix it emits NEGCTL SKIP no_prod_delta, rc=0.
REPO_K="$(setup_git_temp_repo negctl-repo-k)"
zb_fixture_repo_tests "$REPO_K"   # its test commands (ADR-078 §5)
(
    cd "$REPO_K"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    # Only a test file in the diff — no production code changed.
    cat > tests/nc-k-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-1] test-only change
exit 0
EOF
    chmod +x tests/nc-k-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: test-only change"
)
DM_K="$TEST_TEMP_DIR/designs/${REPO_K##*/}/design-output.json"
_design_at "$DM_K" $'DSSPEC: proposed — test-only change\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: test-only change\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT_K="$(acceptance_negctl_check "$DM_K" "$REPO_K")"; RC_K=$?; set -e
assert_eq "[SPEC-3] test-only diff → NEGCTL SKIP DSSPEC-1 no_prod_delta" \
    "NEGCTL SKIP DSSPEC-1 no_prod_delta" "$(grep 'SPEC-1' <<<"$OUT_K")"
assert_eq "[SPEC-3] test-only diff skip yields rc=0" "0" "$RC_K"

# ── NC-K2: [SPEC-3] multi-SPEC test-only diff → one SKIP line per declared SPEC ──
REPO_K2="$(setup_git_temp_repo negctl-repo-k2)"
zb_fixture_repo_tests "$REPO_K2"   # its test commands (ADR-078 §5)
(
    cd "$REPO_K2"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    cat > tests/nc-k2a-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-1] test-only spec one
exit 0
EOF
    cat > tests/nc-k2b-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-2] test-only spec two
exit 0
EOF
    chmod +x tests/nc-k2a-test.sh tests/nc-k2b-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: test-only two-SPEC change"
)
DM_K2="$TEST_TEMP_DIR/designs/${REPO_K2##*/}/design-output.json"
_design_at "$DM_K2" $'DSSPEC: proposed — test-only spec one\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: test-only spec one\n\nDSSPEC: proposed — test-only spec two\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: test-only spec two\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT_K2="$(acceptance_negctl_check "$DM_K2" "$REPO_K2")"; RC_K2=$?; set -e
# `grep -c` prints 0 AND exits 1 on no-match, so `|| echo 0` would emit "0\n0"
# and make the mismatch message unreadable on the failure this asserts.
assert_eq "[SPEC-3] NC-K2: two-SPEC no_prod_delta → exactly two SKIP lines" \
    "2" "$(grep -c 'NEGCTL SKIP' <<<"$OUT_K2" || true)"
assert_eq "[SPEC-3] NC-K2: SPEC-1 SKIP line present" \
    "NEGCTL SKIP DSSPEC-1 no_prod_delta" "$(grep 'SPEC-1' <<<"$OUT_K2")"
assert_eq "[SPEC-3] NC-K2: SPEC-2 SKIP line present" \
    "NEGCTL SKIP DSSPEC-2 no_prod_delta" "$(grep 'SPEC-2' <<<"$OUT_K2")"
assert_eq "[SPEC-3] NC-K2: rc=0 (no_prod_delta is not a failure)" "0" "$RC_K2"

# ── NC-K3: [SPEC-2] unreadable SPEC roster still emits a whole-run SKIP line ─────
# Per-SPEC emission must not be able to turn "we verified nothing, and here is
# the roster" into silence — an empty section reads identically to the check
# never having run. With no design.md the roster is unavailable, so the
# pre-#1715 bare line is the required fallback, not zero lines.
REPO_K3="$(setup_git_temp_repo negctl-repo-k3)"
zb_fixture_repo_tests "$REPO_K3"   # its test commands (ADR-078 §5)
set +e
OUT_K3="$(acceptance_negctl_check "$REPO_K3/nonexistent-design.md" "$REPO_K3")"; RC_K3=$?
set -e
assert_eq "[SPEC-2] NC-K3: unreadable roster → bare no_impl_delta fallback line" \
    "NEGCTL SKIP no_impl_delta" "$OUT_K3"
assert_eq "[SPEC-2] NC-K3: fallback is not a failure (rc=0)" "0" "$RC_K3"

# ── NC-L: [SPEC-3] mixed diff (test + prod file) → full negctl runs, no skip ─────
# When at least one changed path is outside tests/, no_prod_delta must NOT fire.
REPO_L="$(setup_git_temp_repo negctl-repo-l)"
zb_fixture_repo_tests "$REPO_L"   # its test commands (ADR-078 §5)
(
    cd "$REPO_L"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    # production file present only at HEAD (load-bearing)
    printf '#!/usr/bin/env bash\nmy_l_feature() { return 0; }\n' > impl_l.sh
    cat > tests/nc-l-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-1] load-bearing: impl_l.sh must exist
impl="$(cd "$(dirname "$0")/.." && pwd)/impl_l.sh"
[[ -f "$impl" ]] || exit 1
# shellcheck disable=SC1090
source "$impl"; my_l_feature
EOF
    chmod +x tests/nc-l-test.sh impl_l.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: impl + test (mixed diff)"
)
DM_L="$TEST_TEMP_DIR/designs/${REPO_L##*/}/design-output.json"
_design_at "$DM_L" $'DSSPEC: proposed — load-bearing test for impl_l\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: load-bearing test for impl_l\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT_L="$(acceptance_negctl_check "$DM_L" "$REPO_L")"; RC_L=$?; set -e
assert_eq "[SPEC-3] mixed diff does NOT emit no_prod_delta skip" \
    "" "$(grep 'no_prod_delta' <<<"$OUT_L")"
assert_eq "[SPEC-3] mixed diff runs full negctl → NEGCTL PASS DSSPEC-1" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT_L")"

# ── NC-M: [SPEC-1][SPEC-2] a SPEC's candidates are the files holding its tag ─────
# #2508 (ADR-069 §3): design names no files; negctl runs, for each SPEC, only
# the test-folder files that hold its tag (#1480: never a sibling's). SPEC-1's
# tag is in a load-bearing file; SPEC-2's only in a tautological one. SPEC-2
# must NOT be able to "ride" SPEC-1's passing control.
REPO_M="$(setup_git_temp_repo negctl-repo-m)"
zb_fixture_repo_tests "$REPO_M"   # its test commands (ADR-078 §5)
(
    cd "$REPO_M"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf '#!/usr/bin/env bash\nmy_m_feature() { return 0; }\n' > impl_m.sh

    # SPEC-1's file: load-bearing — fails at baseline (impl_m.sh absent),
    # passes at HEAD. It holds SPEC-1's tag only; were negctl to run every
    # test file for every SPEC, SPEC-2 would see this file flip and wrongly
    # report PASS SPEC-2.
    cat > tests/nc-m-lb-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-1] per-SPEC load-bearing
impl="$(cd "$(dirname "$0")/.." && pwd)/impl_m.sh"
[[ -f "$impl" ]] || exit 1
# shellcheck disable=SC1090
source "$impl"; my_m_feature
EOF

    # SPEC-2 file: tautological — always exits 0 regardless of impl_m.sh
    cat > tests/nc-m-taut-test.sh <<'EOF'
#!/usr/bin/env bash
# [DSSPEC-2] per-SPEC tautological
exit 0
EOF

    chmod +x tests/nc-m-lb-test.sh tests/nc-m-taut-test.sh impl_m.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: per-SPEC negctl fixture"
)
DM_M="$TEST_TEMP_DIR/designs/${REPO_M##*/}/design-output.json"
_design_at "$DM_M" $'DSSPEC: proposed — per-SPEC load-bearing\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: per-SPEC load-bearing\n\nDSSPEC: proposed — per-SPEC tautological\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: per-SPEC tautological\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

set +e; OUT_M="$(acceptance_negctl_check "$DM_M" "$REPO_M")"; RC_M=$?; set -e
assert_eq "[SPEC-1] NC-M: the load-bearing file holding SPEC-1's tag → NEGCTL PASS DSSPEC-1" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT_M")"
assert_eq "[SPEC-2] NC-M: the tautological file holding SPEC-2's tag → NEGCTL FAIL DSSPEC-2 tautology" \
    "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'SPEC-2' <<<"$OUT_M")"
# SPEC-2 must NOT ride SPEC-1's passing control (sibling isolation)
assert_eq "[SPEC-2] NC-M: SPEC-2 does not emit PASS via a sibling's file" \
    "0" "$(grep -c 'NEGCTL PASS DSSPEC-2' <<<"$OUT_M" || true)"

# ── NC-N: #1567 — the run scrubs inherited ZBUILD_STAGE_IO_* render steering ─
# The pipeline sets ZBUILD_STAGE_IO_SEQ_LABEL ("5.1.1") / ZBUILD_STAGE_IO_PERSONA
# on the acceptance-gate stage. If they leak into the sandbox, a bound TESTFILE
# that asserts a fresh banner (seq=1) fails at HEAD for the wrong reason —
# a false not_passing_at_head. The probe passes (rc 0) only when the sandbox
# has scrubbed the whole family; if the scrub regressed, rc becomes 1 here.
REPO_N="$(setup_git_temp_repo negctl-repo-n)"
zb_fixture_repo_tests "$REPO_N"   # its test commands (ADR-078 §5)
mkdir -p "$REPO_N/tests"; probe_n="$REPO_N/tests/sio-scrub-probe-test.sh"
cat > "$probe_n" <<'PROBE'
#!/usr/bin/env bash
# [DSSPEC-1] no ZBUILD_STAGE_IO_* reaches the test
leaked=0
for _v in "${!ZBUILD_STAGE_IO_@}"; do leaked=1; done
[[ "$leaked" -eq 0 ]]
PROBE
chmod +x "$probe_n"
export ZBUILD_STAGE_IO_SEQ_LABEL="5.1.1" ZBUILD_STAGE_IO_PERSONA="product-owner" ZBUILD_STAGE_IO_FD=3
zb_repo_tests_load "$REPO_N"
acceptance_spec_run "$REPO_N" "$TEST_TEMP_DIR/nc-n.lines" "" 60 tests/sio-scrub-probe-test.sh || true
unset ZBUILD_STAGE_IO_SEQ_LABEL ZBUILD_STAGE_IO_PERSONA ZBUILD_STAGE_IO_FD
acceptance_spec_result_v RES_N "$TEST_TEMP_DIR/nc-n.lines" DSSPEC-1
assert_eq "NC-N: the run scrubs inherited ZBUILD_STAGE_IO_* (probe sees none → passed)" \
    "passed" "$RES_N"

# (NC-O … NC-V — the exit codes and signals a TESTFILE can end with — are in
#  acceptance-negctl-signals-test.sh, split to keep each file under 500 lines, ADR-065.)

cleanup_test_env
print_test_results  # exits with $FAIL
