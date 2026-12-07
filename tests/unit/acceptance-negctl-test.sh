#!/usr/bin/env bash
# Tests: ADR-036 (#922) — Level-2 baseline negative-control.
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
DM="$TEST_TEMP_DIR/designs/${REPO##*/}/design-records.json"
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
(
    cd "$REPO2"
    mkdir -p tests
    printf '#!/usr/bin/env bash\n# [DSSPEC-1] x\nexit 0\n' > tests/x-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "on main"
)
DM2="$TEST_TEMP_DIR/designs/${REPO2##*/}/design-records.json"
_design_at "$DM2" $'DSSPEC: proposed — x\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: x\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT2="$(acceptance_negctl_check "$DM2" "$REPO2")"; RC2=$?; set -e
assert_eq "[SPEC-2] NC-E: merge-base==HEAD → per-SPEC SKIP no_impl_delta" \
    "NEGCTL SKIP DSSPEC-1 no_impl_delta" "$(grep 'SPEC-1' <<<"$OUT2")"
assert_eq "[SPEC-2] NC-E: skip is not a failure (rc=0)" "0" "$RC2"

# ── NC-F…NC-F7 retired with [guard] (#2304, ADR-069). A done or no-code
# requirement is not run at all: tests/unit/acceptance-negctl-status-test.sh.

# ── NC-G: a test that outlives ZBUILD_NEGCTL_TIMEOUT → INFRA, not a violation ──
# (ADR-036 #1188) A timeout on either run must classify as negctl_error:timeout,
# NEVER as not_passing_at_head — and it must not spuriously satisfy the control.
if command -v timeout >/dev/null 2>&1; then
    REPO4="$(setup_git_temp_repo negctl-repo4)"
    (
        cd "$REPO4"
        "$GIT" checkout -q -b feature
        mkdir -p tests
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
        # A tagged test that sleeps well past a tiny timeout.
        printf '#!/usr/bin/env bash\n# [DSSPEC-1] slow feature\nsleep 30\n' > tests/slow-test.sh
        chmod +x tests/slow-test.sh impl.sh
        "$GIT" add -A; "$GIT" commit -q -m "feat: slow tagged test"
    )
    DM4="$TEST_TEMP_DIR/designs/${REPO4##*/}/design-records.json"
    _design_at "$DM4" $'DSSPEC: proposed — slow feature\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: slow feature\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
    set +e
    OUT4="$(ZBUILD_NEGCTL_TIMEOUT=1 acceptance_negctl_check "$DM4" "$REPO4")"; RC4=$?
    set -e
    assert_eq "NC-G: timeout → NEGCTL ERROR timeout:DSSPEC-1 (infra, not not_passing_at_head)" \
        "NEGCTL ERROR timeout:DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT4")"
    assert_eq "NC-G: timeout is not classified not_passing_at_head" \
        "" "$(grep 'not_passing_at_head' <<<"$OUT4")"
    assert_eq "NC-G: timeout yields overall rc=1 (gate records it)" "1" "$RC4"

    # ── NC-H: with ZBUILD_NEGCTL_ARTIFACT_DIR set, a diagnostic log is captured ──
    LOGDIR="$TEST_TEMP_DIR/negctl-logs"
    set +e
    ZBUILD_NEGCTL_TIMEOUT=1 ZBUILD_NEGCTL_ARTIFACT_DIR="$LOGDIR" \
        acceptance_negctl_check "$DM4" "$REPO4" >/dev/null 2>&1
    set -e
    [[ -f "$LOGDIR/negctl/negctl-DSSPEC-1.log" ]] \
        && assert_pass "NC-H: negctl-DSSPEC-1.log artifact written for diagnosis" \
        || assert_fail "NC-H: expected negctl-DSSPEC-1.log artifact" "missing"
else
    assert_pass "NC-G: skipped (no 'timeout' binary available)"
fi

# ── NC-I: ZBUILD_ACCEPTANCE_RUN_CMD seam — non-bash runner (python3) ──────────
# [SPEC-1] load-bearing python3 spec → NEGCTL PASS with python3 runner
# [SPEC-2] tautological python3 spec → NEGCTL FAIL tautology (not not_passing_at_head)
if command -v python3 >/dev/null 2>&1; then
    REPO5="$(setup_git_temp_repo negctl-repo5)"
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

    DM5="$TEST_TEMP_DIR/designs/${REPO5##*/}/design-records.json"
    _design_at "$DM5" $'DSSPEC: proposed — load-bearing python spec\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: load-bearing python spec\n\nDSSPEC: proposed — tautological python spec\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: tautological python spec\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

    set +e
    OUT5="$(ZBUILD_ACCEPTANCE_RUN_CMD='python3 {files}' acceptance_negctl_check "$DM5" "$REPO5")"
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

# ── NC-J: _acceptance_build_run_cmd unit-level tests ──────────────────────────
# [SPEC-3] no {files} token in template → returns 1 (misconfiguration guard)
set +e
_acceptance_build_run_cmd "bash" "/tmp/test.sh" >/dev/null 2>&1
_rc_nofiles=$?
set -e
assert_eq "[SPEC-3] _acceptance_build_run_cmd with no {files} token → returns 1" \
    "1" "$_rc_nofiles"

# [SPEC-4] bash {files} template → produces correct NUL-separated runner tokens
_cmd_out=()
while IFS= read -r -d '' _tok; do _cmd_out+=("$_tok"); done \
    < <(_acceptance_build_run_cmd "bash {files}" "/tmp/test.sh")
assert_eq "[SPEC-4] _acceptance_build_run_cmd: first token is interpreter" \
    "bash" "${_cmd_out[0]:-}"
assert_eq "[SPEC-4] _acceptance_build_run_cmd: second token is testfile path" \
    "/tmp/test.sh" "${_cmd_out[1]:-}"

# ── NC-K: [SPEC-1][SPEC-2] test-only diff → NEGCTL SKIP no_prod_delta ────────────
# The feature branch adds only a file under tests/ (no production code). At
# baseline (before the fix), negctl would spin up a worktree and emit
# NEGCTL FAIL tautology; with the fix it emits NEGCTL SKIP no_prod_delta, rc=0.
REPO_K="$(setup_git_temp_repo negctl-repo-k)"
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
DM_K="$TEST_TEMP_DIR/designs/${REPO_K##*/}/design-records.json"
_design_at "$DM_K" $'DSSPEC: proposed — test-only change\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: test-only change\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT_K="$(acceptance_negctl_check "$DM_K" "$REPO_K")"; RC_K=$?; set -e
assert_eq "[SPEC-3] test-only diff → NEGCTL SKIP DSSPEC-1 no_prod_delta" \
    "NEGCTL SKIP DSSPEC-1 no_prod_delta" "$(grep 'SPEC-1' <<<"$OUT_K")"
assert_eq "[SPEC-3] test-only diff skip yields rc=0" "0" "$RC_K"

# ── NC-K2: [SPEC-3] multi-SPEC test-only diff → one SKIP line per declared SPEC ──
REPO_K2="$(setup_git_temp_repo negctl-repo-k2)"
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
DM_K2="$TEST_TEMP_DIR/designs/${REPO_K2##*/}/design-records.json"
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
set +e
OUT_K3="$(acceptance_negctl_check "$REPO_K3/nonexistent-design.md" "$REPO_K3")"; RC_K3=$?
set -e
assert_eq "[SPEC-2] NC-K3: unreadable roster → bare no_impl_delta fallback line" \
    "NEGCTL SKIP no_impl_delta" "$OUT_K3"
assert_eq "[SPEC-2] NC-K3: fallback is not a failure (rc=0)" "0" "$RC_K3"

# ── NC-L: [SPEC-3] mixed diff (test + prod file) → full negctl runs, no skip ─────
# When at least one changed path is outside tests/, no_prod_delta must NOT fire.
REPO_L="$(setup_git_temp_repo negctl-repo-l)"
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
DM_L="$TEST_TEMP_DIR/designs/${REPO_L##*/}/design-records.json"
_design_at "$DM_L" $'DSSPEC: proposed — load-bearing test for impl_l\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: load-bearing test for impl_l\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
set +e; OUT_L="$(acceptance_negctl_check "$DM_L" "$REPO_L")"; RC_L=$?; set -e
assert_eq "[SPEC-3] mixed diff does NOT emit no_prod_delta skip" \
    "" "$(grep 'no_prod_delta' <<<"$OUT_L")"
assert_eq "[SPEC-3] mixed diff runs full negctl → NEGCTL PASS DSSPEC-1" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT_L")"

# ── NC-M: [SPEC-1][SPEC-2] a SPEC's candidates are the files holding its tag ─────
# #2508 (ADR-069 §11): design names no files; negctl runs, for each SPEC, only
# the test-folder files that hold its tag (#1480: never a sibling's). SPEC-1's
# tag is in a load-bearing file; SPEC-2's only in a tautological one. SPEC-2
# must NOT be able to "ride" SPEC-1's passing control.
REPO_M="$(setup_git_temp_repo negctl-repo-m)"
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
DM_M="$TEST_TEMP_DIR/designs/${REPO_M##*/}/design-records.json"
_design_at "$DM_M" $'DSSPEC: proposed — per-SPEC load-bearing\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: per-SPEC load-bearing\n\nDSSPEC: proposed — per-SPEC tautological\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: per-SPEC tautological\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

set +e; OUT_M="$(acceptance_negctl_check "$DM_M" "$REPO_M")"; RC_M=$?; set -e
assert_eq "[SPEC-1] NC-M: the load-bearing file holding SPEC-1's tag → NEGCTL PASS DSSPEC-1" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<<"$OUT_M")"
assert_eq "[SPEC-2] NC-M: the tautological file holding SPEC-2's tag → NEGCTL FAIL DSSPEC-2 tautology" \
    "NEGCTL FAIL DSSPEC-2 tautology" "$(grep 'SPEC-2' <<<"$OUT_M")"
# SPEC-2 must NOT ride SPEC-1's passing control (sibling isolation)
assert_eq "[SPEC-2] NC-M: SPEC-2 does not emit PASS via a sibling's file" \
    "0" "$(grep -c 'NEGCTL PASS DSSPEC-2' <<<"$OUT_M" || true)"

# ── NC-N: #1567 — _negctl_run scrubs inherited ZBUILD_STAGE_IO_* render steering ─
# The pipeline sets ZBUILD_STAGE_IO_SEQ_LABEL ("5.1.1") / ZBUILD_STAGE_IO_PERSONA
# on the acceptance-gate stage. If they leak into the sandbox, a bound TESTFILE
# that asserts a fresh banner (seq=1) fails at HEAD for the wrong reason —
# a false not_passing_at_head. The probe passes (rc 0) only when the sandbox
# has scrubbed the whole family; if the scrub regressed, rc becomes 1 here.
probe_n="$TEST_TEMP_DIR/sio-scrub-probe-test.sh"
cat > "$probe_n" <<'PROBE'
#!/usr/bin/env bash
leaked=0
for _v in "${!ZBUILD_STAGE_IO_@}"; do leaked=1; done
[[ "$leaked" -eq 0 ]]
PROBE
chmod +x "$probe_n"
export ZBUILD_STAGE_IO_SEQ_LABEL="5.1.1" ZBUILD_STAGE_IO_PERSONA="product-owner" ZBUILD_STAGE_IO_FD=3
RC_N=0; _negctl_run "$probe_n" "$TEST_TEMP_DIR" || RC_N=$?
unset ZBUILD_STAGE_IO_SEQ_LABEL ZBUILD_STAGE_IO_PERSONA ZBUILD_STAGE_IO_FD
assert_eq "NC-N: _negctl_run scrubs inherited ZBUILD_STAGE_IO_* (probe sees none → rc 0)" \
    "0" "$RC_N"

# ── NC-O: [SPEC-1] rc=137 (SIGKILL) is classified as an infra timeout ────────
# Before this change, _negctl_is_timeout_rc did not recognise rc=137. A process
# killed by SIGKILL after a -k kill-after sequence (or an OOM kill) would have
# been misclassified as not_passing_at_head instead of an infrastructure timeout.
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
