#!/usr/bin/env bash
# tests/unit/finding-topics-test.sh — a stage is shown only what is tagged for
# it: each output holds one kind of finding, and a finding goes by its output's
# tag (#2556, ADR-071 §1 §2; was #2452's per-finding topic).
#
# Why: on #1764 run 43772987273 issue-acceptance wrote one result holding
# requirement-findings, code-findings and change-findings, the file itself
# tagged requirement-findings. Design takes that tag, so it was shown the
# file's path and summary, opened it, took a [fix-code] finding meant for
# build, and added a SPEC the check then refused. Per-finding tags routed each
# finding, but a file's path and summary still went by the file's tag.
#
#   F1 [change]: stage_findings_json reads every line as a finding's text; a
#                line "<tag><TAB><text>" names no tag
#   F2 [change]: a finding goes by its output's tag only: one carrying a tag of
#                its own in a requirement-findings output reaches design, and
#                not a stage that takes only code-findings
#   F3 [change]: an output with no tag — its findings, summary and path — reaches
#                no stage that declares takes:
#   F4 [guard] : an output whose manifest quotes its tag goes by that tag
#   F5 [change]: stage_findings_route writes each tag's findings, numbered, to an
#                output of its own, removes one with none, and gives every
#                finding, untagged, for the stage's own result
#   (F6 retired, #2679: issue-acceptance writes no output per tag; its findings
#    are records naming the kinds that must change)
#   F7 [change]: design's take is shown no finding the code must fix and no
#                issue-acceptance path; build's is shown that finding (#2679:
#                issue-acceptance's records, by the kinds they name)
#   F8 [change]: (#2677) each acceptance problem is one of test's records,
#                naming who fixes it: what the code must fix the code, what a
#                test must fix the test (#2569)
#   F9 [change]: no shipped manifest has finding_topics:, and validate_manifest
#                refuses an output that does
#   F10 [guard] (review): an acceptance check that skips (a precondition unmet)
#                writes no output by topic (#2677: none exist)
#   F11 [change] (#2677): test's findings are its records, each naming the
#                kinds that must change; test-author is shown a test's finding,
#                and a failing file too: it is about the test and the change
#                (step 4)
#   F12 [change] (review): a stage with no takes: is shown each finding once —
#                from the output by topic, not again from the untagged result;
#                test's records only to a stage that sees findings (#2677)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh" 2>/dev/null || true
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"

assert_not_contains() {
    if grep -qF -- "$3" <<< "$2" 2>/dev/null; then
        assert_fail "$1" "output unexpectedly has: $3"
    else
        assert_pass "$1"
    fi
}

print_test_header "a stage is shown only what is tagged for it (#2556, ADR-071)"
setup_test_env "finding-topics"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_BLOCKS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT 2>/dev/null || true

# ── F1 ───────────────────────────────────────────────────────────────────────
print_test_section "F1: stage_findings_json reads no tag"
_f1="$(printf 'code-findings\tthe code skips it\nplain finding\n' | stage_findings_json)"
assert_eq "[F1] a line with a tag word names no tag" "null" "$(jq -r '.[0].topic' <<< "$_f1")"
assert_eq "[F1] ...and is kept whole" $'code-findings\tthe code skips it' "$(jq -r '.[0].text' <<< "$_f1")"
assert_eq "[F1] numbering is unchanged" "1 2" "$(jq -r '[.[].n] | map(tostring) | join(" ")' <<< "$_f1")"

# ── Previous work fixtures ───────────────────────────────────────────────────
PROOT="$TEST_TEMP_DIR/plugins"
STATE="$TEST_TEMP_DIR/state"
ART="$STATE/artifacts"
mkdir -p "$ART"
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1

# _producer <name> <topic|-> <findings-json> — a stage whose result, summary and
# error log all have <topic> ("-": none), its result holding <findings-json>.
_producer() {
    local s="$1" t="$2" f="$3" u="${1//-/_}" tl=""
    [[ "$t" != - ]] && tl="    topic: $t"$'\n'
    mkdir -p "$PROOT/tool/$s"
    {
        printf 'id: %s\nname: %s\nkind: tool\nversion: 0.0.1\nhooks:\n  run: x_run\noutputs:\n' "$s" "$s"
        printf '  - id: %s_result\n    path: ${artifact_dir}/%s-result.json\n    type: json\n    required: true\n    primary: true\n%s' "$u" "$s" "$tl"
        printf '  - id: %s_summary\n    path: ${artifact_dir}/%s-summary.md\n    type: text\n    required: false\n    summary: true\n%s' "$u" "$s" "$tl"
        printf '  - id: %s_errors\n    path: ${artifact_dir}/%s-errors.log\n    type: text\n    required: false\n    errors: true\n%s' "$u" "$s" "$tl"
    } > "$PROOT/tool/$s/manifest.yaml"
    printf 'x_run() { return 0; }\n' > "$PROOT/tool/$s/plugin.sh"
    stage_result_write "$ART/$s-result.json" fail fixture "{\"findings\":$f}"
    printf 'SUMMARY-OF-%s\n' "$s" > "$ART/$s-summary.md"
    printf 'ERRORS-OF-%s\n' "$s" > "$ART/$s-errors.log"
    _update_stage_status "$STATE/pipeline-state.json" "$s" complete
    _zbuild_state_set_stage_verdict "$STATE/pipeline-state.json" "$s" fail
}
_takes() { local t; printf 'takes:\n'; for t in "$@"; do printf '  - topic: %s\n    for: x\n' "$t"; done; }
_consumer() {
    local s="$1" takes="$2" u="${1//-/_}"
    mkdir -p "$PROOT/agent/$s"
    {
        printf 'id: %s\nname: %s\nkind: agent\nversion: 0.0.1\n%s\n' "$s" "$s" "$takes"
        printf 'hooks:\n  run: x_run\noutputs:\n'
        printf '  - id: %s_result\n    path: ${artifact_dir}/%s-result.json\n    type: json\n    required: true\n    primary: true\n    topic: ask\n' "$u" "$s"
    } > "$PROOT/agent/$s/manifest.yaml"
    printf 'x_run() { return 0; }\n' > "$PROOT/agent/$s/plugin.sh"
}

# ft-accept: a design-findings output; one finding carries a tag of its own.
_producer ft-accept design-findings '[{"n":1,"text":"SELF-TAGGED-CODE","topic":"code-findings"},{"n":2,"text":"DESIGN-GAP"}]'
# ft-own: an output with no tag at all.
_producer ft-own - '[{"n":1,"text":"UNTAGGED-OUTPUT-FINDING"}]'
# ft-quoted: a manifest that quotes its tag, as YAML allows.
_producer ft-quoted design-findings '[{"n":1,"text":"QUOTED-TOPIC-FINDING"}]'
sed -i.bak 's/topic: design-findings/topic: "design-findings"/' "$PROOT/tool/ft-quoted/manifest.yaml"
_consumer ft-design "$(_takes ask design-findings)"
_consumer ft-coder "$(_takes ask code-findings)"
_TPL_STAGES=(ft-accept ft-own ft-quoted ft-design ft-coder)

_pw() {
    local idx; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"
    _stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" "" "$PROOT/agent/$1/manifest.yaml"
}
_pwd="$(_pw ft-design)"; _pwc="$(_pw ft-coder)"

print_test_section "F2-F4: a finding goes by its output's tag"
assert_contains "[F2] design is shown the self-tagged finding of a design-findings output" "$_pwd" "SELF-TAGGED-CODE"
assert_not_contains "[F2] a stage taking only code-findings is not shown it" "$_pwc" "SELF-TAGGED-CODE"
assert_not_contains "[F3] an untagged output's finding reaches no stage" "$_pwd$_pwc" "UNTAGGED-OUTPUT-FINDING"
assert_not_contains "[F3] ...nor its summary" "$_pwd$_pwc" "SUMMARY-OF-ft-own"
assert_not_contains "[F3] ...nor a path to it" "$_pwd$_pwc" "$ART/ft-own-"
assert_contains "[F4] a quoted tag is that tag" "$_pwd" "QUOTED-TOPIC-FINDING"

# ── F5 ───────────────────────────────────────────────────────────────────────
print_test_section "F5: stage_findings_route"
R5="$TEST_TEMP_DIR/route"; mkdir -p "$R5"
printf '{"stale":true}\n' > "$R5/x-test-result.json"
_all="$(printf 'code-findings\tCODE-ONE\nREQ-DEFAULT\ncode-findings\tCODE-TWO\n' | stage_findings_route "$R5" x design-findings)"
assert_eq "[F5] the code findings, numbered, in x-code-result.json" "1:CODE-ONE 2:CODE-TWO" \
    "$(jq -r '[.data.findings[] | "\(.n):\(.text)"] | join(" ")' "$R5/x-code-result.json" 2>/dev/null)"
assert_eq "[F5] an untagged line goes by the default tag" "1:REQ-DEFAULT" \
    "$(jq -r '[.data.findings[] | "\(.n):\(.text)"] | join(" ")' "$R5/x-design-result.json" 2>/dev/null)"
assert_file_not_exists "[F5] a tag with no findings has no output (an old one is removed)" "$R5/x-test-result.json"
assert_eq "[F5] a routed output carries no verdict" "null" "$(jq -r '.outcome' "$R5/x-code-result.json" 2>/dev/null)"
assert_eq "[F5] every finding, untagged, for the stage's own result" "1:CODE-ONE:null 2:REQ-DEFAULT:null 3:CODE-TWO:null" \
    "$(jq -r '[.[] | "\(.n):\(.text):\(.topic)"] | join(" ")' <<< "$_all")"

# ── F7 ───────────────────────────────────────────────────────────────────────
# #2679: issue-acceptance's findings are records, each naming the kinds that
# must change (made here with the records writer; which kinds it names is its
# own rule, tests/unit/issue-acceptance-test.sh SPEC-3, UT1); a stage is shown
# them by its take.
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh" 2>/dev/null
IAS="$TEST_TEMP_DIR/ia-state"; mkdir -p "$IAS/artifacts"
zb_rec_new_v _f7 "$IAS/artifacts/issue-acceptance-records.json" issue-acceptance finding IACODE "intake still runs on resume" '{"type":"unmet","about":["RQRSME-1"],"kinds":["change"],"quote":"p.sh | x=1"}' >/dev/null
zb_rec_new_v _f7 "$IAS/artifacts/issue-acceptance-records.json" issue-acceptance finding IADSGN "the design never says only on a resume" '{"type":"unmet","about":["RQRSME-2"],"kinds":["design-part"],"quote":"p.sh | x=1"}' >/dev/null
print_test_section "F7: design is not shown build's finding"
_pd="$(zb_test_stage_shown design "$IAS/artifacts")"; _pb="$(zb_test_stage_shown build "$IAS/artifacts")"
assert_not_contains "[F7] design is not shown the [fix-code] finding" "$_pd" "intake still runs on resume"
assert_not_contains "[F7] ...nor any issue-acceptance file it could open" "$_pd" "issue-acceptance-re"
assert_contains "[F7] design is shown the [fix-design] finding" "$_pd" "the design never says only on a resume"
assert_contains "[F7] build is shown the [fix-code] finding" "$_pb" "intake still runs on resume"

# ── F8 ───────────────────────────────────────────────────────────────────────
print_test_section "F8: the acceptance check writes one output per tag"
# shellcheck source=../../plugins/tool/test/lib/acceptance-reason.sh
source "$REPO_ROOT/plugins/tool/test/lib/acceptance-reason.sh"
R8="$TEST_TEMP_DIR/ag"; mkdir -p "$R8"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
_TEST_AG=(); _test_acceptance_records "the acceptance check" "" "$(_ag_problems_json not_passing_at_head:SPEC-2 tautology:SPEC-1)" not_passing_at_head:SPEC-2 tautology:SPEC-1
assert_contains "[F8] a test failing on the new code is the code's (and the test's) to fix" "${_TEST_AG[0]%%$'\x1f'*}" "code"
assert_contains "[F8] a test passing on the old code is the test's (and the design's) to fix" "${_TEST_AG[1]%%$'\x1f'*}" "test"
_TEST_AG=()

# ── F9 ───────────────────────────────────────────────────────────────────────
print_test_section "F9: no finding_topics"
assert_eq "[F9] no shipped manifest has finding_topics:" "" "$(grep -l 'finding_topics:' "$REPO_ROOT"/plugins/*/*/manifest.yaml 2>/dev/null)"
mkdir -p "$TEST_TEMP_DIR/m9"
printf 'id: m9\nname: m9\nkind: tool\nversion: 0.0.1\nhooks:\n  run: x\noutputs:\n  - id: r\n    path: ${artifact_dir}/m9-result.json\n    type: json\n    topic: code-findings\n    description: "x"\n    finding_topics: code-findings\n' > "$TEST_TEMP_DIR/m9/manifest.yaml"
( source "$REPO_ROOT/core/plugin-registry/manifest-validation.sh" >/dev/null 2>&1
  validate_manifest "$TEST_TEMP_DIR/m9/manifest.yaml" > "$TEST_TEMP_DIR/m9.out" 2>&1; printf '%s' "$?" > "$TEST_TEMP_DIR/m9.rc" )
assert_eq "[F9] validate_manifest refuses an output with finding_topics:" "1" "$(cat "$TEST_TEMP_DIR/m9.rc" 2>/dev/null)"
assert_contains "[F9] ...naming it" "$(cat "$TEST_TEMP_DIR/m9.out" 2>/dev/null)" "finding_topics"

# ── F10 ──────────────────────────────────────────────────────────────────────
print_test_section "F10: a skipped acceptance check leaves no old findings"
R10="$TEST_TEMP_DIR/ag10"; mkdir -p "$R10"
( _ag_noop_precondition_unmet "$R10/acceptance-gate-result.json" design_acceptance_block ) >/dev/null 2>&1
assert_eq "[F10] a skipped check writes its result and no output by topic" "acceptance-gate-result.json acceptance-summary.txt" "$(ls "$R10" | tr '\n' ' ' | sed 's/ $//')"

# ── F11 / F12 ────────────────────────────────────────────────────────────────
print_test_section "F11/F12: test's summary, and a stage with no takes:"
TS="$TEST_TEMP_DIR/ts"; mkdir -p "$TS/artifacts"
init_state "$TS/pipeline-state.json" run-3 7 >/dev/null 2>&1
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
_test_write_result "$TS/artifacts/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
    '[{"file":"lib/x.sh","reason":"OTHER-ONLY-CODE fails","points_at":[],"checks":[]}]' >/dev/null 2>&1
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=("tests/a-test.sh A-SLOW")
ZBUILD_RUN_ID=run-3 ZBUILD_STAGE_TRY=1 _test_records_write test "$TS/artifacts" "$TS/artifacts/test-results.json"
_TEST_SLOW_FINDINGS=()
printf '## test — fail\n\n## Failing files\n- lib/x.sh: OTHER-ONLY-CODE fails\n' > "$TS/artifacts/test-failures-summary.md"
_update_stage_status "$TS/pipeline-state.json" test complete
_zbuild_state_set_stage_verdict "$TS/pipeline-state.json" test fail
_TPL_STAGES=(test test-author pr-delivery)
_pwt() {
    local idx; idx="$(_inputs_resolve_stage "$1" "$REPO_ROOT/plugins" "$TS")"
    _stage_block_previous_work "$1" "$TS" "$REPO_ROOT/plugins" "$idx" "" "$REPO_ROOT/plugins/agent/$1/manifest.yaml"
}
_pta="$(_pwt test-author)"
assert_contains "[F11] test-author is shown a test's finding" "$_pta" "A-SLOW"
assert_contains "[F11] ...and the failing file: it is about the test and the change (#2677 step 4)" "$_pta" "OTHER-ONLY-CODE"
_ppr="$(_pwt pr-delivery)"
assert_eq "[F12] a stage that sees no findings is not shown test's records" "0" "$(grep -c '(opened by test): lib/x.sh fails' <<< "$_ppr")"
R13="$TEST_TEMP_DIR/r13"; mkdir -p "$R13"; chmod 500 "$R13"
printf 'code-findings\tNEW\n' | stage_findings_route "$R13" t design-findings >/dev/null 2>&1
chmod 700 "$R13"
assert_eq "[F5] a routed output that cannot be written leaves no .tmp behind (review)" "" "$(ls "$R13")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
