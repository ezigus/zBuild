#!/usr/bin/env bash
# tests/unit/run-stop-names-blocker-test.sh — the end of every run says why it
# stopped, naming the blocker, and its open items include every stage's failed
# checks (#2586 R7; ADR-064 §4, ADR-068 §8).
#
# Why: #2532 run 45017980554 ended `out_of_tries:build_test_cycle`. The status
# comment's header showed no stop line, the completion comment said only
# "build_test_cycle found no way forward in its tries", and the open items
# missed build's unfinished step and the failing test: they were read only from
# `*-result.json` files, and build's result is build-summary.json, the test
# stage's test-results.json.
#
# B1 [change] build's result (build-summary.json) that did not pass is an open
#             item: its finding, by its id
# B2 [change] the test stage's open findings are items, each by its record's
#             id once a saved copy holds it, else as a new finding (#2677 R6);
#             its result adds no item of its own beside them
# B3 [guard]  a stage whose findings travel in its own `<name>-*-result.json`
#             files is read through those: its own `<name>.json` adds nothing
# B4 [guard]  a passing result named otherwise is no open item
# B5 [change] the status header of a run that ended says why — the end words —
#             and names each blocker by its id, with no aborted event
# B6 [guard]  a running run's header names no blocker
# B8 [change] (audit C1) with the run's template known, the status comment's
#             line for an open finding names the stages it waits on
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the end of a run says why it stopped and names the blocker (#2586)"
setup_test_env "run-stop-names-blocker"
# The run's stages, so its records files are known (audit C2: never any *-records.json).
export ZBUILD_INPUTS_FLOW="hydrate intake build test test-author lens-correctness lens-sre"

# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"

S="$TEST_TEMP_DIR/s"; A="$S/artifacts"; mkdir -p "$A"
# Each result by the engine's writer, as the run left them.
stage_result_write "$A/build-summary.json" unusable "design_steps_not_done" \
    '{"findings":[{"n":1,"id":"BUFND-35","text":"step 2: your reason it is not needed does not hold: the guard misses the two-line form — ACCEPTED IF: the guard fails on either form"}]}' >/dev/null
# #2677: test's result keeps its failures and no findings list (its findings
# are records, drawn for people with R6), as test's writer writes it.
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
# ADR-078: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test
_test_write_result "$A/test-results.json" fail exited 1 950 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/integration/claim-release-on-exit-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"[C7] the claim is released","detail":"expected 0, got 1"}]}]' >/dev/null 2>&1
# test's records, by test's writer; the run then saves its state (the saved copy).
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
# The change a test finding is about (audit D5/F22).
zb_test_change_record "$A" core/x.sh > /dev/null
ZBUILD_RUN_ID=r-2586 ZBUILD_STAGE_TRY=1 _test_records_write test "$A" "$A/test-results.json"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
_artifact_persist_keep_saved "$S"
stage_result_write "$A/lens-red-team.json" fail "2 findings" \
    '{"findings":[{"n":1,"text":"LENS PRIMARY TEXT"}]}' >/dev/null
stage_result_write "$A/lens-red-team-code-result.json" fail "2 findings" \
    '{"findings":[{"n":1,"id":"RLREDTEAM-4","text":"the two-line pattern passes the guard"}]}' >/dev/null
stage_result_write "$A/design-verdict.json" pass "the design holds" \
    '{"findings":[{"n":1,"text":"PASSING DESIGN TEXT"}]}' >/dev/null

_md="$(open_items_markdown "$S")"
print_test_section "B1-B4, B8: every stage's failed checks"
assert_contains "[B1] build's unfinished step is an open item, by its id" "$_md" "**BUFND-35** (opened by build)"
assert_contains "[B2] test's open finding is an item, by its record's id once saved" "$_md" \
    "**TECLAI-1** (opened by test): tests/integration/claim-release-on-exit-test.sh fails:"
assert_contains "[B2] ...its quote (the file and the check), then why it failed, escaped for GitHub (audit A2)" "$_md" \
    "tests/integration/claim-release-on-exit-test.sh \\| \\[C7\\] the claim is released — expected 0, got 1"
assert_contains "[B3] the lens's routed finding is listed" "$_md" "RLREDTEAM-4"
assert_eq "[B3] ...its own lens-<id>.json adds nothing" "0" "$(grep -c 'LENS PRIMARY TEXT' <<< "$_md" || true)"
assert_eq "[B4] a passing result named otherwise is no item" "0" "$(grep -c 'PASSING DESIGN TEXT' <<< "$_md" || true)"
assert_eq "[B1-B3] four open items: the change waits on the test finding about it" "4" "$(open_items_count "$S")"
assert_eq "[B7] test's result adds no item beside its findings" "0" "$(grep -c '\*\*test\*\*' <<< "$_md" || true)"

# B8 (audit C1): with the run's template known, the status comment's line for
# an open finding names the stages it waits on: the ones it is meant for, by
# the done rule.
_md8="$( unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS _RSC_DONE_SD
    export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
    source "$REPO_ROOT/core/pipeline/template.sh"; load_template "$REPO_ROOT/config/templates/simple.yaml" > /dev/null 2>&1
    _l8=""; rsc_records_v _l8 "$S" test; printf '%s' "$_l8" )"
assert_contains "[B8] the status comment's line for the open finding names the stage it waits on" "$(grep 'TECLAI-1' <<< "$_md8" || true)" "(waits on test-author, build)"

print_test_section "B5-B6: the header says why, and names the blocker"
export ZBUILD_EVENTS_JSONL="$S/events.jsonl" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
: > "$ZBUILD_EVENTS_JSONL"
eb_emit_event "pipeline.start" "run_id=r-2586" "issue=2586" >/dev/null 2>&1
_run="$(ZBUILD_STATUS_NOW=2026-11-22T12:00:00Z rsc_render_body "$ZBUILD_EVENTS_JSONL" "$S")"
_meta_run="$(grep -m1 '^engine ' <<< "$_run")"
if [[ "$_meta_run" == *"blocked by"* ]]; then assert_fail "[B6] a running run's header names no blocker" "$_meta_run"
else assert_pass "[B6] a running run's header names no blocker"; fi
eb_emit_event "pipeline.end" "status=failed" "cycle=delivery_loop" "reason=out_of_tries:build_test_cycle" >/dev/null 2>&1
_b="$(ZBUILD_STATUS_NOW=2026-11-22T13:00:00Z rsc_render_body "$ZBUILD_EVENTS_JSONL" "$S")"
_meta="$(grep -m1 '^engine ' <<< "$_b")"
assert_contains "[B5] the header line says why the run stopped" "$_meta" "stopped: build_test_cycle found no way forward in its tries"
assert_contains "[B5] ...and names each blocker by its id, test's by its record's id (#2677 R6)" "$_meta" "blocked by BUFND-35 (build), RLREDTEAM-4 (lens-red-team-code), BUWORK-1 (build), TECLAI-1 (test)"

# ── B10 ──────────────────────────────────────────────────────────────────────
# B10 (#2677 R6): a record's text is shown whole whatever it holds: brackets
# never split it, a state word in it never hides it, and it is escaped for
# GitHub (no mention, no link).
ZBUILD_RUN_ID=r-2586 ZBUILD_STAGE_TRY=2 zb_rec_new_v _b10a "$A/test-records.json" test finding TECLAI "alpha [wip] beta"
ZBUILD_RUN_ID=r-2586 ZBUILD_STAGE_TRY=2 zb_rec_new_v _b10b "$A/test-records.json" test finding TECLAI "still open [closed] here @octocat [x](http://evil.example)"
_artifact_persist_keep_saved "$S"
_j="$(open_items_json "$S")"; _md="$(open_items_markdown "$S")"
assert_eq "[B10] brackets in a record's text never split it: its id is its ref" "yes" \
    "$(jq -r --arg id "$_b10a" '[.[] | select(.ref == $id and (.text | test("alpha.*wip.*beta")))] | if length == 1 then "yes" else "no" end' <<< "$_j")"
assert_eq "[B10] a closed state's word in an open record's text never hides it" "yes" \
    "$(jq -r --arg id "$_b10b" '[.[] | select(.ref == $id)] | if length == 1 then "yes" else "no" end' <<< "$_j")"
if [[ "$_md" == *"@octocat"* || "$_md" == *"[x](http"* ]]; then assert_fail "[B10] a record's text is escaped for GitHub: no mention, no link" "$_md"; else assert_pass "[B10] a record's text is escaped for GitHub: no mention, no link"; fi

# ── B9 ───────────────────────────────────────────────────────────────────────
# B9 (#2677 R6): a finding the saved copy does not hold yet (it holds others)
# is shown as a new finding, never by an id the next run might give again.
ZBUILD_RUN_ID=r-2586 ZBUILD_STAGE_TRY=3 zb_rec_new_v _id "$A/test-records.json" test finding TECLAI "UNSAVED-ONE"
_md="$(open_items_markdown "$S")"
assert_contains "[B9] a finding the saved copy does not hold is a new finding" "$_md" "**new finding** (opened by test): UNSAVED-ONE"
assert_eq "[B9] ...its id not shown" "0" "$(grep -c -- "$_id" <<< "$_md" || true)"
assert_contains "[B9] ...while the saved ones keep theirs" "$_md" "**TECLAI-1**"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
