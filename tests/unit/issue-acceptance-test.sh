#!/usr/bin/env bash
# Tests: issue-acceptance — does the finished change do what the ISSUE asked?
#
# Before this stage the issue was read once, by spec-coverage, before any code
# existed; every later check judged the SPECs. #1849 (run 36238164552) went
# green while two of the issue's own requirements were unmet: the plan narrowed
# "no artifact paths in code" to "no declared-input paths", and the issue's
# interruption → `unavailable` rule was never built. Nothing compared the code
# to the issue. Since #2679 its judgements are records (ADR-077): each
# requirement holds, or is a finding of its own about it by its id.
#
#   SPEC-1 [change]: the prompt carries the issue, the SPECs, the change (what
#                    it is pointed at: #2507, ADR-067 §7) and the test verdict
#                    — every piece the judgement needs
#   SPEC-2 [change]: a requirement the code does not meet → outcome fail, and the
#                    unmet requirement a finding about it, by its id (#2271)
#   SPEC-3 [change]: no fault class is asked for (#2271): the finding names the
#                    kinds that must change, and a FAULT line is no answer
#   SPEC-4 [change]: every requirement met → outcome pass
#   SPEC-5 [guard] : a placeholder issue is never a pass
#   SPEC-6 [change]: an unparseable answer is `unusable` (the engine retries it),
#                    never a pass
#   SPEC-7 [change]: inputs come from the engine's index only — no path in code
#   SPEC-8 [change]: simple.yaml runs it in build_test_cycle after the tests,
#                    and the loop's exit_when names it (#2368)
#   SPEC-9 [change]: the prompt judges what the tests must catch too, and asks
#                    whether the tests would catch a broken change (#2303)
#   SPEC-10 [change]: one finding per record, whole: a semicolon or a backtick in
#                    its words never splits it
#   SPEC-11 [change]: an answer that cannot be used is asked again once, at once,
#                    told what was wrong and shown the answer (ADR-067 §5); a
#                    second one is `unusable`; a failed call is not asked again
#   SPEC-12 [change]: a failing test it cannot quickly trace to the change is
#                    unmet with the reason, never investigated (#2476: on #1805
#                    run 42127743259 both round-2 calls spent their 600s on one)
#   SPEC-13 [change]: the judge sees the whole branch's change, not this round's
#                    alone (#2482)
#   SPEC-14 [change]: the findings it is given are answered (ADR-068 §4): a
#                    finding another stage raised about its records is shown to
#                    it, owed an answer, and its answer is kept in its records
#   UT1 [change]   (#2523, kept by #2679) a part nothing asks for in a test file
#                  is the tests' to undo: its finding names the kind test; one
#                  in any other file names change
#   UT2 [change]   (ADR-069 §3, kept by #2679; was checks-accepted-if A6) a part
#                  nothing asks for has one outcome, the change without it: its
#                  ACCEPTED IF is the engine's words, never the check's; an unmet
#                  finding keeps the check's, and one with none is used; an
#                  unasked part with none is taken the same way, not asked
#                  again (was trace-rule T9)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"

print_test_header "issue-acceptance: the change against the issue (#1849)"
setup_test_env "issue-acceptance"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_RUN_ID=ia ZBUILD_STAGE_TRY=1

PLUGIN_DIR="$REPO_ROOT/plugins/agent/issue-acceptance"
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
export ZBUILD_CURRENT_STAGE=issue-acceptance   # the stage its code runs as (ADR-054)
source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
# #2366: input results are made with the engine's writer.
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
set +e

# The model is faked at the router's own wrapper; call N's prompt is kept in
# $_IA_PROMPT.N and $_IA_PROMPT, its answer is _IA_A<N> (else _IA_ANSWER), and
# _IA_RC1 is the first call's rc.
_IA_PROMPT="$TEST_TEMP_DIR/prompt.txt"; _IA_N="$TEST_TEMP_DIR/n"
_IA_ANSWER="" _IA_A2="" _IA_RC1=0
_route_call_claude() {
    local n; n=$(( $(cat "$_IA_N" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$_IA_N"
    printf '%s' "${_ROUTE_PROMPT:-$*}" > "$_IA_PROMPT"; cp "$_IA_PROMPT" "$_IA_PROMPT.$n"
    if [[ $n -eq 1 ]]; then _ROUTE_RESPONSE="$_IA_ANSWER"; return "$_IA_RC1"; fi
    _ROUTE_RESPONSE="${_IA_A2:-$_IA_ANSWER}"; return 0
}

REQS='{"requirements":[{"id":"RQPATH-1","text":"no artifact paths in code"},{"id":"RQPUSH-1","text":"an interrupted push reports unavailable"}]}'
HOLDS=$'RQPATH-1: holds — no artifact path is named\n\nRQPUSH-1: holds — the push reports unavailable'
# _setup <name> [issue text] — a run with every input at a NON-standard path, named only by the index.
_setup() {
    _S="$TEST_TEMP_DIR/$1"; _A="$_S/artifacts"; local _in="$_S/inputs/artifacts"
    mkdir -p "$_A" "$_in"; printf '0' > "$_IA_N"; _IA_A2=""; _IA_RC1=0
    printf '{}' > "$_S/pipeline-state.json"
    printf '%s\n' '#!/usr/bin/env bash' 'gate="$(jq -r .inputs.gate "$ZBUILD_STAGE_INPUTS")"' 'printf "%s\n" "$gate" >> out/report.txt' > "$_S/p.sh"
    # #2364: each input as its writer makes it, found by what it is.
    zb_test_requirements "$_in" "$REQS" >/dev/null
    zb_test_intake_result "$_in" "${2:-Migrate the plugin. Acceptance: - [ ] no artifact paths in code - [ ] an interrupted push reports unavailable}" >/dev/null
    ZBUILD_RUN_ID=ia ZBUILD_STAGE_TRY=1 zb_test_design "$_in" $'DSINDX: proposed — the plugin reads its inputs from the index\ntype: spec\ntag: code\nrequirements: RQPATH-1\nparts: When: the plugin runs\nparts: Then: it reads the index' >/dev/null
    printf '%s\n' 'diff --git a/p.sh b/p.sh' '+gate="$(jq -r .inputs.gate "$ZBUILD_STAGE_INPUTS")"' > "$_in/diff.patch"
    zb_test_test_run_output "$_in" pass 1 0 >/dev/null
    # The index as the dispatch hands it: its records files by declared type.
    _IX=("hydrate_records=$_in/hydrate-output.json" "intake_records=$_in/intake-output.json" "intake_result=$_in/intake-output.json" "design_records=$_in/design-output.json" \
        "diff_patch=$_in/diff.patch" "test_results=$_in/test-output.json")
    zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}"
    # #2482: no git repository, so no branch diff — the index's diff.patch is the change.
    export ZBUILD_STAGE_INPUTS="$_S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_A" ZBUILD_REPO_ROOT="$_S"
}
_res() { jq -r "$1" "$_A/issue-acceptance-output.json" 2>/dev/null || echo MISSING; }
_recs() { jq -r "$1" "$_A/issue-acceptance-output.json" 2>/dev/null || echo MISSING; }
_run() { : > "$_IA_PROMPT"; zb_test_dispatch_blocks issue-acceptance "$_S" hydrate intake design build test; issue_acceptance_run "issue-acceptance" "$_S/pipeline-state.json" >/dev/null 2>&1; }
UNMET_PUSH=$'IAPUSH: open — the push failure is reported as broken — ACCEPTED IF: an interrupted push reports unavailable\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> out/report.txt'

print_test_section "SPEC-1: the prompt carries everything the judgement needs"
# Given — a run with no starting commit, and a stage scratch (#2660)
_setup s1; _IA_ANSWER="$HOLDS"
export ZBUILD_STAGE_SCRATCH="$_S/scratch"; mkdir -p "$ZBUILD_STAGE_SCRATCH"
# When — the check runs
_run
# Then — the prompt carries everything, the patch as a copy in the stage scratch
_p="$(cat "$_IA_PROMPT")"
_named="$(grep -oE "$ZBUILD_STAGE_SCRATCH/[A-Za-z0-9_./-]+" <<< "$_p" || true)"
_named="${_named%%$'\n'*}"; _named="${_named%.}"
assert_contains "[SPEC-1] the issue text" "$_p" "an interrupted push reports unavailable"
assert_contains "[SPEC-1] the SPEC text" "$_p" "the plugin reads its inputs from the index"
assert_contains "[SPEC-1] the change: with no starting commit, the patch it is pointed at" "$_named" "$ZBUILD_STAGE_SCRATCH/"
assert_eq "[SPEC-1] ...which holds the round's patch" "$(cat "$_S/inputs/artifacts/diff.patch")" "$(cat "$_named" 2>/dev/null)"
assert_contains "[SPEC-1] ...and the file in it" "$_p" "p.sh"
assert_contains "[SPEC-1] the test verdict" "$_p" "TEST VERDICT: pass"
# Cleanup
unset ZBUILD_STAGE_SCRATCH

print_test_section "SPEC-2: unmet by the code → fail, a finding about it"
_setup s2; _IA_ANSWER=$'RQPATH-1: holds — none named\n\n'"$UNMET_PUSH"; _run; _rc=$?
assert_eq "[SPEC-2] rc=0 (the verdict is in the artifact)" "0" "$_rc"
assert_eq "[SPEC-2] outcome=fail" "fail" "$(_res .outcome)"
assert_eq "[SPEC-2] output version 1 (#2366, #2754)" "1" "$(_res .output)"
assert_eq "[SPEC-2] no verdict or disposition field" "false" "$(_res 'has("verdict") or has("disposition")')"
assert_eq "[SPEC-2] no findings list: findings are records (audit D-2, D-3)" "false" "$(_res '.data | has("findings")')"
assert_eq "[SPEC-2] the unmet requirement is a finding about it, by its id" "unmet|RQPUSH-1" \
    "$(_recs '[.records[] | select(.kind == "finding" and .state == "open")][0] | "\(.fields.type)|\(.fields.about)"')"
assert_contains "[SPEC-2] ...saying why" "$(_recs '[.records[] | select(.kind == "finding")][0].text')" "the push failure is reported as broken"

print_test_section "SPEC-3: no fault class — what must change is named by kind"
_setup s3; _IA_ANSWER=$'FAULT: specification\n\n'"$HOLDS"; _IA_A2=$'FAULT: specification\n\n'"$HOLDS"; _run
# A FAULT line is no answer: it is left out alone (#2798), and the outcome is
# what the statuses that read say; nothing records the fault.
assert_eq "[SPEC-3] a FAULT line is no answer: left out, the outcome is the statuses'" "pass|no" \
    "$(_res .outcome)|$(grep -qi 'specification' "$_A/issue-acceptance-output.json" && echo yes || echo no)"
if grep -q 'FAULT' "$PLUGIN_DIR/plugin.sh"; then
    assert_fail "[SPEC-3] the prompt no longer asks for a fault" "FAULT still in plugin.sh"
else
    assert_pass "[SPEC-3] the prompt no longer asks for a fault"
fi
assert_contains "[SPEC-3] ...it asks which kinds must change" "$(cat "$_IA_PROMPT.1")" "fix names the kind that must change"

print_test_section "SPEC-4: every requirement met → pass"
_setup s4; _IA_ANSWER="$HOLDS"; _run
assert_eq "[SPEC-4] outcome=pass" "pass" "$(_res .outcome)"
assert_eq "[SPEC-4] no open finding on a pass" "0" "$(_recs '[.records[] | select(.kind == "finding" and .state == "open")] | length')"

print_test_section "SPEC-5: a placeholder issue is never a pass"
# An offline smoke run's stand-in: hydrate keeps no issue text (#1804), so the
# run's records hold none (#2680: no stage keeps a copy of the issue).
_setup s5; rm -f "$_S/inputs/artifacts/hydrate-output.json"; zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]:1}"
_IA_ANSWER="$HOLDS"; _run
assert_eq "[SPEC-5] outcome=fail" "fail" "$(_res .outcome)"
assert_contains "[SPEC-5] ...because the issue was unreadable" "$(_res .reason)" "the issue text is absent or a placeholder"

print_test_section "SPEC-6: an unparseable answer is unusable, never a pass"
_setup s6; _IA_ANSWER="I think it mostly looks fine?"; _run
assert_eq "[SPEC-6] outcome=unusable (the engine retries it)" "unusable" "$(_res .outcome)"

print_test_section "SPEC-7: inputs from the index only"
_setup s7
_IX=(); zb_test_stage_index "$_S/stage-inputs.json"
# Real-looking outputs on disk, but not in the index: they are not read.
zb_test_intake_result "$_A" "on-disk issue" >/dev/null
_IA_ANSWER="$HOLDS"; _run
assert_contains "[SPEC-7] no index entry → nothing to judge against, whatever is on disk" "$(_res .reason)" "the issue text is absent or a placeholder"
_code="$(grep -v '^[[:space:]]*#' "$PLUGIN_DIR/plugin.sh")"
for _f in intake.md design.md diff.patch test-output.json intake-output.json; do
    assert_eq "[SPEC-7] plugin.sh constructs no $_f path" "0" "$(grep -cF "$_f" <<< "$_code" || true)"
done

print_test_section "SPEC-8: wired into build_test_cycle as a gate"
_tpl="$REPO_ROOT/config/templates/simple.yaml"
_flow="$(awk '/^build_test_cycle:/{f=1} f&&/^  flow:/{g=1;next} g&&/^  [a-z_]+:/{exit} g&&/^    - /{print $2}' "$_tpl" | paste -sd, -)"
_ia_pos="$(tr ',' '\n' <<< "$_flow" | grep -n '^issue-acceptance$' | cut -d: -f1)"
_t_pos="$(tr ',' '\n' <<< "$_flow" | grep -n '^test$' | cut -d: -f1)"
if [[ -n "$_ia_pos" && "$_ia_pos" -gt "$_t_pos" ]]; then
    assert_pass "[SPEC-8] issue-acceptance runs after test"
else
    assert_fail "[SPEC-8] issue-acceptance runs after test" "flow: $_flow"
fi

# #2303: on #2035 this stage passed PR #2298 while the issue's "the tests must
# catch X" requirements were unmet. The prompt is built by the plugin's own
# composer, so a copy of the text cannot stand in for it.
print_test_section "SPEC-9: the whole issue is judged, including what the tests must catch (#2303)"
_p9="$(_ia_prompt "ISSUE-TEXT" "RECORDS" "SPEC-TEXT" "DIFF-TEXT" "pass" "")"
_p9="$(tr -s '[:space:]' ' ' <<< "$_p9")"
assert_contains "[SPEC-9] the composer built a real prompt (the issue text is in it)" "$_p9" "ISSUE-TEXT"
assert_eq "[SPEC-9] the prompt does not exempt requirements about how the change is verified" \
    "0" "$(grep -cF "proven by the pipeline itself" <<< "$_p9" || true)"
assert_eq "[SPEC-9] the prompt does not tell the model to skip any requirement" \
    "0" "$(grep -cF "never judge it here" <<< "$_p9" || true)"
assert_contains "[SPEC-9] the prompt says what the tests must catch is a requirement to judge" "$_p9" "including what its tests must catch"
assert_contains "[SPEC-9] the prompt asks whether the tests would catch a broken change" "$_p9" "if the change were broken, would its tests catch it?"
assert_contains "[SPEC-9] the narrowed-SPEC rule is kept" "$_p9" "a SPEC that narrowed a"
assert_contains "[SPEC-12] a failing test it cannot trace to the change is unmet, not investigated" \
    "$_p9" "A failing test you cannot trace to the change within a few reads: the requirement it bears on is unmet"
assert_contains "[SPEC-12] ...and it does not work out why the test fails" "$_p9" "Do not work out why a test fails"

print_test_section "SPEC-10: one finding per record, whole"
_setup s10
_IA_ANSWER=$'IAPATH: open — persist is not tested; only release is — ACCEPTED IF: no artifact paths in code\ntype: unmet\nabout: RQPATH-1\nfix: test\nquote: p.sh | printf "%s\\n" "$gate" >> out/report.txt\n\nIAPUSH: open — lint fails (eight files use `set +e`; one sets `set -e` mid-file) — ACCEPTED IF: an interrupted push reports unavailable\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> out/report.txt'
_run
assert_eq "[SPEC-10] two findings → two records" "2" "$(_recs '[.records[] | select(.kind == "finding")] | length')"
assert_contains "[SPEC-10] a semicolon inside a finding does not split it" "$(_recs '[.records[] | select(.kind == "finding")][0].text')" "persist is not tested; only release is"
assert_contains "[SPEC-10] ...nor a backticked one" "$(_recs '[.records[] | select(.kind == "finding")][1].text')" 'eight files use `set +e`; one sets `set -e` mid-file'

print_test_section "SPEC-11: an answer that cannot be used is asked again, with what was wrong"
_setup s11a; _IA_ANSWER="I think it mostly looks fine?"; _IA_A2="$HOLDS"; _run
assert_eq "[SPEC-11] asked twice" "2" "$(cat "$_IA_N")"
assert_contains "[SPEC-11] the second ask carries the first answer" "$(cat "$_IA_PROMPT.2")" "I think it mostly looks fine?"
assert_contains "[SPEC-11] ...and says what was wrong" "$(cat "$_IA_PROMPT.2")" "Your reply could not be used:"
assert_eq "[SPEC-11] the second answer is the judgement" "pass" "$(_res .outcome)"
_setup s11b; _IA_ANSWER="maybe?"; _IA_A2="still maybe?"; _run
assert_eq "[SPEC-11] asked twice, no more" "2" "$(cat "$_IA_N")"
assert_eq "[SPEC-11] still no answer: unusable" "unusable" "$(_res .outcome)"
_setup s11c; _IA_ANSWER=""; _IA_RC1=1; _IA_A2="$HOLDS"; _run
assert_eq "[SPEC-11] a failed call is not asked again" "1" "$(cat "$_IA_N")"

print_test_section "SPEC-13: the judge sees the whole branch's change, not this round's alone (#2482)"
_setup s13
_R13="$TEST_TEMP_DIR/r13"; mkdir -p "$_R13"
(
    cd "$_R13" || exit 1
    git init -q -b main . && git config user.email t@t && git config user.name t
    printf 'base\n' > p.sh && git add p.sh && git commit -q -m base
    git checkout -q -b zbuild/issue-1
    printf 'base\nemit_from_round_one\n' > p.sh && git commit -q -am round1
    printf 'base\nemit_from_round_one\nround_three_line\n' > p.sh && git commit -q -am round3
) >/dev/null 2>&1
printf '%s\n' 'diff --git a/p.sh b/p.sh' '+round_three_line' > "$_S/inputs/artifacts/diff.patch"
_IA_ANSWER="$HOLDS"; ZBUILD_REPO_ROOT="$_R13" _run
_p13="$(cat "$_IA_PROMPT")"
assert_contains "[SPEC-13] the judged change starts where the branch did, before round one" "$_p13" \
    "started at commit $(git -C "$_R13" rev-parse main)"
assert_contains "[SPEC-13] ...and names the file the rounds changed" "$_p13" "p.sh"

print_test_section "SPEC-14: the findings it is given are answered (ADR-068 §4)"
_setup s14; _IA_ANSWER=$'RQPATH-1: holds — none named\n\n'"$UNMET_PUSH"; _run
_fid="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
# Build disputes it, in build's own records file among the run's outputs, by its writer.
_bf=""; ZBUILD_RUN_ID=ia ZBUILD_STAGE_TRY=1 zb_rec_new_v _bf "$_S/inputs/artifacts/build-output.json" build finding BUDISP "the push is reported unavailable already" \
    "{\"type\": \"handed\", \"about\":\"$_fid\",\"fix\":\"finding\"}" >/dev/null 2>&1
# Records reach a stage only through the input index (audit B: F29).
_IX+=("build_records=$_S/inputs/artifacts/build-output.json"); zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}"
printf '0' > "$_IA_N"
_IA_ANSWER=$'RQPATH-1: holds — none named\n\n'"$UNMET_PUSH"$'\n\n'"${_bf}"$': wrong — the push failure is still reported as broken\nquote: p.sh | printf "%s\\n" "$gate" >> out/report.txt'
ZBUILD_STAGE_TRY=2 _run
assert_contains "[SPEC-14] the finding raised about its record is shown to it" "$(cat "$_IA_PROMPT")" "the push is reported unavailable already"
assert_eq "[SPEC-14] ...and its answer is kept in its records" "wrong" "$(_recs ".answers[] | select(.id == \"$_bf\") | .state")"

print_test_section "#2366: contract 3 and no verdict words"
_M="$PLUGIN_DIR/manifest.yaml"
assert_eq "[#2366] provides.output: 1" "1" "$(grep -cE '^[[:space:]]+output:[[:space:]]*1' "$_M" || true)"
assert_eq "[#2366] no valid_verdicts" "0" "$(grep -c 'valid_verdicts' "$_M" || true)"

print_test_section "UT1: an unasked part in a test file is the tests' (#2523)"
_setup ut1; mkdir -p "$_S/tests/unit" "$_S/lib"
printf 'assert_eq "the old flag test is changed" x y\n' > "$_S/tests/unit/r-test.sh"
printf 'UNASKED_CODE=1 is set here\n' > "$_S/lib/r.sh"
_IA_ANSWER="$HOLDS"$'\n\nIATEST: open — it changes an old test — ACCEPTED IF: the change without it\ntype: unasked\nquote: tests/unit/r-test.sh | assert_eq "the old flag test is changed" x y\n\nIACODE: open — it adds a flag — ACCEPTED IF: the change without it\ntype: unasked\nquote: lib/r.sh | UNASKED_CODE=1 is set here'
_run
assert_eq "[UT1] the part in a test file names the kind test; the other, change" "IACODE-1:change IATEST-1:test" \
    "$(_recs '[.records[] | select(.fields.type == "unasked") | "\(.id):\(.fields.fix)"] | sort | join(" ")')"

print_test_section "UT2: an unasked part's ACCEPTED IF is the engine's (ADR-069 §3)"
_setup ut2; mkdir -p "$_S/lib"; printf 'resume_required=0 is set here\n' > "$_S/lib/r.sh"
_IA_ANSWER=$'RQPATH-1: holds — none named\n\nIAPUSH: open — the push failure is reported as broken\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> out/report.txt\n\nIARULE: open — it drops the rule — ACCEPTED IF: the change without dropping the rule that --from-stage needs\ntype: unasked\nquote: lib/r.sh | resume_required=0 is set here'
_run
assert_eq "[UT2] an unmet finding with no ACCEPTED IF is used" "fail" "$(_res .outcome)"
assert_contains "[UT2] an unasked part's ACCEPTED IF is the engine's" "$(_recs '.records[] | select(.id == "IARULE-1") | .text')" "it drops the rule — ACCEPTED IF: the change without it"
_ut2="$(_recs '.records[] | select(.id == "IARULE-1") | .text')"
if [[ "$_ut2" == *"without dropping the rule"* ]]; then assert_fail "[UT2] ...not a condition the check wrote" "$_ut2"; else assert_pass "[UT2] ...not a condition the check wrote"; fi
assert_eq "[UT2] the prompt asks for no other outcome" "0" "$(grep -c 'or the requirement that asks for it' "$_IA_PROMPT" || true)"
_setup ut2b; mkdir -p "$_S/lib"; printf 'resume_required=0 is set here\n' > "$_S/lib/r.sh"
_IA_ANSWER=$'RQPATH-1: holds — none named\n\nRQPUSH-1: holds — reported\n\nIARULE: open — it drops the rule\ntype: unasked\nquote: lib/r.sh | resume_required=0 is set here'
_run
assert_contains "[UT2] an unasked part with no ACCEPTED IF is taken the same way" "$(_recs '.records[] | select(.id == "IARULE-1") | .text')" "it drops the rule — ACCEPTED IF: the change without it"
assert_eq "[UT2] ...and is not asked again" "1" "$(cat "$_IA_N")"

print_test_results
exit $((FAIL > 0))
