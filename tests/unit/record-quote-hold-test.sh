#!/usr/bin/env bash
# tests/unit/record-quote-hold-test.sh — every quote is checked whenever it is
# given, by one rule, the same in every stage (ADR-077 §9).
#
# The take checks each quote a reply gives — on a new record, a reword, a move
# or an answer — against the places the record's type lists in its stage file
# (an answer's, the stage's answer_quotes), with the one check
# (zb_quote_check_v). A quote that is not there, or names a place not listed,
# costs only its own line: it is left out with a note naming why.
#
# QH1 [change] a reword's quote is checked: test-author saying TADONE-1 again
#              with a made-up quote is left out, its quote as it was; a true one is taken
# QH2 [change] ...in every stage that rewords a quoted record: intake (a
#              question; its repository check's finding), design, issue-acceptance
# QH3 [change] a quote naming a place its type does not list is left out,
#              naming the places it may
# QH4 [change] an answer that confirms or disputes a record quotes something
#              other than that record's own quote
# QH5 [change] a new record's quote is checked the same way
# QH7 [change] the own-quote rule compares where a quote lands, not its text:
#              ./a.sh, `a.sh`, the absolute path, a value in quote marks, and a
#              line cut short with … are each refused as the record's own quote
# QH8 [change] the lines a change added are read once a hold, for every
#              quoted file: three change records, one git call
# QH10 [change] the lines a change added are read anew after each ask: a line
#              the model added before its re-asked reply is taken
# QH9 [change] a quote under an answer, in a stage whose answers quote nothing,
#              costs only that quote line: the answer stands, the quote is left
#              out with a note (ADR-067 §5); a type with no quote field, the same
# QH6 [change] a stage's prompt shows each type's quote: line from its stage
#              file, in the words its refusal names (zb_quote_form_v); one
#              of several places, each; an answer's, the stage's answer_quotes
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/record-view.sh
source "$REPO_ROOT/scripts/lib/record-view.sh"

print_test_header "every quote is checked whenever it is given"
setup_test_env "record-quote-hold"
export ZBUILD_RUN_ID="quote-hold" ZBUILD_STAGE_TRY=1

R="$(setup_git_temp_repo quote-hold)"
(
    cd "$R" || exit 1
    printf 'kept_line = 1\nold_line = 2\n' > a.sh
    git add -A; git commit -q -m base
    git checkout -q -b feature
    printf 'kept_line = 1\nnew_line = 3\nthe lock is released here\n' > a.sh
    printf 'b_line = 1\n' > b.sh; printf 'c_line = 1\n' > c.sh
    git add -A; git commit -q -m feature
)
export ZB_QUOTE_REPO="$R" ZB_QUOTE_BASE_COMMIT
ZB_QUOTE_BASE_COMMIT="$(git -C "$R" rev-parse feature~1)"
export ZB_QUOTE_ISSUE="The run stops at 345 minutes, and says why."

A="$TEST_TEMP_DIR"
PROMPTS="$A/prompts"; : > "$PROMPTS"
_ask() {   # the first reply, then the second (or the first again)
    printf '%s\n---\n' "$1" >> "$PROMPTS"
    local n; n=$(( $(cat "$A/calls" 2>/dev/null || echo 0) + 1 )); printf '%s' "$n" > "$A/calls"
    # A model that edits the repository before its second reply (_ask2, when a test gives one).
    (( n == 2 )) && declare -F _ask2 >/dev/null && _ask2
    if (( n == 1 )); then printf '%s' "$REPLY1"; else printf '%s' "${REPLY2:-$REPLY1}"; fi
}
_take() {   # <file> <stage json> <by> <carries> <owes> <files…> — the take of REPLY1 (REPLY2)
    local f="$1" st="$2" by="$3" c="$4" o="$5"; shift 5
    local m; m="$(zb_rec_message engine "$by" "$c" "$o" "$@")"
    : > "$PROMPTS"; printf '0' > "$A/calls"
    zb_rec_reply_take "$f" "$m" "$st" _ask "the prompt" > /dev/null 2>&1
}
_q() { jq "${ZB_REC_RULES_ARGS[@]}" -r --arg i "$2" "$ZB_REC_JQ"'.records[] | select(.id == $i) | rec_quote' "$1"; }

# ── QH1 ──────────────────────────────────────────────────────────────────────
print_test_section "QH1: test-author's reword"
TA="$A/test-author-output.json"; STA='{"by":"test-author","prefix":"TA","creates":["finding","test"]}'
_d=""; zb_rec_new_v _d "$TA" test-author finding TADONE "the old code already keeps the lock" \
    '{"type":"already-done","about":"DSSTAT-1","fix":"design-part","quote":"code-before: a.sh | old_line = 2"}'
REPLY1="$_d: open — the old code already keeps the lock
quote: code-before: a.sh | the lock is kept forever"; REPLY2=""
_take "$TA" "$STA" test-author "$_d" "" "$TA"
assert_eq "[QH1] a made-up quote said again with its words is left out: the quote stays" \
    "code-before: a.sh | old_line = 2" "$(_q "$TA" "$_d")"
assert_contains "[QH1] ...with a note naming why" "$_ZB_REC_TAKE_NOTES" \
    "$_d's quote is not a whole line of a.sh as it was before this change: the lock is kept forever"
REPLY1="$_d: open — the old code already keeps the lock
quote: code-before: a.sh | kept_line = 1"
_take "$TA" "$STA" test-author "$_d" "" "$TA"
assert_eq "[QH1] a true one is taken" "code-before: a.sh | kept_line = 1" "$(_q "$TA" "$_d")"

# ── QH2 ──────────────────────────────────────────────────────────────────────
print_test_section "QH2: every stage's reword"
_reword() {   # <tag> <by> <prefix> <stage json> <kind> <code> <fields> <bad quote> <why> <good quote>
    local f="$A/$2-output.json" id=""
    zb_rec_new_v id "$f" "$2" "$5" "$6" "a record of $2" "$7"
    REPLY1="$id: open — a record of $2
quote: $8"; REPLY2=""
    _take "$f" "$4" "$2" "$id" "" "$f"
    assert_eq "[QH2] $1: a quote not there, said again, is left out" "$(jq -r '.quote' <<< "$7")" "$(_q "$f" "$id")"
    assert_contains "[QH2] $1: ...named" "$_ZB_REC_TAKE_NOTES" "$id's quote $9"
    REPLY1="$id: open — a record of $2
quote: ${10}"
    _take "$f" "$4" "$2" "$id" "" "$f"
    assert_eq "[QH2] $1: a true one is taken" "${10}" "$(_q "$f" "$id")"
}
_reword "intake's question" intake RQ '{"by":"intake","prefix":"RQ","creates":["requirement","finding"]}' finding RQQSTN \
    '{"type":"question","about":"RQREQ-1","fix":"issue-text","quote":"issue: stops at 345 minutes"}' \
    "issue: the run never stops" "is not in the issue's words" "issue: says why"
_reword "intake's repository check" intake RQ '{"by":"intake","prefix":"RQ","creates":["finding"],"closes":true}' finding RQTRUE \
    '{"type":"already-true","about":"RQREQ-1","fix":"issue-text","quote":"code: a.sh | new_line = 3"}' \
    "code: a.sh | the lock is never released" "is not a whole line of a.sh" "code: a.sh | kept_line = 1"
_reword "design's question" design DS '{"by":"design","prefix":"DS","creates":["design-part","finding"]}' finding DSQSTN \
    '{"type":"question","about":"RQREQ-1","fix":"issue-text","quote":"issue: stops at 345 minutes"}' \
    "issue: stops at 400 minutes" "is not in the issue's words" "issue: The run stops"
_reword "issue-acceptance's finding" issue-acceptance IA '{"by":"issue-acceptance","prefix":"IA","creates":["finding"]}' finding IAUNMT \
    '{"type":"unmet","about":"RQREQ-1","fix":"change","quote":"code: a.sh | new_line = 3"}' \
    "code: a.sh | the run stops at 345" "is not a whole line of a.sh" "code: a.sh | the lock is released here"

# ── QH3 ──────────────────────────────────────────────────────────────────────
print_test_section "QH3: a place its type does not list"
REPLY1="$_d: open — the old code already keeps the lock
quote: issue: stops at 345 minutes"; REPLY2=""
_take "$TA" "$STA" test-author "$_d" "" "$TA"
assert_eq "[QH3] left out: the quote stays" "code-before: a.sh | kept_line = 1" "$(_q "$TA" "$_d")"
assert_contains "[QH3] ...naming the places it may" "$_ZB_REC_TAKE_NOTES" \
    "$_d's quote names issue, a place it may not quote: quote code-before: <file> | <a line of the code from before this change>"
_QH3_NOTES="$_ZB_REC_TAKE_NOTES"

# ── QH4 ──────────────────────────────────────────────────────────────────────
print_test_section "QH4: an answer quotes something other than its record's own quote"
LU="$A/lens-rules-output.json" BU="$A/build-output.json"
SBU='{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}'
_lf=""; zb_rec_new_v _lf "$LU" lens-rules finding LUFIND "the lock is never released" \
    '{"type":"finding","severity":"high","introduced":true,"outcome":"the lock is held","about":"RQREQ-1","fix":"change","quote":"code: a.sh | new_line = 3"}'
REPLY1="$_lf: fixed — the lock is released now
quote: code: a.sh | new_line = 3"
REPLY2="$_lf: fixed — the lock is released now
quote: code: a.sh | the lock is released here"
_take "$BU" "$SBU" build "$_lf" "$_lf" "$LU" "$BU"
assert_contains "[QH4] its record's own quote is asked again, named" "$(cat "$PROMPTS")" \
    "$_lf's quote is its own record's: an answer quotes what shows it, never the line it answers"
assert_eq "[QH4] ...and the answer with another quote is taken" "code: a.sh | the lock is released here" \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg i "$_lf" "$ZB_REC_JQ"'.answers[]? | select(.id == $i) | (.note.quote // .quote // "")' "$BU" 2>/dev/null)"

# ── QH7 ──────────────────────────────────────────────────────────────────────
print_test_section "QH7: the own quote, wherever it is written from"
_qh7() {   # <quote> — the answer's quote, then a true other one
    REPLY1="$_lf: fixed — the lock is released now
quote: $1"
    REPLY2="$_lf: fixed — the lock is released now
quote: code: a.sh | the lock is released here"
    _take "$BU" "$SBU" build "$_lf" "$_lf" "$LU" "$BU"
    grep -c "$_lf's quote is its own record's\|$_lf's quote is not a whole line" "$PROMPTS"
}
assert_eq "[QH7] ./a.sh is its own quote" "1" "$(_qh7 'code: ./a.sh | new_line = 3')"
assert_eq "[QH7] \`a.sh\` is its own quote" "1" "$(_qh7 'code: `a.sh` | new_line = 3')"
assert_eq "[QH7] the absolute path is its own quote" "1" "$(_qh7 "code: $R/a.sh | new_line = 3")"
assert_eq "[QH7] the line in quote marks is its own quote" "1" "$(_qh7 'code: a.sh | "new_line = 3"')"
assert_eq "[QH7] the line cut short with … is refused" "1" "$(_qh7 'code: a.sh | new_line…')"

# ── QH8 ──────────────────────────────────────────────────────────────────────
print_test_section "QH8: added lines read once a hold"
BU8="$A/build8-output.json"; _ZB_QC_ADDED=()
REPLY1="BUSTPA: done — a
step: DSSTEP-1
quote: code: a.sh | new_line = 3

BUSTPB: done — b
step: DSSTEP-2
quote: code: b.sh | b_line = 1

BUSTPC: done — c
step: DSSTEP-3
quote: code: c.sh | c_line = 1"; REPLY2=""
: > "$A/git8"
( git() { [[ " $* " == *" diff "* ]] && printf x >> "$A/git8"; command git "$@"; }
  _take "$BU8" "$SBU" build "" "" "$BU8" )
assert_eq "[QH8] three quoted files, one git diff" "1|3" \
    "$(wc -c < "$A/git8" | tr -d ' ')|$(jq '[.records[] | select(.kind == "change" and (.fields.unchecked // "") == "")] | length' "$BU8" 2>/dev/null)"

# ── QH10 ─────────────────────────────────────────────────────────────────────
print_test_section "QH10: the lines added are read anew after each ask"
BU10="$A/build10-output.json"
REPLY1="BUSTPN: done — n
step: DSSTEP-1
quote: code: a.sh | made_between = 9"; REPLY2="$REPLY1"
_ask2() { printf 'made_between = 9\n' >> "$R/a.sh"; }
_take "$BU10" "$SBU" build "" "" "$BU10"; unset -f _ask2
assert_eq "[QH10] a line the model added before its second reply, quoted there, is taken" "1|" \
    "$(jq -r '[.records[] | select(.kind == "change")] | "\(length)|\(.[0].fields.unchecked // "")"' "$BU10" 2>/dev/null)"
git -C "$R" checkout -q -- a.sh

# ── QH9 ──────────────────────────────────────────────────────────────────────
print_test_section "QH9: a quote line a type does not allow costs only that line"
BU9="$A/build9-output.json" LU9="$A/lens-rules9-output.json"
_c9=""; zb_rec_new_v _c9 "$BU9" build change BUSTEP "adds the line" '{"type":"step-work","step":"DSSTEP-1","quote":"code: a.sh | new_line = 3"}'
REPLY1="$_c9: holds — the line is right
quote: code: a.sh | kept_line = 1"; REPLY2=""
_take "$LU9" '{"by":"lens-rules","prefix":"LU","creates":["finding"]}' lens-rules "$_c9" "$_c9" "$BU9" "$LU9"
assert_eq "[QH9] the answer stands, with no quote" "holds|" \
    "$(jq -r --arg i "$_c9" '[.answers[]? | select(.id == $i)][0] | "\(.state // .to // "")|\(.note.quote // .quote // "")"' "$LU9" 2>/dev/null)"
assert_contains "[QH9] ...the quote left out, with a note" "$_ZB_REC_TAKE_NOTES" "$_c9's quote cannot be given"

DS9="$A/design9-output.json"; _s9=""; zb_rec_new_v _s9 "$DS9" design design-part DSSTEP "add the line" '{"type":"decision"}'
REPLY1="BUHAND: open — the step cannot be done as written
kind: finding
about: $_s9
fix: design-part
type: handed
quote: code: a.sh | new_line = 3"; REPLY2=""
_take "$BU9" "$SBU" build "$_s9" "" "$BU9" "$DS9"
assert_contains "[QH9] a type with no quote: the note names the type, said once" "$_ZB_REC_TAKE_NOTES" \
    "BUHAND's quote cannot be given: a handed has no field quote — the quote is left out"

# ── QH5 ──────────────────────────────────────────────────────────────────────
print_test_section "QH5: a new record's quote"
REPLY1="TADON2: open — the old code already stops the run
about: DSSTAT-2
fix: design-part
type: already-done
quote: code-before: a.sh | the run is stopped here"; REPLY2=""
_take "$TA" "$STA" test-author "$_d" "" "$TA"
# Decision: kept unchecked — a claim is never lost to its quote; its stage's check judges it.
assert_eq "[QH5] a new record whose quote is not there, asked again, is kept, marked unchecked, saying why" \
    "1|its quote is not a whole line of a.sh as it was before this change: the run is stopped here — copy one line of it, whole" \
    "$(jq -r '[.records[] | select(.id | startswith("TADON2"))] | "\(length)|\(.[0].fields.unchecked // "")"' "$TA")"
assert_contains "[QH5] ...asked about once, named" "$(cat "$PROMPTS")" "TADON2's quote is not a whole line of a.sh as it was before this change"

# ── QH6 ──────────────────────────────────────────────────────────────────────
print_test_section "QH6: the quote: line a prompt shows, from the stage file"
_qf=""; zb_quote_form_v _qf test-author finding.already-done
assert_eq "[QH6] one place: its label and its form" "quote: code-before: <file> | <a line of the code from before this change>" "$_qf"
assert_contains "[QH6] ...the words its refusal names" "$_QH3_NOTES" "a place it may not quote: quote ${_qf#quote: }"
zb_quote_form_v _qf test-author finding.own-check
assert_eq "[QH6] several places: each" "quote: code: <file> | <a line of the code as it is now>; or test: <file> | <a line of a test file>" "$_qf"
zb_quote_form_v _qf intake finding.contradicts-adr
assert_eq "[QH6] a narrowed place: its narrowing's form" "quote: code: <file> | <a line of an ADR, from docs/adr/>" "$_qf"
zb_quote_form_v _qf build ""
assert_eq "[QH6] an answer's: the stage's answer_quotes" "quote: code: <file> | <a line this change added>" "$_qf"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
