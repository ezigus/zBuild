#!/usr/bin/env bash
# tests/unit/status-row-findings-test.sh — a row for a try that did not pass
# says what failed (ADR-064 §4, amended 2026-11-06, #2476).
#
# Why: on #1805 run 42127743259 a failing design try's row read "the design fails
# 2 check(s)" and, folded, "The findings are in design's result. This try is
# kept as the working copy…"; test-author's read "8 finding(s) about its
# assertions are open — the next try fixes them". Nothing said what failed:
# since #2470 the findings live in the stage's result only, and the row was
# built from the summary only. The row is for the person reading the issue.
#
# W1 [change] a try that did not pass, whose result holds findings: the row's
#             line says how many (#2480: not the first finding, which the folded
#             list repeated); the folded part lists every finding once; nothing
#             of the summary is shown
# W2 [change] a map member (a lens) reads its own result, named on its event,
#             and a lens's finding is its message and file
# W3 [guard]  a try that did not pass and has no findings shows its summary
# W4 [guard]  a try that passed shows its summary, whatever its result holds
# W5 [change] #2480: findings with a severity are counted by it
# W6 [change] #2480: one finding of several lines: its first line heads the row,
#             the rest is folded, and the first line is not said twice
# W8 [change] several findings without a severity: the row's line names the
#             requirement or SPEC each is about, as the run's rows did not
#             ("what failed: 2 findings", #1805 run 42293991602)
# W7 [change] #2480: a try run again because its result held findings shows
#             the records' word, not `unusable` (test-author's own label for
#             "my check found something", #2460; audit C4: its own fail is
#             never shown); one with no findings stays unusable
# W9 [change] a stage that writes its findings to more than one result (the
#             test stage: the suite's, and the acceptance check's) shows every
#             finding its try wrote — on #1722 run 45872552515 the test row said
#             "9 findings" of the 10 it routed, missing the acceptance check's
#             (ADR-064 §4, amended by #2627); a finding's routed copy (an output
#             by topic, with no outcome) is not read, so it is listed once;
#             #2677: the suite's findings are records, drawn in the row with R6
# W10 [change] a result an earlier run of the stage wrote — the acceptance
#             check's, from before this try started — is not shown
#             (stage_result_is_current, ADR-068 §8)
# W11 [change] (review) a result that does not parse — cut short, being
#             written — is left out; the stage's other findings are still shown
# W12 [change] (review) an extra result that passed is not shown, as
#             open_items_json reads a check's result
# (audit C4, 2026-12-13: a result's findings read "found:", never "what
#             failed" — the row's word is the records', ADR-064 §4)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a row for a try that did not pass says what failed (#2476)"
setup_test_env "status-row-findings"
# The run's stages, so its records files are known (audit C2: never any *-records.json).
export ZBUILD_INPUTS_FLOW="build test"

# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"

S="$TEST_TEMP_DIR/state"; A="$S/artifacts"; mkdir -p "$A"
_row() {   # <seq> <stage> <verdict> [extra-json]
    jq -cn --arg q "$1" --arg s "$2" --arg v "$3" --argjson x "${4:-{\}}" \
        '{key:$q, seq:$q, stage:$s, kind:"agent", started_ts:"2026-11-06T12:00:00.000Z",
          ended_ts:"2026-11-06T12:05:00.000Z", verdict:$v, rc:null} + $x'
}

# The stage's own writers make its files (#1799): the result with its findings,
# the summary with the boilerplate the row must no longer show.
stage_result_write "$A/judge-result.json" unusable "the design fails 2 of its checks" \
    "{\"findings\": $(printf '%s\n' \
        "SKIP-1 Then 1 is not asserted: the test checks the file, not the run" \
        $'BNDY-1 describes what a file contains\x1e  Given: a test file' | stage_findings_json)}"
stage_summary_write "$A/judge-summary.md" judge fail "the design fails 2 check(s)" \
    "The findings are in design's result. This try is kept as the working copy for the next run; design.md is unchanged."

# ── W1 ───────────────────────────────────────────────────────────────────────
w1="$(rsc_render_row "$S" "$(_row 3.1.1.1.1 judge unusable)")"
assert_eq "[W1] the row's line names what failed" "found: \`SKIP-1\`, \`BNDY-1\`" "$(sed -n 1p <<< "$w1" | sed 's/.* — //')"
assert_contains "[W1] the folded part lists every finding" "$w1" "BNDY-1 describes what a file contains"
assert_eq "[W1] …each once" "1" "$(grep -c "SKIP-1 Then 1 is not asserted" <<< "$w1")"
if grep -qF "working copy" <<< "$w1" || grep -qF "fails 2 check(s)" <<< "$w1"; then
    assert_fail "[W1] nothing of the summary is shown" "$w1"
else
    assert_pass "[W1] nothing of the summary is shown"
fi

# ── W2 ───────────────────────────────────────────────────────────────────────
printf '%s\n' '{"lens":"correctness","findings":[{"file":"core/x.sh","line":12,"severity":"high","message":"the loop never ends","introduced":true,"fix":"code"}]}' \
    > "$A/lens-correctness.json"
stage_result_add "$A/lens-correctness.json" fail "the correctness lens found a high problem the change introduced"
stage_summary_write "$A/lens-correctness-summary.md" lens-correctness fail "reviewed the change — 1 finding(s), score 40" "- artifact: lens-correctness.json"
w2="$(rsc_render_row "$S" "$(_row 3.2.1 review_lenses.correctness fail \
    "{\"member\":true,\"summary_path\":\"$A/lens-correctness-summary.md\",\"result_path\":\"$A/lens-correctness.json\"}")")"
assert_contains "[W2] a lens row says what it found, and where" "$w2" "found: high: the loop never ends (core/x.sh:12)"

# ── W3 ───────────────────────────────────────────────────────────────────────
stage_result_write "$A/quiet-result.json" timed_out "the model call ran out of time"
stage_summary_write "$A/quiet-summary.md" quiet timed_out "ran out of time after reading 40 files"
assert_contains "[W3] no findings: the summary as before" \
    "$(rsc_render_row "$S" "$(_row 4 quiet timed_out)")" "ran out of time after reading 40 files"

# ── W4 ───────────────────────────────────────────────────────────────────────
stage_result_write "$A/fine-result.json" pass "ok" '{"findings":[{"n":1,"text":"an advisory note"}]}'
stage_summary_write "$A/fine-summary.md" fine pass "wrote tests for LOOP-1 and KEEP-1"
w4="$(rsc_render_row "$S" "$(_row 5 fine pass)")"
assert_contains "[W4] a pass row shows its summary" "$w4" "wrote tests for LOOP-1 and KEEP-1"
if grep -qF "what failed" <<< "$w4"; then assert_fail "[W4] …and never says what failed" "$w4"
else assert_pass "[W4] …and never says what failed"; fi

# ── W8 ───────────────────────────────────────────────────────────────────────
# The words of #1805 run 42293991602's issue-acceptance and test findings.
stage_result_write "$A/issue-acceptance-result.json" fail "2 requirements not met" "{\"findings\":$(printf '%s\n' \
        'The issue requires this and the change does not meet it: LOOP-1: `_cycle_iter_dispatch` has no code to skip cycle members already marked complete' \
        'The issue requires this and the change does not meet it: GUAR-2: The FRSH-2 third assertion added in this DIFF asserts `_frsh2_cycled_starts==1`' | stage_findings_json)}"
w8="$(rsc_render_row "$S" "$(_row 3.1.1.1.5 issue-acceptance fail)")"
assert_eq "[W8] the line names each requirement not met" "found: \`LOOP-1\`, \`GUAR-2\`" "$(sed -n 1p <<< "$w8" | sed 's/.* — //')"
stage_result_write "$A/test-result.json" fail "2 files fail" "{\"findings\":$(printf '%s\n' \
        'tests/integration/resume-loop-state-test.sh fails: ✗ `[#1805/CMBR-1]` no stage.start for build in iter 2 — expected: 0, got: 1' \
        'tests/integration/resume-rehydrate-test.sh fails: ✗ `[#1805/FRSH-2]` fresh run cycle member emits exactly one stage.start — expected: 1, got: 0' | stage_findings_json)}"
w8t="$(rsc_render_row "$S" "$(_row 3.1.1.1.4 test fail)")"
assert_eq "[W8] …and the SPEC each failing test is for" "found: \`CMBR-1\`, \`FRSH-2\`" "$(sed -n 1p <<< "$w8t" | sed 's/.* — //')"
stage_result_write "$A/note-result.json" fail "2 problems" "{\"findings\":$(printf '%s\n' 'the build left a temp file' 'the build log is empty' | stage_findings_json)}"
w8n="$(rsc_render_row "$S" "$(_row 3.1.1.1.3 note fail)")"
assert_eq "[W8] findings naming no id are counted" "found: 2 findings" "$(sed -n 1p <<< "$w8n" | sed 's/.* — //')"

# #2482: ids carry their stage's prefix; the row names them whole.
stage_result_write "$A/issue-acceptance-result.json" fail "2 requirements not met" "{\"findings\":$(printf '%s\n' \
        'The issue requires this and the change does not meet it: RQLOOP-1: no skip' \
        'The issue requires this and the change does not meet it: RQGUAR-2: a second start' | stage_findings_json)}"
w8p="$(rsc_render_row "$S" "$(_row 3.1.1.1.5 issue-acceptance fail)")"
assert_eq "[W8] …a prefixed id is named whole" "found: \`RQLOOP-1\`, \`RQGUAR-2\`" "$(sed -n 1p <<< "$w8p" | sed 's/.* — //')"

# ── W5 ───────────────────────────────────────────────────────────────────────
printf '%s\n' '{"lens":"sre","findings":[{"file":"a.sh","severity":"medium","message":"M-ONE"},{"file":"a.sh","severity":"high","message":"H-ONE"},{"file":"a.sh","severity":"medium","message":"M-TWO"}]}' \
    > "$A/lens-sre.json"
stage_result_add "$A/lens-sre.json" fail "the sre lens found a high problem"
w5="$(rsc_render_row "$S" "$(_row 3.2.6 review_lenses.sre fail "{\"member\":true,\"result_path\":\"$A/lens-sre.json\"}")")"
assert_contains "[W5] findings are counted by severity, highest first" "$w5" "found: 3 findings: 1 high, 2 medium"
assert_eq "[W5] …and each is listed once" "1" "$(grep -c "M-ONE" <<< "$w5")"

# ── W6 ───────────────────────────────────────────────────────────────────────
stage_result_write "$A/ta-result.json" unusable "its own check found 1 SPEC to fix" \
    "{\"findings\": $(printf '%s\n' $'ENTR-1 Given: the test never puts the state under runs/x\x1eENTR-1[code]: the paths restore\x1e  Given: a run is interrupted [FIX IN TEST: …]' | stage_findings_json)}"
w6="$(rsc_render_row "$S" "$(_row 3.2.1.2.2 ta unusable)")"
assert_contains "[W6] one finding: its first line heads the row" "$w6" "found: ENTR-1 Given: the test never puts the state under runs/x"
assert_contains "[W6] …the rest is folded" "$w6" "ENTR-1[code]: the paths restore"
assert_eq "[W6] …and the first line is said once" "1" "$(grep -c "the test never puts the state" <<< "$w6")"

# ── W7 ───────────────────────────────────────────────────────────────────────
assert_contains "[W7] a try run again for its findings shows the records' word (audit C4)" "$w6" "· **finished** —"
stage_result_write "$A/noread-result.json" unusable "the reply could not be read"
stage_summary_write "$A/noread-summary.md" noread unusable "the judge's reply had no line for LOOP-1"
assert_contains "[W7] …one with no findings stays unusable" "$(rsc_render_row "$S" "$(_row 6 noread unusable)")" "· **unusable** —"

# ── W9 ───────────────────────────────────────────────────────────────────────
# The test stage's own writers (#1799): the suite's finding routed as test's own
# check routes it, the acceptance check's as acceptance-check.sh does.
# shellcheck source=../../scripts/lib/stage-dispatch-mark.sh
source "$REPO_ROOT/scripts/lib/stage-dispatch-mark.sh"
# The runner's shell, which the status comment's loop runs in, has a stage's
# manifest and outputs to hand (core/pipeline/runner.sh sources these).
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
# ADR-078: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test
_suite() {   # <artifacts> <text> — the suite's failing result, by test's writer (#2677: its failures, no findings list)
    _test_write_result "$1/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
        "$(jq -cn --arg t "$2" '[{file: "tests/unit/a-test.sh", reason: $t, points_at: [], checks: []}]')" >/dev/null 2>&1
}
_gate() {   # <artifacts> <outcome> <text> — the acceptance check's result, by its own writer (#2677: its problems, no findings list)
    _ag_write_result "$1/acceptance-gate-result.json" "$2" "$3" \
        "$(jq -cn --arg t "$3" '{severity: "blocking", failures: ["wiring_not_on_path:plugins/x.sh"], problems: [{failure: "wiring_not_on_path:plugins/x.sh", fix: ["design"], why: $t}]}')"
}
_line1() { sed -n 1p <<< "$1" | sed 's/.* — //'; }
S9="$TEST_TEMP_DIR/state9"; A9="$S9/artifacts"; mkdir -p "$A9"
stage_dispatch_mark "$S9/pipeline-state.json" test
_suite "$A9" "tests/unit/a-test.sh fails: ✗ A1 the suite failure"
_gate "$A9" fail "plugins/x.sh is not changed by this change — name a file the change touches, or write WIRING: none"
w9="$(rsc_render_row "$S9" "$(_row 4.1.1.1.4 test fail)")"
# #2677: the suite's and the acceptance check's findings are test's records,
# drawn in the row with R6; with none kept the row gives the records' word,
# never the try's own fail (audit C4).
assert_contains "[W9] the row gives the records' word" "$w9" "**finished**"

# ── W10 ──────────────────────────────────────────────────────────────────────
# The acceptance check failed on an earlier run of the stage; this try only
# the suite ran.
S10="$TEST_TEMP_DIR/state10"; A10="$S10/artifacts"; mkdir -p "$A10"
_gate "$A10" fail "OLD-GATE-FINDING from the stage's earlier run"
touch -t 202001010000 "$A10/acceptance-gate-result.json"
stage_dispatch_mark "$S10/pipeline-state.json" test
_suite "$A10" "tests/unit/b-test.sh fails: ✗ B1 this try's failure"
w10="$(rsc_render_row "$S10" "$(_row 4.1.1.2.4 test fail)")"
if grep -qF "OLD-GATE-FINDING" <<< "$w10"; then assert_fail "[W10] the earlier run's result is not shown" "$w10"
else assert_pass "[W10] the earlier run's result is not shown"; fi

# ── W11 ──────────────────────────────────────────────────────────────────────
S11="$TEST_TEMP_DIR/state11"; A11="$S11/artifacts"; mkdir -p "$A11"
stage_dispatch_mark "$S11/pipeline-state.json" test
_suite "$A11" "tests/unit/c-test.sh fails: ✗ C1 the suite failure"
_gate "$A11" fail "GATE-C1 the acceptance check's finding"
# A third declared output, cut short while it was being written.
printf '%s' '{"result_contract":3,"outcome":"fail","reason":"x","data":{"findings":[{"n":1,"text":"cut sh' > "$A11/acceptance-gate-test-result.json"
w11="$(rsc_render_row "$S11" "$(_row 4.1.1.1.4 test fail)")"
if grep -qF "cut sh" <<< "$w11"; then assert_fail "[W11] ...the cut-short one is not shown" "$w11"; else assert_pass "[W11] ...the cut-short one is not shown"; fi

# ── W12 ──────────────────────────────────────────────────────────────────────
S12="$TEST_TEMP_DIR/state12"; A12="$S12/artifacts"; mkdir -p "$A12"
stage_dispatch_mark "$S12/pipeline-state.json" test
_suite "$A12" "tests/unit/d-test.sh fails: ✗ D1 the suite failure"
_gate "$A12" pass "ADVISORY-NOTE the acceptance check passed with"
w12="$(rsc_render_row "$S12" "$(_row 4.1.1.1.4 test fail)")"
if grep -qF "ADVISORY-NOTE" <<< "$w12"; then assert_fail "[W12] an extra result that passed is not shown" "$w12"
else assert_pass "[W12] an extra result that passed is not shown"; fi

# ── W13 ──────────────────────────────────────────────────────────────────────
# W13 (#2677 R6): test's row shows its open findings, drawn from its records:
# each by its id once the saved copy holds it, a new one as a new finding; a
# closed one is not in it.
S13="$TEST_TEMP_DIR/state13"; A13="$S13/artifacts"; mkdir -p "$A13"
stage_dispatch_mark "$S13/pipeline-state.json" test
_test_write_result "$A13/test-results.json" fail exited 1 0 2 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/g-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"ROW-OPEN","detail":"found 1"},{"check":"ROW-GONE","detail":""}]}]' >/dev/null 2>&1
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
# The change a test finding is about (audit D5/F22).
zb_test_change_record "$A13" core/x.sh > /dev/null
ZBUILD_RUN_ID=r13 ZBUILD_STAGE_TRY=1 _test_records_write test "$A13" "$A13/test-results.json"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
_artifact_persist_keep_saved "$S13"
ZBUILD_RUN_ID=r13 ZBUILD_STAGE_TRY=1 zb_rec_move "$A13/test-records.json" test TEGXX-2 closed
ZBUILD_RUN_ID=r13 ZBUILD_STAGE_TRY=1 zb_rec_new_v _id "$A13/test-records.json" test finding TEGXX "ROW-NEW"
w13="$(rsc_render_row "$S13" "$(_row 4.1.1.1.4 test fail)")"
assert_contains "[W13] the row names test's open finding, by its id once saved" "$w13" "TEGXX-1"
assert_contains "[W13] ...with what it is" "$w13" "ROW-OPEN"
assert_contains "[W13] ...a finding no saved copy holds as a new finding" "$w13" "new finding"
if [[ "$w13" == *"ROW-GONE"* ]]; then assert_fail "[W13] a closed finding is not in the row" "$w13"; else assert_pass "[W13] a closed finding is not in the row"; fi
if [[ "$w13" == *"TEGXX-3"* ]]; then assert_fail "[W13] an unsaved id is never shown" "$w13"; else assert_pass "[W13] an unsaved id is never shown"; fi

# ── W14 ──────────────────────────────────────────────────────────────────────
# W14 (#2677 R6): a row is frozen once its try ends, so it never freezes a
# finding the saved copy does not hold yet: drawn before the save it says
# "new finding", and once the save lands it names the id.
S14="$TEST_TEMP_DIR/state14"; A14="$S14/artifacts"; mkdir -p "$A14"
stage_dispatch_mark "$S14/pipeline-state.json" test
_test_write_result "$A14/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/g-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"ROW-LATE","detail":"found 1"}]}]' >/dev/null 2>&1
zb_test_change_record "$A14" core/x.sh > /dev/null
ZBUILD_RUN_ID=r14 ZBUILD_STAGE_TRY=1 _test_records_write test "$A14" "$A14/test-results.json"
_rsc_snapshot_load "$S14" r14
# Drawn in this shell (no subshell), as the comment draws each tick, so the
# first draw's freeze is what the second one sees.
r14="$(_row 4.1.1.1.4 test fail)"
rsc_render_row "$S14" "$r14" > "$S14/w14a"
_artifact_persist_keep_saved "$S14"
rsc_render_row "$S14" "$r14" > "$S14/w14b"
w14a="$(<"$S14/w14a")"; w14b="$(<"$S14/w14b")"
assert_contains "[W14] before the save the row says new finding" "$w14a" "new finding"
assert_contains "[W14] ...and once the save lands it names the id: it never froze the unsaved form" "$w14b" "TEGXX-1"

# ── W15 ──────────────────────────────────────────────────────────────────────
# W15 (audit C2, ADR-077): the records drawn are the run's records files — the
# outputs a stage of the run declares records.json@2 — never any file named
# *-records.json: one no stage of the run declares is not drawn.
S15="$TEST_TEMP_DIR/state15"; A15="$S15/artifacts"; mkdir -p "$A15"
stage_dispatch_mark "$S15/pipeline-state.json" test
_test_write_result "$A15/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/g-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"ROW-OWN","detail":"found 1"}]}]' >/dev/null 2>&1
zb_test_change_record "$A15" core/x.sh > /dev/null
ZBUILD_RUN_ID=r15 ZBUILD_STAGE_TRY=1 _test_records_write test "$A15" "$A15/test-results.json"
ZBUILD_RUN_ID=r15 ZBUILD_STAGE_TRY=1 zb_rec_new_v _id "$A15/stray-records.json" test finding TEGXX "ROW-STRAY"
w15="$(rsc_render_row "$S15" "$(_row 4.1.1.1.4 test fail)")"
assert_contains "[W15] the row names test's own records file's finding" "$w15" "ROW-OWN"
if [[ "$w15" == *"ROW-STRAY"* ]]; then assert_fail "[W15] a *-records.json no stage of the run declares is not drawn" "$w15"; else assert_pass "[W15] a *-records.json no stage of the run declares is not drawn"; fi

# ── W16 ──────────────────────────────────────────────────────────────────────
# W16 (audit D-2 review): read after the runner exits (the workflow's closing
# comment), with no stage list in the environment, the run's stages are the
# ones its state names: the records files are still found.
source "$REPO_ROOT/core/state/resume.sh"; source "$REPO_ROOT/core/pipeline/state_helpers.sh"
init_state "$S15/pipeline-state.json" r15 7 >/dev/null 2>&1
_update_stage_status "$S15/pipeline-state.json" build complete
_update_stage_status "$S15/pipeline-state.json" test complete
w16="$( unset ZBUILD_INPUTS_FLOW; rsc_render_row "$S15" "$(_row 4.1.1.1.4 test fail)" )"
assert_contains "[W16] with no stage list given, the row still names the run's records" "$w16" "ROW-OWN"

print_test_results
exit $((FAIL > 0))
