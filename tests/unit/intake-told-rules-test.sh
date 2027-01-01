#!/usr/bin/env bash
# tests/unit/intake-told-rules-test.sh — each rule intake's script refuses a
# reply by is in that call's prompt, in the same words the refusal uses
# (ADR-069 §2, ADR-077 §6, ADR-068 §4).
#
# Each row gives a call a reply its script refuses, then reads two prompts: the
# call's first, and its ask again. The rule's words are in the first (the call
# was told) and in the lines the ask again adds (the refusal names that rule).
#
# TR1 [change] the check is told, by id, each record it owes a status; it is
#              offered LOOP_COMPLETE alone only when it owes none
# TR2 [change] the writing call's rules: a source, a part the issue has, a
#              limit in the issue's words, a check's finding answered by its
#              id, never written (a type the call does not write is never
#              shown it, and refused; ADR-067 §5; an item label is no
#              refusal: intake-reply-form IR16), rejudge
#              intake's own, what the writing call does, a limit kept while the
#              issue states it, the issue's own words, a question's quote and
#              ASSUMED, how its own question is closed
# TR3 [change] the check's rules: never the list, a type it does not write
#              never shown it and refused (ADR-067 §5), what a finding is about, a
#              missing finding with no about line, how a question is closed,
#              what the check does; a not-asked has no quote
# TR4 [change] the answer form, every stage's: an answer to the stage's own
#              check's finding carries no fix: line, as the reader refuses one
# TR5 [change] the ask again names every refusal at once: the stage's own rules
#              with the shared reader's (#2660 spent its one ask again on half)
# TR6 [change] the writing call is given the rules its check judges the list
#              by, word for word the check's, the trace rule among them; what
#              the rules say is said nowhere else in either prompt (ADR-067 §7)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/judged-section.sh
source "$REPO_ROOT/tests/lib/judged-section.sh"
setup_test_env "intake-told-rules"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="intake-told-rules" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# The stage its code runs as (ADR-054): its stage file gives the id prefix.
export ZBUILD_CURRENT_STAGE=intake
# shellcheck source=../../plugins/agent/intake/plugin.sh
source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
set +e

P="$TEST_TEMP_DIR/prompts"
W=() C=() NOHOLD=""
# The model, at our innermost wrapper (ADR-012): the writing call answers W[n]
# on its n-th ask, the check C[n] (the last one again when asked more), and the
# check states holds on each requirement its reply does not name (unless NOHOLD).
_route_call_claude() {
    local n
    printf '%s\n\x1e\n' "$2" >> "$P"
    if [[ "$2" == *"Your job: check the list"* ]]; then
        n="$(grep -c 'Your job: check the list' "$P")"; (( n > ${#C[@]} )) && n=${#C[@]}
        _ROUTE_RESPONSE="${C[n-1]}"
        [[ -n "$NOHOLD" ]] || _ROUTE_RESPONSE+=$'\n\n'"$(zb_test_intake_holds "$2" | grep -v -F -f <(grep -o '^RQ[A-Z0-9]*-[0-9]*' <<< "${C[n-1]}"; echo '@none@'))"
    else
        n="$(grep -c 'Your job: list every requirement' "$P")"; (( n > ${#W[@]} )) && n=${#W[@]}
        _ROUTE_RESPONSE="${W[n-1]}"
    fi
    return 0
}
ISSUE="$(jq -nc '{title: "Add a flag", body: "- R1: Add a --flag option.\n\nPrint its value when set.\n\n- Do not change the exit code\n\nSee R1 above."}')"
BASE=$'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQPRNT: open — Print its value when set.\nsource: HYTEXT-1:3\n\nRQCODE: open — Do not change the exit code\nsource: HYTEXT-1:4\nlimit: true'
_go() {   # <dir> — intake's requirements for the issue
    : > "$P"; mkdir -p "$1"
    zb_test_intake_blocks "$1" "$ISSUE"; _intake_write_requirements "$1" "$ISSUE" "$1/hydrate-output.json" > /dev/null 2>&1
}
# _nth <job words> <n> — the n-th prompt of the call whose job starts so.
_nth() { awk -v j="$1" -v n="$2" 'BEGIN{RS="\x1e\n"} index($0, j) { if (++k == n) { print; exit } }' "$P"; }
_flat() { tr '\n' ' ' <<< "$1" | tr -s ' '; }
# _told <label> <job words> <rule words> — the rule in the first prompt and in what its ask again adds.
_told() {
    local first again added
    first="$(_nth "$2" 1)"; again="$(_nth "$2" 2)"
    added="$(grep -vxF -f <(printf '%s\n' "$first") <<< "$again")"
    assert_contains "[$1] the call is told: $3" "$(_flat "$first")" "$3"
    assert_contains "[$1] ...and its refusal names the same rule" "$(_flat "$added")" "$3"
}
WJ="Your job: list every requirement" CJ="Your job: check the list"
_row_w() {   # <label> <reply> <rule words> [dir] — a writing-call row on a fresh list, or on <dir>'s
    local d="${4:-$TEST_TEMP_DIR/w$RANDOM$RANDOM}"
    W=("$2" "$BASE") C=('LOOP_COMPLETE'); _go "$d"; _told "$1" "$WJ" "$3"
}
_row_c() {   # <label> <reply> <rule words> — a check row on the list BASE writes
    W=("$BASE") C=("$2" 'LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/c$RANDOM$RANDOM"; _told "$1" "$CJ" "$3"
}
# A list written once, its records then carried into a later run.
L="$TEST_TEMP_DIR/list"; W=("$BASE") C=('LOOP_COMPLETE'); _go "$L"
_with_list() { local d="$TEST_TEMP_DIR/l$RANDOM$RANDOM"; cp -R "$L" "$d"; printf '%s' "$d"; }

# ── TR6: one text of rules for both calls ────────────────────────────────────
print_test_section "TR6: the writing call and its check are given the same rules"
_nth "$WJ" 1 > "$TEST_TEMP_DIR/w6"; _nth "$CJ" 1 > "$TEST_TEMP_DIR/c6"
_s6w="$(zb_test_judged_section "$TEST_TEMP_DIR/w6")"
assert_eq "[TR6] the writing call is given the rules its check judges the list by" "yes" "$([[ -n "${_s6w// }" ]] && echo yes || echo no)"
assert_eq "[TR6] ...word for word the check's" "$(zb_test_judged_section "$TEST_TEMP_DIR/c6")" "$_s6w"
_t6=""; zb_trace_list_rule_v _t6 "a sentence of the issue" "the issue's text"
assert_contains "[TR6] ...the check's trace rule among them" "$_s6w" "$_t6"
_TR6_W=("are not requirements" "how or when" "another issue covers" "which a test can show" "which no test can show" "never a paraphrase" "literally" "narrower" "states it")
assert_eq "[TR6] the writing call is told none of those rules anywhere else" "" "$(zb_test_judged_words_outside "$TEST_TEMP_DIR/w6" "${_TR6_W[@]}")"
assert_eq "[TR6] ...nor does its check judge by one it states anywhere else" "" "$(zb_test_judged_words_outside "$TEST_TEMP_DIR/c6" "${_TR6_W[@]}")"

# ── TR2: the writing call ────────────────────────────────────────────────────
print_test_section "TR2: the writing call's rules"
_row_w TR2 $'RQFLAG: open — Add a --flag option.' "source: <each part it came from, as labelled, comma separated>"
_row_w TR2 $'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:9' "a source names only parts the issue has"
_row_w TR2 $'RQCODE: open — Keep the exit code\nsource: HYTEXT-1:4\nlimit: true' "never a paraphrase or a part of a sentence"
# A type the call does not write: never shown it, and the take's refusal names it (ADR-067 §5).
_typed() {   # <label> <job words> <type> <code>
    local first added
    first="$(_flat "$(_nth "$2" 1)")"; added="$(_flat "$(grep -vxF -f <(printf '%s\n' "$(_nth "$2" 1)") <<< "$(_nth "$2" 2)")")"
    assert_eq "[$1] the call is shown its question, never the type $3" "yes|no" \
        "$([[ "$first" == *"- type question:"* ]] && echo yes || echo no)|$([[ "$first" == *"- type $3:"* ]] && echo yes || echo no)"
    assert_contains "[$1] ...and its refusal names the type it does not write" "$added" "$4 is of type $3, which you do not write here"
}
W=($'RQMISS: open — the list misses it — ACCEPTED IF: it is listed\nkind: finding\ntype: missing\nquote: Print its value when set.' "$BASE") C=('LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/tw1"
_typed TR2 "$WJ" missing RQMISS
W=($'RQGONE: open — gone — ACCEPTED IF: dropped\nkind: finding\ntype: gone\nabout: RQFLAG-1' "$BASE") C=('LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/tw2"
_typed TR2 "$WJ" gone RQGONE
_row_w TR2 'RQFLAG-1: rejudge — the words changed' "only your stage's code moves a requirement to rejudge, when the issue's words for it change" "$(_with_list)"
Q=$'RQFLAG: open — Add a --flag option.\nsource: HYTEXT-1:2\n\nRQASKQ: open — a number or a name; ASSUMED: a number\nkind: finding\ntype: question\nquote: Add a --flag option.'
QL="$TEST_TEMP_DIR/qlist"; W=("$Q") C=('LOOP_COMPLETE'); _go "$QL"
# A question of its own is never answered fixed or wrong, as every reader holds (ADR-077 §5.3).
_row_w TR2 'RQASKQ-1: wrong — it is clear' "is never answered fixed or wrong" "$QL"
# #2660's stop: the writing call closes its own question too, in the form its reader holds it to.
_row_w TR2 'RQASKQ-1: closed — the issue is clear now' "is closed saying answered: <how the issue answers it>, or not needed: <why>" "$QL"
_row_w TR2 'RQCODE-1: removed — not wanted' "is removed only once the issue no longer states it" "$(_with_list)"
_row_w TR2 $'RQFLAG: open — Add a flag that prints\nsource: HYTEXT-1:2' "never a paraphrase or a part of a sentence"
_row_w TR2 $'RQASKQ: open — a number or a name; ASSUMED: a number\nkind: finding\ntype: question' "quote: issue: <the issue's words, as they are>"
_row_w TR2 $'RQASKQ: open — a number or a name\nkind: finding\ntype: question\nquote: Add a --flag option.' "<the readings you see>; ASSUMED: <the reading you act on>"
_row_w TR2 $'RQASKQ: open — a number or a name; ASSUMED: a number\nkind: finding\ntype: question\nquote: words the issue never wrote' "copy the issue's own words"
assert_contains "[TR2] the call is told a question with no issue text to be about is left out" "$(_flat "$(_nth "$WJ" 1)")" "there is no issue text for it to be about: leave it out"

# ── TR3: the check ───────────────────────────────────────────────────────────
print_test_section "TR3: the check's rules"
_row_c TR3 'RQFLAG-1: removed — not asked' "say what is wrong as a finding of type missing, misread or not-asked"
_row_c TR3 $'RQMISR: open — narrower than the issue — ACCEPTED IF: the whole sentence\nkind: finding\ntype: misread\nquote: Add a --flag option.' \
    "a finding of type misread or not-asked is about one requirement in the list"
_row_c TR3 $'RQMISS: open — the list misses it — ACCEPTED IF: it is listed\nkind: finding\ntype: missing\nabout: RQFLAG-1\nquote: Print its value when set.' \
    "what the list misses is about no requirement: no about: line"
_row_c TR3 $'RQMISS: open — the list misses it — ACCEPTED IF: it is listed\nkind: finding\ntype: missing' \
    "quote: issue: <the issue's words, as they are>"
_row_c TR3 $'RQMISS: open — the list misses it — ACCEPTED IF: it is listed\nkind: finding\ntype: missing\nquote: words the issue never wrote' \
    "copy the issue's own words"
W=("$BASE") C=($'RQGONE: open — gone — ACCEPTED IF: dropped\nkind: finding\ntype: gone\nabout: RQFLAG-1' 'LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/tc1"
_typed TR3 "$CJ" gone RQGONE
# #2660's sweep: the finding block shows a quote: line, which a not-asked may not have.
_row_c TR3 $'RQNOTA: open — a note on when to run it — ACCEPTED IF: it is not listed\nkind: finding\ntype: not-asked\nabout: RQPRNT-1\nquote: Print its value when set.' \
    "a not-asked has no field quote"
W=("$Q") C=($'RQASKQ-1: closed — answered: it is clear\nquote: words the issue never wrote' 'LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/cqa"
_told TR3 "$CJ" "copy the issue's own words"
W=("$Q") C=('RQASKQ-1: closed — because' 'LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/cq"
_told TR3 "$CJ" "is closed saying answered: <how the issue answers it>, or not needed: <why>"
# The check's last rule: the shared reader refuses every other line first, so
# only the prompt is read for it.
assert_contains "[TR3] the check is told what it does, and nothing else" "$(_flat "$(_nth "$CJ" 1)")" \
    "the check raises a finding about the list, states holds on a requirement, or closes a question; nothing else"

# ── TR1: the status the check owes ───────────────────────────────────────────
print_test_section "TR1: the check is told what it owes"
NOHOLD=1 W=("$BASE") C=('LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/owed"
_c1="$(_flat "$(_nth "$CJ" 1)")"
# Records marks each requirement owed its status (ADR-067 §2): its own text names none.
assert_eq "[TR1] the check is told each requirement owed its status: marked answer this, under Records" "RQFLAG-1 RQPRNT-1 RQCODE-1" \
    "$(_nth "$CJ" 1 | sed -n 's/^- \(RQ[A-Z]*-[0-9]*\) (answer this[^)]*):.*/\1/p' | paste -sd' ' -)"
assert_contains "[TR1] ...and its text says a marked record is owed an answer" "$_c1" "Each record marked answer this under Records is owed an answer"
_told TR1 "$CJ" "is owed an answer"
assert_not_contains() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi; }
# The shared record form's "with nothing to raise or answer" is the only stop word left while one is owed.
assert_eq "[TR1] ...and its own part offers no LOOP_COMPLETE while it owes one" "" \
    "$(_ireq_check_own "RQFLAG-1" | grep -F LOOP_COMPLETE | grep -vF "with nothing to raise or answer, write LOOP_COMPLETE alone")"
assert_contains "[TR1] ...which it offers when it owes none" "$(_ireq_check_own "")" "LOOP_COMPLETE"
NOHOLD=""

# ── TR4: the answer form ─────────────────────────────────────────────────────
print_test_section "TR4: an answer to the stage's own check's finding"
F="$TEST_TEMP_DIR/f"
W=("$BASE") C=($'RQMISS: open — the list misses the hex output — ACCEPTED IF: it is listed\nkind: finding\ntype: missing\nquote: Print its value when set.'); _go "$F"
W=($'RQMISS-1: not-mine — the issue must say it\nfix: test' 'RQMISS-1: wrong — the issue does not ask for hex') C=('LOOP_COMPLETE'); _go "$F"
_told TR4 "$WJ" "An answer to a finding of yours has no fix: line"
_af=""; zb_record_answer_form_v _af "change"
assert_contains "[TR4] every stage's answer form says it" "$(_flat "$_af")" "An answer to a finding of yours has no fix: line"
assert_eq "[TR4] ...and shows not-mine and its fix: line only under another stage's finding" "yes" \
    "$(awk '/^A finding for a kind you make/ { o = 1 } /^(<its id>: not-mine|fix:)/ && !o { bad = 1 } END { print (o && !bad) ? "yes" : "no" }' <<< "$_af")"
# Outside Records: its records carry their own fix: field, and each kind's
# description lists every answer word (ADR-067 §2).
# (correctness review) the writing call answers its checks' findings fixed or
# wrong; only its own question is never answered so: never "a finding of yours".
assert_eq "[TR4] the writing call is never told a finding of its own is never answered fixed or wrong" "0" \
    "$(grep -c 'A finding of yours is a question' <<< "$(_nth "$WJ" 1)" || true)"
_w1="$(_nth "$WJ" 1 | sed '/^## Records$/,/^## What you must not do$/d')"
assert_eq "[TR4] intake's writing call, whose findings are all its own checks', is shown no fix: line and no not-mine" "0|0" \
    "$(grep -c '^ *fix:' <<< "$_w1")|$(grep -c 'not-mine' <<< "$_w1")"

# ── TR5: every refusal at once ───────────────────────────────────────────────
print_test_section "TR5: the ask again names every refusal, the stage's own with the reader's"
# #2660: a status still owed (the shared reader's) and a question closed in
# the wrong form (intake's own rule): the ask again named only the first, so
# the one ask again was spent and the second ended the try.
NOHOLD=1 W=("$Q") C=('RQASKQ-1: closed — because' 'LOOP_COMPLETE'); _go "$TEST_TEMP_DIR/both"
_a5="$(grep -vxF -f <(printf '%s\n' "$(_nth "$CJ" 1)") <<< "$(_nth "$CJ" 2)")"
assert_contains "[TR5] the ask again names the status still owed" "$(_flat "$_a5")" "is owed an answer"
assert_contains "[TR5] ...and, in the same ask, the question closed in the wrong form" "$(_flat "$_a5")" \
    "is closed saying answered: <how the issue answers it>, or not needed: <why>"
NOHOLD=""

cleanup_test_env
print_test_results
exit $((FAIL > 0))
