#!/usr/bin/env bash
# tests/unit/design-behaviour-not-tests-test.sh — design writes what the code
# must do, never "write a test" (#2586 R1; ADR-069, ADR-067 §1).
#
# Why: on #2532 run 45017980554 the issue asked for a guard test. Design's
# check refused the SPEC's [no-code] because no guard existed yet, so design
# made it [code] and added a build step "Add a guard test that scans …" over
# scripts/lib/compat.sh. Build may not touch the tests, so the step could never
# be done; build's tries went round on it.
#
# BT1 [change] design's prompt: an area is one file's path; when the issue asks
#              for a test, the requirement is the behaviour that test proves; no
#              step's work is writing or changing a test
# BT2 [change] design's check judges a requested test by the behaviour it
#              proves: code that already does it gives BEFORE yes, though no
#              test exists yet
# BT3 [change] design's check offers check: test for a step whose job is
#              writing or changing a test, saying a test is not a design part
#              (audit E, F28: a prompt names no stage)
# BT4 [change] that answer is a finding of design's about the step, with the
#              check's ACCEPTED IF (#2678: design's records)
# BT5 [guard]  a test finding whose quote is in no step's words is not
#              taken: the reply is asked again
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design writes behaviour, not tests (#2586 R1)"
setup_test_env "design-behaviour-not-tests"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
_flat() { tr -s '[:space:]' ' ' <<< "$1"; }

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-behaviour-not-tests" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
export ZBUILD_CURRENT_STAGE=design   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/agent/design/plugin.sh"

# ── BT1: design's own prompt ─────────────────────────────────────────────────
_DP="$TEST_TEMP_DIR/design-prompt.txt"
route_to_model() { [[ -s "$_DP" ]] || printf '%s' "$2" > "$_DP"; printf 'LOOP_COMPLETE\n'; return 0; }
apply_scope_redaction() { cp "$1" "$2"; return 0; }
D="$TEST_TEMP_DIR/run"; ST="$D/state"; AD="$ST/artifacts"; mkdir -p "$AD"
git -C "$D" init -q >/dev/null 2>&1
printf 'scope: all\n' > "$ST/scope-manifest.md"
( export ZBUILD_REPO_ROOT="$D"
  _design_stage_run_inner "$ST/scope-manifest.md" "$AD" ) >/dev/null 2>&1
_dp="$(_flat "$(cat "$_DP" 2>/dev/null)")"
# #2629 (ADR-069 §3): build's changed files are traced to the steps' areas by name.
# #2655 (ADR-069 §3): an area is one file — never a folder, which design refuses.
assert_contains "[BT1] design's prompt: an area is one file's path, never a folder or a pattern" "$_dp" \
    "An area is one file's path from the repository root: never a folder, a pattern, or anything around it."
assert_contains "[BT1] design's prompt: a test the issue asks for is the behaviour it proves" "$_dp" \
    "When the issue asks for a test, the requirement is the behaviour that test proves"
assert_contains "[BT1] ...and no step's work is writing or changing a test" "$_dp" \
    "No step's work is writing or changing a test: a test is not a design part."

# ── BT2-BT5: design's check ──────────────────────────────────────────────────
XR="$TEST_TEMP_DIR/repo"; mkdir -p "$XR/scripts/lib"
( cd "$XR" && git init -q && printf 'zb_platform() { :; }\n' > scripts/lib/compat.sh && git add -A \
    && git -c user.email=t@t -c user.name=t commit -qm base ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$XR" _DESIGN_BASE_DIR="$XR"
export artifact_dir="$TEST_TEMP_DIR/art"; mkdir -p "$artifact_dir"
_mk() { zb_test_design "$TEST_TEMP_DIR/$1" 'DSPLAT: proposed — no code branches on ZBUILD_PLATFORM for a host value
type: spec
tag: no-code
requirements: RQTEST-1
parts: When: the code is scanned for host branches on ZBUILD_PLATFORM
parts: Then: none is found

DSGARD: proposed — Add a guard test that scans core/, plugins/ and scripts/ for host branches
type: step
areas: scripts/lib/compat.sh
serves: DSPLAT-1
work: the change — serves DSPLAT-1

DSWIRE: proposed — none
type: wiring
files: none'; }
DM="$(_mk d)"
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req" '{"requirements":[{"id":"RQTEST-1","text":"a guard test fails when code reads ZBUILD_PLATFORM to make a host decision"}]}')"
_CP="$TEST_TEMP_DIR/check-prompt"; _CN="$TEST_TEMP_DIR/check-n"
_reply() { printf 'RQTEST-1: holds — covered by DSPLAT-1\n\nDSPLAT-1: holds — it holds\n\nDSCHCK: open — the step: it writes a guard test — ACCEPTED IF: no step'"'"'s work is writing a test\ncheck: test\nabout: DSGARD-1\nquote: %s\n' "$1"; }
REPLY="$(_reply "Add a guard test that scans core/")"
route_to_model() {
    local n; n=$(( $(cat "$_CN" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$_CN"
    printf '%s' "$2" > "$_CP.$n"
    printf '%s\n' "$REPLY"
}
rm -f "$_CN"; _design_validate "$DM" "$RF" "" "" "" T2
_cp="$(_flat "$(cat "$_CP.1" 2>/dev/null)")"
assert_contains "[BT2] the check judges a requested test by the behaviour it proves" "$_cp" \
    "When a SPEC is a test the issue asks for, judge the behaviour that test proves"
assert_contains "[BT2] ...code that already does it is BEFORE yes, though no test exists yet" "$_cp" \
    "whether a test of it exists does not make it [code]"
assert_contains "[BT3] the check offers check: test, saying a test is not a design part (F28: no stage named)" "$_cp" \
    "test — a step whose work is writing or changing a test: a test is not a design part."
_f="$(jq -r '[.records[] | select(.kind == "finding" and .fields.check == "validator:test" and .state == "open") | "\(.fields.about)|\(.text)"] | join("\n")' "$DM" 2>/dev/null)"
assert_contains "[BT4] the answer is a finding of design's about the step" "$_f" "DSGARD-1|the step: it writes a guard test"
assert_contains "[BT4] ...with the check's ACCEPTED IF" "$_f" "ACCEPTED IF: no step's work is writing a test"

rm -f "$_CN"; DM="$(_mk d2)"
REPLY="$(_reply "write the whole suite again")"
_design_validate "$DM" "$RF" "" "" "" T2
assert_eq "[BT5] a quote in no step's words is not taken: asked again" "2" "$(cat "$_CN" 2>/dev/null)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
