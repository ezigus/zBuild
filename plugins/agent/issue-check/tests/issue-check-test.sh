#!/usr/bin/env bash
# Tests: issue-check — before any design work, each of the issue's requirements
# is judged against the system as it is today (#2614, ADR-074).
#
# On #1722 run 45739271221 the issue asked for events from a check #2556 had
# removed, which ADR-040 says stay removed. Intake answers from the issue alone;
# design took the conflict for an unclear word and reversed the ADR. Nothing
# checked the issue against the code or the ADRs; the run spent 2h11m.
#
#   IC22 [audit A2]: a finding is the same claim — its requirement, type and
#        quote: one quoting another line is a new finding, the old one
#        closed; one overturned, raised again, is a new record
#   IC20 [change]: a limit is shown and judged with the requirements: it is a
#               requirement record issue-check sees, so it waits on its status
#   IC19 [change]: its judgements are records (#2678 R2, ADR-077): its
#               manifest sees requirements and creates findings; a requirement
#               still needed gets its status, holds, once for each move of it;
#               one not still needed is a finding about it by its id (its type,
#               its why and accepted-if in its text, its quote), closed on a
#               later try that judges it still needed or finds it no longer
#               listed; not needed again later, a new finding (D-3: a closed
#               finding is never reopened)
#   IC1 [code]: the prompt shows each requirement as intake's record (the
#               shared renderer) and asks, in the record reply form (#2678: no
#               NEEDED:/DONE: lines), for holds on each one still needed, a
#               finding of its type with a quote for each one that is not; no
#               better set of requirements (audit E, F21: what the issue could
#               ask instead is the finding's ACCEPTED IF)
#   IC2 [code]: every requirement still needed → pass, no finding
#   IC3 [change]: one already true, quoted → fail, exit 0 (audit C3: no stage
#               stops the run on its own; its finding waits on intake, and the
#               engine stops the run), the reason says the issue needs rewriting and names it; its finding
#               says what is wrong, the quote, and what the issue could ask
#               instead; the report lists it
#   IC4 [code]: one that contradicts an ADR, quoting the ADR's line → the same,
#               saying it contradicts the ADR
#   IC5 [code]: one about something that no longer exists → the same
#   IC6 [code]: a quote that is not in its file is asked again once, then that
#               finding is left out with a note and the rest kept; its
#               requirement is not judged, so the try ends unusable naming it —
#               the run never stops on a guess (audit E, F14: one rule)
#   IC7 [code]: a requirement with no line is asked again, then unusable
#   (IC8, a problem with no better set asked again: gone with the suggest
#   type, audit E F21)
#   IC23 [change]: (audit E, F21) a suggest record is refused: issue-check
#               declares no such type; asked again, then unusable
#   IC9 [guard]: a rerun judges again: an earlier stop is never kept
#   IC10 [code]: its call reads files, git and GitHub only, as the architect
#   IC11 [code]: no requirements (a goal run) → pass, nothing to check; an
#               issue run whose requirements intake did not write → broken
#   (review of #2614)
#   IC12 [code]: two problems → two findings, both named in the reason
#   IC13 [code]: a quote is checked for every judgement: none, one not in its
#               file, one in another file, under three words; a CONTRADICTS
#               quote is an ADR's line — each left out with a note (F14); a
#               finding of no declared type or about no requirement shown is
#               not the reply's form: asked again, then unusable
#   IC15 [code]: the stage changes no file of the repository
#   IC16 [code]: on a branch with this issue's earlier work, the system judged is
#               the commit the branch began from, not the branch
#   IC17 [code]: an issue that says it amends the ADR is not CONTRADICTS
#   IC18 [code]: the run's last comment (its open items) shows each problem with
#               its quote, and the better set of requirements, from its records
#   IC21 [change]: a line in the old form (NEEDED: …) is a form problem, asked
#               again
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/issue-check"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"

print_test_header "issue-check: the issue against the system as it is (#2614)"
setup_test_env "issue-check"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

# shellcheck source=../plugin.sh
export ZBUILD_CURRENT_STAGE=issue-check   # the stage its code runs as (ADR-078)
source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
# shellcheck source=../../../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
set +e

# The model call is mocked; everything else is the plugin's own code. Each call
# leaves a line, and the answer for call N is _IC_ANSWER_N (else _IC_ANSWER).
_IC_PROMPT="$TEST_TEMP_DIR/prompt.txt"; _IC_CALLS="$TEST_TEMP_DIR/calls"
_IC_ANSWER="" _IC_ANSWER_2=""
route_to_model() {
    printf 'x\n' >> "$_IC_CALLS"; printf '%s' "$2" > "$_IC_PROMPT"
    local n; n="$(grep -c x "$_IC_CALLS")"
    if [[ "$n" -ge 2 && -n "$_IC_ANSWER_2" ]]; then printf '%s\n' "$_IC_ANSWER_2"; else printf '%s\n' "$_IC_ANSWER"; fi
    return 0
}
resolve_tier() { printf 'T2'; }

ISSUE_TEXT="Shape-floor events carry the result's reason. R1: every shape_floor event has a reason. R2: a skip says it was a skip."

# _setup <name> [no-reqs] — a run whose inputs are made by their writers: the
# issue, and intake's requirements written by intake's own writer. The
# repository holds the lines a quote may name.
_setup() {
    _S="$TEST_TEMP_DIR/$1"; _A="$_S/artifacts"; local _in="$_S/inputs/artifacts"
    mkdir -p "$_A" "$_in" "$_S/docs/adr" "$_S/lib"
    printf '{}' > "$_S/pipeline-state.json"
    zb_test_issue_output "$_in" "$ISSUE_TEXT" >/dev/null
    if [[ "${2:-}" != no-reqs ]]; then
        (
            export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs
            # shellcheck source=../../intake/plugin.sh
            source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
            route_to_model() {
                if [[ "$2" == *"check the list of requirements"* ]]; then printf 'LOOP_COMPLETE\n'
                else printf 'RQEVNT: open — every shape_floor event has a reason.\nsource: HYTEXT-1:2\n\nRQSKIP: open — a skip says it was a skip.\nsource: HYTEXT-1:2\n'; fi
            }
            _intake_write_requirements "$_in" "$(jq -nc --arg b "$ISSUE_TEXT" '{title: "Shape-floor events", body: $b}')" "$(zb_test_issue_texts "$_in" "$(jq -nc --arg b "$ISSUE_TEXT" '{title: "Shape-floor events", body: $b}')")"
        ) >/dev/null 2>&1
    fi
    printf '%s\n' '# ADR-040' '- **The shape floor is removed**, with its check and its `shape_floor.*` events.' > "$_S/docs/adr/ADR-040.md"
    printf '%s\n' 'skip_reason="precondition_unmet" written with the skip' > "$_S/lib/check.sh"
    zb_test_stage_index "$_S/stage-inputs.json" "$_in"
    export ZBUILD_STAGE_INPUTS="$_S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_A" ZBUILD_REPO_ROOT="$_S"
    : > "$_IC_PROMPT"; : > "$_IC_CALLS"; _IC_ANSWER=""; _IC_ANSWER_2=""
}
# _intake_reply <records> <reply> — a later intake writing reply on its records,
# through intake's own take (the model stubbed), as a later run's intake makes it.
_intake_reply() {
    ( export ZBUILD_CURRENT_STAGE=intake; source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      _IR="$2" _IREQ_TEXTS="${1%/*}/hydrate-records.json"; route_to_model() { if [[ "$2" == *"check the list of requirements"* ]]; then printf 'LOOP_COMPLETE\n'; else printf '%s\n' "$_IR"; fi; }
      _ireq_take write "$1" "$(_ireq_issue_text "$(jq -nc --arg b "$ISSUE_TEXT" '{title: "Shape-floor events", body: $b}')")" ) >/dev/null 2>&1
}
_res() { jq -r "$1" "$_A/issue-check-result.json" 2>/dev/null || echo MISSING; }
# Its records: the open findings of a type (problem: every type but suggest).
_open() { jq -r --arg t "$1" '[.records[]? | select(.kind == "finding" and .state == "open")
    | select(if $t == "problem" then .fields.type != "suggest" else .fields.type == $t end)] | '"${2:-length}" "$_A/issue-check-records.json" 2>/dev/null || echo 0; }
_sum() { cat "$_A/issue-check-summary.md" 2>/dev/null; }
_run() { _RC=0; issue_check_run "issue-check" "$_S/pipeline-state.json" >/dev/null 2>&1 || _RC=$?; }

H_E='RQEVNT-1: holds — still needed' H_S='RQSKIP-1: holds — still needed'
DONE_S=$'ICSKIP: open — the skip already says it was a skip, with its reason — ACCEPTED IF: the requirement is dropped\ntype: already-true\nabout: RQSKIP-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'

print_test_section "IC1: the prompt"
_setup ic1
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
_p="$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")"
assert_contains "[IC1] it shows each requirement as intake's record" "$_p" "RQEVNT-1: open — every shape_floor event has a reason."
assert_contains "[IC1] ...the second too" "$_p" "RQSKIP-1: open — a skip says it was a skip."
assert_contains "[IC1] it holds the issue" "$_p" "R2: a skip says it was a skip."
assert_contains "[IC1] it asks for holds on one still needed, in the record form" "$_p" "<the requirement's id>: holds — <why it is still needed>"
assert_contains_lines "[IC1] ...and a finding of its type for one that is not" "$(cat "$_IC_PROMPT")" \
    $'ICCODE: open — <what is wrong> — ACCEPTED IF: <what the issue could ask instead, or: the requirement is dropped>\ntype: <already-true, contradicts-adr or gone>\nabout: <the requirement\'s id>\nquote: <file> | <the line that shows it>'
assert_contains "[IC1] ...contradicts an ADR" "$_p" "contradicts-adr"
assert_contains "[IC1] ...about something that no longer exists" "$_p" "gone —"
assert_eq "[IC1] it asks for no better set of requirements (F21)" "no" "$([[ "$_p" == *"type: suggest"* ]] && echo yes || echo no)"
assert_contains "[IC1] it is told to read the ADRs" "$_p" "docs/adr"

print_test_section "IC2: every requirement still needed"
_setup ic2
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC2] pass" "pass" "$(_res .outcome)"
assert_eq "[IC2] its result holds no findings list: findings are records (audit D-2, D-3)" "false" "$(_res '.data | has("findings")')"
assert_eq "[IC2] no finding" "0" "$(_open problem)"
assert_eq "[IC2] one call" "1" "$(grep -c x "$_IC_CALLS")"

print_test_section "IC3: one already true today"
_setup ic3
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC3] it found the issue wrong: fail, not a stop of its own (audit C3)" "fail" "$(_res .outcome)"
assert_contains "[IC3] the reason says the issue needs rewriting" "$(_res .reason)" "the issue needs rewriting"
assert_contains "[IC3] ...and names the requirement" "$(_res .reason)" "RQSKIP-1"
assert_eq "[IC3] the stage ends 0: it finished; its finding stops the run, not its exit" "0" "$_RC"
assert_eq "[IC3] its records: the problem" "1" "$(_open problem)"
_f="$(_open problem '.[0] | "\(.text) \(.fields.quote)"')"
assert_contains "[IC3] the report says it is already true" "$(_sum)" "already true today"
assert_contains "[IC3] ...why" "$_f" "the skip already says it was a skip"
assert_contains "[IC3] ...the quote" "$_f" 'lib/check.sh | skip_reason="precondition_unmet" written with the skip'
assert_contains "[IC3] ...and what would settle it" "$_f" "ACCEPTED IF: the requirement is dropped"
assert_contains "[IC3] the report names the requirement" "$(_sum)" "RQSKIP-1"
assert_eq "[IC3] the result keeps no suggestions (F21)" "false" "$(_res '.data | has("suggested")')"
for _t in design test code; do
    assert_file_not_exists "[IC3] no stage is sent it ($_t): it is the operator's" "$_A/issue-check-$_t-result.json"
done

print_test_section "IC4: one that contradicts an ADR"
_setup ic4
_IC_ANSWER=$'ICEVNT: open — ADR-040 removed the shape floor and its events — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: contradicts-adr\nabout: RQEVNT-1\nquote: docs/adr/ADR-040.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.\n\n'"$H_S"
_run
assert_eq "[IC4] fail" "fail" "$(_res .outcome)"
assert_contains "[IC4] the report says it contradicts an ADR" "$(_sum)" "RQEVNT-1 (every shape_floor event has a reason.) contradicts an ADR"
assert_contains "[IC4] ...quoting the ADR" "$(_open problem '.[0].fields.quote')" "docs/adr/ADR-040.md | - **The shape floor is removed**"

print_test_section "IC5: one about something that no longer exists"
_setup ic5
_IC_ANSWER=$'ICEVNT: open — the shape-floor check was removed; the acceptance check replaced it — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: gone\nabout: RQEVNT-1\nquote: docs/adr/ADR-040.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.\n\n'"$H_S"
_run
assert_eq "[IC5] fail" "fail" "$(_res .outcome)"
assert_contains "[IC5] the report says it no longer exists" "$(_sum)" "no longer exists"

print_test_section "IC6: a quote that is not there"
_setup ic6
_IC_ANSWER=$'ICEVNT: open — it is done — ACCEPTED IF: the requirement is dropped\ntype: already-true\nabout: RQEVNT-1\nquote: lib/check.sh | skip_reason="other" written elsewhere\n\n'"$H_S"
_run
assert_eq "[IC6] asked again once" "2" "$(grep -c x "$_IC_CALLS")"
assert_eq "[IC6] then the finding is left out, the rest kept: RQSKIP-1's holds written, no finding" "RQSKIP-1 holds|0" \
    "$(jq -r '[.answers[]? | "\(.id) \(.state)"] | join("|")' "$_A/issue-check-records.json" 2>/dev/null)|$(_open problem)"
assert_eq "[IC6] ...its requirement not judged: the try ends unusable — never a stop on a guess" "unusable" "$(_res .outcome)"
assert_contains "[IC6] ...naming the requirement" "$(_res .reason)" "RQEVNT-1"
assert_contains "[IC6] ...and the note says which quote" "$(_res .reason)" 'written elsewhere'
_setup ic6b
_IC_ANSWER=$'ICEVNT: open — it is done — ACCEPTED IF: the requirement is dropped\ntype: already-true\nabout: RQEVNT-1\nquote: lib/check.sh | skip_reason="other" written elsewhere\n\n'"$H_S"
_IC_ANSWER_2="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC6] a re-ask answered well is used" "pass" "$(_res .outcome)"

print_test_section "IC7: a requirement with no line"
_setup ic7
_IC_ANSWER="$H_E"
_run
assert_eq "[IC7] asked again once" "2" "$(grep -c x "$_IC_CALLS")"
assert_eq "[IC7] then unusable" "unusable" "$(_res .outcome)"
assert_contains "[IC7] ...naming it" "$(_res .reason)" "RQSKIP-1"

print_test_section "IC23: no suggest type (F21)"
_setup ic23
_IC_ANSWER="$DONE_S"$'\n\n'"$H_E"$'\n\nICSUGG: open — a skip says it was a skip\ntype: suggest'
_run
assert_eq "[IC23] a suggest record: asked again once" "2" "$(grep -c x "$_IC_CALLS")"
assert_eq "[IC23] ...then unusable: issue-check declares no such type" "unusable" "$(_res .outcome)"

print_test_section "IC9: a rerun judges again"
_setup ic9
_IC_ANSWER="$DONE_S"$'\n\n'"$H_E"
_run
: > "$_IC_CALLS"; _IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC9] the rerun calls the model" "1" "$(grep -c x "$_IC_CALLS")"
assert_eq "[IC9] ...and its verdict is this run's" "pass" "$(_res .outcome)"

print_test_section "IC10: its call reads only, as the architect"
_mf="$REPO_ROOT/config/stages/issue-check.yaml"   # its stage file (ADR-078; roles are gone)
assert_eq "[IC10] its one call reads files, git and GitHub" "[read-files, read-git, read-github]" \
    "$(awk '/^calls:/{c=1; next} c && /main:/ {sub(/^[[:space:]]*main:[[:space:]]*/, ""); print; exit}' "$_mf")"
assert_eq "[IC10] ...as the architect" "architect" \
    "$(awk '/^personas:/{c=1; next} c && /main:/ {print $2; exit}' "$_mf")"

print_test_section "IC11: no requirements to check"
_setup ic11 no-reqs
zb_test_stage_index "$_S/stage-inputs.json"
_IC_ANSWER="$H_E"
_run
assert_eq "[IC11] a goal run passes" "pass" "$(_res .outcome)"
assert_eq "[IC11] no call" "0" "$(grep -c x "$_IC_CALLS")"
_setup ic11b no-reqs
zb_test_stage_index "$_S/stage-inputs.json" "$_S/inputs/artifacts"
_run
assert_eq "[IC11] an issue whose requirements were not written → broken" "broken" "$(_res .outcome)"

print_test_section "IC12: two problems"
_setup ic12
_IC_ANSWER="$DONE_S"$'\n\nICEVNT: open — ADR-040 removed them — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: contradicts-adr\nabout: RQEVNT-1\nquote: docs/adr/ADR-040.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.'
_run
assert_eq "[IC12] two problems" "2" "$(_open problem)"
assert_contains "[IC12] the reason names one" "$(_res .reason)" "RQSKIP-1 is already true today"
assert_contains "[IC12] ...and the other" "$(_res .reason)" "RQEVNT-1 contradicts an ADR"

print_test_section "IC13: a quote is checked for every judgement"
_ic13() {   # _ic13 <label> <block for RQEVNT-1> — a bad quote: left out with a note
    _setup "ic13-$RANDOM"
    _IC_ANSWER="$2"$'\n\n'"$H_S"
    _run
    assert_eq "[IC13] $1 → asked again, then left out: the rest kept, the try unusable naming RQEVNT-1" "2 unusable RQSKIP-1 0 yes" \
        "$(grep -c x "$_IC_CALLS") $(_res .outcome) $(jq -r '[.answers[]? | .id] | join(" ")' "$_A/issue-check-records.json" 2>/dev/null) $(_open problem) $([[ "$(_res .reason)" == *RQEVNT-1* ]] && echo yes || echo no)"
}
_ic13f() {   # _ic13f <label> <block for RQEVNT-1> — not the reply's form: nothing kept
    _setup "ic13-$RANDOM"
    _IC_ANSWER="$2"$'\n\n'"$H_S"
    _run
    assert_eq "[IC13] $1 → asked again, then unusable, nothing written" "2 unusable 0" \
        "$(grep -c x "$_IC_CALLS") $(_res .outcome) $(jq -r '[.answers[]?] | length' "$_A/issue-check-records.json" 2>/dev/null || echo 0)"
}
_ic13 "contradicts-adr with no quote" $'ICEVNT: open — ADR-040 removed them\ntype: contradicts-adr\nabout: RQEVNT-1'
_ic13 "gone with a quote not in its file" $'ICEVNT: open — removed\ntype: gone\nabout: RQEVNT-1\nquote: docs/adr/ADR-040.md | the shape floor stays forever'
_ic13 "already-true quoting a line from another file" $'ICEVNT: open — done\ntype: already-true\nabout: RQEVNT-1\nquote: lib/check.sh | - **The shape floor is removed**, with its check and its `shape_floor.*` events.'
_ic13 "a quote under three words" $'ICEVNT: open — done\ntype: already-true\nabout: RQEVNT-1\nquote: lib/check.sh | written'
_ic13 "contradicts-adr quoting a file that is not an ADR" $'ICEVNT: open — no\ntype: contradicts-adr\nabout: RQEVNT-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'
_ic13f "a finding of no type it declares" $'ICEVNT: open — done\ntype: obsolete\nabout: RQEVNT-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'
_ic13f "a finding about no requirement it was shown" $'ICEVNT: open — done\ntype: already-true\nabout: RQNONE-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'

print_test_section "IC21: the old form"
_setup ic21
_IC_ANSWER=$'NEEDED: RQEVNT-1\nNEEDED: RQSKIP-1'
_IC_ANSWER_2="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC21] a line in the old form is asked again; the record-form answer is used" "2|pass" "$(grep -c x "$_IC_CALLS")|$(_res .outcome)"
assert_contains "[IC21] ...naming the line" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "line 1: not in the form"

print_test_section "IC15: the stage changes no file"
_setup ic15
( cd "$_S" && git init -q -b main && git config user.email t@t && git config user.name t && printf 'artifacts/\ninputs/\npipeline-state.json\nstage-inputs.json\n' > .gitignore && git add -A && git commit -qm base ) >/dev/null 2>&1
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC15] the repository is as it was" "" "$(git -C "$_S" status --porcelain 2>/dev/null)"

print_test_section "IC16: the system is where the branch began"
_setup ic16
( cd "$_S" && git init -q -b main && git config user.email t@t && git config user.name t && printf 'artifacts/\ninputs/\npipeline-state.json\nstage-inputs.json\n' > .gitignore && git add -A && git commit -qm base \
  && git checkout -q -b zbuild/issue-1722 && printf 'earlier work\n' > lib/new.sh && git add -A && git commit -qm "earlier work on the issue" ) >/dev/null 2>&1
_base="$(git -C "$_S" rev-parse main)"
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
assert_contains "[IC16] the prompt names the commit the branch began from" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "the repository at commit $_base, where this run's branch began on the default branch"

print_test_section "IC17: an issue that amends the ADR"
assert_contains "[IC17] the prompt says such an issue is still needed" "$(tr -s "[:space:]" " " < "$_IC_PROMPT")" "An issue that names the ADR and says it amends or supersedes that statement is still needed"

print_test_section "IC18: the run's last comment"
# shellcheck source=../../../../scripts/lib/run-open-items.sh
source "$REPO_ROOT/scripts/lib/run-open-items.sh"
_setup ic18
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
# The engine saves the records before people see their ids (ADR-077).
mkdir -p "$_S/saved"; cp "$_A"/*-records.json "$_S/inputs/artifacts/intake-records.json" "$_S/saved/"
# The run's stages, so its records files are known (audit C2).
_oi="$(ZBUILD_INPUTS_FLOW="intake issue-check" open_items_json "$_S" 2>/dev/null | jq -r '.[].text' 2>/dev/null)"
assert_contains "[IC18] the open items name the problem" "$_oi" "RQSKIP-1"
assert_contains "[IC18] ...with its quote (escaped for the comment)" "$_oi" 'lib/check.sh \| skip\_reason="precondition\_unmet" written with the skip'

print_test_section "IC19: its judgements are records"
# shellcheck source=../../../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
_M="$REPO_ROOT/config/stages/issue-check.yaml"; _se=""; _cr=""; zb_manifest_records_v _se "$_M" sees; zb_manifest_records_v _cr "$_M" creates
assert_eq "[IC19] its manifest sees requirements and creates findings" "requirement|finding" "$_se|$_cr"
_setup ic19
_R="$_A/issue-check-records.json"
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC19] a requirement still needed: its status holds, by issue-check" "RQEVNT-1 holds" \
    "$(jq -r '[.answers[]? | "\(.id) \(.state)"] | join("|")' "$_R" 2>/dev/null)"
assert_eq "[IC19] one already true: an open finding about it, by its id, of its type, about the requirement kind" \
    "open|already-true|RQSKIP-1|requirement" \
    "$(jq -r '.records[]? | select(.kind == "finding" and .fields.type != "suggest") | "\(.state)|\(.fields.type)|\(.fields.about)|\(.fields.fix)"' "$_R" 2>/dev/null)"
assert_contains "[IC19] ...its quote kept" "$(jq -r '.records[]? | select(.kind == "finding" and .fields.type != "suggest") | .fields.quote' "$_R" 2>/dev/null)" "skip_reason="
assert_contains "[IC19] ...its why and what would settle it in its text" "$(jq -r '.records[]? | select(.kind == "finding" and .fields.type != "suggest") | .text' "$_R" 2>/dev/null)" "ACCEPTED IF: the requirement is dropped"
assert_eq "[IC19] the file is sound" "0" "$(zb_rec_check "$_R" >/dev/null 2>&1; echo $?)"
export ZBUILD_STAGE_TRY=2
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC19] a later try that judges it still needed: the finding closed; holds stated once for each move" "closed|RQEVNT-1 RQSKIP-1" \
    "$(jq -r '[.records[]? | select(.kind == "finding" and .fields.type != "suggest") | .state] | join(",")' "$_R")|$(jq -r '[.answers[]? | .id] | sort | join(" ")' "$_R")"
export ZBUILD_STAGE_TRY=3
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC19] not needed again: a new finding; the closed one stays closed" "closed,open|2" \
    "$(jq -r '[.records[]? | select(.kind == "finding" and .fields.type != "suggest") | .state] | join(",")' "$_R")|$(jq '[.records[]? | select(.kind == "finding" and .fields.type != "suggest")] | length' "$_R")"
# The person drops RQSKIP-1 from the issue; intake removes it (its own writer):
# issue-check's finding about it closes, though no try judges it again.
export ZBUILD_STAGE_TRY=31
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
_intake_reply "$_S/inputs/artifacts/intake-records.json" 'RQSKIP-1: removed — the issue dropped it'
export ZBUILD_STAGE_TRY=32
_IC_ANSWER="$H_E"
_run
assert_eq "[IC19] a finding whose requirement intake removed is closed" "closed" \
    "$(jq -r '[.records[]? | select(.kind == "finding") | .state] | unique | join(",")' "$_R")"
# Intake moves RQEVNT-1 (new words, with its own writer): a holds is owed again.
_intake_reply "$_S/inputs/artifacts/intake-records.json" 'RQEVNT-1: open — every shape_floor event carries a reason'
export ZBUILD_STAGE_TRY=4
_IC_ANSWER="$H_E"
_run
assert_eq "[IC19] after intake moves a requirement, issue-check states holds on it again" "2" \
    "$(jq '[.answers[]? | select(.id == "RQEVNT-1" and .state == "holds")] | length' "$_R")"
unset ZBUILD_STAGE_TRY

print_test_section "IC22: the same claim, and one overturned (audit A2)"
_setup ic22
_R="$_A/issue-check-records.json"; export ZBUILD_STAGE_TRY=1
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
_f21="$(jq -r '[.records[] | select(.kind == "finding" and .fields.type != "suggest")][0].id' "$_R")"
export ZBUILD_STAGE_TRY=2
printf '%s\n' 'the skip is written with its reason' >> "$_S/lib/check.sh"
_IC_ANSWER="$H_E"$'\n\n'"${DONE_S%%quote: *}quote: lib/check.sh | the skip is written with its reason"
_run
assert_eq "[IC22] the same requirement quoting another line: a new finding; the old claim closed" "closed|open" \
    "$(jq -r --arg i "$_f21" '[.records[] | select(.kind == "finding" and .fields.type != "suggest")] | "\(map(select(.id == $i))[0].state)|\(map(select(.id != $i))[0].state)"' "$_R")"
_f21b="$(jq -r --arg i "$_f21" '[.records[] | select(.kind == "finding" and .fields.type != "suggest" and .id != $i)][0].id' "$_R")"
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_move "$_R" issue-check "$_f21b" overturned '{"text": "overturned"}' > /dev/null ) || echo "fixture: the move to overturned was refused" >&2
export ZBUILD_STAGE_TRY=3
_run
assert_eq "[IC22] raised again after it was overturned: a new open record; the overturned one as it was" "1|overturned" \
    "$(jq -r --arg i "$_f21b" '[.records[] | select(.kind == "finding" and .fields.type != "suggest" and .state == "open" and .id != $i)] | length' "$_R")|$(jq -r --arg i "$_f21b" '.records[] | select(.id == $i) | .state' "$_R")"
unset ZBUILD_STAGE_TRY

print_test_section "IC20: limits are judged too"
_setup ic20
_intake_reply "$_S/inputs/artifacts/intake-records.json" $'RQSCOP: open — Do not touch the engine\nsource: HYTEXT-1:2\nlimit: true'
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\nRQSCOP-1: holds — still needed'
_run
assert_contains "[IC20] a limit is shown with the requirements, as intake's record" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "RQSCOP-1: open — Do not touch the engine"
assert_eq "[IC20] ...and gets its status like them, so it does not wait on issue-check for ever" "RQEVNT-1 RQSCOP-1 RQSKIP-1" \
    "$(jq -r '[.answers[]? | select(.state == "holds") | .id] | sort | join(" ")' "$_A/issue-check-records.json" 2>/dev/null)"

print_test_results
exit $((FAIL > 0))
