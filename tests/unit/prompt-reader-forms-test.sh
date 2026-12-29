#!/usr/bin/env bash
# tests/unit/prompt-reader-forms-test.sh — a reply written the way a call's
# prompt shows is one its reader takes (ADR-069 §2, ADR-077 §8; #2660).
#
# Why: #2660's run stopped because intake wrote what its prompt showed and its
# reader refused it; a sweep of every stage found the same split elsewhere.
# Each row takes a form a prompt shows and reads a reply in it.
#
# PF1 [change] build answers its own finding fixed with the quote: line its
#     prompt shows under fixed: taken, the quote kept with the close
# PF2 [change] build moves a change record straight to the state its prompt
#     asks: a step done handed on (not-mine), a step handed on done
# PF3 [change] build and test-author, on a reading a question took that looks
#     wrong, are told one form: answer the finding it bears on, not-mine; never
#     a finding of their own about the question, which their readers refuse
# PF4 [change] a lens's check is told a finding marked unchecked is closed, as
#     it is overturned, only with a quote: line, as its reader holds it to
# PF5 [change] a requirement in rejudge takes anew only what its kind marks
#     anew (its source, which follows its new words); a limit stays a limit
#     (red-team review); a quote under the close of a finding that has one is
#     still refused (design's question keeps the issue's words)
# PF6 [change] a question of a stage's own is never answered fixed or wrong
#     (ADR-077 §5.3, ADR-068 §3): every reader refuses it, in the words every
#     writing prompt shows (scope review: design's reader took it)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
print_test_header "a reply in the form its prompt shows is taken (#2660)"
setup_test_env "prompt-reader-forms"
export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" ZBUILD_RUN_ID="prf" ZBUILD_STAGE_TRY=1

# _read <file> <stage> <stage-json> <ids carried> <reply> — the reader's problems on the reply ("" when taken).
_read() {
    local _m _o="" _p=""; _m="$(zb_rec_message engine "$2" "$4" "" "$1")"
    zb_rec_reply_ops_v _o _p "$1" "$_m" "$3" "$5"; printf '%s' "$_p"
}
_ops() {   # same arguments: the changes the reader reads off the reply
    local _m _o="" _p=""; _m="$(zb_rec_message engine "$2" "$4" "" "$1")"
    zb_rec_reply_ops_v _o _p "$1" "$_m" "$3" "$5"; printf '%s' "$_o"
}
# The writing call's stage json, as build's take gives it (plugins/agent/build/lib/reply.sh).
BST='{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}'

# ── PF1 ──────────────────────────────────────────────────────────────────────
print_test_section "PF1: build's own finding answered fixed, with the quote its prompt shows"
B="$TEST_TEMP_DIR/b1/build-output.json"; mkdir -p "${B%/*}"
zb_rec_apply "$B" build '[{"op":"new","kind":"finding","code":"BUFIND","text":"the step names the wrong file","fields":{"type":"handed","about":"DSSTEP-1","fix":"design-part"}}]' > /dev/null
_af=""; zb_record_answer_form_v _af "change finding" "quote: <file> | <a line you added for it>"
assert_contains "[PF1] build's prompt shows a quote: line under fixed" "$_af" $'<its id>: fixed — <what you changed>\nquote: <file> | <a line you added for it>'
assert_eq "[PF1] its own finding answered so: taken" "" \
    "$(_read "$B" build "$BST" "BUFIND-1" $'BUFIND-1: fixed — design changed the step\nquote: src/a.sh | a line I added here')"
assert_eq "[PF1] ...the quote kept with the close, not as the finding's field" "closed|src/a.sh | a line I added here" \
    "$(_ops "$B" build "$BST" "BUFIND-1" $'BUFIND-1: fixed — design changed the step\nquote: src/a.sh | a line I added here' | jq -r '.[0] | "\(.to)|\(.note.quote)"')"
# (claude review) and no change to the finding's own quote field rides with it.
assert_eq "[PF1] ...no field change to the finding" "0" \
    "$(_ops "$B" build "$BST" "BUFIND-1" $'BUFIND-1: fixed — design changed the step\nquote: src/a.sh | a line I added here' | jq '[.[] | select(.op == "field")] | length')"

# ── PF2 ──────────────────────────────────────────────────────────────────────
print_test_section "PF2: a change record moved straight to the state build's prompt asks"
_bp="$(grep -h 'move its change record to not-mine' "$REPO_ROOT/plugins/agent/build/lib/reply.sh")"
assert_contains "[PF2] build's prompt asks a wrong step's change record moved to not-mine" "$_bp" "move its change record to not-mine"
for _from in "done" not-mine wrong; do
    C="$TEST_TEMP_DIR/c-$_from/build-output.json"; mkdir -p "${C%/*}"
    zb_rec_apply "$C" build "[{\"op\":\"new\",\"kind\":\"change\",\"code\":\"BUSTEP\",\"text\":\"did it\",\"fields\":{\"type\":\"step-work\",\"step\":\"DSSTEP-1\",\"quote\":\"src/a.sh | x\"},\"to\":\"$_from\"}]" > /dev/null
    for _to in "done" not-mine wrong; do
        [[ "$_to" == "$_from" ]] && continue
        _r="BUSTEP-1: $_to — the step changed"; [[ "$_to" == "done" ]] && _r+=$'\nquote: src/a.sh | x'
        assert_eq "[PF2] a change record $_from moved to $_to in one reply: taken" "" "$(_read "$C" build "$BST" "BUSTEP-1" "$_r")"
    done
done

# ── PF3 ──────────────────────────────────────────────────────────────────────
print_test_section "PF3: a reading that looks wrong: one form, the one the readers take"
# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"
assert_contains "[PF3] the rule shows the not-mine answer to the finding it bears on" "$ZB_UNCLEAR_NOT_YOURS" "<its id>: not-mine — the design parts must settle"
# Build's reader takes a finding only about a step or an untraced file of its
# own (plugins/agent/build/lib/reply.sh), test-author's only about a SPEC.
if grep -qF "finding of yours about that question" <<< "$ZB_UNCLEAR_NOT_YOURS"; then
    assert_fail "[PF3] ...and never asks a finding of their own about the question, which neither reader takes" "it does"
else assert_pass "[PF3] ...and never asks a finding of their own about the question, which neither reader takes"; fi

# ── PF4 ──────────────────────────────────────────────────────────────────────
print_test_section "PF4: a lens's check closes an unchecked finding only with a quote"
# shellcheck source=../../plugins/agent/review-lens/lib/check.sh
source "$REPO_ROOT/plugins/agent/review-lens/lib/check.sh"
_rc4="$(_rl_check_prompt "the change" | tr -s '[:space:]' ' ')"
# Its reader (plugins/agent/review-lens/lib/records.sh): an unchecked one closed
# with no quote is refused, "is closed with no quote: quote: <file> | <the line …>".
assert_contains "[PF4] the check is told an unchecked finding is closed only with a quote: line" "$_rc4" \
    "close it, as you overturn it, only with a quote: line under the closed line"
# (tests review) and the reader itself: closed with no quote is refused, in
# words the prompt holds; closed with a whole line of code as quote is taken.
A4="$TEST_TEMP_DIR/a4"; mkdir -p "$A4/src"; printf 'x=1\nreturn "$x"\n' > "$A4/src/a.sh"
_p4=""; zb_rec_new_v _p4 "$A4/design-output.json" design design-part DSSTEP "add the flag" > /dev/null
_lf4=""; zb_rec_new_v _lf4 "$A4/lens-correctness-output.json" lens-correctness finding LCNULL "an empty name is read as none" \
    "$(jq -cn --arg p "$_p4" '{type: "finding", severity: "medium", introduced: true, about: $p, fix: "change", outcome: "no case of it happens", quote: "src/a.sh | x=1", unchecked: "its quote is no line of the file"}')" > /dev/null
_pf4() {   # <reply> — the lens check's reader and hold: its moves | its refusals
    bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/scripts/lib/record-file.sh"; source "$1/scripts/lib/record-reply.sh"
        source "$1/scripts/lib/judge-quotes.sh"; source "$1/plugins/agent/review-lens/lib/records.sh" 2>/dev/null; source "$1/plugins/agent/review-lens/lib/check.sh"
        m="$(zb_rec_message engine lens-correctness "$3" "" "$2")"; o="" p=""
        zb_rec_reply_ops_v o p "$2" "$m" "{\"by\":\"lens-correctness\",\"prefix\":\"LC\",\"creates\":[\"finding\"],\"closes\":true}" "$4"
        _RL_REC="$2" _RL_OPEN="$3" _RL_REPO="$5"; _rl_check_hold "$o"
        printf "%s|%s" "$(jq -r "[.[] | select(.op == \"move\") | .to] | join(\" \")" <<< "${_ZB_REC_HOLD_OPS:-[]}")" "$_ZB_REC_HOLD_HARD"' \
        _ "$REPO_ROOT" "$A4/lens-correctness-output.json" "$_lf4" "$1" "$A4"
}
assert_eq "[setup] the lens's unchecked finding is written" "LCNULL-1" "$_lf4"
_o4="$(_pf4 "$_lf4: closed — it does not happen")"
assert_contains "[PF4] the reader refuses an unchecked finding closed with no quote" "${_o4#*|}" "$_lf4 is closed with no quote: quote:"
_o4t="$(_pf4 "$_lf4: closed — it does not happen"$'\n''quote: src/a.sh | return "$x"')"
assert_eq "[PF4] ...and takes it closed as the prompt shows, with the whole line that shows it: overturned" "overturned|" "$_o4t"
assert_contains "[PF4] ...for what the prompt told it: the line that shows it cannot happen" "$_rc4" "shows it cannot happen"

# ── PF5 ──────────────────────────────────────────────────────────────────────
print_test_section "PF5: what a rejudged requirement takes anew, and what a close cannot change"
I="$TEST_TEMP_DIR/i5/intake-output.json"; mkdir -p "${I%/*}"
zb_rec_apply "$I" intake '[{"op":"new","kind":"requirement","code":"RQCODE","text":"Do not change the exit code","fields":{"source":["HYTEXT-1:2"],"limit":true}}]' > /dev/null
zb_rec_apply "$I" intake '[{"op":"move","id":"RQCODE-1","to":"rejudge"}]' > /dev/null
IST='{"by":"intake","prefix":"RQ","creates":["requirement","finding"]}'
assert_eq "[PF5] in rejudge, its new words and their source: taken" "" \
    "$(_read "$I" intake "$IST" "RQCODE-1" $'RQCODE-1: open — Do not change the exit code or the output\nsource: HYTEXT-2:2, HYTEXT-2:3')"
assert_contains "[PF5] ...but not limit: false: a limit stays a limit" \
    "$(_read "$I" intake "$IST" "RQCODE-1" $'RQCODE-1: open — Do not change the exit code or the output\nlimit: false')" "limit of RQCODE-1 is set already"
D="$TEST_TEMP_DIR/d5/design-output.json"; mkdir -p "${D%/*}"
zb_rec_apply "$D" design '[{"op":"new","kind":"finding","code":"DSASKQ","text":"a or b; ASSUMED: a","fields":{"type":"question","about":"HYTEXT-1","fix":"issue-text","quote":"the real words"}}]' > /dev/null
DST='{"by":"design","prefix":"DS","creates":["design-part","finding"],"edits":true}'
# A quote belongs to the words it was given with (ADR-077 §9): the close's goes
# with the close's words; the question keeps its own with its own words.
zb_rec_apply "$D" design "$(_ops "$D" design "$DST" "DSASKQ-1" $'DSASKQ-1: closed — answered: the issue says so\nquote: other words of the issue')" > /dev/null
assert_eq "[PF5] design's question, quoting the issue, closed with another quote: the question keeps its own" \
    "the real words|other words of the issue" \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'.records[0] | "\(rec_said[0].quote)|\(rec_quote)"' "$D")"

# ── PF6 ──────────────────────────────────────────────────────────────────────
print_test_section "PF6: a question of your own is never answered fixed or wrong"
D6="$TEST_TEMP_DIR/d6/design-output.json"; mkdir -p "${D6%/*}"
zb_rec_apply "$D6" design '[{"op":"new","kind":"finding","code":"DSASKQ","text":"a or b; ASSUMED: a","fields":{"type":"question","about":"HYTEXT-1","fix":"issue-text","quote":"the words"}}]' > /dev/null
for _w in fixed wrong; do
    assert_contains "[PF6] design's own question answered $_w: refused" \
        "$(_read "$D6" design "$DST" "DSASKQ-1" "DSASKQ-1: $_w — settled")" "DSASKQ-1 is a question of yours: it is never answered fixed or wrong"
done
_af6=""; zb_record_answer_form_v _af6 "design-part"
assert_contains "[PF6] ...as the default answer form tells every stage" "$_af6" "A question of yours is never answered fixed or wrong"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
