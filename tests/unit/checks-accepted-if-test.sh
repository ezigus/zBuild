#!/usr/bin/env bash
# tests/unit/checks-accepted-if-test.sh — every check's refusal says what would
# be accepted, in the check's own words, and the engine writes no advice of its
# own (#2569 R2 R3, ADR-072 §3, ADR-073 §5, ADR-038).
#
# Why: on #1764 run 44530053809 design's check refused a step with "make the
# step agree with the issue" — advice the engine adds from a fixed menu, as it
# does for test-author's check ("make it do what this line says") and
# issue-acceptance ("What would settle it: …"). Design read "through the plugin
# registry" as "call the hook functions". Only design's INSTEAD, written by the
# check for the case, had worked (#1764 run 44417314654).
#
# A1 [change] the shared reader reads ACCEPTED IF beside WHY and QUOTE, written
#             plain or bold; an old INSTEAD is read as ACCEPTED IF; (review)
#             the fields are written back in one order, WHY, ACCEPTED IF,
#             QUOTE — an ACCEPTED IF after the QUOTE is not part of the quote —
#             and a label after a `|` is read in any case
# (A2-A5, A7: design's, test-author's and build's checks reply in the record
#  form, where a finding with no ACCEPTED IF is a bad line, asked again once and
#  then left out — design-check-instead-test.sh I3, design-validate prompt
#  (design-coverage-test.sh), build-reply-form-test.sh BR8,
#  test-author-reply-form-test.sh TR5.)
# A6 [change] issue-acceptance: the same, for UNMET and UNSURE (the
#             requirement is the line); UNASKED's is its one outcome, the
#             change without it, in the engine's words (ADR-075 §3)
# A8 [change] a lens finding carries accepted_if; the routed finding shows it;
#             the lens is told what it says. (review) A finding without it is
#             asked again, then costs only itself: the report's other findings
#             are used
# A9 [change] a run's open items read a finding's ACCEPTED IF as what would
#             settle it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every check's refusal says what would be accepted (#2569 R2 R3)"
setup_test_env "checks-accepted-if"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
ACC="the engine itself calls the claim coordinator's claim and release hooks through the plugin registry"
NOT_THIS="runner.sh calls plugin_hook_call on the claim-coordinator folder"
JUDGED="ACCEPTED IF names the line you judge against"

# ── A1: the shared reader ────────────────────────────────────────────────────
print_test_section "A1: ACCEPTED IF is read beside WHY and QUOTE"
source "$REPO_ROOT/scripts/lib/reply-units.sh"
_rl() { local v; judge_reply_line_v v "$1"; printf '%s' "$v"; }
assert_eq "[A1] plain" "X-1 Then: how | WHY: w | ACCEPTED IF: a | QUOTE: q" "$(_rl 'X-1 Then: how | WHY: w | ACCEPTED IF: a | QUOTE: q')"
assert_eq "[A1] bold" "X-1 Then: how | WHY: w | ACCEPTED IF: a | QUOTE: q" "$(_rl '**X-1** Then: how | **WHY:** w | **ACCEPTED IF:** a | QUOTE: q')"
assert_eq "[A1] an old INSTEAD is read as ACCEPTED IF" "X-1 Then: how | WHY: w | ACCEPTED IF: a | QUOTE: q" "$(_rl 'X-1 Then: how | WHY: w | INSTEAD: a | QUOTE: q')"
assert_eq "[A1] with no QUOTE" "1: does not | WHY: w | ACCEPTED IF: a" "$(_rl '1: does not | WHY: w | ACCEPTED IF: a')"
assert_eq "[A1] an ACCEPTED IF after the QUOTE is not part of the quote" "X-1 Then: how | WHY: w | ACCEPTED IF: a | QUOTE: q" \
    "$(_rl 'X-1 Then: how | WHY: w | QUOTE: q | ACCEPTED IF: a')"
assert_eq "[A1] ...nor a WHY after it" "X-1 Then: how | WHY: w | ACCEPTED IF: a | QUOTE: f.sh | q" \
    "$(_rl 'X-1 Then: how | ACCEPTED IF: a | QUOTE: f.sh | q | WHY: w')"
assert_eq "[A1] a label after a | is read in any case" "X-1 Then: how | WHY: w | ACCEPTED IF: a | QUOTE: q" \
    "$(_rl 'X-1 Then: how | why: w | Accepted if: a | quote: q')"
assert_eq "[A1] ...a lowercase word inside a field is not a label" "X-1 Then: how | WHY: it does not quote: anything | QUOTE: q" \
    "$(_rl 'X-1 Then: how | WHY: it does not quote: anything | QUOTE: q')"
_rf=""; judge_reply_field_v _rf "$(_rl 'X-1 Then: how | WHY: w | QUOTE: q | Accepted If: a')" QUOTE
assert_eq "[A1] the quote read from such a line is the quote alone" "q" "$_rf"

# ── A6: issue-acceptance ─────────────────────────────────────────────────────
print_test_section "A6: issue-acceptance"
( PLUGIN_DIR="$REPO_ROOT/plugins/agent/issue-acceptance"
  # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
  source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
  set +e
  _IA_PROMPT="$TEST_TEMP_DIR/ia-prompt.txt"
  route_to_model() { printf '%s' "$2" >> "$_IA_PROMPT"; printf '%s\n' "$_IA_ANSWER"; return 0; }
  resolve_tier() { printf 'T2'; }
  _ia_case() {
      _S="$TEST_TEMP_DIR/ia-$1"; _A="$_S/artifacts"; local _in="$_S/inputs"; mkdir -p "$_A" "$_in"
      printf '{}' > "$_S/pipeline-state.json"
      zb_test_issue_output "$_in" "Add --from-stage. Acceptance: - [ ] --from-stage starts the run at that stage" >/dev/null
      printf '%s\n' '# Design' '```acceptance' 'DSFSTG-1[code]: --from-stage starts the run at that stage' 'WIRING: none' '```' > "$_in/design.md"
      printf '%s\n' 'from_stage="$1"' 'resume_required=0' > "$_S/runner.sh"
      printf '%s\n' 'diff --git a/runner.sh b/runner.sh' '+from_stage="$1"' '+resume_required=0' > "$_in/diff.patch"
      zb_test_test_run_output "$_in" pass 1 0 >/dev/null
      jq -n --arg i "$_in/intake-result.json" --arg d "$_in/design.md" --arg p "$_in/diff.patch" --arg t "$_in/test-results.json" \
          '{inputs: {a: $i, b: $d, c: $p, d: $t}}' > "$_S/stage-inputs.json"
      ZBUILD_STAGE_INPUTS="$_S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_A" ZBUILD_REPO_ROOT="$_S" \
          issue_acceptance_run issue-acceptance "$_S/pipeline-state.json" >/dev/null 2>&1
      printf '%s|%s|%s|%s\n' "$1" "$(jq -r .outcome "$_A/issue-acceptance-result.json")" \
          "$(jq -r '[.data.findings[]?.text] | join(" || ")' "$_A/issue-acceptance-result.json")" "$(tr -s '[:space:]' ' ' < "$_IA_PROMPT")"
      : > "$_IA_PROMPT"
  }
  _IA_ANSWER=$'UNMET: [fix-code] --from-stage starts the run at that stage | WHY: the run starts at stage one | QUOTE: --from-stage starts the run at that stage\nUNASKED: none'
  _ia_case A6a
  _IA_ANSWER=$'UNMET: [fix-code] --from-stage starts the run at that stage | WHY: the run starts at stage one | ACCEPTED IF: a run given --from-stage starts at that stage | QUOTE: --from-stage starts the run at that stage\nUNASKED: none'
  _ia_case A6b
  _IA_ANSWER=$'UNSURE: --from-stage starts the run at that stage | WHY: no test runs it | ACCEPTED IF: a test that runs --from-stage and sees the first stage skipped | QUOTE: --from-stage starts the run at that stage\nUNASKED: it drops the rule | WHY: nothing asks to drop it | ACCEPTED IF: the change without dropping the rule that --from-stage needs --resume | QUOTE: runner.sh | resume_required=0'
  _ia_case A6c
  _IA_ANSWER=$'MET: --from-stage starts the run at that stage\nUNASKED: it drops the rule | WHY: nothing asks to drop it | QUOTE: runner.sh | resume_required=0'
  _ia_case A6d ) > "$TEST_TEMP_DIR/ia.out" 2>/dev/null
_i() { /usr/bin/grep "^$1|" "$TEST_TEMP_DIR/ia.out"; }
_lacks "[A6] an UNMET with no ACCEPTED IF is used" "$(_i A6a)" "A6a|unusable|"
assert_contains "[A6] ...judged against the requirement it names" "$(_i A6a)" "ACCEPTED IF: --from-stage starts the run at that stage"
_lacks "[A6] ...and not asked again" "$(_i A6a)" "has no ACCEPTED IF"
# ADR-075 §3 (amended 2026-11-27): an UNASKED part's one outcome is the change
# without it, so its ACCEPTED IF is the engine's, as a limit's line is.
_lacks "[A6] an UNASKED with no ACCEPTED IF is used" "$(_i A6d)" "A6d|unusable|"
assert_contains "[A6] ...taken out: the change without it" "$(_i A6d)" "ACCEPTED IF: the change without it"
_lacks "[A6] ...and not asked again" "$(_i A6d)" "has no ACCEPTED IF"
assert_contains "[A6] an unmet finding carries the check's ACCEPTED IF" "$(_i A6b)" "ACCEPTED IF: a run given --from-stage starts at that stage"
_lacks "[A6] ...and not the engine's advice" "$(_i A6b)" "a change that meets this requirement in full"
assert_contains "[A6] an unsure finding carries it" "$(_i A6c)" "ACCEPTED IF: a test that runs --from-stage and sees the first stage skipped"
_lacks "[A6] ...and not the engine's advice" "$(_i A6c)" "a test that fails when this requirement is not met, or the code"
assert_contains "[A6] an unasked finding carries its one outcome, in the engine's words" "$(_i A6c)" "ACCEPTED IF: the change without it"
_lacks "[A6] ...not a condition the check wrote" "$(_i A6c)" "ACCEPTED IF: the change without dropping the rule"
assert_contains "[A6] the check is told ACCEPTED IF names the requirement" "$(_i A6b)" "$JUDGED: the requirement"

# ── A8: a lens ───────────────────────────────────────────────────────────────
print_test_section "A8: a lens finding carries accepted_if"
( source "$REPO_ROOT/core/plugin-registry/registry.sh"
  PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
  # shellcheck source=../../plugins/agent/review-lens/plugin.sh
  source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
  set +e
  G="$TEST_TEMP_DIR/lens-repo"; mkdir -p "$G/core"
  ( cd "$G" && git init -q -b main && git config user.email t@t && git config user.name t
    printf 'keep\n' > core/x.sh && git add -A && git commit -q -m base
    git checkout -q -b feature && printf 'keep\nguard_off() { :; }\n' > core/x.sh && git commit -qam change ) >/dev/null 2>&1
  export ZBUILD_REPO_ROOT="$G" ZBUILD_CURRENT_STAGE=review_lenses _TPL_STAGE_FAIL_ON_review_lenses="medium high critical"
  ART="$TEST_TEMP_DIR/lens-art"; mkdir -p "$ART"
  printf 'diff --git a/core/x.sh b/core/x.sh\n+guard_off() { :; }\n' > "$ART/diff.patch"
  route_to_model() { zb_test_lens_check_answer "$2" && return 0; printf '%s' "$2" >> "$TEST_TEMP_DIR/lens-prompt"; zb_test_lens_lines "$LENS_REPLY" "$2"; }
  _f() { jq -nc --arg a "$1" --arg m "${2:-guard_off turns the safety check off}" '{file: "core/x.sh", category: "logic", severity: "medium", message: $m,
        quote: "guard_off() { :; }", trigger: "a template turns the guard on", introduced: true, fix: "code"} + (if $a == "" then {} else {accepted_if: $a} end)'; }
  _lens() { : > "$TEST_TEMP_DIR/lens-prompt"; rm -f "$ART"/lens-red-team*.json "$ART"/*judged*.json
      ( export ZBUILD_MAP_ELEMENT=red-team ZBUILD_REVIEW_LENS_ID=red-team ZBUILD_PLUGIN_DIR="$PLUGIN_DIR"
        cd "$G" && _review_lens_run_inner red-team "" "$ART/diff.patch" "$ART/lens-red-team.json" "$ART" ) >/dev/null 2>&1
      printf '%s|%s|%s|%s\n' "$1" "$(jq -r .outcome "$ART/lens-red-team.json" 2>/dev/null)" \
          "$(jq -r '[.data.findings[]?.text] | join(" || ")' "$ART/lens-red-team-code-result.json" 2>/dev/null)" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/lens-prompt")"; }
  LENS_REPLY="{\"score\":4,\"findings\":[$(_f "nothing a template sets can turn the safety check off" "GOOD-FINDING"),$(_f "" "NO-ACCEPTED-IF-FINDING")]}"; _lens A8a
  LENS_REPLY="{\"score\":4,\"findings\":[$(_f "nothing a template sets can turn the safety check off")]}"; _lens A8b
) > "$TEST_TEMP_DIR/lens.out" 2>/dev/null
_l() { /usr/bin/grep "^$1|" "$TEST_TEMP_DIR/lens.out"; }
assert_contains "[A8] a finding with no accepted_if is asked again" "$(_l A8a)" "finding 2 has no accepted_if"
_lacks "[A8] ...then costs only itself: the report is used" "$(_l A8a)" "A8a|unusable|"
_l3() { _l "$1" | awk -F'|' '{ print $3 }'; }
assert_contains "[A8] ...its other finding reaches the stage" "$(_l3 A8a)" "GOOD-FINDING"
# #2598: still none after the re-ask, it reaches the stage marked unchecked
# and blocks: it costs only itself, and the lens never passes on it.
assert_contains "[A8] ...and the one with no accepted_if reaches it marked unchecked" "$(_l A8a)" "this finding could not be checked"
assert_contains "[A8] the routed finding shows the lens's ACCEPTED IF" "$(_l A8b)" "ACCEPTED IF: nothing a template sets can turn the safety check off"
assert_contains "[A8] the lens is told what ACCEPTED IF says" "$(_l A8b)" "never how to build it: no file, function, command or change to make."
assert_contains "[A8] ...with #1764's example" "$(_l A8b)" "$NOT_THIS"
assert_contains "[A8] ...and the field is in its schema" "$(_l A8b)" 'accepted if: <'

# ── A9: open items ───────────────────────────────────────────────────────────
print_test_section "A9: a run's open items read ACCEPTED IF as what would settle it"
source "$REPO_ROOT/scripts/lib/run-open-items.sh"
_o="$(open_items_render '[{"ref":"design finding 1","opener":"design","text":"Steps: a step goes against the issue: bypassing plugin_hook_call [FIX IN DESIGN: ACCEPTED IF: the engine calls the hooks through the registry]"}]')"
assert_contains "[A9] ACCEPTED IF is what would settle it" "$_o" "What would settle it: the engine calls the hooks through the registry"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
