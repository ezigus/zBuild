#!/usr/bin/env bash
# tests/unit/prompts-name-no-stage-test.sh — a stage's prompt says what kind of
# record or output it means, never which stage makes it (audit E, F28; ADR-055
# §1: a stage never names another stage).
#
# Why: build was told to raise "a finding for design", design that "the tests
# are test-author's" and that steps are "in the order build follows them",
# issue-check (now intake's repository check) that it is shown "intake's
# requirements". A stage renamed, split
# or replaced left its name in every other stage's prompt; what the model must
# know is the kind (a design part, a test, a requirement).
#
# PN1 [change] build's prompt, design's prompt with its check's rules,
#              intake's repository check's prompt and the rule for what is unclear name no
#              stage: no stage id, and no stage as the one who acts ("design
#              must", "for design", "build changes", "build follows", "the
#              stage that writes"), in any case and whatever the punctuation
# PN2 [change] the record-form instructions build and test-author are given,
#              design's check's judging prompt and every message design's
#              checks send back, and a review lens's prompt name no stage
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "prompts name no stage (audit E, F28)"
setup_test_env "prompts-name-no-stage"

# _named <text> — the stage names it holds, one a line.
# shellcheck source=../lib/stage-named.sh
source "$REPO_ROOT/tests/lib/stage-named.sh"
_named() { zb_test_stage_named "$1"; }

_B="$( ( source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1; _build_compose_instructions ) 2>/dev/null)"
_D="$( ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1; set +u; _judged=""; _design_judged_rules_v _judged; reply_copy="$TEST_TEMP_DIR/design-reply.txt" _design_prompt_text ) 2>/dev/null)"
_I="$( ( export ZBUILD_CURRENT_STAGE=intake; source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1; _irc_prompt "the issue" "RQONE-1: open — a requirement" "" ) 2>/dev/null)"
_U="$( ( source "$REPO_ROOT/scripts/lib/unclear.sh" >/dev/null 2>&1; printf '%s' "${ZB_UNCLEAR_NOT_YOURS:-}" ) 2>/dev/null)"

assert_eq "[PN1] (fixture) each prompt was composed" "yes|yes|yes|yes" \
    "$([[ "$_B" == *"design step"* ]] && echo yes || echo no)|$([[ "$_D" == *"type: step"* ]] && echo yes || echo no)|$([[ "$_I" == *"ISSUE REQUIREMENTS"* ]] && echo yes || echo no)|$([[ -n "$_U" ]] && echo yes || echo no)"
assert_eq "[PN1] build's prompt names no stage" "" "$(_named "$_B")"
assert_eq "[PN1] design's prompt and its check's rules name no stage" "" "$(_named "$_D")"
assert_eq "[PN1] the repository check's prompt names no stage" "" "$(_named "$_I")"
assert_eq "[PN1] the rule for what is unclear names no stage" "" "$(_named "$_U")"

# ── PN2 ──────────────────────────────────────────────────────────────────────
_BR="$( ( source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1; set +u; _BUILD_STEP_DESC=("DSONE-1: a step"); _v=""; _build_records_instructions_v _v; printf '%s' "$_v" ) 2>/dev/null)"
_TR="$( ( source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1; set +u; _v=""; _ta_records_instructions_v _v; printf '%s' "$_v" ) 2>/dev/null)"
_DJ="$( ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1; _dval_prompt_judge "the issue" "RQONE-1: open — a requirement" "DSONE-1: proposed — a part" "" "" "" ) 2>/dev/null)"
# Every message design's checks send back, one per code its source lists.
_DM="$( ( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    while IFS= read -r c; do _dck_plain "$c DSONE-1 RQONE-1 (x)" 2>/dev/null; printf '\n'; done \
        < <(grep -ohE '^ +[A-Z][A-Z_]+\*\)' "$REPO_ROOT/plugins/agent/design/lib/checks-lib.sh" "$REPO_ROOT/plugins/agent/design/lib/checks-trace.sh" | tr -d ' *)') ) 2>/dev/null)"
_RL="$( ( source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" >/dev/null 2>&1; _rl_build_lens_prompt correctness "the change" "" "" "" ) 2>/dev/null)"
assert_eq "[PN2] (fixture) each was composed" "yes|yes|yes|yes|yes" \
    "$([[ -n "$_BR" ]] && echo yes || echo no)|$([[ -n "$_TR" ]] && echo yes || echo no)|$([[ "$_DJ" == *"RQONE-1"* ]] && echo yes || echo no)|$([[ "$_DM" == *"DSONE-1"* ]] && echo yes || echo no)|$([[ -n "$_RL" ]] && echo yes || echo no)"
assert_eq "[PN2] build's record-form instructions name no stage" "" "$(_named "$_BR")"
assert_eq "[PN2] test-author's record-form instructions name no stage" "" "$(_named "$_TR")"
assert_eq "[PN2] design's check's judging prompt names no stage" "" "$(_named "$_DJ")"
assert_eq "[PN2] the messages design's checks send back name no stage" "" "$(_named "$_DM")"
assert_eq "[PN2] a review lens's prompt names no stage" "" "$(_named "$_RL")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
