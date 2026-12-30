#!/usr/bin/env bash
# tests/unit/quote-check-test.sh — one check for every quote (ADR-077 §9).
#
# A quote names its place with a label (code:, code-before:, test:, issue:,
# record:); the type's stage file lists the places it may name. One check reads
# the label, refuses a place the type does not list, naming those it does in
# the words the prompt shows, and looks in that place, with one strictness a
# place.
#
# QC1 [change] each label is looked up in its own place, and found there
# QC2 [change] a place the type does not list is refused, naming the forms it may use
# QC3 [change] each place looks only there: a line of another place, or words
#              that are not there, are refused; a line place takes a whole line
#              (spacing aside), never a piece of one
# QC4 [change] code narrowed to the lines this change added takes only such a
#              line, whole: a line that was there before, or a piece of an added
#              line, is refused; a file this change makes and has not yet
#              committed is all added lines; a file outside the repository
#              (by ../ or an absolute path) is refused
# QC7 [change] code narrowed to a pattern of files takes only a line of those
#              files
# QC5 [change] a quote with no label is read as its type's places, in the order
#              listed (how records saved before labels read)
# QC6 [change] words are matched whole
# QC8 [change] a quoted line not in the file now but in it as last saved was
#              changed after it was quoted, and the refusal says so; a line
#              never saved keeps the general reason
# QC9 [change] that reason costs nothing for a quote that is taken: the file as
#              last saved is read only once every place the quote may name has
#              refused it, and once a file for each reply
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/quote-check.sh
source "$REPO_ROOT/scripts/lib/quote-check.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

print_test_header "one check for every quote"
setup_test_env "quote-check"
export ZBUILD_RUN_ID="quote-check" ZBUILD_STAGE_TRY=1

R="$(setup_git_temp_repo quote-check)"
(
    cd "$R" || exit 1
    printf 'kept_line = 1\nold_line = 2\nfi\n' > a.sh
    git add -A; git commit -q -m base
    git checkout -q -b feature
    printf 'kept_line = 1\nnew_line = 3\nnew_line_two = 4\nlong_line = the words of a long line\nfi\n' > a.sh
    mkdir -p docs/adr; printf 'A run stops at its time limit.\n' > docs/adr/fixture-x.md
    mkdir -p tests; printf 'assert_eq "x" "$y"\n' > tests/t-test.sh
    git add -A; git commit -q -m feature
)
export ZB_QUOTE_REPO="$R" ZB_QUOTE_BASE_COMMIT
ZB_QUOTE_BASE_COMMIT="$(git -C "$R" rev-parse main 2>/dev/null || git -C "$R" rev-parse master)"
export ZB_QUOTE_ISSUE="The run stops at 345 minutes, and says why."
RF="$TEST_TEMP_DIR/design-output.json"
_ds=""; zb_rec_new_v _ds "$RF" design design-part DSSTEP "adds the flag to the command" '{"type":"decision"}'
assert_eq "[QC1] (fixture) the record is made by the records library" "DSSTEP-1" "$_ds"
export ZB_QUOTE_RECORDS="$RF"
_c() { local w=""; zb_quote_check_v w "$1" "$2" "${3:-}" && printf 'ok' || printf 'no: %s' "$w"; }

# ── QC1 ──────────────────────────────────────────────────────────────────────
print_test_section "QC1: each label, in its place"
assert_eq "[QC1] code: a line of the code now" "ok" "$(_c 'code: a.sh | new_line = 3' 'code')"
assert_eq "[QC1] code-before: a line of the code before the change" "ok" "$(_c 'code-before: a.sh | old_line = 2' 'code-before')"
assert_eq "[QC1] test: a line of a test file" "ok" "$(_c 'test: tests/t-test.sh | assert_eq "x" "$y"' 'test')"
assert_eq "[QC1] issue: the issue's words" "ok" "$(_c 'issue: stops at 345 minutes' 'issue')"
assert_eq "[QC1] record: words of the record it names" "ok" "$(_c 'record: DSSTEP-1 | adds the flag' 'record')"

# ── QC2 ──────────────────────────────────────────────────────────────────────
print_test_section "QC2: a place the type does not list"
_o="$(_c 'issue: stops at 345 minutes' 'code test')"
assert_contains "[QC2] refused, naming the forms it may use" "$_o" \
    "no: names issue, a place it may not quote: quote code: <file> | <a line of the code as it is now>; or test: <file> | <a line of a test file>"
assert_contains "[QC2] a narrowed place names its narrowing" "$(_c 'issue: stops' 'code.added')" "quote code: <file> | <a line this change added>"

# ── QC3 ──────────────────────────────────────────────────────────────────────
print_test_section "QC3: each place looks only there"
assert_contains "[QC3] a line the change removed is not in the code now" "$(_c 'code: a.sh | old_line = 2' 'code')" "no: is not a whole line of a.sh"
assert_contains "[QC3] a line the change added is not in the code before it" "$(_c 'code-before: a.sh | new_line = 3' 'code-before')" "no: is not a whole line of a.sh as it was before this change"
assert_contains "[QC3] a file that is no test file is not a test" "$(_c 'test: a.sh | new_line = 3' 'test')" "no: names a.sh, which is no test file"
assert_contains "[QC3] a piece of a line is no line" "$(_c 'code: a.sh | long_line = the words' 'code')" "no: is not a whole line of a.sh: long_line = the words"
assert_eq "[QC3] a whole line, spaced otherwise, is one" "ok" "$(_c 'code: a.sh |   new_line = 3 ' 'code')"
assert_contains "[QC3] words that are not the issue's" "$(_c 'issue: the run never stops' 'issue')" "no: is not in the issue's words"
assert_contains "[QC3] words that are not the record's" "$(_c 'record: DSSTEP-1 | removes the flag' 'record')" "no: is not in DSSTEP-1's words"
assert_contains "[QC3] a record that is not there" "$(_c 'record: DSNONE-9 | adds' 'record')" "no: names DSNONE-9, which is no record"

# ── QC4 ──────────────────────────────────────────────────────────────────────
print_test_section "QC4: the lines this change added"
assert_eq "[QC4] a line this change added" "ok" "$(_c 'code: a.sh | new_line = 3' 'code.added')"
assert_contains "[QC4] a line that was there before is refused" "$(_c 'code: a.sh | kept_line = 1' 'code.added')" "no: is a line that was there before this change: kept_line = 1"
assert_contains "[QC4] a piece of an added line is refused" "$(_c 'code: a.sh | long_line = the words' 'code.added')" "no: is not a whole line this change added in a.sh: long_line = the words"
_w=""; zb_quote_check_v _w 'code: a.sh | new_line_two = 4' 'code.added'
assert_eq "[QC4] the line found is kept" "new_line_two = 4" "$ZB_QUOTE_LINE"
printf 'made_now = 5\n' > "$R/new-file.sh"
assert_eq "[QC4] a line of a file the change made and has not committed is a line it added" "ok" "$(_c 'code: new-file.sh | made_now = 5' 'code.added')"
_w=""; zb_quote_check_v _w 'code: new-file.sh | made_now = 5' 'code.added'
git -C "$R" add new-file.sh
zb_quote_where repo="$R"; _ZB_QC_ADDED=()   # a new try reads it anew
assert_eq "[QC4] ...and once git tracks it, still a line it added" "ok" "$(_c 'code: new-file.sh | made_now = 5' 'code.added')"
git -C "$R" rm -q --cached new-file.sh; mv "$R/new-file.sh" "$TEST_TEMP_DIR/"
# A line quote never leaves the repository: a sibling folder's file, by ../ or by its absolute path.
mkdir -p "${R%/}-sib"; printf 'sib_line = 1\n' > "${R%/}-sib/x.sh"
assert_contains "[QC4] a line of a file outside the repository, by ../, is refused" "$(_c "code: ../${R##*/}-sib/x.sh | sib_line = 1" 'code.added')" "which is not a file of the repository"
assert_contains "[QC4] ...by its absolute path too" "$(_c "code: ${R%/}-sib/x.sh | sib_line = 1" 'code.added')" "which is not a file of the repository"

# ── QC5 ──────────────────────────────────────────────────────────────────────
print_test_section "QC5: no label"
assert_eq "[QC5] <file> | <line>: the type's line places, in order" "ok" "$(_c 'a.sh | old_line = 2' 'code code-before')"
assert_eq "[QC5] words: the type's word places" "ok" "$(_c 'stops at 345 minutes' 'code issue')"
assert_eq "[QC5] record words with no label: the record it is about" "ok" "$(_c 'adds the flag' 'record' DSSTEP-1)"
assert_contains "[QC5] <file> | <line> for a type of word places only is refused" "$(_c 'a.sh | new_line = 3' 'issue')" \
    "no: is not issue: <the issue's words, as they are>"

# ── QC6 ──────────────────────────────────────────────────────────────────────
print_test_section "QC6: whole words"
assert_contains "[QC6] a piece of a word is no word" "$(_c 'issue: run sto' 'issue')" "no: is not in the issue's words"

# ── QC7 ──────────────────────────────────────────────────────────────────────
print_test_section "QC7: a pattern of files"
assert_eq "[QC7] an ADR's line, for code narrowed to ADRs" "ok" "$(_c 'code: docs/adr/fixture-x.md | A run stops at its time limit.' 'code.adr')"
assert_eq "[QC7] ...named from ./, the same file" "ok" "$(_c 'code: ./docs/adr/fixture-x.md | A run stops at its time limit.' 'code.adr')"
assert_contains "[QC7] another file's line is refused" "$(_c 'code: a.sh | new_line_two = 4 and more' 'code.adr')" "no: names a.sh: quote code: <file> | <a line of an ADR, from docs/adr/>"

# ── QC8 ──────────────────────────────────────────────────────────────────────
print_test_section "QC8: a line changed after it was quoted"
cp "$R/a.sh" "$TEST_TEMP_DIR/a.sh.saved"
sed 's/^new_line_two = 4$/new_line_two = 44/' "$TEST_TEMP_DIR/a.sh.saved" > "$R/a.sh"
_ZB_QC_ADDED=()
assert_contains "[QC8] a line of the code, rewritten since it was saved, says it was changed" "$(_c 'code: a.sh | new_line_two = 4' 'code')" \
    "no: is a line you changed after quoting it: quote it as it now reads in a.sh"
assert_contains "[QC8] ...a line this change added, the same" "$(_c 'code: a.sh | new_line_two = 4' 'code.added')" \
    "no: is a line you changed after quoting it: quote it as it now reads in a.sh"
assert_contains "[QC8] a line never saved keeps the general reason" "$(_c 'code: a.sh | never_saved = 9' 'code')" "no: is not a whole line of a.sh: never_saved = 9"
assert_contains "[QC8] ...in the lines this change added too" "$(_c 'code: a.sh | never_saved = 9' 'code.added')" "no: is not a whole line this change added in a.sh: never_saved = 9"
cp "$TEST_TEMP_DIR/a.sh.saved" "$R/a.sh"

# ── QC9 ──────────────────────────────────────────────────────────────────────
print_test_section "QC9: the file as last saved is read only for a quote refused everywhere"
_shows() {   # <quote> <places> [<quote> <places>…] — the checks' answers, then how many saved files were read
    : > "$TEST_TEMP_DIR/shows"
    ( git() { [[ " $* " == *" show HEAD:"* ]] && printf x >> "$TEST_TEMP_DIR/shows"; command git "$@"; }
      _ZB_QC_ADDED=(); _ZB_QC_SAVED=()
      while (( $# )); do zb_quote_check_v _qw "$1" "$2" && printf 'ok,' || printf 'no,'; shift 2; done )
    local _n; _n="$(< "$TEST_TEMP_DIR/shows")"; printf '|%s' "${#_n}"
}
assert_eq "[QC9] a quote the first place refuses and the next takes reads nothing saved" "ok,|0" "$(_shows 'a.sh | old_line = 2' 'code code-before')"
assert_eq "[QC9] ...nor one taken where it is first looked for" "ok,|0" "$(_shows 'code: a.sh | new_line = 3' 'code')"
assert_eq "[QC9] two quotes refused in one file, in one reply: its saved copy read once" "no,no,|1" \
    "$(_shows 'code: a.sh | never_one = 1' 'code' 'code: a.sh | never_two = 2' 'code')"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
