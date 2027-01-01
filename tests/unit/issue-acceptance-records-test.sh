#!/usr/bin/env bash
# Tests: issue-acceptance writes records (#2679 R1, ADR-077; decided with the
# user 2026-12-07/08): it sees requirements and creates findings; its one call
# judges every open requirement and limit each run, in the record reply form,
# through the call take every stage uses. A requirement met gets its status,
# holds; one not met is a finding about it by its id. Its findings go to the
# creators of the kinds they fix (routed by fix: and ids): no topic files.
#
#   IAR1 [change] its manifest: records creates [finding], sees [requirement];
#                 its records file is an output (stage-output.json@1), its result a
#                 v2 result (stage-output.json@1), and it writes no routed-findings file
#   IAR2 [change] the prompt shows each requirement and limit as intake's records
#                 and asks, in the record form, for holds or a finding of its type
#                 (unmet, broken-limit, unasked, question) with a quote; the
#                 judging rules stay (the issue's words, not the SPECs)
#   IAR3 [change] every requirement and limit holds → pass, a holds answer each
#   IAR4 [change] one not met → fail; a finding of type unmet about it by its id,
#                 naming the kind that must change (change, or design-part), its
#                 quote; the reason names it
#   IAR5 [change] a broken limit → a broken-limit finding about it
#   IAR6 [change] a part of the change nothing asks for → an unasked finding
#                 about the change (fix: change), quoting the code
#   IAR15 [audit A2] the same claim stands; one quoting another line is new, the
#                 old closed; one overturned, raised again, is a new record
#   IAR7 [change] a question is a finding of type question about a requirement
#                 (fix: issue-text) and never stands for its verdict; one whose
#                 quote is not the issue's words is asked again once, then kept
#                 unchecked for its check, with a note, the rest kept (ADR-077 §9)
#   IAR8 [change] a requirement with no answer is asked again once; a finding whose
#                 quote is not in its file is asked again once, then kept, marked
#                 unchecked, for its check; standing, it fails the stage (#2598, #2679)
#   IAR9 [change] every open requirement is judged each run: a requirement now
#                 met closes its earlier unmet finding; one still unmet keeps its
#                 finding (one id, not a new one)
#   IAR10 [guard] a placeholder issue is never a pass
#   IAR20 [guard] a finding about a requirement intake no longer lists is
#            closed by its own step after its take (#2775, ADR-068 §6.2)
#   IAR11 [change] with no requirement or limit left (a prose-only issue, every
#                 one removed), the change is still judged against the issue's
#                 own words: an unmet finding about the issue fails the stage, and
#                 nothing raised passes it (decided with the user 2026-12-09)
#   IAR21 [change] a finding kept unchecked is judged by its check call, as a
#                 lens's is: confirmed with a quote, it stands and fails the stage
#   IAR22 [change] ...overturned with a quote, it is dropped and the stage passes
#   IAR23 [change] with no finding unchecked, no check call is made
#   IAR26 [change] a finding of its own another stage answers not-required is taken,
#                 and judged by its check that round though none is unchecked:
#                 closed when nothing the issue asks for needs it, left to the
#                 issue's author (ADR-068 §4, ADR-069 §7)
#   IAR27 [change] answered fixed, none unchecked: no check call is made
#   IAR28 [change] answered not-required, and the main call then says its requirement
#                 holds: nothing closes it before its check judges it; confirmed, it
#                 stands (closed by a later round's holds), never left to the issue's author
#   IAR29 [change] ...nor when the main call gives it a status itself: only its check moves it
#   IAR30 [guard]  a records file it cannot read for those answers ends the stage broken,
#                 naming why, never a pass that skipped the check
#   IAR24 [change] a confirm quoting the finding's own quote is refused
#   IAR31 [change] its main call is given the rules its check judges a finding
#                 by, word for word the check's (ADR-067 §7)
#   IAR25 [change] a check call whose reply cannot be used ends the stage
#                  unusable, as every stage's check does, never a judged fail
#   IAR18 [change] it sees the change (#2737, ADR-077 amended): shown build's change
#                 record, asked its status on it, and that status is kept
#   IAR19 [change] that status is owed: a reply with none, and no finding, is
#                 asked again, naming it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../lib/judged-section.sh
source "$REPO_ROOT/tests/lib/judged-section.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"

print_test_header "issue-acceptance writes records (#2679)"
setup_test_env "issue-acceptance-records"
_test_cleanup_hook() { cleanup_test_env; }
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_RUN_ID=iar ZBUILD_STAGE_TRY=1

PLUGIN_DIR="$REPO_ROOT/plugins/agent/issue-acceptance"
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
export ZBUILD_CURRENT_STAGE=issue-acceptance   # the stage its code runs as (ADR-054)
source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
set +e

# The model is faked at the router's own wrapper; the answer for call N is
# _IAR_ANSWER_N, else _IAR_ANSWER.
_IAR_PROMPT="$TEST_TEMP_DIR/prompt.txt"; _IAR_CALLS="$TEST_TEMP_DIR/calls"
_IAR_ANSWER="" _IAR_ANSWER_2="" _IAR_ANSWER_3=""
_route_call_claude() {
    printf 'x\n' >> "$_IAR_CALLS"; printf '%s' "${_ROUTE_PROMPT:-$*}" > "$_IAR_PROMPT"
    local n; n="$(grep -c x "$_IAR_CALLS")"; cp "$_IAR_PROMPT" "$_IAR_PROMPT.$n"
    if [[ "$n" -ge 3 && -n "$_IAR_ANSWER_3" ]]; then _ROUTE_RESPONSE="$_IAR_ANSWER_3"
    elif [[ "$n" -ge 2 && -n "$_IAR_ANSWER_2" ]]; then _ROUTE_RESPONSE="$_IAR_ANSWER_2"; else _ROUTE_RESPONSE="$_IAR_ANSWER"; fi
    return 0
}

REQS='{"requirements":[{"id":"RQINDX-1","text":"the plugin reads its inputs from the index"},{"id":"RQPUSH-1","text":"an interrupted push reports unavailable"},{"id":"RQPATH-1","text":"Do not name an artifact path in code","limit":true}]}'
# _setup <name> — a run: intake's requirements and result, design's records,
# the change and its test run, each made by its writer; the repository holds
# the code the quotes name.
_setup() {
    _S="$TEST_TEMP_DIR/$1"; _A="$_S/artifacts"; local _in="$_S/inputs/artifacts"
    mkdir -p "$_A" "$_in"; : > "$_IAR_CALLS"
    printf '{}' > "$_S/pipeline-state.json"
    printf '%s\n' '#!/usr/bin/env bash' 'gate="$(jq -r .inputs.gate "$ZBUILD_STAGE_INPUTS")"' 'printf "%s\n" "$gate" >> extra.log' > "$_S/p.sh"
    zb_test_requirements "$_in" "$REQS" >/dev/null
    zb_test_intake_result "$_in" "Migrate the plugin: it reads its inputs from the index; an interrupted push reports unavailable; no artifact path in code." >/dev/null
    ZBUILD_RUN_ID=ia ZBUILD_STAGE_TRY=1 zb_test_design "$_in" $'DSINDX: proposed — the plugin reads its inputs from the index\ntype: spec\ntag: code\nrequirements: RQINDX-1\nparts: When: the plugin runs\nparts: Then: it reads the index' >/dev/null
    printf '%s\n' 'diff --git a/p.sh b/p.sh' '+gate="$(jq -r .inputs.gate "$ZBUILD_STAGE_INPUTS")"' > "$_in/diff.patch"
    zb_test_test_run_output "$_in" pass 1 0 >/dev/null
    # The index as the dispatch hands it: its records files by declared type.
    _IX=("hydrate_records=$_in/hydrate-output.json" "intake_records=$_in/intake-output.json" "intake_result=$_in/intake-output.json" "design_records=$_in/design-output.json" \
        "diff_patch=$_in/diff.patch" "test_results=$_in/test-output.json")
    zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}"
    export ZBUILD_STAGE_INPUTS="$_S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_A" ZBUILD_REPO_ROOT="$_S"
}
# The engine's blocks as its dispatch writes them: Records draws the
# records it sees (ADR-067 §2).
_run() { : > "$_IAR_PROMPT"; zb_test_dispatch_blocks issue-acceptance "$_S" hydrate intake design build test; issue_acceptance_run issue-acceptance "$_S/pipeline-state.json" >/dev/null 2>&1; }
_res() { jq -r "$1" "$_A/issue-acceptance-output.json" 2>/dev/null || echo MISSING; }
_recs() { jq -r "$1" "$_A/issue-acceptance-output.json" 2>/dev/null || echo MISSING; }
HOLDS_ALL=$'RQINDX-1: holds — the plugin reads .inputs.gate from the index\n\nRQPUSH-1: holds — the push reports unavailable when interrupted\n\nRQPATH-1: holds — no artifact path is named'

print_test_section "IAR1: its stage file"
M="$REPO_ROOT/config/stages/issue-acceptance.yaml"   # its stage file (ADR-054)
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
_c=""; zb_manifest_records_v _c "$M" creates; _s=""; zb_manifest_records_v _s "$M" answers
assert_eq "[IAR1] it creates findings and answers requirements and the change (#2737)" "finding|requirement change" "$_c|$_s"
source "$REPO_ROOT/core/plugin-registry/output-paths.sh"
_rows=""; _registry_output_rows_v _rows "$M"
assert_contains "[IAR1] its records file is an output" "$_rows" "issue-acceptance-output.json"$'\x1f'"stage-output.json@1"
assert_contains "[IAR1] its result is a v2 result" "$_rows" "stage-output.json@1"$'\x1f'
assert_eq "[IAR1] it writes no routed-findings file" "0" "$(grep -c 'routed-findings.json' "$M" || true)"

print_test_section "IAR2: the prompt"
_setup s2; _IAR_ANSWER="$HOLDS_ALL"; _run
_p="$(cat "$_IAR_PROMPT")"
assert_contains "[IAR2] each requirement shown as intake's record" "$_p" "RQINDX-1"
assert_contains "[IAR2] ...the limit too" "$_p" "RQPATH-1"
assert_contains "[IAR2] holds asked, its why saying how the change meets it (the form is the engine's, #2887)" "$_p" "holds: its why says how"
for _t in unmet broken-limit unasked question; do assert_contains "[IAR2] ...and a finding of type $_t" "$_p" "type: $_t"; done
assert_contains "[IAR2] the judging rule: the issue's words, not the SPECs" "$_p" "judged against the issue's own words, not the SPECs"
assert_eq "[IAR2] no old verdict lines asked" "0" "$(grep -cE '^(MET|UNMET|UNASKED|KEPT|BROKEN):' <<< "$_p" || true)"

print_test_section "IAR3: every requirement holds"
assert_eq "[IAR3] → pass" "pass" "$(_res .outcome)"
assert_eq "[IAR3] a holds answer for each requirement and limit" "RQINDX-1 RQPATH-1 RQPUSH-1" "$(_recs '[.answers[] | select(.state == "holds") | .id] | sort | join(" ")')"
assert_eq "[IAR3] no finding" "0" "$(_recs '[.records[] | select(.kind == "finding" and .state == "open")] | length')"

print_test_section "IAR4: one not met"
_setup s4
_IAR_ANSWER=$'RQINDX-1: holds — read from the index\n\nIAPUSH: open — an interrupted push is not reported — ACCEPTED IF: an interrupted push reports unavailable\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log\n\nRQPATH-1: holds — none named'
_run
assert_eq "[IAR4] → fail" "fail" "$(_res .outcome)"
assert_eq "[IAR4] a finding of type unmet about the requirement, naming the change" "unmet|RQPUSH-1|change" \
    "$(_recs '[.records[] | select(.kind == "finding" and .state == "open")][0] | "\(.fields.type)|\(.fields.about)|\(.fields.fix)"')"
assert_contains "[IAR4] the reason names it" "$(_res .reason)" "RQPUSH-1"
_setup s4b
_IAR_ANSWER="${_IAR_ANSWER/fix: change/fix: design-part}"; _run
assert_eq "[IAR4] ...or the design part, when the design must change" "design-part" "$(_recs '[.records[] | select(.kind == "finding")][0].fields.fix')"
# #2853: its prompt offers every kind of the run on fix:, and its check keeps any of them.
_setup s4c
_IAR_ANSWER="${_IAR_ANSWER/fix: design-part/fix: requirement}"; _run
assert_eq "[#2853/RK1] ...or the requirement, a kind its prompt offers: kept, and judged" "fail|requirement" "$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].fields.fix')"

print_test_section "IAR5: a broken limit"
_setup s5
_IAR_ANSWER=$'RQINDX-1: holds — read from the index\n\nRQPUSH-1: holds — reported\n\nIAPATH: open — the change names a path — ACCEPTED IF: no artifact path in code\ntype: broken-limit\nabout: RQPATH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'
_run
assert_eq "[IAR5] → fail, a broken-limit finding about the limit" "fail|broken-limit|RQPATH-1" \
    "$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0] | "\(.fields.type)|\(.fields.about)"')"

print_test_section "IAR6: a part nothing asks for"
_setup s6
_IAR_ANSWER="$HOLDS_ALL"$'\n\nIAXTRA: open — the change writes extra.log, which no requirement asks for — ACCEPTED IF: it is taken out\ntype: unasked\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'
_run
assert_eq "[IAR6] → fail, an unasked finding about the change" "fail|unasked|change" \
    "$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0] | "\(.fields.type)|\(.fields.fix)"')"

# IAR16 (audit A2): raised again with its quote spaced otherwise, it is the
# same claim, never closed; IAR17: raised over a closed one, the closed one
# stays closed and the claim is raised anew (D-3, decided with the user 2026-12-15: a closed finding is never reopened).
_IAR_ANSWER="$HOLDS_ALL"$'\n\nIAXTRA: open — the change writes extra.log, which no requirement asks for — ACCEPTED IF: it is taken out\ntype: unasked\nfix: change\nquote: p.sh |  printf "%s\\n" "$gate" >> extra.log'
_run
assert_eq "[IAR16] raised again, its quote spaced otherwise: the same record, still open, the stage still fails" "fail|IAXTRA-1 open" \
    "$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding") | "\(.id) \(.state)"] | join(" ")')"
_IAR_ANSWER="$HOLDS_ALL"; _run
_IAR_ANSWER="$HOLDS_ALL"$'\n\nIAXTRA: open — the change writes extra.log — ACCEPTED IF: it is taken out\ntype: unasked\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log\n\nIAGATE: open — the change prints the gate — ACCEPTED IF: it is taken out\ntype: unasked\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'
_run
assert_eq "[IAR17] two raised in one reply making the claim of a closed one: the closed one stays closed, the claim raised anew, the reply used" "fail|closed|yes" \
    "$(_res .outcome)|$(_recs '.records[] | select(.id == "IAXTRA-1") | .state')|$(_recs 'if any(.records[]; .kind == "finding" and .state == "open" and .id != "IAXTRA-1") then "yes" else "no" end')"

print_test_section "IAR7: a question"
_setup s7
_IAR_ANSWER="$HOLDS_ALL"$'\n\nIAWORD: open — does "the index" mean the stage input index? — ACCEPTED IF: the issue says which index\ntype: question\nquote: plugin reads its inputs from the index'
_run
assert_eq "[IAR7] a question fails nothing: every requirement holds, so the stage passes" "pass" "$(_res .outcome)"
assert_eq "[IAR7] a question finding about the issue's text, which must change (audit A2)" "question|HYTEXT-1|issue-text" \
    "$(_recs '[.records[] | select(.kind == "finding")][0] | "\(.fields.type)|\(.fields.about)|\(.fields.fix)"')"
_setup s7b
_IAR_ANSWER=$'RQPUSH-1: holds — reported\n\nRQPATH-1: holds — none\n\nIAWORD: open — which index? — ACCEPTED IF: the issue says\ntype: question\nquote: plugin reads its inputs from the index'
_IAR_ANSWER_2="$_IAR_ANSWER"; _run
assert_eq "[IAR7] a question never stands for the requirement's verdict: unusable" "unusable" "$(_res .outcome)"
_setup s7c
_IAR_ANSWER="$HOLDS_ALL"$'\n\nIAWORD: open — which index? — ACCEPTED IF: the issue says\ntype: question\nquote: nde'
_IAR_ANSWER_2="$_IAR_ANSWER" _IAR_ANSWER_3=$'IAWORD-1: overturned — the issue names the index\nquote: issue: the plugin reads its inputs from the index'; _run
# Decision: kept unchecked — the question is kept, marked unchecked, and its check judges it.
assert_eq "[IAR7] a question's quote must be whole words of the issue, not part of a word: asked again, then kept unchecked for the check, which overturns it; the rest kept" "3|pass|overturned" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].state')"
assert_contains "[IAR7] ...with a note saying why" "$(_res .reason)" "IAWORD's quote is not in the issue's words"
_IAR_ANSWER_3=""

print_test_section "IAR8: asked again; a bad quote costs only its finding"
_setup s8
_IAR_ANSWER=$'RQINDX-1: holds — read\n\nRQPATH-1: holds — none'; _IAR_ANSWER_2="$HOLDS_ALL"; _run
assert_eq "[IAR8] a requirement with no answer is asked again" "2|pass" "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)"
_setup s8b
_IAR_ANSWER=$'RQINDX-1: holds — read\n\nIAPUSH: open — not reported — ACCEPTED IF: reported\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | this line is not in the file at all\n\nRQPATH-1: holds — none'
_IAR_ANSWER_2="$_IAR_ANSWER"; _run
# Decision: kept unchecked — its check is asked too (calls 3 and 4). Decision: a failed check call maps the same way in every stage — its reply here cannot be used, so the stage is unusable.
assert_eq "[IAR8] a quote not in its file, twice → asked again, kept unchecked, its check asked; then unusable" "4|unusable" "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)"
assert_eq "[IAR8] ...the finding kept, marked unchecked" "1" "$(_recs '[.records[] | select(.kind == "finding" and (.fields.unchecked // "") != "")] | length')"

_setup s8c   # the take keeps the first reply when the re-ask is unusable: the stage reads that reply, not the rejected one
_IAR_ANSWER=$'RQINDX-1: holds — read\n\nIAPUSH: open — not reported — ACCEPTED IF: reported\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | this line is not in the file at all\n\nRQPATH-1: holds — none'
_IAR_ANSWER_2=$'RQINDX-1: holds — read\n\nRQPUSH-1: holds — reported'; _run
assert_eq "[IAR8] a kept first reply is the one the stage reads: its unmet finding stays open; its check unusable, the stage is too" "4|unusable|open" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].state')"

print_test_section "IAR9: every open requirement judged each run"
_setup s9
_IAR_ANSWER=$'RQINDX-1: holds — read\n\nIAPUSH: open — not reported — ACCEPTED IF: reported\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log\n\nRQPATH-1: holds — none'
_run; _fid="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
: > "$_IAR_CALLS"; ZBUILD_STAGE_TRY=2 _run
assert_contains "[IAR9] the next run asks about every open requirement again" "$(cat "$_IAR_PROMPT")" "RQINDX-1"
assert_eq "[IAR9] one still unmet keeps its finding, one id" "1|open" "$(_recs '[.records[] | select(.kind == "finding")] | length')|$(_recs ".records[] | select(.id == \"$_fid\") | .state")"
_IAR_ANSWER="$HOLDS_ALL"; : > "$_IAR_CALLS"; ZBUILD_STAGE_TRY=3 _run
assert_eq "[IAR9] one now met closes it" "closed|pass" "$(_recs ".records[] | select(.id == \"$_fid\") | .state")|$(_res .outcome)"

print_test_section "IAR10: a placeholder issue"
# An offline smoke run's stand-in: hydrate keeps no issue text (#1804), so the
# run's records hold none (#2680: no stage keeps a copy of the issue).
_setup s10; rm -f "$_S/inputs/artifacts/hydrate-output.json"; zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]:1}"
_IAR_ANSWER="$HOLDS_ALL"; _run
assert_eq "[IAR10] is never a pass" "fail" "$(_res .outcome)"

print_test_section "IAR11: no requirement left"
_setup s11; rm -f "$_S/inputs/artifacts/intake-output.json"
zb_test_requirements "$_S/inputs/artifacts" '{"requirements":[],"removed":[{"id":"RQPUSH-1","text":"an interrupted push reports unavailable"}]}' >/dev/null
_IAR_ANSWER=$'IAPUSH: open — the push is not reported — ACCEPTED IF: an interrupted push reports unavailable\ntype: unmet\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'
_IAR_ANSWER_2=""; _run
assert_contains "[IAR11] it is still asked, against the issue's own words" "$(cat "$_IAR_PROMPT")" "There are no requirement records: judge"
assert_eq "[IAR11] an unmet finding about the issue itself fails the stage" "1|fail|open" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].state')"
_IAR_ANSWER="LOOP_COMPLETE"; : > "$_IAR_CALLS"; ZBUILD_STAGE_TRY=2 _run
assert_eq "[IAR11] judged again with nothing raised: it passes, the finding closed" "1|pass|closed" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].state')"

# IAR12 (audit A2): a finding names one kind to fix; naming none, the change.
print_test_section "IAR12: a finding that names no kind to fix"
_setup s12
_IAR_ANSWER=$'RQINDX-1: holds — the plugin reads .inputs.gate from the index\n\nRQPATH-1: holds — no artifact path is named\n\nIAPUSH: open — the push is not reported — ACCEPTED IF: an interrupted push reports unavailable\ntype: unmet\nabout: RQPUSH-1\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'
_IAR_ANSWER_2=""; _run
assert_eq "[IAR12] asked once, the finding kept, about its requirement, the change to fix" "1|fail|RQPUSH-1|change" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0] | "\(.fields.about)|\(.fields.fix)"')"

# IAR13 (review on #2725): an unasked part is about the quoted file's change
# records; a records file that cannot be read stops the stage, named.
print_test_section "IAR13: what an unasked part is about; a file that cannot be read"
_setup s13; zb_test_change_record "$_S/inputs/artifacts" p.sh >/dev/null
_IX+=("build_records=$_S/inputs/artifacts/build-output.json"); zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}"
_IAR_ANSWER="$HOLDS_ALL"$'\n\nIAXTRA: open — the change writes extra.log, which no requirement asks for — ACCEPTED IF: it is taken out\ntype: unasked\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'
_IAR_ANSWER_2=""; _run
assert_eq "[IAR13] an unasked part is about the quoted file's change record" \
    "$(jq -r '[.records[] | select(.kind == "change") | .id] | join(" ")' "$_S/inputs/artifacts/build-output.json")" \
    "$(_recs '[.records[] | select(.kind == "finding")][0].fields.about')"
_setup s13b; printf '{"records": [' > "$_S/inputs/artifacts/lens-security-output.json"
_IX+=("lens_security_records=$_S/inputs/artifacts/lens-security-output.json"); zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}"
_run
assert_eq "[IAR13] a records file that cannot be read stops the stage, named, before it is asked (audit B: the router reads it first)" "broken|yes|0" \
    "$(_res .outcome)|$([[ "$(_res .reason)" == *lens-security-output.json* ]] && echo yes || _res .reason)|$(grep -c x "$_IAR_CALLS")"

# IAR14 (audit A2): with no requirement left, a finding is about the issue's
# current text, naming the one kind to fix.
print_test_section "IAR14: no requirement left"
_setup s14; rm -f "$_S/inputs/artifacts/intake-output.json"
zb_test_requirements "$_S/inputs/artifacts" '{"requirements":[],"removed":[{"id":"RQPUSH-1","text":"an interrupted push reports unavailable"}]}' >/dev/null
_IAR_ANSWER=$'IAPUSH: open — the push is not reported — ACCEPTED IF: an interrupted push reports unavailable\ntype: unmet\nfix: test\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'
_IAR_ANSWER_2=""; _run
_it14="$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current") | .id][0]' "$_S/inputs/artifacts/hydrate-output.json")"   # hydrate's texts (audit D2/D3)
assert_eq "[IAR14] about the issue's current text, its one kind to fix" "$_it14|test" \
    "$(_recs '[.records[] | select(.kind == "finding")][0] | "\(.fields.about)|\(.fields.fix)"')"

# IAR20 (#2775, ADR-068 §6.2): a finding about a requirement intake no
# longer lists is closed by issue-acceptance's own step after its take.
print_test_section "IAR20: a requirement intake removed"
_setup s20
_IAR_ANSWER=$'RQINDX-1: holds — read from the index\n\nIAPUSH: open — an interrupted push is not reported — ACCEPTED IF: an interrupted push reports unavailable\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log\n\nRQPATH-1: holds — none named'
_run
assert_eq "[IAR20] the finding about RQPUSH-1 is open" "open" "$(_recs '[.records[] | select(.kind == "finding")][0].state')"
# Intake's list now, written anew by its writer: RQPUSH-1 removed.
mkdir -p "$_S/before"; mv "$_S/inputs/artifacts/intake-output.json" "$_S/inputs/artifacts/hydrate-output.json" "$_S/before/"
zb_test_requirements "$_S/inputs/artifacts" '{"requirements":[{"id":"RQINDX-1","text":"the plugin reads its inputs from the index"},{"id":"RQPATH-1","text":"Do not name an artifact path in code","limit":true}],"removed":[{"id":"RQPUSH-1","text":"an interrupted push reports unavailable"}]}' >/dev/null
_IAR_ANSWER=$'RQINDX-1: holds — read from the index\n\nRQPATH-1: holds — none named'; ZBUILD_STAGE_TRY=2 _run
assert_eq "[IAR20] intake no longer lists RQPUSH-1: the finding is closed" "closed" "$(_recs '[.records[] | select(.kind == "finding")][0].state')"

# IAR15 (audit A2, F19/F20): the same claim — its type, record, kind and
# quote — stands; one quoting another line is a new finding, the old closed;
# one overturned, raised again, is a new record.
print_test_section "IAR15: the same claim, and one overturned"
_setup s15
_IAR_ANSWER=$'RQINDX-1: holds — read\n\nIAPUSH: open — not reported — ACCEPTED IF: reported\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log\n\nRQPATH-1: holds — none'
_run; _f15="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
printf 'the push is never reported here\n' >> "$_S/p.sh"
_IAR_ANSWER="${_IAR_ANSWER%%quote: *}quote: p.sh | the push is never reported here"$'\n\nRQPATH-1: holds — none'
ZBUILD_STAGE_TRY=2 _run
assert_eq "[IAR15] quoting another line: a new finding; the old claim closed" "closed|1" \
    "$(_recs ".records[] | select(.id == \"$_f15\") | .state")|$(_recs '[.records[] | select(.kind == "finding" and .state == "open")] | length')"
_f15b="$(_recs '[.records[] | select(.kind == "finding" and .state == "open")][0].id')"
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_move "$_A/issue-acceptance-output.json" issue-acceptance "$_f15b" overturned '{"text": "overturned"}' > /dev/null ) || echo "fixture: the move to overturned was refused" >&2
ZBUILD_STAGE_TRY=3 _run
assert_eq "[IAR15] raised again after it was overturned: a new open record; the overturned one as it was" "1|overturned" \
    "$(_recs "[.records[] | select(.kind == \"finding\" and .state == \"open\" and .id != \"$_f15b\")] | length")|$(_recs ".records[] | select(.id == \"$_f15b\") | .state")"

print_test_section "IAR21-23: its check call judges a finding kept unchecked"
_BADQ=$'RQINDX-1: holds — read\n\nIAPUSH: open — not reported — ACCEPTED IF: reported\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | this line is not in the file at all\n\nRQPATH-1: holds — none'
_setup s21; _IAR_ANSWER="$_BADQ" _IAR_ANSWER_2="$_BADQ"
_IAR_ANSWER_3=$'IAPUSH-1: confirmed — the push is never reported\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log'; _run
assert_eq "[IAR21] confirmed with a quote by its check (the third call): it stands, checked, and the stage fails" "3|fail|confirmed|" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0] | "\(.state)|\(.fields.unchecked // "")"')"
_s31="$(zb_test_judged_section "$_IAR_PROMPT.1")"
assert_eq "[IAR31] its main call is given the rules its check judges a finding by" "yes" "$([[ -n "${_s31// }" ]] && echo yes || echo no)"
assert_eq "[IAR31] ...word for word the check's (the third call)" "$(zb_test_judged_section "$_IAR_PROMPT.3")" "$_s31"
# The rules' own words, one or more for each rule.
_IAR31_W=("falls short" "judged against" "not the SPECs" "met only" "nothing calls" "tests must catch" "tests would catch" "puts off" "makes optional" "are not requirements" "is unmet" "outside assumption it does not handle")
assert_eq "[IAR31] neither prompt states one of those rules anywhere else" "|" \
    "$(zb_test_judged_words_outside "$_IAR_PROMPT.1" "${_IAR31_W[@]}")|$(zb_test_judged_words_outside "$_IAR_PROMPT.3" "${_IAR31_W[@]}")"
_setup s22; _IAR_ANSWER="$_BADQ" _IAR_ANSWER_2="$_BADQ"
_IAR_ANSWER_3=$'IAPUSH-1: overturned — the push is reported\nquote: p.sh | #!/usr/bin/env bash'; _run
assert_eq "[IAR22] overturned with a quote by its check: dropped, and the stage passes" "3|pass|overturned" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].state')"
_setup s24; _IAR_ANSWER="$_BADQ" _IAR_ANSWER_2="$_BADQ"
_IAR_ANSWER_3=$'IAPUSH-1: confirmed — it is not reported\nquote: p.sh | this line is not in the file at all'; _run
# Decision: a failed check call maps the same way — the refused confirm, asked again, leaves the check unusable.
assert_eq "[IAR24] confirmed quoting the finding's own quote: refused, as every answer is (ADR-077 §9); it stays unchecked, the stage unusable" "unusable|yes" \
    "$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0] | if (.fields.unchecked // "") != "" then "yes" else "no" end')"
# Decision: a quote is compared by where it lands — the finding's own quote, never found, lands nowhere: refused as not found.
assert_contains "[IAR24] ...saying why" "$(cat "$_IAR_PROMPT")" "IAPUSH-1's quote is not a whole line of p.sh"
_setup s25; _IAR_ANSWER="$_BADQ" _IAR_ANSWER_2="$_BADQ" _IAR_ANSWER_3="not the form at all"; _run
assert_eq "[IAR25] the check's reply unusable, asked again: the stage is unusable, not judged" "unusable" "$(_res .outcome)"
assert_eq "[IAR25] ...with the one event every stage's failed check emits" "unusable" \
    "$(jq -r 'select(.type == "stage.call_failed") | .data.disposition' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -n 1)"
_setup s23; _IAR_ANSWER=$'RQINDX-1: holds — read\n\nIAPUSH: open — not reported — ACCEPTED IF: reported\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log\n\nRQPATH-1: holds — none'
_IAR_ANSWER_2="" _IAR_ANSWER_3="IAPUSH-1: overturned — it should never be asked"; _run
assert_eq "[IAR23] no finding unchecked: one call, no check, the finding stands" "1|fail|open" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].state')"
_IAR_ANSWER_2="" _IAR_ANSWER_3=""

print_test_section "IAR26-27: a finding of its own answered not-required is judged by its check"
source "$REPO_ROOT/scripts/lib/records-seen.sh"
_IAR_UNMET=$'RQINDX-1: holds — read\n\nIAPUSH: open — not reported — ACCEPTED IF: reported\ntype: unmet\nabout: RQPUSH-1\nfix: change\nquote: p.sh | printf "%s\\n" "$gate" >> extra.log\n\nRQPATH-1: holds — none'
# _answer_by_build <state> <why>: build answers issue-acceptance's finding in its own
# file, through the records library's take, over the run's makers as the engine keeps them.
_answer_by_build() {
    local _bu="$_S/inputs/artifacts/build-output.json" _f _m
    _f="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
    zb_records_makers_v ZBUILD_RECORDS_MAKERS "$REPO_ROOT/plugins" build issue-acceptance; export ZBUILD_RECORDS_MAKERS
    _m="$(zb_rec_message engine build "$_f" "$_f" "$_A/issue-acceptance-output.json" "$_bu")"
    _BU_SAY="$_f: $1 — $2"; _bu_say() { printf '%s\n' "$_BU_SAY"; }
    _BU_RC=0; zb_rec_reply_take "$_bu" "$_m" '{"by":"build","prefix":"BU","creates":["finding","change"]}' _bu_say "p" > /dev/null 2> "$_S/build-take.err" || _BU_RC=$?
    [[ -s "$_bu" ]] && zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}" "build_records=$_bu"
}
_setup s26; _IAR_ANSWER="$_IAR_UNMET"; _run
_f26="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
assert_eq "[IAR26] (fixture) its finding is open, the stage fails" "fail|open" "$(_res .outcome)|$(_recs '[.records[] | select(.kind == "finding")][0].state')"
_answer_by_build not-required "the issue asks for no report of an interrupted push"
assert_eq "[IAR26] build's not-required answer to its finding is taken" "0" "$_BU_RC"
(( _BU_RC == 0 )) || cat "$_S/build-take.err"
: > "$_IAR_CALLS"; _IAR_ANSWER="$_IAR_UNMET" _IAR_ANSWER_2="$_f26: closed — no requirement asks for a report"; ZBUILD_STAGE_TRY=2 _run
assert_eq "[IAR26] its check is asked though none is unchecked, and closes it: the stage passes" "2|pass|closed" \
    "$(grep -c x "$_IAR_CALLS")|$(_res .outcome)|$(_recs "[.records[] | select(.id == \"$_f26\")][0].state")"
assert_contains "[IAR26] ...the check (the second call) was shown build's answer" "$(cat "$_IAR_PROMPT.2" 2>/dev/null)" "the issue asks for no report of an interrupted push"
_d="" _w="" _n=""; zb_rec_done_v _d _w _n "" "$ZBUILD_RECORDS_MAKERS" "$_A/issue-acceptance-output.json" "$_S/inputs/artifacts/build-output.json" 2>/dev/null
assert_contains "[IAR26] ...left to the issue's author" "$_ZB_REC_TO_AUTHOR" " $_f26 "
_setup s27; _IAR_ANSWER="$_IAR_UNMET"; _run
_answer_by_build fixed "the push now reports unavailable"
: > "$_IAR_CALLS"; _IAR_ANSWER="$_IAR_UNMET" _IAR_ANSWER_2="IAPUSH-1: closed — it should never be asked"; ZBUILD_STAGE_TRY=2 _run
assert_eq "[IAR27] answered fixed, none unchecked: one call, no check" "0|1" "$_BU_RC|$(grep -c x "$_IAR_CALLS")"
_setup s28; _IAR_ANSWER="$_IAR_UNMET"; _run
_f28="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
_answer_by_build not-required "the issue asks for no report of an interrupted push"
: > "$_IAR_CALLS"; _IAR_ANSWER="$HOLDS_ALL" _IAR_ANSWER_2="$_f28: confirmed — RQPUSH-1 asks that an interrupted push reports unavailable"; ZBUILD_STAGE_TRY=2 _run
_d="" _w="" _n=""; zb_rec_done_v _d _w _n "" "$ZBUILD_RECORDS_MAKERS" "$_A/issue-acceptance-output.json" "$_S/inputs/artifacts/build-output.json" 2>/dev/null
assert_eq "[IAR28] the main call says it holds: only the check judges it, and it is never left to the author" "2|confirmed|no" \
    "$(grep -c x "$_IAR_CALLS")|$(_recs "[.records[] | select(.id == \"$_f28\")][0].state")|$([[ "$_ZB_REC_TO_AUTHOR" == *" $_f28 "* ]] && echo yes || echo no)"
_setup s29; _IAR_ANSWER="$_IAR_UNMET"; _run
_f29="$(_recs '[.records[] | select(.kind == "finding")][0].id')"
_answer_by_build not-required "the issue asks for no report of an interrupted push"
: > "$_IAR_CALLS"; _IAR_ANSWER="$HOLDS_ALL"$'\n'"$_f29: closed — no longer found" _IAR_ANSWER_2="$_f29: confirmed — RQPUSH-1 asks that an interrupted push reports unavailable"; ZBUILD_STAGE_TRY=2 _run
_d="" _w="" _n=""; zb_rec_done_v _d _w _n "" "$ZBUILD_RECORDS_MAKERS" "$_A/issue-acceptance-output.json" "$_S/inputs/artifacts/build-output.json" 2>/dev/null
assert_eq "[IAR29] the main call closes it itself: only the check moves it, and it is never left to the author" "2|confirmed|no" \
    "$(grep -c x "$_IAR_CALLS")|$(_recs "[.records[] | select(.id == \"$_f29\")][0].state")|$([[ "$_ZB_REC_TO_AUTHOR" == *" $_f29 "* ]] && echo yes || echo no)"
_setup s30; _IAR_ANSWER="$_IAR_UNMET"; _run
_answer_by_build not-required "the issue asks for no report of an interrupted push"
# The view reads only plain files: a link stands in for a file it cannot read.
_bu30="$_S/inputs/artifacts/build-output.json"; mv "$_bu30" "$_bu30.real"; ln -s "$_bu30.real" "$_bu30"
: > "$_IAR_CALLS"; _IAR_ANSWER="$HOLDS_ALL" _IAR_ANSWER_2=""; ZBUILD_STAGE_TRY=2 _run
assert_eq "[IAR30] a records file it cannot read for a not-required answer: broken, never pass" "broken|yes" \
    "$(_res .outcome)|$([[ "$(_res .reason)" == *"records"* ]] && echo yes || echo "no: $(_res .reason)")"
_IAR_ANSWER_2=""; unset ZBUILD_RECORDS_MAKERS

print_test_section "IAR18: its status on the change it sees"
_setup s16; zb_test_change_record "$_S/inputs/artifacts" p.sh > /dev/null
zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}" "build_records=$_S/inputs/artifacts/build-output.json"
# The run's who-sees-what, as the engine makes it from its stages' files.
source "$REPO_ROOT/scripts/lib/records-seen.sh"
ZBUILD_RECORDS_SEEN=""; zb_records_seen_v ZBUILD_RECORDS_SEEN "$REPO_ROOT/plugins" \
    "$REPO_ROOT/config/stages/build.yaml" "$REPO_ROOT/config/stages/issue-acceptance.yaml"; export ZBUILD_RECORDS_SEEN
_IAR_ANSWER="$HOLDS_ALL"$'\n\nBUWORK-1: holds — the change reads the index and nothing else'; _run
_p="$(cat "$_IAR_PROMPT")"
assert_eq "[IAR18] one call: the prompt read is its first" "1" "$(grep -c x "$_IAR_CALLS")"
assert_contains "[IAR18] build's change record is in its prompt, in Records" "$_p" "- BUWORK-1 (answer this): the change to p.sh"
# (Its status on it is asked in the engine's rules: prompt-contract-every-stage-test.sh E14.)
assert_eq "[IAR18] ...and kept" "pass|holds" "$(_res .outcome)|$(_recs '[.answers[] | select(.id == "BUWORK-1") | .state][0] // "none"')"
_setup s17; zb_test_change_record "$_S/inputs/artifacts" p.sh > /dev/null
zb_test_stage_index "$_S/stage-inputs.json" "${_IX[@]}" "build_records=$_S/inputs/artifacts/build-output.json"
_IAR_ANSWER="$HOLDS_ALL"; _IAR_ANSWER_2="$HOLDS_ALL"$'\n\nBUWORK-1: holds — the change reads the index'; _run
assert_eq "[IAR19] no status on the change it sees, no finding: asked again" "2" "$(grep -c x "$_IAR_CALLS")"
assert_contains "[IAR19] ...naming the record it owes" "$(cat "$_IAR_PROMPT")" "BUWORK-1 is owed your status"
assert_eq "[IAR19] ...and the status given then is kept" "pass|holds" "$(_res .outcome)|$(_recs '[.answers[] | select(.id == "BUWORK-1") | .state][0] // "none"')"
_IAR_ANSWER_2=""
unset ZBUILD_RECORDS_SEEN

cleanup_test_env
print_test_results
exit $((FAIL > 0))
