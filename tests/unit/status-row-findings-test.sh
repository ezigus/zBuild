#!/usr/bin/env bash
# tests/unit/status-row-findings-test.sh — a row for a try that did not pass
# says what failed (ADR-064 §3, amended 2026-11-06, #2476).
#
# Why: on #1805 run 42127743259 a failing design try's row read "the design fails
# 2 check(s)" and, folded, "The findings are in design's result. This try is
# kept as the working copy…"; test-author's read "8 finding(s) about its
# assertions are open — the next try fixes them". Nothing said what failed:
# since #2470 the findings live in the stage's result only, and the row was
# built from the summary only. The row is for the person reading the issue.
#
# (W1, W2, W5, W6, W8, W10-W12 retired, audit D-2: no result holds a
#  findings list — a check's findings are its records, drawn by W13; W17)
# W3 [guard]  a try that did not pass and has no findings shows its summary
# W4 [guard]  a try that passed shows its summary, whatever its result holds
# W7 [change] #2480: a try with open records shows the records' word, not
#             `unusable` (audit C4: its own fail is never shown); one with
#             none stays unusable
# W9 [change] test's row, with no records kept, gives the records' word (#2677)
# W13-W16 [change] (#2677 R6, audit C2) test's row shows its open records
# W17 [change] (audit D-2) a row's findings are its records only: a findings
#             list in a result is never read
# W18 [change] (D-3, ADR-064 §3: its own pass or fail is never shown) a try
#             whose verdict is pass lists what it raised and is still open
# W19 [change] (D-3) a lens's row (a map member, given its result) lists the
#             lens's open records
# W20 [change] an open question only the issue's author can settle (its fix is
#             the issue's text) is flagged on its row, so it stands out: needs
#             you: edit the issue; a finding about the change is not
# W21 [change] a question closed is not flagged
# W22 [change] the questions section flags it the same way, in markdown and on
#             a terminal
# W23 [change] a question about a record of the issue's own words is flagged,
#             whatever its fix names
# W24 [change] a fix word is read as written, never as a file pattern: req*,
#             where a file named requirement is, is not flagged
# W25 [change] with no makers handed to it, the questions section works them
#             out from the run's template, and still flags
# W26 [change] an open finding only the issue's author can settle (its fix is
#             the issue text) is flagged the same as a question
# W27 [change] a finding is flagged by its fix alone: one about the issue's own
#             text whose fix is the change is not; only a question is flagged
#             by what it is about
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a row for a try that did not pass says what failed (#2476)"
setup_test_env "status-row-findings"
# The run's stages, so its records files are known (audit C2: never any *-output.json).
export ZBUILD_INPUTS_FLOW="build test"

# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"   # stage_summary_write

S="$TEST_TEMP_DIR/state"; A="$S/artifacts"; mkdir -p "$A"
_row() {   # <seq> <stage> <verdict> [extra-json]
    jq -cn --arg q "$1" --arg s "$2" --arg v "$3" --argjson x "${4:-{\}}" \
        '{key:$q, seq:$q, stage:$s, kind:"agent", started_ts:"2026-11-06T12:00:00.000Z",
          ended_ts:"2026-11-06T12:05:00.000Z", verdict:$v, rc:null} + $x'
}

# ── W3 ───────────────────────────────────────────────────────────────────────
stage_result_write "$A/quiet-output.json" timed_out "the model call ran out of time"
stage_summary_write "$A/quiet-summary.md" quiet timed_out "ran out of time after reading 40 files"
assert_contains "[W3] no findings: the summary as before" \
    "$(rsc_render_row "$S" "$(_row 4 quiet timed_out)")" "ran out of time after reading 40 files"

# ── W4 ───────────────────────────────────────────────────────────────────────
stage_result_write "$A/fine-output.json" pass "ok"
stage_summary_write "$A/fine-summary.md" fine pass "wrote tests for LOOP-1 and KEEP-1"
w4="$(rsc_render_row "$S" "$(_row 5 fine pass)")"
assert_contains "[W4] a pass row shows its summary" "$w4" "wrote tests for LOOP-1 and KEEP-1"
if grep -qF "what failed" <<< "$w4"; then assert_fail "[W4] …and never says what failed" "$w4"
else assert_pass "[W4] …and never says what failed"; fi

# ── W7 ───────────────────────────────────────────────────────────────────────
# (its first half, a try run again for its records, is W13's last assert)
stage_result_write "$A/noread-output.json" unusable "the reply could not be read"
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
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test
_suite() {   # <artifacts> <text> — the suite's failing result, by test's writer (#2677: its failures, no findings list)
    _test_write_result "$1/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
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

# ── W13 ──────────────────────────────────────────────────────────────────────
# W13 (#2677 R6): test's row shows its open findings, drawn from its records:
# each by its id once the saved copy holds it, a new one as a new finding; a
# closed one is not in it.
S13="$TEST_TEMP_DIR/state13"; A13="$S13/artifacts"; mkdir -p "$A13"
stage_dispatch_mark "$S13/pipeline-state.json" test
_test_write_result "$A13/test-output.json" fail exited 1 0 2 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/g-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"ROW-OPEN","detail":"found 1"},{"check":"ROW-GONE","detail":""}]}]' >/dev/null 2>&1
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
# The change a test finding is about (audit D5/F22).
zb_test_change_record "$A13" core/x.sh > /dev/null
ZBUILD_RUN_ID=r13 ZBUILD_STAGE_TRY=1 _test_records_write test "$A13" "$A13/test-output.json"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
_artifact_persist_keep_saved "$S13"
ZBUILD_RUN_ID=r13 ZBUILD_STAGE_TRY=1 zb_rec_move "$A13/test-output.json" test TEGXX-2 closed
ZBUILD_RUN_ID=r13 ZBUILD_STAGE_TRY=1 zb_rec_new_v _id "$A13/test-output.json" test finding TEGXX "ROW-NEW"
w13="$(rsc_render_row "$S13" "$(_row 4.1.1.1.4 test fail)")"
assert_contains "[W13] the row names test's open finding, by its id once saved" "$w13" "TEGXX-1"
assert_contains "[W13] ...with what it is" "$w13" "ROW-OPEN"
assert_contains "[W13] ...a finding no saved copy holds as a new finding" "$w13" "new finding"
if [[ "$w13" == *"ROW-GONE"* ]]; then assert_fail "[W13] a closed finding is not in the row" "$w13"; else assert_pass "[W13] a closed finding is not in the row"; fi
if [[ "$w13" == *"TEGXX-3"* ]]; then assert_fail "[W13] an unsaved id is never shown" "$w13"; else assert_pass "[W13] an unsaved id is never shown"; fi
w7="$(rsc_render_row "$S13" "$(_row 4.1.1.1.4 test unusable)")"
if [[ "$w7" == *"· **unusable**"* ]]; then assert_fail "[W7] a try with open records shows the records' word, never unusable (audit C4)" "$w7"
else assert_pass "[W7] a try with open records shows the records' word, never unusable (audit C4)"; fi

# ── W14 ──────────────────────────────────────────────────────────────────────
# W14 (#2677 R6): a row is frozen once its try ends, so it never freezes a
# finding the saved copy does not hold yet: drawn before the save it says
# "new finding", and once the save lands it names the id.
S14="$TEST_TEMP_DIR/state14"; A14="$S14/artifacts"; mkdir -p "$A14"
stage_dispatch_mark "$S14/pipeline-state.json" test
_test_write_result "$A14/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/g-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"ROW-LATE","detail":"found 1"}]}]' >/dev/null 2>&1
zb_test_change_record "$A14" core/x.sh > /dev/null
ZBUILD_RUN_ID=r14 ZBUILD_STAGE_TRY=1 _test_records_write test "$A14" "$A14/test-output.json"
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
# outputs a stage of the run declares stage-output.json@1 — never any file named
# *-output.json: one no stage of the run declares is not drawn.
S15="$TEST_TEMP_DIR/state15"; A15="$S15/artifacts"; mkdir -p "$A15"
stage_dispatch_mark "$S15/pipeline-state.json" test
_test_write_result "$A15/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"tests/unit/g-test.sh","reason":"x","points_at":[],"finished":true,"checks":[{"check":"ROW-OWN","detail":"found 1"}]}]' >/dev/null 2>&1
zb_test_change_record "$A15" core/x.sh > /dev/null
ZBUILD_RUN_ID=r15 ZBUILD_STAGE_TRY=1 _test_records_write test "$A15" "$A15/test-output.json"
ZBUILD_RUN_ID=r15 ZBUILD_STAGE_TRY=1 zb_rec_new_v _id "$A15/stray-output.json" test finding TEGXX "ROW-STRAY"
w15="$(rsc_render_row "$S15" "$(_row 4.1.1.1.4 test fail)")"
assert_contains "[W15] the row names test's own records file's finding" "$w15" "ROW-OWN"
if [[ "$w15" == *"ROW-STRAY"* ]]; then assert_fail "[W15] a *-output.json no stage of the run declares is not drawn" "$w15"; else assert_pass "[W15] a *-output.json no stage of the run declares is not drawn"; fi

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

# ── W17 ──────────────────────────────────────────────────────────────────────
# W17 (audit D-2): a row's findings are its stage's records only: a findings
# list in a result is never read, so the row gives the summary.
stage_result_write "$A/oldlist-output.json" fail "x" '{"findings":[{"n":1,"text":"OLD-LIST-FINDING"}]}'
printf '%s\n' '{"findings":[{"severity":"high","message":"OLD-TOP-FINDING"}]}' > "$A/oldtop-output.json"
stage_result_add "$A/oldtop-output.json" fail "y"
stage_summary_write "$A/oldlist-summary.md" oldlist fail "SUMMARY-OF-oldlist"
w17="$(rsc_render_row "$S" "$(_row 7 oldlist fail)")$(rsc_render_row "$S" "$(_row 8 oldtop fail)")"
if [[ "$w17" == *OLD-LIST-FINDING* || "$w17" == *OLD-TOP-FINDING* ]]; then assert_fail "[W17] a result's findings list is never read" "$w17"
else assert_pass "[W17] a result's findings list is never read"; fi
assert_contains "[W17] ...the row gives the summary" "$w17" "SUMMARY-OF-oldlist"

# ── W18 / W19 ────────────────────────────────────────────────────────────────
w18="$(rsc_render_row "$S13" "$(_row 4.1.1.1.4 test pass)")"
assert_contains "[W18] a try that passed lists what it raised and is still open" "$w18" "ROW-OPEN"
S19="$TEST_TEMP_DIR/state19"; A19="$S19/artifacts"; mkdir -p "$A19"
_ch19="$(ZBUILD_RUN_ID=r19 ZBUILD_STAGE_TRY=1 zb_test_change_record "$A19" core/x.sh)"
ZBUILD_RUN_ID=r19 ZBUILD_STAGE_TRY=1 zb_rec_new_v _id "$A19/lens-correctness-output.json" lens-correctness finding LCROWS "LENS-ROW-OPEN" \
    "$(jq -cn --arg i "$_ch19" '{type: "finding", severity: "high", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "no input breaks x"}')" > /dev/null
stage_result_write "$A19/lens-correctness-output.json" fail "one finding"
w19="$( export ZBUILD_INPUTS_FLOW="build lens-correctness"
    rsc_render_row "$S19" "$(_row 4.2.1 lens-correctness fail "$(jq -cn --arg r "$A19/lens-correctness-output.json" '{member: true, result_path: $r}')")" )"
assert_contains "[W19] a lens's row lists the lens's open records" "$w19" "LENS-ROW-OPEN"

# ── W20 / W21 ────────────────────────────────────────────────────────────────
S20="$TEST_TEMP_DIR/state20"; A20="$S20/artifacts"; mkdir -p "$A20"
_ch20="$(ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=1 zb_test_change_record "$A20" core/x.sh)"
_q20=""; _f20=""
ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=1 zb_rec_new_v _q20 "$A20/lens-scope-output.json" lens-scope finding LSDRYR "a failed dry run may or may not be reported; ASSUMED: it is" \
    "$(jq -cn --arg i "$_ch20" '{type: "question", about: $i, fix: "issue-text", quote: "When any job of the release workflow fails"}')" > /dev/null
ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=1 zb_rec_new_v _f20 "$A20/lens-scope-output.json" lens-scope finding LSWORK "SCOPE-CHANGE-OPEN" \
    "$(jq -cn --arg i "$_ch20" '{type: "finding", severity: "high", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "nothing outside the issue is changed"}')" > /dev/null
stage_result_write "$A20/lens-scope-output.json" pass "one question"
mkdir -p "$S20/saved"; cp "$A20/lens-scope-output.json" "$S20/saved/"   # saved, so its id shows
# The run's makers, worked out by the engine's own code from its stages' files.
_mk20() { export ZBUILD_INPUTS_FLOW="hydrate build lens-scope"
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" hydrate build lens-scope; export ZBUILD_RECORDS_MAKERS; }
_w20() { ( _mk20
    rsc_render_row "$S20" "$(_row 4.2.6 lens-scope pass "$(jq -cn --arg r "$A20/lens-scope-output.json" '{member: true, result_path: $r}')")" ); }
w20="$(_w20)"
assert_contains "[W20] an open question about the issue's words is flagged: needs you" "$w20" "needs you: edit the issue"
assert_eq "[W20] ...once, for the question alone, not the finding about the change" "1" "$(grep -o 'needs you: edit the issue' <<< "$w20" | wc -l | tr -d ' ')"
assert_contains "[W20] ...beside its id" "$w20" "**LSDRYR-1** (open): **needs you: edit the issue**"
q22="$( _mk20; _o=""; open_items_questions_v _o "$S20"; printf '%s' "$_o" )"
assert_contains "[W22] the questions section flags it beside its id" "$q22" 'LSDRYR\-1: **needs you: edit the issue**'
assert_contains "[W22] ...and on a terminal" "$( _mk20; open_items_questions_text "$S20" )" "LSDRYR-1: needs you: edit the issue"
q25="$( unset ZBUILD_RECORDS_MAKERS _TPL_STAGES; export ZBUILD_INPUTS_FLOW="hydrate build lens-scope"; _TPL_SOURCE_FILE="$REPO_ROOT/config/templates/simple.yaml"
    _o=""; open_items_questions_v _o "$S20"; printf '%s' "$_o" )"
assert_contains "[W25] with no makers handed to it, the questions section works them out and still flags" "$q25" 'LSDRYR\-1: **needs you: edit the issue**'
ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=2 zb_rec_move "$A20/lens-scope-output.json" lens-scope "$_q20" closed '{"text": "the issue now says dry runs are not reported"}' > /dev/null
cp "$A20/lens-scope-output.json" "$S20/saved/"
w21="$(_w20)"
assert_eq "[W21] a question closed is not flagged" "0" "$(grep -c 'needs you: edit the issue' <<< "$w21" || true)"
assert_contains "[W21] ...while the finding about the change still shows" "$w21" "SCOPE-CHANGE-OPEN"
_ht23=""; _q23=""
ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=1 zb_rec_new_v _ht23 "$A20/hydrate-output.json" hydrate issue-text HYTEXT "the issue's title and body" \
    '{"type": "body", "form": "title and body", "parts": ["When any job fails, the run fails"]}' > /dev/null
ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=3 zb_rec_new_v _q23 "$A20/lens-scope-output.json" lens-scope finding LSABOU "which job counts is not said; ASSUMED: every job" \
    "$(jq -cn --arg i "$_ht23" '{type: "question", about: $i, fix: "change", quote: "When any job fails"}')" > /dev/null
cp "$A20/lens-scope-output.json" "$A20/hydrate-output.json" "$S20/saved/"
w23="$(_w20)"
assert_contains "[W23] a question about the issue's own words is flagged, though its fix names the change" "$w23" "**LSABOU-1** (open): **needs you: edit the issue**"
_f26=""
ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=4 zb_rec_new_v _f26 "$A20/lens-scope-output.json" lens-scope finding LSISSU "the issue lets anyone plant a release by its title" \
    "$(jq -cn --arg i "$_ch20" '{type: "finding", severity: "high", introduced: false, about: $i, fix: "issue-text", quote: "When any job fails", outcome: "only the author can start a release"}')" > /dev/null
cp "$A20/lens-scope-output.json" "$S20/saved/"
w26="$(_w20)"
assert_contains "[W26] an open finding whose fix is the issue text is flagged, the same as a question" "$w26" "**LSISSU-1** (open): **needs you: edit the issue**"
_f27=""
ZBUILD_RUN_ID=r20 ZBUILD_STAGE_TRY=5 zb_rec_new_v _f27 "$A20/lens-scope-output.json" lens-scope finding LSCODE "the change prints the job list twice" \
    "$(jq -cn --arg i "$_ht23" '{type: "finding", severity: "high", introduced: true, about: $i, fix: "change", quote: "core/x.sh | x", outcome: "each job is listed once"}')" > /dev/null
cp "$A20/lens-scope-output.json" "$S20/saved/"
w27="$(_w20)"
assert_contains "[W27] a finding about the issue's text whose fix is the change shows" "$w27" "**LSCODE-1** (open)"
assert_eq "[W27] ...and is not flagged: its fix is not the author's" "no" "$([[ "$w27" == *"**LSCODE-1** (open): **needs you"* ]] && echo yes || echo no)"
assert_contains "[W27] ...while the question about the same text still is" "$w27" "**LSABOU-1** (open): **needs you: edit the issue**"

mkdir -p "$TEST_TEMP_DIR/glob24"; : > "$TEST_TEMP_DIR/glob24/requirement"
_a24="$( zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" intake; cd "$TEST_TEMP_DIR/glob24" || exit 1; _a=""
    zb_records_author_v _a 'req*' ""; printf '%s' "$_a" )"
assert_eq "[W24] a fix word req*, where a file named requirement is, is not flagged" "0" "$_a24"

print_test_results
exit $((FAIL > 0))
