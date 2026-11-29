#!/usr/bin/env bash
# tests/unit/reply-readers-speed-test.sh — the shared readers of a model's reply
# take time in step with its length (#2655 part 3; ADR-072 §3).
#
# Why: zb_reply_plain_v walked text one character at a time (in a UTF-8 locale
# each index walks the text from its start), and _judge_reply_trim_v trimmed with
# a cut that tries every position. A 200-line prose reply took ~8 s on a run and
# 4000 bars ~24 s: every stage reading a reply goes through them.
#
# RS1 [change] a 400-line prose reply is joined and every line read well inside
#              a bound; RS2 [change] so is one line of 4000 bars after quote:
#              (timed with the clock: a clock measures, it never waits here)
# RS3 [guard]  both readers give the output they gave before, on edge text:
#              underscores in and around words, multibyte words, tabs, newlines,
#              bars, bold marks
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/reply-units.sh
source "$REPO_ROOT/scripts/lib/reply-units.sh"
print_test_header "the shared readers take time in step with the reply (#2655)"
setup_test_env "reply-readers-speed"

_RS_BOUND_US=2000000   # 2 s: today ~0.03-0.1 s; before #2655 ~3 s and more
_rs_us() { local t="$EPOCHREALTIME"; printf '%s' "${t/./}"; }
_rs_read_all() {   # <reply> — join it and read every line, as a stage does
    local j="" l o; zb_reply_join_v j "$1"
    while IFS= read -r l; do judge_reply_line_v o "$l"; done <<< "$j"
}

print_test_section "RS1/RS2: long replies"
_r=""; for (( _i = 1; _i <= 400; _i++ )); do _r+="Step $_i of the plan - it is not already_done, see DSX-1 and the notes"$'\n'; done
_t0="$(_rs_us)"; _rs_read_all "$_r"; _dt=$(( $(_rs_us) - _t0 ))
assert_eq "[RS1] a 400-line prose reply is read within 2 s (took ${_dt} us)" "yes" "$( (( _dt < _RS_BOUND_US )) && echo yes || echo no)"
_b=""; for (( _i = 0; _i < 4000; _i++ )); do _b+=" |"; done
_t0="$(_rs_us)"; _rs_read_all "Report: already_done quote: a$_b"; _dt=$(( $(_rs_us) - _t0 ))
assert_eq "[RS2] a line of 4000 bars after quote: is read within 2 s (took ${_dt} us)" "yes" "$( (( _dt < _RS_BOUND_US )) && echo yes || echo no)"
# A long line stays well inside the bound: 16000 bars read in ~0.1 s; a reader
# that grows with the square of the line takes about a minute (a clock measures;
# it waits for nothing). A ratio of two short timings was noise, so none is used.
_b=""; for (( _i = 0; _i < 16000; _i++ )); do _b+=" |"; done
_t0="$(_rs_us)"; _rs_read_all "Report: already_done quote: a$_b"; _dt=$(( $(_rs_us) - _t0 ))
assert_eq "[RS2] a line of 16000 bars after quote: is read within 2 s (took ${_dt} us)" "yes" "$( (( _dt < _RS_BOUND_US )) && echo yes || echo no)"

print_test_section "RS3: the same output as before"
# R9's yardstick where the platform decides (an invalid byte, a Unicode space):
# main's cut, in this shell's locale — glibc and macOS differ there.
_rs_main_trim_v() { local -n _rmt="$1"; _rmt="${2#"${2%%[![:space:]|*]*}"}"; _rmt="${_rmt%"${_rmt##*[![:space:]|*]}"}"; }
_rs_case() {   # <text> <plain> <trimmed, or @main for main's cut>
    local o t
    # Whether é is a letter is the locale's to say: a multibyte case is pinned
    # only where the locale reads UTF-8 (it is the same before and after #2655).
    # (A locale that cannot write a \u escape leaves it as the text `\u3000`.)
    if [[ ( "$1" == *[![:ascii:]]* || "$1" == *\\u* ) && "é" != [[:alnum:]] ]]; then assert_pass "[RS3] (no UTF-8 locale) $(printf '%q' "$1")"; return 0; fi
    local e="$3"; [[ "$e" == @main ]] && _rs_main_trim_v e "$1"
    zb_reply_plain_v o "$1"; _judge_reply_trim_v t "$1"
    assert_eq "[RS3] plain: $(printf '%q' "$1")" "$2" "$o"
    assert_eq "[RS3] trimmed: $(printf '%q' "$1")" "$e" "$t"
}
_rs_case done_wrong\ a_b\ __x\ x__\ _a_\ a_ done_wrong\ a_b\ x\ x_\ a\ a done_wrong\ a_b\ __x\ x__\ _a_\ a_
_rs_case é_x\ ü__y\ _é_\ 中_文 é_x\ ü_y\ é\ 中_文 é_x\ ü__y\ _é_\ 中_文
_rs_case $'tab\there  two  spaces' tab\ here\ two\ spaces $'tab\there  two  spaces'
_rs_case a_\*b\*_c\ \`co_de\`\ __bold__\ _it_ a_b_c\ co_de\ bold_\ it a_\*b\*_c\ \`co_de\`\ __bold__\ _it_
_rs_case $'line1_\nline2 _x' $'line1\nline2 x' $'line1_\nline2 _x'
_rs_case _ '' _
_rs_case __ '' __
_rs_case x_ x x_
_rs_case _x x _x
_rs_case \ \ \ \|\ \|\ a\ \|\ \|\ \ \  \ \|\ \|\ a\ \|\ \|\  a
_rs_case \|\|\| \|\|\| ''
_rs_case \*\*x\*\* x x
_rs_case \ \*\ \|\  \ \|\  ''
_rs_case \ \ é\ \|\  \ é\ \|\  é
_rs_case a\|b\|c a\|b\|c a\|b\|c
_rs_case $'\t|x|\t' \ \|x\|\  x

# Unicode spaces at the end are trimmed as main trims them: which characters are
# [[:space:]] is the locale's (macOS counts U+00A0 and U+3000; glibc does not).
_rs_case $'x\u00a0' $'x\u00a0' @main
_rs_case $'NEEDED: R-1\u3000' $'NEEDED: R-1\u3000' @main
_rs_case $'some words\u3000|' $'some words\u3000|' @main
# Text that is not valid UTF-8 is trimmed as before, and never stops a shell
# under set -e (the matches fall back to main's cuts).
_rs_case $'caf\303 | |' $'caf\303 | |' $'caf\303'
_rs_case $'  ]1\303' $' ]1\303' $']1\303'
_rs_case $'.\377`\303\377Z\f' $'.\377\303\377Z\f' @main
_rs_case $'  x\377' $' x\377' @main
_rs_case $'| * x\377 |' $'| x\377 |' @main
_rs_case $'x\377 **' $'x\377 ' @main
_rs_e="$(set -euo pipefail; _judge_reply_trim_v _x $'ok \xff'; o=""; judge_reply_line_v o $'2: stands | WHY: caf\xc3 | QUOTE: a.sh | x'; printf 'reached')"
assert_eq "[RS3] a reader under set -e reads a line with a byte that is not UTF-8" "reached" "$_rs_e"
cleanup_test_env
print_test_results
exit $((FAIL > 0))
