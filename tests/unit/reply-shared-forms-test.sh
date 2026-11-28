#!/usr/bin/env bash
# tests/unit/reply-shared-forms-test.sh — the shared reader of model-written text
# reads every form the prompts ask for, and keeps a quote whole (#2648, ADR-072 §3).
#
# Why: the lens check's `1: stands` / `2: stands` lines were joined into one, so
# the commonest answer read as "finding 2 has no line"; a block head written as
# a bullet, a number or a heading lost its why: and quote:; a quote holding
# ` | WHY:` was cut at it; and a design Decision: right after an UNCLEAR line
# was read as part of the question and dropped from the decisions.
#
# R1 [change] numbered answers, one per line, are one unit each — the lens check
#             reads every finding
# R2 [change] a block head as a bullet, a number or a heading reads as the plain
#             head does
# R3 [change] a block's quote is read back exactly as written, whatever labels
#             it holds
# R4 [change] a Decision: line after an UNCLEAR line is its own unit, and the
#             design's decisions keep it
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
_RL_CHECK_PROBLEM="unset"
_rl_check_parse $'1: stands\n2: stands\n3: stands' 3 "$TEST_TEMP_DIR" "" 2>/dev/null
assert_eq "[#2648/R1] the lens check reads every finding of an all-stands answer" "" "$_RL_CHECK_PROBLEM"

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
print_test_section "R4: a Decision after an UNCLEAR line is its own"
_uq='UNCLEAR RQX-1 | "the old file" | the old path, or the moved one | ASSUMED: the moved one'
assert_eq "[#2648/R4] a Decision: line after an UNCLEAR line is its own unit" \
    "$_uq"$'\nDecision: read the moved file, and keep the old path as a fallback.' \
    "$(_j "$_uq"$'\nDecision: read the moved file, and keep the old path as a fallback.')"
assert_eq "[#2648/R4] ...a bold one too" \
    "$_uq"$'\n**Decision:** read the moved file.' "$(_j "$_uq"$'\n**Decision:** read the moved file.')"
assert_eq "[#2648/R4] ...an UNCLEAR line that wraps still takes its own next line" \
    "$_uq"$'\nDecision: read the moved file.' \
    "$(_j "${_uq% | ASSUMED*}"$'\n| ASSUMED: the moved one\nDecision: read the moved file.')"
# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"
_ul=(); zb_unclear_lines_text_v _ul "$_uq"$'\nDecision: read the moved file.'
assert_eq "[#2648/R4] the question's ASSUMED is not given the Decision" "$_uq" "${_ul[0]:-}"
# shellcheck source=../../scripts/lib/acceptance-judge.sh
source "$REPO_ROOT/scripts/lib/acceptance-judge.sh"
_d="$TEST_TEMP_DIR/design.md"
printf '%s\n' '## Decisions' '' "$_uq" 'Decision: read the moved file.' '' 'Other prose.' > "$_d"
_p=""; design_decisions_prose_v _p "$_d" 0
assert_contains "[#2648/R4] the design's decisions keep a Decision after an UNCLEAR" "$_p" "Decision: read the moved file."
assert_contains "[#2648/R4] ...and the prose after it" "$_p" "Other prose."
case "$_p" in *UNCLEAR*) assert_fail "[#2648/R4] ...and still leave the UNCLEAR out" "it has the UNCLEAR line" ;;
              *) assert_pass "[#2648/R4] ...and still leave the UNCLEAR out" ;; esac
printf '%s\n' '## Decisions' '' "$_uq" '**Decision:** read the moved file.' > "$_d"
design_decisions_prose_v _p "$_d" 0
assert_contains "[#2648/R4] ...a bold Decision too" "$_p" "**Decision:** read the moved file."

# ── Review round 1 ───────────────────────────────────────────────────────────
print_test_section "R2/R4 review: a bullet inside a block, and a question's own lines"
assert_eq "[#2648/R2] a bullet under an open why: is the why's text, not a new block" \
    "UNMET: RQX-1 | WHY: two gaps: - SPEC-2: no test - the empty case | QUOTE: a.sh | x" \
    "$(_j $'UNMET: RQX-1\nwhy: two gaps:\n- SPEC-2: no test\n- the empty case\nquote: a.sh | x')"
assert_eq "[#2648/R2] ...a bullet in a head that wraps is the head's text" \
    "UNMET: SPEC-3 is not met because - SEE: the loop | WHY: no test | QUOTE: f.sh | l" \
    "$(_j $'UNMET: SPEC-3 is not met because\n- SEE: the loop\nwhy: no test\nquote: f.sh | l')"
_ul=(); zb_unclear_lines_text_v _ul "- $_uq"$'\nDecision: read the moved file.'
assert_eq "[#2648/R4] a bulleted question's ASSUMED is not given the Decision" "$_uq" "${_ul[0]:-}"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "the words" | reading a or reading b\nDecision: go with reading a for now\nASSUMED: reading a'
assert_contains "[#2648/R4] a Decision before the question's ASSUMED leaves the question its ASSUMED" \
    "${_ul[0]:-}" "| ASSUMED: reading a"
printf '%s\n' '## Decisions' '' 'UNCLEAR RQ-1 | "the words" | reading a or reading b' 'Decision: go with reading a for now' 'ASSUMED: reading a' '' 'Other prose.' > "$_d"
design_decisions_prose_v _p "$_d" 0
case "$_p" in *ASSUMED*) assert_fail "[#2648/R4] ...and the decisions are not given the question's ASSUMED" "it has: $_p" ;;
              *) assert_pass "[#2648/R4] ...and the decisions are not given the question's ASSUMED" ;; esac
assert_contains "[#2648/R4] ...a Decision before the ASSUMED is the question's own words (R4 read narrowly: J6)" \
    "${_ul[0]:-}" "reading b Decision: go with reading a for now"

# ── Review round 2 ───────────────────────────────────────────────────────────
print_test_section "R2/R4 review 2: a list of formatted heads, and where a question ends"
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
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | a or b\nASSUMED: a\nDecision: go a'
assert_eq "[#2648/R4] a Decision after an ASSUMED on its own line is not the assumption" \
    'UNCLEAR RQ-1 | "w" | a or b | ASSUMED: a' "${_ul[0]:-}"
printf '%s\n' '## Decisions' '' 'UNCLEAR RQ-1 | "w" | a or b' 'ASSUMED: a' 'Decision: go a' > "$_d"
design_decisions_prose_v _p "$_d" 0
assert_contains "[#2648/R4] ...and the decisions keep it" "$_p" "Decision: go a"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "the words" | reading a (assumed: by the old code) or reading b\nDecision: go with reading a for now\nASSUMED: reading a'
assert_contains "[#2648/R4] an 'assumed:' inside the readings is not the question's ASSUMED" \
    "${_ul[0]:-}" "| ASSUMED: reading a"
printf '%s\n' '## Decisions' '' 'UNCLEAR RQ-1 | "the words" | reading a (assumed: by the old code) or reading b' 'Decision: go with reading a for now' 'ASSUMED: reading a' > "$_d"
design_decisions_prose_v _p "$_d" 0
case "$_p" in *"ASSUMED: reading a"*) assert_fail "[#2648/R4] ...nor do the decisions take its ASSUMED" "it has: $_p" ;;
              *) assert_pass "[#2648/R4] ...nor do the decisions take its ASSUMED" ;; esac
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR: RQ-1 | the old file? | the moved one\nDecision: read the moved file.'
assert_eq "[#2648/R4] the old question form holds its assumption: a Decision after it is its own" \
    "UNCLEAR: RQ-1 | the old file? | the moved one" "${_ul[0]:-}"
printf '%s\n' '## Decisions' '' 'UNCLEAR: RQ-1 | the old file? | the moved one' 'Decision: read the moved file.' > "$_d"
design_decisions_prose_v _p "$_d" 0
assert_contains "[#2648/R4] ...and the decisions keep it" "$_p" "Decision: read the moved file."
for _mark in "+ " "1. " "2) "; do
    _ul=(); zb_unclear_lines_text_v _ul "${_mark}$_uq"$'\nDecision: read the moved file.'
    assert_eq "[#2648/R4] a question written '${_mark}UNCLEAR' keeps its ASSUMED" "$_uq" "${_ul[0]:-}"
done
printf '%s\n' '## Decisions' '' "- $_uq" 'Decision: read the moved file.' > "$_d"
design_decisions_prose_v _p "$_d" 0
case "$_p" in *UNCLEAR*) assert_fail "[#2648/R4] a bulleted question is not a decision" "it has: $_p" ;;
              *) assert_pass "[#2648/R4] a bulleted question is not a decision" ;; esac
assert_contains "[#2648/R4] ...and the Decision after it is" "$_p" "Decision: read the moved file."

# ── Review round 3 ───────────────────────────────────────────────────────────
print_test_section "R2/R4 review 3: a second answer under another mark, and one ASSUMED rule"
assert_eq "[#2648/R2] a bulleted head after a numbered block that repeats its why: is its own block" \
    $'UNMET: RQX-1 | WHY: a\nUNMET: RQX-2 | WHY: b | QUOTE: x.sh | y' \
    "$(_j $'1. UNMET: RQX-1\n   why: a\n- UNMET: RQX-2\n   why: b\n   quote: x.sh | y')"
assert_eq "[#2648/R2] ...a bulleted UNASKED after a numbered MET with no quote is not swallowed" \
    $'MET: SPEC-1 | WHY: retry_loop does it\nUNASKED: a retry loop | WHY: no requirement asks for it | QUOTE: a.sh | sleep_until_ready' \
    "$(_j $'1. MET: SPEC-1\n   why: retry_loop does it\n- UNASKED: a retry loop\n  why: no requirement asks for it\n  quote: a.sh | sleep_until_ready')"
assert_eq "[#2648/R2] ...answers to two questions under different marks are two answers" \
    $'UNCLEAR DSG-1: not needed | WHY: the requirement is gone\nUNCLEAR DSG-2: answered | WHY: the issue says so | QUOTE: the issue now says new' \
    "$(_j $'- UNCLEAR DSG-1: not needed\n  why: the requirement is gone\n1. UNCLEAR DSG-2: answered\n   why: the issue says so\n   quote: the issue now says new')"
assert_eq "[#2648/R2] ...a bulleted head after a plain block's quote is its own block" \
    $'UNMET: RQX-1 | WHY: gap | QUOTE: a.sh | x\nMET: RQX-2 | WHY: done | QUOTE: b.sh | y' \
    "$(_j $'UNMET: RQX-1\nwhy: gap\nquote: a.sh | x\n- MET: RQX-2\n  why: done\n  quote: b.sh | y')"
assert_eq "[#2648/R2] ...a bullet inside a question's why is the why's text" \
    "UNCLEAR RQ-1: open | WHY: two readings: - MET: no | QUOTE: q.sh | z" \
    "$(_j $'UNCLEAR RQ-1: open\nwhy: two readings:\n- MET: no\nquote: q.sh | z')"
_ul=(); zb_unclear_lines_text_v _ul $'UNMET: d\nwhy: e\n- sub\n1. UNCLEAR: q | w | x\nDecision: y'
assert_eq "[#2648/R4] a numbered question inside a why is a question of its own" "UNCLEAR: q | w | x" "${_ul[0]:-}"
_dp() { printf '%s\n' "$@" > "$_d"; design_decisions_prose_v _p "$_d" 0; }
_lack() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_dp '## Decisions' '' '**UNCLEAR RQ-1 | "w" | a or b | ASSUMED: a**' 'Decision: go a'
_lack "[#2648/R4] a bold question is not a decision" "$_p" "UNCLEAR"
assert_contains "[#2648/R4] ...and the Decision after it is" "$_p" "Decision: go a"
_dp '## Decisions' '' '- **UNCLEAR** Q1 | "w" | a or b | ASSUMED: a' 'Decision: go'
_lack "[#2648/R4] ...a bulleted, bold-marked question too" "$_p" "UNCLEAR"
_dp '## Decisions' '- UNCLEAR DSG-1 | "the reader" | old or new | ASSUMED: the new one' '- The new reader lives in reply-units.sh.' '- Decision: the old reader is removed.'
assert_contains "[#2648/R4] a list item after a bulleted question is a decision" "$_p" "- The new reader lives in reply-units.sh."
assert_contains "[#2648/R4] ...and so is the Decision item" "$_p" "Decision: the old reader is removed."
_dp '## Decisions' '1. UNCLEAR DSG-1 | "r" | old or new | ASSUMED: the new one' '2. Decision: the old reader is removed.'
assert_contains "[#2648/R4] ...a numbered Decision after a numbered question is kept" "$_p" "Decision: the old reader is removed."
_dp '## Decisions' '' 'WIRING:' '- scripts/lib/a.sh' '- scripts/lib/b.sh' '' 'Other prose.'
_lack "[#2648/R4] a list under WIRING: is still not a decision" "$_p" "scripts/lib/a.sh"
_w=$'UNCLEAR DSG-1 | "the reader" | it could be the old one or the new one, both are\npossible | ASSUMED: the new one\nDecision: keep the new reader in reply-units.sh'
_ul=(); zb_unclear_lines_text_v _ul "$_w"
_lack "[#2648/R4] a wrapped question's ASSUMED holds it: the Decision is not its text" "${_ul[0]:-}" "Decision"
_dp '## Decisions' '' "${_w%%$'\n'*}" "$(sed -n 2p <<< "$_w")" "${_w##*$'\n'}"
assert_contains "[#2648/R4] ...and the decisions keep it, as the join does" "$_p" "Decision: keep the new reader in reply-units.sh"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR: DSG-1 | which reader is meant\n| the new one\nDecision: keep it.'
_lack "[#2648/R4] a wrapped old-form question holds its assumption" "${_ul[0]:-}" "Decision"
_dp '## Decisions' '' 'UNCLEAR: DSG-1 | which reader is meant' '| the new one' 'Decision: keep it.'
assert_contains "[#2648/R4] ...and the decisions keep its Decision" "$_p" "Decision: keep it."
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | a or b\n| ASSUMED: a\nDecision: go a'
assert_eq "[#2648/R4] an ASSUMED on its own line after a bar is the question's" 'UNCLEAR RQ-1 | "w" | a or b | ASSUMED: a' "${_ul[0]:-}"
_dp '## Decisions' '' 'UNCLEAR RQ-1 | "w" | a or b' '| ASSUMED: a' 'Decision: go a'
assert_contains "[#2648/R4] ...and the decisions keep the Decision after it" "$_p" "Decision: go a"
_q=$'UNCLEAR RQ-1 | "the words" | reading a, the one the code assumed: the old path, or reading b\nDecision: go with reading a for now\nASSUMED: reading a'
_ul=(); zb_unclear_lines_text_v _ul "$_q"
assert_contains "[#2648/R4] 'assumed:' after a space in the readings is not the label" "${_ul[0]:-}" "| ASSUMED: reading a"
_dp '## Decisions' '' "${_q%%$'\n'*}" 'Decision: go with reading a for now' 'ASSUMED: reading a'
_lack "[#2648/R4] ...and the decisions do not take the ASSUMED" "$_p" "ASSUMED: reading a"
_dp '## Decisions' '' 'UNCLEAR RQ-1 | "the words" | reading a or' '(assumed: by the old code) or reading b' 'Decision: go with a' 'ASSUMED: reading a'
_lack "[#2648/R4] ...nor after a wrapped '(assumed:'" "$_p" "ASSUMED: reading a"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | a, or UNCLEAR: x | y | z\nDecision: go a\nASSUMED: a'
assert_contains "[#2648/R4] a one-form question whose readings hold 'UNCLEAR: x | y' is not the old form" "${_ul[0]:-}" "| ASSUMED: a"
assert_eq "[#2648/R4] the decisions read a question's ASSUMED as the join does" \
    "$ZB_RU_ASSUMED|$ZB_RU_OLD_QUESTION" "$_DDP_ASSUMED|$_DDP_OLDQ"

# ── Review round 4 ───────────────────────────────────────────────────────────
print_test_section "R2/R4 review 4: what is not a head, and the ASSUMED label in capitals"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
_ab=$'```acceptance\nDSGN-1[unit]: the refusal says why covers: RQX-1\n  Given: a design with two requirements\n  When: the coverage check runs\n  Then: the answer names each one:\n  - RQX-2: covered\n  - RQX-3: uncovered\nWIRING: plugins/agent/design/lib/coverage.sh\n```'
_au=(); acceptance_units_v _au "$_ab"
_aus="$(printf '%s\n' "${_au[@]}")"
_lack "[#2648/R2] a bullet under an acceptance part is the part's words, not a SPEC" "$_aus" $'S\x1fRQX-2'
assert_contains "[#2648/R2] ...and the part keeps it" "$_aus" "- RQX-2: covered"
assert_eq "[#2648/R2] a bulleted line naming UNCLEAR without the question's bar is the why's text" \
    "UNMET: RQX-1 | WHY: the design leaves this open: - UNCLEAR DSG-1 is not answered | QUOTE: the words" \
    "$(_j $'UNMET: RQX-1\nwhy: the design leaves this open:\n- UNCLEAR DSG-1 is not answered\nquote: the words')"
assert_eq "[#2648/R2] the lookahead stops at the next plain head" \
    $'UNMET: RQX-1 | WHY: it misses these: - SPEC-3: has no Then\nUNMET: RQX-2 | WHY: b | QUOTE: c' \
    "$(_j $'UNMET: RQX-1\nwhy: it misses these:\n- SPEC-3: has no Then\nUNMET: RQX-2\nwhy: b\nquote: c')"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQX-1 | "the old file" | the old path, or the moved one. ASSUMED: the moved one\nDecision: read the moved file.'
assert_eq "[#2648/R4] an ASSUMED in capitals after a space is the label: the Decision is its own" \
    'UNCLEAR RQX-1 | "the old file" | the old path, or the moved one. ASSUMED: the moved one' "${_ul[0]:-}"
_dp '## Decisions' '' 'UNCLEAR RQX-1 | "the old file" | the old path, or the moved one. ASSUMED: the moved one' 'Decision: read the moved file.'
assert_contains "[#2648/R4] ...and the decisions keep it" "$_p" "Decision: read the moved file."
assert_eq "[#2648/R4] a check's Decision: unhandled is a unit of its own (ADR-060)" \
    "2" "$(_j $'Steps: ok\nDecision: unhandled' | /usr/bin/grep -c .)"

_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | a or b | Assumed: a\nDecision: go a'
assert_eq "[#2648/R4] a mixed-case Assumed: after the bar is the label" 'UNCLEAR RQ-1 | "w" | a or b | Assumed: a' "${_ul[0]:-}"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | a or b | ASSUMED: a\nASSUMED: z'
assert_eq "[#2648/R4] a question that holds its ASSUMED does not take a second one" 'UNCLEAR RQ-1 | "w" | a or b | ASSUMED: a' "${_ul[0]:-}"
_dp '## Decisions' '' 'UNCLEAR A | "w" | a or b | ASSUMED: a' 'Decision: go a' 'UNCLEAR B | "w" | c or d' 'Decision: x'
_lack "[#2648/R4] one question's ASSUMED does not carry over to the next" "$_p" "Decision: x"
_dp '## Decisions' '- UNCLEAR DSG-1 | "r" | old or new' '- ASSUMED: new' '- Decision: y'
_lack "[#2648/R4] a list-marked question's ASSUMED item is the question's" "$_p" "ASSUMED: new"
assert_contains "[#2648/R4] ...and the Decision item after it is a decision" "$_p" "Decision: y"
assert_eq "[#2648/R2] a blank line ends what the lookahead reads" \
    "UNMET: RQX-1 | WHY: two readings - MET: no" \
    "$(_j $'1. UNMET: RQX-1\n   why: two readings\n   - MET: no\n\nwhy: later' | sed -n 1p)"
assert_eq "[#2648/R2] ...and so does the next marked head" \
    $'UNMET: RQX-1 | WHY: a - MET: RQX-3\nUNMET: RQX-2 | WHY: b' \
    "$(_j $'1. UNMET: RQX-1\n   why: a\n- MET: RQX-3\n- UNMET: RQX-2\n  why: b')"
# ── Review round 5 ───────────────────────────────────────────────────────────
print_test_section "R2/R4 review 5: errexit, the label's marks and case, and answers to questions"
# shellcheck disable=SC2154  # _eo is set through the nameref
_ee="$(set -e; zb_reply_join_v _eo $'The design reads well.\nUNMET: RQX-1\nwhy: no test\nquote: a.sh | x'; printf 'ok:%s' "$_eo")"
assert_eq "[#2648/R2] the reader returns 0 under set -e when the reply opens with prose" \
    $'ok:The design reads well.\nUNMET: RQX-1 | WHY: no test | QUOTE: a.sh | x' "$_ee"
assert_eq "[#2648/R2] the lookahead reads past a sub-bullet to the second answer's repeated field" \
    $'UNMET: RQX-1 | WHY: a\nUNMET: RQX-2 - in the empty case | WHY: b | QUOTE: f.sh | x' \
    "$(_j $'1. UNMET: RQX-1\n   why: a\n- UNMET: RQX-2\n- in the empty case\n   why: b\n   quote: f.sh | x')"
assert_eq "[#2648/R2] bulleted answers to questions, with no bar, are units of their own" \
    $'UNMET: A-1 | WHY: the cap is never checked\n- UNCLEAR D1: open\n- UNCLEAR D2: stands' \
    "$(_j $'UNMET: A-1\nwhy: the cap is never checked\n- UNCLEAR D1: open\n- UNCLEAR D2: stands')"
for _form in '— **ASSUMED:** the new one' '. Assumed: the new one'; do
    _qq="UNCLEAR DSG-1 | \"the reader\" | old or new $_form"
    _ul=(); zb_unclear_lines_text_v _ul "$_qq"$'\nDecision: keep it'
    assert_eq "[#2648/R4] '$_form' after a space is the label: the Decision is its own" "$_qq" "${_ul[0]:-}"
    _dp '## Decisions' '' "$_qq" 'Decision: keep it'
    assert_contains "[#2648/R4] ...and the decisions agree" "$_p" "Decision: keep it"
done
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | reading a or reading b\nAssumed: reading a\nDecision: go with a'
_lack "[#2648/R4] an own-line Assumed: in mixed case holds the question: the Decision is not its text" "${_ul[0]:-}" "Decision"
_dp '## Decisions' '' 'UNCLEAR RQ-1 | "w" | reading a or reading b' 'Assumed: reading a' 'Decision: go with a'
assert_contains "[#2648/R4] ...and the decisions agree" "$_p" "Decision: go with a"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | reading a or reading b\nassumed: reading a\nDecision: go with a'
_lack "[#2648/R4] an own-line lower-case assumed: at the line's start holds it too" "${_ul[0]:-}" "Decision"
_dp '## Decisions' '' 'UNCLEAR RQ-1 | "w" | reading a or' 'reading b, which the code assumed: the old path' 'Decision: go with a' 'ASSUMED: reading a'
_lack "[#2648/R4] a lower-case 'assumed:' after a space on a wrapped line is the readings' word" "$_p" "Decision: go with a"

# ── Review round 6 ───────────────────────────────────────────────────────────
print_test_section "R2/R4 review 6: where one question ends, the trim, and marked ASSUMED lines"
assert_contains "[#2648/R4] an own-line ASSUMED holds only its own question, not the next one" \
    "$(_j $'UNCLEAR RQ-1 | "w" | a or b\nassumed: a\nDecision: go with a\nUNCLEAR RQ-2 | "v" | c or d\nDecision: is it c or d\nASSUMED: c')" \
    'UNCLEAR RQ-2 | "v" | c or d Decision: is it c or d'
assert_contains "[#2648/R4] ...nor a question that follows it straight away" \
    "$(_j $'UNCLEAR RQ-1 | "w" | a or b | ASSUMED: a\nUNCLEAR RQ-2 | "v" | c or d\nDecision: is it c or d\nASSUMED: c')" \
    'UNCLEAR RQ-2 | "v" | c or d Decision: is it c or d'
assert_eq "[#2648/R3] a field whose text is on the next line is read with one space after its label" \
    "UNMET: RQX-1 | WHY: the cap is never checked | QUOTE: a.sh | x" \
    "$(_j $'UNMET: RQX-1\nwhy:\n  the cap is never checked\nquote: a.sh | x')"
assert_eq "[#2648/R3] ...and the empty WHY written before a quote that holds one is empty" \
    "UNMET: RQX-1 | WHY:  | QUOTE: a.sh | WHY: x" "$(_j $'UNMET: RQX-1\nquote: a.sh | WHY: x')"
_qq='UNCLEAR DSG-1 | "the reader" | old or new | ASSUMED: the new one'
_ul=(); zb_unclear_lines_text_v _ul "$_qq"$'\nDecision: keep the new reader\nWhy: the issue names it'
assert_eq "[#2648/R4] a Decision with a Why: under it after a question is not the question's" "$_qq" "${_ul[0]:-}"
_dp '## Decisions' '' "$_qq" 'Decision: keep the new reader' 'Why: the issue names it'
assert_contains "[#2648/R4] ...and the decisions keep it" "$_p" "Decision: keep the new reader"
for _mark in "+ " "1. "; do
    _ul=(); zb_unclear_lines_text_v _ul "${_mark}UNCLEAR DSG-1 | \"the reader\" | old or new"$'\n'"${_mark}ASSUMED: the new one"$'\nDecision: keep it'
    _lack "[#2648/R4] an own-line '${_mark}ASSUMED:' holds its question" "${_ul[0]:-}" "Decision"
done
assert_eq "[#2648/R2] an answer to a question with a space before its colon is its own unit" \
    $'UNMET: A-1 | WHY: the cap is never checked\n- UNCLEAR D1 : open' \
    "$(_j $'UNMET: A-1\nwhy: the cap is never checked\n- UNCLEAR D1 : open')"

# ── Review round 7 ───────────────────────────────────────────────────────────
print_test_section "R3/R4 review 7: a quote's own labels, own-line ASSUMED blocks, old-form state"
judge_reply_field_v _fv ' RQX-1 | QUOTE: a.sh | WHY: y | QUOTE: z' WHY
# shellcheck disable=SC2154  # _fv is set through the nameref
assert_eq "[#2648/R3] a WHY inside a quote that holds a second QUOTE is the quote's, not the line's" "" "$_fv"
judge_reply_field_v _fv ' RQX-1 | QUOTE: a.sh | ACCEPTED IF: y | QUOTE: z' "ACCEPTED IF"
assert_eq "[#2648/R3] ...an ACCEPTED IF too" "" "$_fv"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR DSG-1 | "the reader" | old or new\nASSUMED: the new one\nDecision: keep the new reader\nWhy: the issue names it'
_lack "[#2648/R4] after an own-line ASSUMED, a Decision with a Why: is not the question's" "${_ul[0]:-}" "Decision"
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | reading a or reading b\nassumed: reading a\nDecision: go with a\nwhy: the issue says so'
_lack "[#2648/R4] ...nor after a lower-case own-line assumed:" "${_ul[0]:-}" "Decision"
for _mark in "+ " "1. "; do
    _ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR RQ-1 | "w" | r1 or r2\n'"${_mark}"$'assumed: r1\nDecision: we do d'
    _lack "[#2648/R4] an own-line '${_mark}assumed:' holds its question" "${_ul[0]:-}" "Decision"
done
_ul=(); zb_unclear_lines_text_v _ul $'UNCLEAR: which reader | old or new | the new one\nDecision: keep the new reader\nWhy: the issue names it'
_lack "[#2648/R4] after an old-form question, a Decision with a Why: is not the question's" "${_ul[0]:-}" "Decision"
assert_contains "[#2648/R4] an old-form question's bars are its own: the next old-form one starts at none" \
    "$(_j $'UNCLEAR: a | b | c\nUNCLEAR: which one\nDecision: is it d\nor e')" 'UNCLEAR: which one Decision: is it d or e'
assert_contains "[#2648/R4] ...and a new-form question after an old-form one is not the old form" \
    "$(_j $'UNCLEAR: a | b | c\nUNCLEAR RQ-2 | "v" | c or d\nDecision: is it c or d\nASSUMED: c')" 'UNCLEAR RQ-2 | "v" | c or d Decision: is it c or d'
assert_contains "[#2648/R4] an old-form question with one bar so far does not hold its assumption" \
    "$(_j $'UNCLEAR: which reader | old or\nDecision: is it old\nor new | ASSUMED: new')" 'old or Decision: is it old'
_dp '## Decisions' '' 'UNCLEAR: which reader | old or' 'new' 'Decision: is it old' 'or new | the new one'
_lack "[#2648/R4] ...and the decisions agree" "$_p" "Decision: is it old"

# ── Review round 8 ───────────────────────────────────────────────────────────
print_test_section "R4 review 8: the decisions reader's wrapped old form, list-marked and marked ASSUMED lines"
_dp '## Decisions' '' 'UNCLEAR: which reader' '| old or new | the new one' 'Decision: keep the new reader'
assert_contains "[#2648/R4] a wrapped old-form line with both bars holds the question: the Decision is a decision" "$_p" "Decision: keep the new reader"
_dp '## Decisions' '' 'UNCLEAR: which reader' '| old or new' 'Decision: is it old' 'or new | the new one'
_lack "[#2648/R4] ...one bar on a wrapped line is one, not two" "$_p" "Decision: is it old"
_dp '## Decisions' '' 'UNCLEAR: a | b | c' 'UNCLEAR: which one' 'still open' 'Decision: is it d'
_lack "[#2648/R4] ...and the next old-form question starts its count at none" "$_p" "Decision: is it d"
for _mark in "+ " "1. "; do
    _lack "[#2648/R4] after an own-line '${_mark}assumed:', the join keeps the Decision its own line" \
        "$(_j $'UNCLEAR RQ-1 | "w" | r1 or r2\n'"${_mark}"$'assumed: r1\nDecision: we do d')" "r1 Decision"
done
for _al in '__ASSUMED__: kept' '### ASSUMED: kept'; do
    _lack "[#2648/R4] after an own-line '${_al%%:*}:', a Decision with a why: is its own line" \
        "$(_j $'UNCLEAR Q1 | "keep the cache" | kept or dropped\n'"$_al"$'\nDecision: we drop the cache\nwhy: the issue says\nquote: f.sh | the cache goes')" \
        "kept Decision"
done

# ── Review round 9 ───────────────────────────────────────────────────────────
print_test_section "R4 review 9: heading marks on a question and its ASSUMED"
for _form in $'### UNCLEAR Q1 | "keep the cache" | kept or dropped\nASSUMED: kept' \
             $'UNCLEAR Q1 | "keep the cache" | kept or dropped\n#ASSUMED: kept' \
             $'UNCLEAR Q1 | "keep the cache" | kept or dropped\n### assumed: kept'; do
    _ul=(); zb_unclear_lines_text_v _ul "$_form"$'\nDecision: we drop the cache'
    _lack "[#2648/R4] '${_form//$'\n'/ ⏎ }': the Decision is not the question's" "${_ul[0]:-}" "Decision"
done

for _skipped in 'REMOVED: scripts/lib/old.sh' 'WIRING: scripts/lib/a.sh'; do
    printf '%s\n' '## Decisions' '' "$_skipped" 'Decision: keep the shim for one release.' > "$_d"
    design_decisions_prose_v _p "$_d" 0
    assert_contains "[#2648/R4] a Decision after '${_skipped%%:*}:' is a decision" "$_p" "Decision: keep the shim for one release."
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
