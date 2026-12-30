#!/usr/bin/env bash
# Tests: intake's repository check verifies the ADRs an issue cites (#2780,
# ADR-069 §2). On #2662 the issue cited "ADR-057, amendment 2026-11-29", which
# PR #2760 had removed; no stage checked it, and the run wrote a new section
# under that false date.
#
#   IC28 [change]: (#2780) it is told to verify each ADR and § the issue cites
#               against the ADR as it stands; a citation that does not match is
#               a question for the person (the issue's words quoted, ASSUMED:),
#               about the issue text, never a stop; one quoting words not in the
#               issue (a part label is not its words), or with no ASSUMED:, is
#               asked again, then left out; the same question raised again is
#               not written twice, nor taken for one of intake's own; one not
#               raised again is closed; a new run checks again, nothing changed
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "intake's repository check: the ADRs the issue cites (#2780)"
setup_test_env "intake-repo-check-cites"
# shellcheck source=./intake-test-lib.sh
source "$SCRIPT_DIR/intake-test-lib.sh"
set +e
# shellcheck source=./repo-check-fixture.sh
source "$SCRIPT_DIR/repo-check-fixture.sh"

print_test_section "IC28: a citation that does not match the ADR is a question for the person"
_IC28_SAVE="$ISSUE_JSON"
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
assert_eq "[IC28] an ADR is read as it stands: it holds no amendments to merge (ADR-066 §1)" "no" \
    "$([[ "$_p" == *amendment* ]] && echo yes || echo no)"
assert_contains_lines "[IC28] ...in the question's form" "$(cat "$_IC_PROMPT")" \
    $'RQCODE: open — <what the issue cites>; <what the ADR holds instead>; ASSUMED: <the reading you act on>\ntype: question\nquote: issue: <the issue\'s words, as they are>'
assert_eq "[IC28] the question never stops the run: pass, no finding of the check's types, one call" "pass|0|1" "$(_out)|$(_open)|$(_calls)"
assert_eq "[IC28] it is intake's question, about the issue text it quotes, for the issue's owner" "1|issue-text|yes" \
    "$(_qs)|$(_qs '.[0].fields.fix')|$([[ "$(_qs '.[0].fields.about')" == HY* ]] && echo yes || echo no)"
assert_contains "[IC28] it shows with the questions for a person, its reading as the assumption" "$(zb_unclear_records_markdown "$_R")" "as it stands has no §9 — assumed: the issue"
_intake_reply 'RQEVNT-1: open — every shape_floor event carries a reason'
: > "$_IC_CALLS"; _IC_ANSWER="$H_E"$'\n\n'"$Q_CITE"
_run
assert_eq "[IC28] raised again on a later call, the same question stands: not written twice" "1|1" "$(_calls)|$(_qs)"
assert_contains "[IC28] ...its words say the repository check asked it" "$(_qs '.[0].text')" "the repository: "
_intake_reply 'RQEVNT-1: open — every shape_floor event carries a reason, always'
: > "$_IC_CALLS"; _IC_ANSWER="$H_E"
_run
assert_eq "[IC28] not raised again on a later call: closed, saying it is no longer found" "1|0|yes" \
    "$(_calls)|$(_qs)|$(grep -qi '^not needed' <<< "$(jq -r '[.records[] | select(.fields.type == "question")][0].history[-1].text // ""' "$_R")" && echo yes || echo no)"
: > "$_IC_CALLS"; _IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"$Q_CITE"
ZBUILD_RUN_ID=intake-repo-check-2 _run
assert_eq "[IC28] a new run checks again, though no requirement changed (an ADR may have)" "1|1|pass" "$(_calls)|$(_qs)|$(_out)"
: > "$_IC_CALLS"; _IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"${Q_CITE/; ASSUMED: the issue\'s own words say what it needs/}"; _IC_ANSWER_2="$_IC_ANSWER"
ZBUILD_RUN_ID=intake-repo-check-3 _run
assert_eq "[IC28] raised again but refused on both asks: the earlier question is not closed (no false reason)" "2|1" "$(_calls)|$(_qs)"

_setup ic28d
_intake_reply $'RQAMBG: open — the rule could be the event\'s or the skip\'s; ASSUMED: the event\'s\nkind: finding\ntype: question\nquote: See ADR-069 §9 for the rule.'
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"$Q_CITE"
_run
assert_eq "[IC28] intake's own question quoting the same words does not swallow it: both stand" "2|1" \
    "$(_qs)|$(_qs '[.[] | select(.text | startswith("the repository: "))] | length')"

_setup ic28e
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"${Q_CITE/quote: See ADR-069 §9 for the rule./quote: HYTEXT-1:2}"
_IC_ANSWER_2="$_IC_ANSWER"
_run
# Decision: kept unchecked — a question whose quote is not the issue's words is kept, marked unchecked; it fails nothing.
assert_eq "[IC28] a part label is not the issue's words: asked again, then kept unchecked" "2|pass|1" "$(_calls)|$(_out)|$(_qs)"

_setup ic28b
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"${Q_CITE/quote: See ADR-069 §9 for the rule./quote: See ADR-057 §4 for the rule.}"
_IC_ANSWER_2="$_IC_ANSWER"
_run
assert_eq "[IC28] a question quoting words not in the issue is asked again, then kept unchecked; the run goes on" "2|pass|1" "$(_calls)|$(_out)|$(_qs)"
assert_contains "[IC28] ...the second ask says its quote is not the issue's words" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "quote is not in the issue's words"
assert_contains "[IC28] ...and the question kept unchecked is noted, never dropped in silence" "${_INTAKE_REPO_NOTES:-}" "quote is not in the issue's words"
_setup ic28c
_IC_ANSWER="$H_E"$'\n\n'"$H_S"$'\n\n'"${Q_CITE/; ASSUMED: the issue\'s own words say what it needs/}"
_IC_ANSWER_2="$_IC_ANSWER"
_run
assert_eq "[IC28] ...and one with no ASSUMED: too" "2|pass|0" "$(_calls)|$(_out)|$(_qs)"
assert_contains "[IC28] ...the second ask says what is wrong" "$(tr -s '[:space:]' ' ' < "$_IC_PROMPT")" "has no ASSUMED"
ISSUE_JSON="$_IC28_SAVE"


cleanup_test_env
print_test_results
exit $((FAIL > 0))
