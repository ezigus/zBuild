#!/usr/bin/env bash
# tests/unit/check-answer-words-test.sh — the words a check moves a finding
# with (it stands, it is knocked down, it is closed) are the finding kind's,
# read from its definition, and the forms a check's prompt shows are read
# through the reply parser against that definition (audit B follow-up: F9,
# F27's remainder; ADR-077).
#
# Why: the lens's check and design's validator named confirmed, overturned and
# closed in their code and their prompts, while the kinds' definitions are
# the standard: a definition changed without them would leave every check's
# answer refused, or read as no answer.
#
# CW1 [guard]  each line of the lens check's form, and of design's validator
#              form for a question, filled as a model fills it, is read by the
#              parser with no problem: a move to a state of the finding kind
# CW2 [guard]  with the kind's words renamed in a copy of the definitions,
#              those forms are refused: the forms are read against them
# CW3 [change] the lens's check reads its words from the definitions: with
#              them renamed, the renamed words are taken and an unanswered
#              finding is named in them
# CW4 [change] the record-readers lint fails a finding state compared by name
#              in a stage's code
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a check's answer words are the finding kind's (audit B)"
setup_test_env "check-answer-words"
TREE_RULES="$TEST_TEMP_DIR/rules-tree"; zb_test_record_rules "$TREE_RULES"   # the tree's rules, as listed
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

A="$TEST_TEMP_DIR/a"; mkdir -p "$A"
_p="" _lf="" _q=""
zb_rec_new_v _p "$A/design-output.json" design design-part DSSTEP "add the flag" > /dev/null
zb_rec_new_v _lf "$A/lens-correctness-output.json" lens-correctness finding LCNULL "an empty name is read as none" \
    "$(jq -cn --arg p "$_p" '{type: "finding", severity: "medium", introduced: true, about: $p, fix: "change", outcome: "no case of it happens"}')" > /dev/null
zb_rec_new_v _q "$A/design-output.json" design finding DSASKQ "does --flag take a value?" \
    "$(jq -cn --arg p "$_p" '{type: "question", about: $p, fix: "design-part", quote: "add the flag"}')" > /dev/null
LC='{"by":"lens-correctness","prefix":"LC","creates":["finding"],"closes":true}'
DS='{"by":"design","prefix":"DS","creates":["design-part","finding"],"closes":true}'

# The lens check's form and design's validator form for a question, as the
# prompts show them.
# shellcheck source=../../plugins/agent/review-lens/lib/check.sh
source "$REPO_ROOT/plugins/agent/review-lens/lib/check.sh"
_LFORM="$(_rl_check_prompt "" "")"
_DFORM="$(sed -n '/^For every question under TO JUDGE/,/^A quote is copied/p' "$REPO_ROOT/plugins/agent/design/lib/validate.sh")"
# A form's line filled as a model fills it: the id, a line of code for a
# quote, words for the rest.
_fill() { sed -e "s/<the finding's id>/$2/g" -e "s/<its id>/$2/g" -e 's/<file> | <[^>]*>/core\/x.sh | x=1/g' -e 's/<[^>]*>/some words/g' <<< "$1"; }
# The problems the parser finds in <reply> from <stage-json> answering <file>'s
# <id>, under the definitions in [rules dir]; empty when none.
_probs() {
    ZBUILD_RECORD_RULES="${5:-$TREE_RULES}" bash -c 'source "$1/scripts/lib/record-file.sh"; source "$1/scripts/lib/record-reply.sh"
        m="$(zb_rec_message engine "$(jq -r .by <<< "$3")" "$4" "" "$2")"; o="" p=""
        zb_rec_reply_ops_v o p "$2" "$m" "$3" "$5"
        [[ "$(jq "[.[] | select(.op == \"move\")] | length" <<< "$o" 2>/dev/null)" -gt 0 ]] || p+="no move read from: $5"
        printf "%s" "$p"' _ "$REPO_ROOT" "$1" "$2" "$3" "$4"
}

# ── CW1 ──────────────────────────────────────────────────────────────────────
_lc="$(_fill "$(grep -E "^<the finding's id>: confirmed" <<< "$_LFORM")" "$_lf")"
_lo="$(_fill "$(grep -E "^<the finding's id>: overturned|^quote: <file>" <<< "$_LFORM")" "$_lf")"
_lx="$(_fill "$(grep -E "^<the finding's id>: closed" <<< "$_LFORM")" "$_lf")"
assert_eq "[CW1] the lens check's confirm line is read with no problem" "" "$(_probs "$A/lens-correctness-output.json" "$LC" "$_lf" "$_lc")"
assert_eq "[CW1] ...its overturn, with its quote" "" "$(_probs "$A/lens-correctness-output.json" "$LC" "$_lf" "$_lo")"
assert_eq "[CW1] ...its close" "" "$(_probs "$A/lens-correctness-output.json" "$LC" "$_lf" "$_lx")"
_dc="$(_fill "$(grep -E "^<its id>: confirmed" <<< "$_DFORM")" "$_q")"
_dx="$(_fill "$(grep -E "^<its id>: closed — answered|^quote: <the issue" <<< "$_DFORM")" "$_q")"
assert_eq "[CW1] design's validator confirms a question with no problem" "" "$(_probs "$A/design-output.json" "$DS" "$_q" "$_dc")"
assert_eq "[CW1] ...and closes one" "" "$(_probs "$A/design-output.json" "$DS" "$_q" "$_dx")"

# ── CW2 ──────────────────────────────────────────────────────────────────────
RULES="$TEST_TEMP_DIR/rules"; mkdir -p "$RULES"; zb_test_record_rules "$RULES"
jq 'def rn: if . == "confirmed" then "stands" elif . == "overturned" then "refuted" else . end;
    .states |= map(rn) | .closed |= map(rn) | .moves |= map(.to |= rn | .from |= map(rn))' \
    "$REPO_ROOT/config/records/finding.json" > "$RULES/finding.json"
assert_eq "[CW2] the definitions renamed: the lens check's confirm line is refused" "refused" "$([[ -n "$(_probs "$A/lens-correctness-output.json" "$LC" "$_lf" "$_lc" "$RULES")" ]] && echo refused || echo taken)"
assert_eq "[CW2] ...its overturn" "refused" "$([[ -n "$(_probs "$A/lens-correctness-output.json" "$LC" "$_lf" "$_lo" "$RULES")" ]] && echo refused || echo taken)"
assert_eq "[CW2] ...design's validator's confirm" "refused" "$([[ -n "$(_probs "$A/design-output.json" "$DS" "$_q" "$_dc" "$RULES")" ]] && echo refused || echo taken)"

# ── CW3 ──────────────────────────────────────────────────────────────────────
# The lens's check (_rl_check_hold) under the renamed definitions: a finding
# answered stands is taken; one left unanswered is named in the renamed words.
_cw3() {
    ZBUILD_RECORD_RULES="$RULES" bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/scripts/lib/record-file.sh"; source "$1/scripts/lib/record-reply.sh"
        source "$1/plugins/agent/review-lens/lib/records.sh" 2>/dev/null; source "$1/plugins/agent/review-lens/lib/check.sh"
        m="$(zb_rec_message engine lens-correctness "$3 $4" "" "$2")"; o="" p=""
        zb_rec_reply_ops_v o p "$2" "$m" "$5" "$6"
        _RL_REC="$2" _RL_OPEN="$3 $4" _RL_REPO="$7"; _rl_check_hold "$o"
        printf "%s|%s" "$(jq -r "[.[] | select(.op == \"move\") | \"\(.id)>\(.to)\"] | join(\" \")" <<< "$_ZB_REC_HOLD_OPS")" "$_ZB_REC_HOLD_HARD"' \
        _ "$REPO_ROOT" "$A/lens-correctness-output.json" "$_lf" "$_lf2" "$LC" "$1" "$TEST_TEMP_DIR"
}
_lf2=""; zb_rec_new_v _lf2 "$A/lens-correctness-output.json" lens-correctness finding LCLOOP "the loop runs once too often" \
    "$(jq -cn --arg p "$_p" '{type: "finding", severity: "medium", introduced: true, about: $p, fix: "change", outcome: "no case of it happens"}')" > /dev/null
_o3="$(_cw3 "$_lf: stands — it can happen")"
assert_eq "[CW3] the renamed word for a finding that stands is taken" "$_lf>stands" "${_o3%%|*}"
assert_contains "[CW3] ...and the finding left unanswered is named in the renamed words" "${_o3#*|}" "$_lf2 has no answer: stands, refuted or closed"

# ── CW4 ──────────────────────────────────────────────────────────────────────
LR="$TEST_TEMP_DIR/lint"; mkdir -p "$LR/config/records" "$LR/plugins/agent/x/lib" "$LR/scripts/lib" "$LR/core"
zb_test_record_rules "$LR/config/records"
printf 'x() { jq %s; }\n' "'select(.state == \"overturned\")'" > "$LR/plugins/agent/x/lib/a.sh"
_l4="$(bash "$REPO_ROOT/scripts/lib/lint-record-readers.sh" "$LR" 2>&1)"; _r4=$?
assert_eq "[CW4] the lint fails a finding state compared by name" "1" "$(( _r4 != 0 ))"
assert_contains "[CW4] ...naming the file and the state" "$_l4" "plugins/agent/x/lib/a.sh names the finding state overturned"
# The same reading through the definitions' word passes; a state another kind
# has too (open, a requirement's) is not the finding kind's own.
printf 'x() { jq %s; }\n' "'select(.state == rec_knockedto or .state == \"open\")'" > "$LR/plugins/agent/x/lib/a.sh"
assert_eq "[CW4] the state read through rec_knockedto passes it" "0" "$(bash "$REPO_ROOT/scripts/lib/lint-record-readers.sh" "$LR" > /dev/null 2>&1; echo $?)"
# The comparison written the other way round fails too. "closed" is also a
# key of the definitions (a kind's closed states): only compared does it fail.
for _sp in "select(\"overturned\" == .state)"; do
    printf 'x() { jq %s; }\n' "'$_sp'" > "$LR/plugins/agent/x/lib/a.sh"
    assert_eq "[CW4] fails: $_sp" "1" "$(bash "$REPO_ROOT/scripts/lib/lint-record-readers.sh" "$LR" > /dev/null 2>&1; echo $?)"
done
printf 'x() { jq %s; }\n' "'.closed // [] | select(.state == rec_closeto)'" > "$LR/plugins/agent/x/lib/a.sh"
assert_eq "[CW4] the definitions' key closed passes" "0" "$(bash "$REPO_ROOT/scripts/lib/lint-record-readers.sh" "$LR" > /dev/null 2>&1; echo $?)"
# A state name is matched as its own words: one with a regex character in it
# (a dot) matches only itself (CI review on #2730).
jq '.states += ["re.opened"]' "$REPO_ROOT/config/records/finding.json" > "$LR/config/records/finding.json"
printf 'x() { jq %s; }\n' "'select(.state == \"rexopened\")'" > "$LR/plugins/agent/x/lib/a.sh"
assert_eq "[CW4] a state with a dot matches only itself" "0" "$(bash "$REPO_ROOT/scripts/lib/lint-record-readers.sh" "$LR" > /dev/null 2>&1; echo $?)"
# Definitions it cannot read fail the lint, said so — never a quiet pass.
printf '{' > "$LR/config/records/finding.json"
_l4="$(bash "$REPO_ROOT/scripts/lib/lint-record-readers.sh" "$LR" 2>&1)"; _r4=$?
assert_eq "[CW4] definitions it cannot read fail it" "1" "$(( _r4 != 0 ))"
assert_contains "[CW4] ...saying so" "$_l4" "cannot read the kinds' definitions"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
