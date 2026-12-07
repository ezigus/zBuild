#!/usr/bin/env bash
# tests/unit/requirements-list-test.sh — one fixed, engine-numbered list of
# requirements per issue (#2306, ADR-070).
#
# Why: every stage read the issue's prose and decided for itself what it asked
# for. On #2035 the issue said "SPEC-2" and "SPEC-3", meaning labels inside a
# test file; design, spec-coverage and issue-acceptance read them as design's own
# SPEC numbers and matched on names instead of content. Identifiers taken from
# prose are not deterministic, so the engine numbers the requirements itself.
#
# Q1 [code] intake writes its list as its own records (#2678:
#           artifacts/intake-records.json, one requirement record each, under
#           the id each line gives; #2445: a model writes the list from the
#           issue — tests/unit/intake-requirements-model-test.sh). A goal run
#           writes none. Intake's manifest declares the records file as an
#           output and writes no requirements.json; design and issue-acceptance
#           declare no inputs and find it among the earlier outputs by what it
#           is (#2364).
# Q2 [code] the parser splits ` covers: R-1 R-3` from a requirement's text,
#           before or after the evidence, and acceptance_spec_covers lists the ids.
# Q3 [code] design's checks fail a design that leaves an R uncovered, naming it and
#           its text in plain words; passes when every R is covered (a [done]
#           SPEC counts); skips the check when there is no requirement list.
# Q4 [code] the design prompt shows the R list and asks for ` covers: ` on each SPEC.
# Q5 [code] design's coverage call presents the R list to judge (#2369).
# Q6 [code] the issue-acceptance prompt presents the R list to judge.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"

print_test_header "one engine-numbered requirement list per issue (#2306, ADR-070)"
setup_test_env "requirements-list"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"

# ─── Q1: intake writes the list ──────────────────────────────────────────────
print_test_section "Q1: intake writes the numbered list"
# shellcheck source=../../plugins/agent/intake/tests/intake-test-lib.sh
source "$REPO_ROOT/plugins/agent/intake/tests/intake-test-lib.sh"
set +e
_REQ="$ARTIFACT_DIR/intake-records.json"
# #2445: a model writes the list (tests/unit/intake-requirements-model-test.sh
# covers how); here, its two requirements are numbered by the engine.
route_to_model() {
    if [[ "$2" == *"check the list of requirements"* ]]; then printf 'LOOP_COMPLETE\n'
    else printf 'RQLIST: open — Test: intake writes the list. Fails on main.\nsource: RQTEXT-1:2\n\nRQLBL: open — the SPEC-2 label in tests/x-test.sh still passes\nsource: RQTEXT-1:3\n'; fi
}
_set_gh_mock "One list of requirements" "1. Test: intake writes the list. Fails on main.
2. the SPEC-2 label in tests/x-test.sh still passes" 0
unset ZBUILD_GOAL 2>/dev/null || true
export ZBUILD_ISSUE="$_ZB_ID"
rm -f "$_REQ"
intake_run "intake" "$STATE_FILE" >/dev/null 2>&1
assert_eq "[Q1] intake passes on an issue" "pass" \
    "$(jq -r '.outcome' "$ARTIFACT_DIR/intake-result.json" 2>/dev/null || echo MISSING)"
assert_eq "[Q1] the list is intake's records file" "2|intake" "$(jq -r '"\(.schema)|\(.by)"' "$_REQ" 2>/dev/null || echo MISSING)"
assert_eq "[Q1] each requirement a requirement record under the next number for its code (#2678), in order" "RQLIST-1 RQLBL-1" \
    "$(jq -r '[.records[] | select(.kind == "requirement") | .id] | join(" ")' "$_REQ" 2>/dev/null || echo MISSING)"
assert_eq "[Q1] an identifier in a requirement's words is text, never an id" \
    "the SPEC-2 label in tests/x-test.sh still passes" \
    "$(jq -r '[.records[] | select(.kind == "requirement")][1].text' "$_REQ" 2>/dev/null || echo MISSING)"
assert_eq "[Q1] no requirements.json is written" "no" "$([[ -e "$ARTIFACT_DIR/requirements.json" ]] && echo yes || echo no)"

# A pass that writes no list (a goal run) leaves later stages no list, though
# an earlier run's records stay (ADR-077 §5: never started again).
_clear_gh_mock
ZBUILD_GOAL="A goal with no issue" ZBUILD_ISSUE=0 intake_run "intake" "$STATE_FILE" >/dev/null 2>&1
# shellcheck source=../../scripts/lib/earlier-output.sh
source "$REPO_ROOT/scripts/lib/earlier-output.sh"
assert_eq "[Q1] after a goal run, later stages find no requirement list" "" "$(earlier_requirements "$ARTIFACT_DIR" 2>/dev/null)"
rm -f "$ARTIFACT_DIR/intake-result.json" "$_REQ"   # the next checks hand their own lists

_out="$(awk '/^outputs:/{o=1;next} o&&/^[a-z_]+:/{exit} o' "$PLUGIN_DIR/manifest.yaml")"
assert_contains "[Q1] intake declares its records output" "$_out" '- id: intake_records'
assert_contains "[Q1] at artifacts/intake-records.json, a records file" "$_out" 'path: "${artifact_dir}/intake-records.json"'
assert_contains "[Q1] ...of records.json@2" "$_out" 'type: records.json@2'
if [[ "$_out" == *requirements.json* ]]; then assert_fail "[Q1] intake declares no requirements.json" "still declared"; else assert_pass "[Q1] intake declares no requirements.json"; fi
# Declared inputs are retired (ADR-055 §1, amended 2026-10-12): each consumer
# finds the list among every stage's latest output by what it is (#2364) — the
# behaviour is Q3/Q5/Q6 below, which hand it over under no particular name.
for _m in agent/design agent/issue-acceptance; do
    assert_eq "[Q1] $_m declares no inputs:" "" \
        "$(grep -E '^inputs:' "$REPO_ROOT/plugins/$_m/manifest.yaml" 2>/dev/null || true)"
    if grep -rqE 'inputs\.requirements|_input requirements' "$REPO_ROOT/plugins/$_m" --include='*.sh' --exclude-dir=tests; then
        assert_fail "[Q1] $_m reads no requirements list by a stage's id for it" "a by-id read is back"
    else
        assert_pass "[Q1] $_m reads no requirements list by a stage's id for it"
    fi
done
unset ZBUILD_ISSUE ZBUILD_STAGE_INPUTS

# ─── Q2: the parser ──────────────────────────────────────────────────────────
print_test_section "Q2: covers is split from the requirement's words"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
_DM="$TEST_TEMP_DIR/q2-design.md"
printf '%s\n' '# Design' '```acceptance' \
    'DSWORK-1[code]: the gate fails an uncovered requirement covers: R-1 R-3' '  When: it runs' '  Then: it is done' \
    'DSWORK-2[done]: the loader reads the file covers: R-2 evidence: scripts/x.sh:3' '  When: it runs' '  Then: it is done' \
    'DSWORK-3[done]: the loader reads it evidence: scripts/x.sh:4 covers: R-4' '  When: it runs' '  Then: it is done' \
    'DSWORK-4[no-code]: the docs say so' \
    'TESTFILES:' 'DSWORK-1: tests/t.sh' 'WIRING: none' '```' > "$_DM"
assert_eq "[Q2] the text stops before covers" "the gate fails an uncovered requirement" "$(acceptance_spec_text "$_DM" DSWORK-1)"
assert_eq "[Q2] acceptance_spec_covers lists the ids" $'R-1\nR-3' "$(acceptance_spec_covers "$_DM" DSWORK-1)"
assert_eq "[Q2] covers before evidence: text" "the loader reads the file" "$(acceptance_spec_text "$_DM" DSWORK-2)"
assert_eq "[Q2] covers before evidence: ids" "R-2" "$(acceptance_spec_covers "$_DM" DSWORK-2)"
assert_eq "[Q2] covers before evidence: the evidence is still read" "scripts/x.sh:3" "$(acceptance_spec_evidence "$_DM" DSWORK-2)"
assert_eq "[Q2] covers after evidence: the evidence stops before covers" "scripts/x.sh:4" "$(acceptance_spec_evidence "$_DM" DSWORK-3)"
assert_eq "[Q2] covers after evidence: ids" "R-4" "$(acceptance_spec_covers "$_DM" DSWORK-3)"
assert_eq "[Q2] no covers part: no ids" "" "$(acceptance_spec_covers "$_DM" DSWORK-4)"

# ─── Q3: design's checks (#2369; were the design-gate stage) ─────────────────
print_test_section "Q3: design's checks fail a requirement no SPEC covers"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
_ROOT="$TEST_TEMP_DIR/repo"; mkdir -p "$_ROOT/scripts"
printf 'one\ntwo\nthree\n' > "$_ROOT/scripts/x.sh"
export ZBUILD_REPO_ROOT="$_ROOT"
_q3() {   # _q3 <name> <covers-for-WORK-1> <covers-for-WORK-2> [no-req] [R-3 text as JSON]
    _S="$TEST_TEMP_DIR/q3-$1"; _A="$_S/artifacts"; mkdir -p "$_A"
    printf '%s\n' '# Design' '```scope' 'scripts/x.sh' '```' '```acceptance' \
        "DSWORK-1[code]: the gate fails on a missing file$2" "  When: it runs" "  Then: it is done" \
        "DSWORK-2[done]: the loader reads the file$3 evidence: scripts/x.sh:\"two\"" "  When: it runs" "  Then: it is done" \
        'TESTFILES:' 'DSWORK-1: tests/t.sh' 'WIRING: none' '```' > "$_A/design.md"
    local _v _rf=""
    [[ "${4:-}" == "no-req" ]] || _rf="$(zb_test_requirements "$_A" "$(jq -nc --arg t "${5:-say which file is missing}" \
        '{requirements: [{id: "RQITEM-1", text: "fail on a missing file"}, {id: "RQITEM-2", text: "read the file"}, {id: "RQITEM-3", text: $t}]}')")"
    _design_checks "$_A/design.md" "$_ROOT" "$_rf"
    _V=pass; [[ ${#_DESIGN_VIOLATIONS[@]} -gt 0 ]] && _V=fail
    _VIOL="$(printf '%s\n' "${_DESIGN_VIOLATIONS[@]}")"
    _FB="$(for _v in "${_DESIGN_VIOLATIONS[@]}"; do _dck_plain "$_v"; printf '\n'; done)"
}
_q3 uncovered " covers: RQITEM-1" " covers: RQITEM-2"
assert_eq "[Q3] a design that leaves RQITEM-3 uncovered fails" "fail" "$_V"
assert_contains "[Q3] the violation names RQITEM-3 and its text" "$_VIOL" "REQUIREMENT_NOT_COVERED RQITEM-3 (say which file is missing)"
assert_eq "[Q3] only the uncovered requirement is named" "1" "$(grep -c 'REQUIREMENT_NOT_COVERED' <<< "$_VIOL")"
assert_contains "[Q3] the feedback says it in plain words" "$_FB" \
    'requirement RQITEM-3 from the issue is not covered by any SPEC: say which file is missing.'
# review #2320: a requirement whose text has double quotes still reads as one sentence.
_q3 quoted " covers: RQITEM-1" " covers: RQITEM-2" "" 'say "which" file is missing'
assert_contains "[Q3] (fixture) the quoted requirement is read" "$_VIOL" 'REQUIREMENT_NOT_COVERED RQITEM-3 (say "which" file is missing)'
assert_contains "[Q3] a requirement with quotes in it is quoted once, unbroken" "$_FB" \
    'requirement RQITEM-3 from the issue is not covered by any SPEC: say "which" file is missing.'
# review #2320 round 2: a backslash in a requirement reaches design as written, not doubled.
_q3 backslash " covers: RQITEM-1" " covers: RQITEM-2" "" 'see C:\tmp'
assert_contains "[Q3] (fixture) the backslash requirement is read" "$_VIOL" 'REQUIREMENT_NOT_COVERED RQITEM-3 (see C:'
assert_contains "[Q3] a backslash in a requirement is not doubled" "$_FB" \
    'requirement RQITEM-3 from the issue is not covered by any SPEC: see C:\tmp.'
_q3 covered " covers: RQITEM-1 RQITEM-3" " covers: RQITEM-2"
assert_eq "[Q3] every requirement covered (one by a [done] SPEC) passes" "pass" "$_V"
_q3 nolist "" "" no-req
assert_eq "[Q3] with no requirement list (a goal run) the check is skipped" "pass" "$_V"

# ─── Q4: the design prompt ───────────────────────────────────────────────────
print_test_section "Q4: the design prompt shows the list"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
# The design call writes a design where its prompt says; #2369: design's
# coverage call is a model call too — stubbed here.
route_to_model() {
    local _bt='```' _t; _t="$(zb_test_prompt_write_path "$2")"
    if [[ -n "$_t" ]]; then
        printf '# Design\n\n%sscope\nfoo.sh\n%s\n\n%sacceptance\nDSWORK-1[code]: x covers: RQITEM-1 RQITEM-2\n  When: it runs\n  Then: it is done\nTESTFILES:\nDSWORK-1: tests/t.sh\nWIRING: none\n%s\n' \
            "$_bt" "$_bt" "$_bt" "$_bt" > "$_t"
        return 0
    fi
    printf 'VERDICT: covered\nREASON: ok\n'; return 0
}
apply_scope_redaction() { cp "$1" "$2"; return 0; }
_Q4="$TEST_TEMP_DIR/q4"; _Q4A="$_Q4/state/artifacts"; mkdir -p "$_Q4A"
/usr/bin/git -C "$_Q4" init -q >/dev/null 2>&1
printf 'scope: all\n' > "$_Q4/state/scope-manifest.md"
printf '%s\n' '{"schema_version":1,"title":"t","goal":"g","steps":[{"id":"s1","description":"d","files":["foo.sh"],"estimated_lines":5}],"estimated_total_lines":5,"notes":""}' > "$_Q4A/plan.json"
zb_test_requirements "$_Q4A" '{"requirements":[{"id":"RQITEM-1","text":"fail on a missing file"},{"id":"RQITEM-2","text":"name the missing file"}]}' >/dev/null
_Q4_OUT="$_Q4A/design.md"
ZBUILD_REPO_ROOT="$_Q4" ZBUILD_EVENTS_JSONL="$_Q4/events.jsonl" \
    _design_stage_run_inner "$_Q4/state/scope-manifest.md" "$_Q4_OUT" "$_Q4A" >/dev/null 2>&1
_P4="$(cat "$_Q4A/design-prompt.txt" 2>/dev/null || true)"
assert_contains "[Q4] the design prompt lists RQITEM-1 with its text" "$_P4" "- RQITEM-1: fail on a missing file"
assert_contains "[Q4] and RQITEM-2" "$_P4" "- RQITEM-2: name the missing file"
assert_contains "[Q4] and asks each SPEC to say which it covers" "$_P4" "End each SPEC line with \` covers: \` and the ids of the requirements it covers"
assert_contains "[Q4] covers comes before any evidence" "$_P4" 'before any ` evidence: `'

# ─── Q5: design's coverage call (#2369; was the spec-coverage stage) ─────────
print_test_section "Q5: design's coverage call judges the list"
_PROMPT="$TEST_TEMP_DIR/prompt.txt"
route_to_model() { printf '%s' "$2" > "$_PROMPT"; printf 'VERDICT: covered\nREASON: ok\n'; return 0; }
_S5="$TEST_TEMP_DIR/q5"; mkdir -p "$_S5/artifacts"
printf '%s\n' '# Design' '```acceptance' 'DSWORK-1[code]: the gate fails covers: RQITEM-1' '  When: it runs' '  Then: it is done' 'TESTFILES:' 'DSWORK-1: tests/t.sh' 'WIRING: none' '```' > "$_S5/artifacts/design.md"
_S5R="$(zb_test_requirements "$_S5/artifacts" '{"requirements":[{"id":"RQITEM-1","text":"the gate fails on a missing file"},{"id":"RQITEM-2","text":"the SPEC-2 label still passes"}]}')"
: > "$_PROMPT"
_design_coverage "$_S5/artifacts/design.md" "$(acceptance_requirements_list "$_S5R")" T2 >/dev/null 2>&1
_P5="$(cat "$_PROMPT")"
assert_contains "[Q5] the coverage prompt lists RQITEM-1 with its text" "$_P5" "- RQITEM-1: the gate fails on a missing file"
assert_contains "[Q5] and RQITEM-2, whose words mention a SPEC label" "$_P5" "- RQITEM-2: the SPEC-2 label still passes"
assert_contains "[Q5] and says the list is what to judge" "$_P5" "Judge every requirement in REQUIREMENTS"

# ─── Q6: issue-acceptance ────────────────────────────────────────────────────
print_test_section "Q6: issue-acceptance judges the list"
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh"
route_to_model() { printf '%s' "$2" > "$_PROMPT"; printf 'VERDICT: pass\nREASON: ok\n'; return 0; }
resolve_tier() { printf 'T2'; }
_S6="$TEST_TEMP_DIR/q6"; mkdir -p "$_S6/artifacts" "$_S6/in"; printf '{}' > "$_S6/pipeline-state.json"
zb_test_issue_output "$_S6/in" "Make the gate fail." >/dev/null
cp "$_S5/artifacts/design.md" "$_S6/in/design.md"
cp "$_S5R" "$_S6/in/intake-records.json"
jq -n --arg i "$_S6/in/intake-result.json" --arg d "$_S6/in/design.md" --arg r "$_S6/in/intake-records.json" \
    '{inputs: {a: $i, b: $d, c: $r}}' > "$_S6/stage-inputs.json"
: > "$_PROMPT"
ZBUILD_STAGE_INPUTS="$_S6/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_S6/artifacts" ZBUILD_REPO_ROOT="$_Q4" \
    issue_acceptance_run issue-acceptance "$_S6/pipeline-state.json" >/dev/null 2>&1
_P6="$(cat "$_PROMPT")"
assert_contains "[Q6] the issue-acceptance prompt lists RQITEM-1 with its text" "$_P6" "- RQITEM-1: the gate fails on a missing file"
assert_contains "[Q6] and RQITEM-2" "$_P6" "- RQITEM-2: the SPEC-2 label still passes"
assert_contains "[Q6] and judges each one" "$_P6" "Judge every requirement in ISSUE REQUIREMENTS"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
