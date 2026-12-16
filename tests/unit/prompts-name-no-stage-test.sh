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
#              stage that writes")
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
_named() {
    local t w out=""
    t="$(tr -s '[:space:]' ' ' <<< "$1")"
    t="${t//the design must/}"   # the design, its output, may be what must change
    for w in "test-author" "intake" "issue-check" "issue-acceptance" "design must" "for design " "for design." \
        "build changes" "build follows" "the stage that writes"; do
        [[ "$t" == *"$w"* ]] && out+="${out:+, }$w"
    done
    printf '%s' "$out"
}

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

cleanup_test_env
print_test_results
exit $((FAIL > 0))
