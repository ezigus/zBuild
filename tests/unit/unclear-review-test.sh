#!/usr/bin/env bash
# tests/unit/unclear-review-test.sh — the shared questions code holds against
# what a model may write into it (#2571 review, ADR-069 §12, ADR-064 §4).
#
# Why: review of #2571 found that an `answered` only had to quote some words
# of the issue — the question's own words, or "he" — to retire a question;
# that a quote shaped `<file> | <line>` was read as a file under /; that two
# questions on one requirement collapsed into one; that what a model wrote
# reached the issue comment and the PR body with `@name` and `#123` live; and
# that reading a stage's questions was quadratic and read every output in full
# on every status tick.
#
# UR1 [change] answered: a quote inside or equal to the question's own words is
#              refused; a quote of fewer than three words, or of parts of words,
#              is refused; the issue's own words, whole, retire it
# UR2 [change] a quote is matched against the issue's text, never read as a file
# UR3 [change] every question closed in this run is shown in the reports as
#              retired, with its WHY and QUOTE, from its record (#2680: no copy
#              in a result, data.unclear_dropped)
# UR4 [change] one question per requirement id: a second one on the same id is
#              refused, told to use RQ-1a / RQ-1b; carried lines that share an
#              id (written before this rule) are one question to answer
# UR5 [change] text a model wrote cannot mention a user, link an issue, or open
#              a code span or emphasis in the reports
# UR6 [change] a stage's questions are read bounded: at most 50 of at most 500
#              characters each; a records file over 1 MiB is still read, its
#              questions shown (SRE lens, #2680)
# UR7 [change] a stage carries at most 20 questions (zb_unclear_cap_v)
# UR8 [change] the PR description reads the questions only from the records
#              files the dispatch hands on (#2680)
# UR9 [change] a question kept in a form the report cannot split (ASSUMED: after
#              ACCEPTED IF:, or with nothing after it) is still shown, never
#              dropped (red-team lens, #2680)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the shared questions code holds (#2571 review)"
setup_test_env "unclear-review"
# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
export ZBUILD_RUN_ID=run-ur ZBUILD_STAGE_TRY=1 ZBUILD_CURRENT_STAGE=intake
# _qrec <dir> <code> <readings; ASSUMED: a> <quote> — intake's records in <dir>
# with one question, written by the record library as intake's take writes one.
_qrec() {
    [[ -s "$1/intake-records.json" ]] || { mkdir -p "$1"; cp "$(zb_test_requirements "$1/req" '{"requirements":[{"id":"RQHOLD-1","text":"The holder is in the run-status comment."}]}')" "$1/intake-records.json"; }
    local _id; zb_rec_new_v _id "$1/intake-records.json" intake finding "$2" "$3" \
        "$(jq -nc --arg q "$4" '{type: "question", about: "RQHOLD-1", fix: "issue-text", quote: $q}')" >/dev/null 2>&1
}
# _qclose <dir> <id> <answered: why|not needed: why> [quote] — intake's check closes it.
_qclose() {
    zb_rec_apply "$1/intake-records.json" intake "$(jq -nc --arg id "$2" --arg t "$3" --arg q "${4:-}" \
        '[{op: "move", id: $id, to: "closed", note: ({text: $t} + (if $q != "" then {quote: $q} else {} end))}]')" >/dev/null 2>&1
}
_has() { declare -F "$1" >/dev/null 2>&1; }
assert_not_contains() {
    if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi
}

ISSUE='## Terms
- **Run-status comment:** the comment ADR-064 already posts and edits for every run. Not a new comment.

## Required behavior
- **R1.** The holder is in the run-status comment.'
CARRIED='UNCLEAR RQ-1 | "The holder is in the run-status comment" | a new comment, or the ADR-064 one | ASSUMED: the ADR-064 one'
_ans() {  # _ans <reply> [carried] — K, DR, PR
    K=(); DR=(); PR=""
    zb_unclear_answers_v K DR PR "$1" "${2:-$CARRIED}" "$ISSUE"
}

print_test_section "UR1: what retires a question"
_ans 'UNCLEAR RQ-1: answered | WHY: it says so | QUOTE: The holder is in the run-status comment'
assert_eq "[UR1] the question's own words quoted back: not retired" "0" "${#DR[@]}"
assert_contains "[UR1] ...asked again, saying the quote is the question's own words" "$PR" "the question's own words"
_ans 'UNCLEAR RQ-1: answered | WHY: it says so | QUOTE: run-status comment'
assert_eq "[UR1] a piece of the question's words: not retired" "0" "${#DR[@]}"
_ans 'UNCLEAR RQ-1: answered | WHY: yes | QUOTE: he'
assert_eq "[UR1] a fragment: not retired" "0" "${#DR[@]}"
assert_contains "[UR1] ...at least three words" "$PR" "at least three words"
_ans 'UNCLEAR RQ-1: answered | WHY: yes | QUOTE: omment ADR-064 already pos'
assert_eq "[UR1] parts of words: not retired" "0" "${#DR[@]}"
assert_contains "[UR1] ...not in the issue as whole words" "$PR" "not in the issue"
_ans 'UNCLEAR RQ-1: answered | WHY: the Terms say | QUOTE: the comment ADR-064 already posts'
assert_eq "[UR1] the issue's own words, whole: retired" $'RQ-1\tanswered\tthe Terms say\tthe comment ADR-064 already posts' "${DR[0]-}"
assert_eq "[UR1] ...no problem" "" "$PR"
_ans 'UNCLEAR RQ-1: answered | WHY: the Terms say | QUOTE: Not a new comment.'
assert_eq "[UR1] a quote ending a sentence, with its full stop: retired" "1" "${#DR[@]}"
OLD='UNCLEAR: RQ-1 | "The holder is in the run-status comment" — which comment? | the ADR-064 one'
_ans 'UNCLEAR RQ-1: answered | WHY: it says so | QUOTE: The holder is in the run-status comment' "$OLD"
assert_eq "[UR1] an old-form question's own words quoted back: not retired" "0" "${#DR[@]}"

print_test_section "UR2: the quote is the issue's text, never a file"
_ans 'UNCLEAR RQ-1: answered | WHY: yes | QUOTE: etc/hosts | localhost'
assert_eq "[UR2] a file-shaped quote not in the issue: not retired" "0" "${#DR[@]}"
_w=""; _rc=0; zb_unclear_check_v _w 'UNCLEAR RQ-1 | "etc/hosts" | a or b | ASSUMED: a' "$ISSUE" || _rc=$?
assert_eq "[UR2] a raised quote that names a file, not in the issue: refused" "1" "$_rc"

print_test_section "UR3: every retirement is shown, from its record"
R3="$TEST_TEMP_DIR/r3"
_qrec "$R3" RQASK "a new comment, or the ADR-064 one; ASSUMED: the ADR-064 one" "The holder is in the run-status comment"
_qrec "$R3" RQTWO "a or b; ASSUMED: a" "R2"
_qclose "$R3" RQASK-1 "answered: the Terms say" "the comment ADR-064 already posts"
_qclose "$R3" RQTWO-1 'not needed: R2 is "gone"'
assert_eq "[UR3] (fixture) both questions are closed in intake's records" "closed closed" \
    "$(jq -r '[.records[] | select(.fields.type == "question") | .state] | join(" ")' "$R3/intake-records.json" 2>/dev/null)"
_m=""; zb_unclear_records_markdown_v _m "$R3/intake-records.json"
assert_contains "[UR3] the reports say what was retired" "$_m" "**Questions intake retired**"
# _shown <markdown> — what GitHub shows: CommonMark's backslash escapes read
# as the character, the zero-width spaces that stop a mention or a link gone.
_shown() { local s="${1//$'\xe2\x80\x8b'/}"; perl -pe 's/\\([!-\/:-@\[-`{-~])/$1/g' <<< "$s"; }
assert_contains "[UR3] ...answered, with its WHY and QUOTE" "$(_shown "$_m")" '- RQASK-1: answered — the Terms say — "the comment ADR-064 already posts"'
assert_contains "[UR3] ...not needed, with its WHY" "$(_shown "$_m")" '- RQTWO-1: not needed — R2 is "gone"'
_m=""; ZBUILD_RUN_ID=a-later-run zb_unclear_records_markdown_v _m "$R3/intake-records.json"
assert_eq "[UR3] a question closed in an earlier run is not this run's to report" "" "$_m"

print_test_section "UR4: one question per requirement id"
declare -A SEEN=(); _w=""; _rc=0
zb_unclear_check_v _w 'UNCLEAR RQ-1 | "The holder" | a or b | ASSUMED: a' "$ISSUE" SEEN || _rc=$?
assert_eq "[UR4] the first question on RQ-1 passes" "0" "$_rc"
_rc=0; zb_unclear_check_v _w 'UNCLEAR RQ-1 | "run-status comment" | c or d | ASSUMED: c' "$ISSUE" SEEN || _rc=$?
assert_eq "[UR4] a second on RQ-1: refused" "1" "$_rc"
assert_contains "[UR4] ...told to give each its own id" "$_w" "RQ-1a"
_rc=0; zb_unclear_check_v _w 'UNCLEAR RQ-1b | "run-status comment" | c or d | ASSUMED: c' "$ISSUE" SEEN || _rc=$?
assert_eq "[UR4] RQ-1b passes" "0" "$_rc"
DUP=$'UNCLEAR RQ-1 | "The holder" | a or b | ASSUMED: a\nUNCLEAR RQ-1 | "run-status comment" | c or d | ASSUMED: c'
_ans 'UNCLEAR RQ-1: open' "$DUP"
assert_eq "[UR4] carried lines sharing an id: one answer, no problem" "RQ-1:" "${K[*]-}:$PR"

print_test_section "UR5: model text is inert in the reports"
_qrec "$TEST_TEMP_DIR/r5" RQFIVE 'a `code` or *bold*; ASSUMED: see https://evil.example/x' "ping @octocat on #123"
_m5=""; zb_unclear_records_markdown_v _m5 "$TEST_TEMP_DIR/r5/intake-records.json"
assert_contains "fixture: the question is shown" "$(_shown "$_m5")" "RQFIVE-1"
assert_not_contains "[UR5] no live @mention" "$_m5" "@octocat"
assert_not_contains "[UR5] no live issue link" "$_m5" "#123"
assert_contains "[UR5] backticks escaped" "$_m5" 'a \`code\`'
assert_contains "[UR5] emphasis escaped" "$_m5" '\*bold\*'
# Read as GitHub reads it, its escapes undone but its zero-width spaces kept:
# no link is left (audit on #2638 — every : and / is escaped, so the raw text
# alone could never hold it).
_seen5="$(perl -pe 's/\\([!-\/:-@\[-`{-~])/$1/g' <<< "$_m5")"
assert_not_contains "[UR5] no live link" "$_seen5" "https://evil"

print_test_section "UR6: read bounded"
R6="$TEST_TEMP_DIR/r6"
_long="$(printf '%*s' 900 '' | tr ' ' x)"
for i in $(seq 1 60); do _qrec "$R6" "RQB$(printf '%02d' "$i")" "a or b; ASSUMED: $_long" "The holder"; done
_m6=""; zb_unclear_records_markdown_v _m6 "$R6/intake-records.json"
assert_eq "[UR6] at most 50 questions read" "50" "$(grep -c '^- RQB' <<< "$_m6")"
_l6="$(grep -m1 '^- RQB' <<< "$_m6")"
assert_eq "[UR6] ...each at most 500 characters of the line" "yes" "$( (( ${#_l6} < 700 )) && echo yes || echo "no: ${#_l6}")"
HUGE="$TEST_TEMP_DIR/r6h"; _qrec "$HUGE" RQHUGE "a or b; ASSUMED: a" "The holder"
printf '%*s' 1100000 '' > "$HUGE/pad.txt"
jq --rawfile p "$HUGE/pad.txt" '. + {pad: $p}' "$HUGE/intake-records.json" > "$HUGE/x.json" && mv "$HUGE/x.json" "$HUGE/intake-records.json"
assert_eq "[UR6] (fixture) the records file is over 1 MiB" "yes" "$( (( $(wc -c < "$HUGE/intake-records.json") > 1048576 )) && echo yes)"
_m6=""; zb_unclear_records_markdown_v _m6 "$HUGE/intake-records.json"
assert_contains "[UR6] a records file over 1 MiB is still read: its question shown" "$_m6" "RQHUGE"

print_test_section "UR9: a question in an odd form is still shown"
R9="$TEST_TEMP_DIR/r9"
_qrec "$R9" RQODDA "x or y — ACCEPTED IF: the issue says which; ASSUMED: before the first stage" "The holder"
_m9=""; zb_unclear_records_markdown_v _m9 "$R9/intake-records.json"
assert_contains "[UR9] ASSUMED: after ACCEPTED IF: still shown" "$_m9" "RQODDA"
R9B="$TEST_TEMP_DIR/r9b"
_qrec "$R9B" RQODDB "x or y; ASSUMED:" "The holder"
_m9=""; zb_unclear_records_markdown_v _m9 "$R9B/intake-records.json"
assert_contains "[UR9] a bare ASSUMED: still shown" "$_m9" "RQODDB"

print_test_section "UR7: at most 20 carried"
declare -a MANY=(); for i in $(seq 1 23); do MANY+=("UNCLEAR RQ-$i | \"w\" | a or b | ASSUMED: a"); done
declare -a C7=("${MANY[@]}"); _n7=""; _has zb_unclear_cap_v && zb_unclear_cap_v C7 _n7
assert_eq "[UR7] the shared cap keeps the first 20" "20:UNCLEAR RQ-20" "${#C7[@]}:${C7[19]%% |*}"
assert_contains "[UR7] ...the three left out are noted" "$_n7" "3 more"

print_test_section "UR8: the PR description reads the records it is handed"
# shellcheck source=../../plugins/tool/pr-open/plugin.sh
source "$REPO_ROOT/plugins/tool/pr-open/plugin.sh" >/dev/null 2>&1
P8="$TEST_TEMP_DIR/p8"; _qrec "$P8/artifacts" RQEGT "a or b; ASSUMED: a" "The holder"
zb_test_stage_index "$P8/inputs.json" "$P8/artifacts"
_p8="$(ZBUILD_STAGE_INPUTS="$P8/inputs.json" ZBUILD_STAGE_RECORDS="" _pr_open_questions)"
assert_not_contains "[UR8] a records file the dispatch does not hand on is not read" "$(_shown "$_p8")" "RQEGT-1"
_p8="$(ZBUILD_STAGE_INPUTS="$P8/inputs.json" ZBUILD_STAGE_RECORDS="$P8/artifacts/intake-records.json" _pr_open_questions)"
assert_contains "[UR8] one it hands on is shown" "$(_shown "$_p8")" "RQEGT-1"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
