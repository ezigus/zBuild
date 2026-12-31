#!/usr/bin/env bash
# tests/unit/acceptance-negctl-signal-test.sh — a test file that dies on a
# signal is not a timeout.
#
# Why: #1847 run 20260928144733-57620. A TESTFILE stubbed the model call as
# `kill -TERM "$$"` — it signalled its own process. At the merge-base (no
# handler yet) the file died after ~1s with rc=143, and the negative control
# reported `negctl_error:timeout` for every SPEC after that point: infra, owned
# by nobody, under a 60s timer that never fired.
#
# Exit codes 124/137/143 are OS conventions, not zBuild's: GNU `timeout` exits
# 124 when ITS timer fires (137 if its -k kill-after lands); 143 is 128+15 —
# "a SIGTERM killed it", from anyone. So only the timer's own codes mean timeout.
#
# A SPEC's result is its tests' result lines (ADR-078 §5): a file that dies on a
# signal is its runner's to report — failed, or not-built for what it never
# reached — and only a run of the files stopped before its end is not measured.
#
# S1 [change] a SPEC whose file dies on SIGTERM at the merge-base, and passes
#             on the new code, is a control — never a timeout
# S2 [change] a SPEC that printed its ✗ before the file died keeps that evidence:
#             the control holds (NEGCTL PASS)
# S3 [change] a SPEC whose file dies on a signal on both the old and new code
#             does not pass on the new code — never a timeout
# S4 [guard]  a run the timer really stops is `NEGCTL ERROR interrupted:`
# (S5, S6 and S8 — the killed_by_signal and sigkill classes — went with reading
#  a file's exit code: ADR-078 §5. A run killed from outside is interrupted:
#  acceptance-negctl-signals-test.sh NC-O.)
# (S7, the design-gate [guard] pre-check's label, went with [guard] — #2304.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# _design <repo> <records> — design's records for the run on <repo>, by design's
# own reply path (#2678), kept beside the repo (never in its working tree).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design() { zb_test_design "$TEST_TEMP_DIR/designs/${1##*/}" "$2" > /dev/null || echo "fixture: design refused the records for ${1##*/}" >&2; }
# _design_at <records-file> <records> — design's records, by design's own reply
# path (#2678), written afresh at <records-file> (beside the repo, never in it).
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-acceptance-fixture}" ZBUILD_STAGE_TRY=1
_design_at() { rm -f "$1"; zb_test_design "${1%/*}" "$2" > /dev/null || echo "fixture: design refused the records for $1" >&2; }
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"

print_test_header "acceptance negctl — a signal is not a timeout"
setup_test_env "acceptance-negctl-signal"
unset ZBUILD_ISSUE 2>/dev/null || true

GIT="$(command -v git)"
REPO="$(setup_git_temp_repo negctl-signal-repo)"   # main @ seed = baseline
zb_fixture_repo_tests "$REPO"   # its test commands (ADR-078 §5)

(
    cd "$REPO" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests
    # HEAD's implementation installs the handler the baseline lacks.
    printf '#!/usr/bin/env bash\ntrap "true" TERM\n' > impl.sh
    # S1: no verdict before the self-signal.
    cat > tests/s1-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
kill -TERM "$$"
echo "  ✓ [DSSPEC-1] survives a TERM"
EOF
    # S2: its own ✗ first, then the self-signal.
    cat > tests/s2-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
if [[ -f "$impl" ]]; then echo "  ✓ [DSSPEC-2] handler installed"; else echo "  ✗ [DSSPEC-2] handler installed"; fi
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
kill -TERM "$$"
[[ -f "$impl" ]]
EOF
    # S3: a file that kills itself on both sides (no handler stops a KILL).
    cat > tests/s3-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
kill -KILL "$$"
echo "  ✓ [DSSPEC-3] still fine"
EOF
    chmod +x tests/*.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: handler + self-signalling tests"
)
DM="$TEST_TEMP_DIR/designs/${REPO##*/}/design-output.json"
_design_at "$DM" $'DSSPEC: proposed — survives a TERM\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: survives a TERM\n\nDSSPEC: proposed — handler installed\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: handler installed\n\nDSSPEC: proposed — still fine\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: still fine\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'

print_test_section "S1–S3: a file that dies on a signal"
OUT="$(ZBUILD_NEGCTL_TIMEOUT=600 acceptance_negctl_check "$DM" "$REPO" 2>/dev/null || true)"
assert_eq "[S1] a file that died on a signal at the merge-base, and passes now → a control" \
    "NEGCTL PASS DSSPEC-1" "$(grep 'SPEC-1' <<< "$OUT" || true)"
assert_eq "[S2] a ✗ printed before the signal is still evidence → the control holds" \
    "NEGCTL PASS DSSPEC-2" "$(grep 'SPEC-2' <<< "$OUT" || true)"
assert_eq "[S3] a file that dies on a signal on both sides does not pass on the new code" \
    "NEGCTL FAIL DSSPEC-3 not_passing_at_head" "$(grep 'SPEC-3' <<< "$OUT" || true)"
if grep -q 'timeout\|interrupted' <<< "$OUT"; then
    assert_fail "[S1] nothing here is reported as a timeout" "$(grep timeout <<< "$OUT")"
else
    assert_pass "[S1] nothing here is reported as a timeout"
fi

print_test_section "S4: the timer's own stop is still a timeout"
# The slow test marks when it hangs; its limit is then fired (ADR-012 §3), at
# the merge-base and on the new code.
REPO4="$(setup_git_temp_repo negctl-signal-repo4)"; HUNG4="$TEST_TEMP_DIR/hung4"
zb_fixture_repo_tests "$REPO4"   # its test commands (ADR-078 §5)
( cd "$REPO4" || exit 1; "$GIT" checkout -q -b feature; mkdir -p tests
  printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
  printf '#!/usr/bin/env bash\n# [DSSPEC-1] slow\n: > %q\nsleep 600\n' "$HUNG4" > tests/slow-test.sh
  chmod +x tests/slow-test.sh impl.sh; "$GIT" add -A; "$GIT" commit -q -m slow )
_design "$REPO4" $'DSSPEC: proposed — slow\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: slow\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
OUT4="$(ZBUILD_NEGCTL_TIMEOUT=600 ZBUILD_NEGCTL_KILL_GRACE=600 zb_test_run_firing "$HUNG4" acceptance,acceptance \
    acceptance_negctl_check "$TEST_TEMP_DIR/designs/${REPO4##*/}/design-output.json" "$REPO4" 2>/dev/null || true)"
assert_eq "[S4] a run the timer stops → NEGCTL ERROR interrupted:DSSPEC-1" \
    "NEGCTL ERROR interrupted:DSSPEC-1" "$(grep 'SPEC-1' <<< "$OUT4" || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
