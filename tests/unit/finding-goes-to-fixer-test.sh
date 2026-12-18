#!/usr/bin/env bash
# tests/unit/finding-goes-to-fixer-test.sh — a finding reaches the stages that
# can fix it, once (#2491, ADR-067 §1 §3, ADR-021 §2).
#
# Why: on #1805 run 42439063480
# - every lens finding about code went to test-author too, under the one topic
#   code-findings, and it answered the same 11 findings "not mine", "wrong" and
#   "done" across three tries, though it can change none of that code;
# - each one reached it twice: as a numbered finding, and again in the lens's
#   summary, which lists every finding;
# - test-author's check found the test could not meet DSCMBR-1's Given, which
#   only design can rewrite, but design takes requirement-findings and the
#   check's findings were code-findings: design could never have been shown it.
#
# F1 [change] a lens finding the code must fix reaches build, not test-author
# F2 [change] one a test must fix reaches test-author (#2569: and not build)
# F3 [change] test-author and build are shown each lens finding once: the
#             lens's summary, verdict file and replies reach no stage
# (#2679: a lens's findings are records, routed by the kinds that must change;
#  audit B: a stage is shown them in Previous work, by their ids, as its
#  take reads them — one router)
# F4 [change] (#2569, reverses #2491) test-author's check finding is a test's
#             to fix: design is not shown it; one test-author cannot fix is
#             raised as a record about design's (ADR-077; the hand-off is gone)
#
# #1805 run 42523805245: two topics each carried two kinds of item, so a finding
# reached a stage that could not fix it.
# - `change` was the diff and the lens findings the code must fix: issue-acceptance
#   takes `change` for the diff, was shown all 12 lens findings, and answered them;
# - `requirement-findings` was what the code does not meet and what test-author's
#   check found wrong in a test: build was shown "DSFRSH-2's test never asserts no
#   stage.skip", a test only test-author may edit.
# F5 [change] a finding the code must fix (lens, or a failing file) reaches
#             build only: not issue-acceptance (#2677: a failing file is one of
#             test's records, shown to the stages that see findings)
# F6 [change] test-author's check finding is not shown to build; [guard] it still
#             reaches test-author
#
# #1805 run 43093018140: issue-acceptance's unasked edits to 5 test files went to
# build only, which may not change a test; test-author was never shown them.
# F7 [change] an unasked part in a test file reaches test-author (#2523); one
#             in any other file still does not
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a finding reaches the stages that can fix it, once (#2491)"
setup_test_env "finding-goes-to-fixer"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT 2>/dev/null || true
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"

# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" 2>/dev/null

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 \
    || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART"
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1

# The lens's files, written by the lens itself (#1799): its model answers with
# one finding the code must fix and one a test must fix.
printf 'diff --git a/a.sh b/a.sh\n+x=1\n' > "$ART/diff.patch"
zb_test_change_record "$ART" > /dev/null
printf 'scope: all\n' > "$TEST_TEMP_DIR/scope-manifest.md"
_f() { printf '{"accepted_if":"the change no longer does this","trigger":"a caller passes this on a normal run","quote":"x=1","file":"a.sh","category":"x","severity":"high","line":1,"message":"%s","introduced":true,"fix":"%s"}' "$1" "$2"; }
_FINDINGS="[$(_f "CODE-FIX the read is unchecked" code),$(_f "TEST-FIX the test sets a value the engine never writes" test)]"
zb_test_model _t_model; _t_model() { zb_test_lens_check_answer "$2" && return 0; zb_test_lens_lines "{\"score\":3,\"findings\":$_FINDINGS}" "$2"; return 0; }
_TPL_STAGE_FAIL_ON_lens_correctness="medium high critical" ZBUILD_CURRENT_STAGE=lens-correctness \
    _review_lens_run_inner correctness "$TEST_TEMP_DIR/scope-manifest.md" "$ART/diff.patch" "$ART/lens-correctness-output.json" "$ART" >/dev/null 2>&1 || true
_update_stage_status "$STATE/pipeline-state.json" review_lenses complete

assert_not_contains() {
    if grep -qF -- "$3" <<< "$2" 2>/dev/null; then assert_fail "$1" "output unexpectedly has: $3"; else assert_pass "$1"; fi
}
# A stage summary's own heading line: "## <stage> — <verdict>" (stage_summary_write).
assert_no_summary() {
    if grep -qE -- "^## $3 — " <<< "$2" 2>/dev/null; then assert_fail "$1" "a summary heading for $3 is shown"; else assert_pass "$1"; fi
}
_pw() {   # <stage> — its Previous work, from the index the engine writes for it
    local idx; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"
    _stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" ""
}
_n() { grep -cF -- "$2" <<< "$1" || true; }
TA="$(_pw test-author)"
BUILD="$(_pw build)"

# ── F1 / F2 ──────────────────────────────────────────────────────────────────
print_test_section "F1/F2: each lens finding goes by what fixes it"
assert_contains "[F1] build is shown the finding the code must fix" "$BUILD" "CODE-FIX the read is unchecked"
assert_not_contains "[F1] ...and test-author is not" "$TA" "CODE-FIX"
assert_contains "[F2] test-author is shown the finding a test must fix" "$TA" "(opened by lens-correctness): TEST-FIX the test sets a value the engine never writes"
# #2679: by its id, under the correctness lens's prefix (LC).
assert_contains "[F2] ...as the lens's finding, by its id" "$TA" "- LCF001-1 (opened by lens-correctness)"
assert_not_contains "[F2] ...and build is not (#2569)" "$BUILD" "TEST-FIX"

# ── F3 ───────────────────────────────────────────────────────────────────────
print_test_section "F3: once each"
assert_eq "[F3] test-author is shown the test finding once" "1" "$(_n "$TA" "TEST-FIX")"
assert_eq "[F3] build is shown the code finding once" "1" "$(_n "$BUILD" "CODE-FIX")"
assert_no_summary "[F3] the lens's summary reaches no stage" "$BUILD" "lens-correctness"
assert_not_contains "[F3] ...nor its replies" "$BUILD" "lens-correctness-reply.txt"

# ── F4 ───────────────────────────────────────────────────────────────────────
print_test_section "F4: design is not shown what test-author's check found (#2569)"
# Its check's finding is its record, by test-author's own writer (ADR-077).
(
    # shellcheck source=../../plugins/agent/test-author/lib/records.sh
    source "$REPO_ROOT/plugins/agent/test-author/lib/records.sh"
    declare -A _TA_REC_FILE=()
    _TA_REC_LINES=("test"$'\x1f'"DSCMBR-1: the Given says in-progress; the engine writes aborted")
    ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1 ZBUILD_CURRENT_STAGE=test-author _ta_records_write "$ART" add
) >/dev/null 2>&1
stage_result_write "$ART/test-author-output.json" unusable "1 finding about its assertions is open" >/dev/null
_update_stage_status "$STATE/pipeline-state.json" test-author complete
assert_not_contains "[F4] design is not shown test-author's check finding" "$(_pw design)" \
    "DSCMBR-1: the Given says in-progress"

# ── F5 ───────────────────────────────────────────────────────────────────────
print_test_section "F5: a finding the code must fix reaches build only (#1805 run 42523805245)"
IA="$(_pw issue-acceptance)"
assert_not_contains "[F5] issue-acceptance is not shown the lens finding the code must fix" "$IA" "CODE-FIX"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
_test_write_result "$ART/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"lib/other.sh","reason":"OTHER-FILE fails: not one of the design test files","points_at":[],"checks":[]}]' >/dev/null 2>&1
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1 _test_records_write test "$ART" "$ART/test-output.json"
_update_stage_status "$STATE/pipeline-state.json" test complete
assert_contains "[F5] build is shown a failing file" "$(_pw build)" "OTHER-FILE fails"
assert_not_contains "[F5] ...and issue-acceptance is not" "$(_pw issue-acceptance)" "OTHER-FILE fails"

# ── F6 ───────────────────────────────────────────────────────────────────────
print_test_section "F6: test-author's check finding goes to test-author, not build"
assert_not_contains "[F6] build is not shown test-author's check finding" "$(_pw build)" "DSCMBR-1: the Given says in-progress"
assert_contains "[F6] test-author is shown it" "$(_pw test-author)" "DSCMBR-1: the Given says in-progress"

# ── F7 ───────────────────────────────────────────────────────────────────────
print_test_section "F7: an unasked part in a test file reaches test-author (#2523)"
# #2679: issue-acceptance's unasked findings, as its records writer keeps them;
# the kind each names (test for one in a test file) is issue-acceptance's
# own rule, tested in tests/unit/issue-acceptance-test.sh UT1.
zb_rec_new_v _f7 "$ART/issue-acceptance-output.json" issue-acceptance finding IATEST "UNASKED-TEST shown as code" '{"type":"unasked","about": "DSSTEP-1", "fix": "test","quote":"tests/unit/r-test.sh | assert_eq x y"}' >/dev/null
zb_rec_new_v _f7 "$ART/issue-acceptance-output.json" issue-acceptance finding IACODE "UNASKED_CODE=1" '{"type":"unasked","about": "DSSTEP-1", "fix": "change","quote":"lib/r.sh | UNASKED_CODE=1"}' >/dev/null
_update_stage_status "$STATE/pipeline-state.json" issue-acceptance complete
TA7="$(_pw test-author)"
assert_contains "[F7] test-author is shown the unasked part in a test file" "$TA7" "UNASKED-TEST shown as code"
assert_not_contains "[F7] ...and not the one in another file" "$TA7" "UNASKED_CODE=1"
assert_contains "[F7] build is still shown the one in another file" "$(_pw build)" "UNASKED_CODE=1"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
