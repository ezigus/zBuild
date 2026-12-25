#!/usr/bin/env bash
# tests/unit/records-previous-work-test.sh — a stage is shown the records of
# the kinds its manifest sees (#2677, ADR-077, ADR-067 §2).
#
# Why: test's failures are now records in its own records file (#2677 R1),
# not a findings list by topic. Build and test-author move to records later
# (decided with the user, 2026-12-04): until then their manifests say they see
# findings, and the engine shows them each open record in Previous work as the
# line they already answer by id.
#
# W1 [change] a stage is shown test's open findings meant for it, each
#             `- <id> (opened by test): <text>`: a finding names the kinds that
#             must change, and goes to the stages of the run that create them
#             (#2677 step 4); a failing check is about the test and the
#             change; a closed one is not shown; a stage that creates neither
#             kind is not shown it, whatever it sees
# (W2 retired, #2679: answers are records, read by build-reply-form-test.sh BR2)
# W3 [change] a secret in a record's text is masked
# W6 [change] the acceptance check's findings reach the creators of the kinds
#             they name: test-author one for a test, build one for the code;
#             one for a design part no stage, while none creates design parts
# W5 [change] the line ends with the record's quote and current why (its
#             failure, audit A2), and
#             stays one line whatever the why holds
# W7 [change] a "not mine" answer re-pointing it to a kind shows the finding
#             to that kind's creators with the answer; a later answer from the
#             same stage replaces it
# W8 [change] test-author's own records reach its next try and design
# W9 [change] a stage is shown the record kinds that are its own (#2677 step
#             5): each kind it creates, sees, or is shown a record of, with the
#             stage that creates it and its description, each type with what
#             it is, when to raise a finding about it, and its fields; never a
#             kind it neither creates, sees nor is shown
# W16 [change] a record whose words the stage's own section already shows is
#             listed in Previous work by its id, who opened it and its
#             answers, its words not repeated; one its section does not show
#             keeps its words, as does one whose id its section names
#             without its words, or with only part of them, or apart from
#             them, or whose id is only part of another's; no mark of this
#             reaches the prompt
# W10 [change] the records are laid out by the stage that made them and their
#             kind, under that stage's description of the kind (#2677 step 6):
#             in full, a stage's own open records, the findings meant for it
#             and records it sees that changed since it last stated its status
#             on them; one line each, those it sees and has stated its status
#             on since; never a record that is done or closed, except to its
#             creator, as a short list; each group capped, saying how many
#             more are not shown
# W11 [change] (audit B: F9) each group of another stage's records is headed
#             by its kind's answer words, read from the kind's rules: a
#             finding fixed, wrong or not-mine; any other kind holds, or a
#             finding about it — never a word the kinds lack (done, not mine)
# W15 [change] (audit B: F1) a lens's findings, each lens's records file one
#             member of the lens group's output, are shown to the stage that
#             creates the kind each names
# W14 [change] (audit B: F17) each kind's words reach the stage with what each
#             means, as its creator's manifest says, in that order
# W12 [change] a judging call is shown none of the records: they are its
#             stage's own work (#2470), taken out with its own section; it is
#             shown the run's kinds, which are no stage's work (#2677 R1)
# W13 [change] (audit A2) a finding shown in full names the record it is about
#             and the kind that must change, after its type
# W4 [change] records that cannot be read are said so in their place, with why,
#             and an event says so (stage.records.unreadable)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage is shown the records of the kinds it sees (#2677)"
setup_test_env "records-previous-work"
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
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1
_pw() { local idx; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"; _stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" ""; }
_no() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }

# The test and the change a failing check is about (audit D5/F22: never none).
_tr=""; zb_rec_new_v _tr "$ART/test-author-output.json" test-author test TAGUAR "the guard test" '{"type":"test-file","file":"tests/unit/guard-test.sh","requirements":[]}' > /dev/null
zb_test_change_record "$ART" core/guard.sh > /dev/null
# test's records, made by test itself: two failing checks, then one passes.
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
_res() {   # <checks-json> — test's result for one failing file, by test's writer
    _test_write_result "$ART/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
        "$(jq -cn --argjson c "$1" '[{file: "tests/unit/guard-test.sh", reason: "x", points_at: [], finished: true, checks: $c}]')" >/dev/null 2>&1; }
_res '[{"check": "GONE-CHECK", "detail": ""}, {"check": "OPEN-CHECK", "detail": "found 1"}]'
_test_records_write test "$ART" "$ART/test-output.json"
export ZBUILD_STAGE_TRY=2
_res '[{"check": "OPEN-CHECK", "detail": "found 1"}]'
_test_records_write test "$ART" "$ART/test-output.json"
_update_stage_status "$STATE/pipeline-state.json" test complete

# ── W1 ───────────────────────────────────────────────────────────────────────
BUILD="$(_pw build)"; TA="$(_pw test-author)"; IA="$(_pw issue-acceptance)"
_W1L="- TEGUAR-2 (opened by test): tests/unit/guard-test.sh fails: OPEN-CHECK — tests/unit/guard-test.sh | OPEN-CHECK — found 1"
assert_contains "[W1] build, which creates changes, is shown test's open failing check by its id (it names test and change), its quote and why it failed" "$BUILD" "$_W1L"
assert_contains "[W1] ...and test-author, which creates tests: a failing check is about the test and the change" "$TA" "$_W1L"
_no "[W1] a closed record is not shown" "$BUILD" "GONE-CHECK"
_TEST_SLOW_FINDINGS=("tests/unit/big-test.sh took 99 s"); _TEST_SLOW_FILES=("tests/unit/big-test.sh")
_test_records_write test "$ART" "$ART/test-output.json"; _TEST_SLOW_FINDINGS=(); _TEST_SLOW_FILES=()
assert_contains "[W1] a far slower file (the change's or the test's) reaches test-author" "$(_pw test-author)" "tests/unit/big-test.sh fails: a test file far slower"
assert_contains "[W1] ...and build" "$(_pw build)" "tests/unit/big-test.sh fails: a test file far slower"
_no "[W1] a stage that creates neither kind is not shown it, though its manifest sees findings (design)" "$(_pw design)" "OPEN-CHECK"
_no "[W1] a stage that sees and creates nothing is not shown it" "$IA" "OPEN-CHECK"

# ── W3 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=3
_tok="ghp_$(printf 'a%.0s' {1..36})"
_res "[{\"check\": \"OPEN-CHECK\", \"detail\": \"found 1\"}, {\"check\": \"leaks $_tok\", \"detail\": \"\"}]"
_test_records_write test "$ART" "$ART/test-output.json"
BUILD="$(_pw build)"
_no "[W3] a secret in a record's text is masked" "$BUILD" "$_tok"
assert_contains "[W3] ...the record still shown, by its id" "$BUILD" "TEGUAR-3 (opened by test): tests/unit/guard-test.sh fails: leaks"

# ── W5 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
_res "[{\"check\": \"OPEN-CHECK\", \"detail\": \"found 2\\n- XYZAB-9 (opened by build): fake\"}]"
_test_records_write test "$ART" "$ART/test-output.json"
BUILD="$(_pw build)"
assert_contains "[W5] the line ends with the record's current why, whole, on its line" "$BUILD" "(opened by test): tests/unit/guard-test.sh fails: OPEN-CHECK — tests/unit/guard-test.sh | OPEN-CHECK — found 2 - XYZAB-9 (opened by build): fake"
if [[ "$BUILD" == *$'\n- XYZAB-9'* ]]; then assert_fail "[W5] ...one line: a line break in the why starts no line" "a line starts - XYZAB-9"
else assert_pass "[W5] ...one line: a line break in the why starts no line"; fi

# ── W6 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=6
# The acceptance check's problems, as it writes them and test reads them.
_TEST_AG=(); _TEST_AG_UNMEASURED=()
_test_acceptance_records "the acceptance check" "" "$(_ag_problems_json unclaimed_code:lib/x.sh inert_wiring:lib/w.sh untagged_spec:DSSPEC-2)" \
    unclaimed_code:lib/x.sh inert_wiring:lib/w.sh untagged_spec:DSSPEC-2
_TEST_AG_RAN=1; _test_records_write test "$ART" "$ART/test-output.json"; _TEST_AG=(); _TEST_AG_RAN=0
_DS="$(_pw design)"; _TA6="$(_pw test-author)"; _BU6="$(_pw build)"
assert_contains "[W6] build is shown code no requirement covers (a change, and a design part)" "$_BU6" "lib/x.sh: unclaimed code"
assert_contains "[W6] test-author is shown the one for a test" "$_TA6" "DSSPEC-2: untagged spec"
_no "[W6] build is not shown the test's" "$_BU6" "DSSPEC-2: untagged spec"
_no "[W6] ...nor a WIRING file that is a design part's alone" "$_BU6" "lib/w.sh: inert wiring"
assert_contains "[W6] design, which creates the design parts (#2678), is shown the one about a design part" "$_DS" "lib/w.sh: inert wiring"

# ── W7 ───────────────────────────────────────────────────────────────────────
# W7 (#2677 step 4): "not mine" is an answer kept in the answering stage's
# records file, re-pointing the finding to a kind; that kind's creators are
# then shown it, with the answer.
_ta_id="$(jq -r '.records[] | select(.text | contains("DSSPEC-2: untagged spec")) | .id' "$ART/test-output.json")"
_m7="$(zb_rec_message engine test-author "$_ta_id" "" "$ART/test-output.json")"
zb_rec_answer "$ART/test-author-output.json" test-author "$_m7" "$_ta_id" not-mine "the code must change: SPEC-2's output is never printed" '{"fix": "change"}'
_update_stage_status "$STATE/pipeline-state.json" test-author complete
_BU7="$(_pw build)"
assert_contains "[W7] build is shown a test's finding test-author answered not-mine for the change" "$_BU7" "DSSPEC-2: untagged spec"
assert_contains "[W7] ...with the answer, naming who gave it" "$_BU7" "test-author answered not-mine: the code must change: SPEC-2's output is never printed"

# W7: the stage's latest answer is the one that counts: a later fixed takes the
# finding back from the kind an earlier not mine named.
zb_rec_answer "$ART/test-author-output.json" test-author "$_m7" "$_ta_id" fixed "the test now tags SPEC-2"
_no "[W7] a later answer from the same stage replaces its not mine: build is no longer shown it" "$(_pw build)" "DSSPEC-2: untagged spec"

# ── W8 ───────────────────────────────────────────────────────────────────────
# W8 (#2677): test-author's own findings, its records, reach its next try (it
# creates tests); one naming a design part reaches no stage of this run (none
# creates design parts yet); build is shown neither.
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
_TA_ANSWERS=(); _TA_SPEC_IDS=" DSSPEC-1 DSSPEC-2 "
_ta_records_set "$ART" all test "SPEC-1: the assertion checks the exit code, not the message"
_ta_records_set "$ART" add design "SPEC-2 cannot be proven by any test: no output names the lock"
assert_contains "[W8] test-author's next try is shown its own finding about a test" "$(_pw test-author)" "(opened by test-author): SPEC-1: the assertion checks the exit code"
assert_contains "[W8] ...and its own finding for a design part, as its raiser" "$(_pw test-author)" "(opened by test-author): SPEC-2 cannot be proven by any test"
assert_contains "[W8] design is shown the one for a design part: it creates them (#2678)" "$(_pw design)" "(opened by test-author): SPEC-2 cannot be proven by any test"
_no "[W8] build is shown neither" "$(_pw build)" "(opened by test-author)"

# ── W9 ───────────────────────────────────────────────────────────────────────
_BU9="$(_pw build)"
assert_contains "[W9] a kind the stage sees, with its creator and its description" "$_BU9" "- test, by test-author: "
assert_contains "[W9] ...each type with what it is, when to raise a finding about it, and its fields" "$_BU9" \
    "  - type test-file: one test file, the requirements it proves, and the digest of its content (it moves when the file changes). Raise a finding about one when the test does not prove what it claims, or fails for a reason in the test itself. Fields: file, requirements, digest (optional)."
# (review on #2725) An optional field is named as one, even where a file the
# name would match is (quotes): a field name is never a file pattern.
mkdir -p "$TEST_TEMP_DIR/glob9"; : > "$TEST_TEMP_DIR/glob9/quotes"
assert_contains "[W9] ...an optional field named as one, wherever it runs" "$(cd "$TEST_TEMP_DIR/glob9" && _pw build)" "quote (optional)"
assert_contains "[W9] ...the stage's own kinds too" "$_BU9" "- change, by build: the work done for one step of the design"
assert_contains "[W9] ...and the kind of a record it is shown: test's findings meant for it" "$_BU9" "- finding, by test: "
_no "[W9] ...never a kind it neither creates, sees nor is shown (intake's requirements)" "$_BU9" "- requirement, by intake: "
_no "[W9] ...nor another stage's findings it is not shown (intake's)" "$_BU9" "- finding, by intake: "
assert_contains "[W9] a stage that sees requirements is shown their kind" "$(_pw issue-acceptance)" "- requirement, by intake: what the issue asks for"

# ── W10 ──────────────────────────────────────────────────────────────────────
# intake's requirements, by intake's own writer; build, by a manifest that sees them.
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
zb_test_requirements "$ART" '{"requirements":[{"id":"RQAAAA-1","text":"Add a flag."},{"id":"RQBBBB-1","text":"Keep the exit code."}],"removed":[{"id":"RQCCCC-1","text":"A removed one.","reason":"the issue no longer asks"}]}' > /dev/null
_update_stage_status "$STATE/pipeline-state.json" intake complete
zb_rec_answer "$ART/build-output.json" build "$(zb_rec_message engine build RQAAAA-1 "" "$ART/intake-output.json")" RQAAAA-1 holds "checked" > /dev/null
_nt="$TEST_TEMP_DIR/sees-req.yaml"; { sed -n '/^records:/q;p' "$REPO_ROOT/config/stages/build.yaml"; printf '%s\n' 'records:' '  creates: [finding, change]' '  sees: [finding, requirement]'; } > "$_nt"
_pwm() { local idx; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"; _stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" "" "$2"; }
# The run's stages that see each kind, by their writer: here build sees requirements.
# Here build and design see requirements, so one build has stated its status on
# still waits on design: not done, shown in one line.
mkdir -p "$TEST_TEMP_DIR/stg10"
for _s10 in build design; do
    printf 'id: %s\nruns: %s\nrecords:\n  sees: [finding, requirement]\n' "$_s10" "$_s10" > "$TEST_TEMP_DIR/stg10/$_s10.yaml"; done
_seen10=""; zb_records_seen_v _seen10 "" "$TEST_TEMP_DIR/stg10/build.yaml" "$TEST_TEMP_DIR/stg10/design.yaml"
assert_eq "[W10] [setup] build and design see requirements" "finding:build,design requirement:build,design" "$_seen10"
_B10="$(ZBUILD_RECORDS_SEEN="$_seen10"; export ZBUILD_RECORDS_SEEN; _pwm build "$_nt")"
assert_contains "[W10] intake's requirements under intake's description of them" "$_B10" "### intake — requirement: what the issue asks for"
assert_contains "[W10] test's findings under test's description of them" "$_B10" "### test — finding: what the test stage found wrong"
assert_contains "[W10] a requirement it has not stated its status on: in full" "$_B10" "- RQBBBB-1 (opened by intake): Keep the exit code."
assert_contains "[W10] one it stated its status on since its latest change: one line" "$_B10" "  · RQAAAA-1 (requirement): Add a flag."
_no "[W10] ...not in full" "$_B10" "- RQAAAA-1 (opened by intake)"
_no "[W10] a removed one is not shown to act on" "$_B10" "RQCCCC-1"
# The creator: its closed records as a short list, never to act on.
_TA_ANSWERS=(); _ta_records_set "$ART" all test "SPEC-1: the assertion checks the exit code, not the message"
_TA10="$(_pw test-author)"
assert_contains "[W10] its creator is shown its removed records as a short list (audit F30)" "$_TA10" "Removed, never bring back: TAGUAR-1"
_no "[W10] ...never in full" "$_TA10" "(opened by test-author): SPEC-2 cannot be proven"
# The creator's done records: a short list. intake sees its own done requirement
# (build stated holds on RQAAAA-1 and is the only stage that sees requirements).
_seen10b=""; zb_records_seen_v _seen10b "" "$TEST_TEMP_DIR/stg10/build.yaml"
_nti="$TEST_TEMP_DIR/intake-sees.yaml"; { sed -n '/^records:/q;p' "$REPO_ROOT/config/stages/intake.yaml"; printf '%s\n' 'records:' '  creates: [requirement]' '  sees: []'; } > "$_nti"
_I10="$(ZBUILD_RECORDS_SEEN="$_seen10b"; export ZBUILD_RECORDS_SEEN; _pwm intake "$_nti")"
assert_contains "[W10] its creator is shown its done records as a short list" "$_I10" "Done, leave as is: RQAAAA-1"
_no "[W10] ...never in full" "$_I10" "- RQAAAA-1 (opened by intake)"
# The run's makers cannot be worked out (no template; a stage run on its own,
# with no stage order Previous work draws nothing): its message is meant what
# its own manifest creates (audit B).
_nomk() {   # <stage> <manifest> — what it owes with no template
    ( _inputs_stage_env "$1" "$PROOT" "$STATE"
      unset _TPL_STAGES _TPL_SOURCE_FILE ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_KINDS
      _m="" _f=(); zb_stage_msg_v _m _f "$1" "$2" "$ART/$1-output.json" >/dev/null 2>&1
      jq -r '.owes | join(" ")' <<< "$_m" 2>/dev/null )
}
_tb="$(jq -r '[.records[] | select(.state == "open" and .kind == "finding" and (.fields.fix // [] | tostring | contains("change")))][0].id' "$ART/test-output.json")"
_n10b="$(_nomk build "$REPO_ROOT/config/stages/build.yaml")"
assert_contains "[W10] with no makers to read, build (it creates changes) owes test's finding for the change" "$_n10b" "$_tb"
_n10d="$(_nomk design "$REPO_ROOT/config/stages/design.yaml")"
_no "[W10] ...design, which creates no changes, owes it not" "$_n10d" "$_tb"
# A group capped: 30 findings for build, the first 25 in full.
for _i in $(seq 1 30); do zb_rec_new_v _x "$ART/test-output.json" test finding TEMANY "finding $_i of many" '{"about": "DSSTEP-1", "fix": "change"}'; done
_B10b="$(_pw build)"
assert_contains "[W10] a group past its limit says how many more are not shown, and that they come once these are answered" "$_B10b" "more not shown yet: they come once these are answered"
_no "[W10] ...and does not show them" "$_B10b" "finding 30 of many"

# ── W13 ──────────────────────────────────────────────────────────────────────
_W13="$TEST_TEMP_DIR/w13/test-output.json"; mkdir -p "${_W13%/*}"
_x=""; zb_rec_new_v _x "$_W13" test finding TEWTHR "the flag is never read" '{"about": "BUSTEP-4", "fix": "change"}'
_F13=""; zb_rec_render_sections_v _F13 build "" "change:build @BU:build @TE:test" "" "" "" "$_W13"
assert_contains "[W13] a finding in full names the record it is about and the kind that must change" "$_F13" \
    "- $_x (opened by test): the flag is never read; about BUSTEP-4; change must change"

# ── W11 ──────────────────────────────────────────────────────────────────────
_t11=""; zb_rec_new_v _t11 "$ART/test-author-output.json" test-author test TAELEV "the flag test" '{"type":"test-file","file":"tests/unit/flag-test.sh","requirements":[]}' > /dev/null
_BU11="$(_pw build)"
assert_contains_lines "[W11] a group of another stage's findings is headed by the finding kind's answer words" "$_BU11" \
    "$(printf '### test — finding: %s\nAnswer each by its id: fixed, wrong or not-mine' "$(sed -n 's/^- finding, by test: //p' <<< "$_BU11")")"
assert_contains_lines "[W11] ...a group of another kind by holds, or a finding about it" "$_BU11" \
    "$(printf '### test-author — test: %s\nAnswer each by its id: holds, or raise a finding about it' "$(sed -n 's/^- test, by test-author: //p' <<< "$_BU11")")"
_no "[W11] no answer word the kinds lack" "$_BU11" "with done, wrong"
_no "[W11] ...nor not mine" "$_BU11" "or not mine ("

_rl="$(grep -A1 '^Records:$' <<< "$(_pw build)" | tail -n 1)"
assert_contains "[W11] the Records line sends the stage to its groups' words" "$_rl" "with an answer word its group names"
_no "[W11] ...and names none itself: a renamed word cannot go stale there" "$_rl" "not-mine"

# ── W15 ──────────────────────────────────────────────────────────────────────
_l15=""; zb_rec_new_v _l15 "$ART/lens-security-output.json" lens-security finding LYPATH "a path from the issue reaches rm unchecked" \
    '{"type":"finding","severity":"high","introduced":true,"category":"path","trigger":"any run","quote":"core/guard.sh | rm -rf \"$dir\"","about":"BUSTEP-4","fix":"change"}' > /dev/null
assert_contains "[W15] build is shown a lens's finding for the code" "$(_pw build)" "- $_l15 (opened by lens-security): a path from the issue reaches rm unchecked"
assert_contains "[W15] ...under its group's description of the kind, as review-lens's manifest says it" "$(_pw build)" "### lens-security — finding: a problem a review lens found in the change"

# ── W16 ──────────────────────────────────────────────────────────────────────
_B16="$TEST_TEMP_DIR/blocks16"; mkdir -p "$_B16"
printf 'the repo\n' > "$_B16/from-repo.md"; printf 'the rules\n' > "$_B16/rules.md"
_pw build > "$_B16/previous-work.md"
# TEGUAR-2's words as Previous work shows them, up to its type.
_w16="$(grep -F -- "- TEGUAR-2 (opened by test): " "$_B16/previous-work.md")"; _w16="${_w16#*"(opened by test): "}"; _w16="${_w16%%"; type: "*}"
_P16="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "build's job" \
    "Steps:"$'\n'"TEGUAR-2: $_w16" "nothing else")"
_PW16="${_P16#*"$_ZB_SP_PREV"}"; _PW16="${_PW16%%"$_ZB_SP_LIMITS"*}"
assert_contains "[W16] a record the stage's own section shows: its id, who opened it, its type, what it is about and what must change" "$_PW16" \
    "- TEGUAR-2 (opened by test): its words are shown above; type: failing-check; about TAGUAR-1; test must change"
_no "[W16] ...its words not repeated" "$_PW16" "TEGUAR-2 (opened by test): tests/unit/guard-test.sh fails"
assert_contains "[W16] one its section does not show keeps its words" "$_PW16" "- $_l15 (opened by lens-security): a path from the issue reaches rm unchecked"
_no "[W16] no mark reaches the prompt" "$_P16" $'\x1d'
_P16b="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "build's job" \
    "Steps found not needed:"$'\n'"TEGUAR-2: not needed: the old code does it" "nothing else")"
assert_contains "[W16] a line that names the record but not its words: its words are kept" "$_P16b" "- TEGUAR-2 (opened by test): tests/unit/guard-test.sh fails"
_P16c="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "build's job" \
    "Requirements:"$'\n'"- TEGUAR-2 [code] $_w16" "nothing else")"
_PW16c="${_P16c#*"$_ZB_SP_PREV"}"; _PW16c="${_PW16c%%"$_ZB_SP_LIMITS"*}"
assert_contains "[W16] ...however the section sets the id beside them" "$_PW16c" "- TEGUAR-2 (opened by test): its words are shown above"
_P16g="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "design's job" \
    "Records:"$'\n'"TEGUAR-2: open — $_w16" "nothing else")"
_PW16g="${_P16g#*"$_ZB_SP_PREV"}"; _PW16g="${_PW16g%%"$_ZB_SP_LIMITS"*}"
assert_contains "[W16] ...its state between them included" "$_PW16g" "- TEGUAR-2 (opened by test): its words are shown above"
# A section drawn by the records' own renderer: a quote on its own line, a
# line break in the words kept.
_l16=""; zb_rec_new_v _l16 "$ART/lens-security-output.json" lens-security finding LYTWOL "the flag is read twice"$'\n'"and the second read wins" '{"about":"BUSTEP-4","fix":"change"}' > /dev/null
_pw build > "$_B16/previous-work.md"
_r16="$(zb_rec_render_prompt "$(zb_rec_message engine build "$_l15 $_l16" "" "$ART/lens-security-output.json")" "$ART/lens-security-output.json")"
_P16h="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "build's job" "Findings:"$'\n'"$_r16" "nothing else")"
_PW16h="${_P16h#*"$_ZB_SP_PREV"}"; _PW16h="${_PW16h%%"$_ZB_SP_LIMITS"*}"
assert_contains "[W16] ...a section drawn by the records' renderer: a record with a quote" "$_PW16h" "- $_l15 (opened by lens-security): its words are shown above"
assert_contains "[W16] ...and one whose words run over two lines" "$_PW16h" "- $_l16 (opened by lens-security): its words are shown above"
_P16d="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "build's job" \
    "Steps:"$'\n'"TEGUAR-2: tests/unit/guard-test.sh fails: OPEN-CHECK" "nothing else")"
assert_contains "[W16] a section that shows only part of a record's words: they are kept whole" "$_P16d" "- TEGUAR-2 (opened by test): $_w16"
_P16e="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "build's job" \
    "Steps:"$'\n'"TEGUAR-20: $_w16" "nothing else")"
assert_contains "[W16] ...and a record whose id is only part of another's keeps them" "$_P16e" "- TEGUAR-2 (opened by test): tests/unit/guard-test.sh fails"
_P16f="$(ZBUILD_STAGE_BLOCKS="$_B16" stage_prompt_compose_text "build's job" \
    "Decisions:"$'\n'"DSDECI-1: keep what TEGUAR-2 covers"$'\n'"Steps:"$'\n'"DSSTEP-1: extend this: $_w16 and more" "nothing else")"
assert_contains "[W16] ...and one whose id and words the section shows apart, not side by side, keeps them" "$_P16f" "- TEGUAR-2 (opened by test): tests/unit/guard-test.sh fails"

# ── W14 ──────────────────────────────────────────────────────────────────────
assert_contains_lines "[W14] each kind's words, what each means, in its creator's order" "$_BU11" \
    "$(printf -- '- finding, by build: %s\n  - words: open (build found it), confirmed (build found it again), overturned (build found it was not so), closed (build no longer finds it), fixed (the stage answering made the change that settles it), wrong (the stage answering says it is not so, with its evidence), not-mine (the stage answering says another kind must change, naming it)' "$(sed -n 's/^- finding, by build: //p' <<< "$_BU11")")"

# ── W12 ──────────────────────────────────────────────────────────────────────
_J12="$(_ZB_SP_MARK_OWN=1; _pw build)"; _jo=""; _jf=""
_sp_own_notes_split_v _jo _jf "$_J12" 2>/dev/null || true
_no "[W12] a judging call's text holds no records" "$_jf" "Records:"
assert_contains "[W12] ...but it is shown the run's kinds: they are no stage's work (#2677 R1)" "$_jf" "Record kinds and types in this run"
_J12b="$(_ZB_SP_MARK_OWN=1; _pw issue-acceptance)"; _jo=""; _jf=""
_sp_own_notes_split_v _jo _jf "$_J12b" 2>/dev/null || true
assert_contains "[W12] ...as is a stage whose every call judges" "$_jf" "- requirement, by intake: what the issue asks for"

# ── W4 ───────────────────────────────────────────────────────────────────────
printf '{"output": 1, "by": "test", "records": "not a list"}' > "$ART/test-output.json"
BUILD="$(_pw build)"
assert_contains "[W4] records that cannot be read are said so, with why" "$BUILD" "Records could not be read: "
_no "[W4] ...and none drawn" "$BUILD" "TEGUAR-"
_ev="$(grep -F 'stage.records.unreadable' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
assert_eq "[W4] ...and an event says so, naming the stage and why" "yes|yes" \
    "$([[ "$_ev" == *'"stage"'*'build'* ]] && echo yes || echo no)|$([[ "$_ev" == *'not a records file'* ]] && echo yes || echo no)"

print_test_results
exit $((FAIL > 0))
