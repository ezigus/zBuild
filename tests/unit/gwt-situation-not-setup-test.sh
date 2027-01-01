#!/usr/bin/env bash
# tests/unit/gwt-situation-not-setup-test.sh — a requirement says what the code
# must do; how a test sets it up, checks it and cleans up after it is the
# test's (ADR-069, amended 2026-11-14, #2543).
#
# Why: on #1700 run 43617030653 design wrote "ZBUILD_PLATFORM=macos is exported
# before scripts/lib/compat.sh is sourced" and "the stat probe module variable
# is inspected". The first cannot hold on Linux (compat.sh resets the variable
# when it loads); test-author's check held its tests to both, and failed four
# of five on its first try. Design was writing the test, not the requirement.
#
# G1 [change] design's prompt: a Given is the situation the code is in, never
#             the steps a test takes; a Then is what can be seen, never how a
#             test looks for it; there is no Cleanup: part
# G2 [change] design's checks refuse a Cleanup: part, saying it is the test's
# G3 [change] design's check no longer asks needs_cleanup, and its `how` covers
#             how a test sets something up or checks it
# G4 [change] a needs_cleanup answer cannot be used
# G5 [change] a part that says how a test sets it up is a finding (check: how)
#             whose ACCEPTED IF names the situation, not the test's steps
# G6 [change] test-author's prompt: its test puts back what it changes outside
#             its own sandbox, under its Cleanup section
# G7 [change] test-author's check asks about it, from the test, and what it
#             finds is a finding on the test (test-author-reply-form-test.sh
#             TR6: check: cleanup, #2678)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="gwt-situation" ZBUILD_STAGE_TRY=1
print_test_header "a requirement describes the code; the test is the test's (#2543)"
setup_test_env "gwt-situation-not-setup"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
_N="$TEST_TEMP_DIR/n"; _P="$TEST_TEMP_DIR/p"
_l() { grep "^$2|" "$1" | sed -n 1p | cut -d'|' -f2-; }

print_test_section "G1: design's prompt"
_dp="$(tr -s '[:space:]' ' ' < "$REPO_ROOT/plugins/agent/design/lib/prompt-text.sh")"
assert_contains "[G1] a Given is the situation the code is in" "$_dp" "Given: the situation the code is in before the When — never the steps a test takes to get there."
assert_contains "[G1] a Then is what can be seen, never how a test looks" "$_dp" "never how a test looks for it"
if grep -q 'Cleanup:' <<< "$(sed -n '/Its parts, one parts: line each/,/Its tag says what work/p' "$REPO_ROOT/plugins/agent/design/lib/prompt-text.sh")"; then
    assert_fail "[G1] the parts design writes have no Cleanup:" "the prompt still lists Cleanup:"
else assert_pass "[G1] the parts design writes have no Cleanup:"; fi

print_test_section "G2: design's checks"
(
    # shellcheck source=../../scripts/lib/acceptance-block.sh
    source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
    # shellcheck source=../../plugins/agent/design/lib/checks.sh
    source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
    R="$TEST_TEMP_DIR/repo"; mkdir -p "$R"; git -C "$R" init -q
    D="$(zb_test_design "$TEST_TEMP_DIR/g2" $'DSFRSH: proposed — a new run starts from the first stage\ntype: spec\ntag: code\nrequirements: RQFRSH-1\nparts: When: it is started\nparts: Then: every stage runs\nparts: Cleanup: the run folder is gone')"
    _design_checks "$D" "$R" "" >/dev/null 2>&1
    v=""; for x in "${_DESIGN_VIOLATIONS[@]+"${_DESIGN_VIOLATIONS[@]}"}"; do [[ "$x" == GWT_CLEANUP* ]] && v="$x"; done
    echo "G2|$v|$(_dck_plain "$v" 2>/dev/null)"
) > "$TEST_TEMP_DIR/g2.out" 2>/dev/null
assert_contains "[G2] a Cleanup: part is refused" "$(_l "$TEST_TEMP_DIR/g2.out" G2)" "GWT_CLEANUP DSFRSH-1"
assert_contains "[G2] ...saying putting things back is the test's" "$(_l "$TEST_TEMP_DIR/g2.out" G2)" "putting things back is the test's concern"

print_test_section "G3–G5: design's check"
(
    # shellcheck source=../../plugins/agent/design/plugin.sh
    source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    XR="$TEST_TEMP_DIR/repo3"; mkdir -p "$XR"; export ZBUILD_REPO_ROOT="$XR"
    RF="$(zb_test_requirements "$TEST_TEMP_DIR/req" '{"requirements":[{"id":"RQPLAT-1","text":"the probe works on macOS"}]}')"
    _mk() { zb_test_design "$(mktemp -d "$TEST_TEMP_DIR/g3.XXXXXX")" $'DSPROB: proposed — the probe gives a mode on macOS\ntype: spec\ntag: code\nrequirements: RQPLAT-1\nparts: Given: ZBUILD_PLATFORM=macos is exported before scripts/lib/compat.sh is sourced\nparts: When: the probe runs\nparts: Then: it gives the file mode'; }
    route_to_model() { printf '%s' "$2" > "$_P"; printf '%s\n' "$_R"; }
    _R='RQPLAT-1: holds — covered by DSPROB-1'$'\n\n''DSPROB-1: holds — it holds'
    D="$(_mk)"; _design_validate "$D" "$RF" "" "" "" T2
    echo "G3|$(tr -s '[:space:]' ' ' < "$_P")"
    _R='RQPLAT-1: holds — covered by DSPROB-1'$'\n\n''DSCHCK: open — Given: needs cleanup — ACCEPTED IF: x'$'\n''check: needs_cleanup'$'\n''about: DSPROB-1'$'\n''quote: is exported before'
    D="$(_mk)"; _design_validate "$D" "$RF" "" "" "" T2; echo "G4|${_DESIGN_VAL_OUTCOME:-}"
    _R='RQPLAT-1: holds — covered by DSPROB-1'$'\n\n''DSCHCK: open — Given: it says how a test sets the platform — ACCEPTED IF: the platform is macOS when the library loads'$'\n''check: how'$'\n''about: DSPROB-1'$'\n''quote: ZBUILD_PLATFORM=macos is exported before scripts/lib/compat.sh is sourced'
    D="$(_mk)"; _design_validate "$D" "$RF" "" "" "" T2
    echo "G5|$(jq -r '[.records[] | select(.fields.check == "validator:how")][0] | "\(.fields.about)|\(.text)"' "$D")"
) > "$TEST_TEMP_DIR/g3.out" 2>/dev/null
J="$TEST_TEMP_DIR/g3.out"
if [[ "$(_l "$J" G3)" == *needs_cleanup* ]]; then assert_fail "[G3] the check no longer asks needs_cleanup" "it still does"
else assert_pass "[G3] the check no longer asks needs_cleanup"; fi
assert_contains "[G3] its how covers how a test sets it up or checks it" "$(_l "$J" G3)" "how — the line says how the code is written, or how a test sets something up or"
assert_eq "[G4] a needs_cleanup answer cannot be used" "unusable" "$(_l "$J" G4)"
assert_contains "[G5] a Given that says how a test sets it up is a finding about the SPEC" "$(_l "$J" G5)" "DSPROB-1|Given: it says how a test sets the platform"
assert_contains "[G5] ...whose ACCEPTED IF names the situation, not the test's steps" "$(_l "$J" G5)" "ACCEPTED IF: the platform is macOS when the library loads"

print_test_section "G6–G7: test-author"
# shellcheck source=../../plugins/agent/test-author/lib/judged-rules.sh
source "$REPO_ROOT/plugins/agent/test-author/lib/judged-rules.sh"
_tp="$(tr -s '[:space:]' ' ' <<< "$_TA_JUDGED")"
assert_contains "[G6] its test puts back what it changes outside its sandbox" "$_tp" "# Cleanup — putting back anything the test changes outside its own sandbox"
cleanup_test_env
print_test_results
exit $((FAIL > 0))
