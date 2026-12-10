#!/usr/bin/env bash
# tests/unit/judge-reply-format-test.sh — a judge's reply is read with all its
# formatting and spacing ignored, by every judge's reader (#2474, ADR-072 §3).
#
# Why: #1805 run 42090130741's judge wrote `**RHYD-1** sections: missing`, and
# test-author's reader, which allowed bold in some places only, read 12 of its
# 13 lines as no line at all. The run before broke the same way on italics.
#
# F1 [code]  one shared step reads the same line written plain, in bold or
#            italics, in a list, a quote, a heading, a table row, with code
#            marks, with its labels in bold, or with extra spaces
# F2 [guard] underscores inside a word stay: done_wrong, resume_mode; a WHY's
#            code marks stay
# (F3–F6: test-author's and design's checks, and issue-acceptance since #2679,
#  reply in the record form, which is strict by decision — a line in another
#  form is a problem, asked again once, ADR-077 §8; record-reply-test.sh
#  covers it.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a judge's reply is read with its formatting ignored (#2474)"
setup_test_env "judge-reply-format"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export _RUNNER_ENGINE_SHA="engine-a"
# shellcheck source=../../scripts/lib/judge.sh
source "$REPO_ROOT/scripts/lib/judge.sh"


print_test_section "F1-F2: one shared step"
WANT='LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"'
_read() { local out=""; judge_reply_line_v out "$1"; printf '%s' "$out"; }
if ! declare -F judge_reply_line_v >/dev/null; then
    assert_fail "[F1] judge.sh has the shared step judge_reply_line_v" "it is not defined"
else
    while IFS= read -r _v; do
        [[ -n "$_v" ]] || continue
        # Given the same answer written with formatting
        # When the shared step reads it
        # Then it reads as the plain line
        assert_eq "[F1] read as the plain line: $_v" "$WANT" "$(_read "$_v")"
    done <<'V'
LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
**LOOP-1** And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
**LOOP-1 And: missing** | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
_LOOP-1_ And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
*LOOP-1 And*: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
`LOOP-1` And: `missing` | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
- LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
  * LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
> LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
3. LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
### LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2"
| LOOP-1 And: missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2" |
| LOOP-1 And | missing | WHY: nothing asserts the round | QUOTE: "the outer loop is at round 2" |
LOOP-1   And:    missing   |   WHY:   nothing asserts the round   |   QUOTE:   "the outer loop is at round 2"
LOOP-1 And: missing **WHY:** nothing asserts the round **QUOTE:** "the outer loop is at round 2"
LOOP-1 And: missing WHY: nothing asserts the round QUOTE: "the outer loop is at round 2"
V
    assert_eq "[F2] an underscore inside a word stays" \
        'FRSH-1: done_wrong | WHY: resume_mode is never read | ACCEPTED IF: it is accepted | QUOTE: x.sh:"resume_mode=1"' \
        "$(_read '**FRSH-1**: done_wrong | WHY: resume_mode is never read | ACCEPTED IF: it is accepted | QUOTE: x.sh:"resume_mode=1"')"
    assert_eq "[F2] a line with no WHY keeps its words" "LOOP-1: ok" "$(_read '**LOOP-1:** ok')"
    assert_eq "[F2] code marks in the WHY are kept as written" \
        'UNMET: R-10 | WHY: eight files use `set +e` | ACCEPTED IF: it is accepted | QUOTE: "no artifact paths"' \
        "$(_read '**UNMET:** R-10 | WHY: eight files use `set +e` | ACCEPTED IF: it is accepted | QUOTE: "no artifact paths"')"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
