#!/usr/bin/env bash
# Tests: intake's repository check — before any design work, each of the
# issue's requirements is judged against the repository as it is (#2614,
# ADR-069; audit E: moved into intake as its third call, decided with the user
# 2026-12-15 — the issue-check stage is gone, its tags kept here).
#
# On #1722 run 45739271221 the issue asked for events from a check #2556 had
# removed, which ADR-069 says stay removed. Intake answered from the issue
# alone; design took the conflict for an unclear word and reversed the ADR.
#
#   IC22 [audit A2]: a finding is the same claim — its requirement, type and
#        quote: one quoting another line is a new finding, the old one
#        closed; one overturned, raised again, is a new record
#   IC20 [change]: a limit is shown and judged with the requirements
#   IC19 [change]: its judgements are intake's records: a requirement still
#               needed gets its status, holds, said by the repository check;
#               one not still needed is a finding about it by its id (its type,
#               its why and accepted-if in its text, its quote, fix:
#               requirement), closed on a later try that judges it still needed
#               or finds it no longer listed; not needed again later, a new
#               finding (D-3: a closed finding is never reopened)
#   IC1 [code]: the prompt shows each requirement as intake's record and asks,
#               in the record reply form, for holds on each one still needed, a
#               finding of its type with a quote for each one that is not; no
#               better set of requirements (audit E, F21)
#   IC2 [code]: every requirement still needed → pass, no finding
#   IC3 [change]: one already true, quoted → fail (no stop of its own: the
#               run stops by the standard rule, intake's findings), the reason
#               says the issue needs rewriting and names it; the report lists
#               it with its quote and what the issue could ask instead
#   IC4 [code]: one that contradicts an ADR, quoting the ADR's line
#   IC5 [code]: one about something that no longer exists
#   IC6 [code]: a quote that is not in its file is asked again once, then that
#               finding is left out with a note and the rest kept; its
#               requirement is not judged, so the try ends unusable naming it
#               (audit E, F14: one rule)
#   IC7 [code]: a requirement with no line is asked again, then unusable
#   IC23 [change]: (F21) a suggest record is refused: asked again, then unusable
#   IC9 [guard]: a rerun judges again a requirement with a finding about it:
#               an earlier stop is never kept
#   IC10 [code]: its call reads files and git only (no GitHub), as the
#               architect, at T2, within its own limits (audit E)
#   IC11 [change]: a goal run's text is judged whole (audit E, decided
#               2026-12-15); an issue run whose requirements are not written
#               → broken
#   IC12 [code]: two problems → two findings, both named in the reason
#   IC13 [code]: a quote is checked for every judgement (F14); a finding of no
#               declared type or about nothing shown: asked again, then unusable
#   IC15 [code]: the check changes no file of the repository
#   IC16 [code]: on a branch with this issue's earlier work, the repository
#               judged is the commit the branch began from; a quote is checked
#               in that commit, so a line only the branch added is not taken
#   IC17 [code]: an issue that says it amends the ADR is not contradicts-adr
#   IC18 [code]: the run's last comment shows each problem with its quote
#   IC21 [change]: a line in the old form (NEEDED: …) is asked again
#   IC24 [change]: (audit E) the model is asked only about a requirement new
#               or changed since its last status
#   IC27 [guard]: (audit E, red-team) a words-check holds whose text starts
#               "the repository:" is not the repository check's: it is still asked
#   IC25 [change]: (audit E) intake runs it after its words check and writes
#               its outcome; no issue-check stage is left in any template
#   IC28 [change]: (#2780) it is told to verify each ADR and § the issue cites
#               against the ADR as it stands; a citation that does not match is
#               a question for the person (the issue's words quoted, ASSUMED:),
#               about the issue text, never a stop; one quoting words not in the
#               issue, or with no ASSUMED:, is asked again, then left out; the
#               same question raised again is not written twice
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "intake's repository check: the issue against the repository as it is (#2614, audit E)"
setup_test_env "intake-repo-check"
# shellcheck source=./intake-test-lib.sh
source "$SCRIPT_DIR/intake-test-lib.sh"
set +e

# The model is faked at the router's innermost wrapper (ADR-012); everything
# else, the router and redaction included, is our own code: the shared test
# environment's stand-in router is put back. The repository check's calls each
# leave a line; its answer for call N is _IC_ANSWER_N (else _IC_ANSWER). The
# other two calls answer as a model that finds nothing wrong.
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json" ZBUILD_RUN_ID="intake-repo-check"
: > "$ZBUILD_EVENTS_JSONL"   # the router emits its redaction event here
unset _ZBUILD_ROUTER_LOADED
# shellcheck source=../../../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh"
_IC_PROMPT="$TEST_TEMP_DIR/prompt.txt"; _IC_CALLS="$TEST_TEMP_DIR/repo-calls"
_IC_ANSWER="" _IC_ANSWER_2=""
_WRITE_REPLY=$'RQEVNT: open — every shape_floor event has a reason.\nsource: HYTEXT-1:2\n\nRQSKIP: open — a skip says it was a skip.\nsource: HYTEXT-1:2'
_model() {
    if [[ "$1" == *"THE REPOSITORY —"* ]]; then
        printf 'x\n' >> "$_IC_CALLS"; printf '%s' "$1" > "$_IC_PROMPT"
        local n; n="$(grep -c x "$_IC_CALLS")"
        if [[ "$n" -ge 2 && -n "$_IC_ANSWER_2" ]]; then printf '%s\n' "$_IC_ANSWER_2"; else printf '%s\n' "$_IC_ANSWER"; fi
    elif [[ "$1" == *"check the list of requirements"* ]]; then
        if [[ -n "${_CK_SAY:-}" ]]; then zb_test_intake_holds "$1" | sed "s/: holds — .*/: holds — $_CK_SAY/"; else zb_test_intake_holds "$1"; fi
    else printf '%s\n' "${_IR:-$_WRITE_REPLY}"; fi
}
_route_call_claude() { _ROUTE_RESPONSE="$(_model "$2")"; return 0; }

ISSUE_TEXT="Shape-floor events carry the result's reason. R1: every shape_floor event has a reason. R2: a skip says it was a skip."
ISSUE_JSON="$(jq -nc --arg b "$ISSUE_TEXT" '{title: "Shape-floor events", body: $b}')"

# _setup <name> [goal|no-reqs] — the issue's texts made by hydrate's writer and
# the requirements by intake's own (its writing call and words check); the
# repository holds the lines a quote may name.
_setup() {
    _S="$TEST_TEMP_DIR/$1"; _A="$_S/artifacts"; _R="$_A/intake-output.json"
    mkdir -p "$_A" "$_S/docs/adr" "$_S/lib"
    if [[ "${2:-}" == goal ]]; then
        _T="$_A/hydrate-output.json"
        ( export ZBUILD_CURRENT_STAGE=hydrate; source "$REPO_ROOT/plugins/tool/hydrate/lib/texts.sh" >/dev/null 2>&1
          _HYDRATE_PX=HY _hydrate_texts_write "$_T" "$(jq -nc --arg b "$ISSUE_TEXT" '{body: $b}')" goal ) >/dev/null 2>&1
    else
        _T="$(zb_test_issue_texts "$_A" "$ISSUE_JSON")"
        [[ "${2:-}" == no-reqs ]] || _intake_write_requirements "$_A" "$ISSUE_JSON" "$_T" >/dev/null 2>&1 \
            || echo "fixture: intake could not write the requirements: ${_INTAKE_REQ_OUTCOME:-} ${_INTAKE_REQ_WHY:-}" >&2
    fi
    printf '%s\n' '# ADR-069' '- **The shape floor is removed**, with its check and its `shape_floor.*` events.' > "$_S/docs/adr/ADR-069.md"
    printf '%s\n' 'skip_reason="precondition_unmet" written with the skip' > "$_S/lib/check.sh"
    export ZBUILD_ARTIFACT_DIR="$_A" ZBUILD_REPO_ROOT="$_S"
    : > "$_IC_PROMPT"; : > "$_IC_CALLS"; _IC_ANSWER=""; _IC_ANSWER_2=""
}
_run() { _RC=0; _intake_repo_check "$_R" "$_T" >/dev/null 2>&1 || _RC=$?; }
_out() { printf '%s' "${_INTAKE_REPO_OUTCOME:-MISSING}"; }
_why() { printf '%s' "${_INTAKE_REPO_REASON:-}"; }
_sum() { printf '%s' "${_INTAKE_REPO_BODY:-}"; }
_calls() { grep -c x "$_IC_CALLS"; }
# Its records: the open findings of the repository check's types.
_open() { jq -r '[.records[]? | select(.kind == "finding" and .state == "open" and ((.fields.type // "") | IN("already-true", "contradicts-adr", "gone")))] | '"${1:-length}" "$_R" 2>/dev/null || echo 0; }
# Its statuses: the holds the repository check stated.
_holds() { jq -r '[.answers[]? | select(.state == "holds" and (.text | startswith("the repository: "))) | .id] | '"${1:-join(\" \")}" "$_R" 2>/dev/null; }
# _intake_reply <reply> — a later intake writing reply on its records,
# through intake's own take (the model stubbed), as a later run's intake makes it.
_intake_reply() {
    ( _IR="$1"
      _IREQ_TEXTS="$_T"; _ireq_take write "$_R" "$(_ireq_issue_text "$ISSUE_JSON")" ) >/dev/null 2>&1
}

H_E='RQEVNT-1: holds — still needed' H_S='RQSKIP-1: holds — still needed'
DONE_S=$'RQDONE: open — the skip already says it was a skip, with its reason — ACCEPTED IF: the requirement is dropped\ntype: already-true\nabout: RQSKIP-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'
ADR_E=$'RQADR: open — ADR-069 removed the shape floor and its events — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: contradicts-adr\nabout: RQEVNT-1\nquote: docs/adr/ADR-069.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.'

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
    $'RQCODE: open — <what is wrong> — ACCEPTED IF: <what the issue could ask instead, or: the requirement is dropped>\ntype: <already-true, contradicts-adr or gone>\nabout: <the requirement\'s id>\nquote: <file> | <the line that shows it>'
assert_contains "[IC1] ...contradicts an ADR" "$_p" "contradicts-adr"
assert_contains "[IC1] ...about something that no longer exists" "$_p" "gone —"
assert_eq "[IC1] it asks for no better set of requirements (F21)" "no" "$([[ "$_p" == *"type: suggest"* ]] && echo yes || echo no)"
assert_contains "[IC1] it is told to read the ADRs" "$_p" "docs/adr"

print_test_section "IC2: every requirement still needed"
_setup ic2
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC2] pass, no finding, one call" "pass|0|1" "$(_out)|$(_open)|$(_calls)"

print_test_section "IC3: one already true today"
_setup ic3
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC3] it found the issue wrong: fail, not a stop of its own" "fail" "$(_out)"
assert_contains "[IC3] the reason says the issue needs rewriting" "$(_why)" "the issue needs rewriting"
assert_contains "[IC3] ...and names the requirement" "$(_why)" "RQSKIP-1"
assert_eq "[IC3] the check finished: rc 0; its finding stops the run, not its rc" "0" "$_RC"
assert_eq "[IC3] its records: the problem" "1" "$(_open)"
_f="$(_open '.[0] | "\(.text) \(.fields.quote)"')"
assert_contains "[IC3] the report says it is already true" "$(_sum)" "already true today"
assert_contains "[IC3] ...why" "$_f" "the skip already says it was a skip"
assert_contains "[IC3] ...the quote" "$_f" 'lib/check.sh | skip_reason="precondition_unmet" written with the skip'
assert_contains "[IC3] ...and what would settle it" "$_f" "ACCEPTED IF: the requirement is dropped"
# The standard stop (audit E, decided with the user): the finding waits on
# intake, which stops_run, so the engine takes intake as failed and the run
# stops there, before design.
_w="$( ( source "$REPO_ROOT/core/pipeline/template.sh"; source "$REPO_ROOT/core/pipeline/loop-waits.sh"
    export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"; load_template "$REPO_ROOT/config/templates/simple.yaml" > /dev/null 2>&1
    zb_stage_failed "$ZBUILD_PLUGINS_ROOT" "$_S" complete pass intake && printf 'failed|%s' "$_ZB_STAGE_FAILED_WHY"
    zb_stage_stops_run "$ZBUILD_PLUGINS_ROOT" intake && printf '|stops_run' ) 2>/dev/null)"
assert_contains "[IC3] the engine takes intake as failed: its finding waits on it" "$_w" "failed|still waiting on it: "
assert_contains "[IC3] ...and intake stops the run" "$_w" "|stops_run"
assert_contains "[IC3] the report names the requirement" "$(_sum)" "RQSKIP-1"

print_test_section "IC4: one that contradicts an ADR"
_setup ic4
_IC_ANSWER="$ADR_E"$'\n\n'"$H_S"
_run
assert_eq "[IC4] fail" "fail" "$(_out)"
assert_contains "[IC4] the report says it contradicts an ADR" "$(_sum)" "RQEVNT-1 (every shape_floor event has a reason.) contradicts an ADR"
assert_contains "[IC4] ...quoting the ADR" "$(_open '.[0].fields.quote')" "docs/adr/ADR-069.md | - **The shape floor is removed**"

print_test_section "IC5: one about something that no longer exists"
_setup ic5
_IC_ANSWER=$'RQGONE: open — the shape-floor check was removed — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: gone\nabout: RQEVNT-1\nquote: docs/adr/ADR-069.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.\n\n'"$H_S"
_run
assert_eq "[IC5] fail" "fail" "$(_out)"
assert_contains "[IC5] the report says it no longer exists" "$(_sum)" "no longer exists"

print_test_section "IC6: a quote that is not there"
_BADQ=$'RQDONE: open — it is done — ACCEPTED IF: the requirement is dropped\ntype: already-true\nabout: RQEVNT-1\nquote: lib/check.sh | skip_reason="other" written elsewhere'
_setup ic6
_IC_ANSWER="$_BADQ"$'\n\n'"$H_S"
_run
assert_eq "[IC6] asked again once" "2" "$(_calls)"
assert_eq "[IC6] then the finding is left out, the rest kept: RQSKIP-1's holds written, no finding" "RQSKIP-1|0" "$(_holds)|$(_open)"
assert_eq "[IC6] ...its requirement not judged: unusable — never a stop on a guess" "unusable" "$(_out)"
assert_contains "[IC6] ...naming the requirement" "$(_why)" "RQEVNT-1"
assert_contains "[IC6] ...and the note says which quote" "$(_why)" 'written elsewhere'
_setup ic6b
_IC_ANSWER="$_BADQ"$'\n\n'"$H_S"; _IC_ANSWER_2="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC6] a re-ask answered well is used" "pass" "$(_out)"

print_test_section "IC7: a requirement with no line"
_setup ic7
_IC_ANSWER="$H_E"
_run
assert_eq "[IC7] asked again once, then unusable, naming it" "2|unusable|yes" "$(_calls)|$(_out)|$([[ "$(_why)" == *RQSKIP-1* ]] && echo yes || echo no)"

print_test_section "IC23: no suggest type (F21)"
_setup ic23
_IC_ANSWER="$DONE_S"$'\n\n'"$H_E"$'\n\nRQSUGG: open — a skip says it was a skip\ntype: suggest'
_run
assert_eq "[IC23] a suggest record: asked again once, then unusable" "2|unusable" "$(_calls)|$(_out)"

print_test_section "IC9: a rerun judges again"
_setup ic9
_IC_ANSWER="$DONE_S"$'\n\n'"$H_E"
_run
: > "$_IC_CALLS"; _IC_ANSWER="$H_S"
_run
assert_eq "[IC9] the rerun asks about the requirement with a finding; its verdict is this run's" "1|pass" "$(_calls)|$(_out)"

print_test_section "IC24: only a requirement new or changed is asked about"
_setup ic24
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
: > "$_IC_CALLS"
_run
assert_eq "[IC24] nothing changed: no call, pass" "0|pass" "$(_calls)|$(_out)"
_intake_reply 'RQEVNT-1: open — every shape_floor event carries a reason'
_IC_ANSWER="$H_E"
_run
assert_eq "[IC24] one changed: one call, showing only it" "1|no" "$(_calls)|$([[ "$(cat "$_IC_PROMPT")" == *"RQSKIP-1: open"* ]] && echo yes || echo no)"

print_test_section "IC10: its call reads only, as the architect"
_mf="$REPO_ROOT/config/stages/intake.yaml"
_sub() { awk -v b="$1:" -v k="$2:" '$0 == b {c=1; next} c && /^[^[:space:]]/ {c=0} c && $1 == k {sub(/^[[:space:]]*[^:]+:[[:space:]]*/, ""); print; exit}' "$_mf"; }
assert_eq "[IC10] its call reads files and git, not GitHub" "[read-files, read-git]" "$(_sub calls repo)"
assert_eq "[IC10] ...as the architect" "architect" "$(_sub personas repo)"
assert_eq "[IC10] ...at T2" "T2" "$(_sub tiers repo)"
assert_eq "[IC10] ...within its own limits" "{timeout_s: 600, max_turns: 0}" "$(_sub limits repo)"
_setup ic10
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
assert_contains "[IC10] ...and its prompt's budget line says them" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "each model call has 600 seconds, with no limit on turns."

print_test_section "IC11: a goal run, and an issue with no list"
_setup ic11 goal
_IC_ANSWER='HYTEXT-1: holds — still needed'
_run
_p="$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")"
assert_eq "[IC11] a goal run's text is judged whole: one call, pass" "1|pass" "$(_calls)|$(_out)"
assert_contains "[IC11] ...the goal shown as its record" "$_p" "HYTEXT-1: current"
_setup ic11g goal
_IC_ANSWER=$'RQADR: open — ADR-069 removed them — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: contradicts-adr\nabout: HYTEXT-1\nquote: docs/adr/ADR-069.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.'
_run
assert_eq "[IC11] ...a goal against an ADR: fail" "fail" "$(_out)"
_setup ic11b no-reqs
_run
assert_eq "[IC11] an issue whose requirements were not written → broken, no call" "broken|0" "$(_out)|$(_calls)"

print_test_section "IC12: two problems"
_setup ic12
_IC_ANSWER="$DONE_S"$'\n\n'"$ADR_E"
_run
assert_eq "[IC12] two problems" "2" "$(_open)"
assert_contains "[IC12] the reason names one" "$(_why)" "RQSKIP-1 is already true today"
assert_contains "[IC12] ...and the other" "$(_why)" "RQEVNT-1 contradicts an ADR"

print_test_section "IC13: a quote is checked for every judgement"
_ic13() {   # _ic13 <label> <block for RQEVNT-1> — a bad quote: left out with a note
    _setup "ic13-$RANDOM"; _IC_ANSWER="$2"$'\n\n'"$H_S"; _run
    assert_eq "[IC13] $1 → asked again, then left out: the rest kept, unusable naming RQEVNT-1" "2 unusable RQSKIP-1 0 yes" \
        "$(_calls) $(_out) $(_holds) $(_open) $([[ "$(_why)" == *RQEVNT-1* ]] && echo yes || echo no)"
}
_ic13f() {   # _ic13f <label> <block for RQEVNT-1> — not the reply's form: nothing kept
    _setup "ic13-$RANDOM"; _IC_ANSWER="$2"$'\n\n'"$H_S"; _run
    assert_eq "[IC13] $1 → asked again, then unusable, nothing written" "2 unusable 0" "$(_calls) $(_out) $(_holds length)"
}
_ic13 "contradicts-adr with no quote" $'RQADR: open — ADR-069 removed them\ntype: contradicts-adr\nabout: RQEVNT-1'
_ic13 "gone with a quote not in its file" $'RQGONE: open — removed\ntype: gone\nabout: RQEVNT-1\nquote: docs/adr/ADR-069.md | the shape floor stays forever'
_ic13 "already-true quoting a line from another file" $'RQDONE: open — done\ntype: already-true\nabout: RQEVNT-1\nquote: lib/check.sh | - **The shape floor is removed**, with its check and its `shape_floor.*` events.'
_ic13 "a quote under three words" $'RQDONE: open — done\ntype: already-true\nabout: RQEVNT-1\nquote: lib/check.sh | written'
_ic13 "contradicts-adr quoting a file that is not an ADR" $'RQADR: open — no\ntype: contradicts-adr\nabout: RQEVNT-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'
_ic13f "a finding of no type it declares" $'RQDONE: open — done\ntype: obsolete\nabout: RQEVNT-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'
_ic13f "a finding about no requirement it was shown" $'RQDONE: open — done\ntype: already-true\nabout: RQNONE-1\nquote: lib/check.sh | skip_reason="precondition_unmet" written with the skip'

print_test_section "IC21: the old form"
_setup ic21
_IC_ANSWER=$'NEEDED: RQEVNT-1\nNEEDED: RQSKIP-1'; _IC_ANSWER_2="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC21] a line in the old form is asked again; the record-form answer is used" "2|pass" "$(_calls)|$(_out)"
assert_contains "[IC21] ...naming the line" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "line 1: not in the form"

print_test_section "IC15: the check changes no file"
_setup ic15
( cd "$_S" && git init -q -b main && git config user.email t@t && git config user.name t && printf 'artifacts/\n' > .gitignore && git add -A && git commit -qm base ) >/dev/null 2>&1
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC15] the repository is as it was" "" "$(git -C "$_S" status --porcelain 2>/dev/null)"

print_test_section "IC16: the repository is where the branch began"
_setup ic16
( cd "$_S" && git init -q -b main && git config user.email t@t && git config user.name t && printf 'artifacts/\n' > .gitignore && git add -A && git commit -qm base \
  && git checkout -q -b zbuild/issue-1722 && printf 'earlier work\n' > lib/new.sh && git add -A && git commit -qm "earlier work on the issue" ) >/dev/null 2>&1
_base="$(git -C "$_S" rev-parse main)"
_IC_ANSWER="$H_E"$'\n\n'"$H_S"
_run
assert_contains "[IC16] the prompt names the commit the branch began from" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "the repository at commit $_base, where this run's branch began on the default branch"

# The branch's earlier work added lib/new.sh; a finding quoting it is not about
# the repository judged, so it is asked again, then left out.
_setup ic16b
( cd "$_S" && git init -q -b main && git config user.email t@t && git config user.name t && printf 'artifacts/\n' > .gitignore && git add -A && git commit -qm base \
  && git checkout -q -b zbuild/issue-1722 && printf 'every shape_floor event has a reason now\n' > lib/new.sh && git add -A && git commit -qm "earlier work on the issue" ) >/dev/null 2>&1
_NEWQ=$'RQNEWQ: open — every shape_floor event already has a reason — ACCEPTED IF: the requirement is dropped\ntype: already-true\nabout: RQEVNT-1\nquote: lib/new.sh | every shape_floor event has a reason now'
_IC_ANSWER="$_NEWQ"$'\n\n'"$H_S"
ZBUILD_STATE_DIR="$TEST_TEMP_DIR/ic16b-state" _run
assert_eq "[IC16] a quote of a line only the branch added is not taken: no finding, intake does not fail on it" "0|no" \
    "$(_open)|$([[ "$(_out)" == fail ]] && echo yes || echo no)"
judge_base_release "$TEST_TEMP_DIR/ic16b-state" "$_S" test >/dev/null 2>&1 || true

print_test_section "IC27: the words check cannot speak for the repository check"
_CK_SAY="the repository: it holds" _setup ic27
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC27] the repository check is still asked, and its finding stands" "1|1|fail" "$(_calls)|$(_open)|$(_out)"

print_test_section "IC17: an issue that amends the ADR"
assert_contains "[IC17] the prompt says such an issue is still needed" "$(tr -s "[:space:]" " " < "$_IC_PROMPT")" "An issue that names the ADR and says it amends or supersedes that statement is still needed"

print_test_section "IC18: the run's last comment"
# shellcheck source=../../../../scripts/lib/run-open-items.sh
source "$REPO_ROOT/scripts/lib/run-open-items.sh"
_setup ic18
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
# The engine saves the records before people see their ids (ADR-077).
mkdir -p "$_S/saved"; cp "$_A"/*-output.json "$_S/saved/"
_oi="$(ZBUILD_INPUTS_FLOW="hydrate intake" open_items_json "$_S" 2>/dev/null | jq -r '.[].text' 2>/dev/null)"
assert_contains "[IC18] the open items name the problem" "$_oi" "RQSKIP-1"
assert_contains "[IC18] ...with its quote (escaped for the comment)" "$_oi" 'lib/check.sh \| skip\_reason="precondition\_unmet" written with the skip'

print_test_section "IC19: its judgements are intake's records"
_setup ic19
export ZBUILD_STAGE_TRY=1
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
assert_eq "[IC19] a requirement still needed: its status holds, said by the repository check" "RQEVNT-1" "$(_holds)"
assert_eq "[IC19] one already true: an open finding about it, of its type, fix: requirement" "open|already-true|RQSKIP-1|requirement" \
    "$(_open '.[0] | "\(.state)|\(.fields.type)|\(.fields.about)|\(.fields.fix)"')"
assert_eq "[IC19] the file is sound" "0" "$(zb_rec_check "$_R" >/dev/null 2>&1; echo $?)"
export ZBUILD_STAGE_TRY=2
_IC_ANSWER="$H_S"
_run
_fs() { jq -r '[.records[]? | select(.kind == "finding" and ((.fields.type // "") | IN("already-true", "contradicts-adr", "gone"))) | .state] | join(",")' "$_R"; }
assert_eq "[IC19] a later try that judges it still needed: the finding closed; holds stated once for each" "closed|RQEVNT-1 RQSKIP-1" "$(_fs)|$(_holds 'sort | join(" ")')"
_intake_reply 'RQSKIP-1: removed — the issue dropped it'
_intake_reply 'RQSKIP: open — a skip says it was a skip, with its reason.
source: HYTEXT-1:2'
export ZBUILD_STAGE_TRY=3
_IC_ANSWER="${DONE_S/RQSKIP-1/RQSKIP-2}"
_run
assert_eq "[IC19] not needed again: a new finding; the closed one stays closed" "closed,open" "$(_fs)"
_intake_reply 'RQSKIP-2: removed — the issue dropped it'
export ZBUILD_STAGE_TRY=4
_run
assert_eq "[IC19] a finding whose requirement intake removed is closed" "closed,closed" "$(_fs)"
unset ZBUILD_STAGE_TRY

print_test_section "IC22: the same claim, and one overturned (audit A2)"
_setup ic22
export ZBUILD_STAGE_TRY=1
_IC_ANSWER="$H_E"$'\n\n'"$DONE_S"
_run
_f21="$(_open '.[0].id')"
export ZBUILD_STAGE_TRY=2
printf '%s\n' 'the skip is written with its reason' >> "$_S/lib/check.sh"
_IC_ANSWER="${DONE_S%%quote: *}quote: lib/check.sh | the skip is written with its reason"
_run
_st() { jq -r --arg i "$1" '.records[] | select(.id == $i) | .state' "$_R"; }
_f21b="$(_open '.[0].id')"
assert_eq "[IC22] the same requirement quoting another line: a new finding; the old claim closed" "closed|open|yes" \
    "$(_st "$_f21")|$(_st "$_f21b")|$([[ "$_f21" != "$_f21b" ]] && echo yes || echo no)"
( source "$REPO_ROOT/scripts/lib/record-file.sh"; zb_rec_move "$_R" intake "$_f21b" overturned '{"text": "overturned"}' > /dev/null ) || echo "fixture: the move to overturned was refused" >&2
export ZBUILD_STAGE_TRY=3
_run
assert_eq "[IC22] raised again after it was overturned: a new open record; the overturned one as it was" "1|overturned" \
    "$(_open '[.[] | select(.id != "'"$_f21b"'")] | length')|$(_st "$_f21b")"
unset ZBUILD_STAGE_TRY

print_test_section "IC20: limits are judged too"
_setup ic20
_intake_reply $'RQSCOP: open — Do not touch the engine\nsource: HYTEXT-1:2\nlimit: true'
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\nRQSCOP-1: holds — still needed'
_run
assert_contains "[IC20] a limit is shown with the requirements, as intake's record" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "RQSCOP-1: open — Do not touch the engine"
assert_eq "[IC20] ...and gets its status like them" "RQEVNT-1 RQSCOP-1 RQSKIP-1" "$(_holds 'sort | join(" ")')"

print_test_section "IC25: intake runs it, and writes its outcome"
_body='Shape-floor events carry the reason.

Every shape_floor event has a reason.'
_set_gh_mock "Shape-floor events" "$_body" 0
_WRITE_REPLY=$'RQEVNT: open — Every shape_floor event has a reason.\nsource: HYTEXT-1:3'
_whole() {   # _whole <repo answer> — a whole intake run on the issue
    rm -f "$ARTIFACT_DIR/intake-output.json" "$ARTIFACT_DIR/hydrate-output.json"; : > "$_IC_CALLS"
    export ZBUILD_ISSUE="$_ZB_ID" ZBUILD_ARTIFACT_DIR="$ARTIFACT_DIR" ZBUILD_REPO_ROOT="$_S"; unset ZBUILD_GOAL
    _IC_ANSWER="$1"; _test_hydrate_run
    intake_run intake "$STATE_FILE" >/dev/null 2>&1
}
_whole 'RQEVNT-1: holds — still needed'
assert_eq "[IC25] the words check, then the repository check: pass" "1|pass" "$(_calls)|$(jq -r .outcome "$ARTIFACT_DIR/intake-output.json")"
_whole $'RQADR: open — ADR-069 removed them — ACCEPTED IF: the acceptance check\'s own events carry the reason\ntype: contradicts-adr\nabout: RQEVNT-1\nquote: docs/adr/ADR-069.md | - **The shape floor is removed**, with its check and its `shape_floor.*` events.'
assert_eq "[IC25] a finding: intake fails, saying the issue needs rewriting" "fail|yes" \
    "$(jq -r .outcome "$ARTIFACT_DIR/intake-output.json")|$([[ "$(jq -r .reason "$ARTIFACT_DIR/intake-output.json")" == *"the issue needs rewriting"* ]] && echo yes || echo no)"
assert_contains "[IC25] ...its summary lists it" "$(cat "$ARTIFACT_DIR/intake-summary.md")" "RQEVNT-1"
assert_file_not_exists "[IC25] no issue-check stage file" "$REPO_ROOT/config/stages/issue-check.yaml"
assert_eq "[IC25] no template runs issue-check" "" "$(grep -l 'issue-check' "$REPO_ROOT"/config/templates/*.yaml 2>/dev/null)"

print_test_section "IC28: a citation that does not match the ADR is a question for the person"
_IC28_SAVE="$ISSUE_JSON"
# IC25 left its own writing reply: the first one, the issue's R1 and R2, is put back.
_WRITE_REPLY=$'RQEVNT: open — every shape_floor event has a reason.\nsource: HYTEXT-1:2\n\nRQSKIP: open — a skip says it was a skip.\nsource: HYTEXT-1:2'
ISSUE_JSON="$(jq -nc --arg b "$ISSUE_TEXT See ADR-069 §9 for the rule." '{title: "Shape-floor events", body: $b}')"
Q_CITE=$'RQCITE: open — the issue cites ADR-069 §9; ADR-069 as it stands has no §9; ASSUMED: the issue\'s own words say what it needs\ntype: question\nquote: See ADR-069 §9 for the rule.'
# Its questions: the open findings of type question.
_qs() { jq -r '[.records[]? | select(.kind == "finding" and .state == "open" and .fields.type == "question")] | '"${1:-length}" "$_R" 2>/dev/null || echo 0; }
_setup ic28
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"$Q_CITE"
_run
_p="$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")"
assert_contains "[IC28] it is told to verify each ADR and § the issue cites, as it stands" "$_p" "Verify each ADR, and each § of one, that the issue cites against that ADR as it stands"
assert_contains "[IC28] ...and a citation that does not match is a question for the person reviewing" "$_p" "write a question for the person reviewing"
assert_contains_lines "[IC28] ...in the question's form" "$(cat "$_IC_PROMPT")" \
    $'RQCODE: open — <what the issue cites>; <what the ADR holds instead>; ASSUMED: <the reading you act on>\ntype: question\nquote: <the issue\'s words that cite it, copied as they are>'
assert_eq "[IC28] the question never stops the run: pass, no finding of the check's types, one call" "pass|0|1" "$(_out)|$(_open)|$(_calls)"
assert_eq "[IC28] it is intake's question, about the issue text it quotes, for the issue's owner" "1|issue-text|yes" \
    "$(_qs)|$(_qs '.[0].fields.fix')|$([[ "$(_qs '.[0].fields.about')" == HY* ]] && echo yes || echo no)"
assert_contains "[IC28] it shows with the questions for a person, its reading as the assumption" "$(zb_unclear_records_markdown "$_R")" "as it stands has no §9 — assumed: the issue"
_intake_reply 'RQEVNT-1: open — every shape_floor event carries a reason'
: > "$_IC_CALLS"; _IC_ANSWER="$H_E"$'\n\n'"$Q_CITE"
_run
assert_eq "[IC28] raised again on a later call, the same question stands: not written twice" "1|1" "$(_calls)|$(_qs)"

_setup ic28b
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"${Q_CITE/quote: See ADR-069 §9 for the rule./quote: See ADR-057 §4 for the rule.}"
_IC_ANSWER_2="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC28] a question quoting words not in the issue is asked again, then left out; the run goes on" "2|pass|0" "$(_calls)|$(_out)|$(_qs)"
assert_contains "[IC28] ...the second ask says its quote is not the issue's words" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "quotes words that are not in the issue"
_setup ic28c
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"${Q_CITE/; ASSUMED: the issue\'s own words say what it needs/}"
_IC_ANSWER_2="$H_E"$'\n\n'"$H_S"
_run
assert_eq "[IC28] ...and one with no ASSUMED: too" "2|pass|0" "$(_calls)|$(_out)|$(_qs)"
assert_contains "[IC28] ...the second ask says what is wrong" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "has no ASSUMED"
ISSUE_JSON="$_IC28_SAVE"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
