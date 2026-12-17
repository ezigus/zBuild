#!/usr/bin/env bash
# tests/unit/unclear-one-form-test.sh — one way to say what is unclear in the
# issue, and one way to judge a carried question (#2571, ADR-069 §12).
#
# Why: on #1764 design's `UNCLEAR: RQADR-2 | …` rode along for days, though the
# issue's Terms answer it. A question is now a record (#2678–#2680): its stage's
# check closes it from the issue's words (intake-unclear-test IU3/IU6/IU9,
# design-unclear-judged-test DU1/DU2/DU6), and no reply is read for UNCLEAR
# lines (#2681, old-forms-gone-test OG6). What is left here is the one line the
# reports draw from a question record.
#
# U1 [change] the one form `UNCLEAR <id> | "<quote>" | <readings> | ASSUMED: <a>`,
#             as zb_unclear_from_records_v draws a record, is read as id, quote,
#             readings and assumption
# U6 [change] a stage's question records, as every report reads them (#2680:
#             no copy in a result): quotes, backslashes and non-ASCII kept; a
#             newline or a tab shown as a space, on one line
# Retired by #2681 (the UNCLEAR reply line is gone, OG6): U2 (the old form
# read), U3 (the line validator), U4 (the judge block), U5 (the check's answer
# lines), U7 (a reply's UNCLEAR units), U8 (the finding built from an answer
# line), U9 (a bulleted UNCLEAR line).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "one form for what is unclear in the issue (#2571)"
setup_test_env "unclear-one-form"
# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"
_has() { declare -F "$1" >/dev/null 2>&1; }

NEW='UNCLEAR RQADR-2 | "The claim holder is in the run-status comment" | a new comment, or the ADR-064 one | ASSUMED: the ADR-064 run-status comment'

print_test_section "U1: the one form"
_p=""; _has zb_unclear_parse_v && zb_unclear_parse_v _p "$NEW"
assert_eq "[U1] id, quote, readings, assumption, form" \
    $'RQADR-2\tThe claim holder is in the run-status comment\ta new comment, or the ADR-064 one\tthe ADR-064 run-status comment\tone' "$_p"
_p=""; _has zb_unclear_parse_v && zb_unclear_parse_v _p '  UNCLEAR  R-1  |  “curly words”  |  x or y  |  assumed:  x  '
assert_eq "[U1] curly quote marks and spacing set aside; ASSUMED in any case" $'R-1\tcurly words\tx or y\tx\tone' "$_p"
_rc=0; _has zb_unclear_parse_v && { zb_unclear_parse_v _p 'UNCLEAR R-1 | "words" | x or y |'; _rc=$?; }
assert_eq "[U1] no assumption: not a question" "1" "$_rc"

print_test_section "U6: a stage's question records, as the reports read them"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
R="$(ZBUILD_CURRENT_STAGE=intake zb_test_requirements "$TEST_TEMP_DIR/u6" '{"requirements":[{"id":"RQHOLD-1","text":"The holder."}]}')"
_u6() {   # _u6 <code> <text> <quote> — a question in intake's records, by the record library
    local _id; ZBUILD_RUN_ID=u6 ZBUILD_STAGE_TRY=1 ZBUILD_CURRENT_STAGE=intake zb_rec_new_v _id "$R" intake finding "$1" "$2" \
        "$(jq -nc --arg q "$3" '{type: "question", about: "RQHOLD-1", fix: "issue-text", quote: $q}')" >/dev/null 2>&1
}
_u6 RQBSL 'a or b; ASSUMED: a' 'a \back\slash and “curly”'
_u6 RQNLT $'two\nlines\tand a tab; ASSUMED: a' 'The holder'
_t=""; zb_unclear_records_text_v _t "$R"
assert_contains "[U6] backslashes, quotes and non-ASCII kept" "$_t" '- RQBSL-1: "a \back\slash and “curly”" — a or b — assumed: a'
assert_contains "[U6] a newline and a tab shown as spaces, on one line" "$_t" '- RQNLT-1: "The holder" — two lines and a tab — assumed: a'

cleanup_test_env
print_test_results
exit $((FAIL > 0))
