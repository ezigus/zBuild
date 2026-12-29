#!/usr/bin/env bash
# tests/unit/reply-shared-forms-test.sh — the shared reader of model-written text
# reads every form the prompts ask for, and keeps a quote whole (#2648, ADR-067 §6).
#
# Why: the lens check's `1: stands` / `2: stands` lines were joined into one, so
# the commonest answer read as "finding 2 has no line"; a block head written as
# a bullet, a number or a heading lost its why: and quote:; a quote holding
# ` | WHY:` was cut at it; and a design Decision: right after an UNCLEAR line
# was read as part of the question and dropped from the decisions (a question
# and a decision are separate records since #2678).
#
# R1 [change] numbered answers, one per line, are one unit each — the lens check
#             reads every finding
# R2 [change] a block head as a bullet, a number or a heading reads as the plain
#             head does
# R3 [change] a block's quote is read back exactly as written, whatever labels
#             it holds
# R4 [change] the design's decisions keep a decision's words, and never a
#             question's: each is a record of its own (#2678)
# DP1 [change] the design's decisions name each by its id, as its record is,
#             so a stage's own section ties each to its record (ADR-067 §2)
# #2681 retired the [#2648/R4] and [#2648/R2] assertions that read UNCLEAR
# lines in a reply — where a question ends, its ASSUMED, a Decision after it,
# answers to questions: no reply is read for UNCLEAR lines (old-forms-gone-test
# OG6). The outcome R4 guarded, the decisions keeping the decision and not the
# question, is the record assertion that stays under R4.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the shared reader reads every form the prompts ask for (#2648)"
setup_test_env "reply-shared-forms"

# shellcheck source=../../scripts/lib/reply-units.sh
source "$REPO_ROOT/scripts/lib/reply-units.sh"
_j() { local o; zb_reply_join_v o "$1"; printf '%s' "$o"; }

# ── R1 ───────────────────────────────────────────────────────────────────────
print_test_section "R1: numbered answers are one unit each"
assert_eq "[#2648/R1] three numbered answers stay three lines" \
    $'1: stands\n2: stands\n3: stands' "$(_j $'1: stands\n2: stands\n3: stands')"
assert_eq "[#2648/R1] ...a numbered answer with words after it too" \
    $'1: stands\n2: knocked down — the path is checked first' \
    "$(_j $'1: stands\n2: knocked down — the path is checked first')"
assert_eq "[#2648/R1] ...a time in prose is not a numbered answer" \
    "the run started at 10:30 and ended late" "$(_j $'the run started at\n10:30 and ended late')"
PLUGIN_DIR="$REPO_ROOT/plugins/agent/review-lens"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" 2>/dev/null
# shellcheck source=../../plugins/agent/review-lens/plugin.sh
source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
# #2679: the check answers each finding on its record, one unit each.
source "$REPO_ROOT/scripts/lib/record-file.sh"
_LRC="$TEST_TEMP_DIR/lens-x-output.json"; _ids=""
for _n in A B C; do ZBUILD_RUN_ID=r1 ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$_LRC" lens-correctness finding "LCAN$_n" "f$_n" '{"type":"finding","severity":"medium","introduced":true,"about": "BUWORK-1", "fix": "change", "outcome": "no case of it happens"}' >/dev/null 2>&1; _ids+=" $_i"; done
_ops="" _pr=""
_ans=""; for _i in $_ids; do _ans+="$_i: confirmed — it can happen"$'\n\n'; done
zb_rec_reply_ops_v _ops _pr "$_LRC" "$(zb_rec_message engine lens-correctness "${_ids# }" "" "$_LRC")" \
    '{"by":"lens-correctness","prefix":"LC","creates":["finding"],"closes":true}' "$_ans" 2>/dev/null
_ZB_REC_HOLD_HARD="unset"; _RL_REC="$_LRC" _RL_OPEN="${_ids# }" _rl_check_hold "$_ops"
assert_eq "[#2648/R1] the lens check reads every finding of an all-stands answer" "" "$_ZB_REC_HOLD_HARD"

# ── R2 ───────────────────────────────────────────────────────────────────────
print_test_section "R2: a formatted block head keeps its fields"
_plain="$(_j $'UNMET: [fix-code] RQX-1 the empty case\nwhy: no check\nquote: src/a.sh | x')"
assert_eq "[#2648/R2] the plain head (baseline)" \
    "UNMET: [fix-code] RQX-1 the empty case | WHY: no check | QUOTE: src/a.sh | x" "$_plain"
for _mark in "- " "* " "+ " "1. " "2) " "### " "> "; do
    assert_eq "[#2648/R2] a head written '${_mark}UNMET:' reads as the plain head" "$_plain" \
        "$(_j "${_mark}UNMET: [fix-code] RQX-1 the empty case"$'\nwhy: no check\nquote: src/a.sh | x')"
done
assert_eq "[#2648/R2] ...a bulleted head that wraps keeps its fields" "$_plain" \
    "$(_j $'- UNMET: [fix-code] RQX-1 the empty\ncase\nwhy: no check\nquote: src/a.sh | x')"
assert_eq "[#2648/R2] ...two bulleted blocks are two answers" \
    $'MET: RQX-2 | WHY: done | QUOTE: b.sh | y\nUNMET: RQX-1 | WHY: w | QUOTE: f.sh | l' \
    "$(_j $'- MET: RQX-2\n  why: done\n  quote: b.sh | y\n- UNMET: RQX-1\n  why: w\n  quote: f.sh | l')"
# shellcheck disable=SC2154  # _o is set through the nameref
assert_eq "[#2648/R2] ...a bulleted list with no fields is left as it was" \
    $'- UNMET: one\n- UNMET: two' "$(_zb_reply_blocks_v _o $'- UNMET: one\n- UNMET: two'; printf '%s' "$_o")"

# ── R3 ───────────────────────────────────────────────────────────────────────
print_test_section "R3: a block's quote is read back exactly as written"
# What every reader does: join, read the line, take its fields.
_fields() {   # <reply> — "<head>␞<why>␞<accepted if>␞<quote>" as the readers see it
    local j l w a q
    zb_reply_join_v j "$1"; judge_reply_line_v l "$j"
    judge_reply_field_v w "$l" WHY; judge_reply_field_v a "$l" "ACCEPTED IF"; judge_reply_field_v q "$l" QUOTE
    printf '%s\x1e%s\x1e%s\x1e%s' "${l%% | *}" "$w" "$a" "$q"
}
for _lab in "WHY" "ACCEPTED IF" "QUOTE" "INSTEAD"; do
    _q="scripts/lib/x.sh |     printf '%s' \" | $_lab: \$v\""
    assert_eq "[#2648/R3] a quote holding ' | $_lab:' is whole (with a why)" \
        "UNMET: RQX-1"$'\x1e'"w"$'\x1e\x1e'"$_q" "$(_fields $'UNMET: RQX-1\nwhy: w\nquote: '"$_q")"
    assert_eq "[#2648/R3] ...and with no why" \
        "UNMET: RQX-1"$'\x1e\x1e\x1e'"$_q" "$(_fields $'UNMET: RQX-1\nquote: '"$_q")"
    assert_eq "[#2648/R3] ...and with an accepted if" \
        "UNMET: RQX-1"$'\x1e'"w"$'\x1e'"a"$'\x1e'"$_q" "$(_fields $'UNMET: RQX-1\nwhy: w\naccepted if: a\nquote: '"$_q")"
done
_q="tests/unit/x-test.sh | assert_eq \"[A1]\" \"MET: R | WHY: w | ACCEPTED IF: a | QUOTE: q\" \"\$o\""
assert_eq "[#2648/R3] a quote holding every label at once is whole" \
    "UNMET: RQX-1"$'\x1e\x1e\x1e'"$_q" "$(_fields $'UNMET: RQX-1\nquote: '"$_q")"
assert_eq "[#2648/R3] the old one-line form still reads a WHY after its QUOTE" \
    "UNMET: RQX-1"$'\x1e'"w"$'\x1e\x1e'"f.sh | l" "$(_fields 'UNMET: RQX-1 | QUOTE: f.sh | l | WHY: w')"

# ── R4 ───────────────────────────────────────────────────────────────────────
print_test_section "R4: the decisions keep a decision, never a question"
# #2678: design's decisions are its decision records, and a question is a
# record of its own: the decisions hold the decision's words and never the
# question's, nor its ASSUMED.
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
_d="$(ZBUILD_RUN_ID=forms ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/dd" $'DSMOVD: proposed — read the moved file\ntype: decision')"
_q4=""; ZBUILD_RUN_ID=forms ZBUILD_STAGE_TRY=1 zb_rec_new_v _q4 "$_d" design finding DSASKQ "the old file or the moved one; ASSUMED: the moved one" '{"quote": "the file"}' > /dev/null
# The decisions as a stage that answers them reads them: in Records (ADR-067 §2).
_p="$(zb_test_records_of build "$_d" 2>/dev/null | grep -F -- '- DSMOVD-1')"
assert_contains "[#2648/R4] the design's decisions keep a decision beside a question" "$_p" "read the moved file"
assert_contains "[DP1] each decision is named by its id, as its record is" "$_p" "DSMOVD-1"
case "$_p" in *ASSUMED*|*"old file"*) assert_fail "[#2648/R4] ...and still leave the UNCLEAR out" "it has the question: $_p" ;;
              *) assert_pass "[#2648/R4] ...and still leave the UNCLEAR out" ;; esac

# ── Review round 1 ───────────────────────────────────────────────────────────
print_test_section "R2 review: a bullet inside a block"
assert_eq "[#2648/R2] a bullet under an open why: is the why's text, not a new block" \
    "UNMET: RQX-1 | WHY: two gaps: - SPEC-2: no test - the empty case | QUOTE: a.sh | x" \
    "$(_j $'UNMET: RQX-1\nwhy: two gaps:\n- SPEC-2: no test\n- the empty case\nquote: a.sh | x')"
assert_eq "[#2648/R2] ...a bullet in a head that wraps is the head's text" \
    "UNMET: SPEC-3 is not met because - SEE: the loop | WHY: no test | QUOTE: f.sh | l" \
    "$(_j $'UNMET: SPEC-3 is not met because\n- SEE: the loop\nwhy: no test\nquote: f.sh | l')"

# ── Review round 2 ───────────────────────────────────────────────────────────
print_test_section "R2 review 2: a list of formatted heads"
assert_eq "[#2648/R2] bulleted heads one after another are their own blocks, the first with no fields" \
    $'- MET: RQX-1\nUNMET: [fix-code] RQX-2 | WHY: no test | ACCEPTED IF: it is tested | QUOTE: a.sh | x' \
    "$(_j $'- MET: RQX-1\n- UNMET: [fix-code] RQX-2\n  why: no test\n  accepted if: it is tested\n  quote: a.sh | x')"
assert_eq "[#2648/R2] ...numbered heads whose block ends on why: keep their own fields" \
    $'UNMET: RQX-1 | WHY: gap\nUNMET: RQX-2 | WHY: other | QUOTE: a.sh | x' \
    "$(_j $'1. UNMET: RQX-1\n   why: gap\n2. UNMET: RQX-2\n   why: other\n   quote: a.sh | x')"
assert_eq "[#2648/R2] ...headed heads too" \
    $'### MET: RQX-1\nUNMET: RQX-2 | WHY: w | QUOTE: f.sh | l' \
    "$(_j $'### MET: RQX-1\n### UNMET: RQX-2\nwhy: w\nquote: f.sh | l')"
assert_eq "[#2648/R2] ...a bulleted UNASKED after a bulleted MET with no quote is not swallowed" \
    $'MET: SPEC-1 | WHY: retry_loop does it\nUNASKED: a retry loop | WHY: no requirement asks for it | QUOTE: a.sh | sleep_until_ready' \
    "$(_j $'- MET: SPEC-1\n  why: retry_loop does it\n- UNASKED: a retry loop\n  why: no requirement asks for it\n  quote: a.sh | sleep_until_ready')"
assert_eq "[#2648/R2] ...a bulleted verdict after a question is its own block" \
    $'UNCLEAR RQX-1 | "the words" | a or b | ASSUMED: a\nMET: RQX-1 | WHY: it is done | QUOTE: scripts/lib/a.sh | one' \
    "$(_j $'UNCLEAR RQX-1 | "the words" | a or b | ASSUMED: a\n- MET: RQX-1\n  why: it is done\n  quote: scripts/lib/a.sh | one')"
assert_eq "[#2648/R2] ...a deeper bullet under a bulleted head is its field's text" \
    "UNMET: RQX-1 | WHY: two gaps: - SPEC-2: no test | QUOTE: a.sh | x" \
    "$(_j $'- UNMET: RQX-1\n  why: two gaps:\n    - SPEC-2: no test\n  quote: a.sh | x')"

# ── Review round 3 ───────────────────────────────────────────────────────────
print_test_section "R2 review 3: a second answer under another mark"
assert_eq "[#2648/R2] a bulleted head after a numbered block that repeats its why: is its own block" \
    $'UNMET: RQX-1 | WHY: a\nUNMET: RQX-2 | WHY: b | QUOTE: x.sh | y' \
    "$(_j $'1. UNMET: RQX-1\n   why: a\n- UNMET: RQX-2\n   why: b\n   quote: x.sh | y')"
assert_eq "[#2648/R2] ...a bulleted UNASKED after a numbered MET with no quote is not swallowed" \
    $'MET: SPEC-1 | WHY: retry_loop does it\nUNASKED: a retry loop | WHY: no requirement asks for it | QUOTE: a.sh | sleep_until_ready' \
    "$(_j $'1. MET: SPEC-1\n   why: retry_loop does it\n- UNASKED: a retry loop\n  why: no requirement asks for it\n  quote: a.sh | sleep_until_ready')"
assert_eq "[#2648/R2] ...a bulleted head after a plain block's quote is its own block" \
    $'UNMET: RQX-1 | WHY: gap | QUOTE: a.sh | x\nMET: RQX-2 | WHY: done | QUOTE: b.sh | y' \
    "$(_j $'UNMET: RQX-1\nwhy: gap\nquote: a.sh | x\n- MET: RQX-2\n  why: done\n  quote: b.sh | y')"

# ── Review round 4 ───────────────────────────────────────────────────────────
print_test_section "R2 review 4: what is not a head"
assert_eq "[#2648/R2] a bulleted line naming UNCLEAR without the question's bar is the why's text" \
    "UNMET: RQX-1 | WHY: the design leaves this open: - UNCLEAR DSG-1 is not answered | QUOTE: the words" \
    "$(_j $'UNMET: RQX-1\nwhy: the design leaves this open:\n- UNCLEAR DSG-1 is not answered\nquote: the words')"
assert_eq "[#2648/R2] the lookahead stops at the next plain head" \
    $'UNMET: RQX-1 | WHY: it misses these: - SPEC-3: has no Then\nUNMET: RQX-2 | WHY: b | QUOTE: c' \
    "$(_j $'UNMET: RQX-1\nwhy: it misses these:\n- SPEC-3: has no Then\nUNMET: RQX-2\nwhy: b\nquote: c')"
assert_eq "[#2648/R4] a check's Decision: unhandled is a unit of its own (ADR-077)" \
    "2" "$(_j $'Steps: ok\nDecision: unhandled' | /usr/bin/grep -c .)"

assert_eq "[#2648/R2] a blank line ends what the lookahead reads" \
    "UNMET: RQX-1 | WHY: two readings - MET: no" \
    "$(_j $'1. UNMET: RQX-1\n   why: two readings\n   - MET: no\n\nwhy: later' | sed -n 1p)"
assert_eq "[#2648/R2] ...and so does the next marked head" \
    $'UNMET: RQX-1 | WHY: a - MET: RQX-3\nUNMET: RQX-2 | WHY: b' \
    "$(_j $'1. UNMET: RQX-1\n   why: a\n- MET: RQX-3\n- UNMET: RQX-2\n  why: b')"
# ── Review round 5 ───────────────────────────────────────────────────────────
print_test_section "R2 review 5: errexit"
# shellcheck disable=SC2154  # _eo is set through the nameref
_ee="$(set -e; zb_reply_join_v _eo $'The design reads well.\nUNMET: RQX-1\nwhy: no test\nquote: a.sh | x'; printf 'ok:%s' "$_eo")"
assert_eq "[#2648/R2] the reader returns 0 under set -e when the reply opens with prose" \
    $'ok:The design reads well.\nUNMET: RQX-1 | WHY: no test | QUOTE: a.sh | x' "$_ee"
assert_eq "[#2648/R2] the lookahead reads past a sub-bullet to the second answer's repeated field" \
    $'UNMET: RQX-1 | WHY: a\nUNMET: RQX-2 - in the empty case | WHY: b | QUOTE: f.sh | x' \
    "$(_j $'1. UNMET: RQX-1\n   why: a\n- UNMET: RQX-2\n- in the empty case\n   why: b\n   quote: f.sh | x')"

# ── Review round 6 ───────────────────────────────────────────────────────────
print_test_section "R2 review 6: the trim"
assert_eq "[#2648/R3] a field whose text is on the next line is read with one space after its label" \
    "UNMET: RQX-1 | WHY: the cap is never checked | QUOTE: a.sh | x" \
    "$(_j $'UNMET: RQX-1\nwhy:\n  the cap is never checked\nquote: a.sh | x')"
assert_eq "[#2648/R3] ...and the empty WHY written before a quote that holds one is empty" \
    "UNMET: RQX-1 | WHY:  | QUOTE: a.sh | WHY: x" "$(_j $'UNMET: RQX-1\nquote: a.sh | WHY: x')"

# ── Review round 7 ───────────────────────────────────────────────────────────
print_test_section "R3 review 7: a quote's own labels"
judge_reply_field_v _fv ' RQX-1 | QUOTE: a.sh | WHY: y | QUOTE: z' WHY
# shellcheck disable=SC2154  # _fv is set through the nameref
assert_eq "[#2648/R3] a WHY inside a quote that holds a second QUOTE is the quote's, not the line's" "" "$_fv"
judge_reply_field_v _fv ' RQX-1 | QUOTE: a.sh | ACCEPTED IF: y | QUOTE: z' "ACCEPTED IF"
assert_eq "[#2648/R3] ...an ACCEPTED IF too" "" "$_fv"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
