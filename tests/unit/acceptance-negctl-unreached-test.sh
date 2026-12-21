#!/usr/bin/env bash
# tests/unit/acceptance-negctl-unreached-test.sh — an assertion that never ran
# is "not measured", never "failed".
#
# Why: #1835 run 20260929132254-2135. The gate runs the branch's testfile
# against the pre-change code. An earlier step in the file stopped it, so every
# assertion after that point never ran, and the gate read "no verdict" as "it
# fails at the merge-base". The rule: a SPEC is judged by its own tests' result
# lines (ADR-078 §5). A test the runner reports not-built is a failed one; a
# SPEC no result line names, or whose tests were all skipped, has no result —
# never a pass, and never a failure that proves its control.
#
# (The [guard] cases — U1, U3–U7 — went with [guard], #2304 / ADR-069: a done
# requirement is not run at all. U11 — reading where a file stopped from its
# ✓/✗ lines — went with the ✓/✗ reading, ADR-078 §5.)
#
# U2 [guard]  a [code] SPEC whose test failed before the file stopped is still
#             a valid control
# U8 [change] a [code] SPEC no result line names at the merge-base is
#             `no_result_at_base untested` — its negative control is unproven
# U9 [change] a [code] SPEC no result line names on the NEW code is
#             `no_result_at_head untested` — never a fault class
# U10 [change] a test the runner reports not-built at the merge-base (a command
#             missing there, rc 127) is a failed test: the control holds
# U12 [guard]  the whole gate on a contract whose ONLY finding is
#             no_result_at_base: no fault class, and the numbered finding says
#             no test's result names it on the old code (review #2235 round 3)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# shellcheck source=../../scripts/lib/acceptance-negctl.sh
source "$REPO_ROOT/scripts/lib/acceptance-negctl.sh"

print_test_header "acceptance negctl — an assertion that never ran is not a failure"
setup_test_env "acceptance-negctl-unreached"
unset ZBUILD_ISSUE 2>/dev/null || true

GIT="$(command -v git)"
REPO="$(setup_git_temp_repo negctl-unreached-repo)"   # main @ seed = baseline
zb_fixture_repo_tests "$REPO"   # its test commands (ADR-078 §5)

(
    cd "$REPO" || exit 1
    "$GIT" checkout -q -b feature
    mkdir -p tests
    # HEAD's implementation adds the function the baseline lacks.
    printf '#!/usr/bin/env bash\nnew_feature() { return 0; }\nhalf_done() { return 1; }\n' > impl.sh
    # One contract file: an already-done line, a [code] check, a bare call that
    # exits the file at the baseline, and a second [code] check after it.
    # The files print their own result lines (ADR-078 §5): one per test run.
    # At the merge-base this one stops after DSSP02-1: no line names DSSP06-1.
    cat > tests/contract-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
r() { printf '%s\ttests/contract-test.sh\t%s\n' "$1" "$2"; }
r passed "[DSSP01-1] an existing behaviour still holds"
if declare -F new_feature >/dev/null; then r passed "[DSSP02-1] the new feature exists"; else r failed "[DSSP02-1] the new feature exists"; exit 0; fi
r passed "[DSSP03-1] precedence still holds"
r passed "[DSSP06-1] a second new thing"
EOF
    # U9: on the NEW code the file stops before DSSP08-1's test.
    cat > tests/head-test.sh <<'EOF'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
r() { printf '%s\ttests/head-test.sh\t%s\n' "$1" "$2"; }
if [[ -f "$impl" ]]; then r passed "[DSSP07-1] impl exists"; exit 0; fi
r failed "[DSSP07-1] impl exists"
r failed "[DSSP08-1] feature works"
EOF
    # U10: a command that does not exist yet at the merge-base (rc 127).
    cat > tests/missing-cmd-test.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
# shellcheck disable=SC1090
[[ -f "$impl" ]] && source "$impl"
echo "  ✓ [DSSP09-1] an existing behaviour"
new_feature
echo "  ✓ [DSSP10-1] the new feature runs"
EOF
    chmod +x tests/*.sh impl.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: new_feature + contract tests"
)
# Design's records, by design's own reply path (#2678): each old SPEC-<n> is DSSP<nn>-1.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-negctl-unreached}" ZBUILD_STAGE_TRY=1
DM="$(zb_test_design "$TEST_TEMP_DIR/design-main" $'DSSP01: proposed — an existing behaviour still holds\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: impl.sh | new_feature() { return 0; }\nparts: When: it runs\nparts: Then: an existing behaviour still holds\n\nDSSP02: proposed — the new feature exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the new feature exists\n\nDSSP03: proposed — precedence still holds\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: impl.sh | new_feature() { return 0; }\nparts: When: it runs\nparts: Then: precedence still holds\n\nDSSP06: proposed — a second new thing\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: a second new thing\n\nDSSP07: proposed — impl exists\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: impl exists\n\nDSSP08: proposed — feature works\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: feature works\n\nDSSP09: proposed — an existing behaviour\ntype: spec\ntag: done\nrequirements: RQSPEC-1\nevidence: impl.sh | new_feature() { return 0; }\nparts: When: it runs\nparts: Then: an existing behaviour\n\nDSSP10: proposed — the new feature runs\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the new feature runs\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"

print_test_section "U2: a [code] SPEC with its own result"
OUT="$(ZBUILD_NEGCTL_TIMEOUT=60 acceptance_negctl_check "$DM" "$REPO" 2>/dev/null || true)"
assert_eq "[U2] a [code] SPEC whose test failed is still a valid control" \
    "NEGCTL PASS DSSP02-1" "$(grep -E '^[A-Z]+ [A-Z]+ DSSP02-1( |$)' <<< "$OUT" || true)"

print_test_section "U8–U10: [change] SPECs with no result, and missing commands"
_sel() { grep -E "^[A-Z]+ [A-Z]+ $1( |\$)" <<< "$OUT" || true; }
assert_eq "[U8] no result line names it at the merge-base → no_result_at_base, not a valid control" \
    "NEGCTL FAIL DSSP06-1 no_result_at_base untested" "$(_sel DSSP06-1)"
assert_eq "[U9] no result line names it on the new code → no_result_at_head" \
    "NEGCTL FAIL DSSP08-1 no_result_at_head untested" "$(_sel DSSP08-1)"
assert_eq "[U9] ...while its sibling that printed is still judged normally" \
    "NEGCTL PASS DSSP07-1" "$(_sel DSSP07-1)"
assert_eq "[U10] a test not built at the merge-base (rc 127) is a failed one → the control holds" \
    "NEGCTL PASS DSSP10-1" "$(_sel DSSP10-1)"

# _gate_run <repo> <iter> <design records> — the real gate in <repo>; prints the result file path.
_gate_run() {
    local repo="$1" iter="$2" st="$1/.zbuild-state-$2"
    mkdir -p "$st/artifacts" "$st/events"
    cp "$3" "$st/artifacts/design-output.json"
    zb_test_stage_index "$st/stage-inputs.json" "$st/artifacts"
    : > "$st/events/events.jsonl"
    ( cd "$repo" || exit 1
      export ZBUILD_EVENTS_DIR="$st/events" ZBUILD_EVENTS_JSONL="$st/events/events.jsonl"
      export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
      export ZBUILD_STAGE_INPUTS="$st/stage-inputs.json" ZBUILD_NEGCTL_TIMEOUT=60 ZBUILD_CYCLE_ITER="$iter"
      unset _ZBUILD_ACCEPTANCE_GATE_LOADED
      source "$REPO_ROOT/plugins/tool/test/plugin.sh" \
          && acceptance_gate_run "acceptance-gate" "$st/pipeline-state.json" ) >/dev/null 2>&1 || true
    printf '%s' "$st/artifacts/acceptance-gate-result.json"
}

print_test_section "U9: no result on the new code is never escalated to design"
_r9="$(_gate_run "$REPO" 2 "$DM")"
assert_contains "[U9] the gate reports it" "$(jq -r '.failures[]?' "$_r9" 2>/dev/null)" "no_result_at_head:untested:DSSP08-1"
assert_eq "[U9] not a specification fault" "" "$(jq -r '.fault // empty' "$_r9" 2>/dev/null)"
assert_contains "[U9] ...and says no test's result names it on the new code" "$(jq -r '.reason // empty' "$_r9" 2>/dev/null)" "no test's result names it on the new code"

print_test_section "U12: the gate, when no_result_at_base is the only finding"
REPO12="$(setup_git_temp_repo negctl-unreached-repo12)"
zb_fixture_repo_tests "$REPO12"   # its test commands (ADR-078 §5)
( cd "$REPO12" || exit 1; "$GIT" checkout -q -b feature; mkdir -p tests
  printf '#!/usr/bin/env bash\nnew_feature() { return 0; }\n' > impl.sh
  cat > tests/u-test.sh <<'EOF12'
#!/usr/bin/env bash
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
r() { printf '%s\ttests/u-test.sh\t%s\n' "$1" "$2"; }
if [[ -f "$impl" ]]; then r passed "[DSSP01-1] the feature"; r passed "[DSSP02-1] a second feature"; else r failed "[DSSP01-1] the feature"; fi
EOF12
  chmod +x tests/u-test.sh impl.sh; "$GIT" add -A; "$GIT" commit -q -m u )
zb_test_design "$TEST_TEMP_DIR/design-12" $'DSSP01: proposed — the feature\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: the feature\n\nDSSP02: proposed — a second feature\ntype: spec\ntag: code\nrequirements: RQSPEC-1\nparts: When: it runs\nparts: Then: a second feature\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null
_r12="$(_gate_run "$REPO12" 2 "$TEST_TEMP_DIR/design-12/design-output.json")"
assert_eq "[U12] the only failure is no_result_at_base" "no_result_at_base:untested:DSSP02-1" \
    "$(jq -r '.failures | join(",")' "$_r12" 2>/dev/null)"
assert_eq "[U12] not a specification fault, even on round 2" "" "$(jq -r '.fault // empty' "$_r12" 2>/dev/null)"
assert_contains "[U12] its reason says the test never ran on the old code (#2677: its findings are test's records)" "$(jq -r '.reason' "$_r12" 2>/dev/null)" "no test's result names it on the code from before this change"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
