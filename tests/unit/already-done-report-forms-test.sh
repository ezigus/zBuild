#!/usr/bin/env bash
# tests/unit/already-done-report-forms-test.sh — the forms test-author's
# already-done report is written in, and which of them are read, said or prose
# (#2649 R4, ADR-072 §3). Split from shared-readers-test.sh to keep each file
# under 500 lines; the earlier R4 cases stay there.
#
# A report is verified only in the form <id>[status]: already_done with a quote
# of the old code; a line that names an id right before the word, or quotes
# code, and cannot be read is said; any other mention is prose.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

setup_test_env "already-done-report-forms"
_l() { grep "^$1|" "$TEST_TEMP_DIR/$2" | sed -n 1p | cut -d'|' -f2-; }
D="$TEST_TEMP_DIR/design.md"; BASE="$TEST_TEMP_DIR/base"; mkdir -p "$BASE"
printf 'old line\n' > "$BASE/a.sh"
printf '%s\n' '# Design' '' '```acceptance' 'DSX-1[code]: the reader reads it' '  Given: a reply' '  When: it is read' '  Then: it is whole' 'WIRING: none' '```' > "$D"

# ── Review round 6 ───────────────────────────────────────────────────────────
print_test_section "review 6: a no or not elsewhere in a report never drops it"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _f=$'\nwhy: the old code does it\nquote: a.sh | old line' _F=$'\nWHY: the old code does it\nQUOTE: a.sh | old line'
    for _r in "no change needed: DSX-1 is already_done$_f" "DSX-1 needs no new code; it is already_done$_f" \
              'DSX-1 is not new: already_done | why: x | quote: a.sh | old line' \
              'DSX-1 (no new code needed) is already_done | WHY: x | QUOTE: a.sh | old line' \
              'No new test — DSX-1 is already_done | WHY: the old code does it | QUOTE: a.sh | old line' \
              "I did not write a test for DSX-1 because it is already_done.$_F" \
              "Nothing to add — DSX-1 is already_done$_F" "DSX-1 is already_done, and DSX-2 is not already_done$_f" \
              'SPEC DSX-1 needs no new code: it is already_done | WHY: the old code does it | QUOTE: a.sh | old line' \
              $'No test: SPEC DSX-1 is already_done\nWHY: x' $'SPEC DSX-1 is already_done\n**Why**: x\n**Quote**: a.sh | old line' \
              $'SPEC DSX-1 is already_done\n- **Why**: x'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "K1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r:0:24}"
    done
) > "$TEST_TEMP_DIR/k.out" 2>/dev/null
assert_eq "[#2649/R4] a report with a no, not or nothing elsewhere in it is said, never dropped" "12" "$(grep -cE '^K1\|\|1\|' "$TEST_TEMP_DIR/k.out")"

# ── Review round 7 ───────────────────────────────────────────────────────────
print_test_section "review 7: a report is an id right before the word, or quoted code; any other mention is prose"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in $'No SPEC is already_done.\nWhy: each needs new code.' $'No SPEC here is already_done; every one needs a test.\nWhy: the reader is new.' \
              $'Not one SPEC is already_done.\nWhy: all are new.' $'There is no already_done SPEC.\nWhy: all are new.' \
              $'DSX-1 isn\'t already_done.\nWhy: the reader is new.' $'Neither SPEC is already_done.\nWhy: both need new code.' \
              $'DSX-1 is not `already_done`.\nWHY: x' $'None is `already_done`.\nWHY: x' $'None were already_done.\nWHY: x' \
              'DSX-1 is not `already_done` | why: it needs new code' $'DSX-1 is not **already_done**\nWHY: new' \
              $'I first thought it was already_done, but it is not; I wrote its test.\nWhy: it is new.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "L1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r:0:24}"
    done
    for _r in 'Nothing more needed — DSX-1 is already_done | WHY: it does it' 'None needed, DSX-1 is already_done | WHY: x' \
              'None of them need a test — DSX-1 is already_done | WHY: the old code does it' \
              $'Nothing to add — DSX-1 is already_done\nwhy: the old code does it' \
              'None needed new code, DSX-1 is already_done | WHY: the old code does it' \
              'Nothing to add. DSX-1 already_done' 'Done. DSX-1 already_done' 'Checked: DSX-1 already_done' 'I think DSX-1 is already_done'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "L2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r:0:24}"
    done
) > "$TEST_TEMP_DIR/l.out" 2>/dev/null
assert_eq "[#2649/R4] a denial in any words, with a Why: and no quoted code, is no report" "12" "$(grep -cE '^L1\|\|0\|' "$TEST_TEMP_DIR/l.out")"
assert_eq "[#2649/R4] a line with an id right before the word is said, whatever comes before it" "9" "$(grep -cE '^L2\|\|1\|' "$TEST_TEMP_DIR/l.out")"

# ── Review round 8 ───────────────────────────────────────────────────────────
print_test_section "review 8: a QUOTE: label after a blank or a fence, more joining words, ids that are not words"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in $'The reader is already_done.\n\nQUOTE: a.sh | old line' $'The reader is already_done.\nWhy: it reads it\n\nQuote: a.sh | old line' \
              $'The reader is already_done.\n```\nQUOTE: a.sh | old line\n```' 'DSX-1 was already_done | WHY: x' \
              'DSX-1 and DSX-2 are already_done' 'DSX-1, already_done' 'DSX-1 (code) already_done' 'DSX-1 → already_done' \
              $'Report: already_done for DSX-1\nwhy: x\nquote: a.sh | old line' $'The reader is already_done.\nQUOTE: a.sh | old line' \
              '**DSX-1** is already_done' '`DSX-1` is already_done | WHY: x' 'DSX-1 IS already_done'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "M1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in $'No SPEC is already_done.\n- **Why:** there is no old line to quote' $'No SPEC is already_done.\n- WHY: nothing to quote' \
              'I wrote tests for all of them; found 0 already_done.' 'Step 1 is already_done.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "M2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
) > "$TEST_TEMP_DIR/m.out" 2>/dev/null
assert_eq "[#2649/R4] a QUOTE: under prose (after a blank or a fence too), an id marked or joined by was, are, IS, a comma, an arrow or (…), a quoted non-SPEC head: said" \
    "13" "$(grep -cE '^M1\|\|1\|' "$TEST_TEMP_DIR/m.out")"
assert_eq "[#2649/R4] the word quote in a WHY:, a count or a Step 1 is no id and no quote: prose" "4" "$(grep -cE '^M2\|\|0\|' "$TEST_TEMP_DIR/m.out")"

# ── Review round 9 ───────────────────────────────────────────────────────────
print_test_section "review 9: a head denying the word is never verified; a quote is a file and a line; two joiners; any locale"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _q=$'\nQUOTE: a.sh | old line'
    for _r in "DSX-1: already_done? No, it needs new code; I wrote its test.$_q" "DSX-1: already_done-ish, not really$_q" \
              "DSX-1: already_done (no — see the test I wrote)$_q"; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "N1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in $'No SPEC is already_done.\n- **Quote:** none — every SPEC needs new code' $'No SPEC is already_done.\n\nWhy: none needs it\n\nQUOTE: none' \
              'Nothing is already_done | why: all new | quote: none' 'Report: already_done for none' 'Summary: already_done items are listed below'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "N2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in 'DSX-1: is already_done' 'DSX-1 (code) is already_done' 'DSX-1 => already_done' "DSX-1's already_done" 'DSX-1 -> already_done' \
              'DSX-1 and DSX-2 were already_done' 'DSX1 is already_done' $'The reader is already_done.\n  ```\n  QUOTE: a.sh | old line\n  ```' \
              $'The reader is already_done.\n1. QUOTE: a.sh | old line' $'Report: already_done for DSX-1\nWHY: x\nQUOTE: a.sh | old line' \
              $'I first thought DSX-1 was already_done, but it is not; I wrote its test.\nWhy: it is new.'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "N3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    _ta_already_done "$D" 'DSX-9: already_done | WHY: x | QUOTE: a.sh | old line' "$BASE"; echo "N4|${_TA_DONE_FINDINGS[*]:-}"
    for _r in 'DSX-1 → already_done' 'DSX-1 — already_done' 'DSX-1 – already_done'; do
        LC_ALL=C _ta_already_done "$D" "$_r" "$BASE"; echo "N5|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|$_r"
    done
) > "$TEST_TEMP_DIR/n.out" 2>/dev/null
assert_eq "[#2649/R4] a head that denies the word after it, quoting old code, is never verified: it is said" "3" "$(grep -cE '^N1\|\|1\|' "$TEST_TEMP_DIR/n.out")"
assert_eq "[#2649/R4] a Quote: of no file and line, or a head that is no SPEC and quotes nothing: prose" "5" "$(grep -cE '^N2\|\|0\|' "$TEST_TEMP_DIR/n.out")"
assert_eq "[#2649/R4] two joiners, => and 's, ->, were, no hyphen, an indented fence, a numbered QUOTE:, uppercase fields under a non-SPEC head, an id right before a denied word: said" \
    "11" "$(grep -cE '^N3\|\|1\|' "$TEST_TEMP_DIR/n.out")"
assert_contains "[#2649/R4] a report for an id that is no SPEC says so" "$(_l N4 n.out)" "DSX-9 is no SPEC"
assert_eq "[#2649/R4] a dash or an arrow joins an id to the word in any locale" "3" "$(grep -cE '^N5\|\|1\|' "$TEST_TEMP_DIR/n.out")"

# ── Review round 10 ──────────────────────────────────────────────────────────
print_test_section "review 10: a tag is a status word; is: joins; a table row; a quote's bar has words after it"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _f=$'\nwhy: x\nquote: a.sh | old line'
    for _r in "DSX-1[not done — I wrote its test]: already_done$_f" "**DSX-1** [withdrawn]: already_done$_f" \
              'DSX-1 is: already_done' 'DSX-1 (code) is: already_done' 'DSX-1 was: already_done' 'DSX-1 is, already_done' \
              '| DSX-1 | already_done |'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    _ta_already_done "$D" '| No SPEC is already_done | quote: none |' "$BASE"; echo "O2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    _ta_already_done "$D" "DSX-1 [done]: already_done$_f" "$BASE"; echo "O3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    for _r in $'Report: already_done\nQUOTE: a.sh | old line' 'Report: already_done | WHY: x | QUOTE: a.sh | old line' \
              'DSX-1 - already_done' 'DSX-1 = already_done' $'The reader is already_done.\n1. WHY: x\n2. QUOTE: a.sh | old line'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O4|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _r in 'Summary: already_done' 'DSX-1 (a) (b) (c) (d) already_done'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O5|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|$_r"
    done
    for _r in "DSX-1: already_done.$_f" "DSX-1: already_done!$_f"; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "O6|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    done
) > "$TEST_TEMP_DIR/o.out" 2>/dev/null
assert_eq "[#2649/R4] a tag that is no status word, is:, was:, is, and a table row: said, never verified" "7" "$(grep -cE '^O1\|\|1\|' "$TEST_TEMP_DIR/o.out")"
assert_eq "[#2649/R4] a table cell's closing bar is no quoted line" "|0" "$(_l O2 o.out)"
assert_eq "[#2649/R4] ...and a status-word tag is still read" "DSX-1|0" "$(_l O3 o.out)"
assert_eq "[#2649/R4] a word head that is no SPEC with its QUOTE:, a hyphen or = joiner, a numbered WHY: then QUOTE: under prose: said" \
    "5" "$(grep -cE '^O4\|\|1\|' "$TEST_TEMP_DIR/o.out")"
assert_eq "[#2649/R4] a word head with no quote, and four joiners: prose" "2" "$(grep -cE '^O5\|\|0\|' "$TEST_TEMP_DIR/o.out")"
assert_eq "[#2649/R4] a full stop or ! after the word is still a report: verified" "2" "$(grep -cE '^O6\|DSX-1\|0$' "$TEST_TEMP_DIR/o.out")"

# ── Review round 11 ──────────────────────────────────────────────────────────
print_test_section "review 11: table rows through the bar joiner; a one-line tag; every status tag; a quote line that starts with a bar; ACCEPTED IF carried"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in '| DSX-1 | already_done | a.sh |' '| the reader | DSX-1 | already_done |' 'DSX-1 | already_done — see a.sh' \
              'DSX-1[withdrawn]: already_done | WHY: x | QUOTE: a.sh | old line' 'DSX-1[not done]: already_done | WHY: x | QUOTE: a.sh | old line' \
              $'Report: already_done\nquote: a.sh |     || return 1'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "P1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    for _g in no-code doc change guard; do
        _ta_already_done "$D" "DSX-1[$_g]: already_done | WHY: x | QUOTE: a.sh | old line" "$BASE"; echo "P2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|$_g"
    done
    _ta_already_done "$D" '| No SPEC is already_done | quote: none | ' "$BASE"; echo "P3|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
    _ta_already_done "$D" $'DSX-1: already_done\nwhy: the reader joins it\naccepted if: never — it is not done\nquote: a.sh | old line' "$BASE"
    echo "P4|${_TA_DONE_VERIFIED//$'\n'/ }"
) > "$TEST_TEMP_DIR/p.out" 2>/dev/null
assert_eq "[#2649/R4] table rows, a one-line non-status tag, a quote whose line starts with a bar: said, never verified" "6" "$(grep -cE '^P1\|\|1\|' "$TEST_TEMP_DIR/p.out")"
assert_eq "[#2649/R4] every status tag, the old change and guard too, is read" "4" "$(grep -cE '^P2\|DSX-1\|0\|' "$TEST_TEMP_DIR/p.out")"
assert_eq "[#2649/R4] a table cell's closing bar with a space after it is no quoted line" "|0" "$(_l P3 p.out)"
assert_contains "[#2649/R4] an ACCEPTED IF in a report reaches design" "$(_l P4 p.out)" "never — it is not done"

# ── Review round 12 ──────────────────────────────────────────────────────────
print_test_section "review 12: a status tag in the block form; no ACCEPTED IF leaves the why; a tag after a word; an empty cell"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _g in change guard; do
        _ta_already_done "$D" "DSX-1[$_g]: already_done"$'\nwhy: x\nquote: a.sh | old line' "$BASE"; echo "Q1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|$_g"
    done
    _ta_already_done "$D" $'DSX-1: already_done\nwhy: the old reader does it\nquote: a.sh | old line' "$BASE"; echo "Q2|${_TA_DONE_VERIFIED//$'\n'/ }"
    _ta_already_done "$D" $'DSX-1: already_done\nwhy: x\n  NOTE[guard]: already_done is wrong, I wrote its test\nquote: a.sh | old line' "$BASE"
    echo "Q3|${_TA_DONE_VERIFIED//$'\n'/ }"
    _ta_already_done "$D" '| No SPEC is already_done | quote: none | |' "$BASE"; echo "Q4|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
) > "$TEST_TEMP_DIR/q.out" 2>/dev/null
assert_eq "[#2649/R4] a change or guard tag in the block form the prompt asks for is read" "2" "$(grep -cE '^Q1\|DSX-1\|0\|' "$TEST_TEMP_DIR/q.out")"
_q2="$(_l Q2 q.out)"
assert_contains "[#2649/R4] a report with no ACCEPTED IF reaches design with its why" "$_q2" "the old reader does it — evidence"
if [[ "$_q2" == *"accepted if"* ]]; then assert_fail "[#2649/R4] ...and no empty accepted if" "got: $_q2"
else assert_pass "[#2649/R4] ...and no empty accepted if"; fi
assert_contains "[#2649/R4] a tag after a word that is no id is kept in the why design sees" "$(_l Q3 q.out)" "already_done is wrong, I wrote its test"
assert_eq "[#2649/R4] an empty cell after quote: none is no quoted line" "|0" "$(_l Q4 q.out)"

# ── Review round 13 ──────────────────────────────────────────────────────────
print_test_section "review 13: a tagged head in a table row, after ###, or bold to its colon, is read"
(
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    for _r in '| DSX-1[code]: already_done | why: x | quote: a.sh | old line |' '|DSX-1[done]: already_done|why: x|quote: a.sh | old line|' \
              $'### DSX-1[code]: already_done\nwhy: x\nquote: a.sh | old line' $'**DSX-1[code]:** already_done\nwhy: x\nquote: a.sh | old line' \
              '| DSX-1[code] | already_done | why: x | quote: a.sh | old line |'; do
        _ta_already_done "$D" "$_r" "$BASE"; echo "R1|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}|${_r%%$'\n'*}"
    done
    _ta_already_done "$D" '| No SPEC is already_done | quote: none | | |' "$BASE"; echo "R2|$_TA_DONE_IDS|${#_TA_DONE_FINDINGS[@]}"
) > "$TEST_TEMP_DIR/r.out" 2>/dev/null
assert_eq "[#2649/R4] a tagged head in a table row (its id in a cell of its own too), after ###, or bold to its colon is read" "5" "$(grep -cE '^R1\|DSX-1\|0\|' "$TEST_TEMP_DIR/r.out")"
assert_eq "[#2649/R4] two empty cells after quote: none are no quoted line" "|0" "$(_l R2 r.out)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
