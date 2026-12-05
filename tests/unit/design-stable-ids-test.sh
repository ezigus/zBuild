#!/usr/bin/env bash
# tests/unit/design-stable-ids-test.sh — a SPEC's id describes it and never
# moves, and a [done] SPEC is done on the code from before the change (#2462,
# ADR-069 §1, §2).
#
# Why: on #1805 run 41582195372 design's SPECs named requirement numbers that
# had moved, and design marked the core of the issue [done] with evidence in
# code last run's build wrote on the reused branch — a [done] SPEC has no test
# and the old-code check skips it, so the main behaviour would ship untested.
# Its evidence was a line number, which moved from 3808 to 3896 between tries.
#
# D1  [code] a new design's bare SPEC code is refused, in plain words
# D16 [code] a [done] whose text the old code has, on a line the branch moved, is
#           accepted: its test proves it at the end (#2517)
# D2  [code] a duplicate id, and a line shaped like an id with a bad code, are
#            refused
# D3  [code] an id the last design had is kept, or listed `REMOVED: <id> — <why>`
# D4  [code] a removed id never comes back and stays listed as removed
# D5  [code] a new id's number is one more than its code's highest, removed
#            ones counted — never lower, never skipping one
# D6  [code] every SPEC id starts with design's prefix, DS: one without it, or
#            with another stage's, is refused; a SPEC may share a
#            requirement's code (#2482)
# D7  [code] a SPEC id the issue's own text writes is refused
# D8  [code] the last design's old ids (SPEC-n, and ids from before the prefix)
#            need no REMOVED line
# D9  [code] [done] evidence with a line number is refused: lines move
# D10 [code] [done] evidence `file:"text"` passes when the text is in the file
#            on the base commit and outside what this branch changed
# D11 [code] text only in lines this branch added or changed is refused
# D12 [code] text not in the file is refused
# D13 [code] a test file named alone passes; a source file named alone is
#            refused (name a piece of its text)
# D14 [code] with no base commit, the text in the file is enough
# D15 [code] a REMOVED line may name a SPEC a failed try of this run wrote (#2482)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "SPEC ids describe their item; [done] is proven on the code from before (#2462)"
setup_test_env "design-stable-ids"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
# shellcheck source=../../plugins/agent/design/lib/checks.sh
source "$REPO_ROOT/plugins/agent/design/lib/checks.sh"
set +e

# A repository whose main holds scripts/run.sh; the work branch adds a line.
ROOT="$TEST_TEMP_DIR/repo"
mkdir -p "$ROOT/scripts" "$ROOT/tests/unit"
git -C "$ROOT" init -q -b main
printf 'run() {\n    echo old guard\n}\n' > "$ROOT/scripts/run.sh"
printf 'assert ok\n' > "$ROOT/tests/unit/run-test.sh"
printf 'a() {\n    echo moved guard\n}\nb() {\n    :\n}\n' > "$ROOT/scripts/moved.sh"
git -C "$ROOT" add -A && git -C "$ROOT" -c user.email=t@t -c user.name=t commit -qm base
git -C "$ROOT" checkout -qb work
printf 'run() {\n    echo old guard\n    echo new skip guard\n}\n' > "$ROOT/scripts/run.sh"
# The branch moves a line the old code has: from a() to b().
printf 'a() {\n    :\n}\nb() {\n    echo moved guard\n}\n' > "$ROOT/scripts/moved.sh"
git -C "$ROOT" -c user.email=t@t -c user.name=t commit -qam work

REQ="$(zb_test_requirements "$TEST_TEMP_DIR/req" '{"requirements":[{"id":"RQRSUM-1","text":"resume"}],"removed":[{"id":"RQGONE-1","text":"x","reason":"y"}]}')"
ISSUE="$TEST_TEMP_DIR/issue.txt"; printf 'Fix resume. See DSLBL-1 in the old notes.\n' > "$ISSUE"
PREV="$TEST_TEMP_DIR/prev-design.md"; : > "$PREV"

_md() {   # <acceptance lines...> — a design with that acceptance block
    printf '# D\n\n```scope\nscripts/run.sh\n```\n\n```acceptance\n'
    # #2629 (ADR-075 §2): every SPEC covers a requirement intake listed; these
    # cases are about ids, so a SPEC that names none covers the one listed.
    local _l
    for _l in "$@"; do
        [[ "$_l" =~ ^[A-Z][A-Z0-9]*-[0-9]+\[ && "$_l" != *" covers:"* ]] && _l+=" covers: RQRSUM-1"
        printf '%s\n' "$_l"
    done
    printf 'WIRING: none\nTESTFILES:\n'
    printf '%s\n' "${BIND[@]}"
    printf '```\n'
}
BIND=("DSLOOP-1: tests/unit/run-test.sh")
_check() {   # <acceptance lines...> — runs the checks; $V = violations, $P = plain words
    _md "$@" > "$TEST_TEMP_DIR/design.md"
    _design_checks "$TEST_TEMP_DIR/design.md" "$ROOT" "$REQ" "$PREV" "$(<"$ISSUE")"
    V="$(printf '%s\n' "${_DESIGN_VIOLATIONS[@]}")"
    P="$(for _v in "${_DESIGN_VIOLATIONS[@]}"; do _dck_plain "$_v"; printf '\n'; done)"
}
_ok()  { if [[ -z "$V" ]]; then assert_pass "$1"; else assert_fail "$1" "violations: $V"; fi; }
_has() { assert_contains "$1" "$V" "$2"; }

# ── D1 / D2 ──────────────────────────────────────────────────────────────────
_check 'DSLOOP-1[code]: a resumed loop starts at its round covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_ok "[D1] a design with descriptive ids passes"
BIND=("SPEC-1: tests/unit/run-test.sh")
_check 'SPEC-1[code]: a resumed loop starts at its round covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_has "[D1] the bare SPEC code is refused" "ID_OLD_FORM SPEC-1"
assert_contains "[D1] ...in plain words that ask for a describing code" "$P" "describes"
BIND=("DSLOOP-1: tests/unit/run-test.sh")
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-1[no-code]: b'
_has "[D2] a duplicate id is refused" "ID_DUPLICATE DSLOOP-1"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOPING-1[no-code]: b'
_has "[D2] a line shaped like an id with a bad code is refused" "ID_BAD DSLOOPING-1"

# ── D3 / D4 / D5 ─────────────────────────────────────────────────────────────
_md 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-2[no-code]: b' 'REMOVED: DSLOOP-3 — the issue dropped it' > "$PREV"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'REMOVED: DSLOOP-3 — the issue dropped it'
_has "[D3] an id the last design had, dropped with no REMOVED line, is refused" "ID_DROPPED DSLOOP-2"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'REMOVED: DSLOOP-2 — folded into DSLOOP-1' 'REMOVED: DSLOOP-3 — the issue dropped it'
_ok "[D3] ...listed as REMOVED with why, it passes"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-2[no-code]: b' 'DSLOOP-3[no-code]: c'
_has "[D4] a removed id coming back is refused" "ID_REUSED DSLOOP-3"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-2[no-code]: b'
_has "[D4] a removed id no longer listed as removed is refused" "ID_REMOVED_LOST DSLOOP-3"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-2[no-code]: b' 'DSLOOP-4[no-code]: d' 'REMOVED: DSLOOP-3 — the issue dropped it'
_ok "[D5] a new id one past the code's highest (removed ones counted) passes"
_md 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' > "$PREV"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'DSLOOP-2[no-code]: b'
_has "[D5] a new number below the code's highest is refused" "ID_NOT_AFTER_LAST DSLOOP-2"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'DSLOOP-5[no-code]: e'
_has "[D5] a new number that skips one is refused (review #2463)" "ID_NOT_AFTER_LAST DSLOOP-5"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'DSLOOP-5[no-code]: e' 'DSLOOP-4[no-code]: d'
_ok "[D5] two new ones that follow on, in any order, pass"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'REMOVED: DSNEVR-1 — never there'
_has "[D3] a REMOVED line for an id the last design never had is refused (review #2463)" "ID_REMOVED_UNKNOWN DSNEVR-1"
# #2482: on #1805 run 42293991602 try 2 removed a SPEC only try 1 (failed) had,
# and the check refused the line — the try was lost to that alone. A try this
# run wrote that did not pass is in the try archive, its draft beside it.
_TRY="$TEST_TEMP_DIR/attempts/design/iter-3-attempt-2"; mkdir -p "$_TRY"
_md 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'DSTRYD-1[done]: d evidence: tests/unit/run-test.sh' > "$_TRY/design-draft.md"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'REMOVED: DSTRYD-1 — only a failed try had it'
_ok "[D15] a REMOVED line for a SPEC a failed try of this run wrote passes (#2482)"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'DSTRYD-1[no-code]: d'
_ok "[D15] ...and a SPEC the failed try had may simply be kept"
_RUN_MARK="$TEST_TEMP_DIR/run-start"; : > "$_RUN_MARK"; touch -t 200001010000 "$_TRY/design-draft.md"
ZBUILD_RUN_START_MARKER="$_RUN_MARK" _check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSLOOP-3[no-code]: c' 'REMOVED: DSTRYD-1 — only a failed try had it'
_has "[D15] a draft from before this run does not count" "ID_REMOVED_UNKNOWN DSTRYD-1"
rm -rf "$TEST_TEMP_DIR/attempts"
: > "$PREV"

# ── D6 / D7 / D8 ─────────────────────────────────────────────────────────────
# #2482: a SPEC's id starts with design's prefix and a requirement's with
# intake's, so a SPEC may describe what a requirement describes, with the same
# code — on #1805 run 42293991602 the rule that kept them apart told design
# "use GUAR-1" and "GUAR is the requirements'" at once.
BIND=("DSRSUM-1: tests/unit/run-test.sh")
_check 'DSRSUM-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_ok "[D6] a SPEC with the same code as a requirement passes: the prefixes keep them apart"
BIND=("RQLOOP-1: tests/unit/run-test.sh")
_check 'RQLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_has "[D6] an id with another stage's prefix is refused" "ID_NO_PREFIX RQLOOP-1"
BIND=("LOOP-1: tests/unit/run-test.sh")
_check 'LOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_has "[D6] an id with no prefix is refused" "ID_NO_PREFIX LOOP-1"
assert_contains "[D6] ...in plain words that name design's prefix" "$P" "does not start with DS"
assert_contains "[D6] ...and show an id in the right form" "$P" "DSLOOP-1"
# Review on #2483: an id with the prefix and a number from 0 is not an id —
# it does have the prefix, so the sentence must not say it lacks it.
BIND=("DSLOOP-0: tests/unit/run-test.sh")
_check 'DSLOOP-0[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_has "[D6] an id with the prefix and number 0 is a bad id" "ID_BAD DSLOOP-0"
BIND=("DSLBL-1: tests/unit/run-test.sh")
_check 'DSLBL-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_has "[D7] a SPEC id the issue's text writes is refused" "ID_IN_ISSUE DSLBL-1"
BIND=("DSLOOP-1: tests/unit/run-test.sh")
_md 'SPEC-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'SPEC-2[no-code]: b' > "$PREV"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done'
_ok "[D8] the last design's old SPEC-n ids need no REMOVED line"
BIND=("DSLOOP-1: tests/unit/run-test.sh")
_md 'LOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'GARD-1[no-code]: b' 'REMOVED: LOOP-2 — gone' > "$PREV"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'REMOVED: LOOP-2 — gone'
_ok "[D8] the last design's ids from before the prefix need no REMOVED line (#2482)"
: > "$PREV"

# ── D9–D13 ───────────────────────────────────────────────────────────────────
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: the old guard runs evidence: scripts/run.sh:2' '  When: it runs' '  Then: it is done'
_has "[D9] evidence with a line number is refused" "DONE_LINE_EVIDENCE DSGARD-1 scripts/run.sh:2"
assert_contains "[D9] ...saying line numbers move" "$P" "move"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: the old guard runs evidence: scripts/run.sh:"echo old guard"' '  When: it runs' '  Then: it is done'
_ok "[D10] text on the base commit, outside this branch's change, passes"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: the skip guard runs evidence: scripts/run.sh:"echo new skip guard"' '  When: it runs' '  Then: it is done'
_has "[D11] text only in lines this branch added is refused" "DONE_NOT_BEFORE DSGARD-1"
assert_contains "[D11] ...saying to make it [code] with a test" "$P" "[code]"
assert_contains "[D11] ...and that the text is not in the code from before" "$P" "is not in the code from before this change"
# #2517: a [done] is proven by its test at the end, not by an untouched line:
# text the old code has, on a line the branch moved, is accepted (#1805 run
# 42817975218: no status fitted, and design ran out of tries).
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: the moved guard runs evidence: scripts/moved.sh:"echo moved guard"' '  When: it runs' '  Then: it is done'
_ok "[D16] a [done] whose evidence the old code has, on a line this branch moved, is accepted"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: x evidence: scripts/run.sh:"no such text"' '  When: it runs' '  Then: it is done'
_has "[D12] text not in the file is refused" "DONE_TEXT_MISSING DSGARD-1"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: x evidence: tests/unit/run-test.sh' '  When: it runs' '  Then: it is done'
_ok "[D13] a test file named alone passes"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: x evidence: scripts/run.sh' '  When: it runs' '  Then: it is done'
_has "[D13] a source file named alone is refused" "DONE_NO_TEXT DSGARD-1"

# ── D17 ──────────────────────────────────────────────────────────────────────
# #2519 (ADR-072 §3): evidence is a file and one of its lines, ` | ` between,
# copied as it is — no quote marks to escape.
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: the old guard runs evidence: scripts/run.sh | echo old guard' '  When: it runs' '  Then: it is done'
_ok "[D17] evidence written <file> | <one line> passes"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: the skip guard runs evidence: scripts/run.sh | echo new skip guard' '  When: it runs' '  Then: it is done'
_has "[D17] ...and its line is still checked against the code from before" "DONE_NOT_BEFORE DSGARD-1"
_check 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: x' '  When: it runs' '  Then: it is done'
assert_contains "[D17] the message for a [done] with no evidence shows the form" "$P" "scripts/x.sh | run_guard()"

# ── D14 ──────────────────────────────────────────────────────────────────────
NOGIT="$TEST_TEMP_DIR/nogit"; mkdir -p "$NOGIT/scripts" "$NOGIT/tests/unit"
cp "$ROOT/scripts/run.sh" "$NOGIT/scripts/run.sh"; cp "$ROOT/tests/unit/run-test.sh" "$NOGIT/tests/unit/"
_md 'DSLOOP-1[code]: a covers: RQRSUM-1' '  When: it runs' '  Then: it is done' 'DSGARD-1[done]: x evidence: scripts/run.sh:"echo new skip guard"' '  When: it runs' '  Then: it is done' > "$TEST_TEMP_DIR/design.md"
_design_checks "$TEST_TEMP_DIR/design.md" "$NOGIT" "$REQ" "$PREV" "$(<"$ISSUE")"
assert_eq "[D14] with no base commit, the text in the file is enough" "" "$(printf '%s' "${_DESIGN_VIOLATIONS[*]}")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
