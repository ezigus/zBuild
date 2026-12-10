#!/usr/bin/env bash
# tests/unit/finding-ids-test.sh — every finding has a stable id, and an
# answer names it (#2574 R2; ADR-068 §5 §6, ADR-072 §5, amended 2026-11-20).
#
# Why: answers named a finding by its place in the list ("design finding 2").
# The list changes between tries, so an answer could attach to another
# finding. A finding now has an id in the scheme requirements and SPECs use
# (scripts/lib/item-ids.sh): a code and a number, never reused, removed ones
# counted.
#
# I1 [change] stage_findings_json gives each finding <code>-<n>; the same
#             finding keeps its id when the list changes, a new one takes the
#             number after the highest the code has had, removed ones counted,
#             and a removed id never comes back
# (I2 retired, #2679: nothing adds findings to a result; they are records)
# I3 [change] later stages are shown each finding by its id, and told to
#             answer it by its id
# I4 [change] the kind of an answer is read, by id or in the old form
# (I5 and the rest of I4 retired, #2679: answers are records, read by the record
#  reader — stage-record-answers-test.sh; no result carries answers)
# (I6, I7 retired, #2679: no judge reads answers from results; an answer is a
#  record that joins the finding it names by the finding's birth stamp, so a
#  changed list cannot move it — record-view-test.sh V6)
# (I8 retired, #2678: design's check writes records, each naming the part it is
#  about in its about: field, and an answer names a record by its id —
#  design-check-every-part-test.sh, design-coverage-test.sh.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "every finding has a stable id, and an answer names it (#2574 R2)"
setup_test_env "finding-ids"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"
# shellcheck source=../../scripts/lib/stage-answers.sh
source "$REPO_ROOT/scripts/lib/stage-answers.sh"
# shellcheck source=../../scripts/lib/judge.sh
source "$REPO_ROOT/scripts/lib/judge.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
_lacks() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_ids() { jq -r '[.[] | "\(.id)=\(.text)"] | join(" ")' <<< "$1" 2>/dev/null; }

# ── I1 ───────────────────────────────────────────────────────────────────────
print_test_section "I1: ids are stable, never reused, removed ones counted"
D="$TEST_TEMP_DIR/i1"; mkdir -p "$D"
_j="$(printf 'alpha\nbeta\ngamma\n' | stage_findings_json "$D" BUFND)"
assert_eq "[I1] each finding gets <code>-<n>, from 1" "BUFND-1=alpha BUFND-2=beta BUFND-3=gamma" "$(_ids "$_j")"
_j="$(printf 'gamma\nalpha\n' | stage_findings_json "$D" BUFND)"
assert_eq "[I1] a finding keeps its id when the list reorders and shrinks" "BUFND-3=gamma BUFND-1=alpha" "$(_ids "$_j")"
assert_eq "[I1] ...and its place in the list is still n" "1 2" "$(jq -r '[.[].n] | map(tostring) | join(" ")' <<< "$_j")"
_j="$(printf 'delta\nalpha\n' | stage_findings_json "$D" BUFND)"
assert_eq "[I1] a new finding takes the number after the highest, removed ones counted" "BUFND-4=delta BUFND-1=alpha" "$(_ids "$_j")"
_j="$(printf 'beta again\n' | stage_findings_json "$D" BUFND)"
_lacks "[I1] a removed id never comes back" "$(_ids "$_j")" "BUFND-2="
assert_eq "[I1] ...the new finding is BUFND-5" "BUFND-5=beta again" "$(_ids "$_j")"
_j="$(printf 'x\n' | stage_findings_json "$D" DSFND)"
assert_eq "[I1] another code numbers on its own" "DSFND-1=x" "$(_ids "$_j")"
assert_eq "[I1] no input: an empty list" "[]" "$(printf '' | stage_findings_json "$D" BUFND)"

# ── I3 ───────────────────────────────────────────────────────────────────────
print_test_section "I3: a finding is shown by its id"
# shellcheck source=../../scripts/lib/stage-previous-work.sh
source "$REPO_ROOT/scripts/lib/stage-previous-work.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
D3="$TEST_TEMP_DIR/i3"; mkdir -p "$D3"
_f="$(printf 'step 1 has no answer\n' | stage_findings_json "$D3" BUFND)"
stage_result_write "$D3/build-summary.json" unusable "steps" "{\"findings\":$_f}" >/dev/null
_shown="$(_sp_findings_for "$D3/build-summary.json" build build none "")"
assert_eq "[I3] the finding is listed by its id" "- BUFND-1 (opened by build): step 1 has no answer" "$_shown"
stage_result_write "$D3/old.json" fail "old" '{"findings":[{"n":1,"text":"an old one"}]}' >/dev/null
assert_eq "[I3] a finding written before ids is listed as before" "- old finding 1 (opened by old): an old one" \
    "$(_sp_findings_for "$D3/old.json" old old none "")"
assert_contains "[I3] a stage is told to answer a finding by its id" "$(stage_answer_forms)" "ANSWER <its id>: done"

# ── I4 ───────────────────────────────────────────────────────────────────────
print_test_section "I4: the kind of an answer"
_k=""; zb_answer_kind_v _k "BUFND-2: not mine — the test must change: tests/x-test.sh: it pins the old label"; assert_eq "[I4] its kind: not mine" "not mine" "$_k"
_k=""; zb_answer_kind_v _k "design finding 3: wrong — it holds"; assert_eq "[I4] the old form's kind: wrong" "wrong" "$_k"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
