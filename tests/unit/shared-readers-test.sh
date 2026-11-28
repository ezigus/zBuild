#!/usr/bin/env bash
# tests/unit/shared-readers-test.sh — every stage reads another stage's text, or
# a model's, with the shared readers, not its own stricter copy (#2649, ADR-072 §3).
#
# Why: intake read REQUIREMENT: only at a line's start, so a bulleted or bold
# list failed intake; build kept backticks in a step's areas; "not mine" was
# routed only when written bare; test-author dropped an already-done report in
# the block form; the lens never saw a part step's not-needed reason; and
# COMMIT_SUMMARY was parsed twice, bare only.
#
# R1 [change] intake reads REQUIREMENT:/LIMIT:/MISSING:/REMOVED: lines written
#             with a bullet, a number or bold
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every stage reads with the shared readers (#2649)"
setup_test_env "shared-readers"

# ── R1 ───────────────────────────────────────────────────────────────────────
print_test_section "R1: intake reads formatted labels"
# shellcheck source=../../plugins/agent/intake/lib/requirements.sh
source "$REPO_ROOT/plugins/agent/intake/lib/requirements.sh"
_ireq_parse REQUIREMENT $'- REQUIREMENT: RQX-1 the reader reads it\n**REQUIREMENT:** RQX-2 bold\n1. REQUIREMENT: RQX-3 numbered\n- LIMIT: LMX-1 Do not touch the router\n- REMOVED: RQX-5 — it moved to #2650'
assert_eq "[#2649/R1] bulleted, bold and numbered REQUIREMENT: lines and a bulleted LIMIT: are read" \
    "RQX-1 RQX-2 RQX-3 LMX-1" "${_IREQ_IDS[*]:-}"
assert_eq "[#2649/R1] ...with their words" "the reader reads it|bold|numbered|Do not touch the router" \
    "$(IFS='|'; printf '%s' "${_IREQ_TEXTS[*]:-}")"
assert_eq "[#2649/R1] ...a bulleted REMOVED: line is read" "RQX-5" "${_IREQ_RM_IDS[*]:-}"
assert_eq "[#2649/R1] ...and nothing is called malformed" "" "${_IREQ_FORM[*]:-}"
_ireq_parse MISSING $'**MISSING:** RQX-4 the gap the list left\n- NOT-A-REQUIREMENT: RQX-9 — it is how, not what'
assert_eq "[#2649/R1] a bold MISSING: line is read" "RQX-4" "${_IREQ_IDS[*]:-}"
assert_eq "[#2649/R1] ...and a bulleted NOT-A-REQUIREMENT: line" "RQX-9" "${_IREQ_NR_IDS[*]:-}"

# ── R2 ───────────────────────────────────────────────────────────────────────
print_test_section "R2: a step's areas and serves, formatting aside"
# shellcheck source=../../scripts/lib/design-steps.sh
source "$REPO_ROOT/scripts/lib/design-steps.sh"
zb_design_step_split 'Read the reply whole | areas: `scripts/lib/x.sh` | serves: `DSX-1`'
assert_eq "[#2649/R2] backticked serves are read" "DSX-1" "$_ZB_STEP_SERVES"
assert_eq "[#2649/R2] ...and the areas without their backticks" "scripts/lib/x.sh" "${_ZB_STEP_AREAS//[[:space:]]/}"
assert_eq "[#2649/R2] ...and the step's words without its labels" "Read the reply whole" "$_ZB_STEP_DESC"
zb_design_step_split 'Read the reply whole| Areas: scripts/lib/x.sh |**Serves:** DSX-1, DSX-2'
assert_eq "[#2649/R2] a label in any case, bold, with no space before its bar" "DSX-1 DSX-2" "$_ZB_STEP_SERVES"
assert_eq "[#2649/R2] ...its areas" "scripts/lib/x.sh" "${_ZB_STEP_AREAS//[[:space:]]/}"
assert_eq "[#2649/R2] ...and its words" "Read the reply whole" "$_ZB_STEP_DESC"
# shellcheck source=../../plugins/agent/build/lib/steps.sh
source "$REPO_ROOT/plugins/agent/build/lib/steps.sh" 2>/dev/null
zb_design_step_split 'Read the reply whole | areas: `scripts/lib/x.sh` | serves: `DSX-1`'
if _build_steps_in_area "scripts/lib/x.sh" "$_ZB_STEP_AREAS"; then assert_pass "[#2649/R2] build's area check takes a quote in that backticked area"
else assert_fail "[#2649/R2] build's area check takes a quote in that backticked area" "refused scripts/lib/x.sh in: $_ZB_STEP_AREAS"; fi

# ── R3 ───────────────────────────────────────────────────────────────────────
print_test_section "R3: a \"not mine\" is routed whatever its marks or case"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/core" "$R/tests/unit"
printf 'one line\n' > "$R/core/x.sh"; printf 'guard line\n' > "$R/tests/unit/guard-test.sh"
export ZBUILD_REPO_ROOT="$R"
_l() { grep "^$1|" "$TEST_TEMP_DIR/$2" | sed -n 1p | cut -d'|' -f2-; }
(
    # shellcheck source=../../plugins/agent/build/plugin.sh
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    echo "B1|$(_build_test_wrong $'ANSWER RLRT-5: **not mine** — the scan logic lives in tests/unit/guard-test.sh; the test-author stage must fix it\n' | tr '\n' '~')"
    A="$TEST_TEMP_DIR/artb"; mkdir -p "$A"
    _build_write_handoffs "$A" $'ANSWER RLRT-2: NOT MINE — design must change SPEC-2\n'
    echo "B2|$(tr -d '\n' < "$A/build-design-result.json" 2>/dev/null)"
) > "$TEST_TEMP_DIR/r3b.out" 2>/dev/null
assert_contains "[#2649/R3] build hands a bold not mine naming a test file to test-author" "$(_l B1 r3b.out)" "RLRT-5: tests/unit/guard-test.sh:"
assert_contains "[#2649/R3] ...and a capitals NOT MINE saying design must, to design" "$(_l B2 r3b.out)" "RLRT-2"
(
    # shellcheck source=../../plugins/agent/test-author/plugin.sh
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    A="$TEST_TEMP_DIR/artt"; mkdir -p "$A"
    _ta_write_code_findings "$A" $'ANSWER RLRT-7: `not mine` — the code must change: core/x.sh: the guard reads it\n'
    echo "T1|$(tr -d '\n' < "$A/test-author-code-result.json" 2>/dev/null)"
) > "$TEST_TEMP_DIR/r3t.out" 2>/dev/null
assert_contains "[#2649/R3] test-author hands a backticked not mine to build" "$(_l T1 r3t.out)" "RLRT-7"
assert_contains "[#2649/R3] ...with its reason, the marks and dash aside" "$(_l T1 r3t.out)" "answered not mine: the code must change: core/x.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
