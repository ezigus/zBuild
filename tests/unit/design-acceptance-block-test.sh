#!/usr/bin/env bash
# Tests: design's acceptance contract (issue #865 / ADR-069; #2678: design keeps
# its contract as records, its SPECs records of type spec).
#
# Verifies that _design_stage_run_inner:
#   (a) keeps a design with a SPEC as its records (rc=0)
#   (b) refuses a design with no SPEC: unusable, the finding named (rc=1)
#   (c) writes no test file and leaves existing ones untouched (#1477)
#   (e) tells design the four statuses in plain words (#2304, #2525, ADR-069)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "design's acceptance contract (#865, ADR-069)"
setup_test_env "design-acceptance-block"
export ZBUILD_RUN_ID="design-acceptance-block" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

# The design call answers MOCK_REPLY, its prompt kept; the validator holds.
GOOD=$'DSWORK: proposed — the docs say so\ntype: spec\ntag: no-code\nrequirements: RQWORK-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
MOCK_REPLY="$GOOD"
route_to_model() {
    if [[ "$2" == *"You are checking whether a DESIGN"* ]]; then
        printf 'RQWORK-1: holds — covered by DSWORK-1\n\nDSWORK-1: holds — it holds\n'; return 0
    fi
    printf '%s' "$2" > "$TEST_TEMP_DIR/design-prompt.txt"; printf '%s\n' "$MOCK_REPLY"; return 0
}
_setup() {   # <id> — a fixture repository with requirements; sets FIX, AD
    FIX="$TEST_TEMP_DIR/$1"; AD="$FIX/state/artifacts"; mkdir -p "$AD" "$FIX/tests"
    git -C "$FIX" init -q >/dev/null 2>&1
    printf 'scope: all\n' > "$FIX/state/scope-manifest.md"
    zb_test_stage_index "$FIX/state/stage-inputs.json" "intake_records=$(zb_test_requirements "$FIX/req/artifacts" '{"requirements":[{"id":"RQWORK-1","text":"the docs say so"}]}')"
    export ZBUILD_REPO_ROOT="$FIX" ZBUILD_STAGE_INPUTS="$FIX/state/stage-inputs.json"
}

# ─── T1: a design with a SPEC → rc=0, its records kept, no test file written ─
_setup t1
_design_stage_run_inner "$FIX/state/scope-manifest.md" "$AD" >/dev/null 2>&1; rc=$?
assert_eq "T1: design with a SPEC returns rc=0" "0" "$rc"
assert_eq "T1: its SPEC is kept as its record" "DSWORK-1" "$(jq -r '[.records[] | select(.fields.type == "spec") | .id] | join(" ")' "$AD/design-output.json" 2>/dev/null)"
if [[ -z "$(find "$FIX/tests" -type f 2>/dev/null)" ]]; then
    assert_pass "[SPEC-3] design plugin wrote no stub file into target tree"
else
    assert_fail "[SPEC-3] design plugin must not write stub files into target tree" "$(find "$FIX/tests" -type f)"
fi

# ─── T2: no SPEC → checks fail (#2369) ──────────────────────────────────────
_setup t2; MOCK_REPLY=$'DSDECI: proposed — Minimal.\ntype: decision'
_design_stage_run_inner "$FIX/state/scope-manifest.md" "$AD" >/dev/null 2>&1; rc=$?
assert_eq "T2: no SPEC: the stage returns rc=1" "1" "$rc"
assert_eq "T2: ...with outcome unusable (the engine runs design again)" "unusable" \
    "$(jq -r '.outcome // "MISSING"' "$AD/design-output.json" 2>/dev/null)"
assert_contains "T2: ...and the finding names it" \
    "$(jq -r '.records[] | select(.kind == "finding" and .state == "open") | .text' "$AD/design-output.json" 2>/dev/null)" "the design has no SPEC"

# ─── T3: an existing test file is not touched ───────────────────────────────
_setup t3; MOCK_REPLY="$GOOD"
printf '#!/usr/bin/env bash\n# SENTINEL — pre-existing test\n' > "$FIX/tests/a-test.sh"
_design_stage_run_inner "$FIX/state/scope-manifest.md" "$AD" >/dev/null 2>&1; rc=$?
assert_eq "T3: existing file scenario returns rc=0" "0" "$rc"
assert_contains "T3: existing test file content preserved (not overwritten)" "$(cat "$FIX/tests/a-test.sh")" "SENTINEL — pre-existing test"

# ─── T6 (#2304, ADR-069 §3/§2): the prompt explains the statuses ────────────
_t6="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/design-prompt.txt" 2>/dev/null)"
assert_contains "T6: code is work that needs code" "$_t6" "code — it needs code."
assert_contains "T6: code keeps the fail-before, pass-after rule" "$_t6" "Its test must fail on the code as it is before your change, and pass after it"
assert_contains "T6: no-code is work that changes no behaviour" "$_t6" "no-code — work that changes no behaviour"
assert_contains "T6: no-code need not fail before" "$_t6" "it need not fail before"
# #2525 (ADR-069 §3): a doc change is doc, with no test; no-code no longer names docs.
assert_contains "T6: doc is a change to a doc" "$_t6" "doc — it changes a doc."
# #2802: with no test and no parts, in the rules the writer and the check share.
assert_contains "T6: ...with no test and no parts" "$_t6" "[doc]: no Given/When/Then and no test: in its own words, what the doc must tell a reader."
assert_contains "T6: done is what the code from before the change already does" "$_t6" "done — the code from before your change already does it"
assert_contains "T6: the evidence form is shown" "$_t6" "evidence: <a file by its path from the repository root> | <one line of it, copied as it is>"
# #2305 (ADR-069 §3): a SPEC describes behaviour, not file contents.
assert_contains "T6: a SPEC describes behaviour, not file contents (#2305; #2802: in the shared rules)" "$_t6" "Every SPEC but a [doc] one says, in its words and in its parts, what someone could see happen, never what a file contains."
# J1 (#1801 run 40351795413): one claim per SPEC; several SPECs may cover one requirement.
assert_contains "J1: a requirement that asks for several things gets one SPEC per thing" "$_t6" \
    "A requirement that asks for several things gets one SPEC per thing"
assert_contains "J1: ...never one SPEC joining them" "$_t6" "never one SPEC that joins them with \"and\" or \";\""
assert_contains "J1: ...each naming the same requirement" "$_t6" "each naming the same requirement"
for _old in '[guard]' '[change]'; do
    if grep -qF -- "$_old" <<< "$_t6"; then assert_fail "T6: the prompt no longer offers $_old" "found"
    else assert_pass "T6: the prompt no longer offers $_old"; fi
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
