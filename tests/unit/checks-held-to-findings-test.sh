#!/usr/bin/env bash
# tests/unit/checks-held-to-findings-test.sh — a check is held to its earlier
# findings: for a part it refused before, it is shown that finding and the
# stage's answer to it, and says whether the answer resolves it (#2569 R1,
# ADR-072 §5).
#
# Why: on #1764 run 44530053809 design's check let the step "Create
# core/claim/claim.sh: thin wiring bridge …" pass in try 2 and refused it,
# word for word the same, in try 3. Every check was composed from scratch: it
# was never shown its own earlier finding, or design's `done` answer to it —
# only a `wrong` answer reached it, as a dispute.
#
# (H1-H3, H5, H7-H9: design's, test-author's and build's own checks keep their
#  findings as records; a stage does not answer its own records (ADR-077): it
#  changes the record its check refused, which judges it again —
#  design-check-every-part-test.sh E9, test-author-reply-form-test.sh TR3,
#  build-reply-form-test.sh BR4 BR6. Whether a stage may still dispute its own
#  check's finding is an open question on ADR-072 §5, for the issue's owner.)
# H4 [change] the shared reader gives a check every answer to its findings —
#             done, wrong and not mine
# H6 [change] issue-acceptance: build's `done` answer to its finding has it
#             judge again, shown the finding and the answer
# H10 [change] (review) the earlier-findings block is capped: entries, and each
#             finding's and answer's length
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a check is held to its earlier findings (#2569 R1)"
setup_test_env "checks-held-to-findings"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
HELD="YOUR EARLIER FINDINGS, AND THE ANSWERS TO THEM"
ASK="say whether the answer resolves it"
ACC="the engine itself calls the claim coordinator's claim and release hooks through the plugin registry"
# What each earlier finding says about its part (H9): the same, or changed.
SAME="the same, word for word, as when you refused it"
CHGD="has changed since you refused it"

# ── H4: the shared reader ────────────────────────────────────────────────────
print_test_section "H4: every answer to a check's findings reaches it"
( source "$REPO_ROOT/scripts/lib/stage-result.sh"; source "$REPO_ROOT/scripts/lib/judge.sh"
  A4="$TEST_TEMP_DIR/h4"; mkdir -p "$A4"
  stage_result_write "$A4/test-author-result.json" pass "tests written" \
      '{"answers":["lens-sre-code finding 1: not mine — a code fix"]}' >/dev/null
  stage_result_write "$A4/build-summary.json" pass "built" \
      '{"answers":["lens-sre-code finding 2: done — emits an event","lens-sre-code finding 3: wrong — the write cannot fail there"]}' >/dev/null
  _a=""; judge_answers_to_v _a "$A4" lens-sre-code
  printf '%s\n' "$_a" | sort ) > "$TEST_TEMP_DIR/h4.txt" 2>&1
assert_eq "[H4] done, wrong and not mine all reach the check" \
    $'lens-sre-code finding 1: not mine — a code fix\nlens-sre-code finding 2: done — emits an event\nlens-sre-code finding 3: wrong — the write cannot fail there' \
    "$(cat "$TEST_TEMP_DIR/h4.txt")"

# ── H6: issue-acceptance ─────────────────────────────────────────────────────
print_test_section "H6: issue-acceptance is held to its finding"
( PLUGIN_DIR="$REPO_ROOT/plugins/agent/issue-acceptance"
  # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
  source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
  source "$REPO_ROOT/scripts/lib/stage-result.sh"
  set +e
  _IA_PROMPT="$TEST_TEMP_DIR/ia-prompt.txt"; _IA_CALLS="$TEST_TEMP_DIR/ia-calls"
  route_to_model() { printf 'x\n' >> "$_IA_CALLS"; printf '%s' "$2" > "$_IA_PROMPT"; printf '%s\n' "$_IA_ANSWER"; return 0; }
  resolve_tier() { printf 'T2'; }
  _S="$TEST_TEMP_DIR/ia"; _A="$_S/artifacts"; _in="$_S/inputs"; mkdir -p "$_A" "$_in"
  printf '{}' > "$_S/pipeline-state.json"
  zb_test_issue_output "$_in" "Add --from-stage. Acceptance: - [ ] --from-stage starts the run at that stage" >/dev/null
  printf '%s\n' '# Design' '```acceptance' 'DSFSTG-1[code]: --from-stage starts the run at that stage' 'WIRING: none' '```' > "$_in/design.md"
  printf '%s\n' 'from_stage="$1"' 'resume_required=0' > "$_S/runner.sh"
  printf '%s\n' 'diff --git a/runner.sh b/runner.sh' '+from_stage="$1"' '+resume_required=0' > "$_in/diff.patch"
  zb_test_test_run_output "$_in" pass 1 0 >/dev/null
  jq -n --arg i "$_in/intake-result.json" --arg d "$_in/design.md" --arg p "$_in/diff.patch" --arg t "$_in/test-results.json" \
      '{inputs: {a: $i, b: $d, c: $p, d: $t}}' > "$_S/stage-inputs.json"
  export ZBUILD_STAGE_INPUTS="$_S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_A" ZBUILD_REPO_ROOT="$_S"
  _IA_ANSWER=$'MET: --from-stage starts the run at that stage\nUNASKED: it drops the rule that --from-stage needs --resume | WHY: no requirement asks to drop it | ACCEPTED IF: the change without dropping the rule that --from-stage needs --resume | QUOTE: runner.sh | resume_required=0'
  : > "$_IA_CALLS"; issue_acceptance_run issue-acceptance "$_S/pipeline-state.json" >/dev/null 2>&1
  # #2574: named by its id.
  _fid="$(jq -r '.data.findings[0].id' "$_A/issue-acceptance-code-result.json")"
  stage_result_write "$_A/build-summary.json" pass "built" \
      "{\"answers\":[\"$_fid: done — the rule is back\"]}" >/dev/null
  _IA_ANSWER=$'MET: --from-stage starts the run at that stage\nUNASKED: none'
  : > "$_IA_CALLS"; : > "$_IA_PROMPT"; issue_acceptance_run issue-acceptance "$_S/pipeline-state.json" >/dev/null 2>&1
  printf 'calls=%s outcome=%s\n' "$(grep -c x "$_IA_CALLS" || true)" "$(jq -r .outcome "$_A/issue-acceptance-result.json")" ) > "$TEST_TEMP_DIR/h6.log" 2>&1
_h6="$(cat "$TEST_TEMP_DIR/ia-prompt.txt" 2>/dev/null)"
assert_contains "[H6] build's done answer has it judge again" "$(cat "$TEST_TEMP_DIR/h6.log")" "calls=1 outcome=pass"
assert_contains "[H6] ...shown its earlier findings" "$_h6" "$HELD"
# ADR-075 §3 (amended 2026-11-27): an UNASKED finding carries its one outcome.
assert_contains "[H6] ...its finding, with its ACCEPTED IF" "$_h6" "ACCEPTED IF: the change without it"
assert_contains "[H6] ...and build's answer" "$_h6" "answered: done — the rule is back"

# ── H10: the block is capped ─────────────────────────────────────────────────
print_test_section "H10: the earlier-findings block is capped"
( source "$REPO_ROOT/scripts/lib/stage-result.sh"; source "$REPO_ROOT/scripts/lib/stage-summary.sh"
  source "$REPO_ROOT/scripts/lib/judge.sh"
  A10="$TEST_TEMP_DIR/h10"; mkdir -p "$A10"
  _long="$(printf 'w%.0s' $(seq 1 3000))"
  _f=""; _a=""
  for i in $(seq 1 40); do _f+="finding $i $_long"$'\n'; _a+="lens-x-code finding $i: wrong — $(printf 'r%.0s' $(seq 1 900))"$'\n'; done
  stage_result_write "$A10/r.json" fail "found" "$(printf '%s' "$_f" | stage_findings_json | jq -c '{findings: .}')" >/dev/null
  _e=""; judge_held_entries_v _e "$_a" "lens-x-code=$A10/r.json"
  _b=""; judge_held_block_v _b "$_e"
  printf '%s' "$_b" ) > "$TEST_TEMP_DIR/h10.txt" 2>&1
_h10="$(cat "$TEST_TEMP_DIR/h10.txt")"
assert_contains "[H10] setup: entries are shown" "$_h10" "- lens-x-code finding 1: finding 1 w"
_n10="$(grep -c '^- lens-x-code finding ' <<< "$_h10" || true)"
if (( _n10 > 0 && _n10 <= 20 )); then assert_pass "[H10] at most 20 entries are shown ($_n10)"; else assert_fail "[H10] at most 20 entries are shown" "got $_n10"; fi
assert_contains "[H10] ...and the block says how many more were left out" "$_h10" "more earlier findings are not shown"
_w10="$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' <<< "$_h10")"
if (( _w10 <= 1600 )); then assert_pass "[H10] each finding and answer is capped ($_w10 chars)"; else assert_fail "[H10] each finding and answer is capped" "a line of $_w10 chars"; fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
