#!/usr/bin/env bash
# tests/unit/judge-change-list-test.sh — a judge is pointed at the change, not
# given it: issue-acceptance and the lenses are told the commit the branch
# started from and the files it changed, and diff for themselves (#2507,
# ADR-067 §7).
#
# Why: on #1805 run 42556446368 each issue-acceptance prompt was ~250 KB, 214 KB
# of it the diff (69% test files), and the judges had no git to read it with.
#
# L1 [change] issue-acceptance's prompt names the starting commit and each
#             changed file, and holds no diff
# L2 [change] (#2679) no answer is kept: it judges again each run, whether or
#             not a changed file's content changed
# L3 [change] a lens's prompt names the starting commit and each changed file,
#             and holds no diff
# L4 [change] (#2584) a lens keeps no report: called again whether or not a
#             changed file's content changed
# L5 [change] a lens's quote of a line the change removed is still found
# L6 [change] with no starting commit known, the judge is pointed at the patch
#             file, and the patch is not pasted in
# L7 [change] a lens's quote of one line of a block of several is found: no
#             second ask, and the finding stands (since #2598 a lens quotes one
#             line, as every judge does; #2545's quotes across lines, and the
#             old L8 that checked their order, are gone)
# L9 [change] a quote of a line with a backslash, quote marks, `$` and a tab,
#             as they are in the file, is found (#2545; one line since #2598)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a judge is pointed at the change, not given it (#2507)"
setup_test_env "judge-change-list"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
export ZBUILD_CURRENT_STAGE=issue-acceptance   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh" 2>/dev/null
set +e

# A repository whose main holds the code from before; the branch changes a
# file, adds a test and deletes another file.
G="$TEST_TEMP_DIR/repo"; mkdir -p "$G/core" "$G/tests"
(
    cd "$G" && git init -q -b main && git config user.email t@t && git config user.name t
    printf 'keep\nOLD_LINE_REMOVED\n' > core/a.sh; printf 'gone\n' > core/old.sh
    git add -A && git commit -q -m base
    git checkout -q -b feature
    printf 'keep\nNEW_LINE_ADDED\n' > core/a.sh; printf 'TEST_BODY\n' > tests/a-test.sh; git rm -q core/old.sh
    git add -A && git commit -q -m change
) >/dev/null 2>&1
BASE="$(git -C "$G" rev-parse main)"
export ZBUILD_REPO_ROOT="$G"

PROMPT="$TEST_TEMP_DIR/prompt.txt"; CALLS="$TEST_TEMP_DIR/calls"
ANSWER=""
zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; printf '%s' "$2" > "$PROMPT"; printf 'x\n' >> "$CALLS"; zb_test_lens_lines "$ANSWER" "$2"; }
resolve_tier() { printf 'T2'; }
stage_prompt_compose_parts() { printf '%s' "${@: -1}"; }
_no_diff() {  # <label> <prompt>
    if [[ "$2" == *"diff --git"* || "$2" == *NEW_LINE_ADDED* || "$2" == *OLD_LINE_REMOVED* || "$2" == *TEST_BODY* ]]; then
        assert_fail "$1" "a diff is in the prompt"
    else
        assert_pass "$1"
    fi
}

# ── L1 / L2 ──────────────────────────────────────────────────────────────────
print_test_section "L1/L2: issue-acceptance"
S="$TEST_TEMP_DIR/ia"; A="$S/artifacts"; IN="$S/inputs/artifacts"; mkdir -p "$A" "$IN"
printf '{}' > "$S/pipeline-state.json"
# #2679: the inputs as their writers make them — intake's requirements and result, design's records.
_ia_inputs() {   # <dir>
    zb_test_requirements "$1" '{"requirements":[{"id":"RQLINE-1","text":"each line is printed once"}]}' >/dev/null
    zb_test_intake_result "$1" "Print each line once." >/dev/null
    zb_test_design "$1" $'DSLINE: proposed — each line is printed once\ntype: spec\ntag: code\nrequirements: RQLINE-1\nparts: When: it prints\nparts: Then: each line once' >/dev/null
}
_ia_inputs "$IN"
zb_test_test_run_output "$IN" pass 1 0 >/dev/null
zb_test_stage_index "$S/stage-inputs.json" "intake_records=$IN/intake-output.json" "intake_result=$IN/intake-output.json" "design_records=$IN/design-output.json" "test_results=$IN/test-output.json"
export ZBUILD_STAGE_INPUTS="$S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$A"
_ia() { : > "$PROMPT"; ( cd "$G" && issue_acceptance_run issue-acceptance "$S/pipeline-state.json" ) >/dev/null 2>&1; }
ANSWER='RQLINE-1: holds — each line is printed once'
: > "$CALLS"; _ia
_p="$(cat "$PROMPT")"
assert_contains "[L1] the prompt names the commit the branch started from" "$_p" "$BASE"
assert_contains "[L1] ...each changed file" "$_p" "core/a.sh"
assert_contains "[L1] ...the added test" "$_p" "tests/a-test.sh"
assert_contains "[L1] ...the deleted file" "$_p" "core/old.sh"
assert_contains "[L1] ...and how to see a change" "$_p" "git diff $BASE HEAD"
_no_diff "[L1] ...and holds no diff" "$_p"
: > "$CALLS"; _ia
assert_eq "[L2] nothing changed: judged again (#2679: no answer is kept)" "1" "$(grep -c . "$CALLS")"
( cd "$G" && printf 'keep\nNEW_LINE_CHANGED_AGAIN\n' > core/a.sh && git commit -qam again ) >/dev/null 2>&1
: > "$CALLS"; _ia
assert_eq "[L2] a changed file's content changed: judged again" "1" "$(grep -c . "$CALLS")"

# ── L3 / L4 / L5 ─────────────────────────────────────────────────────────────
print_test_section "L3-L5: a lens"
LS="$TEST_TEMP_DIR/lens"; LA="$LS/artifacts"; mkdir -p "$LA"
printf '{}' > "$LS/pipeline-state.json"
export ZBUILD_ARTIFACT_DIR="$LA" ZBUILD_STATE_DIR="$LS"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_RECORDS
# The change a lens finding is about (audit D5/F22).
zb_test_change_record "$LA" core/a.sh > /dev/null
# The lens's findings that stand, by message (#2679: its records).
_standing() { jq -r --arg m "$_MSG" '[.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and (.text | contains($m)))] | length' "$LA/lens-correctness-output.json" 2>/dev/null; }
_lens() {
    : > "$PROMPT"
    ( cd "$G" && export ZBUILD_CURRENT_STAGE=lens-correctness
      review_lens_run lens-correctness "$LS/pipeline-state.json" ) >/dev/null 2>&1
}
ANSWER='{"score":9,"findings":[]}'
: > "$CALLS"; _lens
_p="$(cat "$PROMPT")"
assert_contains "[L3] the prompt names the commit the branch started from" "$_p" "$BASE"
assert_contains "[L3] ...each changed file" "$_p" "core/a.sh"
assert_contains "[L3] ...the added test" "$_p" "tests/a-test.sh"
assert_contains "[L3] ...and how to see a change" "$_p" "git diff $BASE HEAD"
_no_diff "[L3] ...and holds no diff" "$_p"
: > "$CALLS"; _lens
assert_eq "[L4] nothing changed: called again (#2584: a lens keeps no report)" "1" "$(grep -c . "$CALLS")"
# #2574: the old line is back for the verdict kept now, so L5's removal of it
# is a change since that verdict (a kept pass is refused only on one).
( cd "$G" && printf 'keep\nOLD_LINE_REMOVED\nNEW_LINE_THIRD\n' > core/a.sh && git commit -qam third ) >/dev/null 2>&1
: > "$CALLS"; _lens
assert_eq "[L4] a changed file's content changed: judged again" "1" "$(grep -c . "$CALLS")"
ANSWER='{"score":4,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","file":"core/a.sh","category":"logic","severity":"medium","line":2,"message":"the old guard is gone","quote":"OLD_LINE_REMOVED","introduced":true,"fix":"code"}]}'
_MSG="the old guard is gone"
( cd "$G" && printf 'keep\nNEW_LINE_FOURTH\n' > core/a.sh && git commit -qam fourth ) >/dev/null 2>&1
: > "$CALLS"; _lens
assert_eq "[L5] a quote of a line the change removed is found: no second ask" "1" "$(grep -c . "$CALLS")"
assert_eq "[L5] ...and the finding stands" "1" "$(_standing)"

# ── L7 / L8 ──────────────────────────────────────────────────────────────────
print_test_section "L7/L9: a lens's quote within a block of several lines"
( cd "$G" && printf 'keep\nFIRST_OF_TWO\n  SECOND_OF_TWO\n' > core/a.sh && git commit -qam fifth ) >/dev/null 2>&1
ANSWER='{"score":4,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","file":"core/a.sh","category":"logic","severity":"medium","message":"two lines","quote":"  SECOND_OF_TWO","introduced":true,"fix":"code"}]}'
_MSG="two lines"
: > "$CALLS"; _lens
assert_eq "[L7] a quote of one line of a block of two is found: no second ask" "1" "$(grep -c . "$CALLS")"
assert_eq "[L7] ...and the finding stands" "1" "$(_standing)"
( cd "$G" && printf 'keep\nassert_eq "[X] it passes"\t"$((FAIL > 0))" \\\n  "0"\n' > core/a.sh && git commit -qam seventh ) >/dev/null 2>&1
ANSWER='{"score":4,"findings":[{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","file":"core/a.sh","category":"logic","severity":"medium","message":"a tautology","quote":"assert_eq \"[X] it passes\"\t\"$((FAIL > 0))\" \\\\","introduced":true,"fix":"test"}]}'
_MSG="a tautology"
: > "$CALLS"; _lens
assert_eq "[L9] backslash, quote marks, \$ and a tab in one line: no second ask" "1" "$(grep -c . "$CALLS")"
assert_eq "[L9] ...and the finding stands" "1" "$(_standing)"

# ── L6 ───────────────────────────────────────────────────────────────────────
print_test_section "L6: no starting commit known"
# Given — no repository, a round's patch and a stage scratch
N="$TEST_TEMP_DIR/norepo"; NA="$N/artifacts"; NIN="$N/inputs/artifacts"; mkdir -p "$NA" "$NIN"
printf '{}' > "$N/pipeline-state.json"
_ia_inputs "$NIN"
printf '%s\n' 'diff --git a/p.sh b/p.sh' '+PATCH_LINE_ADDED' > "$NIN/diff.patch"
zb_test_change_record "$NIN" > /dev/null
zb_test_stage_index "$N/stage-inputs.json" "intake_records=$NIN/intake-output.json" "intake_result=$NIN/intake-output.json" "design_records=$NIN/design-output.json" "diff_patch=$NIN/diff.patch"
ANSWER='RQLINE-1: holds — each line is printed once'
NSC="$N/scratch"; mkdir -p "$NSC"
# When — the judge runs
( export ZBUILD_STAGE_INPUTS="$N/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$NA" ZBUILD_REPO_ROOT="$N" ZBUILD_STAGE_SCRATCH="$NSC"
  cd "$N" && issue_acceptance_run issue-acceptance "$N/pipeline-state.json" ) >/dev/null 2>&1
_p="$(cat "$PROMPT")"
# Then — it is pointed at a copy of the patch in its stage scratch (#2660)
_named="$(grep -oE "$NSC/[A-Za-z0-9_./-]+" <<< "$_p" || true)"
_named="${_named%%$'\n'*}"; _named="${_named%.}"
assert_contains "[L6] the judge is pointed at the patch file" "$_named" "$NSC/"
assert_eq "[L6] ...which holds the round's patch" "$(cat "$NIN/diff.patch")" "$(cat "$_named" 2>/dev/null)"
assert_contains "[L6] ...and told the files in it" "$_p" "p.sh"
if [[ "$_p" == *PATCH_LINE_ADDED* ]]; then assert_fail "[L6] ...and the patch is not pasted in" "it is"
else assert_pass "[L6] ...and the patch is not pasted in"; fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
