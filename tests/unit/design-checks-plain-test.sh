#!/usr/bin/env bash
# tests/unit/design-checks-plain-test.sh — design's checks tell its model what
# to change in plain sentences; the codes stay machine-read (#2269; #2369 moved
# the checks into design).
#
# Why: what the checks find is what design's model reads on its next round. It listed
# codes — "WIRING_MISSING (design.md acceptance block has no WIRING: section)",
# "UNCLASSIFIED SPEC-2 (SPEC lacks a classifier)" — the check's names, not what
# to do.
#
# D1 [change] the feedback file carries no violation code
# D2 [change] each finding says what to change, in plain words
# D3 [guard]  the result JSON still carries the codes (other code and tests read them)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the design check's feedback is plain (#2269)"
setup_test_env "design-checks-plain"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-checks-plain" ZBUILD_STAGE_TRY=1

ROOT="$TEST_TEMP_DIR/repo"; mkdir -p "$ROOT/tests"; export ZBUILD_REPO_ROOT="$ROOT"
_n=0
_gate() {   # _gate <design records reply> → $FB (what the model is told), $VIOL (the codes)
    local d v; d="$(mktemp -d "$TEST_TEMP_DIR/s.XXXXXX")"
    _design_checks "$(zb_test_design "$d" "$1")" "$ROOT" ""
    FB="$(for v in "${_DESIGN_VIOLATIONS[@]}"; do _dck_plain "$v"; printf '\n'; done)"
    VIOL="$(printf '%s\n' "${_DESIGN_VIOLATIONS[@]}")"
}

_W=$'\n\nDSWIRE: proposed — the wire\ntype: wiring\nfiles: '
_gate $'DSDECI: proposed — no SPEC at all\ntype: decision'
_fb1="$FB"; _v1="$VIOL"
_gate $'DSWORK: proposed — a\ntype: spec\ntag: code\nrequirements: RQWORK-1\nparts: When: it runs\nparts: Then: a'
_fb2="$FB"; _v2="$VIOL"
_gate $'DSWORK: proposed — a\ntype: spec\ntag: done\nrequirements: RQWORK-1\nevidence: lib/gone.sh\nparts: When: it runs\nparts: Then: a'"${_W}lib/gone.sh"
_fb3="$FB"; _v3="$VIOL"
_all_fb="$_fb1"$'\n'"$_fb2"$'\n'"$_fb3"

for _c in ACCEPTANCE_MISSING DONE_NO_EVIDENCE DONE_BAD_EVIDENCE WIRING_MISSING WIRING_IS_TEST merge-base classifier; do
    if grep -qF -- "$_c" <<< "$_all_fb"; then
        assert_fail "[D1] the feedback does not say '$_c'" "found in what the model is told"
    else
        assert_pass "[D1] the feedback does not say '$_c'"
    fi
done

assert_contains "[D2] a design with no SPEC is said plainly" "$_fb1" "the design has no SPEC"
assert_contains "[D2] a missing wiring record asks the question" "$_fb2" "which existing file calls the new code"
assert_contains "[D2] a WIRING file that does not exist is said plainly" "$_fb3" "lib/gone.sh does not exist"
assert_contains "[D2] evidence that does not exist is said plainly (#2304)" "$_fb3" \
    "the evidence lib/gone.sh for DSWORK-1 does not point at the repository"

assert_contains "[D3] the codes still carry ACCEPTANCE_MISSING" "$_v1" "ACCEPTANCE_MISSING"
assert_contains "[D3] the codes still carry WIRING_MISSING (no wiring)" "$_v2" "WIRING_MISSING"
assert_contains "[D3] the codes still carry WIRING_MISSING" "$_v3" "WIRING_MISSING lib/gone.sh"

# ── #2429: a WIRING file that is a test ──────────────────────────────────────
# A test checks the change; it is not what runs it. The reachability check
# cannot prove a test file is load-bearing (#1951), so design is told at once.
# #2508: a test is any file in the test folders — design lists none.
mkdir -p "$ROOT/lib"; : > "$ROOT/tests/w-test.sh"; : > "$ROOT/lib/w.sh"
_gate $'DSWORK: proposed — w works\ntype: spec\ntag: code\nrequirements: RQWORK-1\nparts: When: it runs\nparts: Then: w works'"${_W}tests/w-test.sh"
assert_contains "[#2429-R1] a WIRING file in a test folder is a violation" "$VIOL" "WIRING_IS_TEST tests/w-test.sh"
assert_contains "[#2429-R1] the words name the file and say a test is not what runs the change" "$FB" \
    "the wiring file tests/w-test.sh is in a test folder — a test is not what runs the change"
assert_contains "[#2429-R1] the words say what to write instead" "$FB" "or files: none"
_gate $'DSWORK: proposed — w works\ntype: spec\ntag: code\nrequirements: RQWORK-1\nparts: When: it runs\nparts: Then: w works'"${_W}lib/w.sh"
assert_eq "[#2429-R2] a WIRING file outside the test folders passes as before" "" "$(grep 'WIRING' <<<"$VIOL" || true)"
_gate $'DSWORK: proposed — w works\ntype: spec\ntag: code\nrequirements: RQWORK-1\nparts: When: it runs\nparts: Then: w works'"${_W}none"
assert_eq "[#2429-R2] WIRING: none passes as before" "" "$(grep 'WIRING' <<<"$VIOL" || true)"
_gate $'DSWORK: proposed — w works\ntype: spec\ntag: code\nrequirements: RQWORK-1\nparts: When: it runs\nparts: Then: w works'"${_W}tests/gone-test.sh"
assert_eq "[#2429-R1] a missing WIRING file in a test folder gets one message, not two" \
    "WIRING_MISSING tests/gone-test.sh (declared wiring path absent on disk)" "$(grep 'WIRING' <<<"$VIOL" || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
