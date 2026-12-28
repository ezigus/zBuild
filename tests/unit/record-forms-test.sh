#!/usr/bin/env bash
# tests/unit/record-forms-test.sh — a reply that follows the forms a prompt
# shows is read by the reply parser against the kinds' definitions with no
# problem (audit B: F9; ADR-077).
#
# Why: the engine's prompt said to answer a finding done or not mine, while the
# finding kind takes fixed, wrong and not-mine: a reply that followed the
# prompt was asked again. The forms a stage's prompt shows are fixed text (a
# process each call would cost more); each is read here through the parser,
# against the kinds' definitions the writer checks, so a definition changed
# without its form fails the suite.
#
# RF1 [change] the answer form (zb_record_answer_form_v): each of its answers
#              to another stage's finding — fixed, wrong, not-mine naming the
#              kind that must change
# RF2 [change] the question form (zb_question_record_rules_v): a new finding
#              in its kind's first state
# RF3 [change] build's finding for design, and test-author's for a SPEC the
#              old code meets
# RF4 [change] with the finding kind's answer word renamed in a copy of the
#              definitions, the answer form is refused: the forms are read
#              against the definitions
# RF5 [change] a kind with no answer words draws no group heading of its
#              own: drawing it fails, named, never "Answer each by its id: " and no word
# RF6 [change] the record form says where a record's words go (#2773): on its
#              record line, its "| " lines right after it and before its
#              fields, since a "| " line carries on the line just above it
# RF7 [change] every stage's prompt that asks for a code of its own states the
#              rule the reader checks: 3 or 4 capital letters or digits (#2773)
# RF8 [change] the record form says to write no sentence of one's own, not
#              even to say nothing was found: with nothing to raise,
#              LOOP_COMPLETE alone, which the reader takes (#2778)
# RF9 [change] the record form states the reader's rule that a new record has
#              a code and no number, the number added for it (ADR-067 §5)
# RF10 [change] build's records section, with a step to answer, shows no id
#              with a number as a form: a record it has is shown as <its id>
#              (the #2535 run: build numbered its new records after it)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a reply that follows a prompt's forms is read with no problem (audit B)"
setup_test_env "record-forms"
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"
# shellcheck source=../../plugins/agent/build/lib/reply.sh
source "$REPO_ROOT/plugins/agent/build/lib/reply.sh"
# shellcheck source=../../plugins/agent/test-author/lib/reply.sh
source "$REPO_ROOT/plugins/agent/test-author/lib/reply.sh"

A="$TEST_TEMP_DIR/a"; mkdir -p "$A"
_p="" _f=""
zb_rec_new_v _p "$A/design-output.json" design design-part DSSTEP "add the flag" > /dev/null
zb_rec_new_v _f "$A/test-output.json" test finding TEFAIL "a-test fails" "$(jq -cn --arg p "$_p" '{about: $p, fix: "change"}')" > /dev/null
BU='{"by":"build","prefix":"BU","creates":["finding","change"]}'
TA='{"by":"test-author","prefix":"TA","creates":["finding","test"]}'
_msg() { zb_rec_message engine "$1" "$_p $_f" "" "$A/design-output.json" "$A/test-output.json" "$A/$1-output.json"; }

# A form's lines filled as a model fills them: ids for the ids, the kind it
# names, words for the rest.
_fill() {
    sed -e "s/<its id>/$_f/g" -e "s/<the step's id>/$_p/g" -e "s/<the SPEC's id>/$_p/g" \
        -e 's/<the kind that must change[^>]*>/test/g' -e 's/<file> | <[^>]*>/core\/x.sh | x=1/g' -e 's/<[^>]*>/some words/g' <<< "$1"
}
# The problems the parser finds in <reply> from <stage>; empty when none. A
# reply that makes no change is a problem too: the form was not found.
_probs() {
    local _o="" _pr="" _st="$1"; local _sj; [[ "$_st" == build ]] && _sj="$BU" || _sj="$TA"
    zb_rec_reply_ops_v _o _pr "$A/$_st-output.json" "$(_msg "$_st")" "$_sj" "$2"
    [[ "$(jq 'length' <<< "$_o")" -gt 0 ]] || _pr+="no change read from: $2"
    printf '%s' "$_pr"
}

# ── RF1 ──────────────────────────────────────────────────────────────────────
_af=""; zb_record_answer_form_v _af "change finding"
_fixed="$(_fill "$(grep -E '^<its id>: fixed' <<< "$_af")")"
_wrong="$(_fill "$(grep -E '^<its id>: wrong' <<< "$_af")")"
_nm="$(_fill "$(grep -E '^<its id>: not-mine|^fix: ' <<< "$_af")")"
assert_eq "[RF1] the answer form's fixed is read with no problem" "" "$(_probs build "$_fixed")"
assert_eq "[RF1] ...its wrong" "" "$(_probs build "$_wrong")"
assert_eq "[RF1] ...its not-mine with the kind that must change" "" "$(_probs build "$_nm")"

# ── RF2 ──────────────────────────────────────────────────────────────────────
_qf=""; zb_question_record_rules_v _qf BU
_q="$(_fill "$(sed -n '/^BUASKQ: /,/^quote: /p' <<< "$_qf")")"$'\n\n'"$_fixed"
assert_eq "[RF2] the question form is read with no problem" "" "$(_probs build "$_q")"

# ── RF3 ──────────────────────────────────────────────────────────────────────
_BUILD_STEP_DESC=([0]="add the flag"); _bi=""
_build_records_instructions_v _bi "$A/reply.txt"
_bf="$(_fill "$(sed -n '/^BUFIND: /,/^fix: /p' <<< "$_bi")")"$'\n\n'"$_fixed"
assert_eq "[RF3] build's finding for design is read with no problem" "" "$(_probs build "$_bf")"
_ti=""; _ta_records_instructions_v _ti "$A/reply.txt"
_tf="$(_fill "$(sed -n '/^TADONE: /,/^quote: /p' <<< "$_ti")")"$'\n\n'"$_fixed"
assert_eq "[RF3] test-author's finding for a SPEC the old code meets is read with no problem" "" "$(_probs test-author "$_tf")"

# ── RF4 ──────────────────────────────────────────────────────────────────────
RULES="$TEST_TEMP_DIR/rules"; mkdir -p "$RULES"; zb_test_record_rules "$RULES"
jq '.answers |= map(if . == "fixed" then "settled" else . end)' "$REPO_ROOT/config/records/finding.json" > "$RULES/finding.json"
_r4="$(ZBUILD_RECORD_RULES="$RULES" bash -c 'source "$1/scripts/lib/record-file.sh"; source "$1/scripts/lib/record-reply.sh"
    m="$(zb_rec_message engine build "$2" "" "$3/test-output.json" "$3/build-output.json")"
    o="" p=""; zb_rec_reply_ops_v o p "$3/build-output.json" "$m" "$4" "$5"; printf "%s" "$p"' _ "$REPO_ROOT" "$_f" "$A" "$BU" "$_fixed")"
assert_contains "[RF4] a definition changed without its form: the form's answer is refused" "$_r4" "answered settled, wrong or not-mine, not fixed"

# ── RF5 ──────────────────────────────────────────────────────────────────────
jq '.answers = []' "$REPO_ROOT/config/records/finding.json" > "$RULES/finding.json"
_r5="$(ZBUILD_RECORD_RULES="$RULES" bash -c 'source "$1/scripts/lib/record-file.sh"; source "$1/scripts/lib/record-render.sh"
    v=""; zb_rec_render_sections_v v build "" "change:build @BU:build @TE:test" "" "" "" "$2/test-output.json" 2>&1; printf "|%s|%s" "$?" "$v"' _ "$REPO_ROOT" "$A")"
assert_eq "[RF5] a kind with no answer words: drawing fails, never a heading with no word" "no|yes" \
    "$([[ "$_r5" =~ by\ its\ id:\ ([^a-z]|$) ]] && echo yes || echo no)|$([[ "$_r5" == *"|0|"* ]] && echo no || echo yes)"
assert_contains "[RF5] ...naming the kind" "$_r5" "the kind finding has no answer words"

# ── RF6 ──────────────────────────────────────────────────────────────────────
_rf6=""; zb_record_form_v _rf6
assert_contains "[RF6] the record form says a \"| \" line carries on the line just above it, so it comes before the fields" "$_rf6" \
    'A line starting with "| " carries on the line just above it, so a record'"'"'s "| " lines come right after its record line, before its fields.'

# ── RF7 ──────────────────────────────────────────────────────────────────────
# Each file read whole, its lines joined: a rule may wrap onto the next line.
_rf7=""
while IFS= read -r _f; do
    _t="$(tr -s '[:space:]' ' ' < "$_f")"
    while [[ "$_t" =~ (then [^.]{0,60}capital letters[^.:]{0,60}) ]]; do
        _rf7+="${BASH_REMATCH[1]}"$'\n'; _t="${_t#*"${BASH_REMATCH[1]}"}"
    done
done < <(grep -rlE 'capital$|capital letters' "$REPO_ROOT/plugins/agent" --include='*.sh')
assert_eq "[RF7] every prompt's code rule is found (design, intake's two, its repository check, issue-acceptance, the lenses)" "6" "$(grep -c . <<< "$_rf7")"
assert_eq "[RF7] ...each is the reader's: 3 or 4 capital letters or digits, a letter first" "" \
    "$(grep -vE '3 or 4 capital letters or digits, (starting with a letter|a letter first)' <<< "$_rf7")"

# ── RF8 ──────────────────────────────────────────────────────────────────────
_rf8=""; zb_record_form_v _rf8
assert_contains "[RF8] the record form says no sentence of your own, not even that you found nothing" "$_rf8" \
    'Write no sentence of your own before, between or after the records, not even to say you found nothing: with nothing to raise or answer, write LOOP_COMPLETE alone.'

# ── RF9 ──────────────────────────────────────────────────────────────────────
_rf9=""; zb_record_form_v _rf9
assert_contains "[RF9] the record form says a new record has a code and no number" "$_rf9" \
    'A new record has a code and no number: the number is added for you.'

# ── RF10 ─────────────────────────────────────────────────────────────────────
_BUILD_STEP_DESC=([0]="add the flag"); _bi=""
_build_records_instructions_v _bi "$A/reply.txt"
assert_contains "[RF10] build's records section shows how a step is answered (fixture live)" "$_bi" "BUSTEP: done — <what you did>"
assert_eq "[RF10] ...and no id with a number as a form" "" \
    "$(grep -oE '[A-Z][A-Z0-9]{3,}-[0-9]+: [a-z-]+ — <[^>]*>' <<< "$_bi")"

print_test_results
